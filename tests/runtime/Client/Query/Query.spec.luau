--!strict
-- How a locator's steps find elements on a client stage's screen, and what an action waits on:
-- visible, on screen, enabled, the topmost thing under the point.
local Playthrough = require("../../../../packages/runtime/src")
local session = require("../../session")
local test, expect = Playthrough.test, Playthrough.expect

local function screen(): (any, any, any)
	local stage, ui = session.screen()
	return stage, ui, stage:require(`{session.RUNTIME}/Client/Query/Query.luau`)
end

-- ScreenGui Shop > Frame Panel [TestId=shop] > Title, Buy, Close, Search; ScreenGui Hud > Coins, More.
local function shop(stage: any, ui: any): { [string]: any }
	local parts = {
		title = ui("TextLabel", { Name = "Title", Text = "Shop" }),
		buy = ui("TextButton", { Name = "Buy", Text = "Buy" }),
		close = ui("ImageButton", { Name = "Close" }),
		search = ui("TextBox", { Name = "Search", Text = "" }),
		coins = ui("TextLabel", { Name = "Coins", Text = "Coins: 5", AbsolutePosition = Vector2.new(0, 300) }),
		more = ui("TextButton", { Name = "More", Text = "Buy more", AbsolutePosition = Vector2.new(0, 300) }),
	}
	parts.panel = ui("Frame", { Name = "Panel" }, { parts.title, parts.buy, parts.close, parts.search })
	parts.panel:SetAttribute("TestId", "shop")
	parts.shop = ui("ScreenGui", { Name = "Shop" }, { parts.panel })
	parts.hud = ui("ScreenGui", { Name = "Hud" }, { parts.coins, parts.more })
	parts.shop.Parent = stage.player.PlayerGui
	parts.hud.Parent = stage.player.PlayerGui
	return parts
end

return Playthrough.spec(function()
	test("each step searches inside what the last one found, in tree order", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		expect(Query.resolve({ { kind = "text", text = "buy" } })).toEqual({ p.buy, p.more })
		expect(Query.resolve({ { kind = "text", text = "Buy", exact = true } })).toEqual({ p.buy })
		expect(Query.resolve({ { kind = "text", text = "^Coins: %d$", pattern = true } })).toEqual({ p.coins })
		expect(Query.resolve({ { kind = "testId", id = "shop" }, { kind = "role", role = "button" } } :: { any })).toEqual({
			p.buy,
			p.close,
		})
		expect(Query.resolve({ { kind = "role", role = "button", name = "buy more" } })).toEqual({ p.more })
		expect(Query.resolve({ { kind = "role", role = "textbox" } })).toEqual({ p.search })
		expect(Query.resolve({ { kind = "name", name = "Coins" } })).toEqual({ p.coins })
		local buttons: any = { kind = "role", role = "button" }
		expect(Query.resolve({ buttons, { kind = "nth", index = 0 } })).toEqual({ p.buy })
		expect(Query.resolve({ buttons, { kind = "nth", index = -1 } })).toEqual({ p.more })
		expect(Query.resolve({ buttons, { kind = "nth", index = 9 } })).toEqual({})
		expect(function()
			Query.resolve({ { kind = "role", role = "slider" } })
		end).toThrow('unknown role "slider"')
	end)

	test("filter keeps the matches with a text, without one, or shown or not", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		local guis: any = { kind = "role", role = "button" }
		expect(Query.resolve({ guis, { kind = "filter", hasText = "more" } })).toEqual({ p.more })
		expect(Query.resolve({ guis, { kind = "filter", hasNotText = "buy" } })).toEqual({ p.close })
		p.close.Visible = false
		expect(Query.resolve({ guis, { kind = "filter", visible = false } })).toEqual({ p.close })
		expect(Query.resolve({ guis, { kind = "filter", visible = true } })).toEqual({ p.buy, p.more })
	end)

	test("a selector goes to Roblox's QueryDescendants, and one it refuses says why", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		stage:stub("Instance", "QueryDescendants", function(scope: any, selector: string)
			if selector == "TextButton#Buy" and scope == stage.player.PlayerGui then
				return { p.buy }
			end
			error("unexpected token", 0)
		end)
		expect(Query.resolve({ { kind = "css", selector = "TextButton#Buy" } })).toEqual({ p.buy })
		expect(function()
			Query.resolve({ { kind = "css", selector = "]" } })
		end).toThrow('invalid selector "]": unexpected token')
	end)

	test("single wants exactly one match and says why there is not", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		expect(Query.single({ { kind = "name", name = "Buy" } })).toBe(p.buy)
		expect(select(2, Query.single({ { kind = "text", text = "buy" } }))).toBe("2 elements match")
		expect(select(2, Query.single({ { kind = "text", text = "sell" } }))).toBe("no element matches")
	end)

	test("an element reads as its class, its path from the screen and its text", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		expect(Query.describe(p.buy)).toBe('TextButton Shop > Panel > Buy "Buy"')
		expect(Query.describe(p.panel)).toBe("Frame Shop > Panel")
		expect(Query.textOf(p.panel)).toBe("Shop Buy")
		p.buy.Visible = false
		expect(Query.textOf(p.panel)).toBe("Shop")
	end)

	test("visibility says what hides an element", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		local function why(element: any): string?
			local rect, reason = Query.visibility(element)
			return if rect then nil else reason
		end
		expect(why(p.buy)).toBeNil()
		expect(why(stage.player.PlayerGui)).toBe("PlayerGui is not a GuiObject")
		expect(why(ui("TextButton"))).toBe("is no longer in PlayerGui")
		stage:set(p.title, "AbsoluteSize", Vector2.new(0, 10))
		expect(why(p.title)).toBe("has no size")
		p.buy.Visible = false
		expect(why(p.buy)).toBe("has Visible = false")
		p.panel.Visible = false
		expect(why(p.close)).toBe("is inside Panel, which has Visible = false")
		p.panel.Visible = true
		p.hud.Enabled = false
		expect(why(p.coins)).toBe("is inside Hud, which has Enabled = false")
		p.hud.Enabled = true
		stage:set(p.coins, "AbsolutePosition", Vector2.new(2000, 0))
		expect(why(p.coins)).toBe("is off screen")
	end)

	test("a fully transparent CanvasGroup hides what is in it, and a clipping frame cuts it", function()
		local stage, ui, Query = screen()
		local inside = ui("TextLabel", { Text = "Hidden" })
		local group = ui("CanvasGroup", { Name = "Fade", GroupTransparency = 1 }, { inside })
		local cut = ui("TextLabel", { Text = "Cut", AbsolutePosition = Vector2.new(150, 0) })
		local clip = ui(
			"Frame",
			{ Name = "Clip", ClipsDescendants = true, AbsoluteSize = Vector2.new(100, 50) },
			{ cut }
		)
		ui("ScreenGui", {}, { group, clip }).Parent = stage.player.PlayerGui
		expect(select(2, Query.visibility(inside))).toBe("is inside Fade, a fully transparent CanvasGroup")
		expect(select(2, Query.visibility(cut))).toBe("is clipped out of view by Clip")
		stage:set(cut, "AbsolutePosition", Vector2.new(50, 0))
		local rect = Query.visibility(cut)
		expect(rect).toEqual({ min = Vector2.new(50, 0), max = Vector2.new(100, 50) })
	end)

	test("a list that clips an element is named, so it can be scrolled into view", function()
		local stage, ui, Query = screen()
		local below = ui("TextButton", { Text = "Far", AbsolutePosition = Vector2.new(0, 400) })
		local half = ui("TextButton", { Text = "Half", AbsolutePosition = Vector2.new(0, 280) })
		local list = ui("ScrollingFrame", { Name = "List", AbsoluteSize = Vector2.new(200, 300) }, { below, half })
		ui("ScreenGui", {}, { list }).Parent = stage.player.PlayerGui
		local rect, why, clipper = Query.visibility(below)
		expect({ rect, why, clipper }).toEqual({ nil, "is clipped out of view by List", list } :: { any })
		rect, why, clipper = Query.visibility(half)
		expect(rect).toEqual({ min = Vector2.new(0, 280), max = Vector2.new(200, 300) })
		expect(clipper).toBe(list)
		Query.scrollIntoView(below)
		expect(list.CanvasPosition).toBe(Vector2.new(0, 150))
	end)

	test("scrolling into view moves each list just enough, up, down, left or right", function()
		local stage, ui, Query = screen()
		local item = ui("TextButton", { AbsolutePosition = Vector2.new(-30, -20), AbsoluteSize = Vector2.new(20, 10) })
		local list = ui("ScrollingFrame", { AbsoluteSize = Vector2.new(100, 100) }, { item })
		ui("ScreenGui", {}, { list }).Parent = stage.player.PlayerGui
		Query.scrollIntoView(item)
		expect(list.CanvasPosition).toBe(Vector2.new(-30, -20))
		stage:set(item, "AbsolutePosition", Vector2.new(150, 0))
		Query.scrollIntoView(item)
		expect(list.CanvasPosition).toBe(Vector2.new(40, -20))
	end)

	test("a click reaches an element unless something that takes input is on top of it", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		local point = Vector2.new(10, 10)
		expect(Query.receivesClick(p.panel, point)).toBe(true) -- what is on top of it is inside it
		expect({ Query.receivesClick(p.title, point) }).toEqual({ false, p.search } :: { any })
		p.search.Interactable = false
		expect({ Query.receivesClick(p.title, point) }).toEqual({ false, p.close } :: { any })
		p.close.Interactable = false
		p.buy.Interactable = false
		expect(Query.receivesClick(p.title, point)).toBe(true)
		expect(Query.receivesClick(p.title, Vector2.new(500, 500))).toBe(true)
	end)

	test("an element is disabled when it or a frame above it is not interactable", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		expect(Query.enabled(p.buy)).toBe(true)
		p.panel.Interactable = false
		expect(Query.enabled(p.buy)).toBe(false)
		expect(Query.enabled(p.coins)).toBe(true)
	end)

	test("focus is a TextBox's own, or the selected object's", function()
		local stage, ui, Query = screen()
		local p = shop(stage, ui)
		stage:stub(p.search, "IsFocused", function()
			return true
		end)
		expect(Query.isFocused(p.search)).toBe(true)
		expect(Query.isFocused(p.buy)).toBe(false)
		stage.game:GetService("GuiService").SelectedObject = p.buy
		expect(Query.isFocused(p.buy)).toBe(true)
	end)

	test("an outline shows placeholders, looks into folders and stops at 300 lines", function()
		local stage, ui = session.screen()
		local Snapshot = stage:require(`{session.RUNTIME}/Client/Query/Snapshot.luau`)
		local folder = stage.Instance.new("Folder")
		ui("TextBox", { Name = "Name", Text = "", PlaceholderText = "Your name" }).Parent = folder
		local root = ui("ScreenGui", { Name = "Form" })
		folder.Parent = root
		expect(Snapshot.outline(root)).toBe('- ScreenGui Form\n  - TextBox placeholder="Your name" #Name')
		local long = ui("ScreenGui", { Name = "Long" })
		for index = 1, 310 do
			ui("TextLabel", { Name = `Row{index}`, Text = `row {index}` }).Parent = long
		end
		local lines = string.split(Snapshot.outline(long), "\n")
		expect(#lines).toBe(301)
		expect(lines[301]).toBe("... (cut at 300 lines)")
	end)
end)
