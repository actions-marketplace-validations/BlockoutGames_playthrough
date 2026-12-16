--!strict
-- Code that waits, for the stage's clock in tests/backstage.
local Clock = {}

-- A thread of its own that sleeps two seconds, then notes how long it slept and the time.
function Clock.start(log: { any })
	task.spawn(function()
		local slept = task.wait(2)
		table.insert(log, { slept = slept, clock = os.clock(), unix = DateTime.now().UnixTimestamp - os.time() })
	end)
end

-- Sleeps on the caller's thread.
function Clock.nap(seconds: number): number
	task.wait(seconds)
	return os.clock()
end

return Clock
