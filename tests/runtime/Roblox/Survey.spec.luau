--!strict
-- What the survey finds in a place and on a player's screen, on a tree built here.
local roblox = require("@lune/roblox")
local Playthrough = require("../../../packages/runtime/src")
local Survey = require("../../../packages/runtime/src/Roblox/Survey")
local test, expect = Playthrough.test, Playthrough.expect

local function make(className: string, name: string, parent: Instance?, properties: { [string]: any }?): any
	local instance: any = Instance.new(className)
	instance.Name = name
	for key, value in properties or {} :: { [string]: any } do
		if key == "TestId" then
			instance:SetAttribute("TestId", value)
		else
			instance[key] = value
		end
	end
	instance.Parent = parent
	return instance
end

local function place(): (Instance, Instance)
	local game = roblox.Instance.new("DataModel") -- a place's root, as Lune builds one
	local replicated = make("ReplicatedStorage", "ReplicatedStorage", game)
	local workspace = make("Workspace", "Workspace", game)
	local remotes = make("Folder", "Remotes", replicated)
	make("RemoteEvent", "Buy", remotes)
	make("RemoteFunction", "GetCoins", remotes)
	local packages = make("Folder", "Packages", replicated)
	local remo = make("ModuleScript", "remo", packages)
	local container = make("Configuration", "container", remo)
	make("RemoteEvent", "shop.buy", container)
	make("RemoteEvent", "Internal", make("ModuleScript", "net", packages))
	make("ModuleScript", "Prices", replicated)
	local kiosk = make("Part", "Kiosk", workspace)
	make("ProximityPrompt", "Prompt", kiosk, { ActionText = "Open", ObjectText = "Kiosk", HoldDuration = 0.5 })
	make("ClickDetector", "Detector", kiosk)
	make("SpawnLocation", "Spawn", workspace)
	make("Tool", "Sword", make("StarterPack", "StarterPack", game))
	make("ScreenGui", "Hud", make("StarterGui", "StarterGui", game))
	local playthrough = make("Folder", "Playthrough", replicated)
	make("RemoteEvent", "Channel", playthrough)
	local character = make("Model", "Player1", workspace)
	make("ModuleScript", "Animate", character)
	return game, playthrough
end

return Playthrough.spec(function()
	test("a place with more than 200 of one thing keeps the first 200 and says it stopped", function()
		local game = roblox.Instance.new("DataModel")
		local remotes = make("Folder", "Remotes", make("ReplicatedStorage", "ReplicatedStorage", game))
		for index = 1, 201 do
			make("RemoteEvent", `Remote{index}`, remotes)
		end
		local world = Survey.world(game)
		expect(#world.remotes).toBe(200)
		expect(world.truncated).toBe(true)
	end)

	test("the screen's ScreenGuis come sorted by name", function()
		local playerGui = Instance.new("Folder")
		make("ScreenGui", "Shop", playerGui)
		make("ScreenGui", "Hud", playerGui)
		local names = {}
		for _, gui in Survey.screen(playerGui) do
			table.insert(names, gui.name)
		end
		expect(names).toEqual({ "Hud", "Shop" })
	end)

	test("the world: remotes with Remo names, prompts, detectors, modules, tools, spawns", function()
		local game, playthrough = place()
		local character = (game :: any).Workspace.Player1
		local world = Survey.world(game, { playthrough, character })
		local remotes = {}
		for _, remote in world.remotes do
			table.insert(remotes, `{table.concat(remote.path, ".")} {remote.class} {remote.remo or "-"}`)
		end
		table.sort(remotes)
		-- A package's own remote is left out; Remo's are the game's, by their dotted names.
		expect(remotes).toEqual({
			"ReplicatedStorage.Packages.remo.container.shop.buy RemoteEvent shop.buy",
			"ReplicatedStorage.Remotes.Buy RemoteEvent -",
			"ReplicatedStorage.Remotes.GetCoins RemoteFunction -",
		})
		expect(world.prompts).toEqual({
			{ path = { "Workspace", "Kiosk", "Prompt" }, action = "Open", object = "Kiosk", hold = 0.5, distance = 10 },
		})
		expect(world.clickDetectors).toEqual({ { path = { "Workspace", "Kiosk", "Detector" }, distance = 32 } })
		expect(world.modules).toEqual({ { "ReplicatedStorage", "Prices" } })
		expect(world.tools).toEqual({ { "StarterPack", "Sword" } })
		expect(world.spawns).toEqual({ { "Workspace", "Spawn" } })
		expect(world.starterGuis).toEqual({ "Hud" })
	end)

	test("the screen: each ScreenGui's buttons and text boxes, whether shown, Roblox's own left out", function()
		local playerGui = Instance.new("Folder")
		local hud = make("ScreenGui", "Hud", playerGui)
		make("TextButton", "ShopButton", hud, { Text = "Shop", ContentText = "Shop", TestId = "open-shop" })
		local window = make("Frame", "Window", hud, { Visible = false })
		make("ImageButton", "Close", window)
		make("TextBox", "Name", hud, { PlaceholderText = "Your name" })
		make("ScreenGui", "Freecam", playerGui)
		make("BillboardGui", "Sign", playerGui)
		local guis = Survey.screen(playerGui)
		expect(#guis).toBe(1)
		expect(guis[1].name).toBe("Hud")
		expect(guis[1].buttons :: { any }).toEqual({
			{ name = "ShopButton", path = "ShopButton", text = "Shop", testId = "open-shop", visible = true },
			{ name = "Close", path = "Window > Close", visible = false },
		} :: { any })
		expect(guis[1].inputs).toEqual({ { name = "Name", path = "Name", text = "Your name", visible = true } })
	end)

	test("a path is the names from the DataModel down", function()
		local game = place()
		local prompt = (game :: any).Workspace.Kiosk.Prompt
		expect(Survey.path(prompt)).toEqual({ "Workspace", "Kiosk", "Prompt" })
	end)
end)
