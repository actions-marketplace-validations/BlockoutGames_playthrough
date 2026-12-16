--!strict
-- Mock functions, as Jest-Lua's jest.fn and jest.spyOn make them: a callable that records each
-- call's arguments and result, with a stand-in implementation or return value. The expect
-- matchers toHaveBeenCalled, toHaveBeenCalledWith and the rest read what it recorded.
--
--   local mock, fn = Mock.fn()        -- `mock` is callable; `fn` is a plain function for APIs
--   mock.mockReturnValue(3)           -- that refuse callable tables. Both record the same calls.
--   fn("a")
--   mock.mock.calls                   -- { { "a" } }; each call's `n` is its argument count,
--                                     -- trailing nils included (unseen by equality)
--
-- On top of Jest, what Mockito has: Mock.of(table) mocks every function of a table (a spy when
-- they call through), Mock.when(fn, ...) stubs by arguments, Mock.strict(mock) refuses calls no
-- stub matches, and every mock a test makes or changes goes back as it was when the test ends
-- (Runner calls startTest and endTest around each test).
--
-- Methods work with a dot or a colon, as in Jest-Lua. Pure: Lune runs it.

local Values = require("../Assertions/Values")

local Mock = {}

export type Result = { type: "return" | "throw", value: any }
export type Call = { [number]: any, n: number }
export type Record = { calls: { Call }, results: { Result }, lastCall: Call? }

-- A stub from Mock.when: the arguments it matches and what it does; `test` is the test it was
-- made in, for the unused-stub check of a strict mock.
type Stub = { args: Call, run: (...any) -> ...any, once: boolean, used: boolean, test: Test? }
type State = {
	name: string,
	default: ((...any) -> ...any)?,
	once: { (...any) -> ...any },
	stubs: { Stub },
	strict: boolean,
}
-- What the running test made and changed, so its end puts every mock back, and what runs then.
type Test = { made: { [any]: true }, saved: { [any]: State }, after: { () -> () } }

-- Every mock, by the mock object and by its plain function. Weak both ways: an entry's value
-- refers to its key, so weak keys alone would keep every mock, and all it recorded, for the run.
local registry: { [any]: any } = setmetatable({}, { __mode = "kv" }) :: any
local all: { any } = setmetatable({}, { __mode = "v" }) :: any
-- A mock's behaviour, under a key of its own on the mock object.
local STATE = table.freeze({})
-- Each call's place among every mock's calls, and the calls a matcher has checked. Weak keys:
-- the values never refer back to a call.
local orderOf: { [Call]: number } = setmetatable({}, { __mode = "k" }) :: any
local verified: { [Call]: true } = setmetatable({}, { __mode = "k" }) :: any
local sequence = 0
local current: Test? = nil

-- The mock behind a value (the mock object or its plain function), or nil.
function Mock.lookup(value: any): any
	return registry[value]
end

function Mock.isMock(value: any): boolean
	return registry[value] ~= nil
end

local function pack(...: any): Call
	-- `n` on the metatable: read as args.n, left out of toEqual and toHaveBeenCalledWith.
	return setmetatable({ ... }, { __index = { n = select("#", ...) } }) :: any
end

-- A call as code would read it: fs.readFile("a.txt").
function Mock.describe(object: any, call: Call): string
	local shown = {}
	for index = 1, call.n do
		shown[index] = Values.format(call[index])
	end
	return `{object[STATE].name}({table.concat(shown, ", ")})`
end

function Mock.nameOf(value: any): string
	local object = registry[value]
	return if object then object[STATE].name else Values.format(value)
end

-- Where a call came among every mock's calls, for toHaveBeenCalledBefore.
function Mock.order(call: any): number
	return orderOf[call]
end

-- Marks a call as checked by a matcher, for toHaveNoOtherCalls.
function Mock.verify(call: any)
	verified[call] = true
end

function Mock.isVerified(call: any): boolean
	return verified[call] == true
end

-- The mocks in a value: the mock itself, or the mock functions among a table's fields.
function Mock.within(value: any): { any }
	if registry[value] then
		return { registry[value] }
	end
	local found = {}
	if type(value) == "table" then
		for _, field in value do
			if registry[field] then
				table.insert(found, registry[field])
			end
		end
	end
	return found
end

-- Keeps a mock's behaviour the first time a test changes it, unless the test made it.
local function changing(object: any)
	local test = current
	if test and not test.made[object] and not test.saved[object] then
		local state: State = object[STATE]
		test.saved[object] = {
			name = state.name,
			default = state.default,
			once = table.clone(state.once),
			stubs = table.clone(state.stubs),
			strict = state.strict,
		}
	end
end

-- A method called with a colon passes its table first; drop it so both forms work.
local function method(owner: any, body: (...any) -> ...any): (...any) -> ...any
	return function(first: any, ...: any): ...any
		if first == owner then
			return body(...)
		end
		return body(first, ...)
	end
end

-- The stub a call takes: the first matching once-stub, else the latest matching stub.
local function matching(state: State, args: Call): Stub?
	for index, stub in state.stubs do
		if stub.once and Values.diff(args, stub.args) == nil then
			table.remove(state.stubs, index)
			return stub
		end
	end
	for index = #state.stubs, 1, -1 do
		local stub = state.stubs[index]
		if not stub.once and Values.diff(args, stub.args) == nil then
			return stub
		end
	end
	return nil
end

function Mock.fn(implementation: ((...any) -> ...any)?, name: string?): (any, (...any) -> ...any)
	local object: any = {}
	local state: State = { name = name or "mock", default = implementation, once = {}, stubs = {}, strict = false }
	object[STATE] = state
	object.mock = { calls = {}, results = {}, lastCall = nil } :: Record

	local function invoke(...: any): ...any
		local record: Record = object.mock
		local args = pack(...)
		sequence += 1
		orderOf[args] = sequence
		table.insert(record.calls, args)
		record.lastCall = args
		local stub = matching(state, args)
		local use: ((...any) -> ...any)?
		if stub then
			stub.used = true
			use = stub.run
		elseif state.strict then
			local stubs = {}
			for _, other in state.stubs do
				table.insert(stubs, Mock.describe(object, other.args))
			end
			local problem = `{Mock.describe(object, args)} matches no stub of a strict mock; `
				.. if #stubs == 0 then "it has none" else `its stubs: {table.concat(stubs, ", ")}`
			table.insert(record.results, { type = "throw", value = problem })
			error(problem, 0)
		else
			use = table.remove(state.once, 1) or state.default
		end
		if use == nil then
			table.insert(record.results, { type = "return", value = nil })
			return
		end
		local out = table.pack(pcall(use, ...))
		if not out[1] then
			table.insert(record.results, { type = "throw", value = out[2] })
			error(out[2], 0)
		end
		table.insert(record.results, { type = "return", value = out[2] })
		return table.unpack(out, 2, out.n)
	end

	-- A configuring method: keeps the mock's behaviour for the test's end, and returns the mock.
	local function setter(body: (...any) -> ())
		return method(object, function(...: any)
			changing(object)
			body(...)
			return object
		end)
	end

	object.mockImplementation = setter(function(fn)
		state.default = fn
	end)
	object.mockImplementationOnce = setter(function(fn)
		table.insert(state.once, fn)
	end)
	object.mockReturnValue = setter(function(value)
		state.default = function()
			return value
		end
	end)
	object.mockReturnValueOnce = setter(function(value)
		table.insert(state.once, function()
			return value
		end)
	end)
	object.mockName = setter(function(given)
		state.name = given
	end)
	object.getMockName = function()
		return state.name
	end
	object.mockClear = method(object, function()
		object.mock.calls = {}
		object.mock.results = {}
		object.mock.lastCall = nil
		return object
	end)
	object.mockReset = setter(function()
		object.mockClear()
		state.default = nil
		table.clear(state.once)
		table.clear(state.stubs)
	end)
	object.mockRestore = method(object, function()
		return object.mockReset()
	end)
	object.getMockImplementation = function()
		return state.default
	end

	setmetatable(object, {
		__call = function(_, ...)
			return invoke(...)
		end,
	})
	registry[object] = object
	registry[invoke] = object
	table.insert(all, object)
	if current then
		current.made[object] = true
	end
	return object, invoke
end

-- Replaces `target[key]` with a mock that calls the original; mockRestore puts it back.
function Mock.spyOn(target: { [any]: any }, key: any): any
	local original = target[key]
	if type(original) ~= "function" and not Mock.isMock(original) then
		error(`spyOn: {tostring(key)} is not a function`, 2)
	end
	local object = Mock.fn(original, tostring(key))
	local reset = object.mockRestore
	object.mockRestore = function(...)
		reset(...)
		target[key] = original
		return object
	end
	target[key] = object
	return object
end

-- A copy of `target` (a module's table, a class, a frozen @lune library) where every function is
-- a mock, named `name.key`, and every other field is kept. A spy's mocks call the real function
-- until stubbed; a mock's return nil. A function (a module that returns one) becomes one mock
-- function, named `name`.
function Mock.of(target: any, spy: boolean?, name: string?): any
	if type(target) == "function" then
		local _, fn = Mock.fn(if spy then target else nil, name)
		return fn
	elseif type(target) ~= "table" then
		error(`mock expects a table, a function or a module path, got {Values.format(target)}`, 0)
	end
	local copy = {}
	for key, value in target do
		if type(value) == "function" then
			local label = if name then `{name}.{tostring(key)}` else tostring(key)
			local _, fn = Mock.fn(if spy then value else nil, label)
			copy[key] = fn
		else
			copy[key] = value
		end
	end
	return copy
end

export type Stubbing = {
	returns: (...any) -> Stubbing,
	returnsOnce: (...any) -> Stubbing,
	errors: (problem: any) -> Stubbing,
	calls: (implementation: (...any) -> ...any) -> Stubbing,
}

-- when(fn, ...): what the mock does when called with these arguments (asymmetric matchers such
-- as expect.any("string") match many). The latest matching stub wins; once-stubs go first, in
-- order; a call no stub matches falls back to the mock's implementation.
function Mock.when(fn: any, ...: any): Stubbing
	local object = registry[fn]
	if not object then
		error(`when expects a mock function, got {Values.format(fn)}`, 2)
	end
	local args = pack(...)
	local stubbing: any = {}
	local function add(once: boolean, run: (...any) -> ...any): Stubbing
		changing(object)
		table.insert(object[STATE].stubs, { args = args, run = run, once = once, used = false, test = current })
		return stubbing
	end
	stubbing.returns = method(stubbing, function(...: any)
		local values = table.pack(...)
		return add(false, function()
			return table.unpack(values, 1, values.n)
		end)
	end)
	stubbing.returnsOnce = method(stubbing, function(...: any)
		local values = table.pack(...)
		return add(true, function()
			return table.unpack(values, 1, values.n)
		end)
	end)
	stubbing.errors = method(stubbing, function(problem: any)
		return add(false, function()
			error(problem, 0)
		end)
	end)
	stubbing.calls = method(stubbing, function(implementation: (...any) -> ...any)
		return add(false, implementation)
	end)
	return stubbing
end

-- Makes a mock, or every mock function of a table, strict: a call no stub matches errors, and a
-- stub a test made but never used fails that test. Returns what it was given.
function Mock.strict<T>(target: T): T
	local mocks = Mock.within(target)
	if #mocks == 0 then
		error(`strict expects a mock or a table of mocks, got {Values.format(target)}`, 2)
	end
	for _, object in mocks do
		changing(object)
		object[STATE].strict = true
	end
	return target
end

-- Runs `undo` when the running test ends; outside a test it does nothing.
function Mock.afterTest(undo: () -> ())
	if current then
		table.insert(current.after, undo)
	end
end

-- The runner calls startTest before each test (its beforeEach included) and endTest(outer) after
-- it: every mock the test made is reset (a spy's original put back), every mock it changed gets
-- its behaviour back, and the strict stubs it never used come back as the test's failure.
function Mock.startTest(): Test?
	local outer = current
	-- Weak: a mock nothing else holds needs no reset, and must not be kept for the test.
	current = { made = setmetatable({}, { __mode = "k" }) :: any, saved = {}, after = {} }
	return outer
end

function Mock.endTest(outer: Test?): string?
	local test = current :: Test
	local unused = {}
	local function check(object: any)
		local state: State = object[STATE]
		for _, stub in state.stubs do
			if state.strict and stub.test == test and not stub.used then
				table.insert(unused, Mock.describe(object, stub.args))
			end
		end
	end
	for object in test.made do
		check(object)
		object.mockRestore()
	end
	for object, saved in test.saved do
		check(object)
		-- In place: the mock's own functions hold its state table.
		local state: State = object[STATE]
		state.name, state.default, state.once = saved.name, saved.default, saved.once
		state.stubs, state.strict = saved.stubs, saved.strict
	end
	current = outer
	for index = #test.after, 1, -1 do
		test.after[index]()
	end
	table.sort(unused)
	return if #unused > 0 then `strict stubs never used: {table.concat(unused, ", ")}` else nil
end

local function each(name: string)
	for _, object in all do
		object[name]()
	end
end

function Mock.clearAllMocks()
	each("mockClear")
end

function Mock.resetAllMocks()
	each("mockReset")
end

function Mock.restoreAllMocks()
	each("mockRestore")
end

return Mock
