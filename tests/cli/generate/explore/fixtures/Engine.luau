--!strict
-- A module for the test generator's specs that needs the engine: a service, an engine method
-- with no stand-in in unit specs, output, and a delay.
local Players: any = game:GetService("Players")
local StudioTestService: any = game:GetService("StudioTestService")

local Engine = {}

function Engine.count(): number
	return #Players:GetPlayers()
end

function Engine.args(): any
	return StudioTestService:GetTestArgs()
end

function Engine.shout(text: string)
	print(text)
end

function Engine.later(log: { string })
	task.delay(3, function()
		table.insert(log, "done")
	end)
end

function Engine.part(): Instance
	local part = Instance.new("Part")
	part.Name = "Block"
	return part
end

return Engine
