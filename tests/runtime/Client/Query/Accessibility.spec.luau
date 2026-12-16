--!strict
local Accessibility = require("../../../../packages/runtime/src/Client/Query/Accessibility")
local Playthrough = require("../../../../packages/runtime/src")
local gui = require("./gui")
local test, expect = Playthrough.test, Playthrough.expect

local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)

-- ScreenGui Shop > Frame Panel (opaque white) > what is given.
local function shop(children: { Instance }): Instance
	return gui("ScreenGui", { Name = "Shop" }, {
		gui("Frame", { Name = "Panel", BackgroundColor3 = WHITE, BackgroundTransparency = 0 }, children),
	})
end

local function grey(level: number): Color3
	return Color3.fromRGB(level, level, level)
end

return Playthrough.spec(function()
	test("a readable screen has no issues", function()
		local screen = shop({
			gui("TextLabel", { Name = "Title", Text = "Shop", TextSize = 24 }),
			gui("TextButton", { Name = "Buy", Text = "Buy", TextSize = 18, AbsoluteSize = Vector2.new(120, 48) }),
		})
		expect(Accessibility.check(screen)).toEqual({})
	end)

	test("what is inside an instance that is not GUI, such as a Configuration, is not checked", function()
		local hidden = gui(
			"Configuration",
			{ Name = "Settings" },
			{ gui("TextLabel", { Name = "Hint", Text = "x", TextColor3 = WHITE }) }
		)
		expect(Accessibility.check(shop({ hidden }))).toEqual({})
	end)

	test("low contrast names the element, the ratio and the colours", function()
		local screen = shop({ gui("TextLabel", { Name = "Hint", Text = "Tap to buy", TextColor3 = grey(170) }) })
		expect(Accessibility.check(screen)).toEqual({
			"Shop > Panel > Hint: text contrast 2.32:1 is under 4.5:1 (#AAAAAA on #FFFFFF)",
		})
		expect(Accessibility.check(screen, { contrast = 2 })).toEqual({})
	end)

	test("large text needs 3:1, as WCAG says, and the threshold is an option", function()
		local label = gui("TextLabel", { Name = "Price", Text = "50", TextColor3 = grey(148), TextSize = 24 })
		local screen = shop({ label })
		expect(Accessibility.check(screen)).toEqual({})
		expect(Accessibility.check(screen, { largeContrast = 4 })).toEqual({
			"Shop > Panel > Price: text contrast 3.03:1 is under 4:1 (#949494 on #FFFFFF, large text)",
		})
		label.TextSize = 18
		expect(#Accessibility.check(screen)).toBe(1)
		label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
		label.TextSize = 19
		expect(Accessibility.check(screen)).toEqual({})
	end)

	test("the background is blended from translucent layers down to the nearest opaque one", function()
		local screen = shop({
			gui("Frame", { Name = "Shade", BackgroundColor3 = BLACK, BackgroundTransparency = 0.5 }, {
				gui("TextLabel", { Name = "Note", Text = "Sold out", TextColor3 = WHITE }),
			}),
		})
		expect(Accessibility.check(screen)).toEqual({
			"Shop > Panel > Shade > Note: text contrast 3.98:1 is under 4.5:1 (#FFFFFF on #808080)",
		})
	end)

	test("text over the world or an image has no known background and is not judged on contrast", function()
		local overWorld = gui("ScreenGui", { Name = "Hud" }, {
			gui("TextLabel", { Name = "Coins", Text = "5", TextColor3 = grey(200) }),
		})
		expect(Accessibility.check(overWorld)).toEqual({})
		local overImage = shop({
			gui("ImageLabel", { Name = "Banner", Image = "rbxassetid://1", BackgroundTransparency = 1 }, {
				gui("TextLabel", { Name = "Sale", Text = "Sale", TextColor3 = grey(250) }),
			}),
		})
		expect(Accessibility.check(overImage)).toEqual({})
	end)

	test("text too small, with TextScaled read from the size the engine fitted", function()
		local screen = shop({
			gui("TextLabel", { Name = "Fine", Text = "terms apply", TextSize = 9 }),
			gui(
				"TextLabel",
				{ Name = "Scaled", Text = "two\nlines", TextScaled = true, TextBounds = Vector2.new(80, 20) }
			),
		})
		expect(Accessibility.check(screen)).toEqual({
			"Shop > Panel > Fine: text size 9 px is under 12 px",
			"Shop > Panel > Scaled: text size 10 px (TextScaled) is under 12 px",
		})
		expect(Accessibility.check(screen, { minTextSize = 8 })).toEqual({})
	end)

	test("text that does not fit, truncated or not", function()
		local screen = shop({
			gui(
				"TextLabel",
				{ Name = "Name", Text = "A very long name", TextFits = false, TextTruncate = Enum.TextTruncate.AtEnd }
			),
			gui("TextLabel", { Name = "Desc", Text = "Overflowing", TextFits = false }),
		})
		expect(Accessibility.check(screen)).toEqual({
			"Shop > Panel > Name: text is cut off (TextTruncate = AtEnd)",
			"Shop > Panel > Desc: text does not fit its box (TextFits = false)",
		})
	end)

	test("buttons smaller than the touch target, which is an option", function()
		local screen = shop({
			gui("TextButton", { Name = "Close", Text = "X", AbsoluteSize = Vector2.new(30, 20) }),
			gui("ImageButton", { Name = "Help", AbsoluteSize = Vector2.new(40, 40), BackgroundTransparency = 1 }),
		})
		expect(Accessibility.check(screen)).toEqual({
			"Shop > Panel > Close: touch target 30x20 px is under 44x44 px",
			"Shop > Panel > Help: touch target 40x40 px is under 44x44 px",
		})
		expect(Accessibility.check(screen, { minTouchTarget = 20 })).toEqual({})
	end)

	test("hidden elements are skipped", function()
		local screen = shop({
			gui("Frame", { Name = "Closed", Visible = false }, {
				gui("TextButton", { Name = "Tiny", Text = "x", AbsoluteSize = Vector2.new(5, 5) }),
			}),
			gui("TextLabel", { Name = "Empty", Text = "fine print", TextSize = 6, AbsoluteSize = Vector2.zero }),
			gui("TextLabel", { Name = "Ghost", Text = "faded", TextColor3 = WHITE, TextTransparency = 1 }),
			gui("ScreenGui", { Name = "Off", Enabled = false }, {
				gui("TextButton", { Name = "Tiny", Text = "x", AbsoluteSize = Vector2.new(5, 5) }),
			}),
		})
		expect(Accessibility.check(screen)).toEqual({})
	end)
end)
