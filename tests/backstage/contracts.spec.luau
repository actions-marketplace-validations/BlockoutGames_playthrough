--!strict
-- The stand-ins' contracts on a unit-spec stage. The contracts themselves are in
-- fixtures/demo/tests/shared/contracts, where the demo's integration specs run the same checks
-- on the real engine in Studio (fixtures/demo/tests/integration/contracts), all but Players, which
-- needs an engine that adds players. The stages come from the CLI's source, so the run measures
-- the stand-ins these checks reach.
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../packages/runtime/src")
local Stage = require("../../packages/cli/src/unit/stage")
local datatypes = require("../../packages/backstage/src/datatypes")
local datetime = require("../../packages/backstage/src/datetime")

return Playthrough.spec(function()
	local function engine()
		local stage = Stage.new({ runtime = "packages/runtime/src" }, nil, Mock)
		return {
			game = stage.game,
			Instance = stage.Instance,
			Enum = stage.Enum,
			DateTime = datetime.new(os.time), -- a stage's, on Lune's clock: the checks convert, never read now
			Random = datatypes.stageGlobals.Random,
			dataStores = stage:dataStores(),
			advance = function(seconds: number)
				stage:advance(seconds)
			end,
			join = function(userId: number?): any
				return stage:join(userId)
			end,
			leave = function(player: any)
				stage:leave(player)
			end,
			spawn = function(player: any): any
				return stage:spawn(player)
			end,
			defer = stage.task.defer,
		}
	end
	for _, contract in
		{
			require("../../fixtures/demo/tests/shared/contracts/Instance"),
			require("../../fixtures/demo/tests/shared/contracts/Services"),
			require("../../fixtures/demo/tests/shared/contracts/Spatial"),
			require("../../fixtures/demo/tests/shared/contracts/Players"),
			require("../../fixtures/demo/tests/shared/contracts/Saves"),
			require("../../fixtures/demo/tests/shared/contracts/DateTime"),
			require("../../fixtures/demo/tests/shared/contracts/Random"),
		} :: { any }
	do
		contract(Playthrough.test, Playthrough.expect, engine)
	end
end)
