--!strict
-- Game code that waits, for the fake timers spec to run in a stage: what it did, in order.
local Waits = { log = {} :: { string } }

function Waits.start(name: string)
	task.delay(2, function()
		table.insert(Waits.log, `{name} delay`)
	end)
	task.spawn(function()
		task.wait(5)
		table.insert(Waits.log, `{name} wait`)
	end)
end

-- A timer that schedules the next one, forever.
function Waits.forever()
	local function again()
		task.delay(1, again)
	end
	task.delay(1, again)
end

return Waits
