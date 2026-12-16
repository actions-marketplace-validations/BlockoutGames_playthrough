--!strict
-- The stand-ins' contracts on the real engine: the checks a unit-spec stage (Backstage) is held to
-- (Playthrough's tests/backstage/contracts.spec.luau), here with Roblox's own game, Instance and task.wait, and the
-- session's DataStores.
local Playthrough = require("../../../DevPackages/Playthrough")

return Playthrough.spec(function()
	local function engine()
		return {
			game = game,
			Instance = Instance,
			Enum = Enum,
			DateTime = DateTime,
			Random = Random,
			dataStores = Playthrough.dataStores(),
			advance = function(seconds: number)
				task.wait(seconds)
			end,
		}
	end
	for _, contract in
		{
			require("../../shared/contracts/Instance"),
			require("../../shared/contracts/Services"),
			require("../../shared/contracts/Spatial"),
			require("../../shared/contracts/Saves"),
			require("../../shared/contracts/DateTime"),
			require("../../shared/contracts/Random"),
		} :: { any }
	do
		contract(Playthrough.test, Playthrough.expect, engine)
	end
end)
