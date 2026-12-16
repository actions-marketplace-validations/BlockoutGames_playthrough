--!strict
-- What Studio gives plugin code, in a stage made with backstage({ plugin = true }): the `plugin`
-- global is a Plugin instance whose plugin-only methods keep CreateToolbar (a PluginToolbar inside
-- the Plugin) and its CreateButton (a PluginToolbarButton inside the toolbar, not clickable while
-- the viewport is hidden, SetActive accepted), CreateDockWidgetPluginGui and its Async form (a
-- DockWidgetPluginGui inside the Plugin, enabled as its info says), and GetSetting and SetSetting
-- (kept for the stage's life). Does not claim where Studio docks or shows any of them; any other
-- plugin method (OpenScript, GetMouse, ...) errors until stubbed. Plugin-only: no integration
-- contract can check these against Studio.

local Engine = require("../engine")
local roblox: any = require("@lune/roblox")

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local saved: { [string]: any } = {}

	local function child(parent: any, className: string, name: string): any
		local made = membrane.wrap(roblox.Instance.new(className))
		made.Name = name
		made.Parent = parent
		return made
	end
	local function widget(plugin: any, id: string, info: any): any
		local made = child(plugin, "DockWidgetPluginGui", id)
		made.Enabled = info.InitialEnabled
		return made
	end

	engine.builtin("Plugin", {
		CreateToolbar = function(plugin: any, name: string): any
			return child(plugin, "PluginToolbar", name)
		end,
		CreateDockWidgetPluginGui = widget,
		CreateDockWidgetPluginGuiAsync = widget,
		GetSetting = function(_, key: string): any
			return saved[key]
		end,
		SetSetting = function(_, key: string, value: any)
			saved[key] = value
		end,
	})
	engine.builtin("PluginToolbar", {
		CreateButton = function(toolbar: any, id: string, _tooltip: string, icon: string): any
			local button = child(toolbar, "PluginToolbarButton", id)
			button.ClickableWhenViewportHidden = false
			button.Icon = icon
			return button
		end,
	})
	engine.builtin("PluginToolbarButton", {
		SetActive = function() end,
	})
end
