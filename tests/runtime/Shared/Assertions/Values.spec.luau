--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Values = require("../../../../packages/runtime/src/Shared/Assertions/Values")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("format quotes strings and sorts table keys", function()
		expect(Values.format("hi")).toBe('"hi"')
		expect(Values.format({ b = 2, a = 1 })).toBe("{ a = 1, b = 2 }")
		expect(Values.format({ 1, "x" } :: { any })).toBe('{ 1, "x" }')
		expect(Values.format({ ["two words"] = true })).toBe('{ ["two words"] = true }')
	end)

	test("format stops at a depth", function()
		expect(Values.format({ { { { { 1 } } } } })).toBe("{ { { { {...} } } } }")
	end)

	test("diff names the first differing path", function()
		expect(Values.diff({ a = { b = 1 } }, { a = { b = 1 } })).toBeNil()
		expect(Values.diff({ a = { b = 1 } }, { a = { b = 2 } })).toBe(".a.b: got 1, expected 2")
		expect(Values.diff({ a = 1, extra = 2 }, { a = 1 })).toBe(".extra: got 2, expected nil")
		expect(Values.diff(1, "1")).toBe('value: got 1, expected "1"')
	end)

	test("a table that hides its metatable is compared by identity and printed with tostring", function()
		local function opaque(name: string): any
			return setmetatable({}, {
				__tostring = function()
					return name
				end,
				__metatable = "locked",
			})
		end
		local a, b = opaque("Lamp"), opaque("Lamp")
		expect(Values.diff(a, a)).toBeNil()
		expect(Values.diff(a, b)).toBe("value: got Lamp, expected Lamp")
		expect(Values.format({ a })).toBe("{ Lamp }")
	end)

	test("diff treats two NaNs as equal", function()
		expect(Values.diff(0 / 0, 0 / 0)).toBeNil()
	end)

	test("normalize collapses whitespace and trims both ends", function()
		expect(Values.normalize("  Coins:\n\t 2  ")).toBe("Coins: 2")
		expect(Values.normalize("plain")).toBe("plain")
		expect(Values.normalize("trailing ")).toBe("trailing")
		expect(Values.normalize("")).toBe("")
	end)

	test("textMatches is a case-insensitive substring by default", function()
		expect(Values.textMatches("Buy Sword", { text = "sword" })).toBe(true)
		expect(Values.textMatches("Buy Sword", { text = "axe" })).toBe(false)
	end)

	test("textMatches exact compares the whole text, case and all", function()
		expect(Values.textMatches(" Shop ", { text = "Shop", exact = true })).toBe(true)
		expect(Values.textMatches("Shop", { text = "shop", exact = true })).toBe(false)
		expect(Values.textMatches("Shop now", { text = "Shop", exact = true })).toBe(false)
	end)

	test("textMatches pattern uses a Luau pattern", function()
		expect(Values.textMatches("Coins: 42", { text = "^Coins: %d+$", pattern = true })).toBe(true)
		expect(Values.textMatches("Coins: x", { text = "^Coins: %d+$", pattern = true })).toBe(false)
	end)
end)
