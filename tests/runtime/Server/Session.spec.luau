--!strict
-- The session a test gets, over a server stage and client stages running the real harnesses.
local Playthrough = require("../../../packages/runtime/src")
local session = require("../session")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("clients are numbered in the order their players joined, once their harness is ready", function()
		local server, s = session.server()
		local first = session.client(server)
		local second = session.client(server)
		s:waitForClients(2, 10)
		expect(s:client(1).player.UserId).toBe(first.player.UserId)
		expect(s:client(2).player.UserId).toBe(second.player.UserId)
		expect(function()
			s:client(3)
		end).toThrow("there is no client 3: the session has 2")
	end)

	test("a click goes to the element's centre, below the top bar", function()
		local server, s = session.server()
		local client, _, sent = session.client(server)
		local ui = session.builder(client)
		ui("ScreenGui", { Name = "Shop" }, {
			ui("TextButton", { Name = "Buy", Text = "Buy", AbsolutePosition = Vector2.new(100, 200) }),
		}).Parent =
			client.player.PlayerGui
		s:waitForClients(1, 10)
		s:client(1):getByText("Buy"):click()
		local positions = {}
		for _, call in sent do
			if call.method == "SendMouseButton" then
				table.insert(positions, call.args[1])
			end
		end
		expect(positions).toEqual({ Vector2.new(200, 283), Vector2.new(200, 283) })
	end)

	test("a client's errors and warnings reach the session's log, numbered by client", function()
		local server, s, heard = session.server()
		local client = session.client(server)
		s:waitForClients(1, 10)
		local logs = client.game:GetService("LogService")
		client:fire(logs, "MessageOut", "the shop broke", Enum.MessageType.MessageError)
		client:fire(logs, "MessageOut", "slow", Enum.MessageType.MessageWarning)
		client:fire(logs, "MessageOut", "hello", Enum.MessageType.MessageOutput)
		server:advance(0.1)
		local function said(entry: any): string
			return `{entry.source} {entry.level}: {entry.message}`
		end
		expect(said(heard[1])).toBe("client 1 error: the shop broke")
		expect(said(heard[2])).toBe("client 1 warning: slow")
		expect(heard[3]).toBeNil()
		-- What is not a message, or comes from a player with no harness, is not the session's.
		local channel = server.game.ReplicatedStorage.Playthrough.Channel
		local stranger = server:join(99)
		server:fire(channel, "OnServerEvent", stranger, "not a table")
		server:fire(channel, "OnServerEvent", stranger, { kind = "log", level = "error", message = "odd" })
		server:fire(channel, "OnServerEvent", stranger, { kind = "reply", id = 1000, ok = true })
		expect(said(heard[3])).toBe("client ? error: odd")
	end)

	test("waitFor polls the server until a check passes, and fails with its message after the timeout", function()
		local server, s = session.server()
		local coins = 0
		server.game:GetService("RunService").Heartbeat:Connect(function()
			coins += 1
		end)
		expect(s:waitFor(function()
			return if coins >= 30 then coins else nil
		end)).toBe(30)
		expect(function()
			s:waitFor(function()
				return false
			end, { timeout = 0.5, message = "coins never came" })
		end).toThrow("coins never came: still false after 0.5s")
		expect(function()
			s:waitFor(function()
				return nil
			end)
		end).toThrow("waitFor: still false after 5s")
	end)

	test("addClients adds players to a running session, but not to a server-only one", function()
		local server, s = session.server()
		session.client(server)
		s:waitForClients(1, 10)
		server:stub("StudioTestService", "AddPlayers", function(_: any, count: number)
			for _ = 1, count do
				session.client(server)
			end
		end)
		local added = s:addClients(2)
		expect(#added).toBe(2)
		expect(added[1].index).toBe(2)
		expect(s:client(3)).toBe(added[2])
		expect(function()
			s:addClients(0)
		end).toThrow("addClients(count) takes a whole number of at least 1")
		server:stub("RunService", "IsRunMode", function()
			return true
		end)
		expect(function()
			s:addClients(1)
		end).toThrow("a server-only session (clients = 0) cannot add players")
	end)

	test("dataStore reads and changes the session's saves, seeded from the run's arguments", function()
		local server, s = session.server()
		server:stub("StudioTestService", "GetTestArgs", function()
			return { dataStores = { Saves = { ["1"] = { coins = 5 } } } }
		end)
		expect(s:dataStore("Saves"):GetAsync("1")).toEqual({ coins = 5 })
	end)

	test("expectNoLeaks passes what cleans up after itself and names what grew, on each side", function()
		local server, s = session.server()
		local client = session.client(server)
		s:waitForClients(1, 10)
		s:expectNoLeaks(function()
			server.Instance.new("Part", server.game.Workspace):Destroy()
		end, { rounds = 3, warmup = 1, settle = 0.1 })
		local folder = server.Instance.new("Folder", server.game.Workspace)
		folder.Name = "Bullets"
		expect(function()
			s:expectNoLeaks(function()
				server.Instance.new("Part", folder)
				client.Instance.new("Part", client.game.Workspace)
			end, { rounds = 3, settle = 0.1 })
		end).toThrow(
			"leak: instances kept growing\n  server: 3 more instances after 3 rounds\n    Workspace.Bullets › Part +3\n"
				.. "  client 1: 3 more instances after 3 rounds\n    Workspace › Part +3"
		)
		expect(function()
			s:expectNoLeaks(function() end, { rounds = 0 })
		end).toThrow("expectNoLeaks: rounds must be at least 1")
	end)

	test("remote events clients sent are recorded from the test's start, and waited for one by one", function()
		local server, s = session.server()
		local client = session.client(server)
		s:waitForClients(1, 10)
		for _, stage in { server, client } do
			local remote = stage.Instance.new("RemoteEvent")
			remote.Name = "Buy"
			remote.Parent = stage.game:GetService("ReplicatedStorage")
		end
		expect(function()
			s:remoteEvents()
		end).toThrow("remote events are not recorded in this spec (recordRemotes = false)")
		s:startRecording()
		s._testStarted = server.game.Workspace:GetServerTimeNow()
		local buy = client.game.ReplicatedStorage.Buy
		buy:FireServer("sword")
		buy:FireServer("shield")
		local first = s:waitForRemoteEvent("Buy")
		expect(first.client).toBe(1)
		expect(first.args).toEqual({ "sword" })
		expect(s:waitForRemoteEvent("Buy").args).toEqual({ "shield" })
		expect(function()
			s:waitForRemoteEvent("Buy", { timeout = 0.2 })
		end).toThrow("no Buy remote event arrived within 0.2s (2 already seen)")
		expect(#s:remoteEvents()).toBe(2)
	end)

	test("a traced test keeps its commands up to the limit and counts the rest", function()
		local server, s = session.server()
		session.client(server)
		s:waitForClients(1, 10)
		s._trace = {}
		s._traceStarted = os.clock()
		local player = s:client(1)
		player:press("E")
		expect(s._trace[1].detail).toBe('press("E")')
		expect(s._trace[1].ok).toBe(true)
		for _ = 2, 300 do
			table.insert(s._trace, s._trace[1])
		end
		player:press("F")
		expect(s._traceDropped).toBe(1)
	end)

	test("a client that does not answer, or leaves while it is asked, fails the command", function()
		local server, s = session.server()
		local client = session.client(server)
		s:waitForClients(1, 10)
		local player = s:client(1)
		client:stub("RemoteEvent", "FireServer", function() end) -- the replies go nowhere
		expect(function()
			player:press("E")
		end).toThrow("client 1 did not answer press in time")
		server.game:GetService("RunService").Heartbeat:Once(function()
			server:leave(player.player)
		end)
		expect(function()
			player:press("E")
		end).toThrow(`client 1 ({player.player.Name}) left during press`)
	end)
end)
