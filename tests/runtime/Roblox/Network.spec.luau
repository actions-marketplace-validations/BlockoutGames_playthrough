--!strict
local Network = require("../../../packages/runtime/src/Roblox/Network")
local Playthrough = require("../../../packages/runtime/src")
local test, expect = Playthrough.test, Playthrough.expect

-- The tree Remo (littensy/remo) builds: every remote in one flat Configuration named
-- "container" inside the package, named with its dotted path; .returns() remotes are RemoteFunctions.
local function remoGame(): Instance
	local game = Instance.new("Folder")
	game.Name = "Game"
	local storage = Instance.new("Folder")
	storage.Name = "ReplicatedStorage"
	storage.Parent = game
	local package = Instance.new("ModuleScript")
	package.Name = "remo"
	package.Parent = storage
	local container = Instance.new("Configuration")
	container.Name = "container"
	container.Parent = package
	for _, item in
		{
			{ "RemoteEvent", "shop.buy" },
			{ "RemoteFunction", "shop.getItems" },
			{ "UnreliableRemoteEvent", "fx.spark" },
		}
	do
		local remote = Instance.new(item[1])
		remote.Name = item[2]
		remote.Parent = container
	end
	local remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	remotes.Parent = storage
	for _, name in { "Buy", "Buy" } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = remotes
	end
	return game
end

return Playthrough.spec(function()
	test("recording keeps the first 2000 events, so a remote fired every frame cannot fill memory", function()
		local stage = Playthrough.backstage()
		local storage = stage.game:GetService("ReplicatedStorage")
		local remote = stage.Instance.new("RemoteEvent")
		remote.Name = "Ping"
		remote.Parent = storage
		local Recorder = stage:require("packages/runtime/src/Roblox/Network.luau")
		local recorder = Recorder.record(storage, function(watched: any)
			return watched.OnServerEvent
		end, function(_: any, ...: any)
			return 1, table.pack(...)
		end)
		local player = stage:join()
		for index = 1, 2001 do
			stage:fire(remote, "OnServerEvent", player, index)
		end
		stage:advance(0)
		expect(#recorder.events).toBe(2000)
		expect(recorder.events[2000].args).toEqual({ 2000 })
	end)

	test("a Remo name finds the remote Remo made for it, events and functions alike", function()
		local root = remoGame()
		expect(Network.find("shop.buy", nil, root):GetFullName()).toBe("Game.ReplicatedStorage.remo.container.shop.buy")
		expect(Network.find("fx.spark", nil, root).ClassName).toBe("UnreliableRemoteEvent")
		expect(Network.find("shop.getItems", "RemoteFunction", root).ClassName).toBe("RemoteFunction")
	end)

	test("a missing or shared name fails and says what to use", function()
		local root = remoGame()
		expect(function()
			Network.find("shop.sell", nil, root)
		end).toThrow('no RemoteEvent named "shop.sell"')
		expect(function()
			Network.find("shop.getItems", nil, root)
		end).toThrow("no RemoteEvent named")
		expect(function()
			Network.find("Buy", nil, root)
		end).toThrow('2 remotes are named "Buy"; use the full path: Game.ReplicatedStorage.Remotes.Buy')
	end)

	test("recorded events are picked by Remo name, Name or full path", function()
		local events: { Network.Event } = {
			{ remote = "shop.buy", path = "ReplicatedStorage.remo.container.shop.buy", args = { "sword" }, at = 5 },
			{ remote = "Buy", path = "ReplicatedStorage.Remotes.Buy", args = {}, at = 6 },
			{ remote = "shop.buy", path = "ReplicatedStorage.remo.container.shop.buy", args = { "old" }, at = 1 },
		}
		local found = Network.filter(events, 2, "shop.buy")
		expect(#found).toBe(1)
		expect(found[1].args).toEqual({ "sword" })
		expect(#Network.filter(events, 0, "ReplicatedStorage.Remotes.Buy")).toBe(1)
		expect(#Network.filter(events, 0)).toBe(3)
	end)
end)
