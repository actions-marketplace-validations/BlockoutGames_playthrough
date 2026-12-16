--!strict
-- What a test does through `session:client(n)`, carried out by a client stage's harness: input
-- through VirtualInput, client functions, remotes fired from the client, leaving the test.
local Playthrough = require("../../../packages/runtime/src")
local session = require("../session")
local test, expect = Playthrough.test, Playthrough.expect

-- The calls VirtualInput got, as "Method arg, arg".
local function calls(sent: { session.Sent }, method: string?): { string }
	local out = {}
	for _, call in sent do
		if method == nil or call.method == method then
			local args = {}
			for _, value in call.args do
				table.insert(args, if type(value) == "table" then `Wheel {value.Wheel}` else tostring(value))
			end
			table.insert(out, `{call.method} {table.concat(args, ", ")}`)
		end
	end
	return out
end

-- A session with one client ready.
local function joined(before: ((stage: any, folder: any) -> ())?): (any, any, any, { session.Sent })
	local server, s = session.server()
	local client, _, sent = session.client(server, before)
	s:waitForClients(1, 10)
	return s:client(1), server, client, sent
end

-- A RemoteEvent and a RemoteFunction at ReplicatedStorage.Remotes in a stage.
local function remotes(stage: any): (any, any)
	local folder = stage.Instance.new("Folder")
	folder.Name = "Remotes"
	local event = stage.Instance.new("RemoteEvent", folder)
	event.Name = "Buy"
	local fn = stage.Instance.new("RemoteFunction", folder)
	fn.Name = "Price"
	folder.Parent = stage.game:GetService("ReplicatedStorage")
	return event, fn
end

return Playthrough.spec(function()
	test("keys go to VirtualInput: a chord holds its modifiers, and hold waits between down and up", function()
		local player, _, _, sent = joined()
		player:press("Shift+E")
		player:keyDown("space")
		player:keyUp("Space")
		player:hold("w", 0.5)
		player:type("hello")
		expect(calls(sent)).toEqual({
			"SendKey true, Enum.KeyCode.LeftShift, false",
			"SendKey true, Enum.KeyCode.E, false",
			"SendKey false, Enum.KeyCode.E, false",
			"SendKey false, Enum.KeyCode.LeftShift, false",
			"SendKey true, Enum.KeyCode.Space, false",
			"SendKey false, Enum.KeyCode.Space, false",
			"SendKey true, Enum.KeyCode.W, false",
			"SendKey false, Enum.KeyCode.W, false",
			"SendTextInput hello",
		})
	end)

	test("the mouse moves, clicks and wheels at GUI points, below the top bar", function()
		local player, _, _, sent = joined()
		player:mouseMove(Vector2.new(10, 20))
		player:mouseClick(Vector2.new(30, 40), { button = "right", count = 2 })
		player:wheel(Vector2.new(5, 5), -3)
		expect(calls(sent)).toEqual({
			"SendMousePosition 10, 78",
			"SendMousePosition 30, 98",
			"SendMouseButton 30, 98, Enum.UserInputType.MouseButton2, true, 0",
			"SendMouseButton 30, 98, Enum.UserInputType.MouseButton2, false, 0",
			"SendMouseButton 30, 98, Enum.UserInputType.MouseButton2, true, 1",
			"SendMouseButton 30, 98, Enum.UserInputType.MouseButton2, false, 1",
			"SendPointerAction 5, 63, Wheel -3",
		})
	end)

	test("an unknown key or mouse button is refused, saying what to use", function()
		local player = joined()
		expect(function()
			player:press("Nope")
		end).toThrow('client 1: unknown key "Nope": use a KeyCode name such as "E" or "Return"')
		expect(function()
			player:mouseClick(Vector2.zero, { button = "side" })
		end).toThrow('unknown mouse button "side": left, right or middle')
		expect(function()
			player:press("+")
		end).toThrow('press expects a key, such as "E" or "Shift+E"')
	end)

	test("a click over Roblox's own interface says why it cannot be clicked", function()
		local player, _, client = joined()
		local problem = "SendMouseButton: cannot send input over CoreGUI"
		client:stub("UserInputService", "CreateVirtualInput", function()
			return {
				SendMousePosition = function() end,
				SendMouseButton = function()
					error(problem, 0)
				end,
			}
		end)
		expect(function()
			player:mouseClick(Vector2.new(4, 2))
		end).toThrow("client 1: a Roblox interface (the top bar, chat or a menu) is over this point (4, 2)")
		problem = "the window lost focus"
		expect(function()
			player:mouseClick(Vector2.new(4, 2))
		end).toThrow("client 1: the window lost focus")
	end)

	test("outside a Studio test session there is no VirtualInput to drive", function()
		local player, _, client = joined()
		client:stub("UserInputService", "CreateVirtualInput", function()
			return nil
		end)
		expect(function()
			player:press("E")
		end).toThrow("VirtualInput is unavailable: Playthrough drives input only in a Studio test session")
	end)

	test("snapshot is the outline of what the player sees", function()
		local player, _, client = joined()
		local ui = session.builder(client)
		ui("ScreenGui", { Name = "Shop" }, {
			ui("TextLabel", { Name = "Coins", Text = "Coins: 5" }),
			ui("TextButton", { Name = "Buy", Text = "Buy" }),
		}).Parent =
			client.player.PlayerGui
		expect(player:snapshot()).toBe('- ScreenGui Shop\n  - TextLabel "Coins: 5" #Coins\n  - TextButton "Buy" #Buy')
		-- what toMatchScreenSnapshot compares with the saved file: the element's own outline
		local shot = player:getByName("Buy"):_screenSnapshot(nil, 1)
		expect(shot.pass).toBe(true)
		expect(shot.value).toContain('TextButton "Buy" #Buy')
	end)

	test("call runs a client function on that client and returns all it returned", function()
		local name = "where"
		local player = joined(function(client: any, folder: any)
			local module = client.Instance.new("ModuleScript")
			module.Name = "Spec"
			module.Parent = folder.Root
			local runtime = client:require(`{session.RUNTIME}/init.luau`)
			client:mock(module, {
				where = runtime.clientFunction(name, function(a: number, b: number)
					return client.player.Name, a + b, nil
				end),
			})
		end)
		local clientFunction = { kind = "PlaythroughClientFunction", name = name } :: any
		local results = table.pack(player:call(clientFunction, 2, 3))
		expect(results.n).toBe(3)
		expect(results[1]).toBe(player.player.Name)
		expect(results[2]).toBe(5)
		expect(function()
			player:call({ kind = "PlaythroughClientFunction", name = "missing" } :: any)
		end).toThrow('no client function "missing" in Spec')
		expect(function()
			player:call(function() end :: any)
		end).toThrow("call expects a Playthrough.clientFunction")
	end)

	test("fireServer and invokeServer reach the server's remotes as that player", function()
		local player, server, client = joined()
		local event, fn = remotes(server)
		remotes(client)
		local heard = {}
		event.OnServerEvent:Connect(function(from: any, item: string, count: number)
			table.insert(heard, { from.UserId, item, count })
		end)
		fn.OnServerInvoke = function(_: any, item: string)
			return #item, "coins"
		end
		player:fireServer("Buy", "sword", 2)
		server:advance(0.1)
		expect(heard).toEqual({ { player.player.UserId, "sword", 2 } })
		local answer = table.pack(player:invokeServer("ReplicatedStorage.Remotes.Price", "sword"))
		expect({ answer.n, answer[1], answer[2] } :: { any }).toEqual({ 2, 5, "coins" } :: { any })
		expect(function()
			player:fireServer("Missing")
		end).toThrow('no RemoteEvent named "Missing"')
	end)

	test("remoteEvents are what the server sent this client since the test started", function()
		local player, server, client = joined()
		local event = remotes(server)
		remotes(client)
		server:advance(1.5) -- a remote added after the session started is listened to a second later
		local s = player._session
		s._testStarted = server.game.Workspace:GetServerTimeNow()
		event:FireClient(player.player, "sale", 10)
		server:advance(0.1)
		local events = player:remoteEvents("Buy")
		expect(#events).toBe(1)
		expect(events[1].path).toBe("ReplicatedStorage.Remotes.Buy")
		expect(events[1].args).toEqual({ "sale", 10 } :: { any })
		expect(events[1].at).toBeGreaterThanOrEqual(0)
		expect(player:remoteEvents("Other")).toEqual({})
	end)

	test("a spec that does not record remotes says so when asked for them", function()
		local player = joined(function(_: any, folder: any)
			folder:SetAttribute("RecordRemotes", false)
		end)
		expect(function()
			player:remoteEvents()
		end).toThrow("remote events are not recorded in this spec (recordRemotes = false)")
	end)

	test("a client starts once its game has loaded, and passes over messages that are not commands", function()
		local player, server = joined(function(stage: any)
			stage:stub("DataModel", "IsLoaded", function()
				return false
			end)
			local frames = 0
			local loading
			loading = stage.game:GetService("RunService").Heartbeat:Connect(function()
				frames += 1
				if frames == 3 then
					loading:Disconnect()
					stage:fire(stage.game, "Loaded")
				end
			end)
		end)
		local channel = server.game:GetService("ReplicatedStorage").Playthrough.Channel
		channel:FireClient(player.player, "hello")
		channel:FireClient(player.player, { kind = "log" })
		expect(player:snapshot()).toBe("(nothing on screen)")
	end)

	test("leave disconnects the player, unless Studio says it cannot leave yet", function()
		local player, server, client = joined()
		local can = false
		client:stub("StudioTestService", "CanLeaveTest", function()
			return can
		end)
		client:stub("StudioTestService", "LeaveTest", function()
			-- the server sees the player go half a second later, as over a network
			local frames = 0
			local going
			going = server.game:GetService("RunService").Heartbeat:Connect(function()
				frames += 1
				if frames == 30 then
					going:Disconnect()
					server:leave(player.player)
				end
			end)
		end)
		expect(function()
			player:leave()
		end).toThrow("this client cannot leave the test right now")
		can = true
		player:leave()
		expect(player.player.Parent).toBeNil()
		expect(function()
			player:press("E")
		end).toThrow(`client 1 ({player.player.Name}) has left the test`)
	end)

	test("locators start from the whole screen; waits, assertions and reads are the client's", function()
		local player, _, client = joined()
		local ui = session.builder(client)
		local buy = ui("TextButton", { Name = "Buy", Text = "Buy", AbsolutePosition = Vector2.new(0, 100) })
		buy:SetAttribute("TestId", "shop.buy")
		ui("ScreenGui", { Name = "Shop" }, { buy, ui("TextLabel", { Name = "Title", Text = "Shop" }) }).Parent =
			client.player.PlayerGui
		client:stub("Instance", "QueryDescendants", function()
			return { buy }
		end)
		expect(player:locator("TextButton#Buy"):count()).toBe(1)
		expect(player:getByTestId("shop.buy"):textContent()).toBe("Buy")
		expect(player:getByRole("text", { name = "shop" }):isVisible()).toBe(true)
		expect(player:getByName("Buy"):getAttribute("TestId")).toBe("shop.buy")
		player:getByName("Buy"):waitFor({ state = "attached" })
		expect(player:getByName("Buy")).toHaveText("Buy")
		expect(function()
			expect(player:getByName("Buy")).toHaveText("Sell", { timeout = 0.1 })
		end).toThrow('client 1: expect(getByName("Buy")).toHaveText("Sell"): got "Buy" after 0.1s')
	end)

	test("every action and read on a locator reaches the client's screen", function()
		local player, _, client, sent = joined()
		local ui = session.builder(client)
		local buy = ui("TextButton", { Name = "Buy", Text = "Buy", AbsolutePosition = Vector2.new(0, 100) })
		local sell = ui("TextButton", { Name = "Sell", Text = "Sell", AbsolutePosition = Vector2.new(0, 200) })
		local name = ui("TextBox", { Name = "Name", Text = "", AbsolutePosition = Vector2.new(0, 300) })
		ui("ScreenGui", { Name = "Shop" }, { buy, sell, name }).Parent = client.player.PlayerGui
		local buttons = player:getByRole("button")
		expect(buttons:allTextContents()).toEqual({ "Buy", "Sell" })
		expect(buttons:first():textContent()).toBe("Buy")
		expect(buttons:last():textContent()).toBe("Sell")
		expect(#buttons:all()).toBe(2)
		expect(buttons:all()[2]:textContent()).toBe("Sell")
		expect(buttons:filter({ hasText = "sell" }):count()).toBe(1)
		expect(buttons:nth(1):isEnabled()).toBe(true)
		expect(buttons:nth(1):getProperty("Text")).toBe("Buy")
		expect(buttons:nth(2):boundingBox()).toEqual({ x = 0, y = 200, width = 200, height = 50 })
		expect(function()
			buttons:nth(0)
		end).toThrow("nth(index) takes a whole number")

		buttons:first():dblclick()
		buttons:first():rightClick()
		buttons:first():hover()
		buttons:first():wheel(-1)
		expect(calls(sent, "SendMouseButton")).toEqual({
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton1, true, 0",
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton1, false, 0",
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton1, true, 1",
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton1, false, 1",
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton2, true, 0",
			"SendMouseButton 100, 183, Enum.UserInputType.MouseButton2, false, 0",
		})
		expect(calls(sent, "SendPointerAction")).toEqual({ "SendPointerAction 100, 183, Wheel -1" })
		client:stub(name, "IsFocused", function()
			return true
		end)
		client:stub(name, "CaptureFocus", function() end)
		local box = player:getByRole("textbox")
		box:fill("Ada")
		box:clear()
		box:type("Bo")
		box:press("Return")
		box:focus()
		box:scrollIntoView()
		expect(calls(sent, "SendTextInput")).toEqual({ "SendTextInput Ada", "SendTextInput Bo" })
		expect(calls(sent, "SendKey")).toEqual({
			"SendKey true, Enum.KeyCode.Return, false",
			"SendKey false, Enum.KeyCode.Return, false",
		})
		expect(function()
			expect(player:locator("Frame"):nth(-1):filter({ visible = true })).toBeVisible({ timeout = 0.1 })
		end).toThrow('locator("Frame") >> nth(-1) >> filter(...)')
	end)

	test("a failed assertion comes with the screen, a refused command with its snapshot", function()
		local player = joined()
		local ok, failure = pcall(function()
			expect(player:getByName("Buy")).toBeVisible({ timeout = 0.1 })
		end)
		expect(ok).toBe(false)
		expect(failure.message).toContain("got no element matches")
		expect(failure.snapshot).toBe("(nothing on screen)")
		ok, failure = pcall(function()
			player:getByName("Buy"):click({ timeout = 0.1 })
		end)
		expect(ok).toBe(false)
		expect(failure.message).toContain('click getByName("Buy"): waited 0.1s; no element matches')
		expect(failure.snapshot).toBe("(nothing on screen)")
	end)

	test("moveTo, triggerPrompt and clickPart are carried out on the client, on its copy of the part", function()
		local player, server, client, sent = joined()
		local character = client:spawn(client.player)
		local root = character.HumanoidRootPart
		client:stub("Model", "GetPivot", function()
			return root.CFrame
		end)
		client:stub("Humanoid", "MoveTo", function(_: any, goal: Vector3)
			root.CFrame = CFrame.new(goal)
		end)
		client:stub("Camera", "WorldToScreenPoint", function()
			return Vector3.new(640, 331, 10), true
		end)
		client:stub("Workspace", "Raycast", function()
			return nil
		end)
		-- The kiosk as the server has it and as it replicated to the client.
		local kiosk, prompt
		for _, stage in { client, server } do
			kiosk = stage.Instance.new("Part")
			kiosk.Name = "Kiosk"
			kiosk.Position = Vector3.new(3, 0, 0)
			kiosk.Parent = stage.game.Workspace
			prompt = stage.Instance.new("ProximityPrompt", kiosk)
			if stage == client then
				local own = prompt
				client:stub(own, "InputHoldBegin", function() end)
				client:stub(own, "InputHoldEnd", function()
					client:fire(own, "Triggered", client.player)
				end)
			end
		end
		player:moveTo(Vector3.new(0, 0, 10))
		expect(root.Position).toBe(Vector3.new(0, 0, 10))
		player:moveTo(Vector3.new(3, 0, 0), { timeout = 2 })
		player:triggerPrompt(prompt)
		player:triggerPrompt(prompt, { timeout = 1 })
		player:clickPart(kiosk, { button = "right" })
		expect(sent[#sent].args[2]).toBe(Enum.UserInputType.MouseButton2)
	end)

	test("fuzzServer fires hostile arguments and fails on what they break", function()
		local server, s = session.server()
		local client = session.client(server)
		session.client(server)
		s:waitForClients(2, 10)
		s:startRecording()
		local player = s:client(1)
		local remote = remotes(server)
		local clientRemote = remotes(client)
		local logs = server.game:GetService("LogService")
		local trusting = remote.OnServerEvent:Connect(function(from: any, item: any)
			if item == nil then
				-- The engine logs an error a handler raises; this one logs it as the engine would.
				server:fire(logs, "MessageOut", "Buy: no item", Enum.MessageType.MessageError)
			elseif type(item) ~= "string" then
				from:SetAttribute("Coins", (from:GetAttribute("Coins") or 0) - 1) -- trusts the client
			end
		end)
		local ok, failure = pcall(player.fuzzServer, player, "Buy", { args = { "sword" }, settle = 0 })
		expect(ok).toBe(false)
		local message = failure.message
		expect(message).toContain("Buy trusts a modified client: ")
		expect(message).toContain("argument 1 = nil: the server logged an error: Buy: no item")
		expect(message).toContain("argument 1 = true: changed  → Coins = -1")
		expect(message).toContain("argument 1 = false: changed Coins = -1 → Coins = -2")
		expect(message).toContain(" more")
		trusting:Disconnect()
		local quiet = player:fuzzServer("Buy", { unchanged = false })
		expect(quiet.fired).toBeGreaterThan(20)
		expect(#quiet.findings).toBe(0)
		local custom = player:fuzzServer("Buy", {
			unchanged = function()
				return 1
			end,
		})
		expect(custom.skipped).toBe(0)
		local character = server:spawn(s:client(2).player)
		local copy = client.Instance.new("Model") -- player 2's character, as replication brings it to client 1
		copy.Name = character.Name
		copy.Parent = client.game.Workspace
		local got = {}
		local listening = remote.OnServerEvent:Connect(function(_: any, item: any)
			table.insert(got, item)
		end)
		player:fuzzServer("Buy", { unchanged = false, settle = 0 })
		listening:Disconnect()
		expect(table.find(got, character)).never.toBeNil()
		client:stub(clientRemote, "FireServer", function()
			error("Roblox will not carry this", 0)
		end)
		local refused = player:fuzzServer("Buy", { unchanged = false })
		expect(refused.fired).toBe(0)
		expect(refused.skipped).toBeGreaterThan(20)
		expect(function()
			player:fuzzServer("Missing")
		end).toThrow('no RemoteEvent named "Missing"')
	end)
end)
