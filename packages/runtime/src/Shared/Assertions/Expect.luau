--!strict
-- expect(value): matchers for plain values, checked at once, and for locators, sent to the
-- client and retried there until they pass or the action timeout runs out (like Playwright's
-- web-first assertions). `expect.poll(fn)` retries a server-side read the same way.
-- No Roblox APIs here except through the locator and the injected clock, so Lune tests it.

local Locator = require("../Locator")
local Mock = require("../Doubles/Mock")
local Snapshots = require("./Snapshots")
local Values = require("./Values")

local Expect = {}

-- The clock poll uses; the server runner leaves the default, Lune specs swap it.
Expect.clock = {
	now = os.clock,
	wait = function(seconds: number)
		task.wait(seconds)
	end,
}

-- Fails the running test with a message (and the screen, when a client sent one); the report
-- shows it without a stack trace.
local function fail(message: string, snapshot: string?): never
	error({ playthroughFailure = true, message = message, snapshot = snapshot }, 0)
end

Expect.fail = fail

-- Whether an error came from a failed expectation (shown without a stack) or from the test's code.
local function isFailure(problem: any): boolean
	return type(problem) == "table" and problem.playthroughFailure == true
end

Expect.isFailure = isFailure

-- Soft assertions (expect.soft) record their failures here instead of stopping the test; the
-- runner gives each test a fresh list and fails the test at its end with every entry.
export type SoftFailure = { message: string, snapshot: string?, trace: string }
Expect.softFailures = {} :: { SoftFailure }

local function failOrRecord(soft: boolean, message: string, snapshot: string?)
	if soft then
		table.insert(Expect.softFailures, { message = message, snapshot = snapshot, trace = debug.traceback() })
	else
		fail(message, snapshot)
	end
end

-- Each value matcher returns (pass, message when it fails without `never`, message with `never`).
type Matcher = (actual: any, ...any) -> (boolean, string, string)

local function described(actual: any): string
	return Values.format(actual)
end

-- The calls a mock recorded; errors when `actual` is not a mock.
local function callsOf(actual: any, matcher: string): { { any } }
	local mock = Mock.lookup(actual)
	if not mock then
		error(`{matcher} expects a mock function (jest.fn()), got {described(actual)}`, 0)
	end
	return mock.mock.calls
end

local function verifyAll(calls: { { any } })
	for _, call in calls do
		Mock.verify(call :: any)
	end
end

local function listed(calls: { { any } }): string
	local shown = {}
	for index, call in calls do
		if index > 5 then
			table.insert(shown, `... {#calls - 5} more`)
			break
		end
		table.insert(shown, Values.format(call))
	end
	return if #calls == 0 then "no calls" else table.concat(shown, ", ")
end

-- The value at a path of keys ("a.b" or { "a", "b" }); found is false when a key is missing.
local function walk(value: any, path: string | { any }): (boolean, any)
	local keys: { any } = if type(path) == "table" then path else string.split(path, ".")
	local node = value
	for _, key in keys do
		if type(node) ~= "table" then
			return false, nil
		end
		local child = node[key]
		if child == nil and type(key) == "string" then
			child = node[tonumber(key) or key]
		end
		if child == nil then
			return false, nil
		end
		node = child
	end
	return true, node
end

local valueMatchers: { [string]: Matcher } = {
	toBe = function(actual, expected)
		return Values.same(actual, expected),
			`expected {described(actual)} to be {Values.format(expected)}`,
			`expected {described(actual)} not to be {Values.format(expected)}`
	end,
	toEqual = function(actual, expected)
		local difference = Values.diff(actual, expected)
		return difference == nil,
			`not equal: {difference}`,
			`expected {described(actual)} not to equal {Values.format(expected)}`
	end,
	toBeTruthy = function(actual)
		return actual ~= nil and actual ~= false,
			`expected {described(actual)} to be truthy`,
			`expected {described(actual)} to be falsy`
	end,
	toBeFalsy = function(actual)
		return actual == nil or actual == false,
			`expected {described(actual)} to be falsy`,
			`expected {described(actual)} to be truthy`
	end,
	toBeNil = function(actual)
		return actual == nil, `expected {described(actual)} to be nil`, `expected a value, got nil`
	end,
	toBeGreaterThan = function(actual, expected)
		return type(actual) == "number" and actual > expected,
			`expected {described(actual)} > {expected}`,
			`expected {described(actual)} <= {expected}`
	end,
	toBeGreaterThanOrEqual = function(actual, expected)
		return type(actual) == "number" and actual >= expected,
			`expected {described(actual)} >= {expected}`,
			`expected {described(actual)} < {expected}`
	end,
	toBeLessThan = function(actual, expected)
		return type(actual) == "number" and actual < expected,
			`expected {described(actual)} < {expected}`,
			`expected {described(actual)} >= {expected}`
	end,
	toBeLessThanOrEqual = function(actual, expected)
		return type(actual) == "number" and actual <= expected,
			`expected {described(actual)} <= {expected}`,
			`expected {described(actual)} > {expected}`
	end,
	toBeCloseTo = function(actual, expected, places)
		local tolerance = 10 ^ -(places or 2) / 2
		return type(actual) == "number" and math.abs(actual - expected) < tolerance,
			`expected {described(actual)} to be close to {expected} (±{tolerance})`,
			`expected {described(actual)} not to be close to {expected}`
	end,
	toContain = function(actual, item)
		local found = false
		if type(actual) == "string" then
			found = string.find(actual, tostring(item), 1, true) ~= nil
		elseif type(actual) == "table" then
			found = table.find(actual, item) ~= nil
		end
		return found,
			`expected {described(actual)} to contain {Values.format(item)}`,
			`expected {described(actual)} not to contain {Values.format(item)}`
	end,
	toHaveLength = function(actual, length)
		local size = if type(actual) == "string" or type(actual) == "table" then #actual else nil
		return size == length,
			`expected length {length}, got {Values.format(size)}`,
			`expected a length other than {length}`
	end,
	toMatch = function(actual, pattern)
		return type(actual) == "string" and string.find(actual, pattern) ~= nil,
			`expected {described(actual)} to match {string.format("%q", pattern)}`,
			`expected {described(actual)} not to match {string.format("%q", pattern)}`
	end,
	toBeDefined = function(actual)
		return actual ~= nil, "expected a value, got nil", `expected nil, got {described(actual)}`
	end,
	toBeNan = function(actual)
		return actual ~= actual, `expected NaN, got {described(actual)}`, "expected a value other than NaN"
	end,
	toMatchObject = function(actual, subset)
		local difference = Values.diff(actual, subset, nil, true)
		return difference == nil,
			`expected {described(actual)} to match {Values.format(subset)}: {difference}`,
			`expected {described(actual)} not to match {Values.format(subset)}`
	end,
	toContainEqual = function(actual, item)
		local found = false
		if type(actual) == "table" then
			for _, value in actual do
				if Values.diff(value, item) == nil then
					found = true
					break
				end
			end
		end
		return found,
			`expected {described(actual)} to contain an item equal to {Values.format(item)}`,
			`expected {described(actual)} not to contain an item equal to {Values.format(item)}`
	end,
	toHaveProperty = function(actual, path, ...)
		local found, value = walk(actual, path)
		local shown = if type(path) == "table" then Values.format(path) else string.format("%q", path)
		if select("#", ...) == 0 then
			return found,
				`expected {described(actual)} to have {shown}`,
				`expected {described(actual)} not to have {shown}`
		end
		local expected = ...
		return found and Values.diff(value, expected) == nil,
			`expected {shown} to be {Values.format(expected)}, got {if found then Values.format(value) else "nothing"}`,
			`expected {shown} not to be {Values.format(expected)}`
	end,
	-- A call matcher that passes marks the calls it matched as checked, for toHaveNoOtherCalls.
	toHaveBeenCalled = function(actual)
		local calls = callsOf(actual, "toHaveBeenCalled")
		verifyAll(calls)
		return #calls > 0,
			"expected the mock to have been called",
			`expected the mock not to have been called; it was called {#calls} times`
	end,
	toHaveBeenCalledTimes = function(actual, times)
		local calls = callsOf(actual, "toHaveBeenCalledTimes")
		if #calls == times then
			verifyAll(calls)
		end
		return #calls == times,
			`expected the mock to have been called {times} times, it was called {#calls} times`,
			`expected the mock not to have been called {times} times`
	end,
	toHaveBeenCalledWith = function(actual, ...)
		local calls = callsOf(actual, "toHaveBeenCalledWith")
		local expected = { ... }
		local found = false
		for _, call in calls do
			if Values.diff(call, expected) == nil then
				found = true
				Mock.verify(call)
			end
		end
		return found,
			`expected a call with {Values.format(expected)}; calls: {listed(calls)}`,
			`expected no call with {Values.format(expected)}`
	end,
	toHaveBeenLastCalledWith = function(actual, ...)
		local calls = callsOf(actual, "toHaveBeenLastCalledWith")
		local expected = { ... }
		local last = calls[#calls]
		local pass = last ~= nil and Values.diff(last, expected) == nil
		if pass then
			Mock.verify(last)
		end
		return pass,
			`expected the last call to be with {Values.format(expected)}; calls: {listed(calls)}`,
			`expected the last call not to be with {Values.format(expected)}`
	end,
	toHaveBeenNthCalledWith = function(actual, nth, ...)
		local calls = callsOf(actual, "toHaveBeenNthCalledWith")
		local expected = { ... }
		local call = calls[nth]
		local pass = call ~= nil and Values.diff(call, expected) == nil
		if pass then
			Mock.verify(call)
		end
		return pass,
			`expected call {nth} to be with {Values.format(expected)}; calls: {listed(calls)}`,
			`expected call {nth} not to be with {Values.format(expected)}`
	end,
	-- Compares each mock's first call.
	toHaveBeenCalledBefore = function(actual, other)
		local first = callsOf(actual, "toHaveBeenCalledBefore")[1]
		local second = callsOf(other, "toHaveBeenCalledBefore")[1]
		local name, otherName = Mock.nameOf(actual), Mock.nameOf(other)
		local why = if first == nil
			then `{name} was never called`
			elseif second == nil then `{otherName} was never called`
			else `{otherName} was called first`
		return first ~= nil and second ~= nil and Mock.order(first) < Mock.order(second),
			`expected {name} to have been called before {otherName}, but {why}`,
			`expected {name} not to have been called before {otherName}`
	end,
	-- Mockito's verifyNoMoreInteractions: every call of the mock (or of each mock in a table) was
	-- matched by a call matcher that passed.
	toHaveNoOtherCalls = function(actual)
		local mocks = Mock.within(actual)
		if #mocks == 0 then
			error(`toHaveNoOtherCalls expects a mock function or a table of them, got {described(actual)}`, 0)
		end
		local others = {}
		for _, mock in mocks do
			for _, call in mock.mock.calls do
				if not Mock.isVerified(call) then
					table.insert(others, { mock = mock, call = call })
				end
			end
		end
		table.sort(others, function(a, b)
			return Mock.order(a.call) < Mock.order(b.call)
		end)
		local shown = {}
		for _, other in others do
			table.insert(shown, Mock.describe(other.mock, other.call))
		end
		return #others == 0,
			`expected no calls but the checked ones; also called: {table.concat(shown, ", ")}`,
			"expected calls besides the checked ones"
	end,
	toThrow = function(actual, pattern)
		assert(type(actual) == "function", "toThrow expects a function")
		local ok, problem = pcall(actual)
		local text = if type(problem) == "table" and problem.message then problem.message else tostring(problem)
		local pass = not ok and (pattern == nil or string.find(text, pattern, 1, true) ~= nil)
		return pass,
			if ok or pattern == nil
				then "expected the function to throw"
				else `expected an error containing {string.format("%q", pattern)}, got {string.format("%q", text)}`,
			`expected the function not to throw, it threw {string.format("%q", text)}`
	end,
	-- Runs the function and times it with the wall clock, waits included.
	toFinishWithin = function(actual, seconds)
		assert(type(actual) == "function", "toFinishWithin expects a function")
		assert(type(seconds) == "number" and seconds >= 0, "toFinishWithin(seconds) takes a number of seconds")
		local started = Expect.clock.now()
		actual()
		local took = string.format("%.3f", Expect.clock.now() - started)
		return tonumber(took) :: number <= seconds,
			`expected the function to finish within {seconds}s, it took {took}s`,
			`expected the function to take longer than {seconds}s, it finished in {took}s`
	end,
	-- toMatchSnapshot(hint?), or Jest-Lua's toMatchSnapshot(propertyMatchers?, hint?).
	toMatchSnapshot = function(actual, first, second)
		if type(first) == "table" then
			error("toMatchSnapshot: property matchers are not supported yet; pass a hint string or nothing", 0)
		end
		local hint = if type(first) == "string" then first elseif type(second) == "string" then second else nil
		local pass, message = Snapshots.match(actual, hint)
		return pass, message, "toMatchSnapshot cannot be negated"
	end,
}

-- Jest's other names for the same matchers.
local ALIASES: { [string]: string } = {
	toStrictEqual = "toEqual",
	toBeUndefined = "toBeNil",
	toThrowError = "toThrow",
	toBeCalled = "toHaveBeenCalled",
	toBeCalledTimes = "toHaveBeenCalledTimes",
	toBeCalledWith = "toHaveBeenCalledWith",
	lastCalledWith = "toHaveBeenLastCalledWith",
	nthCalledWith = "toHaveBeenNthCalledWith",
}
for alias, name in ALIASES do
	valueMatchers[alias] = valueMatchers[name]
end

-- The matchers a locator supports: each is evaluated on the client (Client.luau `expect`).
local LOCATOR_MATCHERS = {
	toBeVisible = true,
	toBeHidden = true,
	toBeEnabled = true,
	toBeDisabled = true,
	toBeFocused = true,
	toHaveText = true,
	toContainText = true,
	toHaveCount = true,
	toHaveAttribute = true,
	toHaveProperty = true,
	toBeAccessible = true,
}

-- expect(locator).toMatchScreenSnapshot(name?): the client waits for the element's outline to be
-- the saved one (or for the element, with none saved), then it is compared here, where the
-- snapshot file is.
local function screenSnapshot(locator: any, name: string?, timeout: number?): (boolean, string)
	local result = locator:_screenSnapshot(Snapshots.peek(name), timeout)
	local title = `expect({Locator.describe(locator._steps)}).toMatchScreenSnapshot()`
	if result.value == nil then
		return false, result.message or title
	end
	local passed, message = Snapshots.match(result.value, name, true)
	return passed, if passed then "" else `{title}: {message}`
end

-- Matchers are called with a dot, `expect(x).toBe(1)`, as in Jest and Playwright; a colon call
-- `expect(x):toBe(1)` works too, so the expectation itself is dropped when it comes first.
local function withoutSelf(expectation: any, ...: any): { n: number, [number]: any }
	local args = table.pack(...)
	if args.n > 0 and args[1] == expectation then
		return table.pack(select(2, ...))
	end
	return args
end

local function build(actual: any, negate: boolean, poll: { timeout: number, interval: number }?, soft: boolean): any
	local expectation = {}
	if Locator.isLocator(actual) then
		for name in LOCATOR_MATCHERS do
			expectation[name] = function(...: any)
				local args = withoutSelf(expectation, ...)
				if not soft then
					local result = actual:_assert(name, args, negate)
					if not result.pass then
						fail(result.message or name)
					end
					return
				end
				-- The session fails a locator assertion itself (with the screen): catch it to record.
				local ok, result = pcall(actual._assert, actual, name, args, negate)
				if ok and not result.pass then
					failOrRecord(true, result.message or name)
				elseif not ok then
					if not isFailure(result) then
						error(result, 0)
					end
					failOrRecord(true, result.message, result.snapshot)
				end
			end
		end
		expectation.toMatchScreenSnapshot = function(...: any)
			local args = withoutSelf(expectation, ...)
			if negate then
				error("toMatchScreenSnapshot cannot be negated", 0)
			end
			local name = if type(args[1]) == "string" then args[1] else nil
			local last = args[args.n]
			local timeout = if type(last) == "table" then last.timeout else nil
			local ok, passed, message = pcall(screenSnapshot, actual, name, timeout)
			if not ok then
				if not soft or not isFailure(passed) then
					error(passed, 0)
				end
				failOrRecord(true, (passed :: any).message, (passed :: any).snapshot)
			elseif not passed then
				failOrRecord(soft, message)
			end
		end
	else
		for name, matcher in valueMatchers do
			expectation[name] = function(...: any)
				local args = withoutSelf(expectation, ...)
				local passed, message, negated
				if poll then
					local deadline = Expect.clock.now() + poll.timeout
					repeat
						passed, message, negated = matcher((actual :: () -> any)(), table.unpack(args, 1, args.n))
						if passed ~= negate then
							return
						end
						Expect.clock.wait(poll.interval)
					until Expect.clock.now() >= deadline
				else
					passed, message, negated = matcher(actual, table.unpack(args, 1, args.n))
				end
				if passed == negate then
					local text = if negate then negated else message
					failOrRecord(soft, if poll then `{text} (polled for {poll.timeout}s)` else text)
				end
			end
		end
	end
	if not negate then
		expectation.never = build(actual, true, poll, soft)
	end
	return expectation
end

export type Wait = { timeout: number? }

export type Expectation = {
	toBe: (expected: any) -> (),
	toEqual: (expected: any) -> (),
	toBeTruthy: () -> (),
	toBeFalsy: () -> (),
	toBeNil: () -> (),
	toBeGreaterThan: (expected: number) -> (),
	toBeGreaterThanOrEqual: (expected: number) -> (),
	toBeLessThan: (expected: number) -> (),
	toBeLessThanOrEqual: (expected: number) -> (),
	toBeCloseTo: (expected: number, places: number?) -> (),
	toContain: (item: any) -> (),
	toHaveLength: (length: number) -> (),
	toMatch: (pattern: string) -> (),
	toThrow: (contains: string?) -> (),
	toBeDefined: () -> (),
	toBeNan: () -> (),
	toMatchObject: (subset: { [any]: any }) -> (),
	toContainEqual: (item: any) -> (),
	toHaveBeenCalled: () -> (),
	toHaveBeenCalledTimes: (times: number) -> (),
	toHaveBeenCalledWith: (...any) -> (),
	toHaveBeenLastCalledWith: (...any) -> (),
	toHaveBeenNthCalledWith: (nth: number, ...any) -> (),
	toHaveBeenCalledBefore: (other: any) -> (),
	toHaveNoOtherCalls: () -> (),
	toMatchSnapshot: (hint: string?) -> (),
	toFinishWithin: (seconds: number) -> (),
	-- Jest's names: toStrictEqual, toBeUndefined, toThrowError, toBeCalled, toBeCalledTimes,
	-- toBeCalledWith, lastCalledWith, nthCalledWith.
	[string]: (...any) -> (),
	-- Locator matchers, retried on the client until they pass or time out.
	-- Each takes an optional last `{ timeout = seconds }`.
	toBeVisible: (options: Wait?) -> (),
	toBeHidden: (options: Wait?) -> (),
	toBeEnabled: (options: Wait?) -> (),
	toBeDisabled: (options: Wait?) -> (),
	toBeFocused: (options: Wait?) -> (),
	toHaveText: (text: string, options: Wait?) -> (),
	toContainText: (text: string, options: Wait?) -> (),
	toHaveCount: (count: number, options: Wait?) -> (),
	toHaveAttribute: (name: string, value: any, options: Wait?) -> (),
	-- A locator: (name, value, options?). A value: (path, value?), path "a.b" or { "a", "b" }.
	toHaveProperty: (name: string | { any }, ...any) -> (),
	-- Options (thresholds) and timeout share one table: { minTextSize = 14, timeout = 2 }.
	toBeAccessible: (options: { [string]: number }?) -> (),
	-- The element's outline, kept in the spec's snapshot file; `name` tells two apart in one test.
	toMatchScreenSnapshot: (name: string?, options: Wait?) -> (),
	never: Expectation,
}

local expect = setmetatable({}, {
	__call = function(_, actual: any): Expectation
		return build(actual, false, nil, false)
	end,
})

-- expect.poll(read, { timeout = 5, interval = 0.1 }).toBe(3): re-reads until the matcher passes.
function expect.poll(read: () -> any, options: { timeout: number?, interval: number? }?): Expectation
	assert(type(read) == "function", "expect.poll expects a function to read the value")
	return build(read, false, {
		timeout = (options and options.timeout) or 5,
		interval = (options and options.interval) or 0.1,
	}, false)
end

-- expect.soft(value).toBe(3): a failure is recorded and the test goes on; it fails at its end
-- with every soft failure, so one run shows all that is wrong.
function expect.soft(actual: any): Expectation
	return build(actual, false, nil, true)
end

-- Asymmetric matchers: values that stand for many inside toEqual, toHaveBeenCalledWith and the
-- rest. expect.anything() is any value but nil; expect.any("number") any value of that type
-- (`type` or `typeof`, so "Vector3" works in Roblox).
function expect.anything(): any
	return Values.asymmetric("anything", function(value)
		return value ~= nil
	end)
end

function expect.any(kind: string): any
	return Values.asymmetric(`any {kind}`, function(value)
		return type(value) == kind or typeof(value) == kind or (kind == "Instance" and Values.isInstance(value))
	end)
end

function expect.stringContaining(text: string): any
	return Values.asymmetric(`a string containing {string.format("%q", text)}`, function(value)
		return type(value) == "string" and string.find(value, text, 1, true) ~= nil
	end)
end

function expect.stringMatching(pattern: string): any
	return Values.asymmetric(`a string matching {string.format("%q", pattern)}`, function(value)
		return type(value) == "string" and string.find(value, pattern) ~= nil
	end)
end

function expect.objectContaining(subset: { [any]: any }): any
	return Values.asymmetric(`an object containing {Values.format(subset)}`, function(value)
		return type(value) == "table" and Values.diff(value, subset, nil, true) == nil
	end)
end

function expect.arrayContaining(items: { any }): any
	return Values.asymmetric(`an array containing {Values.format(items)}`, function(value)
		if type(value) ~= "table" then
			return false
		end
		for _, item in items do
			local found = false
			for _, candidate in value do
				if Values.diff(candidate, item) == nil then
					found = true
					break
				end
			end
			if not found then
				return false
			end
		end
		return true
	end)
end

-- Custom matchers, as Jest's expect.extend takes them: each is
-- function(self, received, ...) -> { pass: boolean, message: () -> string }.
function expect.extend(matchers: { [string]: (any, any, ...any) -> { pass: boolean, message: (() -> string)? } })
	for name, custom in matchers do
		valueMatchers[name] = function(actual, ...)
			local result = custom({ isNot = false }, actual, ...)
			local message = if result.message then result.message() else `{name} failed for {described(actual)}`
			return result.pass == true, message, message
		end
	end
end

-- Extra arguments are ignored, so expect(store:GetAsync(key)) takes GetAsync's first result.
Expect.expect = (expect :: any) :: ((actual: any, ...any) -> Expectation) & {
	poll: (read: () -> any, options: { timeout: number?, interval: number? }?) -> Expectation,
	soft: (actual: any) -> Expectation,
	anything: () -> any,
	any: (kind: string) -> any,
	stringContaining: (text: string) -> any,
	stringMatching: (pattern: string) -> any,
	objectContaining: (subset: { [any]: any }) -> any,
	arrayContaining: (items: { any }) -> any,
	extend: (matchers: { [string]: (any, any, ...any) -> { pass: boolean, message: (() -> string)? } }) -> (),
}

return Expect
