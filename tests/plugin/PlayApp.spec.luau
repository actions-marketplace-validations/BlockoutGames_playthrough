--!strict
-- The Playthrough plugin in a play session's client, in a client stage with the `plugin` global:
-- the Recorder window turning what a player does into a spec, and its picker.
local Playthrough = require("../../packages/runtime/src")
local test, expect = Playthrough.test, Playthrough.expect

local INIT = "packages/plugin/src/init.server.luau"

-- The plugin loaded in a play client, its window open: the stage, the window, helpers to click a
-- button by its text and read the status line, and the recording so far.
local function play(): (any, any, (string) -> (), () -> string, () -> string)
	local stage = Playthrough.backstage({ side = "client", plugin = true })
	stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(360, 120))
	stage:require(INIT)
	local widget = stage.plugin:FindFirstChildOfClass("DockWidgetPluginGui")
	stage:fire(stage.plugin:FindFirstChildOfClass("PluginToolbar"):FindFirstChild("Recorder"), "Click")
	local function click(text: string)
		for _, descendant in widget:GetDescendants() do
			if descendant:IsA("TextButton") and descendant.Text == text then
				stage:fire(descendant, "Activated")
				return
			end
		end
		error(`no button {text}`)
	end
	local function status(): string
		return widget.PlaythroughRecorder.Top:FindFirstChildOfClass("TextLabel").Text
	end
	local function recording(): string
		return stage.plugin:GetSetting("PlaythroughRecording") or ""
	end
	return stage, widget, click, status, recording
end

-- A ScreenGui in the player's PlayerGui with `children`.
local function screen(stage: any, children: { any }): any
	local gui = stage.Instance.new("ScreenGui")
	gui.Name = "Shop"
	for _, child in children do
		child.Parent = gui
	end
	gui.Parent = stage.player.PlayerGui
	return gui
end

local function make(stage: any, className: string, props: { [string]: any }): any
	local instance = stage.Instance.new(className)
	for key, value in props do
		instance[key] = value
	end
	return instance
end

return Playthrough.spec(function()
	test("a play session a Playthrough run started gets no recorder", function()
		local stage = Playthrough.backstage({ side = "client", plugin = true })
		local harness = stage.Instance.new("Folder")
		harness:SetAttribute("PlaythroughHarness", true)
		harness.Parent = stage.game:GetService("ReplicatedStorage")
		stage:require(INIT)
		expect(stage.plugin:FindFirstChildOfClass("PluginToolbar")).toBeNil()
	end)

	test("Record turns clicks, typing, prompts and parts clicked into a spec", function()
		local stage, widget, click, status = play()
		expect(widget.Title).toBe("Playthrough Recorder")
		local buy = make(stage, "TextButton", { Name = "Buy", Text = "Buy" })
		screen(stage, { buy })
		click("Record")
		expect(status()).toBe("Recording: play as a player would.")
		stage:fire(buy, "Activated")
		-- What appears while recording is watched too.
		local name = make(stage, "TextBox", { Name = "Name", Text = "" })
		name.Parent = buy.Parent
		stage:fire(name, "Focused")
		name.Text = "Ada"
		stage:fire(name, "FocusLost", true)
		local kiosk = make(stage, "Part", { Name = "Kiosk" })
		local prompt = make(stage, "ProximityPrompt", { Name = "Prompt" })
		prompt.Parent = kiosk
		local detector = make(stage, "ClickDetector", {})
		detector.Parent = kiosk
		kiosk.Parent = stage.game.Workspace
		stage:advance(0)
		stage:fire(prompt, "Triggered", stage.player)
		stage:fire(detector, "MouseClick", stage.player)
		local source = stage.plugin:GetSetting("PlaythroughRecording")
		expect(source).toContain('player:getByRole("button", { name = "Buy" }):click()')
		expect(source).toContain('player:getByRole("textbox"):fill("Ada", { submit = true })')
		expect(source).toContain("player:triggerPrompt(")
		expect(source).toContain("player:clickPart(")

		click("Stop")
		expect(status()).toBe("Stopped. Stop the game to see the recording in the Playthrough panel too.")
		stage:fire(buy, "Activated")
		expect(stage.plugin:GetSetting("PlaythroughRecording")).toBe(source)
		click("Clear")
		expect(status()).toBe("Cleared the recording.")
		expect(stage.plugin:GetSetting("PlaythroughRecording")).never.toContain("click()")
	end)

	test("Check text adds an assertion for the element clicked; Pick shows its locators", function()
		local stage, widget, click, status = play()
		local coins = make(stage, "TextLabel", { Name = "Coins", Text = "Coins: 5" })
		coins:SetAttribute("TestId", "coins")
		screen(stage, { coins })
		stage:stub("UserInputService", "GetMouseLocation", function()
			return Vector2.new(10, 68)
		end)
		stage:stub("GuiService", "GetGuiInset", function()
			return Vector2.new(0, 58), Vector2.zero
		end)
		local under = { coins }
		stage:stub("PlayerGui", "GetGuiObjectsAtPosition", function()
			return under
		end)
		local function press()
			stage:fire(stage.game:GetService("UserInputService"), "InputBegan", {
				UserInputType = Enum.UserInputType.MouseButton1,
			}, false)
		end
		press() -- not picking: a click is the game's
		expect(status()).toBe("Press Record, then play: clicks, typing, prompts and parts clicked become a spec.")
		click("Check text")
		expect(status()).toBe("Click the element whose text the test should check.")
		press()
		expect(status()).toBe('Added a check that it shows "Coins: 5".')
		expect(stage.plugin:GetSetting("PlaythroughRecording")).toContain(
			'expect(player:getByTestId("coins")).toHaveText("Coins: 5")'
		)
		click("Pick")
		expect(status()).toBe("Click an element in the game to pick it.")
		press()
		expect(status()).toBe("Picked Players.Player1.PlayerGui.Shop.Coins: its locators are on the Picker tab.")
		under = {}
		click("Pick")
		press()
		expect(status()).toBe("Nothing of the game's GUI is under the pointer there.")
		expect(widget:FindFirstChild("Picker", true).Visible).toBe(false)
		click("Picker")
		expect(widget:FindFirstChild("Picker", true).Visible).toBe(true)
		click("Recording")
		expect(widget:FindFirstChild("Recording", true).Visible).toBe(true)
		stage.player.PlayerGui:Destroy()
		click("Pick")
		press()
		expect(status()).toBe("Nothing of the game's GUI is under the pointer there.")
	end)

	test("where the player stood comes with a click on a part, and a model's part is the one clicked", function()
		local stage, _, click = play()
		local character = stage:spawn(stage.player)
		stage:stub(character, "GetPivot", function()
			return CFrame.new(24, 3, -18.6)
		end)
		local stall = make(stage, "Model", { Name = "Stall" })
		local counter = make(stage, "Part", { Name = "Counter" })
		counter.Parent = stall
		make(stage, "ClickDetector", {}).Parent = stall
		stall.Parent = stage.game.Workspace
		local buy = make(stage, "TextButton", { Name = "Buy", Text = "Buy" })
		local name = make(stage, "TextBox", { Name = "Name", Text = "Ada" })
		screen(stage, { buy, name })
		stage:advance(0)
		click("Record")
		stage:fire(stall.ClickDetector, "MouseClick", stage.player)
		-- A press then its click records once; a right click is not a press.
		stage:fire(buy, "InputBegan", { UserInputType = Enum.UserInputType.MouseButton2 })
		stage:fire(buy, "InputBegan", { UserInputType = Enum.UserInputType.MouseButton1 })
		stage:fire(buy, "Activated")
		-- a box focused and left as it was is no fill; a detector on no part is no click
		stage:fire(name, "Focused")
		stage:fire(name, "FocusLost", false)
		local loose = make(stage, "Folder", { Name = "Loose" })
		local detector = make(stage, "ClickDetector", {})
		detector.Parent = loose
		loose.Parent = stage.game.Workspace
		stage:advance(0)
		stage:fire(detector, "MouseClick", stage.player)
		local source = stage.plugin:GetSetting("PlaythroughRecording")
		expect(source).never.toContain("fill(")
		expect(select(2, string.gsub(source, "clickPart", ""))).toBe(1)
		expect(source).toContain("player:moveTo(Vector3.new(24, 3, -18.6))")
		expect(source).toContain("player:clickPart(stallCounter)")
		expect(select(2, string.gsub(source, ":click%(%)", ""))).toBe(1)
	end)

	test("selecting a GUI element in the Explorer picks it, and unloading stops the recording", function()
		local stage, widget, click, status = play()
		local frame = make(stage, "Frame", { Name = "Panel" })
		screen(stage, { frame })
		local selected = { frame }
		stage:stub("Selection", "Get", function()
			return selected
		end)
		stage:fire(stage.game:GetService("Selection"), "SelectionChanged")
		expect(status()).toBe("Picked Players.Player1.PlayerGui.Shop.Panel: its locators are on the Picker tab.")
		stage:stub("UserInputService", "GetMouseLocation", function()
			return Vector2.new(10, 68)
		end)
		stage:stub("GuiService", "GetGuiInset", function()
			return Vector2.new(0, 58), Vector2.zero
		end)
		-- A GUI element not in the player's PlayerGui has no locator.
		local loose = make(stage, "Frame", { Name = "Loose" })
		loose.Parent = stage.game:GetService("ReplicatedStorage")
		stage:stub("PlayerGui", "GetGuiObjectsAtPosition", function()
			return { loose }
		end)
		click("Check text")
		stage:fire(stage.game:GetService("UserInputService"), "InputBegan", {
			UserInputType = Enum.UserInputType.MouseButton1,
		}, false)
		expect(status()).toBe(
			"Locators search the player's PlayerGui: pick an element under StarterGui, or under PlayerGui while playing."
		)
		click("Record")
		stage:fire(stage.plugin, "Unloading")
		expect(#widget:GetChildren()).toBe(0)
	end)
end)
