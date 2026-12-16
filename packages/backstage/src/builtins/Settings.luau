--!strict
-- The player's settings and a few members Lune's reflection lacks. Keeps: UserSettings(), one
-- per stage, its GetService("UserGameSettings") with SavedQualityLevel (Automatic until code or
-- stage:set changes it, which fires its change events); Path2D's SetControlPoints,
-- GetControlPoints and GetControlPoint, kept per instance; a TextChatMessage's Timestamp, the
-- Unix epoch until stage:set gives it one; TeleportOptions' ReservedServerId ("" until code sets
-- it) and SetTeleportData / GetTeleportData, kept per instance; an InputObject's KeyCode
-- (Unknown), UserInputType and UserInputState (None), Position and Delta (zero) until written; a
-- Player's MembershipType (None) and UserInputService's PreferredInput (KeyboardAndMouse) until
-- stage:set gives the instance, or its class, another.
-- Does not claim the other user settings' effects, or
-- Path2D's curve math (GetPositionOnCurve and the rest error until stubbed).

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")
local datetime = require("../datetime")

export type Settings = { UserSettings: () -> any }

return function(engine: Engine.Engine): Settings
	local membrane = engine.membrane
	local userSettings = roblox.Instance.new("UserSettings")
	local game = roblox.Instance.new("UserGameSettings")
	game.SavedQualityLevel = roblox.Enum.SavedQualitySetting.Automatic
	game.Parent = userSettings
	engine.builtin("UserSettings", {
		GetService = function(service: any, name: string): any
			local found = service:FindFirstChildOfClass(name)
			if found == nil then
				error(`'{name}' is not a valid Service name`, 2)
			end
			return found
		end,
	})

	local points: { [any]: { any } } = setmetatable({}, { __mode = "k" }) :: any
	engine.builtin("Path2D", {
		SetControlPoints = function(path: any, list: { any })
			points[path] = table.clone(list)
		end,
		GetControlPoints = function(path: any): { any }
			return table.clone(points[path] or {})
		end,
		GetControlPoint = function(path: any, index: number): any
			local point = (points[path] or {})[index]
			if point == nil then
				error(`GetControlPoint: index {index} is out of range`, 2)
			end
			return point
		end,
	})
	membrane.classValues.TeleportOptions = { ReservedServerId = "" }
	membrane.classValues.InputObject = {
		KeyCode = roblox.Enum.KeyCode.Unknown,
		UserInputType = roblox.Enum.UserInputType.None,
		UserInputState = roblox.Enum.UserInputState.None,
		Position = roblox.Vector3.zero,
		Delta = roblox.Vector3.zero,
	}
	membrane.classValues.Player = { MembershipType = roblox.Enum.MembershipType.None }
	membrane.classValues.UserInputService = { PreferredInput = roblox.Enum.PreferredInput.KeyboardAndMouse }
	local teleportData: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
	engine.builtin("TeleportOptions", {
		SetTeleportData = function(options: any, data: any)
			teleportData[options] = data
		end,
		GetTeleportData = function(options: any): any
			return teleportData[options]
		end,
	})
	membrane.classValues.TextChatMessage = { Timestamp = datetime.new(engine.scheduler.unixTime).fromUnixTimestamp(0) }

	local wrapped = membrane.wrap(userSettings)
	return {
		UserSettings = function(): any
			return wrapped
		end,
	}
end
