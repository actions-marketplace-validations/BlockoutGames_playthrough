--!strict
-- Playthrough.mock / spy / when / strict / mocked on tables, the order and no-other-calls
-- matchers, and mocks going back after each test. Module paths are in tests/cli/unit/mock.spec.luau.
local Playthrough = require("../../../../packages/runtime/src")
local Runner = require("../../../../packages/runtime/src/Shared/Spec/Runner")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local task = require("@lune/task")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe
local when, mock, spy = Playthrough.when, Playthrough.mock, Playthrough.spy

local function failure(run: () -> ()): string
	local ok, problem = pcall(run :: any)
	expect(ok).toBe(false)
	return if type(problem) == "table" then problem.message else tostring(problem)
end

-- Runs a body's tests with the runtime's Runner, returning each test's result by name.
local function run(body: () -> ()): { [string]: any }
	local results = Runner.run(Spec.collect(Spec.define(body)), {
		scheduler = {
			spawn = task.spawn,
			cancel = task.cancel,
			step = function()
				task.wait()
			end,
			clock = os.clock,
		},
		context = nil,
	})
	local byName = {}
	for _, result in results do
		byName[result.name] = result
	end
	return byName
end

local Shop = {
	tax = 0.2,
	price = function(item: string): number
		return if item == "sword" then 10 else 1
	end,
	buy = function(_item: string) end,
}

return Playthrough.spec(function()
	describe("mock and spy of a table", function()
		test("a mock keeps the shape, with functions that return nil", function()
			local shop = mock(Shop)
			expect(shop.tax).toBe(0.2)
			expect(type(shop.price)).toBe("function")
			expect(shop.price("sword")).toBeNil()
			expect(shop.price).toHaveBeenCalledWith("sword")
			expect(Shop.price("sword")).toBe(10)
		end)

		test("a spy calls the real functions until stubbed", function()
			local shop = spy(Shop)
			expect(shop.price("sword")).toBe(10)
			when(shop.price, "sword").returns(99)
			expect(shop.price("sword")).toBe(99)
			expect(shop.price("bow")).toBe(1)
		end)

		test("a frozen table, such as a Lune library, can be mocked", function()
			local frozen = table.freeze({
				read = function()
					return "real"
				end,
			})
			local fake = mock(frozen)
			when(fake.read).returns("fake")
			expect(fake.read()).toBe("fake")
			fake.extra = true
			expect(fake.extra).toBe(true)
		end)

		test("mocked gives the mock object behind a function, with its calls", function()
			local shop = mock(Shop)
			shop.buy("sword")
			shop.buy("bow", 2)
			local object = Playthrough.mocked(shop.buy)
			expect(object.mock.calls[2]).toEqual({ "bow", 2 } :: { any })
			expect(object.getMockName()).toBe("buy")
			object.mockReturnValue(true)
			expect(shop.buy("axe")).toBe(true)
		end)

		test("mocking something that is not a table says what it got", function()
			expect(failure(function()
				mock(42 :: any)
			end)).toBe("mock expects a table, a function or a module path, got 42")
		end)

		test("a module path outside a unit spec explains itself", function()
			-- selene: allow(global_usage) -- hides the unit run's module mocks, as Studio has none
			local globals: any = _G
			local saved = globals.__PT_MOCK
			globals.__PT_MOCK = nil
			local problem = failure(function()
				mock("src/Shop.luau")
			end)
			globals.__PT_MOCK = saved
			expect(problem).toMatch(
				"Playthrough.mock%(path%) is for unit specs; at the integration and e2e levels the game's modules are real"
			)
		end)
	end)

	describe("when", function()
		test("stubs by arguments; the latest matching stub wins and others fall back", function()
			local read = Playthrough.jest.fn(function()
				return "default"
			end)
			when(read, "a.txt").returns("first")
			when(read, "a.txt").returns("second")
			when(read, expect.stringMatching("%.json$")).returns("{}")
			expect(read("a.txt")).toBe("second")
			expect(read("x.json")).toBe("{}")
			expect(read("b.txt")).toBe("default")
		end)

		test("once-stubs answer once each, in order, before the others", function()
			local next = Playthrough.jest.fn()
			when(next).returns("always")
			when(next).returnsOnce(1).returnsOnce(2)
			expect(next()).toBe(1)
			expect(next()).toBe(2)
			expect(next()).toBe("always")
		end)

		test("errors and calls stand in for the call", function()
			local f = Playthrough.jest.fn()
			when(f, "bad").errors("no such file")
			when(f, expect.any("number")).calls(function(n: number)
				return n * 2, "two"
			end)
			expect(failure(function()
				f("bad")
			end)).toBe("no such file")
			local doubled, label = f(4)
			expect(doubled).toBe(8)
			expect(label).toBe("two")
		end)

		test("a stub matches the arguments' count as well as their values", function()
			local f = Playthrough.jest.fn()
			when(f, "a").returns(1)
			expect(f("a", "b")).toBeNil()
		end)

		test("when needs a mock", function()
			expect(failure(function()
				when(print, 1)
			end)).toMatch("Mocking.spec.luau:%d+: when expects a mock function, got function")
		end)
	end)

	describe("strict mocks", function()
		test("a call no stub matches errors, naming the call and the stubs", function()
			local fs = Playthrough.strict(mock({ readFile = function() end }))
			when(fs.readFile, "a.txt").returns("hi")
			expect(fs.readFile("a.txt")).toBe("hi")
			expect(failure(function()
				fs.readFile("b.txt", 1)
			end)).toBe('readFile("b.txt", 1) matches no stub of a strict mock; its stubs: readFile("a.txt")')
			local bare = Playthrough.strict(Playthrough.jest.fn().mockName("bare"))
			expect(failure(function()
				bare()
			end)).toBe("bare() matches no stub of a strict mock; it has none")
		end)

		test("a stub a test never used fails that test, naming it", function()
			local results = run(function()
				test("uses one of two", function()
					local fs = Playthrough.strict(mock({ readFile = function() end }))
					when(fs.readFile, "a.txt").returns("hi")
					when(fs.readFile, "b.txt").returns("there")
					fs.readFile("a.txt")
				end)
				test("uses all", function()
					local f = Playthrough.strict((Playthrough.jest.fn()))
					when(f).returns(1)
					f()
				end)
			end)
			expect(results["uses one of two"].status).toBe("failed")
			expect(results["uses one of two"].error).toBe('strict stubs never used: readFile("b.txt")')
			expect(results["uses all"].status).toBe("passed")
		end)

		test("strict needs a mock or a table of them", function()
			expect(failure(function()
				Playthrough.strict({ 1 })
			end)).toMatch("Mocking.spec.luau:%d+: strict expects a mock or a table of mocks, got { 1 }$")
		end)
	end)

	describe("verification", function()
		test("toHaveBeenCalledBefore compares first calls across mocks", function()
			local fs = mock({ open = function() end, close = function() end })
			local other = Playthrough.jest.fn().mockName("other")
			fs.open()
			fs.close()
			expect(fs.open).toHaveBeenCalledBefore(fs.close)
			expect(fs.close).never.toHaveBeenCalledBefore(fs.open)
			expect(failure(function()
				expect(fs.close).toHaveBeenCalledBefore(fs.open)
			end)).toBe("expected close to have been called before open, but open was called first")
			expect(failure(function()
				expect(fs.open).toHaveBeenCalledBefore(other)
			end)).toBe("expected open to have been called before other, but other was never called")
			expect(failure(function()
				expect(other).toHaveBeenCalledBefore(fs.open)
			end)).toBe("expected other to have been called before open, but other was never called")
			expect(failure(function()
				expect(fs.open).never.toHaveBeenCalledBefore(fs.close)
			end)).toBe("expected open not to have been called before close")
		end)

		test("toHaveNoOtherCalls passes once every call was checked", function()
			local fs = mock({ readFile = function() end, writeFile = function() end })
			fs.readFile("a")
			fs.writeFile("b", "x")
			fs.readFile("c")
			expect(fs.readFile).toHaveBeenCalledWith("a")
			expect(failure(function()
				expect(fs).toHaveNoOtherCalls()
			end)).toBe('expected no calls but the checked ones; also called: writeFile("b", "x"), readFile("c")')
			expect(fs.readFile).toHaveBeenLastCalledWith("c")
			expect(fs.writeFile).toHaveBeenNthCalledWith(1, "b", "x")
			expect(fs).toHaveNoOtherCalls()
			expect(failure(function()
				expect(fs).never.toHaveNoOtherCalls()
			end)).toBe("expected calls besides the checked ones")
		end)

		test("toHaveBeenCalled and toHaveBeenCalledTimes check every call when they pass", function()
			local a, b = Playthrough.jest.fn(), Playthrough.jest.fn()
			a()
			a()
			b()
			expect(a).never.toHaveBeenCalledTimes(1)
			expect(failure(function()
				expect(a).toHaveNoOtherCalls()
			end)).toBe("expected no calls but the checked ones; also called: mock(), mock()")
			expect(a).toHaveBeenCalledTimes(2)
			expect(a).toHaveNoOtherCalls()
			expect(b).toHaveBeenCalled()
			expect(b).toHaveNoOtherCalls()
		end)

		test("toHaveNoOtherCalls needs a mock or a table of them", function()
			expect(failure(function()
				expect({}).toHaveNoOtherCalls()
			end)).toBe("toHaveNoOtherCalls expects a mock function or a table of them, got {  }")
		end)
	end)

	describe("after each test", function()
		local shared = mock({ greet = function() end })
		local target = {
			add = function(a: number, b: number): number
				return a + b
			end,
		}
		local original = target.add

		test("a test stubs and spies", function()
			when(shared.greet).returns("hi")
			Playthrough.mocked(shared.greet).mockName("changed")
			Playthrough.strict(shared)
			Playthrough.jest.spyOn(target, "add").mockReturnValue(0)
			expect(shared.greet()).toBe("hi")
			expect(target.add(1, 2)).toBe(0)
		end)

		test("the next test sees none of it", function()
			expect(shared.greet()).toBeNil()
			expect(Playthrough.mocked(shared.greet).getMockName()).toBe("greet")
			expect(target.add).toBe(original)
			expect(target.add(1, 2)).toBe(3)
		end)

		test("restoreAllMocks in the spec itself still works", function()
			Playthrough.jest.spyOn(target, "add")
			Playthrough.jest.restoreAllMocks()
			expect(target.add).toBe(original)
		end)
	end)

	describe("jest's mock functions", function()
		test("an implementation once comes before the default, and the default can be read back", function()
			local fn = Playthrough.jestGlobals().jest.fn()
			local function default()
				return "default"
			end
			fn.mockImplementation(default)
			fn.mockImplementationOnce(function()
				return "once"
			end)
			expect(fn()).toBe("once")
			expect(fn()).toBe("default")
			expect(fn.getMockImplementation()).toBe(default)
		end)

		test("spyOn needs a function, and clear and reset all reach every mock", function()
			local jest = Playthrough.jestGlobals().jest
			expect(function()
				jest.spyOn({ price = 5 }, "price")
			end).toThrow("spyOn: price is not a function")
			local fn = jest.fn(function()
				return 1
			end)
			fn()
			jest.clearAllMocks()
			expect(fn).never.toHaveBeenCalled()
			jest.resetAllMocks()
			expect(fn()).toBeNil()
		end)
	end)
end)
