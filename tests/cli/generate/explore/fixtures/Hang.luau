--!strict
-- A module for the test generator's specs whose calls never end unless cut off: a loop that reads a
-- field of an argument per step, and one that catches the error that stops it.
local Hang = {}

-- The first step from 1 that `skip` does not hold, up to `count`.
function Hang.first(count: number, skip: { [number]: boolean }?): number
	for step = 1, count do
		if not (skip and skip[step]) then
			return step
		end
	end
	return count
end

function Hang.swallow(): boolean
	while true do
		pcall(function()
			local steps = 0
			while true do
				steps += 1
			end
		end)
	end
end

return Hang
