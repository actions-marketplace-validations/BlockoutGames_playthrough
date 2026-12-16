--!strict
-- An in-memory stand-in for DataStoreService, so a game's saves work in the test place (a local
-- file with no universe, where Roblox's DataStores are not available) and a spec can start each
-- player from a given save. The spec's `dataStores` option seeds it; everything is gone when the
-- session ends, so nothing reaches the live keys. Backstage's stages use the same module.
--
-- The game picks it up only in a test build, where the folder ReplicatedStorage.Playthrough exists:
--
--   local testing = ReplicatedStorage:FindFirstChild("Playthrough")
--   local DataStoreService = if testing then require(testing.DataStores) :: any else game:GetService("DataStoreService")
--
-- Keeps: GetDataStore with GetAsync, SetAsync(key, value, userIds?, options?), UpdateAsync
-- (transform(value, keyInfo) -> value, userIds?, metadata?), RemoveAsync and IncrementAsync, each
-- answering Roblox's DataStoreKeyInfo (Version, CreatedTime, UpdatedTime, GetUserIds,
-- GetMetadata); every write is a version, read with GetVersionAsync and ListVersionsAsync; a
-- removal is a deleted version. ListKeysAsync and ListDataStoresAsync list in pages.
-- GetOrderedDataStore adds GetSortedAsync, integers only. GetRequestBudgetForRequestType answers
-- the budget a spec set (`budget`), 100 otherwise. Levers: `fail(method, message?, times?)`
-- makes calls fail ("*" for every method; no message stops it; no times: until stopped) and
-- `requests` counts calls by method. Time is `clock()` (Unix milliseconds).
-- Does not claim throttling, budgets that spend, size limits, version expiry or caching.

local DataStores = {}

export type KeyInfo = {
	Version: string,
	CreatedTime: number,
	UpdatedTime: number,
	GetUserIds: (self: KeyInfo) -> { number },
	GetMetadata: (self: KeyInfo) -> { [string]: any },
}

export type Store = {
	GetAsync: (self: Store, key: string | number) -> (any, KeyInfo?),
	SetAsync: (self: Store, key: string | number, value: any, userIds: { number }?, options: any?) -> string,
	UpdateAsync: (
		self: Store,
		key: string | number,
		transform: (old: any, info: KeyInfo?) -> ...any
	) -> (any, KeyInfo?),
	RemoveAsync: (self: Store, key: string | number) -> (any, KeyInfo?),
	IncrementAsync: (self: Store, key: string | number, delta: number?, userIds: { number }?, options: any?) -> number,
	GetVersionAsync: (self: Store, key: string | number, version: string) -> (any, KeyInfo?),
	ListVersionsAsync: (
		self: Store,
		key: string | number,
		direction: any?,
		minDate: any?,
		maxDate: any?,
		pageSize: number?
	) -> Pages,
	ListKeysAsync: (
		self: Store,
		prefix: string?,
		pageSize: number?,
		cursor: string?,
		excludeDeleted: boolean?
	) -> Pages,
}

-- Roblox's DataStorePages: one page of entries at a time.
export type Pages = {
	IsFinished: boolean,
	GetCurrentPage: (self: Pages) -> { any },
	AdvanceToNextPageAsync: (self: Pages) -> (),
}

export type OrderedStore = {
	GetAsync: (self: OrderedStore, key: string | number) -> any,
	SetAsync: (self: OrderedStore, key: string | number, value: number) -> (),
	UpdateAsync: (self: OrderedStore, key: string | number, transform: (old: any) -> any) -> any,
	RemoveAsync: (self: OrderedStore, key: string | number) -> any,
	IncrementAsync: (self: OrderedStore, key: string | number, delta: number?) -> number,
	GetSortedAsync: (
		self: OrderedStore,
		ascending: boolean,
		pageSize: number,
		minValue: number?,
		maxValue: number?
	) -> Pages,
}

export type Service = {
	GetDataStore: (self: Service, name: string, scope: string?, options: any?) -> Store,
	GetOrderedDataStore: (self: Service, name: string, scope: string?) -> OrderedStore,
	GetRequestBudgetForRequestType: (self: Service, requestType: any) -> number,
	ListDataStoresAsync: (self: Service, prefix: string?, pageSize: number?) -> Pages,
	fail: (method: string, message: string?, times: number?) -> (),
	budget: (requestType: string, budget: number) -> (),
	requests: { [string]: number },
}

export type Seeds = { [string]: { [string]: any } } -- store name -> key -> saved value

type Version = {
	version: string,
	at: number,
	value: any,
	userIds: { number },
	metadata: { [string]: any },
	deleted: boolean,
}
type Entry = { created: number, versions: { Version } }
type Data = { created: number, updated: number, entries: { [string]: Entry } }

local SAVABLE = { ["nil"] = true, boolean = true, number = true, string = true, table = true }
local DEFAULT_BUDGET = 100

-- A deep copy, so neither the game nor a test can change a saved value without saving it; a
-- value DataStores would refuse (an Instance, a Vector3, a function) fails here the same way.
local function copy(value: any, path: string): any
	local kind = typeof(value)
	if not SAVABLE[kind] then
		error(`{path} is a {kind}, which DataStores cannot save`, 0)
	end
	if kind ~= "table" then
		return value
	end
	local result = {}
	for key, item in value do
		result[key] = copy(item, `{path}.{key}`)
	end
	return result
end

local function integer(value: any): boolean
	return type(value) == "number" and value % 1 == 0 -- false for NaN and infinities too
end

-- Unix milliseconds from a DateTime or a number.
local function millis(date: any): number?
	if date == nil or type(date) == "number" then
		return date
	end
	return date.UnixTimestampMillis
end

-- Roblox's pages over `list`, `size` at a time; `advance` counts the request.
local function pages(list: { any }, size: number, advance: () -> ()): Pages
	local first = 1
	local result = { IsFinished = #list <= size }
	function result.GetCurrentPage(_): { any }
		local page = {}
		for index = first, math.min(first + size - 1, #list) do
			table.insert(page, table.clone(list[index]))
		end
		return page
	end
	function result.AdvanceToNextPageAsync(self: Pages)
		advance()
		if self.IsFinished then
			error("AdvanceToNextPageAsync: No pages to advance to", 0)
		end
		first += size
		self.IsFinished = first + size > #list
	end
	return result :: any
end

local function keyInfo(entry: Entry, version: Version): KeyInfo
	local userIds, metadata = table.clone(version.userIds), copy(version.metadata, "metadata")
	return table.freeze({
		Version = version.version,
		CreatedTime = entry.created,
		UpdatedTime = version.at,
		GetUserIds = function(_): { number }
			return table.clone(userIds)
		end,
		GetMetadata = function(_): { [string]: any }
			return copy(metadata, "metadata")
		end,
	}) :: any
end

-- A new set of stores holding `seeds`, on `clock` (Unix milliseconds; os.time's by default).
function DataStores.new(seeds: Seeds?, clock: (() -> number)?): Service
	local now = clock or function(): number
		return os.time() * 1000
	end
	local stores: { [string]: Data } = {}
	local failures: { [string]: { message: string, left: number? } } = {}
	local budgets: { [string]: number } = {}
	local requests: { [string]: number } = {}
	local versions = 0

	local function request(method: string)
		requests[method] = (requests[method] or 0) + 1
		local failure = failures[method] or failures["*"]
		if failure then
			if failure.left then
				failure.left -= 1
				if failure.left <= 0 then
					failures[if failures[method] then method else "*"] = nil
				end
			end
			error(failure.message, 0)
		end
	end

	local function dataOf(name: string, scope: string?): Data
		-- Real DataStores share the "global" scope with no scope given.
		local id = if scope ~= nil and scope ~= "global" then `{name}/{scope}` else name
		local data = stores[id]
		if data == nil then
			data = { created = now(), updated = now(), entries = {} }
			stores[id] = data
		end
		return data
	end

	local function latest(data: Data, key: string): (Entry?, Version?)
		local entry = data.entries[key]
		local last = if entry then entry.versions[#entry.versions] else nil
		if entry == nil or last == nil or last.deleted then
			return entry, nil
		end
		return entry, last
	end

	local function write(
		data: Data,
		key: string,
		value: any,
		userIds: { number }?,
		metadata: any?,
		deleted: boolean?
	): (Entry, Version)
		local entry = data.entries[key]
		if entry == nil or entry.versions[#entry.versions].deleted then
			entry = { created = now(), versions = if entry then entry.versions else {} }
			data.entries[key] = entry
		end
		versions += 1
		local version: Version = {
			version = tostring(versions),
			at = now(),
			value = copy(value, key),
			userIds = table.clone(userIds or {}),
			metadata = copy(metadata or {}, "metadata"),
			deleted = deleted == true,
		}
		table.insert((entry :: Entry).versions, version)
		data.updated = version.at
		return entry :: Entry, version
	end

	-- Empties every store and lays `given` in. In place: a store the game already holds sees it.
	local function seed(given: Seeds?)
		for _, data in stores do
			table.clear(data.entries)
		end
		for name, entries in (given or {}) :: Seeds do
			if type(entries) ~= "table" then
				error(`dataStores.{name} must be a table of key = value`, 0)
			end
			local data = dataOf(name)
			for key, value in copy(entries, `dataStores.{name}`) do
				write(data, tostring(key), value)
			end
		end
	end
	seed(seeds)

	local function open(name: string, scope: string?): Store
		local data = dataOf(name, scope)
		local store = {}
		function store.GetAsync(_, key: string | number): (any, KeyInfo?)
			request("GetAsync")
			local entry, last = latest(data, tostring(key))
			if last == nil then
				return nil, nil
			end
			return copy(last.value, tostring(key)), keyInfo(entry :: Entry, last)
		end
		function store.SetAsync(_, key: string | number, value: any, userIds: { number }?, options: any?): string
			request("SetAsync")
			local metadata = if options ~= nil then options:GetMetadata() else nil
			local _, version = write(data, tostring(key), value, userIds, metadata)
			return version.version
		end
		function store.UpdateAsync(_, key: string | number, transform: (any, KeyInfo?) -> ...any): (any, KeyInfo?)
			request("UpdateAsync")
			local entry, last = latest(data, tostring(key))
			local new, userIds, metadata = transform(
				if last then copy(last.value, tostring(key)) else nil,
				if last then keyInfo(entry :: Entry, last) else nil
			)
			-- Returning nil from the transform cancels the update, as it does live.
			if new == nil then
				return nil, nil
			end
			local written, version = write(data, tostring(key), new, userIds, metadata)
			return copy(new, tostring(key)), keyInfo(written, version)
		end
		function store.RemoveAsync(_, key: string | number): (any, KeyInfo?)
			request("RemoveAsync")
			local entry, last = latest(data, tostring(key))
			if last == nil then
				return nil, nil
			end
			write(data, tostring(key), nil, nil, nil, true)
			return copy(last.value, tostring(key)), keyInfo(entry :: Entry, last)
		end
		function store.IncrementAsync(
			_,
			key: string | number,
			delta: number?,
			userIds: { number }?,
			options: any?
		): number
			request("IncrementAsync")
			local _, last = latest(data, tostring(key))
			local current = if last then last.value else 0
			if type(current) ~= "number" then
				error(`IncrementAsync: {key} holds a {typeof(current)}, not a number`, 2)
			end
			local metadata = if options ~= nil then options:GetMetadata() else nil
			write(data, tostring(key), current + (delta or 1), userIds, metadata)
			return current + (delta or 1)
		end
		function store.GetVersionAsync(_, key: string | number, version: string): (any, KeyInfo?)
			request("GetVersionAsync")
			local entry = data.entries[tostring(key)]
			for _, stored in (if entry then entry.versions else {}) :: { Version } do
				if stored.version == version then
					if stored.deleted then
						return nil, nil
					end
					return copy(stored.value, tostring(key)), keyInfo(entry :: Entry, stored)
				end
			end
			error(`GetVersionAsync: version {version} is not valid`, 0)
		end
		-- DataStoreObjectVersionInfo for each version of `key` in [minDate, maxDate] (Unix
		-- milliseconds or DateTimes), oldest first unless direction is Descending.
		function store.ListVersionsAsync(
			_,
			key: string | number,
			direction: any?,
			minDate: any?,
			maxDate: any?,
			pageSize: number?
		): Pages
			request("ListVersionsAsync")
			local low, high = millis(minDate), millis(maxDate)
			local entry = data.entries[tostring(key)]
			local list = {}
			for _, stored in (if entry then entry.versions else {}) :: { Version } do
				if (low == nil or low == 0 or stored.at >= low) and (high == nil or high == 0 or stored.at <= high) then
					table.insert(
						list,
						{ Version = stored.version, CreatedTime = stored.at, IsDeleted = stored.deleted }
					)
				end
			end
			if direction ~= nil and direction.Name == "Descending" then
				local reversed = {}
				for index = #list, 1, -1 do
					table.insert(reversed, list[index])
				end
				list = reversed
			end
			return pages(list, pageSize or 1024, function()
				request("AdvanceToNextPageAsync")
			end)
		end
		-- DataStoreKey ({ KeyName }) for each key starting with `prefix`, in key order.
		function store.ListKeysAsync(
			_,
			prefix: string?,
			pageSize: number?,
			_cursor: string?,
			excludeDeleted: boolean?
		): Pages
			request("ListKeysAsync")
			local list = {}
			for key, entry in data.entries do
				local gone = entry.versions[#entry.versions].deleted
				if string.sub(key, 1, #(prefix or "")) == (prefix or "") and not (gone and excludeDeleted) then
					table.insert(list, { KeyName = key })
				end
			end
			table.sort(list, function(a, b)
				return a.KeyName < b.KeyName
			end)
			return pages(list, pageSize or 50, function()
				request("AdvanceToNextPageAsync")
			end)
		end
		return store :: any
	end

	-- An ordered store reads and writes the data of the plain store with its name and scope, so
	-- one `dataStores` seed fills either. shortcut: Roblox keeps the two apart; split them if a
	-- game uses both kinds under one name.
	local function openOrdered(name: string, scope: string?): OrderedStore
		local data = dataOf(name, scope)
		local plain = open(name, scope)
		local function checked(method: string, key: string | number, value: any)
			if not integer(value) then
				error(`{method}: OrderedDataStore values are integers; {key} was given {typeof(value)} {value}`, 0)
			end
		end
		local store = {}
		function store.GetAsync(_, key: string | number): any
			return (plain:GetAsync(key))
		end
		function store.RemoveAsync(_, key: string | number): any
			return (plain:RemoveAsync(key))
		end
		function store.SetAsync(_, key: string | number, value: any)
			checked("SetAsync", key, value)
			plain:SetAsync(key, value)
		end
		function store.UpdateAsync(_, key: string | number, transform: (any) -> any): any
			return (
				plain:UpdateAsync(key, function(old)
					local new = transform(old)
					if new ~= nil then
						checked("UpdateAsync", key, new)
					end
					return new
				end)
			)
		end
		function store.IncrementAsync(_, key: string | number, delta: number?): number
			if delta ~= nil then
				checked("IncrementAsync", key, delta)
			end
			return plain:IncrementAsync(key, delta)
		end
		-- Every entry in [minValue, maxValue] (both optional, both inclusive), sorted by value and,
		-- for equal values, by key (Roblox does not say how it orders ties), in pages of pageSize.
		function store.GetSortedAsync(
			_,
			ascending: boolean,
			pageSize: number,
			minValue: number?,
			maxValue: number?
		): Pages
			request("GetSortedAsync")
			if not integer(pageSize) or pageSize < 1 or pageSize > 100 then
				error(`GetSortedAsync: PageSize must be within a predefined range (1 to 100), got {pageSize}`, 0)
			elseif minValue ~= nil and not integer(minValue) then
				error("GetSortedAsync: MinValue must be an integer", 0)
			elseif maxValue ~= nil and not integer(maxValue) then
				error("GetSortedAsync: MaxValue must be an integer", 0)
			elseif minValue ~= nil and maxValue ~= nil and maxValue < minValue then
				error("GetSortedAsync: MaxValue must be greater than or equal to MinValue", 0)
			end
			local entries = {}
			for key in data.entries do
				local _, last = latest(data, key)
				if last then
					local value = last.value
					checked("GetSortedAsync", key, value)
					if (minValue == nil or value >= minValue) and (maxValue == nil or value <= maxValue) then
						table.insert(entries, { key = key, value = value })
					end
				end
			end
			table.sort(entries, function(a, b)
				if a.value ~= b.value then
					return if ascending then a.value < b.value else a.value > b.value
				end
				return a.key < b.key
			end)
			return pages(entries, pageSize, function()
				request("AdvanceToNextPageAsync")
			end)
		end
		return store :: any
	end

	local service = { requests = requests }
	function service.GetDataStore(_, name: string, scope: string?): Store
		if type(name) ~= "string" then
			error("GetDataStore(name) takes the store's name", 2)
		end
		return open(name, scope)
	end
	function service.GetOrderedDataStore(_, name: string, scope: string?): OrderedStore
		if type(name) ~= "string" then
			error("GetOrderedDataStore(name) takes the store's name", 2)
		end
		return openOrdered(name, scope)
	end
	function service.GetRequestBudgetForRequestType(_, requestType: any): number
		return budgets[requestType.Name] or DEFAULT_BUDGET
	end
	-- DataStoreInfo ({ DataStoreName, CreatedTime, UpdatedTime }) for each store with a name
	-- starting with `prefix`, in name order.
	function service.ListDataStoresAsync(_, prefix: string?, pageSize: number?): Pages
		request("ListDataStoresAsync")
		local list = {}
		for id, data in stores do
			if not string.find(id, "/", 1, true) and string.sub(id, 1, #(prefix or "")) == (prefix or "") then
				table.insert(list, { DataStoreName = id, CreatedTime = data.created, UpdatedTime = data.updated })
			end
		end
		table.sort(list, function(a, b)
			return a.DataStoreName < b.DataStoreName
		end)
		return pages(list, pageSize or 32, function()
			request("AdvanceToNextPageAsync")
		end)
	end
	function service.fail(method: string, message: string?, times: number?)
		failures[method] = if message then { message = message, left = times } :: any else nil
	end
	function service.budget(requestType: string, budget: number)
		budgets[requestType] = budget
	end
	service._seed = seed
	return service :: any
end

local current: Service? = nil

-- The session's stores, seeded from the running spec's `dataStores` option: one set for the game
-- and the tests alike. Server only.
function DataStores.shared(): Service
	if current == nil then
		local args = game:GetService("StudioTestService"):GetTestArgs()
		current = DataStores.new(if type(args) == "table" then args.dataStores else nil)
	end
	return current :: Service
end

-- Starts the session's stores over from `seeds`: an integration session does this before each
-- spec file, so every file starts from its own saves even though the server is shared.
function DataStores.reseed(seeds: Seeds?)
	(DataStores.shared() :: any)._seed(seeds)
end

return DataStores
