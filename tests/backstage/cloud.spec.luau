--!strict
-- Stages on one cloud: a shared clock, MessagingService across them and MemoryStoreService.
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../packages/runtime/src")
local Stage = require("../../packages/cli/src/unit/stage")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local function server(cloud: any?, options: any?): any
	local given = table.clone(options or {})
	given.cloud = cloud
	return Stage.new({ runtime = "packages/runtime/src" }, given, Mock)
end

return Playthrough.spec(function()
	describe("cloud", function()
		test("gives its stages one clock, and every advance runs every stage's frames", function()
			local cloud = Stage.cloud()
			local a, b = server(cloud), server(cloud)
			local beats = { a = 0, b = 0 }
			a.game:GetService("RunService").Heartbeat:Connect(function()
				beats.a += 1
			end)
			b.game:GetService("RunService").Heartbeat:Connect(function()
				beats.b += 1
			end)
			a:advance(1)
			expect(beats).toEqual({ a = 60, b = 60 })
			local late = server(cloud)
			late.game:GetService("RunService").Heartbeat:Connect(function()
				beats.late = (beats.late or 0) + 1
			end)
			b:advance(0.5)
			expect(beats).toEqual({ a = 90, b = 90, late = 30 })
		end)

		test("advance with frames = false jumps from one timer due to the next, running no frames", function()
			local stage = server()
			local beats, log = 0, {} :: { { any } }
			stage.game:GetService("RunService").Heartbeat:Connect(function()
				beats += 1
			end)
			stage.task.spawn(function()
				while true do
					table.insert(log, { "wait", stage.task.wait(60) } :: { any })
				end
			end)
			stage.task.delay(90, function()
				table.insert(log, { "delay" })
				stage.task.defer(table.insert, log, { "deferred" })
			end)
			stage:advance(24 * 60 + 30, { frames = false })
			expect(beats).toBe(0)
			expect(#log).toBe(26)
			expect(log[1]).toEqual({ "wait", 60 } :: { any })
			expect(log[2]).toEqual({ "delay" })
			expect(log[3]).toEqual({ "deferred" })
			expect(log[4]).toEqual({ "wait", 60 } :: { any })
			expect(stage:stats().threads).toBe(1)
			stage:advance(30, { frames = true })
			expect(beats).toBe(30 * 60)
			expect(log[27]).toEqual({ "wait", 60 } :: { any })
			expect(function()
				stage:advance(1, { frame = false } :: any)
			end).toThrow("stage:advance: unknown option frame")
		end)

		test("a frameRate runs fewer, longer frames; waits resume at the first frame due", function()
			local stage = server(nil, { frameRate = 10 })
			local beats, dts = 0, {}
			stage.game:GetService("RunService").Heartbeat:Connect(function(dt: number)
				beats += 1
				dts[dt] = true
			end)
			local waited
			stage.task.spawn(function()
				waited = stage.task.wait(0.05)
			end)
			stage:advance(0.05)
			expect(beats).toBe(0)
			stage:advance(0.05) -- frames fall on the clock's grid, however advance slices it
			expect(beats).toBe(1)
			expect(waited).toBeCloseTo(0.1)
			stage:advance(1)
			expect(beats).toBe(11)
			expect(dts).toEqual({ [0.1] = true })
			-- A cloud's stages share its rate; a stage on a given cloud or server takes none.
			local cloud = Stage.cloud({ frameRate = 1 })
			local other = server(cloud)
			local seconds = 0
			other.game:GetService("RunService").Heartbeat:Connect(function(dt: number)
				seconds += dt
			end)
			other:advance(3600)
			expect(seconds).toBe(3600)
			expect(function()
				server(cloud, { frameRate = 10 })
			end).toThrow("frameRate is the cloud's")
			expect(function()
				Stage.cloud({ frameRate = 0 })
			end).toThrow("frameRate is frames a second, more than 0")
		end)

		test("refuses what is not a cloud, and gives a stage with none its own", function()
			expect(function()
				server({})
			end).toThrow("cloud is a Playthrough.cloud()")
			local a, b = server(), server()
			expect(a:dataStores()).never.toBe(b:dataStores())
		end)

		test("stops a closed stage's frames", function()
			local cloud = Stage.cloud()
			local a, b = server(cloud), server(cloud)
			local beats = 0
			a.game:GetService("RunService").Heartbeat:Connect(function()
				beats += 1
			end)
			a:close()
			b:advance(1)
			expect(beats).toBe(0)
		end)

		test("shares its DataStores between stages", function()
			local cloud = Stage.cloud()
			local a, b = server(cloud), server(cloud)
			a.game:GetService("DataStoreService"):GetDataStore("Saves"):SetAsync("1", { coins = 5 })
			expect(b.game:GetService("DataStoreService"):GetDataStore("Saves"):GetAsync("1")).toEqual({ coins = 5 })
		end)

		test("a DataStore, MemoryStore or MessagingService call yields a stage thread before it answers", function()
			local stage = server()
			local game = stage.game
			local saves = game:GetService("DataStoreService"):GetDataStore("Saves")
			local ranks = game:GetService("DataStoreService"):GetOrderedDataStore("Ranks")
			local map = game:GetService("MemoryStoreService"):GetHashMap("Cache")
			local messaging = game:GetService("MessagingService")
			local log = {}
			-- A save started in a coroutine of its own, as ProfileStore's Promises run it: the code
			-- that started it connects to hear it before it answers.
			stage.task.spawn(function()
				for name, call in
					{
						set = function()
							saves:SetAsync("k", 1)
						end,
						increment = function()
							ranks:IncrementAsync("k", 3)
						end,
						map = function()
							map:SetAsync("k", 1, 60)
						end,
						publish = function()
							messaging:PublishAsync("Topic", "hi")
						end,
					} :: { [string]: () -> () }
				do
					coroutine.wrap(function()
						call()
						table.insert(log, name)
					end)()
				end
				table.insert(log, "started")
			end)
			expect(log[1]).toBe("started")
			expect(#log).toBe(5)
			-- A listing's pages, read through, yield as they advance.
			local pages
			stage.task.spawn(function()
				saves:SetAsync("other", 2)
				pages = saves:ListKeysAsync(nil, 1)
				pages:AdvanceToNextPageAsync()
			end)
			expect(pages.IsFinished).toBe(true)
			expect(#pages:GetCurrentPage()).toBe(1)
			local sorted = ranks:GetSortedAsync(false, 10)
			expect(sorted:GetCurrentPage()[1].value).toBe(3)
			local listed = game:GetService("DataStoreService"):ListDataStoresAsync()
			expect(#listed:GetCurrentPage() > 0).toBe(true)
			-- On the spec's own thread, at once.
			expect(saves:GetAsync("k")).toBe(1)
		end)
	end)

	describe("MessagingService", function()
		test("delivers a publish to every subscription on the cloud at the next advance", function()
			local cloud = Stage.cloud()
			local a, b = server(cloud), server(cloud)
			local got: { any } = {}
			local connection = b.game:GetService("MessagingService"):SubscribeAsync("news", function(message)
				table.insert(got, message)
			end)
			a.game:GetService("MessagingService"):SubscribeAsync("news", function(message)
				table.insert(got, message)
			end)
			local data = { text = "hi" }
			a.game:GetService("MessagingService"):PublishAsync("news", data)
			data.text = "changed"
			expect(#got).toBe(0)
			a:advance(0)
			expect(#got).toBe(2)
			expect(got[1].Data).toEqual({ text = "hi" })
			expect(type(got[1].Sent)).toBe("number")
			connection:Disconnect()
			expect(connection.Connected).toBe(false)
			a.game:GetService("MessagingService"):PublishAsync("news", 1)
			a:advance(0)
			expect(#got).toBe(3)
		end)

		test("is the server's only", function()
			local client = server(nil, { side = "client" })
			expect(function()
				client.game:GetService("MessagingService"):PublishAsync("news", 1)
			end).toThrow("can only be called from the server")
		end)
	end)

	describe("MemoryStoreService", function()
		test("shares hash maps across the cloud, expiring on its clock", function()
			local cloud = Stage.cloud()
			local a, b = server(cloud), server(cloud)
			local map = a.game:GetService("MemoryStoreService"):GetHashMap("Cache")
			expect(map.ClassName).toBe("MemoryStoreHashMap")
			expect(map:SetAsync("k", { n = 1 }, 10)).toBe(true)
			expect(map:SetAsync("k", { n = 2 }, 10)).toBe(false)
			local other = b.game:GetService("MemoryStoreService"):GetHashMap("Cache")
			expect(other:GetAsync("k")).toEqual({ n = 2 })
			expect(other:UpdateAsync("k", function(value: any)
				return { n = value.n + 1 }
			end, 10)).toEqual({ n = 3 })
			expect(other:UpdateAsync("k", function()
				return nil
			end, 10)).toBeNil()
			a:advance(10)
			expect(map:GetAsync("k")).toBeNil()
			expect(function()
				map:SetAsync("k", 1, 0)
			end).toThrow("expiration")
		end)

		test("orders a sorted map by sort key, then key, with exclusive bounds", function()
			local map = server().game:GetService("MemoryStoreService"):GetSortedMap("Board")
			map:SetAsync("c", "C", 60, 2)
			map:SetAsync("a", "A", 60, 2)
			map:SetAsync("b", "B", 60, 1)
			map:SetAsync("z", "Z", 60, "s")
			map:SetAsync("n", "N", 60)
			local function keys(items: { any }): string
				local list = {}
				for _, item in items do
					table.insert(list, item.key)
				end
				return table.concat(list)
			end
			expect(keys(map:GetRangeAsync(Enum.SortDirection.Ascending, 10))).toBe("baczn")
			expect(keys(map:GetRangeAsync(Enum.SortDirection.Descending, 2))).toBe("nz")
			expect(keys(map:GetRangeAsync(Enum.SortDirection.Ascending, 10, { sortKey = 1 }))).toBe("aczn")
			expect(
				keys(map:GetRangeAsync(Enum.SortDirection.Ascending, 10, { key = "a", sortKey = 2 }, { sortKey = "s" }))
			).toBe("c")
			local value, sortKey = map:GetAsync("b")
			expect(value).toBe("B")
			expect(sortKey).toBe(1)
		end)

		test("reads a queue by priority, hiding what was read until it is removed or reappears", function()
			local stage = server()
			local queue = stage.game:GetService("MemoryStoreService"):GetQueue("Lobby", 5)
			queue:AddAsync("low", 60)
			queue:AddAsync("high", 60, 10)
			queue:AddAsync("low2", 60)
			local values, id = queue:ReadAsync(2)
			expect(values).toEqual({ "high", "low" })
			expect((queue:ReadAsync(2))).toEqual({ "low2" })
			expect((queue:ReadAsync(5, true))).toBeNil()
			queue:RemoveAsync(id)
			stage:advance(5)
			expect((queue:ReadAsync(5))).toEqual({ "low2" })
		end)

		test("lets a stub act before the built-in answers", function()
			local stage = server()
			local map = stage.game:GetService("MemoryStoreService"):GetHashMap("Cache")
			stage:stub("MemoryStoreHashMap", "UpdateAsync", function(self, ...)
				map:SetAsync("k", 10, 60) -- another server, while this request is out
				return self:UpdateAsync(...) -- the built-in, inside its own stub
			end)
			expect(map:UpdateAsync("k", function(value: number)
				return value + 1
			end, 60)).toBe(11)
		end)

		test("lets a stub make a structure's calls fail", function()
			local stage = server()
			stage:stub("MemoryStoreHashMap", "UpdateAsync", function()
				error("MemoryStore: request throttled", 0)
			end)
			local map = stage.game:GetService("MemoryStoreService"):GetHashMap("Cache")
			expect(function()
				map:UpdateAsync("k", function()
					return 1
				end, 10)
			end).toThrow("throttled")
		end)
	end)

	describe("remotes across stages", function()
		local function remote(stage: any, class: string): any
			local made = stage.Instance.new(class)
			made.Name = "Remote"
			made.Parent = stage.game:GetService("ReplicatedStorage")
			return made
		end

		test("a client stage joins its server's cloud as a player, and leaves when it closes", function()
			local host = server()
			local joined, left = {}, {}
			local players = host.game:GetService("Players")
			players.PlayerAdded:Connect(function(player)
				table.insert(joined, player.UserId)
			end)
			players.PlayerRemoving:Connect(function(player)
				table.insert(left, player.UserId)
			end)
			local client = server(nil, { side = "client", userId = 5, server = host })
			expect(joined).toEqual({ 5 })
			expect(client.player.UserId).toBe(5)
			client:close()
			expect(left).toEqual({ 5 })
			expect(function()
				server(nil, { side = "client", server = client })
			end).toThrow("server is a server stage")
		end)

		test("fires to the server and to clients at the next advance, copying what crosses", function()
			local host = server()
			local a = server(nil, { side = "client", server = host })
			local b = server(nil, { side = "client", server = host })
			local onServer, onA, onB = remote(host, "RemoteEvent"), remote(a, "RemoteEvent"), remote(b, "RemoteEvent")
			local got: { any } = {}
			onServer.OnServerEvent:Connect(function(player, data, part)
				table.insert(got, { from = player.UserId, data = data, part = part })
			end)
			local part = a.Instance.new("Part")
			part.Parent = a.game:GetService("ReplicatedStorage")
			local data = { n = 1, f = print }
			onA:FireServer(data, part)
			data.n = 2
			expect(#got).toBe(0)
			host:advance(0)
			expect(got).toEqual({ { from = a.player.UserId, data = { n = 1 }, part = nil } })
			local heard = {}
			onA.OnClientEvent:Connect(function(text)
				table.insert(heard, `a {text}`)
			end)
			onB.OnClientEvent:Connect(function(text)
				table.insert(heard, `b {text}`)
			end)
			onServer:FireClient(host.game:GetService("Players"):GetPlayerByUserId(b.player.UserId), "one")
			onServer:FireAllClients("all")
			host:advance(0)
			table.sort(heard)
			expect(heard).toEqual({ "a all", "b all", "b one" })
		end)

		test("an unreliable remote fires as a reliable one does", function()
			local host = server()
			local client = server(nil, { side = "client", server = host })
			local count = 0
			remote(host, "UnreliableRemoteEvent").OnServerEvent:Connect(function()
				count += 1
			end)
			remote(client, "UnreliableRemoteEvent"):FireServer()
			client:advance(0)
			expect(count).toBe(1)
		end)

		test("InvokeServer answers the spec's own thread and a stage thread, and passes errors back", function()
			local host = server()
			local client = server(nil, { side = "client", server = host })
			local function_ = remote(host, "RemoteFunction")
			function_.OnServerInvoke = function(player, n)
				if n < 0 then
					error("negative", 0)
				end
				return player.UserId, n * 2
			end
			local asked = remote(client, "RemoteFunction")
			local id, doubled = asked:InvokeServer(4)
			expect({ id, doubled }).toEqual({ client.player.UserId, 8 })
			expect(function()
				asked:InvokeServer(-1)
			end).toThrow("negative")
			local event = remote(client, "BindableEvent")
			local answered
			event.Event:Connect(function()
				answered = select(2, asked:InvokeServer(5))
			end)
			client:fire(event, "Event")
			expect(answered).toBeNil()
			client:advance(0)
			expect(answered).toBe(10)
		end)

		test("refuses a remote the other stage does not have", function()
			local host = server()
			local client = server(nil, { side = "client", server = host })
			expect(function()
				remote(client, "RemoteEvent"):FireServer()
			end).toThrow("a stage does not replicate")
		end)
	end)
end)
