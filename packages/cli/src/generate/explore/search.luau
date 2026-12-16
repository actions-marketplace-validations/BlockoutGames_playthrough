--!strict
-- New arguments from ones that ran: each number, string and table of a kept call changed one way
-- at a time, with the constants the module's own source compares against (its numbers and the
-- ones either side, its short strings). A changed call is kept only when it reaches code no kept
-- call reached, so the search follows the module's branches (EvoSuite's and Pynguin's archive,
-- without the genetic machinery).

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local lexer = require("../../coverage/instrument/lexer")
local literal = require("./literal")

local search = {}

export type Constants = {
	numbers: { number },
	strings: { string },
	exact: { [number]: boolean }, -- the numbers the source itself holds, without their neighbours
	sizes: { number }?, -- the lengths the source compares with `#`: `#list > 5`, `#name <= MAX`
}

local MAX_NUMBERS, MAX_STRINGS, MAX_ALIASES = 24, 16, 10
local MAX_KEYS, MAX_BORROWED = 6, 8 -- keys of one required table, strings from required modules
local MAX_SIZES, LONGEST = 4, 200 -- lengths compared with `#`, and the longest of them tried
local MAX_FIELDS = 24 -- fields of one table changed (each change copies the table)
local COMPARISONS = { ["<"] = true, ["<="] = true, [">"] = true, [">="] = true, ["=="] = true, ["~="] = true }
local CHARACTERS = { " ", "\n", "1", '"', "'", ",", ".", "-", "(", "[", "{", "/", "\\", "é", "\255" }
local PATTERNS = { match = true, find = true, gsub = true, gmatch = true }
local SINGLES = { "a", "1", " ", ".", "A", "_", "-", ":", "/", "\n", "!" } -- tried for a class or set

-- Where the set that opens at `index` (its `[`) closes, past `]` first or after `^` and `%` escapes.
local function closing(pattern: string, index: number): number?
	local at = index + 1
	if string.sub(pattern, at, at) == "^" then
		at += 1
	end
	if string.sub(pattern, at, at) == "]" then
		at += 1
	end
	while at <= #pattern do
		local character = string.sub(pattern, at, at)
		if character == "]" then
			return at
		end
		at += if character == "%" then 2 else 1
	end
	return nil
end

-- A string the pattern may match: each class, set or character once, captures and anchors dropped.
local function build(pattern: string): string?
	local pieces, at = {}, if string.sub(pattern, 1, 1) == "^" then 2 else 1
	while at <= #pattern do
		local character, item = string.sub(pattern, at, at), nil
		if character == "%" and string.sub(pattern, at + 1, at + 1) == "b" then
			table.insert(pieces, string.sub(pattern, at + 2, at + 3))
			at += 4
		elseif character == "%" and string.sub(pattern, at + 1, at + 1) == "f" then
			at = (closing(pattern, at + 2) or #pattern) + 1
		elseif character == "%" then
			item, at = string.sub(pattern, at, at + 1), at + 2
		elseif character == "[" then
			local finish = closing(pattern, at) or #pattern
			item, at = string.sub(pattern, at, finish), finish + 1
		elseif character == "(" or character == ")" or (character == "$" and at == #pattern) then
			at += 1
		else
			item, at = character, at + 1
		end
		if item then
			-- The character itself, an escaped one or a set's first; else a common one ("a" for `.`).
			local natural = if character == "%"
				then string.match(item, "^%%(%W)")
				elseif character == "[" then string.match(item, "^%[([^%^%%])")
				elseif character ~= "." then character
				else nil
			local single
			for _, each in { natural, table.unpack(SINGLES) } do
				if each and string.match(each, `^{item}$`) then
					single = each
					break
				end
			end
			if not single then
				return nil
			end
			at += if string.match(string.sub(pattern, at, at), "^[%*%+%-%?]$") then 1 else 0
			table.insert(pieces, single)
		end
	end
	return table.concat(pieces)
end

-- A string the pattern matches and, when there is one, one beside it that it does not: the text a
-- module's own string.match, find and gsub calls branch on.
function search.pattern(pattern: string): { string }
	local function matches(text: string): boolean
		local ran, found = pcall(string.find, text, pattern)
		return ran and found ~= nil
	end
	local ran, text = pcall(build, pattern)
	if not ran or not text or not matches(text) then
		return {}
	end
	for _, other in { string.sub(text, 1, -2), text .. "!", "!" .. text, "" } do
		if not matches(other) then
			return { text, other }
		end
	end
	return { text }
end

-- The file a relative require names (`require("../Config/Shop")`), as Luau finds it.
local function resolve(file: string, path: string): string?
	local folder = string.match(file, "^(.*)/[^/]*$") or "."
	if string.match(file, "/init%.luau?$") then
		folder = if string.sub(path, 1, 6) == "@self/" then folder else string.match(folder, "^(.*)/[^/]*$") or "."
	end
	local relative = string.match(path, "^@self/(.*)$") or string.match(path, "^%.%.?/.*$")
	if not relative then
		return nil
	end
	for _, ending in { ".luau", ".lua", "/init.luau", "/init.lua" } do
		local found = `{folder}/{relative}{ending}`
		if fs.isFile(found) then
			return found
		end
	end
	return nil
end

-- The numbers and strings a module reads from the modules it requires: `Config.capacity` gives
-- the 64 of `capacity = 64` there, and `Config.items[id]` the keys of the `items` table.
function search.borrowed(source: string, file: string): { any }
	local out = {}
	for name, path in string.gmatch(source, "local%s+([%a_][%w_]*)%s*=%s*require%(%s*[\"']([^\"']+)[\"']%s*%)") do
		local found = resolve(file, path :: string)
		local wanted = {}
		for field in string.gmatch(source, `{name}%.([%a_][%w_]*)`) do
			wanted[field] = true
		end
		local tokens: { lexer.Token } = if found and next(wanted) then lexer.tokenize(fs.readFile(found)) else {}
		for index, token in tokens do
			if token.kind ~= "name" or not wanted[token.value] then
				continue
			end
			-- Past a type (`items: { [string]: Item } = {`) to its `=`, then to a literal or a table.
			local at, depth = index + 1, 0
			while
				tokens[at + 1]
				and (depth > 0 or (tokens[at].value ~= "=" and tokens[at].value ~= "," and tokens[at].value ~= "}"))
			do
				local value = tokens[at].value
				depth += if value == "{"
						or value == "("
						or value == "["
					then 1
					elseif value == "}" or value == ")" or value == "]" then -1
					else 0
				at += 1
			end
			local value = tokens[at + 1]
			if tokens[at].value ~= "=" then
				continue
			elseif value.kind == "number" or value.kind == "string" then
				table.insert(out, select(2, search.value(value.value)))
				continue
			end
			-- A table a few tokens on (`table.freeze({`): the keys at its top.
			at += 1
			while tokens[at + 1] and at <= index + 8 and tokens[at].value ~= "{" do
				at += 1
			end
			local keys = 0
			depth = 0
			while tokens[at].value == "{" or depth > 0 do
				local each = tokens[at]
				depth += if each.value == "{" then 1 elseif each.value == "}" then -1 else 0
				if depth == 1 and keys < MAX_KEYS and each.kind == "name" and tokens[at + 1].value == "=" then
					keys += 1
					table.insert(out, each.value)
				end
				at += 1
			end
		end
	end
	return out
end

-- The numbers (each, and one either side), short strings and table field names the module's
-- source holds, and strings its patterns do and do not match (those first, after `borrowed`: the
-- values it reads from the modules it requires), and the lengths it compares with `#`.
function search.constants(source: string, borrowed: { any }?): Constants
	local numbers, strings, exact, sizes = {}, {}, {}, {}
	local seenNumbers, seenStrings, compared = {}, {}, {}
	local matched, calls = {}, {} -- calls: for each open bracket, the name it follows (`match`)
	local function addNumber(value: number, against: boolean?)
		if value == value and math.abs(value) < 1e9 then
			compared[value] = compared[value] or against
			if not seenNumbers[value] then
				seenNumbers[value] = true
				table.insert(numbers, value)
			end
		end
	end
	local function around(value: number, against: boolean?)
		exact[value] = true
		addNumber(value, against)
		addNumber(value - 1, against)
		addNumber(value + 1, against)
	end
	for _, value in borrowed or ({} :: { any }) do
		if type(value) == "number" then
			around(value, true)
		elseif #matched < MAX_BORROWED and not seenStrings[value] then
			seenStrings[value] = true
			table.insert(matched, value)
		end
	end
	local tokens = lexer.tokenize(source)
	local named = {} -- `MAX = 50` and `Module.MAX = 50`: the number a name holds
	for index, token in tokens do
		local value = tokens[index + 2]
		if token.kind == "name" and tokens[index + 1].value == "=" and value and value.kind == "number" then
			named[token.value] = tonumber(value.value)
		end
	end
	local function size(token: lexer.Token?)
		local value = if not token
			then nil
			elseif token.kind == "number" then tonumber(token.value)
			else named[token.value]
		if value and value >= 0 and value <= LONGEST and #sizes < MAX_SIZES and not table.find(sizes, value) then
			table.insert(sizes, value)
		end
	end
	for index, token in tokens do
		local before, after = tokens[index - 1], tokens[index + 1]
		if token.value == "#" then
			-- `#self.items >= MAX`: past the operand to the comparison, then to the end of the other side.
			local at = index + 1
			while tokens[at + 1] and (tokens[at].kind == "name" or tokens[at].value == ".") do
				at += 1
			end
			if COMPARISONS[tokens[at].value] then
				at += 1
				while tokens[at + 2] and tokens[at + 1].value == "." and tokens[at + 2].kind == "name" do
					at += 2
				end
				size(tokens[at])
			end
		elseif COMPARISONS[token.value] and after.value == "#" then
			size(before) -- `MAX < #list`
		end
		if token.value == "(" then
			table.insert(calls, if before then before.value else "")
		elseif token.value == ")" then
			table.remove(calls)
		end
		if token.kind == "string" and calls[#calls] == "require" then
			continue -- a module's path, not a value it takes
		elseif token.kind == "string" and PATTERNS[calls[#calls]] and string.match(token.value, "^[\"']") then
			local _, text = search.value(token.value) -- a quoted string is always plain
			for _, each in search.pattern(text) do
				if not seenStrings[each] then
					seenStrings[each] = true
					table.insert(matched, each)
				end
			end
		elseif
			token.kind == "name"
			and before
			and (before.value == "{" or before.value == ",")
			and after.value == "="
		then
			-- A table's field name (`{ tests = true }`): a key the module may look a string up by.
			if not seenStrings[token.value] then
				seenStrings[token.value] = true
				table.insert(strings, token.value)
			end
		elseif token.kind == "number" then
			local value = tonumber(token.value)
			if value then
				around(value, COMPARISONS[before.value] or COMPARISONS[after.value])
			end
		elseif token.kind == "string" and string.match(token.value, "^[\"']") then
			local plain, text = search.value(token.value)
			if plain and #text <= 24 and not seenStrings[text] then
				seenStrings[text] = true
				table.insert(strings, text)
			end
		end
	end
	-- Punctuation and spaces first: the delimiters and markers a parser branches on ("--", "\n").
	local function word(text: string): boolean
		return string.match(text, "^[%w_]*$") ~= nil
	end
	local order = {}
	for index, text in strings do
		order[text] = index
	end
	table.sort(strings, function(a, b)
		if word(a) ~= word(b) then
			return not word(a)
		end
		return order[a] < order[b]
	end)
	table.move(strings, 1, #strings, #matched + 1, matched)
	strings = matched
	-- Those compared against first (`magnitude < 1000`), then the smallest: bounds near zero decide
	-- the most branches.
	table.sort(numbers, function(a, b)
		if (compared[a] or false) ~= (compared[b] or false) then
			return compared[a] == true
		end
		return math.abs(a) < math.abs(b) or (math.abs(a) == math.abs(b) and a < b)
	end)
	return {
		numbers = { table.unpack(numbers, 1, math.min(#numbers, MAX_NUMBERS)) },
		strings = { table.unpack(strings, 1, math.min(#strings, MAX_STRINGS)) },
		exact = exact,
		sizes = sizes,
	}
end

-- A value of the argument's code, when it is plain data (numbers, strings, tables of them).
function search.value(code: string): (boolean, any)
	local ran, value = pcall(function()
		return luau.load(`return {code}`, { environment = { string = string, math = math, table = table } })()
	end)
	if not ran or not literal.plain(value) then
		return false, nil
	end
	return true, value
end

-- How many tables deep a plain value goes.
local function deepest(value: any): number
	if type(value) ~= "table" then
		return 0
	end
	local most = 0
	for _, item in value do
		most = math.max(most, deepest(item))
	end
	return most + 1
end

-- Each value one change away from `value`, without duplicates, and none over four tables deep
-- (changes of changes would nest further each round).
function search.variants(value: any, constants: Constants, depth: number?): { any }
	local out, seen = {}, { [literal.write(value) or ""] = true }
	local function add(candidate: any)
		local text = literal.write(candidate)
		if text and not seen[text] and candidate ~= value and deepest(candidate) <= 4 then
			seen[text] = true
			table.insert(out, candidate)
		end
	end
	local level = depth or 0
	local kind = type(value)
	local lengths = {} -- each length the source compares with `#`, and one either side
	for _, each in constants.sizes or ({} :: { number }) do
		for _, length in { each - 1, each, each + 1 } do
			if length >= 0 and not table.find(lengths, length) then
				table.insert(lengths, length)
			end
		end
	end
	if kind == "number" then
		for _, each in { 0, value + 1, value - 1, -value, value * 2 } do
			add(each)
		end
		for _, each in constants.numbers do
			add(each)
		end
	elseif kind == "string" then
		add("")
		for _, length in lengths do
			add(string.rep(string.sub(value, 1, 1) ~= "" and string.sub(value, 1, 1) or "a", length))
		end
		for _, each in constants.strings do
			add(each)
		end
		if #value <= 100 then
			-- The constants one after another, and the characters text formats turn on, as text the
			-- module parses; the source's own first.
			for _, each in constants.strings do
				add(value .. each)
			end
			for _, each in CHARACTERS do
				add(value .. each)
			end
		end
	elseif kind == "boolean" then
		add(not value)
		if value == true and level > 0 then
			-- A field built as `true` may be one whose type was not learned (`type(message.id)`).
			add("text")
			add(1)
		end
	elseif kind == "table" and getmetatable(value) == nil and level < 3 then
		if next(value) ~= nil then
			add({})
		else
			-- A list, then maps keyed by the source's words: the keys it looks up.
			add({ 1 })
			add({ "text" })
			add({ text = 1 })
			local maps = 0
			for _, each in constants.strings do
				if maps < 6 and string.match(each, "^[%a_][%w_]*$") then
					maps += 1
					add({ [each] = {} })
				end
			end
		end
		if #value > 0 then
			add(table.move(value, 1, #value - 1, 1, {}))
			local longer = table.clone(value)
			table.insert(longer, value[1])
			add(longer)
			add({ text = value[1] }) -- a list it learned from a loop may be a map the loop reads keys of
		end
		if #value > 0 or next(value) == nil then
			for _, length in lengths do
				add(table.create(length, if value[1] == nil then 1 else value[1]))
			end
		end
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		-- The fields take turns, so a wide record has each field changed before the list is cut.
		local byKey, longest = {}, 0
		for _, key in { table.unpack(keys, 1, math.min(#keys, MAX_FIELDS)) } do
			local list = {}
			if type(key) == "string" then
				local dropped = table.clone(value)
				dropped[key] = nil
				table.insert(list, dropped)
			end
			for _, inner in search.variants(value[key], constants, level + 1) do
				local changed = table.clone(value)
				changed[key] = inner
				table.insert(list, changed)
			end
			table.insert(byKey, list)
			longest = math.max(longest, #list)
		end
		for turn = 1, longest do
			for _, list in byKey do
				if list[turn] ~= nil then
					add(list[turn])
				end
			end
		end
	end
	return out
end

-- Each plain argument, or field (or field's field) of a table argument, made equal to another of
-- the same type: the checks one argument makes against another (`trade.from == userId`). A `true`
-- field may take any type: it is what a field whose type was not learned is built as.
function search.aliases(values: { [number]: any }, count: number): { { at: number, value: any } }
	local spots = {}
	local function visit(at: number, path: { any }, value: any)
		if type(value) ~= "table" then
			table.insert(spots, { at = at, path = path, value = value })
		elseif #path < 2 and getmetatable(value) == nil then
			for key, inner in value do
				local deeper = table.clone(path)
				table.insert(deeper, key)
				visit(at, deeper, inner)
			end
		end
	end
	for at = 1, count do
		if values[at] ~= nil then
			visit(at, {}, values[at])
		end
	end
	local out = {}
	for _, spot in spots do
		for _, other in spots do
			local typed = type(other.value) == type(spot.value) or (spot.value == true and #spot.path > 0)
			if #out < MAX_ALIASES and typed and other.value ~= spot.value then
				local value = other.value
				if #spot.path > 0 then
					-- A copy of the table with the one field set, its other tables copied on the way down.
					value = table.clone(values[spot.at])
					local holder = value
					for step = 1, #spot.path - 1 do
						holder[spot.path[step]] = table.clone(holder[spot.path[step]])
						holder = holder[spot.path[step]]
					end
					holder[spot.path[#spot.path]] = other.value
				end
				table.insert(out, { at = spot.at, value = value })
			end
		end
	end
	return out
end

return search
