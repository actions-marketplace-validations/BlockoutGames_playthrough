--!strict
-- The literal writer: values the generator saw, as Luau source StyLua leaves as it is.
local Playthrough = require("../../../../packages/runtime/src")
local literal = require("../../../../packages/cli/src/generate/explore/literal")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox") :: any
local test, expect = Playthrough.test, Playthrough.expect

-- The value the source reads back as.
local function back(source: string): any
	return luau.load(`return {source}`, { environment = roblox })()
end

return Playthrough.spec(function()
	test("numbers read back as the same number, in their shortest form", function()
		for _, value in { 0, 7, -3, 0.1, 1 / 3, 1e300, 2 ^ 60, -0.5, 0.1 + 0.2 } do
			local text = literal.number(value)
			expect(tonumber(text)).toBe(value)
		end
		expect(literal.number(0.1)).toBe("0.1")
		expect(literal.number(0.1 + 0.2)).toBe("0.30000000000000004")
		expect(literal.number(12)).toBe("12")
		expect(literal.number(math.huge)).toBe("math.huge")
		expect(literal.number(-math.huge)).toBe("-math.huge")
		expect(literal.number(0 / 0)).toBe("0 / 0")
	end)

	test("strings get StyLua's quotes and escapes", function()
		expect(literal.string("plain")).toBe('"plain"')
		expect(literal.string('say "hi"')).toBe([['say "hi"']])
		expect(literal.string('it\'s "one"')).toBe("'it\\'s \"one\"'")
		expect(literal.string("a\nb\tc\\")).toBe('"a\\nb\\tc\\\\"')
		expect(literal.string("\0\1")).toBe('"\\000\\001"')
		expect(literal.string("héllo")).toBe('"héllo"')
		expect(literal.string("\255")).toBe('"\\255"')
		for _, value in { 'say "hi"', 'it\'s "one"', "a\nb\tc\\", "\0\1\r", "héllo", "\255" } do
			expect(back(literal.string(value))).toBe(value)
		end
	end)

	test("a long string of one repeated piece is written as string.rep", function()
		expect(literal.write(string.rep("ab", 300))).toBe('string.rep("ab", 300)')
		expect(literal.write("C:/" .. string.rep("x", 300) .. "yz")).toBe('"C:/" .. string.rep("x", 300) .. "yz"')
		local plain = string.rep("xy", 99) .. "abc"
		expect(literal.write(plain)).toBe(literal.string(plain))
	end)

	test("a long list of one value is written as table.create", function()
		expect(literal.write(table.create(20, "a"))).toBe('table.create(20, "a")')
		expect(literal.write(table.create(19, 1))).toBe(`\{ {string.rep("1, ", 18)}1 }`)
		local mixed = table.create(20, 1)
		mixed[20] = 2
		expect(literal.write(mixed)).never.toContain("table.create")
		expect(literal.write(table.create(20, {}))).never.toContain("table.create")
	end)

	test("tables are sorted, inline when they fit, one field a line when not", function()
		expect(literal.write({ 3, 1, 2 })).toBe("{ 3, 1, 2 }")
		local mixed: { [any]: any } = { b = 1, a = true, ["two words"] = "x" }
		mixed[5], mixed[false] = 0, 1
		expect(literal.write(mixed)).toBe('{ [5] = 0, a = true, b = 1, ["two words"] = "x", [false] = 1 }')
		expect(literal.write({ ["end"] = 1 })).toBe('{ ["end"] = 1 }')
		expect(literal.write({ [true] = 1, [false] = 0 })).toBe("{ [false] = 0, [true] = 1 }")
		expect(literal.write(nil)).toBe("nil")
		expect(literal.write({})).toBe("{}")
		local wide = { first = string.rep("a", 60), second = string.rep("b", 60), nested = { 1, 2 } }
		expect(literal.write(wide, { indent = 1 })).toBe(
			`\{\n\t\tfirst = "{string.rep("a", 60)}",\n\t\tnested = \{ 1, 2 },\n\t\tsecond = "{string.rep("b", 60)}",\n\t}`
		)
		expect(back(literal.write(wide) :: string)).toEqual(wide)
	end)

	test("Roblox datatypes are written with their constructors", function()
		local values = {
			roblox.Vector3.new(1, 2.5, 3),
			roblox.Vector2.new(1, 2),
			roblox.Color3.new(1, 0, 0.5),
			roblox.UDim.new(0.5, 4),
			roblox.UDim2.new(0, 1, 2, 3),
			roblox.CFrame.new(1, 2, 3),
			roblox.Enum.KeyCode.E,
		}
		for _, value in values do
			expect(back(literal.write(value) :: string)).toEqual(value)
		end
		expect(literal.write(roblox.Vector3.new(1, 2, 3))).toBe("Vector3.new(1, 2, 3)")
	end)

	test("functions and other userdata are matchers inside an expectation, and nothing elsewhere", function()
		local value = { run = print, name = "x" }
		expect(literal.write(value)).toBeNil()
		expect(literal.write(value, { matchers = true })).toBe('{ name = "x", run = expect.any("function") }')
		expect(literal.write(newproxy(), { matchers = true })).toBe('expect.any("userdata")')
	end)

	test("a cycle, a table key or more than the budget gives nothing", function()
		local cycle: { [string]: any } = {}
		cycle.self = cycle
		expect(literal.write(cycle)).toBeNil()
		expect(literal.write({ [{}] = 1 })).toBeNil()
		expect(literal.write({ string.rep("a", 50) }, { budget = 20 })).toBeNil()
		local shared = { 1 }
		expect(literal.write({ shared, shared })).toBe("{ { 1 }, { 1 } }")
	end)

	test("plain says whether a value can be passed as code", function()
		expect(literal.plain({ 1, "a", { true }, roblox.Vector3.zero } :: { any })).toBe(true)
		expect(literal.plain({ print })).toBe(false)
		expect(literal.plain({ [print] = 1 })).toBe(false)
		local cycle: { [string]: any } = {}
		cycle.self = cycle
		expect(literal.plain(cycle)).toBe(false)
	end)

	test("raw code is written as it is, and counts as plain", function()
		local callback = literal.raw("function() end")
		expect(literal.write({ run = callback })).toBe("{ run = function() end }")
		expect(literal.plain({ callback })).toBe(true)
	end)
end)
