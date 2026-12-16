--!strict
-- The game itself in a stage. Keeps: the place's identity as Studio gives an unpublished place
-- (PlaceId, GameId, CreatorId, PlaceVersion and PrivateServerOwnerId 0, PrivateServerId ""), which
-- stage:set changes; IsLoaded (a client's game is loaded from the start; a server's
-- says false, as a running Studio server does);
-- Workspace:GetServerTimeNow, the cloud's clock as Unix time, which every stage of a cloud shares;
-- BindToClose, whose functions stage:close runs, each in its own thread, after every player has
-- left, moving the clock on until they return or 30 seconds pass, as Roblox waits for them. Does
-- not claim the frames a real shutdown still runs, or a client's clock drifting from the server's.

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local bound: { () -> () } = {}
	engine.membrane.classValues.DataModel = {
		PlaceId = 0,
		GameId = 0,
		CreatorId = 0,
		PlaceVersion = 0,
		PrivateServerOwnerId = 0,
		PrivateServerId = "",
	}
	engine.builtin("Workspace", {
		GetServerTimeNow = function(): number
			return engine.scheduler.unixTime()
		end,
	})
	engine.builtin("DataModel", {
		IsLoaded = function(): boolean
			return engine.side == "client"
		end,
		BindToClose = function(_, callback: () -> ())
			assert(engine.side == "server", "BindToClose can only be called on the server")
			table.insert(bound, callback)
		end,
	})
	table.insert(engine.closing, function()
		local running = 0
		for _, callback in bound do
			running += 1
			engine.scheduler.spawn(function()
				local ok, problem = pcall(callback :: any)
				running -= 1
				if not ok then
					error(problem, 0)
				end
			end)
		end
		local waited = 0
		while running > 0 and waited < 30 do
			engine.scheduler.advance(engine.scheduler.frameTime)
			waited += engine.scheduler.frameTime
		end
	end)
end
