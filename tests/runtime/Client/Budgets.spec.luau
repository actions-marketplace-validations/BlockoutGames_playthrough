--!strict
-- The client's perf sampling, in a client stage: frames from Heartbeat, memory and data sent from Stats.
local Playthrough = require("../../../packages/runtime/src")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("measures frames, memory growth and the peak send rate from reset", function()
		local stage = Playthrough.backstage({ side = "client" })
		local memory = 500
		stage:stub("Stats", "GetTotalMemoryUsageMb", function()
			return memory
		end)
		local stats = stage.game:GetService("Stats")
		stage:set(stats, "DataSendKbps", 0)
		local Monitor = stage:require("packages/runtime/src/Client/Budgets.luau")
		Monitor.reset()
		stage:advance(1 / 60)
		memory = 530
		stage:set(stats, "DataSendKbps", 12)
		stage:advance(1 / 60)
		local measured = Monitor.read()
		expect(measured.frames).toBe(2)
		expect(measured.memory).toBe(30)
		expect(measured.dataSent).toBe(12)
	end)
end)
