--!strict
-- Locator assertions and reads on a client stage's screen: each matcher re-reads every frame until
-- it passes or times out, and a failure says what it found.
local Playthrough = require("../../../../packages/runtime/src")
local session = require("../../session")
local test, expect = Playthrough.test, Playthrough.expect

local BUY = { { kind = "name", name = "Buy" } }
local NONE = { { kind = "name", name = "Missing" } }

local function shop(): (any, any, any, any, any)
	local stage, ui = session.screen()
	local buy = ui("TextButton", { Name = "Buy", Text = "Buy <b>now</b>", RichText = true, TextSize = 18 })
	buy:SetAttribute("Price", 5)
	local box = ui("TextBox", { Name = "Box", Text = "", AbsolutePosition = Vector2.new(0, 100) })
	ui("ScreenGui", { Name = "Shop" }, { buy, box }).Parent = stage.player.PlayerGui
	local Matchers = stage:require(`{session.RUNTIME}/Client/Query/Matchers.luau`)
	local Reads = stage:require(`{session.RUNTIME}/Client/Query/Reads.luau`)
	return stage, Matchers, Reads, buy, box
end

return Playthrough.spec(function()
	test("a matcher that holds passes at once, and its negation fails with what it found", function()
		local _, Matchers = shop()
		local function check(matcher: string, args: { any }, negate: boolean?, steps: { any }?): any
			return Matchers.check({
				matcher = matcher,
				steps = steps or BUY,
				args = args,
				negate = negate == true,
				timeout = 0.2,
			})
		end
		expect(check("toBeVisible", {}).pass).toBe(true)
		expect(check("toBeEnabled", {}).pass).toBe(true)
		expect(check("toHaveText", { "Buy now" }).pass).toBe(true)
		expect(check("toContainText", { "  now " }).pass).toBe(true)
		expect(check("toHaveCount", { 1 }).pass).toBe(true)
		expect(check("toHaveAttribute", { "Price", 5 }).pass).toBe(true)
		expect(check("toHaveProperty", { "Name", "Buy" }).pass).toBe(true)
		expect(check("toBeHidden", {}, false, NONE).pass).toBe(true)
		expect(check("toBeVisible", {}, true)).toEqual({
			pass = false,
			message = 'expect(getByName("Buy")).never.toBeVisible(): got visible after 0.2s',
		})
		expect(check("toHaveAttribute", { "Price", 5 }, true).message).toBe(
			'expect(getByName("Buy")).never.toHaveAttribute("Price", 5): got 5 after 0.2s'
		)
		expect(function()
			check("toBeShiny", {})
		end).toThrow("unknown matcher toBeShiny")
	end)

	test("a failing matcher says what it found after its timeout", function()
		local stage, Matchers, _, buy, box = shop()
		local function found(matcher: string, args: { any }, steps: { any }?): string
			return Matchers.check({
				matcher = matcher,
				steps = steps or BUY,
				args = args,
				negate = false,
				timeout = 0.2,
			}).message
		end
		for _, matcher in { "toBeVisible", "toBeEnabled", "toBeDisabled", "toBeFocused", "toHaveText", "toContainText" } do
			expect(found(matcher, { "x" }, NONE)).toContain("got no element matches after 0.2s")
		end
		for _, matcher in { "toHaveAttribute", "toHaveProperty", "toBeAccessible", "toMatchScreenSnapshot" } do
			expect(found(matcher, { "x" }, NONE)).toContain("got no element matches after 0.2s")
		end
		expect(found("toHaveText", { "Buy" })).toBe(
			'expect(getByName("Buy")).toHaveText("Buy"): got "Buy now" after 0.2s'
		)
		expect(found("toContainText", { "sell" })).toContain('got "Buy now"')
		expect(found("toHaveCount", { 2 })).toContain("got 1 after")
		expect(found("toBeDisabled", {})).toContain("got enabled after")
		expect(found("toBeFocused", {})).toContain("got not focused after")
		expect(found("toHaveProperty", { "Shine", 1 })).toBe(
			'expect(getByName("Buy")).toHaveProperty("Shine", 1): got no property Shine after 0.2s'
		)
		buy.Visible = false
		expect(found("toBeVisible", {})).toContain("got has Visible = false after")
		expect(found("toBeHidden", {}, { { kind = "role", role = "textbox" } })).toContain(
			"got TextBox Shop > Box is visible after"
		)
		expect(found("toBeAccessible", {})).toContain("got an element that has Visible = false after")
		expect(found("toMatchScreenSnapshot", {})).toContain("got an element that has Visible = false after")
		box.TextEditable = false
		expect(found("toBeEnabled", {}, { { kind = "name", name = "Box" } })).toContain("got disabled after")
		expect(stage).never.toBeNil()
	end)

	test("toBeAccessible lists every issue it finds, and passes a readable element", function()
		local stage, Matchers, _, buy = shop()
		local result =
			Matchers.check({ matcher = "toBeAccessible", steps = BUY, args = {}, negate = false, timeout = 0.1 })
		expect(result.pass).toBe(true)
		stage:set(buy, "TextSize", 6)
		stage:set(buy, "AbsoluteSize", Vector2.new(20, 10))
		result = Matchers.check({ matcher = "toBeAccessible", steps = BUY, args = {}, negate = false, timeout = 0.1 })
		expect(result.message).toContain("toBeAccessible(): after 0.1s, got 2 issues:\n  - ")
		result = Matchers.check({
			matcher = "toBeAccessible",
			steps = BUY,
			args = { { minTextSize = 1 } },
			negate = false,
			timeout = 0.1,
		})
		expect(result.message).toContain("got 1 issue:\n  - ")
	end)

	test("toMatchScreenSnapshot passes any outline the first time and the same one later", function()
		local _, Matchers, _, buy = shop()
		local function snapshot(saved: string?): any
			return Matchers.check({
				matcher = "toMatchScreenSnapshot",
				steps = BUY,
				args = { saved },
				negate = false,
				timeout = 0.1,
			})
		end
		local first = snapshot(nil)
		expect(first).toEqual({ pass = true, value = '- TextButton "Buy now" #Buy' })
		expect(snapshot(first.value).pass).toBe(true)
		buy.Text = "Sell"
		local changed = snapshot(first.value)
		expect(changed.value).toBe('- TextButton "Sell" #Buy')
		expect(changed.message).toBe(
			'expect(getByName("Buy")).toMatchScreenSnapshot(): got a different outline after 0.1s'
		)
	end)

	test("reads answer at once: counts, texts, attributes, properties and where it is", function()
		local _, _, Reads, buy = shop()
		expect(Reads.read("count", { { kind = "role", role = "button" } }, {})).toBe(1)
		expect(Reads.read("isVisible", BUY, {})).toBe(true)
		expect(Reads.read("isVisible", NONE, {})).toBe(false)
		expect(Reads.read("isEnabled", BUY, {})).toBe(true)
		expect(Reads.read("textContent", BUY, {})).toBe("Buy now")
		expect(
			Reads.read("allTexts", { { kind = "name", name = "Shop" }, { kind = "text", text = "" } } :: { any }, {})
		).toEqual({
			"Buy now",
			"",
		})
		expect(Reads.read("getAttribute", BUY, { name = "Price" })).toBe(5)
		expect(Reads.read("getProperty", BUY, { name = "Name" })).toBe("Buy")
		expect(Reads.read("boundingBox", BUY, {})).toEqual({ x = 0, y = 0, width = 200, height = 50 })
		expect(Reads.read("boundingBox", NONE, {})).toBeNil()
		buy.Visible = false
		expect(Reads.read("boundingBox", BUY, {})).toBeNil()
		for _, name in { "textContent", "getAttribute", "getProperty" } do
			expect(function()
				Reads.read(name, NONE, { name = "Price" })
			end).toThrow(`{name} getByName("Missing"): no element matches`)
		end
		expect(function()
			Reads.read("colour", BUY, {})
		end).toThrow("unknown query colour")
	end)
end)
