--!strict
-- The player's settings and a few members Lune's reflection lacks. Keeps: UserSettings(), one
-- per stage, its GetService("UserGameSettings"), also its child GameSettings as on Roblox, with
-- SavedQualityLevel (Automatic until code or stage:set changes it, which fires its change events); Path2D's SetControlPoints,
-- GetControlPoints and GetControlPoint, kept per instance; a TextChatMessage's Timestamp, the
-- Unix epoch until stage:set gives it one; TeleportOptions' ReservedServerId ("" until code sets
-- it) and SetTeleportData / GetTeleportData, kept per instance; an InputObject's KeyCode
-- (Unknown), UserInputType and UserInputState (None), Position and Delta (zero) until written; a
-- Player's MembershipType (None) and UserInputService's PreferredInput (KeyboardAndMouse) until
-- stage:set gives the instance, or its class, another; the asset ids whose default on Roblox is
-- not empty (a ScrollingFrame's images, a Sky's, a ParticleEmitter's Texture).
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
	game.Name = "GameSettings" -- UserSettings().GameSettings finds it by name, as on Roblox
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
	-- The asset ids whose Roblox default is not empty (the rest read "": membrane.luau).
	membrane.classValues.ScrollingFrame = {
		TopImage = "rbxasset://textures/ui/Scroll/scroll-top.png",
		MidImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
		BottomImage = "rbxasset://textures/ui/Scroll/scroll-bottom.png",
	}
	membrane.classValues.ParticleEmitter = { Texture = "rbxasset://textures/particles/sparkles_main.dds" }
	membrane.classValues.ImageHandleAdornment = { Image = "rbxasset://textures/SurfacesDefault.png" }
	membrane.classValues.Sky = {
		SkyboxBk = "rbxasset://textures/sky/sky512_bk.tex",
		SkyboxDn = "rbxasset://textures/sky/sky512_dn.tex",
		SkyboxFt = "rbxasset://textures/sky/sky512_ft.tex",
		SkyboxLf = "rbxasset://textures/sky/sky512_lf.tex",
		SkyboxRt = "rbxasset://textures/sky/sky512_rt.tex",
		SkyboxUp = "rbxasset://textures/sky/sky512_up.tex",
		SunTextureId = "rbxasset://sky/sun.jpg",
		MoonTextureId = "rbxasset://sky/moon.jpg",
	}
	membrane.classValues.TextChatMessage = { Timestamp = datetime.new(engine.scheduler.unixTime).fromUnixTimestamp(0) }

	local wrapped = membrane.wrap(userSettings)
	return {
		UserSettings = function(): any
			return wrapped
		end,
	}
end
