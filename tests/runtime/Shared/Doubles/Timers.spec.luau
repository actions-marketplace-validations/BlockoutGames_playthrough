--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Runner = require("../../../../packages/runtime/src/Shared/Spec/Runner")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local Timers = require("../../../../packages/runtime/src/Shared/Doubles/Timers")
local realTask = require("@lune/task")
local test, expect, timers = Playthrough.test, Playthrough.expect, Playthrough.timers

-- What a module under test sees as `task` and `os`.
local fakeTask: any, fakeOs: any = Timers.task, Timers.os

return Playthrough.spec(function()
	test.afterEach(function()
		timers.useReal()
	end)

	test("delayed calls run when the clock reaches them, in order", function()
		timers.useFake()
		local calls = {}
		fakeTask.delay(2, function(name: string)
			table.insert(calls, name)
		end, "two")
		fakeTask.delay(1, function()
			table.insert(calls, "one")
		end)
		fakeTask.defer(function()
			table.insert(calls, "deferred")
		end)
		expect(timers.pending()).toBe(3)
		timers.advance(0)
		expect(calls).toEqual({ "deferred" })
		timers.advance(1.5)
		expect(calls).toEqual({ "deferred", "one" })
		timers.advance(0.5)
		expect(calls).toEqual({ "deferred", "one", "two" })
		expect(timers.pending()).toBe(0)
	end)

	test("task.wait resumes its thread with the time it waited, and os.clock follows", function()
		timers.useFake()
		local started = fakeOs.clock()
		local waited: number? = nil
		realTask.spawn(function()
			waited = fakeTask.wait(3)
		end)
		timers.advance(2)
		expect(waited).toBeNil()
		timers.advance(1)
		expect(waited).toBeCloseTo(3, 6)
		expect(fakeOs.clock() - started).toBeCloseTo(3, 6)
	end)

	test("runAll runs what timers schedule; runOnlyPending only what was pending", function()
		timers.useFake()
		local count = 0
		local function again()
			count += 1
			if count < 3 then
				fakeTask.delay(1, again)
			end
		end
		fakeTask.delay(1, again)
		timers.runOnlyPending()
		expect(count).toBe(1)
		timers.runAll()
		expect(count).toBe(3)
	end)

	test("a timer that schedules itself forever stops runAll", function()
		timers.useFake()
		local function forever()
			fakeTask.defer(forever)
		end
		fakeTask.defer(forever)
		expect(function()
			timers.runAll()
		end).toThrow("does a timer schedule itself forever?")
	end)

	test("cancel drops a pending timer, and a timer's error reaches advance", function()
		timers.useFake()
		local ran = false
		local thread = fakeTask.delay(1, function()
			ran = true
		end)
		fakeTask.cancel(thread)
		fakeTask.delay(2, function()
			error("timer broke")
		end)
		expect(function()
			timers.advance(2)
		end).toThrow("timer broke")
		expect(ran).toBe(false)
	end)

	test("os.time follows the fake clock from the time it is set to", function()
		timers.useFake()
		timers.setSystemTime(1000)
		timers.advance(61)
		expect(fakeOs.time()).toBe(1061)
		-- Steps that don't add up exactly in floating point still give whole seconds.
		for _ = 1, 10 do
			timers.advance(0.1)
		end
		expect(fakeOs.time()).toBe(1062)
	end)

	test("real timers pass through, and the module's own task is the fake one", function()
		expect(fakeOs.clock()).toBeCloseTo(os.clock(), 1)
		-- This spec's `task` is the one `playthrough test` gives every module outside the runtime.
		expect(task).toBe(fakeTask)
		local delayed = fakeTask.delay(60, function() end)
		local deferred = fakeTask.defer(function() end)
		expect(type(delayed)).toBe("thread")
		expect(type(deferred)).toBe("thread")
		fakeTask.cancel(delayed)
		fakeTask.cancel(deferred)
		expect(type(fakeTask.wait(0))).toBe("number")
		local spawned = false
		fakeTask.spawn(function()
			spawned = true
		end)
		expect(spawned).toBe(true)
		expect(fakeOs.time({ year = 2020, month = 1, day = 2, hour = 0 })).toBe(
			os.time({ year = 2020, month = 1, day = 2, hour = 0 })
		)
		timers.useFake()
		timers.useFake() -- a second call keeps the clock where it is
		-- A thread that has already finished when its time comes is passed over.
		local done = coroutine.create(function() end)
		coroutine.resume(done)
		fakeTask.delay(1, done)
		timers.advance(1)
		expect(timers.pending()).toBe(0)
		local fired = false
		task.delay(10, function()
			fired = true
		end)
		timers.advance(10)
		expect(fired).toBe(true)
	end)

	test("the runner puts real time back after each test", function()
		local results = Runner.run(
			Spec.collect(Spec.define(function()
				Spec.test("fakes", function()
					timers.useFake()
				end)
			end)),
			{
				scheduler = {
					spawn = realTask.spawn :: any,
					cancel = realTask.cancel,
					step = function()
						realTask.wait()
					end,
					clock = os.clock,
				},
			}
		)
		expect(results[1].status).toBe("passed")
		expect(fakeOs.clock()).toBeCloseTo(os.clock(), 1) -- real again after the run
	end)

	test("fake timers move the clock of each stage the spec made, as they move their own", function()
		timers.useFake()
		local stage = Playthrough.backstage()
		local Waits = stage:require("tests/runtime/Shared/Doubles/Waits.luau")
		Waits.start("shop")
		expect(timers.pending()).toBe(2)
		timers.advance(2)
		expect(Waits.log).toEqual({ "shop delay" })
		timers.runAll()
		expect(Waits.log).toEqual({ "shop delay", "shop wait" })
		expect(timers.pending()).toBe(0)
	end)

	test("stages on one cloud share a clock, which fake timers move once", function()
		timers.useFake()
		local cloud = Playthrough.cloud()
		local first, second = Playthrough.backstage({ cloud = cloud }), Playthrough.backstage({ cloud = cloud })
		local Waits = first:require("tests/runtime/Shared/Doubles/Waits.luau")
		local Others = second:require("tests/runtime/Shared/Doubles/Waits.luau")
		Waits.start("one")
		Others.start("two")
		expect(timers.pending()).toBe(4)
		local started = first.game.Workspace:GetServerTimeNow()
		timers.runOnlyPending()
		expect(first.game.Workspace:GetServerTimeNow() - started).toBeCloseTo(5, 1)
		expect(Waits.log).toEqual({ "one delay", "one wait" })
		expect(Others.log).toEqual({ "two delay", "two wait" })
	end)

	test("a stage's timer that schedules itself forever stops runAll with why", function()
		timers.useFake()
		local stage = Playthrough.backstage()
		local Waits = stage:require("tests/runtime/Shared/Doubles/Waits.luau")
		Waits.forever()
		local limit = Timers.LIMIT
		Timers.LIMIT = 50
		local ok, problem = pcall(timers.runAll :: any)
		Timers.LIMIT = limit
		expect(ok).toBe(false)
		expect(problem).toBe("ran 50 timers and more are due: does a timer schedule itself forever?")
	end)
end)
