--!strict
-- DataStoreService in a stage: the in-memory stores of the DataStores module the host passes in
-- (Playthrough's is packages/runtime/src/Server/DataStores.luau, the one its integration specs
-- get), one set per cloud; stage:dataStores() gives them with their
-- levers. Keeps what that module keeps (versions, key info and metadata, listing, budgets,
-- failures), plus DataStoreSetOptions' and DataStoreIncrementOptions' SetMetadata and
-- GetMetadata and DataStoreOptions:SetExperimentalFeatures (accepted, changes nothing). Every
-- call that ends in Async (a store's, ListDataStoresAsync, a page's AdvanceToNextPageAsync) yields
-- a stage thread to the next resumption point before it answers, as Roblox's always yield: code
-- that connects to a save's signal after starting the save hears it. On the spec's own thread it
-- answers at once. Server only. A store is a table, not an Instance: make its calls fail with
-- stage:dataStores().fail. Does not claim Roblox's latency: a call answers within the stage call.

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local stores, scheduler = engine.cloud.dataStores, engine.scheduler
	local metadata: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
	local yielding: (target: any) -> any
	local wrapped: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
	-- `method` of `target`, yielding first; a listing's pages yield as they advance.
	local function later(target: any, name: string, method: (...any) -> ...any): (...any) -> ...any
		return function(_: any, ...: any): ...any
			scheduler.pause()
			if string.match(name, "^List") or name == "GetSortedAsync" then
				return yielding(method(target, ...))
			end
			return method(target, ...)
		end
	end
	-- The host's store or pages, read through, each Async method yielding.
	function yielding(target: any): any
		local found = wrapped[target]
		if found == nil then
			local methods = {}
			found = setmetatable({}, {
				__index = function(_, key: any): any
					local value = target[key]
					if type(value) ~= "function" or not string.match(key, "Async$") then
						return value
					end
					methods[key] = methods[key] or later(target, key, value)
					return methods[key]
				end,
			})
			wrapped[target] = found
		end
		return found
	end
	local function serverOnly()
		if engine.side ~= "server" then
			error("DataStoreService can't be used from the client", 3)
		end
	end
	engine.builtin("DataStoreService", {
		GetDataStore = function(_, name: string, scope: string?): any
			serverOnly()
			return yielding(stores:GetDataStore(name, scope))
		end,
		GetOrderedDataStore = function(_, name: string, scope: string?): any
			serverOnly()
			return yielding(stores:GetOrderedDataStore(name, scope))
		end,
		GetRequestBudgetForRequestType = function(_, requestType: any): number
			serverOnly()
			return stores:GetRequestBudgetForRequestType(requestType)
		end,
		ListDataStoresAsync = function(_, prefix: string?, pageSize: number?): any
			serverOnly()
			scheduler.pause()
			return yielding(stores:ListDataStoresAsync(prefix, pageSize))
		end,
	})
	local options = {
		SetMetadata = function(self: any, value: { [string]: any })
			metadata[engine.membrane.real(self)] = table.clone(value)
		end,
		GetMetadata = function(self: any): { [string]: any }
			return table.clone(metadata[engine.membrane.real(self)] or {})
		end,
	}
	engine.builtin("DataStoreSetOptions", options)
	engine.builtin("DataStoreIncrementOptions", options)
	engine.builtin("DataStoreOptions", {
		SetExperimentalFeatures = function() end,
	})
end
