--!strict
-- TestEZ's spec API on Playthrough's runner, so specs written for TestEZ run unchanged: a spec
-- module returns a function, and `load` runs it with TestEZ's globals in its environment, inside
-- a describe block named after the file. The globals: describe, it, their FOCUS/SKIP/FIXME
-- variants and fit/xit/fdescribe/xdescribe, FOCUS(), SKIP(), FIXME(), fail(), the four hooks
-- (each given TestEZ's write-once context), and expect with TestEZ's chain and failure messages.
-- Checked against github.com/Roblox/testez (src/Expectation.lua, TestPlan.lua, TestRunner.lua).
-- Pure: Lune runs unit specs with it, and Studio can run the same specs with it.
--
-- Where Playthrough differs on purpose:
-- - expect.extend's matchers last for the rest of the spec file, not only inside the describe
--   whose hook added them, and one added again replaces the old (TestEZ refuses it).
-- - An error in a describe body fails the whole file to load, not that describe alone.

local Expect = require("../Assertions/Expect")
local Spec = require("./Spec")

local test = Spec.test
local describe: any = test.describe

-- Keys that only make an expectation read well: expect(x).to.be.ok().
local SELF_KEYS = { to = true, be = true, been = true, have = true, was = true, at = true }
-- Names expect.extend cannot take.
local BUILT_IN = table.clone(SELF_KEYS) :: { [string]: boolean }
for _, name in { "never", "a", "an", "ok", "equal", "near", "throw" } do
	BUILT_IN[name] = true
end

type Matcher = (value: any, ...any) -> { pass: boolean, message: string? }

local extensions: { [string]: Matcher } = {}

-- TestEZ's context: a table a test and its hooks receive, whose keys are written once, that sees
-- the values its describe's beforeAll wrote.
local function newContext(parent: any): any
	-- Values live behind the context, so writing a key it already holds still comes through here.
	local values = setmetatable({}, { __index = parent })
	return setmetatable({}, {
		__index = values,
		__newindex = function(_, key: any, value: any)
			if values[key] ~= nil then
				error(string.format("Cannot reassign %s in context", tostring(key)), 2)
			end
			values[key] = value
		end,
	})
end

-- The context of each describe being collected, innermost last.
local contexts: { any } = {}

local function newExpectation(value: any, success: boolean): any
	local self: any = {}

	-- Fails with the message for the way the chain reads, and, as TestEZ's terminators reset
	-- `never`, returns a fresh positive chain.
	local function finish(pass: boolean, message: string, negated: string): any
		if pass ~= success then
			Expect.fail(if success then message else negated)
		end
		return newExpectation(value, true)
	end

	local matchers: { [string]: (...any) -> any } = {}

	-- type(), not typeof(), as in TestEZ: a Vector3 is a "userdata".
	function matchers.a(typeName: string): any
		local got = string.format("value %q of type %s", tostring(value), type(value))
		return finish(
			type(value) == typeName,
			string.format("Expected value of type %q, got %s", typeName, got),
			string.format("Expected value not of type %q, got %s", typeName, got)
		)
	end
	matchers.an = matchers.a

	-- Non-nil, as in TestEZ: false is ok.
	function matchers.ok(): any
		return finish(
			value ~= nil,
			string.format("Expected value %q to be non-nil", tostring(value)),
			string.format("Expected value %q to be nil", tostring(value))
		)
	end

	function matchers.equal(other: any): any
		return finish(
			value == other,
			string.format(
				"Expected value %q (%s), got %q (%s) instead",
				tostring(other),
				type(other),
				tostring(value),
				type(value)
			),
			string.format("Expected anything but value %q (%s)", tostring(other), type(other))
		)
	end

	function matchers.near(other: number, limit: number?): any
		assert(type(value) == "number", "Expectation value must be a number to use 'near'")
		assert(type(other) == "number", "otherValue must be a number")
		assert(type(limit) == "number" or limit == nil, "limit must be a number or nil")
		local within = limit or 1e-7
		return finish(
			math.abs(value - other) <= within,
			string.format("Expected value to be near %f (within %f) but got %f instead", other, within, value),
			string.format("Expected value to not be near %f (within %f) but got %f instead", other, within, value)
		)
	end

	function matchers.throw(substring: string?): any
		local ok, problem = pcall(value)
		local text = if Expect.isFailure(problem) then problem.message else tostring(problem)
		local threw = not ok and (substring == nil or string.find(text, substring, 1, true) ~= nil)
		if substring then
			return finish(
				threw,
				string.format(
					"Expected function to throw an error containing %q, but it %s",
					substring,
					if ok then "did not throw." else `threw: {text}`
				),
				string.format(
					"Expected function to never throw an error containing %q, but it threw: %s",
					substring,
					text
				)
			)
		end
		return finish(
			threw,
			"Expected function to throw an error, but it did not throw.",
			`Expected function to succeed, but it threw an error: {text}`
		)
	end

	-- A matcher called with . or :, as TestEZ's bindSelf allows.
	local function bound(fn: (...any) -> any): (...any) -> any
		return function(first: any, ...: any): any
			if rawequal(first, self) then
				return fn(...)
			end
			return fn(first, ...)
		end
	end

	return setmetatable(self, {
		__index = function(_, key: string): any
			if SELF_KEYS[key] then
				return self
			elseif key == "never" then
				return newExpectation(value, not success)
			end
			local custom = extensions[key]
			if custom then
				return bound(function(...: any): any
					local result = custom(value, ...)
					local message = result.message or "Assertion failed!"
					return finish(result.pass, message, message)
				end)
			end
			local matcher = matchers[key]
			if matcher then
				return bound(matcher)
			end
			error(`expect(...).{tostring(key)} is not a TestEZ matcher`, 2)
		end,
	})
end

local expect = setmetatable({
	-- Each matcher is function(value, ...) -> { pass: boolean, message: string }.
	extend = function(matchers: { [string]: Matcher })
		for name, matcher in matchers do
			assert(not BUILT_IN[name], string.format("Cannot overwrite matcher %q; it already exists", name))
			extensions[name] = matcher
		end
	end,
}, {
	__call = function(_, value: any): any
		return newExpectation(value, true)
	end,
})

local function block(register: (string, () -> ()) -> ()): (string, () -> ()) -> ()
	return function(phrase: string, callback: () -> ())
		table.insert(contexts, newContext(contexts[#contexts]))
		register(phrase, callback)
		table.remove(contexts)
	end
end

-- Each test gets a fresh context, through a fixture, that its beforeEach and afterEach see too.
local function case(flag: string?): (string, (context: any) -> ()) -> ()
	return function(phrase: string, callback: (context: any) -> ())
		local parent = contexts[#contexts]
		local made: any = test.extend({
			testEZContext = function(use)
				use(newContext(parent))
			end,
		})
		local register = if flag then made[flag] else made
		register(phrase, function(argument: any)
			callback(argument.testEZContext)
		end)
	end
end

local function eachHook(register: (Spec.Hook) -> ()): ((context: any) -> ()) -> ()
	return function(fn: (context: any) -> ())
		register(function(argument: any)
			fn(argument.testEZContext)
		end)
	end
end

local function allHook(register: (Spec.Hook) -> ()): ((context: any) -> ()) -> ()
	return function(fn: (context: any) -> ())
		local context = contexts[#contexts]
		register(function()
			fn(context)
		end)
	end
end

local function SKIP()
	Spec.scope().skip = true
end

local globals: { [string]: any } = {
	describe = block(describe),
	describeFOCUS = block(describe.only),
	describeSKIP = block(describe.skip),
	it = case(nil),
	itFOCUS = case("only"),
	itSKIP = case("skip"),
	itFIXME = function(phrase: string, callback: (context: any) -> ())
		warn("FIXME: broken test", phrase)
		case("skip")(phrase, callback)
	end,
	FOCUS = function()
		Spec.scope().only = true
	end,
	SKIP = SKIP,
	FIXME = function(message: string?)
		warn("FIXME: broken test", Spec.scope().name, message or "")
		SKIP()
	end,
	-- Fails the test and lets it go on, as TestEZ's fail() does.
	fail = function(message: string?)
		table.insert(
			Expect.softFailures,
			{ message = message or "fail() was called.", snapshot = nil, trace = debug.traceback() }
		)
	end,
	beforeAll = allHook(test.beforeAll),
	afterAll = allHook(test.afterAll),
	beforeEach = eachHook(test.beforeEach),
	afterEach = eachHook(test.afterEach),
	expect = expect,
}
globals.fit = globals.itFOCUS
globals.xit = globals.itSKIP
globals.fdescribe = globals.describeFOCUS
globals.xdescribe = globals.describeSKIP

local TestEZ = { globals = globals, expect = expect }

-- Collects a TestEZ spec: `body` is what the spec module returned, run with the globals in its
-- environment inside describe(name). Call it inside a Playthrough spec's collection.
function TestEZ.load(name: string, body: () -> ())
	extensions = {}
	contexts = { newContext(nil) }
	local environment: { [string]: any } = setmetatable({}, { __index = getfenv(body) }) :: any
	for key, value in globals do
		environment[key] = value
	end
	setfenv(body, environment)
	globals.describe(name, body)
end

return TestEZ
