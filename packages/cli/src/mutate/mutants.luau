--!strict
-- The mutants of a Luau file: copies with one small bug each, the kind a test should catch
-- (`<` for `<=`, `-` for `+`, `or` for `and`, `false` for `true`, `not` dropped). A mutant that
-- does not compile (`<` inside a type, `-1` made `+1`) is left out.
--
-- Every copy, the unchanged one included, calls `_G[TICK]()` at the start of each loop body, so
-- a mutant that loops forever can be stopped: the caller's TICK errors once it has run too long.

local luau = require("@lune/luau")
local lexer = require("../coverage/instrument/lexer")

local mutants = {}

mutants.TICK = "__PTtick"

local SWAPS: { [string]: string } = {
	["<"] = "<=",
	["<="] = "<",
	[">"] = ">=",
	[">="] = ">",
	["=="] = "~=",
	["~="] = "==",
	["+"] = "-",
	["-"] = "+",
	["*"] = "/",
	["/"] = "*",
	["+="] = "-=",
	["-="] = "+=",
	["and"] = "or",
	["or"] = "and",
	["true"] = "false",
	["false"] = "true",
	["not"] = "",
}

export type Mutant = {
	line: number,
	start: number, -- the byte the changed token starts at
	from: string,
	to: string,
	source: string,
}

local function replacement(token: lexer.Token): string?
	-- Numbers are left alone: a bound one higher is mostly noise, as in other mutation tools.
	return if token.kind == "symbol" or token.kind == "keyword" then SWAPS[token.value] else nil
end

-- The source with a tick after every `do` and `repeat`, and token `index` (if given) replaced.
local function build(source: string, tokens: { lexer.Token }, index: number?, with: string?): string
	local parts = {}
	local at = 1
	for i, token in tokens do
		if i == index or token.value == "do" or token.value == "repeat" then
			local finish = token.start + #token.value
			table.insert(parts, string.sub(source, at, token.start - 1))
			if i == index then
				table.insert(parts, with :: string)
			else
				table.insert(parts, `{token.value} _G.{mutants.TICK}();`)
			end
			at = finish
		end
	end
	table.insert(parts, string.sub(source, at))
	return table.concat(parts)
end

local function compiles(source: string): boolean
	return (pcall(luau.compile, source))
end

-- The unchanged file, with its ticks: the baseline every mutant is compared with.
function mutants.baseline(source: string): string
	return build(source, lexer.tokenize(source))
end

-- Every mutant of `source` that compiles, in source order; and how many did not compile.
function mutants.of(source: string): ({ Mutant }, number)
	local tokens = lexer.tokenize(source)
	local found: { Mutant } = {}
	local skipped = 0
	for index, token in tokens do
		local to = replacement(token)
		if to then
			local mutated = build(source, tokens, index, to)
			if compiles(mutated) then
				table.insert(
					found,
					{ line = token.line, start = token.start, from = token.value, to = to, source = mutated }
				)
			else
				skipped += 1
			end
		end
	end
	return found, skipped
end

return mutants
