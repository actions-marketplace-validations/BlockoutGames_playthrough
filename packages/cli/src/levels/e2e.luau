--!strict
-- The end-to-end level: builds the test place, then runs each spec file (*.e2e.luau) in its own
-- fresh test session with its players, in a Studio each worker keeps open (studio/host.luau),
-- several side by side with --workers, and reports as each file finishes.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local args = require("../util/args")
local attempts = require("../report/attempts")
local boot = require("../studio/boot")
local common = require("./common")
local config = require("../config/config")
local discover = require("../specs/discover")
local host = require("../studio/host")
local paths = require("../util/paths")
local place = require("../studio/place")
local prepare = require("../coverage/prepare")
local selection = require("../specs/selection")
local snapshots = require("../specs/snapshots")
local studio = require("../studio/studio")
local terminal = require("../output/terminal")
local workerPool = require("../studio/workers")
local traceReport = require("../report/trace")

local NETWORK_RESTORE = paths.join(place.WORK, "network-restore.json")

local level = {}

function level.run(parsed: args.Parsed, settings: config.Config, picked: common.Picked): (number, string)
	local specs = picked.specs
	local workers = args.integer(parsed, "workers", settings.studio.workers, 1, 8)
	local timeout = args.integer(parsed, "timeout", settings.run.timeout, 10, 86400)
	local retries = args.integer(parsed, "retries", settings.run.retries, 0, 5)
	local grep = args.text(parsed, "grep")
	local grepInvert = args.text(parsed, "grep-invert")
	local executable = studio.find(args.text(parsed, "studio") or settings.studio.path)
	local keepLogs = parsed.flags.keep == true or settings.studio.keepLogs
	studio.headed = parsed.flags.headed == true or settings.studio.headed

	local started = os.clock()
	print(`Building the test place from {settings.project}...`)
	local measuring = common.measuring(parsed, settings)
	local prepared: prepare.Prepared = if measuring
		then prepare.files(settings.coverage.include, settings.coverage.exclude, settings.coverage.expressions)
		else {}
	local replace = common.studioSources(settings, prepared)
	local buildStarted = os.clock()
	local built = place.build(settings.project, settings.builder, specs, settings.runtime, replace)
	local placeBuild = os.clock() - buildStarted
	if measuring then
		print(`Measuring coverage in {built.instrumented} script{if built.instrumented == 1 then "" else "s"}`)
	end
	workers = math.min(workers, #specs)
	-- When a multiplayer test ends, Studio ends the test running in every other Studio on the
	-- machine too ("EndTestFromAction" in their logs), so side-by-side sessions cut each other
	-- short. shortcut: one at a time on a machine; lift this if Studio keeps its instances apart.
	if workers > 1 then
		print(
			`Running end-to-end files one at a time: Studio ends every Studio's test session when one ends, so {workers} workers would stop each other's (spread files over machines with --shard)`
		)
		workers = 1
	end
	print(
		`Running {#specs} spec file{if #specs == 1 then "" else "s"} with {workers} Studio instance{if workers
				== 1
			then ""
			else "s"} (runtime: {built.runtimeFrom})\n`
	)

	-- Network values a stopped run left applied in Studio (which keeps them across restarts):
	-- each launch puts them back first, until one says it did.
	local pending: { [string]: number }? = nil
	if fs.isFile(NETWORK_RESTORE) then
		local ok, decoded = pcall(serde.decode, "json" :: "json", fs.readFile(NETWORK_RESTORE))
		pending = if ok then decoded else nil
	end

	-- Studio stays open between a worker's files unless [studio] reuse is off (studio/host.luau).
	local studios = host.new(executable, keepLogs, settings.studio.reuse)

	-- One run of one spec file in its own test session.
	local function attempt(spec: discover.SpecFile, placeFile: string, worker: number): terminal.FileResult
		local saved, snapshotProblem = snapshots.read(spec.file)
		if not saved then
			return { file = spec.file, tests = {}, logs = {}, seconds = 0, error = snapshotProblem }
		end
		local fileStarted = os.clock()
		local outcome = host.run(studios, worker, placeFile, {
			file = spec.file,
			path = spec.path,
			grep = grep,
			grepInvert = grepInvert,
			names = if picked.names then picked.names[spec.file] else nil,
			coverage = measuring,
			trace = parsed.flags.trace == true or settings.run.trace == "on-failure",
			restoreNetwork = pending,
			snapshots = {
				saved = saved,
				update = parsed.flags["update-snapshots"] == true,
				ci = snapshots.ci(),
			},
		}, timeout)
		local posted = outcome.result
		if pending and ((posted and posted.networkReset) or boot.networkReset(outcome.log)) then
			pending = nil
		end
		-- Kept as the first values seen: a later stopped run would only record these again.
		pending = pending or boot.unrestoredNetwork(outcome.log)
		if pending then
			fs.writeFile(NETWORK_RESTORE, serde.encode("json", pending))
		elseif fs.isFile(NETWORK_RESTORE) then
			fs.removeFile(NETWORK_RESTORE)
		end
		local found = if posted then { posted } else boot.results(outcome.log)
		local timings =
			boot.timings(outcome.log, outcome.launchedAt, outcome.exitedAt, found[1] and found[1].marks or nil)
		local result: terminal.FileResult = found[1]
			or {
				file = spec.file,
				tests = {},
				seconds = os.clock() - fileStarted,
				logs = {},
				error = if outcome.timedOut
					then `timed out after {timeout}s (raise [run] timeout in playthrough.toml, or --timeout){studio.timeoutHint()}`
					else `Studio exited (code {outcome.code}) without a result; run with --keep and read the Studio log in {place.WORK}`,
			}
		result.file = spec.file
		result.timings = timings
		result.marks = nil
		result.networkReset = nil
		return result
	end

	local results: { terminal.FileResult } = {}
	local hits: Protocol.Coverage = {} -- from every attempt: a line run in any counts
	workerPool.run(workers, built.file, table.clone(specs), function(spec: discover.SpecFile, placeFile, worker)
		local tries: { terminal.FileResult } = {}
		repeat
			if #tries > 0 then
				print(terminal.retryLine(spec.file, #tries + 1, retries + 1))
			end
			local result = attempt(spec, placeFile, worker)
			table.insert(tries, result)
			if result.coverage then
				Protocol.mergeCoverage(hits, result.coverage)
			end
		until not attempts.failed(result) or #tries > retries
		local result = attempts.combine(tries)
		table.insert(results, result)
		terminal.printFile(result)
	end, function(queue)
		if settings.run.maxFailures > 0 and selection.failures(results) >= settings.run.maxFailures then
			return `  Stopped after {settings.run.maxFailures} failed tests ([run] maxFailures); {#queue} spec file(s) not run`
		end
		return nil
	end)

	-- The Studios quit while the report is written.
	local closing = true
	task.spawn(function()
		host.close(studios)
		closing = false
	end)

	-- Traces come from --trace or a spec's own trace option, so look for them either way.
	local page = traceReport.html(results)
	if page then
		fs.writeFile(traceReport.FILE, page)
		print(`\n  Trace of each failed test: {traceReport.FILE}`)
	end
	local code, index = common.finish(
		common.E2E,
		parsed,
		settings,
		results,
		os.clock() - started,
		if measuring then { prepared = prepared, hits = hits } else nil,
		{ workers = workers, retries = retries, shard = args.text(parsed, "shard"), placeBuild = placeBuild }
	)
	while closing do
		task.wait(0.05)
	end
	return code, index
end

return level
