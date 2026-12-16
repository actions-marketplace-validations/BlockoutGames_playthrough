--!strict
local Playthrough = require("../../packages/runtime/src")
local Picker = require("../../packages/plugin/src/Model/Picker")
local test, expect = Playthrough.test, Playthrough.expect

type Node = Picker.Node

local function node(className: string, name: string, props: { [string]: any }?, children: { Node }?): Node
	local made: Node = { className = className, name = name, children = children or {} }
	for key, value in props or {} :: { [string]: any } do
		(made :: any)[key] = value
	end
	return made
end

local function gui(children: { Node }): Node
	return node("PlayerGui", "PlayerGui", nil, { node("ScreenGui", "Main", nil, children) })
end

local function codes(root: Node, target: Node): { string }
	local list = {}
	for _, candidate in Picker.candidates(root, target) do
		table.insert(list, candidate.code)
	end
	return list
end

return Playthrough.spec(function()
	test("a TestId comes first, with a reason", function()
		local buy = node("TextButton", "BuyButton", { text = "Buy", testId = "buy" })
		local root = gui({ buy, node("TextButton", "Sell", { text = "Sell" }) })
		local found = Picker.candidates(root, buy)
		expect(#found).toBe(3)
		expect(found[1].code).toBe('getByTestId("buy")')
		expect(found[1].reason).toContain("TestId")
		expect(found[2].code).toBe('getByRole("button", { name = "Buy" })')
		expect(found[3].code).toBe('getByText("Buy")')
	end)

	test("role and name come before text, and the exact form only when needed", function()
		local buy = node("TextButton", "A", { text = "Buy" })
		local root = gui({ buy, node("TextButton", "B", { text = "Buy all" }) })
		expect(codes(root, buy)).toEqual({
			'getByRole("button", { name = "Buy", exact = true })',
			'getByText("Buy", { exact = true })',
			'getByName("A")',
		})
	end)

	test("a role alone when it is the only one of its kind", function()
		local box = node("TextBox", "NameBox", { text = "Ada" })
		local root = gui({ box, node("TextButton", "Go", { text = "Go" }) })
		-- A TextBox's text is what was typed, so it never names the box.
		expect(codes(root, box)).toEqual({ 'getByRole("textbox")', 'getByName("NameBox")' })
	end)

	test("a button's name includes the visible text inside it", function()
		local target = node("ImageButton", "Card", nil, {
			node("TextLabel", "Title", { text = "Sword" }),
			node("TextLabel", "Secret", { text = "hidden", visible = false }),
		})
		local root =
			gui({ target, node("ImageButton", "Other", nil, { node("TextLabel", "Title", { text = "Shield" }) }) })
		expect(Picker.textOf(target)).toBe("Sword")
		expect(codes(root, target)[1]).toBe('getByRole("button", { name = "Sword" })')
	end)

	test("every candidate matches exactly one element", function()
		local rows = {}
		for _, item in { "Sword", "Shield", "Sword" } do
			table.insert(
				rows,
				node("Frame", "Row", nil, {
					node("TextLabel", "Item", { text = item }),
					node("TextButton", "Buy", { text = "Buy" }),
				})
			)
		end
		local root = gui({ node("ScrollingFrame", "List", nil, rows) })
		for _, row in rows do
			local target = row.children[2]
			local found = Picker.candidates(root, target)
			expect(#found > 0).toBe(true)
			for _, candidate in found do
				expect(Picker.resolve(root, candidate.steps)).toEqual({ target })
				expect(candidate.reason ~= "").toBe(true)
			end
		end
	end)

	test("a repeated element is found inside a parent filtered by its text", function()
		local sword = node("TextButton", "Buy", { text = "Buy" })
		local shield = node("TextButton", "Buy", { text = "Buy" })
		local root = gui({
			node("ScrollingFrame", "List", nil, {
				node("Frame", "Row", nil, { node("TextLabel", "Item", { text = "Sword" }), sword }),
				node("Frame", "Row", nil, { node("TextLabel", "Item", { text = "Shield" }), shield }),
			}),
		})
		local found = Picker.candidates(root, shield)
		expect(found[1].code).toBe(
			'getByRole("frame"):filter({ hasText = "Shield" }):getByRole("button", { name = "Buy" })'
		)
		expect(found[1].reason).toBe('unique inside getByRole("frame"):filter({ hasText = "Shield" })')
	end)

	test("a parent is itself found inside its own ancestor when it must be", function()
		local target = node("TextButton", "Buy", { text = "Buy" })
		-- Both panels hold a row saying "Sword"; only the shop panel has a TestId.
		local root = gui({
			node("Frame", "Shop", { testId = "shop" }, {
				node("Frame", "Row", nil, { node("TextLabel", "Item", { text = "Sword" }), target }),
				node(
					"Frame",
					"Row",
					nil,
					{ node("TextLabel", "Item", { text = "Shield" }), node("TextButton", "Buy", { text = "Buy" }) }
				),
			}),
			node("Frame", "Bag", nil, {
				node(
					"Frame",
					"Row",
					nil,
					{ node("TextLabel", "Item", { text = "Sword" }), node("TextButton", "Buy", { text = "Buy" }) }
				),
			}),
		})
		local list = codes(root, target)
		expect(#list > 0).toBe(true)
		for _, code in list do
			expect(code).toContain('getByTestId("shop")')
		end
	end)

	test("nth is the last resort, from 1", function()
		local buttons = { node("ImageButton", "Slot"), node("ImageButton", "Slot"), node("ImageButton", "Slot") }
		local root = gui(buttons)
		local found = Picker.candidates(root, buttons[2])
		expect(#found).toBe(1)
		expect(found[1].code).toBe('getByRole("button"):nth(2)')
		expect(found[1].reason).toContain("2nd")
		expect(found[1].reason).toContain("order")
	end)

	test("nth counts inside a unique parent", function()
		local slots = { node("ImageButton", "Slot"), node("ImageButton", "Slot") }
		local root = gui({ node("Frame", "Bar", { testId = "hotbar" }, slots), node("ImageButton", "Slot") })
		expect(codes(root, slots[2])[1]).toBe('getByTestId("hotbar"):getByRole("button"):nth(2)')
	end)

	test("an element outside the root, or the root itself, has no candidates", function()
		local root = gui({})
		expect(Picker.candidates(root, node("TextButton", "Loose"))).toEqual({})
		expect(Picker.candidates(root, root)).toEqual({})
	end)

	test("quote makes a Luau string literal of any text", function()
		local luau = require("@lune/luau")
		for _, text in { 'say "hi"', "back\\slash", "two\nlines\ttab", "carriage\rreturn", "bell" .. string.char(7) } do
			local literal = Picker.quote(text)
			expect(luau.load(`return {literal}`)()).toBe(text)
		end
	end)

	test("candidate code compiles after a client", function()
		local luau = require("@lune/luau")
		local box = node("TextBox", "Box")
		local root = gui({ node("Frame", "Form", { testId = 'say "x"' }, { box }) })
		for _, candidate in Picker.candidates(root, box) do
			expect(function()
				luau.compile(`local player: any\nplayer:{candidate.code}:click()`)
			end).never.toThrow()
		end
	end)
end)
