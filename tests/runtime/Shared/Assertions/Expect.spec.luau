--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Expect = require("../../../../packages/runtime/src/Shared/Assertions/Expect")
local Locator = require("../../../../packages/runtime/src/Shared/Locator")
local test, expect = Playthrough.test, Playthrough.expect

-- The message a failing expectation throws, or nil when it passes.
local function failure(run: () -> ()): string?
	local ok, problem: any = pcall(run)
	if ok then
		return nil
	end
	assert(Expect.isFailure(problem), `not a Playthrough failure: {problem}`)
	return (problem :: any).message
end

return Playthrough.spec(function()
	test("value matchers pass and fail with readable messages", function()
		expect(failure(function()
			expect(1).toBe(1)
		end)).toBeNil()
		expect(failure(function()
			expect(1).toBe(2)
		end)).toBe("expected 1 to be 2")
		expect(failure(function()
			expect({ a = 1 }).toEqual({ a = 2 })
		end)).toBe("not equal: .a: got 1, expected 2")
		expect(failure(function()
			expect("abc").toHaveLength(2)
		end)).toBe("expected length 2, got 3")
	end)

	test("never inverts a matcher", function()
		expect(1).never.toBe(2)
		expect(failure(function()
			expect(nil).never.toBeNil()
		end)).toBe("expected a value, got nil")
	end)

	test("matchers accept a colon call too", function()
		local expectation = expect(3) :: any
		expectation:toBe(3)
		expect(failure(function()
			expectation:toBe(4)
		end)).toBe("expected 3 to be 4")
	end)

	test("comparisons, closeness, contain and match", function()
		expect(5).toBeGreaterThan(4)
		expect(5).toBeGreaterThanOrEqual(5)
		expect(4).toBeLessThan(5)
		expect(4).toBeLessThanOrEqual(4)
		expect(0.1 + 0.2).toBeCloseTo(0.3, 5)
		expect({ "a", "b" }).toContain("b")
		expect("hello world").toContain("o w")
		expect("Coins: 12").toMatch("%d+")
		expect(false).toBeFalsy()
		expect(0).toBeTruthy()
	end)

	test("toThrow matches a part of the message", function()
		expect(function()
			error("boom: out of coins")
		end).toThrow("out of coins")
		expect(failure(function()
			expect(function() end).toThrow()
		end)).toBe("expected the function to throw")
		-- With no pattern, a function that throws passes, and fails under never.
		expect(function()
			error("boom")
		end).toThrow()
		expect(failure(function()
			expect(function()
				error("boom")
			end).never.toThrow()
		end)).toContain("expected the function not to throw")
	end)

	test("expect.poll retries until the read passes", function()
		local reads = 0
		expect
			.poll(function()
				reads += 1
				return reads
			end, { timeout = 1, interval = 0 })
			.toBe(3)
		expect(reads).toBe(3)
	end)

	test("expect.poll fails after its timeout", function()
		local message = failure(function()
			expect
				.poll(function()
					return 1
				end, { timeout = 0.05, interval = 0.01 })
				.toBe(2)
		end)
		expect(message).toBe("expected 1 to be 2 (polled for 0.05s)")
	end)

	test("a call matcher lists the first five calls and counts the rest", function()
		local fn = Playthrough.jestGlobals().jest.fn()
		for index = 1, 7 do
			fn(index)
		end
		expect(failure(function()
			expect(fn).toHaveBeenCalledWith(9)
		end)).toContain("{ 5 }, ... 2 more")
	end)

	test("toHaveProperty fails on a path through a value that is not a table", function()
		expect(failure(function()
			expect({ coins = 5 }).toHaveProperty("coins.gold")
		end)).never.toBeNil()
	end)

	test("toMatchSnapshot refuses property matchers", function()
		expect(function()
			(expect({}) :: any).toMatchSnapshot({ id = 1 })
		end).toThrow("toMatchSnapshot: property matchers are not supported yet")
	end)

	test("arrayContaining wants a table holding every item", function()
		expect(5).never.toEqual(expect.arrayContaining({ 1 }))
		expect({ 1, 2 }).never.toEqual(expect.arrayContaining({ 3 }))
		expect({ 1, 2 }).toEqual(expect.arrayContaining({ 2 }))
	end)

	test("a locator assertion fails hard, or soft records it, whatever way the session answers", function()
		-- A client handle whose answers are given: a result, a failure, or an error.
		local answer: any
		local owner = {
			_actionTimeout = function()
				return 0
			end,
			_send = function(): any
				if type(answer) == "function" then
					return answer()
				end
				return answer
			end,
		}
		local buy = Locator.new(owner :: any, { { kind = "name", name = "Buy" } })
		answer = { pass = false, message = "not visible" }
		expect(failure(function()
			expect(buy).toBeVisible()
		end)).toBe("not visible")

		local outer = Expect.softFailures
		Expect.softFailures = {}
		expect.soft(buy).toBeVisible()
		answer = function()
			Expect.fail("hidden by the shop", "- Frame")
		end
		expect.soft(buy).toBeVisible()
		expect.soft(buy).toMatchScreenSnapshot()
		local recorded = Expect.softFailures
		answer = function()
			error("the client left", 0)
		end
		local _, broken = pcall(function()
			expect.soft(buy).toBeVisible()
		end)
		local _, brokenSnapshot = pcall(function()
			expect.soft(buy).toMatchScreenSnapshot()
		end)
		Expect.softFailures = outer
		expect(#recorded).toBe(3)
		expect(recorded[1].message).toBe("not visible")
		expect(recorded[2].message).toBe("hidden by the shop")
		expect(recorded[2].snapshot).toBe("- Frame")
		expect(recorded[3].snapshot).toBe("- Frame")
		expect(broken).toBe("the client left")
		expect(brokenSnapshot).toBe("the client left")
	end)
end)
