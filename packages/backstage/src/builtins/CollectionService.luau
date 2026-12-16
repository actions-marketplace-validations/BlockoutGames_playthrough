--!strict
-- CollectionService in a stage, over the tags Lune keeps on each instance. Keeps: AddTag,
-- RemoveTag, HasTag, GetTags, GetAllTags, GetTagged (instances in the game only), and
-- GetInstanceAddedSignal / GetInstanceRemovedSignal, fired when a tagged instance enters or leaves
-- the game and when an instance in the game gains or loses a tag. Does not claim streaming.

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local game = engine.game
	local added: { [string]: any } = {}
	local removed: { [string]: any } = {}

	local function signal(store: { [string]: any }, tag: string, label: string): any
		local found = store[tag]
		if found == nil then
			found = engine.hub.new(`{label}({tag})`)
			store[tag] = found
		end
		return found
	end

	local function inGame(real: any): boolean
		return real:IsDescendantOf(game)
	end

	table.insert(membrane.onTagged, function(real: any, tag: string, isAdded: boolean)
		local store = if isAdded then added else removed
		if inGame(real) and store[tag] then
			engine.hub.fire(store[tag], membrane.wrap(real))
		end
	end)
	table.insert(membrane.onParented, function(_, moved: { any }, wasInGame: boolean, nowInGame: boolean)
		if wasInGame == nowInGame then
			return
		end
		local store = if nowInGame then added else removed
		for _, real in moved do
			for _, tag in real:GetTags() do
				if store[tag] then
					engine.hub.fire(store[tag], membrane.wrap(real))
				end
			end
		end
	end)

	engine.builtin("CollectionService", {
		AddTag = function(_, instance: any, tag: string)
			instance:AddTag(tag)
		end,
		RemoveTag = function(_, instance: any, tag: string)
			instance:RemoveTag(tag)
		end,
		HasTag = function(_, instance: any, tag: string): boolean
			return instance:HasTag(tag)
		end,
		GetTags = function(_, instance: any): { string }
			return instance:GetTags()
		end,
		GetTagged = function(_, tag: string): { any }
			local out = {}
			for _, real in game:GetDescendants() do
				if real:HasTag(tag) then
					table.insert(out, membrane.wrap(real))
				end
			end
			return out
		end,
		GetAllTags = function(): { string }
			local seen, out = {}, {}
			for _, real in game:GetDescendants() do
				for _, tag in real:GetTags() do
					if not seen[tag] then
						seen[tag] = true
						table.insert(out, tag)
					end
				end
			end
			return out
		end,
		GetInstanceAddedSignal = function(_, tag: string): any
			return signal(added, tag, "GetInstanceAddedSignal")
		end,
		GetInstanceRemovedSignal = function(_, tag: string): any
			return signal(removed, tag, "GetInstanceRemovedSignal")
		end,
	})
end
