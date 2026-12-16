--!strict
local Budgets = require("../../../../packages/runtime/src/Shared/Assertions/Budgets")
local Expect = require("../../../../packages/runtime/src/Shared/Assertions/Expect")
local Playthrough = require("../../../../packages/runtime/src")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local test, expect = Playthrough.test, Playthrough.expect

local function measured(overrides: { [string]: number }?): Budgets.Measured
	local values: any = {
		frames = 120,
		frameTime = 16.7,
		worstFrame = 20,
		worstFrameAt = 0.5,
		memory = 3,
		memoryAt = 1,
		dataSent = 2,
		dataSentAt = 1.5,
	}
	for name, value in (overrides or {}) :: { [string]: number } do
		values[name] = value
	end
	return values
end

-- A session whose clients answer "budgets" with what is given (an error for a client that left).
local function session(answers: { any }): any
	local clients = {}
	for index in answers do
		table.insert(clients, { index = index })
	end
	local fake = { clients = clients, asked = {} :: { any } }
	function fake._exchange(self, client, name, args)
		table.insert(self.asked, { client = client.index, name = name, reset = args.reset })
		local answer = answers[client.index]
		if answer == "left" then
			error("client has left the test", 0)
		end
		return if args.reset then nil else answer
	end
	return fake
end

-- Swaps the clock expect uses for one that `advance` moves.
local function fakeClock(): (() -> (), (number) -> ())
	local saved = Expect.clock
	local now = 0
	Expect.clock = {
		now = function()
			return now
		end,
		wait = function(seconds)
			now += seconds
		end,
	}
	return function()
		Expect.clock = saved
	end, function(seconds)
		now += seconds
	end
end

return Playthrough.spec(function()
	test("toFinishWithin times the function, and .never inverts it", function()
		local restore, advance = fakeClock()
		local ok, problem = pcall(function()
			expect(function()
				advance(0.2)
			end).toFinishWithin(0.5)
			expect(function()
				advance(0.75)
			end).never.toFinishWithin(0.5)
			expect(function()
				expect(function()
					advance(0.75)
				end).toFinishWithin(0.5)
			end).toThrow("expected the function to finish within 0.5s, it took 0.750s")
			expect(function()
				expect(function()
					advance(0.1)
				end).never.toFinishWithin(0.5)
			end).toThrow("expected the function to take longer than 0.5s, it finished in 0.100s")
			expect(function()
				expect(5).toFinishWithin(1)
			end).toThrow("toFinishWithin expects a function")
		end)
		restore()
		assert(ok, problem)
	end)

	test("toFinishWithin measures real time in a unit spec", function()
		expect(function()
			local _ = 1 + 1
		end).toFinishWithin(1)
	end)

	test("the 95th percentile, by nearest rank", function()
		local frames = {}
		for index = 1, 100 do
			frames[index] = index
		end
		expect(Budgets.percentile(frames, 0.95)).toBe(95)
		expect(Budgets.percentile({ 40, 10 }, 0.95)).toBe(40)
		expect(Budgets.percentile({}, 0.95)).toBe(0)
	end)

	test("each breach says the value, the budget, the client and when", function()
		local limits = { frameTime = 16, memory = 50, dataSent = 10 }
		expect(Budgets.breaches(limits, measured(), 1)).toEqual({
			"client 1: frame time 16.7 ms (95th percentile of 120 frames) is over the budget of 16 ms; the slowest frame took 20 ms, 0.5s into the test",
		})
		expect(Budgets.breaches(limits, measured({ frameTime = 12, memory = 64.27, dataSent = 31 }), 2)).toEqual({
			"client 2: memory grew 64.3 MB, over the budget of 50 MB, at its peak 1s into the test",
			"client 2: data sent reached 31 KB/s, over the budget of 10 KB/s, 1.5s into the test",
		})
		expect(Budgets.breaches({ dataSent = 10 }, measured({ frameTime = 500 }), 1)).toEqual({})
		expect(Budgets.breaches({ frameTime = 1 }, measured({ frames = 0, frameTime = 0 }), 1)).toEqual({})
	end)

	test("a test over budget on any client fails with every breach", function()
		local fake = session({ measured(), measured({ frameTime = 40 }), "left" })
		local limits = { frameTime = 33 }
		Budgets.start(fake, limits)
		local result: any = { name = "buys", status = "passed", seconds = 1, steps = {}, logs = {} }
		Budgets.finish(fake, limits, result)
		expect(result.status).toBe("failed")
		expect(result.error).toBe(
			"over budget:\n  client 2: frame time 40 ms (95th percentile of 120 frames) is over the budget of 33 ms; the slowest frame took 20 ms, 0.5s into the test"
		)
		expect(#fake.asked).toBe(6)
		expect(fake.asked[1]).toEqual({ client = 1, name = "budgets", reset = true })
		expect(fake.asked[4]).toEqual({ client = 1, name = "budgets", reset = false })

		local failed: any = { name = "sells", status = "failed", error = "boom", seconds = 1, steps = {}, logs = {} }
		Budgets.finish(fake, limits, failed)
		expect(failed.error).toContain("boom\nover budget:\n  client 2: frame time 40 ms")
	end)

	test("without budgets nothing is sent, and a skipped test is not read", function()
		local fake = session({ measured({ frameTime = 99 }) })
		Budgets.start(fake, nil)
		local result: any = { name = "a", status = "passed", seconds = 0, steps = {}, logs = {} }
		Budgets.finish(fake, nil, result)
		Budgets.finish(fake, { frameTime = 1 }, { name = "b", status = "skipped", seconds = 0, steps = {}, logs = {} })
		expect(#fake.asked).toBe(0)
		expect(result.status).toBe("passed")
	end)

	test("the spec option is checked as the spec loads", function()
		local ok = Spec.define({ budgets = { frameTime = 33, memory = 100, dataSent = 50 } }, function() end)
		expect(ok.options.budgets).toEqual({ frameTime = 33, memory = 100, dataSent = 50 })
		expect(function()
			Spec.define({ budgets = { fps = 60 } } :: any, function() end)
		end).toThrow("no budget fps; use frameTime, memory or dataSent")
		expect(function()
			Spec.define({ budgets = { memory = -1 } }, function() end)
		end).toThrow("budgets.memory must be a positive number")
		expect(function()
			Spec.define({ budgets = 5 } :: any, function() end)
		end).toThrow("spec option budgets must be a table")
	end)

	test("a test within budget on every client is left as it was", function()
		local fake = session({ measured({ frameTime = 10 }) })
		local result: any = { name = "a", status = "passed", seconds = 0, steps = {}, logs = {} }
		Budgets.finish(fake, { frameTime = 33 }, result)
		expect(result.status).toBe("passed")
		expect(result.error).toBeNil()
	end)
end)
