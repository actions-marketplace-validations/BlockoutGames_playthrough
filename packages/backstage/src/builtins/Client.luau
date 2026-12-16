--!strict
-- What a client's startup asks of the engine (TopbarPlus and the like), with a desktop's answers.
-- Keeps: GuiService's GetGuiInset (no inset: a stage has no top bar) and IsTenFootInterface
-- (false); ContextActionService's BindAction, BindActionAtPriority, UnbindAction and
-- UnbindAllActions, binding nothing, and GetButton (nil: a desktop makes no touch buttons);
-- TeleportService's GetLocalPlayerTeleportData and GetArrivingTeleportGui (nil: the player came
-- by no teleport), SetTeleportGui, and GetTeleportSetting and SetTeleportSetting, kept per stage.
-- Does not claim input: nothing presses a key, so a bound action never runs (a spy on BindAction
-- has its handler to call), and nothing teleports (stub Teleport and TeleportAsync).

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")

local function noop() end

return function(engine: Engine.Engine)
	engine.builtin("GuiService", {
		GetGuiInset = function(): (any, any)
			return roblox.Vector2.zero, roblox.Vector2.zero
		end,
		IsTenFootInterface = function(): boolean
			return false
		end,
	})
	engine.builtin("ContextActionService", {
		BindAction = noop,
		BindActionAtPriority = noop,
		UnbindAction = noop,
		UnbindAllActions = noop,
		GetButton = function(): any
			return nil
		end,
	})
	local settings: { [string]: any } = {}
	engine.builtin("TeleportService", {
		GetLocalPlayerTeleportData = function(): any
			return nil
		end,
		GetArrivingTeleportGui = function(): any
			return nil
		end,
		SetTeleportGui = noop,
		GetTeleportSetting = function(_: any, name: string): any
			return settings[name]
		end,
		SetTeleportSetting = function(_: any, name: string, value: any)
			settings[name] = value
		end,
	})
	return nil
end
