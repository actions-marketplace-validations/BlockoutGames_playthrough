--!strict
-- From a Luau type annotation's text to the values a generated test passes and checks: an example
-- argument, the edge cases worth a test of their own, and the `typeof` name a result has. A type
-- these rules do not know gives nil, and the test leaves a TODO in its place.
--
-- `aliases` are the module's own type declarations by name, so `Query` resolves to the table it
-- names. Generic parameters are not followed: `Box<number>` is looked up as `Box`.

local values = {}

export type Aliases = { [string]: string }
export type Edge = { label: string, code: string }

-- Datatypes Lune's stand-ins build in unit specs: an example, and an edge case with its label.
local ROBLOX: { [string]: { example: string, edge: Edge? } } = {
	Vector3 = { example = "Vector3.new(1, 2, 3)", edge = { label = "a zero Vector3", code = "Vector3.zero" } },
	Vector2 = { example = "Vector2.new(1, 2)", edge = { label = "a zero Vector2", code = "Vector2.zero" } },
	CFrame = { example = "CFrame.new(1, 2, 3)", edge = { label = "the identity CFrame", code = "CFrame.identity" } },
	Color3 = { example = "Color3.new(1, 0, 0)", edge = { label = "black", code = "Color3.new(0, 0, 0)" } },
	UDim = { example = "UDim.new(0, 10)", edge = { label = "an empty UDim", code = "UDim.new()" } },
	UDim2 = { example = "UDim2.fromScale(0.5, 0.5)", edge = { label = "an empty UDim2", code = "UDim2.new()" } },
	Instance = { example = 'Instance.new("Folder")' },
}

local PRIMITIVE: { [string]: string } = { number = "1", string = '"text"', boolean = "true" }

local EDGES: { [string]: { Edge } } = {
	number = {
		{ label = "0", code = "0" },
		{ label = "a negative number", code = "-1" },
		{ label = "a huge number", code = "math.huge" },
		{ label = "NaN", code = "0 / 0" },
	},
	string = {
		{ label = "an empty string", code = '""' },
		{ label = "a long string", code = 'string.rep("a", 10000)' },
	},
	boolean = { { label = "false", code = "false" } },
	-- A value of no type is built as a table; code that checks its type may want another.
	any = { { label = "a number", code = "1" }, { label = "text", code = '"text"' } },
}

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") :: string
end

-- Calls `visit(index, char)` for each character of `text` outside brackets and strings; stops
-- when it returns true. Returns the index it stopped at.
local function topLevel(text: string, visit: (index: number, char: string) -> boolean): number?
	local depth, index = 0, 1
	while index <= #text do
		local char = string.sub(text, index, index)
		if char == '"' or char == "'" then
			index = string.find(text, char, index + 1, true) or #text
		elseif char == "(" or char == "{" or char == "[" or char == "<" then
			depth += 1
		elseif
			char == ")"
			or char == "}"
			or char == "]"
			or (char == ">" and string.sub(text, index - 1, index - 1) ~= "-")
		then
			depth -= 1
			if depth == 0 and visit(index, ")") then
				return index
			end
		elseif depth == 0 and visit(index, char) then
			return index
		end
		index += 1
	end
	return nil
end

-- Splits at `separator` (one character) where it is outside brackets and strings.
function values.split(text: string, separator: string): { string }
	local parts, start = {}, 1
	topLevel(text, function(index, char)
		if char == separator then
			table.insert(parts, trim(string.sub(text, start, index - 1)))
			start = index + 1
		end
		return false
	end)
	table.insert(parts, trim(string.sub(text, start)))
	return parts
end

-- Whether `text` is wrapped whole in one pair of parentheses: "(a | b)", not "(a) -> (b)".
local function wrapped(text: string): boolean
	return string.sub(text, 1, 1) == "(" and topLevel(text, function(_, char)
		return char == ")"
	end) == #text
end

-- Whether `text` is a function type: an arrow outside brackets.
local function isFunction(text: string): boolean
	return topLevel(text, function(index)
		return string.sub(text, index, index + 1) == "->"
	end) ~= nil
end

-- The type without nil: `string?`, `string | nil` and `(string)?` are `string`, optional.
function values.optional(text: string): (string, boolean)
	text = trim(text)
	local optional = false
	while true do
		if string.sub(text, -1) == "?" then
			text, optional = trim(string.sub(text, 1, -2)), true
		elseif wrapped(text) then
			text = trim(string.sub(text, 2, -2))
		else
			break
		end
	end
	local parts = values.split(text, "|")
	if #parts > 1 then
		local kept = {}
		for _, part in parts do
			if part == "nil" then
				optional = true
			elseif part ~= "" then
				table.insert(kept, part)
			end
		end
		text = table.concat(kept, " | ")
	end
	return text, optional or text == "nil"
end

-- The alias `text` names, if the module declares it.
local function alias(text: string, aliases: Aliases): string?
	return aliases[(string.gsub(text, "<.*$", ""))]
end

local example: (text: string, aliases: Aliases, depth: number) -> string?

local function tableExample(inner: string, aliases: Aliases, depth: number): string?
	local fields = {}
	for _, part in values.split(inner, ",") do
		for _, field in values.split(part, ";") do
			if field ~= "" then
				table.insert(fields, field)
			end
		end
	end
	if #fields == 0 then
		return "{}"
	end
	-- A map holds one entry, under the key a string argument has (`definitions[id]`, id "text").
	local keyType, valueType = string.match(fields[1], "^%[%s*(%a+)%s*%]%s*:%s*(.+)$")
	if string.sub(fields[1], 1, 1) == "[" then
		local item = if keyType == "string" or keyType == "number"
			then example(valueType :: string, aliases, depth + 1)
			else nil
		if not item or string.find(item, "^function%(%) return") then
			return "{}"
		end
		return if keyType == "string" then `\{ text = {item} }` else `\{ {item} }`
	end
	if #values.split(fields[1], ":") == 1 then
		local item = example(fields[1], aliases, depth + 1) -- an array
		return if item and not string.find(item, "^function%(%) return") then `\{ {item} }` else "{}"
	end
	local entries = {}
	for _, field in fields do
		local parts = values.split(field, ":")
		local key = string.match(parts[1], "([%a_][%w_]*)$")
		local fieldType, optional = values.optional(table.concat(parts, ":", 2))
		if not key then
			return nil
		end
		if not optional then
			local value = example(fieldType, aliases, depth + 1)
			-- A function with a body inside a table is one StyLua spreads out: leave it to a TODO.
			if not value or string.find(value, "^function%(%) return") then
				return nil
			end
			table.insert(entries, `{key} = {value}`)
		end
	end
	return if #entries == 0 then "{}" else `\{ {table.concat(entries, ", ")} }`
end

-- An expression of type `text`, or nil when the type is not one these rules build.
function example(text: string, aliases: Aliases, depth: number): string?
	local base, optional = values.optional(text)
	if depth > 6 or (optional and base == "nil") then
		return if optional then "nil" else nil
	end
	if PRIMITIVE[base] then
		return PRIMITIVE[base]
	elseif base == "any" or base == "unknown" then
		return "{}"
	elseif ROBLOX[base] then
		return ROBLOX[base].example
	elseif string.match(base, "^Enum%.[%a_][%w_]*$") then
		return `{base}:GetEnumItems()[1]` -- `Enum` is the engine's: only a module that names it needs it
	elseif string.match(base, '^"[^"]*"$') or string.match(base, "^'[^']*'$") or base == "true" or base == "false" then
		return base
	elseif isFunction(base) then
		local arrow = topLevel(base, function(index)
			return string.sub(base, index, index + 1) == "->"
		end) :: number
		local result = trim(string.sub(base, arrow + 2))
		if result == "()" or select(2, values.optional(result)) or string.sub(result, 1, 3) == "..." then
			return "function() end"
		end
		local value = example(result, aliases, depth + 1)
		return if value then `function() return {value} end` else nil
	elseif string.sub(base, 1, 1) == "{" and string.sub(base, -1) == "}" then
		return tableExample(string.sub(base, 2, -2), aliases, depth)
	end
	local parts = values.split(base, "|")
	if #parts > 1 then
		for _, part in parts do
			local value = example(part, aliases, depth + 1)
			if value then
				return value
			end
		end
		return nil
	end
	local named = alias(base, aliases)
	return if named then example(named, aliases, depth + 1) else nil
end

function values.example(text: string, aliases: Aliases): string?
	return example(text, aliases, 0)
end

-- The lines that make `name`, a record of type `text` that has functions (an interface, such as a
-- handle's methods), as a mock: every function a mock, returning an example of its result; nil
-- when the type is not such a record.
function values.interface(text: string, aliases: Aliases, name: string): { string }?
	local base = values.optional(text)
	local named = alias(base, aliases)
	base = if named then values.optional(named) else base
	if string.sub(base, 1, 1) ~= "{" or string.sub(base, -1) ~= "}" then
		return nil
	end
	local entries, returns = {}, {}
	for _, field in values.split(string.sub(base, 2, -2), ",") do
		local parts = values.split(field, ":")
		local key = string.match(parts[1], "^([%a_][%w_]*)$")
		local fieldType, optional = values.optional(table.concat(parts, ":", 2))
		if field == "" then
			continue -- after a trailing comma
		elseif not key or #parts < 2 then
			return nil
		elseif isFunction(fieldType) then
			table.insert(entries, `{key} = function() end`)
			local value = example(fieldType, aliases, 1)
			local returned = if value then string.match(value, "^function%(%) return (.*) end$") else nil
			if returned and returned ~= "{}" then -- `-> any` returns nil
				table.insert(returns, `Playthrough.mocked({name}.{key}).mockReturnValue({returned})`)
			end
		elseif not optional then
			local value = example(fieldType, aliases, 1)
			if not value then
				return nil
			end
			table.insert(entries, `{key} = {value}`)
		end
	end
	if not string.find(table.concat(entries, ","), "function() end", 1, true) then
		return nil
	end
	local lines = { `local {name} = Playthrough.mock(\{ {table.concat(entries, ", ")} })` }
	table.move(returns, 1, #returns, 2, lines)
	return lines
end

-- What `typeof` gives for a value of type `text` (without nil), or nil when it cannot tell.
function values.kind(text: string, aliases: Aliases, depth: number?): string?
	local base = values.optional(text)
	local level = depth or 0
	if level > 6 then
		return nil
	elseif PRIMITIVE[base] or ROBLOX[base] then
		return base
	elseif string.match(base, '^"[^"]*"$') or string.match(base, "^'[^']*'$") then
		return "string"
	elseif base == "true" or base == "false" then
		return "boolean"
	elseif isFunction(base) then
		return "function"
	elseif string.sub(base, 1, 1) == "{" then
		return "table"
	end
	local parts = values.split(base, "|")
	if #parts > 1 then
		local kind = values.kind(parts[1], aliases, level + 1)
		for _, part in parts do
			if values.kind(part, aliases, level + 1) ~= kind then
				return nil
			end
		end
		return kind
	end
	local named = alias(base, aliases)
	return if named then values.kind(named, aliases, level + 1) else nil
end

-- The edge cases of a parameter of type `text`: per type, and nil when it is optional.
function values.edges(text: string, aliases: Aliases): { Edge }
	local base, optional = values.optional(text)
	-- A union of kinds (`number | BigNum`) is built as its first part, and gets that part's.
	local kind = values.kind(base, aliases) or values.kind(values.split(base, "|")[1], aliases)
	local out: { Edge } = {}
	local typed: { Edge } = EDGES[kind or base] or {}
	for _, edge in typed do
		table.insert(out, edge)
	end
	local roblox = if kind then ROBLOX[kind] else nil
	if roblox and roblox.edge then
		table.insert(out, roblox.edge)
	end
	-- An empty array or map; a record needs its fields, and an example that is `{}` already is one.
	local resolved = alias(base, aliases) or base
	if kind == "table" and string.sub(resolved, 1, 1) == "{" and example(base, aliases, 0) ~= "{}" then
		local first = values.split(string.sub(resolved, 2, -2), ",")[1]
		if string.sub(first, 1, 1) == "[" or #values.split(first, ":") == 1 then
			table.insert(out, { label = "an empty table", code = "{}" })
		end
	end
	if optional then
		table.insert(out, { label = "nil", code = "nil" })
	end
	return out
end

return values
