--!strict
-- The saves contract: what Playthrough's in-memory DataStores (packages/runtime/src/Server/DataStores.luau)
-- promise, run on a unit-spec stage's stores (tests/backstage/contracts.spec.luau) and on the session's stores in
-- Studio (tests/integration/contracts), so it holds with Roblox's own DataStoreSetOptions and Enums.

export type Engine = { Instance: any, dataStores: any }

return function(test: any, expect: any, engine: () -> Engine)
	test("Saves: a write keeps its user ids and metadata, and every write is a version", function()
		local e = engine()
		local store = e.dataStores:GetDataStore("Contract")
		local options = e.Instance.new("DataStoreSetOptions")
		options:SetMetadata({ reason = "first" })
		local first = store:SetAsync("k", { coins = 1 }, { 7 }, options)
		store:UpdateAsync("k", function(old: any)
			return { coins = old.coins + 1 }, { 7, 8 }
		end)
		local value, info = store:GetAsync("k")
		expect(value).toEqual({ coins = 2 })
		expect(info:GetUserIds()).toEqual({ 7, 8 })
		expect(type(info.Version)).toBe("string")
		expect((store:GetVersionAsync("k", first))).toEqual({ coins = 1 })
		local _, firstInfo = store:GetVersionAsync("k", first)
		expect(firstInfo:GetMetadata()).toEqual({ reason = "first" })
		local newest = store:ListVersionsAsync("k", Enum.SortDirection.Descending):GetCurrentPage()
		expect(#newest).toBe(2)
		expect(newest[2].Version).toBe(first)
	end)

	test("Saves: a call the spec fails errors as many times as it said", function()
		local e = engine()
		local store = e.dataStores:GetDataStore("Contract")
		e.dataStores.fail("GetAsync", "502: API Services rejected request", 1)
		expect(function()
			store:GetAsync("k")
		end).toThrow("502")
		expect(function()
			store:GetAsync("k")
		end).never.toThrow()
	end)
end
