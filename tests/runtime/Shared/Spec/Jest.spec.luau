--!strict
local Mock = require("../../../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../../../packages/runtime/src")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local test, expect = Playthrough.test, Playthrough.expect

-- The message a failing expectation gives.
local function failure(run: () -> ()): string
	local ok, problem = pcall(run :: any)
	expect(ok).toBe(false)
	return if type(problem) == "table" then problem.message else tostring(problem)
end

return Playthrough.spec(function()
	test("a mock records calls and plays back return values in order", function()
		local mock, fn = Mock.fn()
		mock.mockReturnValueOnce(1).mockReturnValue(2)
		expect(fn("a")).toBe(1)
		expect(mock("b", 3)).toBe(2)
		local calls: { any } = { { "a" }, { "b", 3 :: any } }
		expect(mock.mock.calls).toEqual(calls)
		expect(fn).toHaveBeenCalledTimes(2)
		expect(mock).toHaveBeenLastCalledWith("b", 3)
		expect(mock).toHaveBeenNthCalledWith(1, "a")
		mock:mockImplementation(function(x: number)
			return x * 10
		end)
		expect(fn(4)).toBe(40)
		mock.mockClear()
		expect(mock).never.toHaveBeenCalled()
	end)

	test("a mock nothing holds is freed with what it recorded, and one held by its function is not", function()
		local freed: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
		local _, kept = Mock.fn()
		do
			local mock, fn = Mock.fn()
			local recorded = {}
			fn(recorded)
			freed[mock], freed[recorded] = true, true
		end
		-- Until the collector finishes a cycle: a long run leaves a larger heap to get through.
		for _ = 1, 2000 do
			if next(freed) == nil then
				break
			end
			for _ = 1, 2000 do
				local _garbage = table.create(64)
			end
		end
		expect(next(freed)).toBeNil()
		expect(Mock.isMock(kept)).toBe(true)
	end)

	test("a mock keeps each call's argument count, trailing nils included", function()
		local mock, fn = Mock.fn()
		fn("a", nil, nil)
		fn()
		expect(mock.mock.calls[1].n).toBe(3)
		expect(mock.mock.calls[2].n).toBe(0)
		expect(mock.mock.lastCall.n).toBe(0)
		expect(mock.mock.calls).toEqual({ { "a" }, {} })
		expect(fn).toHaveBeenCalledWith("a")
	end)

	test("a mock that throws records it and throws on", function()
		local mock = Mock.fn(function()
			error("boom", 0)
		end)
		expect(function()
			mock()
		end).toThrow("boom")
		expect(mock.mock.results[1].type).toBe("throw")
	end)

	test("mock matchers say what was called instead", function()
		local mock = Mock.fn()
		mock(1)
		expect(failure(function()
			expect(mock).toHaveBeenCalledWith(2)
		end)).toContain("calls: { 1 }")
		expect(failure(function()
			expect(print).toHaveBeenCalled()
		end)).toContain("expects a mock function")
	end)

	test("asymmetric matchers inside toEqual and call checks", function()
		expect({ id = 7, name = "Ada", tags = { "a", "b" } }).toEqual({
			id = expect.any("number"),
			name = expect.stringContaining("Ad"),
			tags = expect.arrayContaining({ "b" }),
		})
		expect({ nested = { x = 1, y = 2 } }).toEqual({ nested = expect.objectContaining({ x = 1 }) })
		local mock = Mock.fn()
		mock("hello", {})
		expect(mock).toHaveBeenCalledWith(expect.stringMatching("^he"), expect.anything())
		expect(failure(function()
			expect({ id = "7" }).toEqual({ id = expect.any("number") })
		end)).toContain('.id: got "7", expected any number')
	end)

	test("toMatchObject, toHaveProperty, toContainEqual and the rest", function()
		expect({ a = 1, b = { c = 2, d = 3 } }).toMatchObject({ b = { c = 2 } })
		expect({ a = { b = { 1, 2 } } }).toHaveProperty("a.b.2", 2)
		expect({ a = { b = 1 } }).toHaveProperty({ "a", "b" })
		expect({ a = 1 }).never.toHaveProperty("z")
		expect({ { x = 1 }, { x = 2 } }).toContainEqual({ x = 2 })
		expect(0 / 0).toBeNan()
		expect(1).toBeDefined()
		expect(nil).toBeUndefined()
		expect({ 1 }).toStrictEqual({ 1 })
		expect(failure(function()
			expect({ a = 1 }).toMatchObject({ a = 2 })
		end)).toContain(".a: got 1, expected 2")
	end)

	test("expect.extend adds a matcher, never included", function()
		expect.extend({
			toBeEven = function(_, received)
				return {
					pass = received % 2 == 0,
					message = function()
						return `expected {received} to be even`
					end,
				}
			end,
		})
		expect(4).toBeEven()
		expect(3).never.toBeEven()
		expect(failure(function()
			expect(3).toBeEven()
		end)).toBe("expected 3 to be even")
	end)

	test("spyOn calls through and restores the original", function()
		local target = {
			add = function(a: number, b: number): number
				return a + b
			end,
		}
		local original = target.add
		local spy = Mock.spyOn(target, "add")
		expect(target.add(1, 2)).toBe(3)
		expect(spy).toHaveBeenCalledWith(1, 2)
		spy.mockRestore()
		expect(target.add).toBe(original)
	end)

	-- This file's own name ends in Spec/Jest.spec.luau, which once read as the Jest module.
	test("a test declared in a file named Jest.spec.luau gets its own line", function()
		local here: number = debug.info(1, "l")
		local definition = Spec.define(function()
			test("inner", function() end)
		end)
		expect(Spec.collect(definition).tests[1].line).toBe(here + 2)
	end)
end)
