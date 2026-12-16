--!strict
-- Players in a stage. Keeps: join (a Player with its UserId, Name, Backpack, PlayerGui with the
-- StarterGui's contents cloned in, and PlayerScripts on the client with StarterPlayerScripts'
-- contents cloned in), PlayerAdded, leave
-- (PlayerRemoving, then out of Players at once, its character destroyed; code that takes a
-- player out of Players, by Parent = nil or Destroy, fires PlayerRemoving after it is out),
-- spawn (a character Model with a Humanoid at full health, a HumanoidRootPart, a Head and
-- StarterCharacterScripts' contents in Workspace, StarterPack's tools in the Backpack,
-- CharacterAdded, the PlayerGui's ResetOnSpawn screens cloned again), LoadCharacter,
-- GetPlayers, GetPlayerByUserId, GetPlayerFromCharacter, Kick (the player leaves; a stub spies on
-- it) and LocalPlayer on the client (the first player to join). Does not claim avatars, appearance, teleports, chat, or any
-- web lookup (GetUserIdFromNameAsync and the rest error until stubbed).

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")

export type Players = {
	join: (userId: number?) -> any,
	leave: (player: any) -> (),
	spawn: (player: any) -> any,
}

return function(engine: Engine.Engine): Players
	local membrane = engine.membrane
	local players = engine.service("Players")
	local starterGui = engine.game:GetService("StarterGui")
	local starterPlayer = engine.game:GetService("StarterPlayer")
	local starterPack = engine.game:GetService("StarterPack")
	local nextId = 1
	-- The players a join put in Players and no leave took out, by Lune instance.
	local present: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

	local function removing(player: any)
		membrane.fire(players, "PlayerRemoving", player)
		local character = player.Character
		if character then
			membrane.destroy(character)
		end
	end
	-- A player code took out of Players (Parent = nil, Destroy) leaves as Kick would have it.
	table.insert(membrane.onParented, function(real: any)
		if present[real] and real.Parent ~= membrane.real(players) then
			present[real] = nil
			removing(membrane.wrap(real))
		end
	end)

	local function new(class: string, name: string, parent: any): any
		local made = roblox.Instance.new(class)
		made.Name = name
		made.Parent = parent
		return made
	end

	-- The StarterGui's contents into the PlayerGui: all of them on join, those that reset on spawn.
	local function fillGui(player: any, resetOnly: boolean)
		local gui = (membrane.real(player) :: any):FindFirstChildOfClass("PlayerGui")
		if gui == nil then
			return
		end
		for _, item in starterGui:GetChildren() do
			local resets = not item:IsA("ScreenGui") or item.ResetOnSpawn
			if resetOnly and not resets then
				continue
			end
			if resetOnly then
				local old = gui:FindFirstChild(item.Name)
				if old then
					membrane.destroy(old)
				end
			end
			membrane.write(item:Clone(), "Parent", gui, true)
		end
	end

	-- Copies of `from`'s children (a Lune instance, or nil) into `into`.
	local function cloneInto(from: any, into: any)
		for _, item in if from then from:GetChildren() else {} do
			local copy = item:Clone()
			engine.tree.copied(item, copy)
			copy.Parent = into
		end
	end

	local self: Players
	self = {
		join = function(userId: number?): any
			local id = userId or nextId
			nextId = math.max(nextId, id) + 1
			local real = roblox.Instance.new("Player")
			real.Name = `Player{id}`
			real.DisplayName = real.Name
			real.UserId = id
			new("Backpack", "Backpack", real)
			new("PlayerGui", "PlayerGui", real)
			if engine.side == "client" then
				cloneInto(
					starterPlayer:FindFirstChild("StarterPlayerScripts"),
					new("PlayerScripts", "PlayerScripts", real)
				)
			end
			local player = membrane.wrap(real)
			fillGui(player, false)
			if engine.side == "client" and players.LocalPlayer == nil then
				membrane.write(players, "LocalPlayer", player, true) -- the first to join is the client's own
			end
			membrane.write(player, "Parent", players, true)
			present[real] = true
			membrane.fire(players, "PlayerAdded", player)
			return player
		end,
		leave = function(player: any)
			if player.Parent ~= players then
				return
			end
			-- Then out at once, as Roblox does: an immediate handler sees the player still in Players,
			-- a deferred one (and work a handler defers) sees it gone.
			present[membrane.real(player)] = nil
			removing(player)
			membrane.write(player, "Parent", nil, true)
		end,
		spawn = function(player: any): any
			local old = player.Character
			if old then
				membrane.fire(player, "CharacterRemoving", old)
				membrane.destroy(old)
			end
			local model = roblox.Instance.new("Model")
			model.Name = player.Name
			local root = new("Part", "HumanoidRootPart", model)
			root.Size = roblox.Vector3.new(2, 2, 1)
			new("Part", "Head", model).Size = roblox.Vector3.new(2, 1, 1)
			local humanoid = new("Humanoid", "Humanoid", model)
			humanoid.MaxHealth = 100
			humanoid.Health = 100
			model.PrimaryPart = root
			cloneInto(starterPlayer:FindFirstChild("StarterCharacterScripts"), model)
			local backpack = (membrane.real(player) :: any):FindFirstChildOfClass("Backpack")
			if backpack then
				backpack:ClearAllChildren()
				cloneInto(starterPack, backpack)
			end
			local character = membrane.wrap(model)
			membrane.write(character, "Parent", engine.game:GetService("Workspace"), true)
			membrane.write(player, "Character", character, true)
			fillGui(player, true)
			membrane.fire(player, "CharacterAdded", character)
			return character
		end,
	}

	engine.builtin("Players", {
		GetPlayers = function(service: any): { any }
			local out = {}
			for _, child in service:GetChildren() do
				if child:IsA("Player") then
					table.insert(out, child)
				end
			end
			return out
		end,
		GetPlayerByUserId = function(service: any, userId: number): any
			for _, child in service:GetChildren() do
				if child:IsA("Player") and child.UserId == userId then
					return child
				end
			end
			return nil
		end,
		GetPlayerFromCharacter = function(service: any, character: any): any
			for _, child in service:GetChildren() do
				if child:IsA("Player") and character ~= nil and child.Character == character then
					return child
				end
			end
			return nil
		end,
	})
	engine.builtin("Player", {
		Kick = function(player: any)
			self.leave(player)
		end,
		LoadCharacter = function(player: any)
			assert(engine.side == "server", "LoadCharacter can only be called by the backend server")
			self.spawn(player)
		end,
	})
	return self
end
