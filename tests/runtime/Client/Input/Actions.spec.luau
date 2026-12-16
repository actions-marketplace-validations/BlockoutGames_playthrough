--!strict
-- Actions on one element in a client stage: each waits for its element as Playwright's do and
-- says what it was still waiting for; what it sends goes to the stubbed VirtualInput.
local Playthrough = require("../../../../packages/runtime/src")
local session = require("../../session")
local test, expect = Playthrough.test, Playthrough.expect

local BUY = { { kind = "name", name = "Buy" } }
local BOX = { { kind = "name", name = "Box" } }

-- What VirtualInput was sent, as "Method arg arg".
local function log(sent: { session.Sent }): { string }
	local out = {}
	for _, call in sent do
		local args = {}
		for _, value in call.args do
			table.insert(args, tostring(value))
		end
		table.insert(out, `{call.method} {table.concat(args, " ")}`)
	end
	return out
end

-- A screen with a Buy button at (100, 200), 200x50, in a ScreenGui Shop.
local function shop(): (any, any, any, { session.Sent }, any)
	local stage, ui, sent = session.screen()
	local buy = ui("TextButton", { Name = "Buy", Text = "Buy", AbsolutePosition = Vector2.new(100, 200) })
	ui("ScreenGui", { Name = "Shop" }, { buy }).Parent = stage.player.PlayerGui
	return stage, ui, stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`), sent, buy
end

return Playthrough.spec(function()
	test("click waits a frame for the element to settle, then clicks its centre", function()
		local _, _, Actions, sent = shop()
		Actions.run("click", BUY, { button = "right", offset = Vector2.new(5, 0) }, 1)
		expect(log(sent)).toEqual({
			"SendMousePosition 205, 283",
			"SendMouseButton 205, 283 Enum.UserInputType.MouseButton2 true 0",
			"SendMouseButton 205, 283 Enum.UserInputType.MouseButton2 false 0",
		})
	end)

	test("several matches fail at once and list them", function()
		local stage, ui, Actions, _, buy = shop()
		ui("TextButton", { Name = "Buy", Text = "Buy again" }).Parent = buy.Parent
		expect(function()
			Actions.run("click", BUY, {}, 1)
		end).toThrow(
			'2 elements match getByName("Buy"); narrow it or pick one with :first(), :nth(i), :last():\n'
				.. '  1. TextButton Shop > Buy "Buy"\n  2. TextButton Shop > Buy "Buy again"'
		)
		expect(function()
			Actions.run("hover", { { kind = "name", name = "Shop" } }, {}, 1)
		end).toThrow("ScreenGui Shop is not a GuiObject")
		expect(function()
			Actions.run("drag", BUY, {}, 1)
		end).toThrow("unknown action drag")
		expect(stage.player.PlayerGui).never.toBeNil()
	end)

	test("an action that times out says what it was still waiting for", function()
		local stage, _, Actions, _, buy = shop()
		local function problem(steps: { any }?): string
			local ok, message = pcall(Actions.run, "click", steps or BUY, {}, 0.5)
			assert(not ok, "the click went through")
			return message
		end
		expect(problem({ { kind = "name", name = "Sell" } })).toBe(
			'click getByName("Sell"): waited 0.5s; no element matches'
		)
		buy.Visible = false
		expect(problem()).toBe('click getByName("Buy"): waited 0.5s; TextButton Shop > Buy "Buy" has Visible = false')
		buy.Visible = true
		buy:SetAttribute("Disabled", true)
		expect(problem()).toBe('click getByName("Buy"): waited 0.5s; TextButton Shop > Buy "Buy" is disabled')
		buy:SetAttribute("Disabled", nil)
		local cover = stage.Instance.new("TextButton")
		stage:set(cover, "AbsolutePosition", Vector2.new(0, 0))
		stage:set(cover, "AbsoluteSize", Vector2.new(1280, 662))
		cover.Name = "Cover"
		cover.Text = ""
		cover.Parent = buy.Parent
		expect(problem()).toBe(
			'click getByName("Buy"): waited 0.5s; TextButton Shop > Buy "Buy" is covered by TextButton Shop > Cover'
		)
		cover:Destroy()
		local x = 100
		stage.game:GetService("RunService").Heartbeat:Connect(function()
			x += 10
			stage:set(buy, "AbsolutePosition", Vector2.new(x, 200))
		end)
		expect(problem()).toBe('click getByName("Buy"): waited 0.5s; TextButton Shop > Buy "Buy" is still moving')
	end)

	test("an element a list clips is scrolled into view before the click", function()
		local stage, ui, sent = session.screen()
		local far = ui("TextButton", { Name = "Far", Text = "Far", AbsolutePosition = Vector2.new(0, 400) })
		local list = ui("ScrollingFrame", { AbsoluteSize = Vector2.new(200, 300) }, { far })
		ui("ScreenGui", {}, { list }).Parent = stage.player.PlayerGui
		-- The engine would lay the list out again; here the element moves as the canvas does.
		list:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			stage:set(far, "AbsolutePosition", Vector2.new(0, 400) - list.CanvasPosition)
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("click", { { kind = "name", name = "Far" } }, {}, 1)
		expect(list.CanvasPosition).toBe(Vector2.new(0, 150))
		expect(log(sent)[1]).toBe("SendMousePosition 100, 333")
	end)

	test("fill clicks a TextBox to focus it, clears its text and types, then submits", function()
		local stage, ui, sent = session.screen()
		local box = ui("TextBox", { Name = "Box", Text = "old" })
		ui("ScreenGui", {}, { box }).Parent = stage.player.PlayerGui
		stage:stub(box, "IsFocused", function()
			return #sent > 0
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("fill", BOX, { text = "new", submit = true }, 1)
		expect(log(sent)).toEqual({
			"SendMousePosition 100, 83",
			"SendMouseButton 100, 83 Enum.UserInputType.MouseButton1 true 0",
			"SendMouseButton 100, 83 Enum.UserInputType.MouseButton1 false 0",
			"SendKey true Enum.KeyCode.Backspace false",
			"SendKey false Enum.KeyCode.Backspace false",
			"SendTextInput new",
			"SendKey true Enum.KeyCode.Return false",
			"SendKey false Enum.KeyCode.Return false",
		})
		expect(box.SelectionStart).toBe(1)
		expect(box.CursorPosition).toBe(4)
	end)

	test("clearing an empty, focused TextBox sends nothing, and fill refuses what is not one", function()
		local stage, ui, sent = session.screen()
		local box = ui("TextBox", { Name = "Box", Text = "" })
		ui("ScreenGui", {}, { box, ui("TextButton", { Name = "Buy", AbsolutePosition = Vector2.new(0, 100) }) }).Parent =
			stage.player.PlayerGui
		stage:stub(box, "IsFocused", function()
			return true
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("fill", BOX, { text = "" }, 1)
		expect(sent).toEqual({})
		expect(function()
			Actions.run("fill", BUY, { text = "x" }, 1)
		end).toThrow('fill needs a TextBox; TextButton ScreenGui > Buy "Button" is not one')
	end)

	test("a TextBox that never takes focus fails the fill", function()
		local stage, ui = session.screen()
		local box = ui("TextBox", { Name = "Box", Text = "" })
		ui("ScreenGui", {}, { box }).Parent = stage.player.PlayerGui
		stage:stub(box, "IsFocused", function()
			return false
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		expect(function()
			Actions.run("fill", BOX, { text = "x" }, 1)
		end).toThrow("TextBox ScreenGui > Box did not take focus when clicked")
	end)

	test("type and press focus a TextBox first and type at its end; elsewhere they just send", function()
		local stage, ui, sent = session.screen()
		local box = ui("TextBox", { Name = "Box", Text = "ab" })
		ui("ScreenGui", {}, { box, ui("TextButton", { Name = "Buy", AbsolutePosition = Vector2.new(0, 100) }) }).Parent =
			stage.player.PlayerGui
		local clicked = false
		stage:stub(box, "IsFocused", function()
			clicked = clicked or #sent > 0
			return clicked
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("type", BOX, { text = "c" }, 1)
		expect(box.SelectionStart).toBe(-1)
		expect(box.CursorPosition).toBe(3)
		expect(log(sent)[4]).toBe("SendTextInput c")
		table.clear(sent)
		Actions.run("press", BOX, { key = "Return" }, 1)
		Actions.run("type", BUY, { text = "d" }, 1)
		Actions.run("press", BUY, { key = "E" }, 1)
		expect(log(sent)).toEqual({
			"SendKey true Enum.KeyCode.Return false",
			"SendKey false Enum.KeyCode.Return false",
			"SendTextInput d",
			"SendKey true Enum.KeyCode.E false",
			"SendKey false Enum.KeyCode.E false",
		})
	end)

	test("press clicks into a TextBox that is not focused before it sends the key", function()
		local stage, ui, sent = session.screen()
		local box = ui("TextBox", { Name = "Box" })
		ui("ScreenGui", {}, { box }).Parent = stage.player.PlayerGui
		stage:stub(box, "IsFocused", function()
			return #sent > 0
		end)
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("press", BOX, { key = "Return" }, 1)
		local done = log(sent)
		expect(done[2]).toContain("SendMouseButton")
		expect(done[#done]).toBe("SendKey false Enum.KeyCode.Return false")
	end)

	test("focus captures a TextBox and selects anything else; hover, wheel and scrollIntoView", function()
		local stage, ui, sent = session.screen()
		local box = ui("TextBox", { Name = "Box", Text = "" })
		local buy = ui("TextButton", { Name = "Buy", AbsolutePosition = Vector2.new(0, 100) })
		ui("ScreenGui", {}, { box, buy }).Parent = stage.player.PlayerGui
		local capture = stage:stub(box, "CaptureFocus")
		local Actions = stage:require(`{session.RUNTIME}/Client/Input/Actions.luau`)
		Actions.run("focus", BOX, {}, 1)
		expect(capture).toHaveBeenCalledTimes(1)
		Actions.run("focus", BUY, {}, 1)
		expect(stage.game:GetService("GuiService").SelectedObject).toBe(buy)
		Actions.run("hover", BUY, {}, 1)
		Actions.run("wheel", BUY, { delta = 2 }, 1)
		Actions.run("scrollIntoView", BUY, {}, 1)
		expect(log(sent)[1]).toBe("SendMousePosition 100, 183")
		expect(sent[2].method).toBe("SendPointerAction")
		expect(sent[2].args[2]).toEqual({ Wheel = 2 })
	end)

	test("waitFor waits for an element to be attached, detached, visible or hidden", function()
		local stage, _, Actions, _, buy = shop()
		Actions.waitFor(BUY, "attached", 1)
		Actions.waitFor(BUY, "visible", 1)
		buy.Visible = false
		Actions.waitFor(BUY, "hidden", 1)
		expect(function()
			Actions.waitFor(BUY, "visible", 0.5)
		end).toThrow('waitFor getByName("Buy") to be visible: waited 0.5s')
		stage.game:GetService("RunService").Heartbeat:Once(function()
			buy:Destroy()
		end)
		Actions.waitFor(BUY, "detached", 1)
	end)
end)
