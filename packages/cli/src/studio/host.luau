--!strict
-- Keeps one Studio open per worker for the end-to-end level: the worker's Studio runs boot.loop,
-- which asks this module over localhost HTTP for one spec file after another and posts each
-- result back. Every file still gets its own fresh test session (a new server and new clients);
-- only the edit Studio, its launch and its quit are shared. A Studio that crashes or runs past a
-- file's timeout is stopped, and the next file opens a new one.
--
-- A worker falls back to a Studio launch per file (boot.script) when its Studio quits without
-- asking for a file (its HTTP did not work), or when a reused Studio fails to start a session
-- REUSE_FAILURES times. `reuse = false` ([studio] reuse) launches per file from the start.
--
--   GET  /<token>/<worker>/next     waits a few seconds for a file: { request } or { stop = true },
--                                   or an empty body to ask again
--   POST /<token>/<worker>/result   the file's result

local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local net = require("@lune/net")
local serde = require("@lune/serde")
local task = require("@lune/task")
local boot = require("./boot")
local paths = require("../util/paths")
local place = require("./place")
local studio = require("./studio")

local host = {}

host.PORTS = { 34880, 34899 } -- clear of serve (34873) and plugincheck (34874)
host.POLL = 5 -- seconds a /next request waits for a file before the loop asks again
host.REUSE_FAILURES = 2 -- sessions a reused Studio may fail to start before the worker stops reusing

type Slot = {
	request: boot.Request?, -- the file waiting to be picked up
	stop: boolean,
	result: any?,
	launched: studio.Launched?, -- this worker's open Studio
	polled: boolean, -- that Studio has asked for a file
	failures: number,
	reuse: boolean,
	launches: number,
}

export type Host = {
	url: string, -- "" when Studio is launched per file
	stopServer: () -> (),
	slots: { [number]: Slot },
	executable: string,
	keepLogs: boolean,
	runs: number, -- numbers each run's files; starts at the clock, so no two runs share a boot file
}

-- studio.Run, plus the result the loop posted (nil when none came; then read the log).
export type Outcome = studio.Run & { result: any? }

local function slotOf(self: Host, worker: number): Slot
	local entry = self.slots[worker]
	if not entry then
		entry = {
			request = nil,
			stop = false,
			result = nil,
			launched = nil,
			polled = false,
			failures = 0,
			reuse = self.url ~= "",
			launches = 0,
		}
		self.slots[worker] = entry
	end
	return entry
end

local function json(value: any): any
	return {
		status = if value == false then 404 else 200,
		headers = { ["Content-Type"] = "application/json" },
		body = if value == nil or value == false then "" else serde.encode("json", value),
	}
end

-- Starts the HTTP side on the first free port, unless `reuse` is off.
function host.new(executable: string, keepLogs: boolean, reuse: boolean): Host
	-- Studio's session log is found by the boot file's path, and a log from a run a few seconds
	-- earlier still counts as recent, so each run's names differ from the last run's.
	local self: Host = {
		url = "",
		stopServer = function() end,
		slots = {},
		executable = executable,
		keepLogs = keepLogs,
		runs = datetime.now().unixTimestampMillis,
	}
	if not reuse then
		return self
	end
	-- A secret in every path: only a loop this run wrote can take its files or post results.
	local seed = `{datetime.now().unixTimestampMillis}{os.clock()}{tostring({})}`
	local token = string.sub(serde.hash("sha256", seed), 1, 24)
	local function handle(request: any): any
		local given, workerText, route = string.match(request.path, "^/(%x+)/(%d+)/(%a+)$")
		local worker = tonumber(workerText)
		if given ~= token or not worker then
			return json(false)
		end
		local entry = slotOf(self, worker)
		if route == "next" and request.method == "GET" then
			entry.polled = true
			local deadline = os.clock() + host.POLL
			while not entry.request and not entry.stop and os.clock() < deadline do
				task.wait(0.02)
			end
			local job = entry.request
			if job then
				entry.request = nil
				return json({ request = job })
			end
			return json(if entry.stop then { stop = true } else nil)
		elseif route == "result" and request.method == "POST" then
			local ok, decoded = pcall(serde.decode, "json" :: "json", request.body or "")
			entry.result = if ok and type(decoded) == "table" then decoded else { error = "the result was not JSON" }
			return json({ ok = true })
		end
		return json(false)
	end
	for port = host.PORTS[1], host.PORTS[2] do
		local ok, server = pcall(net.serve, port, { address = "http://127.0.0.1", handleRequest = handle })
		if ok then
			self.url = `http://127.0.0.1:{port}/{token}`
			self.stopServer = function()
				pcall(function()
					server.stop()
				end)
			end
			break
		end
	end
	return self
end

-- The log of the worker's Studio, which has quit (kept with --keep); the worker then has none.
local function closed(self: Host, entry: Slot, worker: number): string
	local launched = entry.launched :: studio.Launched
	entry.launched = nil
	local log = studio.log(launched)
	if self.keepLogs then
		fs.writeFile(paths.join(place.WORK, `log-worker-{worker}-{entry.launches}.txt`), log)
	else
		pcall(fs.removeFile, launched.bootFile)
	end
	return log
end

-- One file in a Studio launched for it alone.
local function launchOnce(self: Host, request: boot.Request, placeFile: string, timeout: number): Outcome
	local name = string.gsub(request.file, "[^%w]+", "-")
	-- Numbered: Studio's session log is found by the boot file's path, so a retry must not reuse it.
	local bootFile = paths.join(place.WORK, `boot-{name}-{self.runs}.luau`)
	local logFile = paths.join(place.WORK, `log-{name}-{self.runs}.txt`)
	fs.writeFile(bootFile, boot.script(request))
	local outcome = studio.run(self.executable, placeFile, bootFile, logFile, timeout) :: Outcome
	if self.keepLogs then
		fs.writeFile(logFile, outcome.log)
	else
		pcall(fs.removeFile, bootFile)
		pcall(fs.removeFile, logFile)
	end
	return outcome
end

-- Hands `request` to `worker`'s loop and waits for the result it posts: nil when `timeout`
-- seconds pass or `alive` says its Studio quit first; and whether the loop took the request.
function host.offer(
	self: Host,
	worker: number,
	request: boot.Request,
	timeout: number,
	alive: () -> boolean
): (any?, boolean)
	local entry = slotOf(self, worker)
	entry.result = nil
	entry.request = request
	local deadline = os.clock() + timeout
	while entry.result == nil and alive() and os.clock() < deadline do
		task.wait(0.02)
	end
	local result, taken = entry.result, entry.request == nil
	entry.result, entry.request = nil, nil
	return result, taken
end

-- Runs one spec file on `worker`'s Studio, opening one when it has none, and returns how it went.
-- Yields until the result comes, Studio quits, or `timeout` seconds pass.
function host.run(self: Host, worker: number, placeFile: string, request: boot.Request, timeout: number): Outcome
	self.runs += 1
	local entry = slotOf(self, worker)
	if not entry.reuse then
		return launchOnce(self, request, placeFile, timeout)
	end
	if entry.launched and (entry.launched :: studio.Launched).finished then
		closed(self, entry, worker) -- it quit between files
	end
	local fresh = entry.launched == nil
	local startedAt = datetime.now().unixTimestampMillis
	if fresh then
		entry.launches += 1
		entry.polled = false
		local name = `loop-{worker}-{entry.launches}-{self.runs}`
		local bootFile = paths.join(place.WORK, `{name}.luau`)
		fs.writeFile(bootFile, boot.loop(`{self.url}/{worker}`))
		entry.launched = studio.launch(self.executable, placeFile, bootFile, paths.join(place.WORK, `{name}.txt`))
		startedAt = (entry.launched :: studio.Launched).launchedAt
	end
	local launched = entry.launched :: studio.Launched
	local result, taken = host.offer(self, worker, request, timeout, function()
		return not launched.finished
	end)
	if not result and not taken and entry.polled and launched.finished then
		closed(self, entry, worker) -- it quit between files, before it took this one
		return host.run(self, worker, placeFile, request, timeout)
	end
	local outcome: Outcome = {
		timedOut = result == nil and not launched.finished,
		code = 0,
		log = "",
		launchedAt = startedAt,
		exitedAt = datetime.now().unixTimestampMillis,
		result = result,
	}
	if result then
		local problem = if type(result.error) == "string" then result.error else ""
		local noSession = string.find(problem, "Studio could not start the test", 1, true)
			or string.find(problem, "the test session ended without a result", 1, true)
		if noSession and not fresh then
			-- A reused Studio that could not start a session: run the file again in a new one.
			entry.failures += 1
			entry.reuse = entry.failures < host.REUSE_FAILURES
			studio.stop(launched)
			closed(self, entry, worker)
			return host.run(self, worker, placeFile, request, timeout)
		end
		return outcome
	end
	studio.stop(launched) -- timed out, or quit mid-file: its session's clients go too
	outcome.code = launched.code
	outcome.log = closed(self, entry, worker)
	if not entry.polled and not outcome.timedOut then
		entry.reuse = false
		print(
			`  Studio worker {worker} quit without asking for a spec file over localhost; it now launches Studio for each file`
		)
		return launchOnce(self, request, placeFile, timeout)
	end
	return outcome
end

-- Tells every open Studio to quit, gives them a moment, and stops the HTTP side.
function host.close(self: Host)
	for _, entry in self.slots do
		entry.stop = true
	end
	local deadline = os.clock() + 15
	for worker, entry in self.slots do
		local launched = entry.launched
		if launched then
			while not launched.finished and os.clock() < deadline do
				task.wait(0.05)
			end
			studio.stop(launched)
			closed(self, entry, worker)
		end
	end
	self.stopServer()
end

return host
