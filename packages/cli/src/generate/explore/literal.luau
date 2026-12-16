--!strict
-- Luau source for a value the generator saw, laid out as StyLua would (tabs, 120 columns, a table
-- on one line when it fits, else one field a line), so a generated spec passes `lune run check`.
-- Strings get StyLua's quotes, numbers the shortest text that reads back the same, tables their
-- keys sorted, Roblox datatypes their constructor. Inside an expectation (`matchers`), a function
-- or an unknown userdata becomes `expect.any(<type>)`. A value it cannot write (a cycle, a table
-- key that is a table, more than `budget` characters) gives nil.

local literal = {}

local WIDTH = 120
local KEYWORDS = {}
for _, word in
	string.split(
		"and break do else elseif end false for function if in local nil not or repeat return then true until while continue",
		" "
	)
do
	KEYWORDS[word] = true
end

-- A number as written in source.
function literal.number(value: number): string
	if value ~= value then
		return "0 / 0"
	elseif value == math.huge then
		return "math.huge"
	elseif value == -math.huge then
		return "-math.huge"
	elseif value == math.floor(value) and math.abs(value) < 2 ^ 53 then
		return string.format("%d", value)
	end
	for digits = 14, 16 do
		local text = string.format(`%.{digits}g`, value)
		if tonumber(text) == value then
			return text
		end
	end
	return string.format("%.17g", value) -- always reads back
end

-- A string as StyLua quotes it: double quotes unless the text has more of them than single ones.
function literal.string(value: string): string
	local _, doubles = string.gsub(value, '"', "")
	local _, singles = string.gsub(value, "'", "")
	local quote = if doubles > singles then "'" else '"'
	local valid = utf8.len(value) ~= nil
	local escaped = string.gsub(value, "[%c\\\"'\128-\255]", function(char: string): string
		if char == quote or char == "\\" then
			return "\\" .. char
		elseif char == "\n" then
			return "\\n"
		elseif char == "\t" then
			return "\\t"
		elseif char == "\r" then
			return "\\r"
		elseif char == '"' or char == "'" or (valid and string.byte(char) >= 128) then
			return char
		end
		return string.format("\\%03d", string.byte(char))
	end)
	return quote .. escaped .. quote
end

-- A long string as `string.rep(...)` where it is one short piece repeated, joined with `..` to
-- the text around a long run of one character.
local function repeated(value: string): string
	for size = 1, 8 do
		local count = #value // size
		if count >= 20 and #value % size == 0 and string.rep(string.sub(value, 1, size), count) == value then
			return `string.rep({literal.string(string.sub(value, 1, size))}, {count})`
		end
	end
	-- The first run of 20 or more of one byte.
	local first, last = nil, 0
	local start = 1
	for at = 2, #value + 1 do
		if string.byte(value, at) ~= string.byte(value, start) then
			if at - start >= 20 then
				first, last = start, at - 1
				break
			end
			start = at
		end
	end
	if not first then
		return literal.string(value)
	end
	local parts = {}
	if first > 1 then
		table.insert(parts, literal.string(string.sub(value, 1, first - 1)))
	end
	table.insert(parts, `string.rep({literal.string(string.sub(value, first, first))}, {last - first + 1})`)
	if last < #value then
		table.insert(parts, repeated(string.sub(value, last + 1)))
	end
	return table.concat(parts, " .. ")
end

-- Code written as it is: a callback inside a generated argument.
local RAW = table.freeze({})

function literal.raw(text: string): any
	return setmetatable({ text = text }, RAW)
end

local DATATYPES: { [string]: (any) -> string } = {
	Vector3 = function(v)
		return `Vector3.new({literal.number(v.X)}, {literal.number(v.Y)}, {literal.number(v.Z)})`
	end,
	Vector2 = function(v)
		return `Vector2.new({literal.number(v.X)}, {literal.number(v.Y)})`
	end,
	Color3 = function(v)
		return `Color3.new({literal.number(v.R)}, {literal.number(v.G)}, {literal.number(v.B)})`
	end,
	UDim = function(v)
		return `UDim.new({literal.number(v.Scale)}, {literal.number(v.Offset)})`
	end,
	UDim2 = function(v)
		local x, y = v.X, v.Y
		local parts =
			{ literal.number(x.Scale), literal.number(x.Offset), literal.number(y.Scale), literal.number(y.Offset) }
		return `UDim2.new({table.concat(parts, ", ")})`
	end,
	CFrame = function(v)
		local parts = {}
		for _, number in { v:GetComponents() } do
			table.insert(parts, literal.number(number))
		end
		return `CFrame.new({table.concat(parts, ", ")})`
	end,
	EnumItem = function(v)
		return tostring(v)
	end,
}

export type Options = {
	matchers: boolean?, -- functions and unknown userdata as expect.any(...)
	indent: number?, -- tabs before the line the value starts on
	used: number?, -- columns already taken on that line, before and after the value
	budget: number?, -- the most characters it may take
}

type State = { matchers: boolean, budget: number, seen: { [any]: boolean } }

local function key(value: any): string?
	if type(value) == "string" then
		return if string.match(value, "^[%a_][%w_]*$") and not KEYWORDS[value]
			then value
			else `[{literal.string(value)}]`
	elseif type(value) == "number" or type(value) == "boolean" then
		return `[{if type(value) == "number" then literal.number(value) else tostring(value)}]`
	end
	return nil
end

local RANK = { number = 1, string = 2, boolean = 3 }

local function order(a: any, b: any): boolean
	local ta, tb = type(a), type(b)
	if ta ~= tb then
		return RANK[ta] < RANK[tb]
	end
	if ta == "boolean" then
		return not a and b
	end
	return a < b
end

-- Whether a table is an array: keys 1..n and nothing else.
local function isArray(value: { [any]: any }): boolean
	local count = 0
	for _ in value do
		count += 1
	end
	return count == #value
end

-- A scalar, a datatype or a matcher; nil for a table or a value it cannot write.
local function scalar(value: any, state: State): string?
	local kind = typeof(value)
	if kind == "table" and getmetatable(value) == RAW then
		return value.text
	elseif value == nil then
		return "nil"
	elseif kind == "boolean" then
		return tostring(value)
	elseif kind == "number" then
		return literal.number(value)
	elseif kind == "string" then
		return if #value > 200 then repeated(value) else literal.string(value)
	elseif DATATYPES[kind] then
		return DATATYPES[kind](value)
	elseif kind ~= "table" and state.matchers then
		return `expect.any("{kind}")`
	end
	return nil
end

-- The keys of a table in the order they are written, and whether it is an array; nil when a key
-- cannot be written or the table holds itself.
local function keysOf(value: { [any]: any }, state: State): ({ any }?, boolean)
	if state.seen[value] then
		return nil, false
	end
	local array = isArray(value)
	local keys = {}
	for k in value do
		if not array and not key(k) then
			return nil, false
		end
		table.insert(keys, k)
	end
	if array then
		table.sort(keys)
	else
		table.sort(keys, order)
	end
	return keys, array
end

-- The value on one line.
local function inline(value: any, state: State): string?
	if type(value) ~= "table" or getmetatable(value) == RAW then
		return scalar(value, state)
	end
	local keys, array = keysOf(value, state)
	if not keys then
		return nil
	end
	-- A long list of one value, as a module measuring a length is passed one.
	local first = value[1]
	local same = array and #keys >= 20 and type(first) ~= "table"
	for _, item in value do
		same = same and item == first
	end
	local each = if same then scalar(first, state) else nil
	if each then
		return `table.create({#keys}, {each})`
	end
	state.seen[value] = true
	local parts = {}
	for _, k in keys do
		local text = inline(value[k], state)
		state.budget -= if text then #text else 0
		if not text or state.budget < 0 then
			state.seen[value] = nil
			return nil
		end
		table.insert(parts, if array then text else `{key(k)} = {text}`)
	end
	state.seen[value] = nil
	return if #parts == 0 then "{}" else `\{ {table.concat(parts, ", ")} }`
end

-- The value on one line when it fits in what is left of the line, else spread out.
local function write(value: any, state: State, indent: number, used: number): string?
	local text = inline(value, state)
	if not text or type(value) ~= "table" or getmetatable(value) == RAW or indent * 4 + used + #text <= WIDTH then
		return text
	end
	local keys, array = keysOf(value, state)
	state.seen[value] = true
	state.budget = math.huge -- the whole value fit on one line, so every part of it is written
	local tabs = string.rep("\t", indent + 1)
	local lines = {}
	for _, k in keys :: { any } do
		local prefix = if array then "" else `{key(k)} = `
		local entry = write(value[k], state, indent + 1, #prefix + 1) :: string -- inline already wrote it
		table.insert(lines, `{tabs}{prefix}{entry},`)
	end
	state.seen[value] = nil
	return `\{\n{table.concat(lines, "\n")}\n{string.rep("\t", indent)}}`
end

-- The source for `value`, or nil.
function literal.write(value: any, options: Options?): string?
	local given: Options = options or {}
	local state = { matchers = given.matchers == true, budget = given.budget or 4000, seen = {} }
	return write(value, state, given.indent or 0, given.used or 0)
end

-- Whether `value` holds a function, a thread or a userdata anywhere (it cannot be passed as code).
function literal.plain(value: any, seen: { [any]: boolean }?): boolean
	local kind = typeof(value)
	if kind == "table" and getmetatable(value) == RAW then
		return true
	elseif kind == "table" then
		local visited = seen or {}
		if visited[value] then
			return false
		end
		visited[value] = true
		for k, v in value do
			if not literal.plain(k, visited) or not literal.plain(v, visited) then
				return false
			end
		end
		visited[value] = nil
		return true
	end
	return kind == "nil" or kind == "boolean" or kind == "number" or kind == "string" or DATATYPES[kind] ~= nil
end

return literal
