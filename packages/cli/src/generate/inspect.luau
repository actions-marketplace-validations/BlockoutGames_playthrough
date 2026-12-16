--!strict
-- What a ModuleScript exports and which of it the specs test, read from source with the coverage
-- instrumenter's lexer and parser. Nothing is run.
--
-- Exports are the functions of the table the module returns: `return M` or `return { ... }`, or
-- either frozen (`return table.freeze(M)`).
-- They are `function M.foo()`, `function M:bar()`, `M.foo = function() end`, `M.foo = foo` of a
-- local function, and `foo = ...` entries of the returned table (or of `local M = { ... }`).
-- `M.new` is a constructor; a `:` function, or one whose first parameter is `self`, is a method.
-- Names that start with `_` are private and left out.
--
-- Tested, a heuristic: a spec file whose require names the module (as --only-changed reads
-- requires: `require("../src/Shop")`, `require(script.Parent.Shop)`) tests a member in each of
-- its `test`/`it` calls that calls `Alias.member(` or `Alias:member(` (Alias: the local the
-- require is assigned to), calls `:member(` on anything when the member is a method, or has the
-- member's name as a whole word in its title or in an enclosing `describe` title.

local fs = require("@lune/fs")
local changed = require("../specs/changed")
local lexer = require("../coverage/instrument/lexer")
local statements = require("../coverage/instrument/statements")

local inspect = {}

export type Param = { name: string, type: string?, optional: boolean }
export type TestRef = { file: string, line: number, name: string }
export type Member = {
	name: string,
	kind: "function" | "method" | "constructor",
	line: number,
	params: { Param },
	returns: string?, -- the annotated return type
	returnsValue: boolean, -- whether a `return` in its body has a value
	tests: { TestRef },
}
export type TypeInfo = { name: string, line: number, text: string, exported: boolean }
export type Report = {
	version: number,
	module: string,
	name: string, -- the name the module is required by
	members: { Member },
	types: { TypeInfo },
	specs: { string }, -- the spec files that require it
}

type Token = lexer.Token

-- The text of tokens first..last, as written.
local function textOf(source: string, tokens: { Token }, first: number, last: number): string
	return string.sub(source, tokens[first].start, tokens[last].start + #tokens[last].value - 1)
end

-- The index of the bracket that closes the one at `open`.
local function closing(tokens: { Token }, open: number): number
	local depth = 0
	for index = open, #tokens do
		local token = tokens[index]
		if token.kind == "symbol" and (token.value == "(" or token.value == "{" or token.value == "[") then
			depth += 1
		elseif token.kind == "symbol" and (token.value == ")" or token.value == "}" or token.value == "]") then
			depth -= 1
			if depth == 0 then
				return index
			end
		end
	end
	return #tokens
end

local function isOptional(text: string?): boolean
	if not text then
		return false
	end
	local trimmed = string.match(text, "^%s*(.-)%s*$") :: string
	return string.sub(trimmed, -1) == "?"
		or string.find(trimmed, "|%s*nil%f[^%w_]") ~= nil
		or string.find(trimmed, "^nil%s*|") ~= nil
end

-- The members and type declarations of a module's source.
function inspect.source(source: string): ({ Member }, { TypeInfo })
	local found, functions = statements.find(source)
	local tokens = lexer.tokenize(source)
	local indexAt: { [number]: number } = {}
	for index, token in tokens do
		indexAt[token.start] = index
	end
	local byAt: { [number]: statements.Function } = {}
	local locals: { [string]: statements.Function } = {}
	for _, fn in functions do
		byAt[fn.at] = fn
		if fn.depth == 0 and not string.find(fn.name, "[%.:]") then
			locals[fn.name] = fn
		end
	end

	-- Top-level statements, by their first token. The parser leaves type declarations out (they do
	-- not run), so they are found by their tokens: `type Name =` or `type Name<`.
	local top: { number } = {}
	local starts: { [number]: boolean } = {}
	for _, statement in found do
		starts[indexAt[statement.start]] = true
		if statement.depth == 0 then
			table.insert(top, indexAt[statement.start])
		end
	end
	local declarations = {}
	for index, token in tokens do
		local after = tokens[index + 2]
		if
			token.kind == "name"
			and token.value == "type"
			and tokens[index + 1].kind == "name"
			and after
			and (after.value == "=" or after.value == "<")
		then
			local exported = tokens[index - 1] and tokens[index - 1].value == "export"
			local first = if exported then index - 1 else index
			starts[first] = true
			table.insert(declarations, { first = first, name = tokens[index + 1].value, exported = exported })
		end
	end
	local types: { TypeInfo } = {}
	for _, declaration in declarations do
		local last = declaration.first + 1
		while last < #tokens and not starts[last + 1] do
			last += 1
		end
		table.insert(types, {
			name = declaration.name,
			line = tokens[declaration.first].line,
			text = textOf(source, tokens, declaration.first, last),
			exported = declaration.exported,
		})
	end

	-- What the module returns: a name, or a table constructor's tokens.
	local returned: string? = nil
	local tableAt: number? = nil
	local final = top[#top]
	if final and tokens[final].value == "return" and tokens[final].kind == "keyword" then
		local value = tokens[final + 1]
		local at = final + 1
		-- `return table.freeze(M)` exports what `return M` would.
		local freeze = tokens[final + 3]
		if value.value == "table" and freeze and freeze.value == "freeze" and tokens[final + 5] then
			at = final + 5
			value = tokens[at]
		end
		if value.kind == "name" then
			returned = value.value
		elseif value.value == "{" then
			tableAt = at
		end
	end
	if returned then
		for _, first in top do
			local a, b, c, d = table.unpack(tokens, first, first + 3)
			if a.value == "local" and b.value == returned and c.value == "=" and d and d.value == "{" then
				tableAt = first + 3
			end
		end
	end

	local members: { Member } = {}
	local seen: { [string]: boolean } = {}
	local function add(name: string, fn: statements.Function?, colon: boolean)
		if not fn or seen[name] or string.sub(name, 1, 1) == "_" then
			return
		end
		seen[name] = true
		local params: { Param } = {}
		for _, param in fn.params do
			table.insert(params, {
				name = param.name,
				type = param.type,
				optional = param.name == "..." or isOptional(param.type),
			})
		end
		local method = colon or (params[1] ~= nil and params[1].name == "self")
		if method and not colon then
			table.remove(params, 1)
		end
		table.insert(members, {
			name = name,
			kind = if name == "new" then "constructor" elseif method then "method" else "function",
			line = fn.line,
			params = params,
			returns = fn.returns,
			returnsValue = fn.returnsValue,
			tests = {},
		})
	end

	-- Entries of a table constructor: `name = function ... end` and `name = localFunction`.
	if tableAt then
		local close = closing(tokens, tableAt)
		local index = tableAt + 1
		while index < close do
			local token = tokens[index]
			local body = if token.value == "function" then byAt[token.start] else nil
			if token.kind == "symbol" and (token.value == "(" or token.value == "{" or token.value == "[") then
				index = closing(tokens, index)
			elseif body then
				index = indexAt[body.finish - 3] -- its `end`
			elseif
				token.kind == "name"
				and tokens[index + 1].value == "="
				and (tokens[index - 1].value == "{" or tokens[index - 1].value == "," or tokens[index - 1].value == ";")
			then
				local value = tokens[index + 2]
				add(token.value, if value.value == "function" then byAt[value.start] else locals[value.value], false)
			end
			index += 1
		end
	end

	if returned then
		for _, at in top do
			local first = tokens[at]
			if first.value == "function" then
				local fn = byAt[first.start]
				local owner, separator, name = string.match(fn and fn.name or "", "^([%a_][%w_]*)([%.:])([%a_][%w_]*)$")
				if owner == returned then
					add(name :: string, fn, separator == ":")
				end
			elseif first.value == returned and tokens[at + 1].value == "." then
				-- M.foo = function ... end, or M.foo = foo
				local name, equals, value = table.unpack(tokens, at + 2, at + 4)
				if name.kind == "name" and equals.value == "=" and value then
					add(name.value, if value.value == "function" then byAt[value.start] else locals[value.value], false)
				end
			end
		end
	end
	table.sort(members, function(a, b)
		return a.line < b.line
	end)
	return members, types
end

-- The title of a call's first argument, when it is a quoted string.
local function title(token: Token): string?
	if token.kind ~= "string" then
		return nil
	end
	return string.match(token.value, '^"(.*)"$')
		or string.match(token.value, "^'(.*)'$")
		or string.match(token.value, "^`(.*)`$")
end

local function hasWord(text: string, word: string): boolean
	return string.find(text, "%f[%w_]" .. string.gsub(word, "%p", "%%%0") .. "%f[^%w_]") ~= nil
end

-- The locals `text` assigns a require of the module `name` to: `local Shop = require(...)`.
function inspect.aliases(text: string, name: string): { string }
	local out = {}
	for alias, call in string.gmatch(text, "local%s+([%a_][%w_]*)%s*=%s*require%s*(%b())") do
		if hasWord(call :: string, name) then
			table.insert(out, alias)
		end
	end
	return out
end

-- For one spec file's source: the tests of each member, by member name, or nil when the spec
-- does not require the module.
function inspect.usages(file: string, text: string, moduleName: string, members: { Member }): { [string]: { TestRef } }?
	if not changed.names(text, moduleName) then
		return nil
	end
	local aliases: { [string]: boolean } = {}
	for _, alias in inspect.aliases(text, moduleName) do
		aliases[alias] = true
	end
	local ok, tokens = pcall(lexer.tokenize, text)
	if not ok then
		return {}
	end
	-- test("title", ...), it(...), test.only(...), describe(...): their titles and token spans.
	type Block = { describe: boolean, title: string, line: number, first: number, last: number }
	local blocks: { Block } = {}
	for index, token in tokens do
		if token.kind == "name" and (token.value == "test" or token.value == "it" or token.value == "describe") then
			local open = index + 1
			if tokens[open].value == "." and tokens[open + 1].kind == "name" then
				open += 2
			end
			local name = if tokens[open].value == "(" then title(tokens[open + 1]) else nil
			if name and tokens[index - 1].value ~= "." and tokens[index - 1].value ~= ":" then
				table.insert(blocks, {
					describe = token.value == "describe",
					title = name,
					line = token.line,
					first = open,
					last = closing(tokens, open),
				})
			end
		end
	end
	local out: { [string]: { TestRef } } = {}
	for _, member in members do
		local refs = {}
		for _, block in blocks do
			if block.describe then
				continue
			end
			local hit = hasWord(block.title, member.name)
			for _, outer in blocks do
				if outer.describe and outer.first < block.first and outer.last > block.last then
					hit = hit or hasWord(outer.title, member.name)
				end
			end
			local index = block.first
			while not hit and index < block.last do
				local token, after = tokens[index], tokens[index + 1]
				if token.kind == "name" and aliases[token.value] and (after.value == "." or after.value == ":") then
					hit = tokens[index + 2].value == member.name
				elseif member.kind == "method" and token.value == ":" then
					hit = after.value == member.name and tokens[index + 2].value == "("
				end
				index += 1
			end
			if hit then
				table.insert(refs, { file = file, line = block.line, name = block.title })
			end
		end
		out[member.name] = refs
	end
	return out
end

-- Inspects the module at `file` against the spec files `specs`.
function inspect.module(file: string, specs: { string }): Report
	local source = fs.readFile(file)
	local name = changed.moduleName(file) or error(`{file} is not a Luau file`, 0)
	local ok, members, types = pcall(inspect.source, source)
	if not ok then
		error(`{file}: {members}`, 0)
	end
	local requiring = {}
	for _, spec in specs do
		if spec == file then
			continue
		end
		local read, text = pcall(fs.readFile, spec)
		local found = if read then inspect.usages(spec, text, name, members) else nil
		if found then
			table.insert(requiring, spec)
			for _, member in members do
				for _, ref in found[member.name] do
					table.insert(member.tests, ref)
				end
			end
		end
	end
	return { version = 1, module = file, name = name, members = members, types = types, specs = requiring }
end

return inspect
