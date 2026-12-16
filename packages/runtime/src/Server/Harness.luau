--!strict
-- Server harness: runs one spec file in a Studio multiplayer test. It opens the channel, loads
-- the spec, waits for its players, runs its tests through the shared Runner, and hands the
-- result back to the command line through StudioTestService:EndTest.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StudioTestService = game:GetService("StudioTestService")
local Budgets = require("../Shared/Assertions/Budgets")
local Logs = require("./Logs")
local Protocol = require("../Shared/Protocol")
local Runner = require("../Shared/Spec/Runner")
local Session = require("./Session")
local Spec = require("../Shared/Spec/Spec")
local Survey = require("../Roblox/Survey")

local Harness = {}

local DEFAULT_ACTION_TIMEOUT = 5
local SPEC_TIMEOUT = 10 -- seconds to wait for the spec module to replicate into the folder

local scheduler: Runner.Scheduler = {
	spawn = function(fn)
		return task.spawn(fn)
	end,
	cancel = function(thread)
		task.cancel(thread)
	end,
	step = function()
		RunService.Heartbeat:Wait()
	end,
	clock = os.clock,
}

-- Every counter instrumented code kept, on the server and on each client still in the test.
local function collectCoverage(session: Session.Session): Protocol.EncodedCoverage
	local merged: Protocol.Coverage = {}
	-- selene: allow(global_usage) -- instrumented code counts into _G, shared by every script
	Protocol.mergeCoverage(merged, Protocol.encodeCoverage((_G :: any)[Protocol.COVERAGE_GLOBAL] or {}))
	for _, client in session.clients do
		local ok, encoded = pcall(session._send, session, client, "coverage", {})
		if ok then
			Protocol.mergeCoverage(merged, encoded)
		end
	end
	return Protocol.encodeCoverage(merged)
end

local function resolve(root: Instance, path: { string }): Instance
	local node = root
	for _, name in path do
		node = node:WaitForChild(name, SPEC_TIMEOUT) :: Instance
		assert(node, `spec path {table.concat(path, "/")} is missing from the place`)
	end
	return node
end

-- Entry point. `folder` is ReplicatedStorage.Playthrough; the command line passes the spec to
-- run in the test's arguments.
function Harness.run(folder: Instance)
	local args = StudioTestService:GetTestArgs()
	if type(args) ~= "table" or args.playthrough ~= true then
		return
	end
	Protocol.mark("server")
	-- The game's own server scripts start in the same frame as this one, in no set order: one
	-- Heartbeat lets each run to its first yield, so specs (and coverage) see the game booted.
	RunService.Heartbeat:Wait()
	if args.integration == true then
		require("./Integration").run(folder, args, scheduler)
		return
	end
	local started = os.clock()
	local logs = Logs.start()
	local result: Protocol.FileResult = { file = args.file, tests = {}, logs = logs.entries, seconds = 0 }
	local function finish()
		result.seconds = os.clock() - started
		result.marks = Protocol.marks
		StudioTestService:EndTest(result)
	end

	local channel = Instance.new("RemoteEvent")
	channel.Name = Protocol.CHANNEL
	local session = Session.new(channel, args.spec, logs.add, logs.entries)
	channel.Parent = folder

	-- `playthrough survey`: no spec, one player; what the game has, on the server and on its screen.
	if args.survey == true then
		local joined, problem: any = pcall(session.waitForClients, session, 1, Session.JOIN_TIMEOUT)
		if not joined then
			result.error = tostring(problem)
			return finish()
		end
		local ignore: { Instance } = { folder }
		for _, player in Players:GetPlayers() do
			if player.Character then
				table.insert(ignore, player.Character)
			end
		end
		local screenOk, screen = pcall(session._send, session, session.clients[1], "survey", {}, 30)
		result.survey = {
			world = Survey.world(game, ignore),
			screen = if screenOk then screen else nil,
			screenError = if screenOk then nil else tostring(screen),
		}
		return finish()
	end

	local module = resolve(folder:WaitForChild(Protocol.ROOT), args.spec)
	local loaded, definition = pcall(require, module)
	if not loaded or type(definition) ~= "table" or definition.kind ~= "PlaythroughSpec" then
		result.error = if loaded
			then "the spec module does not return Playthrough.spec(...)"
			else `the spec failed to load: {definition}`
		return finish()
	end
	local options: Spec.Options = definition.options
	folder:SetAttribute(Protocol.SHOW_CHAT, options.showChat == true)
	folder:SetAttribute(Protocol.RECORD_REMOTES, options.recordRemotes ~= false)
	session._actionTimeout = options.actionTimeout or DEFAULT_ACTION_TIMEOUT
	-- The definition's own collect: the spec may have required a different copy of the runtime.
	local collectedOk, collected = pcall(definition.collect or Spec.collect, definition)
	if not collectedOk then
		result.error = `the spec body failed: {collected}`
		return finish()
	end

	local joined, joinProblem: any = pcall(session.waitForClients, session, options.clients or 1, Session.JOIN_TIMEOUT)
	if not joined then
		result.error = tostring(joinProblem)
		return finish()
	end

	Protocol.mark("joined")
	if options.recordRemotes ~= false then
		session:startRecording()
	end

	-- A spec's own trace option, or --trace on the command line for every spec.
	local tracing = options.trace == true or args.trace == true
	local logsBefore = 0
	result.tests, result.snapshots = Runner.run(collected, {
		scheduler = scheduler,
		context = session,
		timeout = options.timeout,
		grep = args.grep,
		grepInvert = args.grepInvert,
		names = if type(args.names) == "table" then args.names else nil,
		chunkName = module:GetFullName(),
		snapshots = if type(args.snapshots) == "table" then args.snapshots else nil,
		onTestStart = function(_, test)
			session._steps = test.steps
			session._testStarted = workspace:GetServerTimeNow()
			session._handedOut = {}
			Budgets.start(session, options.budgets)
			session._trace = if tracing then {} else nil
			session._traceDropped = 0
			session._traceStarted = os.clock()
			logsBefore = #logs.entries
		end,
		onTestEnd = function(_, test)
			table.move(logs.entries, logsBefore + 1, #logs.entries, 1, test.logs)
			Budgets.finish(session, options.budgets, test)
			local gameError = if options.failOnErrors and test.status == "passed"
				then Logs.firstGameError(test.logs)
				else nil
			if gameError then
				test.status = "failed"
				test.error = `the game logged an error ({gameError.source}): {gameError.message}`
			end
			-- Kept only for a failure: a passing test's trace would only make the result large.
			if session._trace and test.status == "failed" then
				test.trace = session._trace
				test.traceDropped = if session._traceDropped > 0 then session._traceDropped else nil
			end
			session._trace = nil
		end,
	})
	Protocol.mark("tests")
	if args.coverage then
		result.coverage = collectCoverage(session)
	end
	finish()
end

return Harness
