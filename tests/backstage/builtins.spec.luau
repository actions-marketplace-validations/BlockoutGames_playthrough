--!strict
-- The stage's built-in services (packages/cli/src/unit/stage/builtins) where they go beyond the
-- contracts Studio also runs: the client's render steps, BindToClose on close, the game's
-- DataStoreService, remotes with no other side, and what each refuses.
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../packages/runtime/src")
local sourcemap = require("../../packages/cli/src/unit/sourcemap")
local Stage = require("../../packages/cli/src/unit/stage")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local GLOBALS = "fixtures/backstage/src/shared/Globals.luau"

local function fixture(options: any?): any
	local tree = assert(sourcemap.tree("fixtures/backstage/default.project.json", "rojo"))
	return Stage.new({ runtime = "packages/runtime/src", tree = tree }, options, Mock)
end

return Playthrough.spec(function()
	describe("RunService", function()
		test("runs bound render steps by priority before PreRender each frame, until unbound", function()
			local stage = fixture({ side = "client" })
			local run = stage.game:GetService("RunService")
			local order = {}
			run:BindToRenderStep("late", 200, function()
				table.insert(order, "late")
			end)
			run:BindToRenderStep("early", 100, function()
				table.insert(order, "early")
			end)
			run.PreRender:Connect(function()
				table.insert(order, "PreRender")
			end)
			stage:advance(1 / 60)
			expect(order).toEqual({ "early", "late", "PreRender" })
			run:UnbindFromRenderStep("late")
			table.clear(order)
			stage:advance(1 / 60)
			expect(order).toEqual({ "early", "PreRender" })
		end)

		test("is a live game, not Studio, and binds render steps on the client only", function()
			local run = fixture().game:GetService("RunService")
			expect(run:IsStudio()).toBe(false)
			expect(run:IsRunMode()).toBe(false)
			expect(run:IsEdit()).toBe(false)
			expect(function()
				run:BindToRenderStep("step", 1, function() end)
			end).toThrow("BindToRenderStep can only be used on the client")
		end)
	end)

	describe("the game", function()
		test("is an unpublished place in Studio until the spec says otherwise", function()
			local stage = fixture()
			local game = stage.game
			expect({ game.PlaceId, game.GameId, game.CreatorId, game.PlaceVersion, game.PrivateServerOwnerId }).toEqual({
				0,
				0,
				0,
				0,
				0,
			})
			expect(game.PrivateServerId).toBe("")
			stage:set(game, "PlaceId", 1818)
			stage:set(game, "JobId", "job")
			expect(game.PlaceId).toBe(1818)
			expect(game.JobId).toBe("job")
			expect(fixture().game.PlaceId).toBe(0)
		end)
	end)

	describe("BindToClose", function()
		test("close moves the clock until a yielding function returns, at most 30 seconds", function()
			local stage = fixture()
			local globals = stage:require(GLOBALS)
			local saved
			stage.game:BindToClose(function()
				globals.task.wait(5)
				saved = globals.os.clock()
			end)
			stage.game:BindToClose(function()
				globals.task.wait(60)
			end)
			local started = globals.os.clock()
			stage:close()
			expect(saved - started).toBeCloseTo(5, 1)
			expect(globals.os.clock() - started).toBeCloseTo(30, 1)
		end)

		test("an error in a function close runs fails close, and the client cannot bind one", function()
			local stage = fixture()
			stage.game:BindToClose(function()
				error("save failed", 0)
			end)
			expect(function()
				stage:close()
			end).toThrow("save failed")
			expect(function()
				fixture({ side = "client" }).game:BindToClose(function() end)
			end).toThrow("BindToClose can only be called on the server")
		end)
	end)

	test("the game's DataStoreService gives ordered stores, budgets and the list of stores", function()
		local service = fixture().game:GetService("DataStoreService")
		service:GetDataStore("Saves"):SetAsync("1", 1)
		local board = service:GetOrderedDataStore("Board")
		board:SetAsync("ada", 5)
		expect(board:GetSortedAsync(false, 10):GetCurrentPage()).toEqual({ { key = "ada", value = 5 } })
		expect(service:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.GetAsync)).toBeGreaterThan(0)
		local names = {}
		for _, info in service:ListDataStoresAsync():GetCurrentPage() do
			table.insert(names, info.DataStoreName)
		end
		expect(names).toEqual({ "Board", "Saves" })
	end)

	describe("remotes", function()
		test("firing to a player with no client stage does nothing", function()
			local stage = fixture()
			local remote = stage.Instance.new("RemoteEvent", stage.game:GetService("ReplicatedStorage"))
			expect(function()
				remote:FireClient(stage:join(), "hello")
				stage:advance(0)
			end).never.toThrow()
		end)

		test("invoking with no one to answer errors with what is missing", function()
			local client = fixture({ side = "client" })
			expect(function()
				client.Instance.new("RemoteFunction"):InvokeServer()
			end).toThrow("InvokeServer has no server stage")
			local host = fixture()
			local joined = fixture({ side = "client", server = host })
			host.Instance.new("RemoteFunction", host.game:GetService("ReplicatedStorage")).Name = "Ask"
			local ask = joined.Instance.new("RemoteFunction")
			ask.Name = "Ask"
			ask.Parent = joined.game:GetService("ReplicatedStorage")
			expect(function()
				ask:InvokeServer()
			end).toThrow("ReplicatedStorage.Ask has no OnServerInvoke")
			expect(function()
				host.Instance.new("BindableFunction"):Invoke()
			end).toThrow("BindableFunction has no OnInvoke")
		end)
	end)

	describe("players", function()
		test("a leave of a player already gone does nothing, nor a spawn with no PlayerGui", function()
			local stage = fixture()
			local player = stage:join()
			stage:leave(player)
			stage:leave(player)
			expect(player.Parent).toBeNil()
			local other = stage:join()
			other:FindFirstChildOfClass("PlayerGui"):Destroy()
			expect(stage:spawn(other).Parent).toBe(stage.game:GetService("Workspace"))
		end)

		test("LoadCharacter is the server's", function()
			local client = fixture({ side = "client" })
			expect(function()
				client.player:LoadCharacter()
			end).toThrow("LoadCharacter can only be called by the backend server")
		end)
	end)

	describe("tweens", function()
		test("Play on a playing tween goes on from where it is", function()
			local stage = fixture()
			local part = stage.Instance.new("Part")
			local tween = stage.game:GetService("TweenService"):Create(part, TweenInfo.new(1), { Transparency = 1 })
			tween:Play()
			stage:advance(0.5)
			tween:Play()
			stage:advance(0.5)
			expect(part.Transparency).toBe(1)
		end)

		test("moves every value that moves, and sets the rest at the end", function()
			local stage = fixture()
			local part = stage.Instance.new("Part")
			local frame = stage.Instance.new("Frame")
			local tweens = stage.game:GetService("TweenService")
			local linear = TweenInfo.new(1, Enum.EasingStyle.Linear)
			tweens
				:Create(
					part,
					linear,
					{ Position = Vector3.new(10, 0, 0), Color = Color3.new(1, 1, 1), Anchored = true }
				)
				:Play()
			tweens:Create(frame, linear, { Size = UDim2.new(1, 100, 1, 100), ZIndex = 5 }):Play()
			local padding = stage.Instance.new("UIPadding")
			tweens:Create(padding, linear, { PaddingLeft = UDim.new(1, 10) }):Play()
			stage:advance(0.25)
			expect(part.Position.X).toBeCloseTo(2.5)
			expect(part.Anchored).toBe(false)
			expect(frame.Size).toEqual(UDim2.new(0.25, 25, 0.25, 25))
			expect(padding.PaddingLeft.Scale).toBeCloseTo(0.25)
			stage:advance(1)
			expect(part.Position).toEqual(Vector3.new(10, 0, 0))
			expect(part.Anchored).toBe(true)
			expect(frame.ZIndex).toBe(5)
		end)

		test("waits out its delay before each repeat, reverses, and plays for ever at RepeatCount -1", function()
			local stage = fixture()
			local part = stage.Instance.new("Part")
			local tweens = stage.game:GetService("TweenService")
			local info = TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 1, true, 0.5)
			local tween = tweens:Create(part, info, { Transparency = 1 })
			tween:Play()
			stage:advance(0.25)
			expect(part.Transparency).toBe(0)
			stage:advance(0.75) -- 1.0: half way there
			expect(part.Transparency).toBeCloseTo(0.5)
			stage:advance(1) -- 2.0: half way back
			expect(part.Transparency).toBeCloseTo(0.5)
			stage:advance(1.5) -- 3.5: the repeat, half way there
			expect(part.Transparency).toBeCloseTo(0.5)
			stage:advance(1.5)
			expect(part.Transparency).toBe(0)
			expect(tween.PlaybackState).toBe(Enum.PlaybackState.Completed)
			local forever = tweens:Create(
				part,
				TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1),
				{ Transparency = 1 }
			)
			forever:Play()
			stage:advance(10.5)
			expect(part.Transparency).toBeCloseTo(0.5)
			expect(forever.PlaybackState).toBe(Enum.PlaybackState.Playing)
			forever:Cancel()
			local instant = tweens:Create(part, TweenInfo.new(0), { Transparency = 1 })
			instant:Play()
			stage:advance(1 / 60)
			expect(part.Transparency).toBe(1)
			-- An instant tween repeated for ever never gets anywhere.
			local stuck = tweens:Create(
				part,
				TweenInfo.new(0, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1),
				{ Transparency = 0 }
			)
			stuck:Play()
			stage:advance(1)
			expect(part.Transparency).toBe(1)
		end)

		test("GetValue clamps alpha, and Bounce lands in its last bounce near the start", function()
			local tweens = fixture().game:GetService("TweenService")
			expect(tweens:GetValue(0.05, Enum.EasingStyle.Bounce, Enum.EasingDirection.In)).toBeCloseTo(0.015469, 5)
			expect(tweens:GetValue(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)).toBe(1)
			expect(tweens:GetValue(-1, Enum.EasingStyle.Elastic, Enum.EasingDirection.In)).toBe(0)
		end)
	end)

	describe("memory and messages", function()
		test("are the server's, and refuse a topic that is not a name", function()
			local client = fixture({ side = "client" })
			expect(function()
				client.game:GetService("MemoryStoreService"):GetHashMap("Cache")
			end).toThrow("MemoryStoreService can't be used from the client")
			expect(function()
				fixture().game:GetService("MessagingService"):PublishAsync("", 1)
			end).toThrow("MessagingService:PublishAsync: the topic is a non-empty string")
		end)

		test("a hash map forgets a removed key, and a sorted map's key bound excludes by key", function()
			local memory = fixture().game:GetService("MemoryStoreService")
			local map = memory:GetHashMap("Cache")
			map:SetAsync("k", 1, 60)
			map:RemoveAsync("k")
			expect(map:GetAsync("k")).toBeNil()
			local board = memory:GetSortedMap("Board")
			board:SetAsync("a", "A", 60)
			board:SetAsync("b", "B", 60)
			board:SetAsync("c", "C", 60)
			local items = board:GetRangeAsync(Enum.SortDirection.Ascending, 10, { key = "a" }, { key = "c" })
			expect(#items).toBe(1)
			expect(items[1].key).toBe("b")
		end)

		test("a queue drops an item once it expires", function()
			local stage = fixture()
			local queue = stage.game:GetService("MemoryStoreService"):GetQueue("Lobby")
			queue:AddAsync("short", 1)
			queue:AddAsync("long", 60)
			stage:advance(2)
			expect((queue:ReadAsync(5))).toEqual({ "long" })
		end)
	end)

	describe("TextBox focus", function()
		test("one TextBox at a time has focus; capturing another releases the first", function()
			local stage = fixture({ side = "client" })
			local input = stage.game:GetService("UserInputService")
			local name, email = stage.Instance.new("TextBox"), stage.Instance.new("TextBox")
			name.Name, email.Name = "Name", "Email"
			local heard = {}
			for _, box in { name, email } do
				box.Focused:Connect(function()
					table.insert(heard, `{box.Name} focused`)
				end)
				box.FocusLost:Connect(function(enterPressed: boolean, cause: any)
					table.insert(heard, `{box.Name} lost {enterPressed} {cause}`)
				end)
			end
			input.TextBoxFocused:Connect(function(box: any)
				table.insert(heard, `input focused {box.Name}`)
			end)
			input.TextBoxFocusReleased:Connect(function(box: any)
				table.insert(heard, `input released {box.Name}`)
			end)
			expect(input:GetFocusedTextBox()).toBeNil()

			name:CaptureFocus()
			name:CaptureFocus() -- already focused: nothing
			expect(name:IsFocused()).toBe(true)
			expect(input:GetFocusedTextBox()).toBe(name)
			email:CaptureFocus()
			expect(name:IsFocused()).toBe(false)
			expect(input:GetFocusedTextBox()).toBe(email)
			name:ReleaseFocus(true) -- not focused: nothing
			email:ReleaseFocus(true)
			expect(email:IsFocused()).toBe(false)
			expect(input:GetFocusedTextBox()).toBeNil()
			expect(heard).toEqual({
				"Name focused",
				"input focused Name",
				"Name lost false nil",
				"input released Name",
				"Email focused",
				"input focused Email",
				"Email lost true nil",
				"input released Email",
			})
		end)
	end)

	describe("ScriptContext.Error", function()
		local FAULTY = "fixtures/backstage/src/server/Faulty.luau"

		test("fires for an error in a stage thread with Roblox's message, trace and script", function()
			local stage = fixture()
			local heard = {}
			stage.game:GetService("ScriptContext").Error:Connect(function(message: string, trace: string, script: any)
				table.insert(heard, { message, trace, script })
			end)
			stage:require(FAULTY).later("out of stock")
			expect(function()
				stage:advance(0)
			end).toThrow("out of stock") -- the test still fails, unless it expects the error
			local module = stage.game:GetService("ServerScriptService").Server.Faulty
			expect(heard).toEqual({
				{
					"ServerScriptService.Server.Faulty:8: out of stock",
					"ServerScriptService.Server.Faulty, line 8\n",
					module,
				},
			})
		end)

		test("leaves a message with no script as it is, and an Error handler's own error fires it no more", function()
			local stage = fixture()
			local heard = {}
			stage.game:GetService("ScriptContext").Error:Connect(function(message: string, trace: string, script: any)
				table.insert(heard, { message, trace, script == nil } :: { any })
				error("the reporter broke")
			end)
			stage:require(FAULTY).later({ code = 1 })
			expect(function()
				stage:advance(0)
			end).toThrow("Faulty.luau:8") -- the first error the advance met: the module's
			expect(#heard).toBe(1)
			stage.task.defer(function()
				error("from the spec", 0)
			end)
			expect(function()
				stage:advance(0)
			end).toThrow("from the spec")
			expect(#heard).toBe(2)
			expect(heard[1][2]).toBe("ServerScriptService.Server.Faulty, line 8\n")
			expect(heard[2]).toEqual({ "from the spec", "", true } :: { any })
		end)

		test("fires on the stage whose thread failed, not the others on its cloud", function()
			local cloud = Stage.cloud()
			local first, second = fixture({ cloud = cloud }), fixture({ cloud = cloud })
			local heard = {}
			for index, stage in { first, second } do
				stage.game:GetService("ScriptContext").Error:Connect(function()
					table.insert(heard, index)
				end)
			end
			second:require(FAULTY).later("second's")
			expect(function()
				first:advance(0)
			end).toThrow("second's")
			expect(heard).toEqual({ 2 })
		end)
	end)
end)
