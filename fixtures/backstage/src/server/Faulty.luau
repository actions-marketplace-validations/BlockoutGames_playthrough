--!strict
-- Code whose threads fail, for ScriptContext.Error in tests/backstage.
local Faulty = {}

-- Fails with `problem` in a thread of its own, once the caller has gone on.
function Faulty.later(problem: any)
	task.defer(function()
		error(problem)
	end)
end

return Faulty
