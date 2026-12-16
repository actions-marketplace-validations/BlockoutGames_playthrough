--!strict
-- What a module's specs reach and catch, and what is left for a test written by hand.
local Playthrough = require("../../../../packages/runtime/src")
local fs = require("@lune/fs")
local instrument = require("../../../../packages/cli/src/coverage/instrument")
local luau = require("@lune/luau")
local lexer = require("../../../../packages/cli/src/coverage/instrument/lexer")
local measure = require("../../../../packages/cli/src/generate/explore/measure")
local mutants = require("../../../../packages/cli/src/mutate/mutants")
local test, expect = Playthrough.test, Playthrough.expect

local MODULE = "tests/cli/generate/explore/fixtures/Left.luau"
local SPEC = "build/explore/Left.spec.luau"
local RAW = fs.readFile(MODULE)
local CONTEXT: any = {
	file = MODULE,
	alias = "Left",
	specFile = SPEC,
	runtime = "packages/runtime/src",
	instrumented = instrument.safe(RAW, MODULE, luau.compile),
}
local SPECS = { { file = SPEC, path = { "build", "explore", "Left.spec" } } }
local TEXT = [[
local Playthrough = require("../../packages/runtime/src")
local Left = require("../../tests/cli/generate/explore/fixtures/Left")
return Playthrough.spec(function()
	Playthrough.test("a short code is small", function()
		Playthrough.expect(Left.check("a", 1)).toBe("asmall")
		Playthrough.expect(Left.either(true, false)).toBe(true)
		Playthrough.expect(Left.range(5)).toBe(false)
		Playthrough.expect(Left.all(false, true, true)).toBe(false)
	end)
end)
]]
local ENTRIES: any = {
	{ candidate = { target = "Left.check", args = { '"text"', "1" } }, observation = { hits = { [4] = 1 } } },
	{ candidate = { target = "Left.check", args = { '""', "1" } }, observation = { hits = { [4] = 1 } } },
	{ candidate = { target = "Left.unused", args = { "1" } }, observation = { hits = { [18] = 1 } } },
}

return Playthrough.spec(function()
	test("a mutant is likely equivalent when it does what the code did", function()
		-- Each mutant of the source, by its change, with why it is likely equivalent.
		local function likely(source: string): { [string]: string? }
			local out: { [string]: string? } = {}
			for _, mutant in (mutants.of(source)) do
				out[`{mutant.line} {mutant.from}`] = measure.likely(lexer.tokenize(source), mutant)
			end
			return out
		end
		expect(likely("local a, b = 1, 2\nprint(a * 1)\nprint(a / 2)\nprint(a + 0)\nprint(b - 1)\nb -= 0")).toEqual({
			["2 *"] = "x * 1 is x / 1",
			["4 +"] = "x + 0 is x - 0",
			["6 -="] = "x + 0 is x - 0",
		})
		expect(likely("local best, value = 0, 1\nif value > best then best = value end\nreturn best")).toEqual({
			["2 >"] = "a tie keeps the same value",
		})
		expect(likely("local best, value = {}, 1\nif value > best then best = value.x end\nreturn best")).toEqual({})
		expect(likely("local t = {}\ntable.sort(t, function(a, b)\n\treturn (a.x) < b.x\nend)\nreturn t")).toEqual({
			["3 <"] = "a sort orders keys that differ the same way",
		})
		expect(likely("local t = {}\nprint(function(a, b) return a < b end)\nreturn t")).toEqual({})
		expect(likely("local t, a, b = {}, 1, 2\ntable.sort(t)\nreturn a < b")).toEqual({})
	end)

	test("with no spec, nothing is reached or caught, and nothing is said to be left", function()
		expect(measure.module(CONTEXT, RAW, {}, nil, {})).toEqual({
			score = { lines = 0, linesTotal = 18, branches = 0, branchesTotal = 19, killed = 0, mutants = 16 },
			left = {},
			survivors = {},
			hits = {},
			held = {},
		})
	end)

	test("counts what the spec reaches and the mutants it catches", function()
		expect(measure.module(CONTEXT, RAW, SPECS, TEXT, ENTRIES).score).toEqual({
			lines = 14,
			linesTotal = 18,
			branches = 9,
			branchesTotal = 19,
			killed = 8,
			mutants = 16,
		})
	end)

	test("each arm left says the condition, the way it must go and the closest call, in the file's order", function()
		local check = "Left.check"
		local left: { any } = {
			{
				line = 4,
				member = check,
				condition = 'code == string.reverse("olleh")',
				way = true,
				closest = 'Left.check("", 1)',
			},
			{ line = 4, member = check, condition = "count > 10", way = true, closest = 'Left.check("", 1)' },
			{ line = 10, member = "never" },
			{ line = 13, member = check, condition = "count > 5", way = true },
			{ line = 14, member = check, condition = 'code ~= ""', way = false },
			{ line = 14, member = check, condition = 'code ~= "" and code', way = false },
			{ line = 17, member = "Left.unused" },
			{ line = 24, member = "Left.either", condition = "a", way = false },
			-- In `m < 1 or m > 12 or m == 7`, each part made true in turn.
			{ line = 28, member = "Left.range", condition = "m < 1", way = true },
			{ line = 28, member = "Left.range", condition = "m > 12", way = true },
			-- In `a and b and c`, each part made true in turn.
			{ line = 32, member = "Left.all", condition = "a", way = true },
			{ line = 32, member = "Left.all", condition = "b", way = true },
		}
		expect(measure.module(CONTEXT, RAW, SPECS, TEXT, ENTRIES).left).toEqual(left)
	end)

	test("a mutant that loops forever is stopped, and counts as caught", function()
		local module = "tests/cli/generate/explore/fixtures/Spin.luau"
		local raw = fs.readFile(module)
		local context = table.clone(CONTEXT)
		context.file, context.instrumented = module, instrument.safe(raw, module, luau.compile)
		local text = [[
local Playthrough = require("../../packages/runtime/src")
local Spin = require("../../tests/cli/generate/explore/fixtures/Spin")
return Playthrough.spec(function()
	Playthrough.test("counts to three", function()
		Playthrough.expect(Spin.count(3)).toBe(3)
	end)
end)
]]
		expect(measure.module(context, raw, SPECS, text, {}).score).toEqual({
			lines = 7,
			linesTotal = 7,
			branches = 0,
			branchesTotal = 0,
			killed = 2,
			mutants = 2,
		})
	end)

	test("a mutant on a line the spec runs that no test catches is a survivor, with the line's code", function()
		-- The `not` in never() and the `>` in unused() are in functions never called: left, not survivors.
		expect(measure.module(CONTEXT, RAW, SPECS, TEXT, ENTRIES).survivors).toEqual({
			{ line = 6, change = "> -> >=", code = "elseif count > 10 then" },
			{ line = 13, change = "> -> >=", code = 'local size = if count > 5 then "big" else "small"' },
			-- Its two `or`s made `and` are named once.
			{ line = 28, change = "< -> <=", code = "return m < 1 or m > 12 or m == 7" },
			{ line = 28, change = "or -> and", code = "return m < 1 or m > 12 or m == 7" },
			{ line = 28, change = "> -> >=", code = "return m < 1 or m > 12 or m == 7" },
		})
	end)

	test("the specs hold each mutant on a line they run that was not seen to survive", function()
		local result = measure.module(CONTEXT, RAW, SPECS, TEXT, ENTRIES)
		local held = {}
		for number, mutant in (mutants.of(RAW)) do
			if result.held[number] then
				held[`{mutant.line} {mutant.from}`] = true
			end
		end
		expect(held["6 >"]).toBeNil() -- a survivor
		expect(held["11 not"]).toBeNil() -- in never(), which no spec runs
		expect(held["4 =="]).toBe(true)
	end)
end)
