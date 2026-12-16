--!strict
-- The integration level: a batch of spec files runs in one Run session (the server alone, no
-- players), one file after another, through the Runner unit specs use. Playthrough's specs,
-- Jest-Lua's (tests registered as the module loads) and TestEZ's (a module that returns a
-- function) are told apart as `playthrough test` tells them apart in Lune.
--
-- Each file's result is printed to Studio's log the moment the file ends, so a file that brings
-- the session down loses only itself: the command line reads what came out and starts a new
-- session for the files left.

local HttpService = game:GetService("HttpService")
local StudioTestService = game:GetService("StudioTestService")
local DataStores = require("./DataStores")
local Logs = require("./Logs")
local Protocol = require("../Shared/Protocol")
local Runner = require("../Shared/Spec/Runner")
local Session = require("./Session")
local Spec = require("../Shared/Spec/Spec")
local TestEZ = require("../Shared/Spec/TestEZ")

local Integration = {}

Integration.DEFAULT_FILE_TIMEOUT = 300

-- `path` is below the mounted root; `game`, when set, is where the game itself builds the file.
export type FileRequest = { file: string, path: { string }, game: { string }?, names: { string }?, snapshots: any? }

export type Request = {
	files: { FileRequest },
	grep: string?,
	grepInvert: string?,
	coverage: boolean?,
	retries: number?,
	maxFailures: number?, -- failed tests after which no more files start; 0 or nil never
	timeout: number?, -- seconds per spec file, its retries included
}

-- Prints a value for the command line, in numbered chunks (see Protocol.RESULT_MARKER).
function Integration.emit(value: any)
	local text = HttpService:JSONEncode(value)
	local size = Protocol.RESULT_CHUNK
	local count = math.max(1, math.ceil(#text / size))
	for index = 1, count do
		print(`{Protocol.RESULT_MARKER}{index}/{count} {string.sub(text, (index - 1) * size + 1, index * size)}`)
	end
end

-- The same rule as the command line's retries: the file did not run, or a test failed.
local function failures(result: Protocol.FileResult): number
	local count = if result.error then 1 else 0
	for _, test in result.tests do
		if test.status == "failed" then
			count += 1
		end
	end
	return count
end

-- Loads a spec module and collects its tests, with the spec's options; or why it cannot run.
function Integration.load(module: ModuleScript): (Spec.Collected?, Spec.Options?, string?)
	-- Inside a collection, so a Jest-Lua file's tests are collected as it loads.
	local definition: any = nil
	local jestFile = Spec.define(function()
		definition = (require :: any)(module)
	end)
	local loaded, jestTests = pcall(Spec.collect, jestFile)
	if not loaded then
		return nil, nil, `the spec failed to load: {jestTests}`
	elseif type(definition) == "table" and definition.kind == "PlaythroughSpec" then
		local options: Spec.Options = definition.options
		if (options.clients or 0) > 0 then
			return nil,
				nil,
				`integration specs run on a server with no players, and this one asks for clients = {options.clients}: move it to the end-to-end specs (*.e2e.luau in [run] specs), or drop clients`
		end
		local collected, tests = pcall(definition.collect or Spec.collect, definition)
		if not collected then
			return nil, nil, `the spec body failed: {tests}`
		end
		return tests, options, nil
	elseif type(definition) == "function" then
		-- Its describe is the file's name without .spec, as TestEZ names it.
		local name = string.gsub(module.Name, "%.spec$", "")
		local testEZFile = Spec.define(function()
			TestEZ.load(name, definition)
		end)
		local collected, tests = pcall(Spec.collect, testEZFile)
		if not collected then
			return nil, nil, `the spec body failed: {tests}`
		end
		return tests, {}, nil
	elseif definition ~= nil then
		return nil, nil, "the spec module does not return Playthrough.spec(...)"
	end
	return jestTests, {}, nil
end

-- Runs one file, again after a failure up to `retries` times; a result per attempt.
local function runFile(
	root: Instance,
	request: FileRequest,
	args: Request,
	session: Session.Session,
	logs: Logs.Logs,
	scheduler: Runner.Scheduler
): { Protocol.FileResult }
	local function fresh(): Protocol.FileResult
		table.clear(logs.entries)
		return { file = request.file, tests = {}, logs = {}, seconds = 0 }
	end
	local node: Instance? = if request.game then game else root
	for _, name in request.game or request.path do
		node = if node then node:FindFirstChild(name) else nil
	end
	local result = fresh()
	if not node or not node:IsA("ModuleScript") then
		result.error = "the spec module is missing from the test place"
		return { result }
	end
	local module = node :: ModuleScript
	-- Every file starts from its own saves, though the server and the game's memory are shared.
	DataStores.reseed(nil)
	local started = os.clock()
	local tests, options, problem = Integration.load(module)
	if not tests or not options then
		result.error = problem
		result.seconds = os.clock() - started
		return { result }
	end
	session._actionTimeout = options.actionTimeout or 5
	local attempts = {}
	repeat
		if #attempts > 0 then
			result = fresh()
		end
		DataStores.reseed(options.dataStores)
		local attemptStarted = os.clock()
		local logsBefore = 0
		result.tests, result.snapshots = Runner.run(tests, {
			scheduler = scheduler,
			context = session,
			timeout = options.timeout,
			grep = args.grep,
			grepInvert = args.grepInvert,
			names = if type(request.names) == "table" then request.names else nil,
			chunkName = module:GetFullName(),
			snapshots = if type(request.snapshots) == "table" then request.snapshots else nil,
			onTestStart = function(_, test)
				session._steps = test.steps
				logsBefore = #logs.entries
			end,
			onTestEnd = function(_, test)
				table.move(logs.entries, logsBefore + 1, #logs.entries, 1, test.logs)
				local gameError = if options.failOnErrors and test.status == "passed"
					then Logs.firstGameError(test.logs)
					else nil
				if gameError then
					test.status = "failed"
					test.error = `the game logged an error ({gameError.source}): {gameError.message}`
				end
			end,
		})
		result.logs = table.clone(logs.entries)
		result.seconds = os.clock() - attemptStarted
		table.insert(attempts, result)
	until failures(result) == 0 or #attempts > (args.retries or 0)
	return attempts
end

-- Entry point, from the server harness, when the session's arguments ask for integration specs.
function Integration.run(folder: Instance, args: Request, scheduler: Runner.Scheduler)
	local root = folder:WaitForChild(Protocol.ROOT)
	local logs = Logs.start()
	-- Tests get a session without players: waitFor, step and dataStore work as end-to-end.
	local session = Session.new(Instance.new("RemoteEvent"), {}, logs.add)
	local timeout = args.timeout or Integration.DEFAULT_FILE_TIMEOUT
	local failedTests, ran = 0, 0
	for _, request in args.files do
		if (args.maxFailures or 0) > 0 and failedTests >= (args.maxFailures :: number) then
			break
		end
		ran += 1
		local attempts: { Protocol.FileResult }? = nil
		local finished, caught = Runner.withTimeout(scheduler, function()
			attempts = runFile(root, request, args, session, logs, scheduler)
		end, timeout)
		if not attempts then
			Spec.abandon()
			local message = if caught then Runner.describe(caught) else "stopped"
			attempts = {
				{
					file = request.file,
					tests = {},
					logs = table.clone(logs.entries),
					seconds = timeout,
					error = if finished
						then message
						else `{message} ([integration] timeout); the session went on with the next file`,
				},
			}
		end
		for _, result in attempts :: { Protocol.FileResult } do
			Integration.emit(result)
		end
		local list = attempts :: { Protocol.FileResult }
		failedTests += failures(list[#list])
	end
	Protocol.mark("tests")
	local coverage = nil
	if args.coverage then
		-- selene: allow(global_usage) -- instrumented code counts into _G, shared by every script
		coverage = Protocol.encodeCoverage((_G :: any)[Protocol.COVERAGE_GLOBAL] or {})
	end
	StudioTestService:EndTest({ done = true, ran = ran, coverage = coverage })
end

return Integration
