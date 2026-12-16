--!strict
-- A module for the test generator's specs that reads the clock and waits.
local Cooldown = {}

function Cooldown.stamp(): number
	return os.time()
end

function Cooldown.since(): { started: number, label: string }
	return { started = os.clock(), label = "since" }
end

function Cooldown.later(log: { string })
	task.delay(2, function()
		table.insert(log, "done")
	end)
end

return Cooldown
