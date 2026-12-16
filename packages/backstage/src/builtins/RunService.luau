--!strict
-- RunService in a stage. Keeps: each frame of stage:advance (60 Hz unless the cloud's frameRate says) fires, in Roblox's order,
-- the BindToRenderStep functions by priority, PreRender and RenderStepped (client only), PreAnimation,
-- Stepped and PreSimulation, then PostSimulation and Heartbeat; IsServer and IsClient by the
-- stage's side; IsStudio false and IsRunning true. Does not claim frame timing, physics or
-- RenderPriority's meaning beyond order.

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local service = engine.service("RunService")
	local client = engine.side == "client"
	local steps: { { name: string, priority: number, callback: (number) -> () } } = {}

	engine.builtin("RunService", {
		IsServer = function()
			return not client
		end,
		IsClient = function()
			return client
		end,
		IsStudio = function()
			return false
		end,
		IsRunning = function()
			return true
		end,
		IsRunMode = function()
			return false
		end,
		IsEdit = function()
			return false
		end,
		BindToRenderStep = function(_, name: string, priority: number, callback: (number) -> ())
			assert(client, "BindToRenderStep can only be used on the client")
			table.insert(steps, { name = name, priority = priority, callback = callback })
			table.sort(steps, function(a, b)
				return a.priority < b.priority
			end)
		end,
		UnbindFromRenderStep = function(_, name: string)
			for index = #steps, 1, -1 do
				if steps[index].name == name then
					table.remove(steps, index)
				end
			end
		end,
	})

	table.insert(engine.frames, function(dt: number)
		local now = engine.scheduler.now()
		if client then
			for _, step in table.clone(steps) do
				engine.scheduler.spawn(step.callback, dt)
			end
			membrane.fire(service, "PreRender", dt)
			membrane.fire(service, "RenderStepped", dt)
		end
		membrane.fire(service, "PreAnimation", dt)
		membrane.fire(service, "Stepped", now, dt)
		membrane.fire(service, "PreSimulation", dt)
		membrane.fire(service, "PostSimulation", dt)
		membrane.fire(service, "Heartbeat", dt)
	end)
	return nil
end
