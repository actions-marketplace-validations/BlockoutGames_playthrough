--!strict
-- Runs unit spec files (*.spec.luau) in Lune with the same Spec and Runner the Studio harness
-- uses, so `spec`, `describe`, `test`, hooks, only/skip, grep and timeouts behave the same in a
-- unit spec as in an end-to-end one. The tests receive no session.
--
-- A file that returns nothing is a Jest-Lua spec: it registers its tests as it loads, with
-- Jest's globals (Shared/Spec/Jest.luau) in scope, so it is loaded inside a collection. A file
-- that returns a function is a TestEZ spec: Shared/Spec/TestEZ.luau runs it with TestEZ's globals.

local task = require("@lune/task")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local Runner = require("../../../runtime/src/Shared/Spec/Runner")
local Spec = require("../../../runtime/src/Shared/Spec/Spec")
local attempts = require("../report/attempts")
local discover = require("../specs/discover")
local loader = require("./loader")
local selection = require("../specs/selection")
local snapshotFiles = require("../specs/snapshots")
local sourcemap = require("./sourcemap")
local stage = require("./stage")

local unit = {}

export type Options = {
	runtime: string,
	runtimeFiles: { [string]: string }?,
	grep: string?,
	grepInvert: string?,
	names: { [string]: { string } }?, -- file -> the only tests to run in it
	replace: { [string]: string }?, -- instrumented sources, with --coverage
	globals: { [any]: any }?, -- the shared `_G`, where coverage counters land
	tree: sourcemap.Tree?, -- the project's sourcemap, for specs that require by instance
	treeProblem: string?,
	updateSnapshots: boolean?, -- rewrite snapshots that do not match
	ci: boolean?, -- a missing snapshot fails instead of being written
	retries: number?, -- times a failed file runs again ([unit] retries)
	maxFailures: number?, -- stop starting files after this many failed tests; 0 or nil never
	onRetry: ((file: string, attempt: number, total: number) -> ())?,
	environment: { [string]: any }?, -- globals every loaded module gets: list's print and warn
}

local scheduler: Runner.Scheduler = {
	spawn = function(fn)
		return task.spawn(fn)
	end,
	cancel = function(thread)
		task.cancel(thread)
	end,
	step = function()
		task.wait()
	end,
	clock = os.clock,
}

type Environment = { modules: loader.Loader, runner: any, spec: any, jestGlobals: any, testEZ: any }

-- One loader for the whole run, so modules load once, and the runtime's own Runner and Spec.
local function environment(options: Options): Environment
	local modules: loader.Loader
	local globals = options.globals or {}
	-- Playthrough.backstage: each stage gets the run's sources (instrumented with --coverage) and _G.
	globals[Protocol.BACKSTAGE_GLOBAL] = table.freeze({
		cloud = stage.cloud,
		backstage = function(given: any, Mock: any, Timers: any): any
			return stage.new({
				runtime = options.runtime,
				runtimeFiles = options.runtimeFiles,
				replace = options.replace,
				globals = globals,
				tree = options.tree,
				treeProblem = options.treeProblem,
				stubs = modules.stubbed,
			}, given, Mock, Timers)
		end,
	})
	local function fromRuntime(path: string, fallback: any): any
		local found, value = pcall(modules.require, `{options.runtime}/{path}`)
		return if found then value else fallback
	end
	modules = loader.new({
		runtime = options.runtime,
		runtimeFiles = options.runtimeFiles,
		replace = options.replace,
		globals = globals,
		tree = options.tree,
		treeProblem = options.treeProblem,
		environment = options.environment,
		jest = function()
			return modules.require(`{options.runtime}/Shared/Spec/Jest.luau`)
		end,
		testEZ = function()
			return modules.require(`{options.runtime}/Shared/Spec/TestEZ.luau`)
		end,
		timers = function()
			return fromRuntime("Shared/Doubles/Timers.luau", nil)
		end,
	})
	-- Playthrough.mock(path): the first mock in a spec file gives the file modules of its own.
	globals[Protocol.MOCK_GLOBAL] = table.freeze({
		require = function(path: string): any
			modules.isolate()
			return modules.require(path)
		end,
		mock = function(path: string, value: any): () -> ()
			modules.isolate()
			return modules.mock(path, value)
		end,
		global = function(name: string, value: any): () -> ()
			modules.isolate()
			return modules.global(name, value)
		end,
	})
	-- The Runner of the runtime the specs load, not the CLI's own copy: they must share one
	-- Expect, whose soft failures the Runner collects. The CLI's copy is the fallback for a runtime
	-- path with no Shared/Spec/Runner (the specs then fail to load on their own).
	return {
		modules = modules,
		runner = fromRuntime("Shared/Spec/Runner.luau", Runner),
		spec = fromRuntime("Shared/Spec/Spec.luau", Spec),
		jestGlobals = fromRuntime("Shared/Spec/Jest.luau", nil),
		testEZ = fromRuntime("Shared/Spec/TestEZ.luau", nil),
	}
end

-- Loads one file and collects its tests: the tests and the spec's timeout, or why it did not load.
local function collect(env: Environment, file: discover.SpecFile): (any, number?, string?)
	-- Loaded inside a collection, so a Jest-Lua file's tests are collected as it loads.
	local definition: any = nil
	local jestFile = env.spec.define(function()
		definition = env.modules.require(file.file, env.jestGlobals)
	end)
	local loaded, jestTests = pcall(jestFile.collect, jestFile)
	if not loaded then
		return nil, nil, `the spec failed to load: {jestTests}`
	elseif type(definition) == "table" and definition.kind == "PlaythroughSpec" then
		local collected, tests = pcall(definition.collect, definition)
		if not collected then
			return nil, nil, `the spec body failed: {tests}`
		end
		return tests, definition.options.timeout, nil
	elseif type(definition) == "function" and env.testEZ then
		-- Its describe is the file's name without .spec, as TestEZ names it.
		local name = string.gsub(string.match(file.file, "([^/]+)%.luau?$") or file.file, "%.spec$", "")
		local testEZFile = env.spec.define(function()
			env.testEZ.load(name, definition)
		end)
		local collected, tests = pcall(testEZFile.collect, testEZFile)
		if not collected then
			return nil, nil, `the spec body failed: {tests}`
		end
		return tests, nil, nil
	elseif definition ~= nil then
		return nil, nil, "the spec module does not return Playthrough.spec(...)"
	end
	return jestTests, nil, nil
end

-- Runs each file in order.
function unit.run(
	specs: { discover.SpecFile },
	options: Options,
	onFile: ((Protocol.FileResult) -> ())?
): { Protocol.FileResult }
	local env = environment(options)
	local function runFile(file: discover.SpecFile): Protocol.FileResult
		local started = os.clock()
		local result: Protocol.FileResult = { file = file.file, tests = {}, logs = {}, seconds = 0 }
		local tests, timeout, problem = collect(env, file)
		local saved, snapshotProblem = snapshotFiles.read(file.file)
		if problem or snapshotProblem then
			result.error = problem or snapshotProblem
		else
			result.tests, result.snapshots = env.runner.run(tests, {
				scheduler = scheduler,
				context = nil,
				timeout = timeout,
				grep = options.grep,
				grepInvert = options.grepInvert,
				names = if options.names then options.names[file.file] else nil,
				chunkName = file.file,
				snapshots = { saved = saved, update = options.updateSnapshots, ci = options.ci },
			})
		end
		result.seconds = os.clock() - started
		env.modules.restore(file.file)
		return result
	end
	local retries = options.retries or 0
	local results = {}
	for _, file in specs do
		if (options.maxFailures or 0) > 0 and selection.failures(results) >= (options.maxFailures :: number) then
			break
		end
		local tries: { Protocol.FileResult } = {}
		repeat
			if #tries > 0 and options.onRetry then
				options.onRetry(file.file, #tries + 1, retries + 1)
			end
			table.insert(tries, runFile(file))
		until not attempts.failed(tries[#tries]) or #tries > retries
		local result = attempts.combine(tries)
		table.insert(results, result)
		if onFile then
			onFile(result)
		end
	end
	return results
end

export type Listed = { name: string, line: number?, skip: boolean }

-- Each file's tests without running them, for `playthrough list`: an end-to-end spec loads in
-- Lune as well, since only its test bodies touch the engine.
function unit.list(
	specs: { discover.SpecFile },
	options: Options
): { { file: string, tests: { Listed }, error: string? } }
	local env = environment(options)
	local out = {}
	for _, file in specs do
		local tests, _, problem = collect(env, file)
		env.modules.restore(file.file)
		local listed: { Listed } = {}
		for _, case in (if problem then {} else tests.tests) :: { Spec.TestCase } do
			local skipped = case.options.skip == true
			local scope: Spec.Scope? = case.scope
			while scope and not skipped do
				skipped = scope.skip
				scope = scope.parent
			end
			table.insert(listed, { name = case.name, line = case.line, skip = skipped })
		end
		table.insert(out, { file = file.file, tests = listed, error = problem })
	end
	return out
end

return unit
