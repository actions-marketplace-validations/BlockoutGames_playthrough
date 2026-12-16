--!strict
-- New arguments from ones that ran: constants from the source, and values one change away.
local Playthrough = require("../../../../packages/runtime/src")
local search = require("../../../../packages/cli/src/generate/explore/search")
local test, expect = Playthrough.test, Playthrough.expect

local FIXTURES = "tests/cli/generate/explore/fixtures"
local NONE: search.Constants = { numbers = {}, strings = {}, exact = {} }

return Playthrough.spec(function()
	test(
		"constants are the source's numbers with their neighbours, smallest first, its short strings and field names",
		function()
			local found = search.constants(
				"if level > 10 then return \"max\" elseif kind == 'gold-coin' then return 0x10 end\n"
					.. 'local _ = "has space", "'
					.. string.rep("x", 25)
					.. '", 1e10, 10, "max", [[long]], `{level}`, { cap = level, cap = level }'
			)
			expect(found.numbers).toEqual({ 9, 10, 11, 15, 16, 17 })
			-- Punctuation and spaces first; a table's field names are strings too.
			expect(found.strings).toEqual({ "gold-coin", "has space", "max", "cap" })
		end
	)

	test("constants keep the first twenty-four numbers and sixteen strings", function()
		local parts = {}
		for index = 1, 30 do
			table.insert(parts, `"s{index}", {index * 10}`)
		end
		local found = search.constants(`return \{ {table.concat(parts, ", ")} \}`)
		expect(#found.numbers).toBe(24)
		expect(found.numbers[1]).toBe(9)
		expect(#found.strings).toBe(16)
		expect(found.strings[16]).toBe("s16")
	end)

	test("constants put first the numbers the source compares against", function()
		local found = search.constants("local half = value * 0.5 if half < 1000 then return 2 end")
		expect(found.numbers).toEqual({ 999, 1000, 1001, -0.5, 0.5, 1, 1.5, 2, 3 })
	end)

	test("constants put first the strings the source's patterns match and miss", function()
		local found = search.constants(
			'local day = string.match(text, "^(%d+)-(%d+)$") or text:find("ab") print("plain", ("x"):rep(2))'
		)
		expect(found.strings).toEqual({ "1-1", "1-", "ab", "a", "plain", "x" })
	end)

	test("borrowed takes the literals and table keys a module reads from the modules it requires", function()
		local source = 'local Limits = require("./Limits")\n'
			.. 'local Missing = require("./Missing")\nlocal Aliased = require("@src/Limits")\n'
			.. "return Limits.capacity + Limits.items[id] + Limits.sizes.small + Limits.other + Limits.greeting"
			.. " + Missing.capacity + Aliased.capacity"
		expect(search.borrowed(source, `{FIXTURES}/Guess.luau`)).toEqual({
			"sword" :: any,
			"shield",
			64,
			"hello",
			"small",
			"large",
		})
		-- From an init file, `./` is beside its folder and `@self/` inside it.
		local found = search.borrowed(source, `{FIXTURES}/Folder/init.luau`)
		expect(found).toEqual(search.borrowed(source, `{FIXTURES}/Guess.luau`))
		expect(search.borrowed(string.gsub(source, "%./Limits", "@self/Limits"), `{FIXTURES}/init.luau`)).toEqual(found)
	end)

	test("constants put the borrowed values first, eight strings of them at most", function()
		local borrowed: { any } = { 64, "a", "b", "c", "d", "e", "f", "g", "h", "i" }
		local found = search.constants('local path = require("./Path") return "own"', borrowed)
		expect(found.numbers).toEqual({ 63, 64, 65 })
		expect(found.exact[64]).toBe(true)
		expect(found.strings).toEqual({ "a", "b", "c", "d", "e", "f", "g", "h", "own" })
	end)

	test("pattern gives a string the pattern matches and one beside it that it does not", function()
		expect(search.pattern("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")).toEqual({ "1111-11-11", "1111-11-1" })
		expect(search.pattern("^v?(%d+)%.(%d+)(.*)$")).toEqual({ "v1.1a", "!v1.1a" })
		expect(search.pattern("^%[([^%]]+)%]$")).toEqual({ "[a]", "[a" })
		expect(search.pattern("^[%-%+]?%d+e%d$")).toEqual({ "-1e1", "-1e" })
		expect(search.pattern("%b()%f[%w]%w")).toEqual({ "()a", "()" })
		expect(search.pattern("[\"']")).toEqual({ '"', "" })
		expect(search.pattern("^[]]$")).toEqual({ "]", "" })
	end)

	test("pattern gives only the matching string when the pattern matches anything", function()
		expect(search.pattern("^%s*(.-)%s*$")).toEqual({ " a " })
	end)

	test("pattern gives nothing for a pattern it cannot build or that does not parse", function()
		expect(search.pattern("[^%w%s%p]")).toEqual({})
		expect(search.pattern("[unclosed")).toEqual({})
		expect(search.pattern("(a)%1")).toEqual({})
	end)

	test("aliases make an argument, or a table argument's field, equal to another of its type", function()
		local found = search.aliases({ { from = { UserId = 1 }, gift = "hat" }, 2 }, 3)
		expect(found).toContainEqual({ at = 1, value = { from = { UserId = 2 }, gift = "hat" } })
		expect(found).toContainEqual({ at = 2, value = 1 })
		expect(#found).toBe(2)
	end)

	test("aliases give a field of no learned type (built as true) another argument's value", function()
		expect(search.aliases({ { from = true }, 2 }, 2)).toEqual({ { at = 1, value = { from = 2 } } })
	end)

	test("aliases try ten at most", function()
		expect(#search.aliases({ 1, 2, 3, 4, 5 }, 5)).toBe(10)
	end)

	test("constants hold the lengths the source compares with #, from a number or a name holding one", function()
		local found = search.constants(
			"local MAX = 50\nlocal M = {}\nM.LIMIT = 3\n"
				.. "if #self.items >= MAX or 2 < #list or #t.x > M.LIMIT or #a == 0 or #b > n or #c then end\n"
				.. "if #d > 500 or #e > 4 or #f > 5 then end"
		)
		expect(found.sizes).toEqual({ 50, 2, 3, 0 })
	end)

	test("a table or a string becomes as long as each length the source compares with, and one either side", function()
		local sized: search.Constants = { numbers = {}, strings = {}, exact = {}, sizes = { 0, 2 } }
		expect(search.variants({}, sized)).toEqual({
			{ 1 } :: any,
			{ "text" },
			{ text = 1 },
			{ 1, 1 },
			{ 1, 1, 1 },
		})
		expect(search.variants({ "x" }, sized)).toContainEqual({ "x", "x", "x" })
		expect(search.variants({ name = "x" }, sized)).never.toContainEqual({ 1, 1 })
		expect(search.variants("ab", sized)).toContainEqual("aaa")
		expect(search.variants("", sized)).toContainEqual("aa")
	end)

	test("a field built as true, whose type may not have been learned, also becomes text and a number", function()
		expect(search.variants({ id = true }, NONE)).toEqual(
			{ {}, { id = false }, { id = "text" }, { id = 1 } } :: { any }
		)
		expect(search.variants(true, NONE)).toEqual({ false })
	end)

	test("value reads an argument's code when it is plain data", function()
		local plain, value = search.value('{ name = "a", tags = { 1, 2 } }')
		expect(plain).toBe(true)
		expect(value).toEqual({ name = "a", tags = { 1, 2 } })
		expect(select(2, search.value('string.rep("a", 3)'))).toBe("aaa")
		expect({ search.value("function() end") }).toEqual({ false })
		expect({ search.value("Shop.new()") }).toEqual({ false })
	end)

	test("a list too long to unpack still loses its last item", function()
		local lengths = {}
		for _, each in search.variants(table.create(10000, 1), NONE) do
			table.insert(lengths, #each)
		end
		expect(lengths).toContain(9999)
	end)

	test("a number changes to zero, its neighbours, its negation, its double and the constants", function()
		expect(search.variants(5, { numbers = { 0, 10 }, strings = {}, exact = {} })).toEqual({ 0, 6, 4, -5, 10 })
		expect(search.variants(math.huge, NONE)).toEqual({ 0, -math.huge })
	end)

	test("a string becomes empty, a constant, or itself and a constant or a character; a boolean flips", function()
		local found = search.variants("hello", { numbers = {}, strings = { "max", "hello" }, exact = {} })
		expect({ table.unpack(found, 1, 6) }).toEqual({ "", "max", "hellomax", "hellohello", "hello ", "hello\n" })
		expect(found).toContain('hello"')
		expect(found).toContain("helloé") -- text beyond ASCII
		expect(found).toContain("hello\255") -- and text that is not UTF-8
		expect(search.variants(true, NONE)).toEqual({ false })
	end)

	test(
		"a table loses its last element, repeats its first, becomes a map, drops a field, or changes one; an empty one gains one",
		function()
			expect(search.variants({ 1, 2 }, NONE)).toEqual({
				{},
				{ 1 },
				{ 1, 2, 1 },
				{ text = 1 } :: any, -- a list learned from a loop may be a map
				{ 0, 2 }, -- the elements take turns
				{ 1, 0 },
				{ 2, 2 },
				{ 1, 3 },
				{ -1, 2 },
				{ 1, 1 },
				{ 1, -2 },
				{ 1, 4 },
			})
			expect(search.variants({ on = false }, NONE)).toEqual({ {}, { on = true } })
			expect(search.variants({}, NONE)).toEqual({ { 1 }, { "text" }, { text = 1 } } :: { any })
			-- An empty one also becomes a map keyed by each of the source's words.
			local words = { numbers = {}, strings = { "a-b", "tests", "logs" }, exact = {} }
			expect(search.variants({}, words)).toEqual(
				{ { 1 }, { "text" }, { text = 1 }, { tests = {} }, { logs = {} } } :: { any }
			)
		end
	)

	test("tables deeper than three levels, and objects, are left as they are", function()
		expect(search.variants({ { { { 1 } } } }, NONE)).toEqual({
			{},
			{ { { { 1 } } }, { { { 1 } } } },
			{ text = { { { 1 } } } } :: any,
			{ {} },
			{ { { { 1 } }, { { 1 } } } },
			{ { text = { { 1 } } } },
			{ { {} } },
			{ { { { 1 }, { 1 } } } },
			{ { { text = { 1 } } } },
		})
		expect(search.variants(setmetatable({ 1 }, {}), NONE)).toEqual({})
		expect(search.variants({ { { {} } } }, NONE)).never.toContainEqual({ { { { 1 } } } }) -- five deep
	end)
end)
