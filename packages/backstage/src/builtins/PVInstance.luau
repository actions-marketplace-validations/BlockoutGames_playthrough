--!strict
-- Pivots and network ownership in a stage, as Roblox computes them. Keeps: GetPivot and PivotTo on
-- a BasePart (its CFrame * PivotOffset) and a Model (its PrimaryPart's pivot; else its WorldPivot;
-- else, until that is first set, the center of its parts' bounding box), PivotTo moving every
-- BasePart and Model inside by the same offset (a script's write: CFrame's change events fire);
-- and on the server GetNetworkOwner (by default the player whose character holds the part, else
-- the server: nil), SetNetworkOwner, SetNetworkOwnershipAuto, GetNetworkOwnershipAuto and
-- CanSetNetworkOwnership, with Roblox's errors for an anchored part and for a client. Does not
-- claim assemblies (a part's ownership is its own, not shared with the parts welded to it),
-- Roblox's automatic hand-over to a nearby player, or a Model's WorldPivot read before it is set.

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")

local CFrame, Vector3 = roblox.CFrame, roblox.Vector3
local ANCHORED = "Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts"
local CLIENT = "Network Ownership API can only be called from the Server"

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local players = membrane.wrap(engine.game:GetService("Players"))
	-- A part's owner its code set, by part: a Player, or false for the server.
	local owners: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

	-- The Model's WorldPivot once it is set, else nil.
	local function worldPivot(model: any): any?
		local ok, pivot = pcall(function()
			return model.WorldPivot
		end)
		return if ok then pivot else nil
	end

	local pivotOf: (instance: any) -> any
	function pivotOf(instance: any): any
		if instance:IsA("BasePart") then
			return instance.CFrame * instance.PivotOffset
		elseif instance.PrimaryPart then
			return pivotOf(instance.PrimaryPart)
		end
		local set = worldPivot(instance)
		if set then
			return set
		end
		local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
		for _, part in instance:GetDescendants() do
			if part:IsA("BasePart") then
				local half = part.Size / 2
				for _, x in { -1, 1 } do
					for _, y in { -1, 1 } do
						for _, z in { -1, 1 } do
							local corner = part.CFrame:PointToWorldSpace(half * Vector3.new(x, y, z))
							low, high = low:Min(corner), high:Max(corner)
						end
					end
				end
			end
		end
		return if low.X <= high.X then CFrame.new((low + high) / 2) else CFrame.identity
	end

	-- Moves `instance` and every BasePart and Model inside it so its pivot is at `target`.
	local function pivotTo(proxy: any, target: any)
		local instance: any = membrane.real(proxy)
		local offset = target * pivotOf(instance):Inverse()
		local moved = instance:GetDescendants()
		table.insert(moved, 1, instance)
		for _, item in moved do
			if item:IsA("BasePart") then
				membrane.write(item, "CFrame", offset * item.CFrame, false)
			elseif item:IsA("Model") and item.PrimaryPart == nil then
				local set = if item == instance
					then target
					elseif worldPivot(item) then offset * item.WorldPivot
					else nil
				if set then
					membrane.write(item, "WorldPivot", set, false)
				end
			end
		end
	end

	local function getPivot(proxy: any): any
		return pivotOf(membrane.real(proxy))
	end
	engine.builtin("BasePart", { GetPivot = getPivot, PivotTo = pivotTo })
	engine.builtin("Model", { GetPivot = getPivot, PivotTo = pivotTo })

	-- The part behind `proxy`, refusing a client or an anchored part.
	local function owned(proxy: any): any
		local part = membrane.real(proxy)
		if engine.side ~= "server" then
			error(CLIENT, 3)
		elseif part.Anchored then
			error(ANCHORED, 3)
		end
		return part
	end

	engine.builtin("BasePart", {
		GetNetworkOwner = function(proxy: any): any
			local part = owned(proxy)
			local owner = owners[part]
			if owner ~= nil then
				return owner or nil
			end
			local model = part:FindFirstAncestorOfClass("Model")
			while model do
				local player = players:GetPlayerFromCharacter(membrane.wrap(model))
				if player then
					return player
				end
				model = model:FindFirstAncestorOfClass("Model")
			end
			return nil
		end,
		SetNetworkOwner = function(proxy: any, player: any?)
			local part = owned(proxy)
			local real = if player == nil then nil else membrane.real(player)
			if player ~= nil and not (real and real:IsA("Player")) then
				error("SetNetworkOwner takes a Player, or nil for the server", 2)
			end
			owners[part] = if player == nil then false else player
		end,
		SetNetworkOwnershipAuto = function(proxy: any)
			owners[owned(proxy)] = nil
		end,
		GetNetworkOwnershipAuto = function(proxy: any): boolean
			return owners[owned(proxy)] == nil
		end,
		CanSetNetworkOwnership = function(proxy: any): (boolean, string?)
			if engine.side ~= "server" then
				error(CLIENT, 2)
			elseif (membrane.real(proxy) :: any).Anchored then
				return false, ANCHORED
			end
			return true, nil
		end,
	})
	return nil
end
