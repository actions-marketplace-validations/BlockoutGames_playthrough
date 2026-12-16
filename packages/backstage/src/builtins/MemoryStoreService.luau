--!strict
-- MemoryStoreService across the stages of one cloud, the parts a game's MemoryStore door uses:
--   GetHashMap(name): GetAsync, SetAsync(key, value, expiration) -> new?, UpdateAsync(key,
--     transform(value) -> value?, expiration) -> value, RemoveAsync.
--   GetSortedMap(name): the same with sort keys (GetAsync -> value, sortKey; transform(value,
--     sortKey) -> value, sortKey), and GetRangeAsync(direction, count, lower?, upper?), ordered by
--     sort key (numbers, then strings, then none) and then key, bounds exclusive.
--   GetQueue(name, invisibility = 30): AddAsync(value, expiration, priority = 0), ReadAsync(count,
--     allOrNothing) -> values, id (higher priority first; read items hide until removed or their
--     invisibility ends), RemoveAsync(id).
-- Each structure is an Instance of its class, so stage:stub can make its calls fail or act. Items
-- expire on the cloud's clock; values are copied in and out. Each call yields a stage thread to
-- the next resumption point before it answers, as Roblox's always yield (on the spec's own thread
-- it answers at once). Server only. Does not claim Roblox's latency, size, rate or memory limits
-- (a game checks its own), or ReadAsync's wait for items (it answers at once).

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")

type Item = { value: any, sortKey: any, expires: number }

local MAX_EXPIRATION = 45 * 24 * 3600

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, item in value do
		result[key] = copy(item)
	end
	return result
end

-- Numbers before strings before none, then by key.
local function before(a: { key: string, sortKey: any }, b: { key: string, sortKey: any }): boolean
	local rankA = if type(a.sortKey) == "number" then 1 elseif a.sortKey ~= nil then 2 else 3
	local rankB = if type(b.sortKey) == "number" then 1 elseif b.sortKey ~= nil then 2 else 3
	if rankA ~= rankB then
		return rankA < rankB
	elseif a.sortKey ~= b.sortKey and a.sortKey ~= nil then
		return a.sortKey < b.sortKey
	end
	return a.key < b.key
end

return function(engine: Engine.Engine)
	local cloud, membrane, scheduler = engine.cloud, engine.membrane, engine.scheduler
	local opened: { [string]: any } = {} -- this stage's instance per structure
	local states: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any -- real instance -> state

	local function serverOnly()
		if engine.side ~= "server" then
			error("MemoryStoreService can't be used from the client", 3)
		end
	end
	local function expiry(expiration: any): number
		if type(expiration) ~= "number" or expiration <= 0 or expiration > MAX_EXPIRATION then
			error(`MemoryStore: expiration must be within (0, {MAX_EXPIRATION}] seconds, got {expiration}`, 3)
		end
		return scheduler.now() + expiration
	end
	local function open(class: string, name: string, make: () -> any): any
		local id = `{class}/{name}`
		local found = opened[id]
		if found == nil then
			local real = roblox.Instance.new(class)
			real.Name = name
			cloud.memory[id] = cloud.memory[id] or make()
			states[real] = cloud.memory[id]
			found = membrane.wrap(real)
			opened[id] = found
		end
		return found
	end
	local function stateOf(proxy: any): any
		return states[membrane.real(proxy)]
	end
	-- The live items of a map, expired ones dropped.
	local function live(items: { [string]: Item }): { [string]: Item }
		for key, item in items do
			if item.expires <= scheduler.now() then
				items[key] = nil
			end
		end
		return items
	end

	-- `methods`, each yielding first.
	local function yielding(methods: { [string]: any }): { [string]: any }
		for name, method in methods do
			methods[name] = function(...: any): ...any
				scheduler.pause()
				return method(...)
			end
		end
		return methods
	end

	local function mapMethods(sorted: boolean): { [string]: any }
		local methods = {}
		function methods.GetAsync(map: any, key: string): (any, any)
			local item = live(stateOf(map))[key]
			if item == nil then
				return nil
			end
			return copy(item.value), if sorted then item.sortKey else nil
		end
		function methods.SetAsync(map: any, key: string, value: any, expiration: number, sortKey: any): boolean
			local items = live(stateOf(map))
			local new = items[key] == nil
			items[key] =
				{ value = copy(value), sortKey = if sorted then sortKey else nil, expires = expiry(expiration) }
			return new
		end
		function methods.UpdateAsync(
			map: any,
			key: string,
			transform: (any, any) -> (any, any),
			expiration: number
		): (any, any)
			local items = live(stateOf(map))
			local item = items[key]
			local value, sortKey = transform(if item then copy(item.value) else nil, if item then item.sortKey else nil)
			if value == nil then
				return nil
			end
			items[key] =
				{ value = copy(value), sortKey = if sorted then sortKey else nil, expires = expiry(expiration) }
			return copy(value), if sorted then sortKey else nil
		end
		function methods.RemoveAsync(map: any, key: string)
			stateOf(map)[key] = nil
		end
		return methods
	end

	engine.builtin("MemoryStoreHashMap", yielding(mapMethods(false)))
	local sortedMethods = mapMethods(true)
	function sortedMethods.GetRangeAsync(map: any, direction: any, count: number, lower: any?, upper: any?): { any }
		local list = {}
		for key, item in live(stateOf(map)) do
			table.insert(list, { key = key, value = copy(item.value), sortKey = item.sortKey })
		end
		table.sort(list, before)
		if direction == roblox.Enum.SortDirection.Descending then
			local reversed = {}
			for index = #list, 1, -1 do
				table.insert(reversed, list[index])
			end
			list = reversed
		end
		local function bound(entry: any, limit: any?, above: boolean): boolean
			if limit == nil then
				return true
			elseif limit.sortKey == nil then
				return if above then entry.key > limit.key else entry.key < limit.key
			end
			-- A bound with a sort key only excludes every item with that sort key.
			local edge = { key = limit.key or (if above then "\255\255" else ""), sortKey = limit.sortKey }
			return if above then before(edge, entry) else before(entry, edge)
		end
		local result = {}
		for _, entry in list do
			if #result < count and bound(entry, lower, true) and bound(entry, upper, false) then
				table.insert(result, entry)
			end
		end
		return result
	end
	engine.builtin("MemoryStoreSortedMap", yielding(sortedMethods))

	local ids = 0
	engine.builtin(
		"MemoryStoreQueue",
		yielding({
			AddAsync = function(queue: any, value: any, expiration: number, priority: number?)
				local state = stateOf(queue)
				state.order += 1
				table.insert(state.items, {
					value = copy(value),
					expires = expiry(expiration),
					priority = priority or 0,
					order = state.order,
					hiddenUntil = 0,
				})
			end,
			ReadAsync = function(queue: any, count: number, allOrNothing: boolean?): ({ any }?, string?)
				local state = stateOf(queue)
				local now = scheduler.now()
				local ready = {}
				for index = #state.items, 1, -1 do
					if state.items[index].expires <= now then
						table.remove(state.items, index)
					end
				end
				for _, item in state.items do
					if item.hiddenUntil <= now then
						table.insert(ready, item)
					end
				end
				table.sort(ready, function(a, b)
					return if a.priority ~= b.priority then a.priority > b.priority else a.order < b.order
				end)
				if #ready == 0 or (allOrNothing and #ready < count) then
					return nil, nil
				end
				ids += 1
				local id = `{queue.Name}:{ids}`
				local values, taken = {}, {}
				for index = 1, math.min(count, #ready) do
					ready[index].hiddenUntil = now + state.invisibility
					table.insert(values, copy(ready[index].value))
					table.insert(taken, ready[index])
				end
				state.reads[id] = taken
				return values, id
			end,
			RemoveAsync = function(queue: any, id: string)
				local state = stateOf(queue)
				for _, item in state.reads[id] or {} do
					local index = table.find(state.items, item)
					if index then
						table.remove(state.items, index)
					end
				end
				state.reads[id] = nil
			end,
		})
	)

	engine.builtin("MemoryStoreService", {
		GetHashMap = function(_, name: string): any
			serverOnly()
			return open("MemoryStoreHashMap", name, function()
				return {}
			end)
		end,
		GetSortedMap = function(_, name: string): any
			serverOnly()
			return open("MemoryStoreSortedMap", name, function()
				return {}
			end)
		end,
		GetQueue = function(_, name: string, invisibility: number?): any
			serverOnly()
			return open("MemoryStoreQueue", name, function()
				return { items = {}, order = 0, reads = {}, invisibility = invisibility or 30 }
			end)
		end,
	})
end
