--!strict
-- Runs the tests a spec collected: picks which run (only, skip, grep), runs each describe
-- block's beforeAll and afterAll around its tests, the test's fixtures, beforeEach and the test
-- inside one timeout, then afterEach and the fixtures' teardown, and records a result per test.
-- Fake timers go back to real time after each test, and mocks to what they were before it. The same scheduler runs end-to-end specs on
-- the Studio server and unit specs in Lune; what differs (threads, frames, the clock) is injected.
-- Pure.

local Expect = require("../Assertions/Expect")
local Fixtures = require("./Fixtures")
local Mock = require("../Doubles/Mock")
local Protocol = require("../Protocol")
local Snapshots = require("../Assertions/Snapshots")
local Spec = require("./Spec")
local Timers = require("../Doubles/Timers")

local Runner = {}

Runner.DEFAULT_TIMEOUT = 30

-- What a host gives the runner to run code on its own thread and wait for it.
export type Scheduler = {
	spawn: (fn: () -> ()) -> thread,
	cancel: (thread: thread) -> (),
	step: () -> (), -- yields one frame
	clock: () -> number,
}

export type Caught = { problem: any, trace: string }

export type Options = {
	scheduler: Scheduler,
	context: any, -- what every test and hook receives: the session, or nothing in a unit spec
	timeout: number?, -- seconds per test and per hook
	grep: string?, -- run only tests whose full name contains this, case ignored
	grepInvert: string?, -- leave out tests whose full name contains this, case ignored
	names: { string }?, -- run only the tests with these exact full names (one test, or the failed ones)
	chunkName: string?, -- the spec's chunk name in tracebacks, to find the failing line
	snapshots: Snapshots.Options?, -- the spec's saved snapshots, for toMatchSnapshot
	onTestStart: ((case: Spec.TestCase, result: Protocol.TestResult) -> ())?,
	onTestEnd: ((case: Spec.TestCase, result: Protocol.TestResult) -> ())?,
}

-- Calls fn, catching an error with its traceback.
function Runner.protect(fn: () -> ()): (boolean, Caught?)
	local caught: Caught? = nil
	local ok = xpcall(fn, function(problem)
		caught = { problem = problem, trace = debug.traceback(nil, 2) }
		return nil
	end)
	return ok, caught
end

-- A failure's message and the screen it carries; a Lua error keeps its traceback, down to the
-- spec's own frames (`chunkName`): the runner's frames below them say nothing about the failure.
function Runner.describe(caught: Caught, chunkName: string?): (string, string?)
	local problem = caught.problem
	if Expect.isFailure(problem) then
		return problem.message, problem.snapshot
	end
	local trace = caught.trace
	local lines = string.split(trace, "\n")
	for index = #lines, 1, -1 do
		if chunkName and string.find(lines[index], chunkName, 1, true) then
			trace = table.concat(lines, "\n", 1, index)
			break
		end
	end
	return `{tostring(problem)}\n{trace}`, nil
end

-- The last line of `chunkName` in a traceback: the line in the test's own body a failure came
-- from (a helper in the spec that failed is above it).
function Runner.lineIn(trace: string, chunkName: string): number?
	local escaped = string.gsub(chunkName, "%p", "%%%0")
	local last = nil
	for line in string.gmatch(trace, "[^\n]+") do
		last = string.match(line, `{escaped}:(%d+)`) or last
	end
	return tonumber(last)
end

-- Runs fn on its own thread for at most `timeout` seconds.
function Runner.withTimeout(scheduler: Scheduler, fn: () -> (), timeout: number): (boolean, Caught?)
	local finished = false
	local ok, caught = true, nil
	local thread = scheduler.spawn(function()
		ok, caught = Runner.protect(fn)
		finished = true
	end)
	local deadline = scheduler.clock() + timeout
	while not finished and scheduler.clock() < deadline do
		scheduler.step()
	end
	if not finished then
		pcall(scheduler.cancel, thread)
		return false, { problem = { playthroughFailure = true, message = `timed out after {timeout}s` }, trace = "" }
	end
	return ok, caught
end

-- Whether a test runs: nothing on its way up is skipped, it or a block around it is `only` when
-- anything in the file is, and its full name matches grep and not grepInvert. Given `names`, exactly
-- those run.
function Runner.selects(
	collected: Spec.Collected,
	case: Spec.TestCase,
	grep: string?,
	names: { string }?,
	grepInvert: string?
): boolean
	if names then
		-- Named tests run even beside an only: they were asked for by name. A skip still holds.
		if not table.find(names, case.name) or case.options.skip then
			return false
		end
		for _, scope in Spec.chain(case.scope) do
			if scope.skip then
				return false
			end
		end
		return true
	end
	local anyOnly = false
	for _, other in collected.tests do
		for _, scope in Spec.chain(other.scope) do
			anyOnly = anyOnly or scope.only
		end
		anyOnly = anyOnly or other.options.only == true
	end
	local only = case.options.only == true
	for _, scope in Spec.chain(case.scope) do
		if scope.skip then
			return false
		end
		only = only or scope.only
	end
	if case.options.skip or (anyOnly and not only) then
		return false
	end
	local name = string.lower(case.name)
	-- `|` separates alternatives: "@slow|@perf" matches either.
	local function matches(text: string): boolean
		for _, part in string.split(string.lower(text), "|") do
			if part ~= "" and string.find(name, part, 1, true) then
				return true
			end
		end
		return false
	end
	return (grep == nil or matches(grep)) and (grepInvert == nil or not matches(grepInvert))
end

local function newResult(case: Spec.TestCase): Protocol.TestResult
	return { name = case.name, status = "passed", seconds = 0, steps = {}, logs = {} }
end

-- Runs every test of a collected spec, in order, and returns their results and, given
-- `snapshots`, what the spec's snapshot file should hold for the snapshots its tests checked.
function Runner.run(collected: Spec.Collected, options: Options): ({ Protocol.TestResult }, { [string]: string }?)
	local scheduler = options.scheduler
	local timeout = options.timeout or Runner.DEFAULT_TIMEOUT
	local context = options.context
	local results = {}
	local outerSnapshots = Snapshots.begin(options.snapshots)

	local function runHook(hook: Spec.Hook, limit: number): (boolean, Caught?)
		return Runner.withTimeout(scheduler, function()
			hook(context)
		end, limit)
	end

	-- The blocks entered so far, outermost first, and the beforeAll failure of each.
	local open: { Spec.Scope } = {}
	local broken: { [Spec.Scope]: string } = {}

	local function leave(depth: number)
		while #open > depth do
			local scope = table.remove(open) :: Spec.Scope
			for _, hook in scope.afterAll do
				runHook(hook, timeout)
			end
		end
	end

	local function enter(chain: { Spec.Scope })
		local shared = 0
		while shared < #open and open[shared + 1] == chain[shared + 1] do
			shared += 1
		end
		leave(shared)
		for index = shared + 1, #chain do
			local scope = chain[index]
			table.insert(open, scope)
			local parent = open[index - 1]
			local problem = parent and broken[parent]
			if not problem then
				for _, hook in scope.beforeAll do
					local ok, caught = runHook(hook, timeout)
					if not ok and caught then
						problem = `beforeAll failed: {(Runner.describe(caught))}`
						break
					end
				end
			end
			broken[scope] = problem
		end
	end

	for _, case in collected.tests do
		local result = newResult(case)
		table.insert(results, result)
		if not Runner.selects(collected, case, options.grep, options.names, options.grepInvert) then
			result.status = "skipped"
			continue
		end
		local chain = Spec.chain(case.scope)
		enter(chain)
		local problem = broken[chain[#chain]]
		if problem then
			result.status = "failed"
			result.error = problem
			continue
		end
		if options.onTestStart then
			options.onTestStart(case, result)
		end
		local limit = case.options.timeout or timeout
		local started = scheduler.clock()
		Snapshots.startTest(case.name)
		-- A test of a test.extend receives its fixtures, with the context showing through.
		local fixtures = if case.fixtures then Fixtures.new(case.fixtures, context, scheduler) else nil
		local argument = if fixtures then fixtures.argument else context
		-- Each test gets its own list; the outer one comes back after (a runner can run in a test).
		local outerSoft = Expect.softFailures
		Expect.softFailures = {}
		local outerMocks = Mock.startTest()
		local ok, caught = Runner.withTimeout(scheduler, function()
			if fixtures then
				fixtures.setUp()
			end
			for _, scope in chain do
				for _, hook in scope.beforeEach do
					hook(argument)
				end
			end
			case.fn(argument)
		end, limit)
		for index = #chain, 1, -1 do
			for _, hook in chain[index].afterEach do
				local hookOk, hookCaught = Runner.withTimeout(scheduler, function()
					hook(argument)
				end, limit)
				if ok and not hookOk then
					ok, caught = hookOk, hookCaught
				end
			end
		end
		if fixtures then
			local tornDown, tornCaught = Runner.withTimeout(scheduler, fixtures.teardown, limit)
			if ok and not tornDown then
				ok, caught = tornDown, tornCaught
			end
		end
		local unused = Mock.endTest(outerMocks)
		if ok and unused then
			ok, caught = false, { problem = { playthroughFailure = true, message = unused }, trace = "" }
		end
		Timers.useReal()
		result.seconds = scheduler.clock() - started
		local soft = Expect.softFailures
		Expect.softFailures = outerSoft
		local softText: string? = nil
		if #soft > 0 then
			local messages = {}
			for _, entry in soft do
				table.insert(messages, entry.message)
			end
			softText = table.concat(messages, "\n")
		end
		if not ok and caught then
			result.status = "failed"
			result.error, result.snapshot = Runner.describe(caught, options.chunkName)
			result.line = if options.chunkName then Runner.lineIn(caught.trace, options.chunkName) else nil
			if softText then
				result.error = `{softText}\n{result.error}`
			end
		elseif softText then
			result.status = "failed"
			result.error = softText
			result.snapshot = soft[1].snapshot
			result.line = if options.chunkName then Runner.lineIn(soft[1].trace, options.chunkName) else nil
		end
		if options.onTestEnd then
			options.onTestEnd(case, result)
		end
	end
	leave(0)
	return results, Snapshots.finish(outerSnapshots)
end

return Runner
