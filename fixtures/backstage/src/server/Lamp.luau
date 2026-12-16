--!strict
-- A lamp in Workspace that a ProximityPrompt toggles, dims itself after a delay and counts frames:
-- server code that only the engine can drive, for tests/backstage.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local format = require(ReplicatedStorage.Shared.Format)

local Lamp = {}
Lamp.frames = 0

function Lamp.build(): Part
	local part = Instance.new("Part")
	part.Name = "Lamp"
	local prompt = Instance.new("ProximityPrompt")
	prompt.Parent = part
	prompt.Triggered:Connect(function(player: Player)
		part:SetAttribute("On", not part:GetAttribute("On"))
		part:SetAttribute("By", player.UserId)
	end)
	part:GetAttributeChangedSignal("On"):Connect(function()
		prompt.ActionText = format(part:GetAttribute("On") == true)
		task.delay(10, function()
			part:SetAttribute("On", false)
		end)
	end)
	RunService.Heartbeat:Connect(function()
		Lamp.frames += 1
	end)
	part.Parent = Workspace
	return part
end

function Lamp.kind(value: any): string
	return typeof(value)
end

return Lamp
