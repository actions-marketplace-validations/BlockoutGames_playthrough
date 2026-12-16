--!strict
-- Adds line-coverage counters to a Luau file. Before each statement it inserts a counter for the
-- statement's line, on that same line, so every line number (and so every traceback and failure
-- line) stays what it was. The counters live in `_G[Protocol.COVERAGE_GLOBAL][key][line]`, which
-- the host reads after the run: the Studio harness on the server and on each client, the unit
-- runner in Lune.
--
--   local result = instrument.apply(source, "src/Shared/Price.luau")
--   result.source  -- the instrumented code
--   result.lines   -- the lines that hold a statement, sorted: what 100% means for this file
--   result.functions -- each function's name and line; function k counts calls at key -k
--   result.branches  -- each arm of an `if`, an if-expression, `and` and `or`; branch k counts at
--                       key -(#functions + k)
--
-- An arm inside an expression is counted by wrapping it so its value is unchanged: a result as
-- `(hit(k) or (value))`, where `hit` returns nothing; the left side of `and` as
-- `falsy(k, left)`, which counts when the left side alone decides, and returns it.

local Protocol = require("../../../runtime/src/Shared/Protocol")
local statements = require("@self/statements")

local instrument = {}

-- The local the counters are reached through; unlikely to clash with a game's own names.
local LOCAL = "__PT"

-- "local" keeps the file's counters in one local: fast. "global" reaches them through _G every
-- time, for a file that already uses all 200 of Luau's locals.
export type Form = "local" | "global"

export type Function = { name: string, line: number }
export type Branch = { line: number, block: number, arm: number }
export type Result = { source: string, lines: { number }, functions: { Function }, branches: { Branch } }

-- The helpers that count arms inside expressions, by name: hit counts, falsy and truthy count
-- when the value is so and return it.
local HELPERS = { hit = "__PTh", falsy = "__PTf", truthy = "__PTt" }

local function prelude(key: string, form: Form, helpers: boolean): string
	-- One line's worth of code, put before the first statement, so no line moves.
	local global = `_G.{Protocol.COVERAGE_GLOBAL}`
	local quoted = string.format("%q", key)
	local create = `local g = {global} if not g then g = \{} {global} = g end`
	if form == "global" then
		-- Globals, as a file in this form has no locals to spare; shared by every such file.
		local functions = if helpers
			then `_G.{HELPERS.hit} = _G.{HELPERS.hit} or function(f, k) local t = {global}[f] t[k] = (t[k] or 0) + 1 end `
				.. `_G.{HELPERS.falsy} = _G.{HELPERS.falsy} or function(f, k, v) if not v then _G.{HELPERS.hit}(f, k) end return v end `
				.. `_G.{HELPERS.truthy} = _G.{HELPERS.truthy} or function(f, k, v) if v then _G.{HELPERS.hit}(f, k) end return v end `
			else ""
		return `do {create} if not g[{quoted}] then g[{quoted}] = \{} end end; {functions}`
	end
	local functions = if helpers
		then `local function {HELPERS.hit}(k) {LOCAL}[k] = ({LOCAL}[k] or 0) + 1 end `
			.. `local function {HELPERS.falsy}(k, v) if not v then {HELPERS.hit}(k) end return v end `
			.. `local function {HELPERS.truthy}(k, v) if v then {HELPERS.hit}(k) end return v end `
		else ""
	return `local {LOCAL} do {create} {LOCAL} = g[{quoted}] if not {LOCAL} then {LOCAL} = \{} g[{quoted}] = {LOCAL} end end; {functions}`
end

-- The text that opens a wrapped arm counted at `index`.
local function opening(wrap: string, index: number, key: string, form: Form): string
	local helper = if wrap == "value" then HELPERS.hit elseif wrap == "falsy" then HELPERS.falsy else HELPERS.truthy
	local args = if form == "global" then `{string.format("%q", key)}, {index}` else tostring(index)
	local call = if form == "global" then `_G.{helper}({args}` else `{helper}({args}`
	return if wrap == "value" then `({call}) or (` else `{call}, `
end

-- A counter for statement line `line`, or (negative) for function -`line`'s calls.
local function counter(line: number, key: string, form: Form): string
	local target = if form == "global" then `_G.{Protocol.COVERAGE_GLOBAL}[{string.format("%q", key)}]` else LOCAL
	return `{target}[{line}] = ({target}[{line}] or 0) + 1; `
end

-- Instruments `source`, identified as `key` in the counters; errors with the line when the file
-- is not valid Luau.
-- `expressions = false` leaves the arms of and, or and if-expressions uncounted.
-- Lines the source excludes from line coverage, by comment: `-- playthrough: ignore` after code
-- excludes its line, on a line of its own the next line with code; `-- playthrough: ignore start`
-- to `-- playthrough: ignore end` everything between. Text after the marker is the reason.
function instrument.ignored(source: string): { [number]: boolean }
	local ignored: { [number]: boolean } = {}
	local inBlock, pending = false, false
	local number = 0
	for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
		number += 1
		local code, mark = string.match(line, "^(.-)%-%-%s*playthrough:%s*ignore(.*)$")
		local word = if mark then string.match(mark, "^%s+(%a+)") else nil
		local hasCode = string.match(code or line, "%S") ~= nil and not string.match(line, "^%s*%-%-")
		if mark and (word == "start" or word == "end") then
			inBlock = word == "start"
		elseif mark and not hasCode then
			pending = true
		elseif mark or inBlock or (pending and hasCode) then
			ignored[number] = true
			pending = pending and inBlock
		end
	end
	return ignored
end

function instrument.apply(source: string, key: string, form: Form?, expressions: boolean?): Result
	assert(not string.find(key, "[\r\n]"), "a coverage key is one line")
	local resolved: Form = form or "local"
	local found, bodies, arms = statements.find(source)
	if expressions == false then
		local kept = {}
		for _, arm in arms do
			if not arm.wrap then
				table.insert(kept, arm)
			end
		end
		arms = kept
	end
	-- Each counter goes in at a position: statements before themselves, functions at the start
	-- of their body (a call counts even when the body is empty or on the definition's line),
	-- branches at the start of their arm, an implicit `else` just before the `if`'s `end`.
	-- `rank` orders counters at one position: an empty `then` arm's counter before the `else`.
	local inserts: { { start: number, key: number, rank: number, prefix: string, text: string?, finish: number? } } = {}
	local lines: { number } = {}
	local seen: { [number]: boolean } = instrument.ignored(source)
	for _, statement in found do
		table.insert(inserts, { start = statement.start, key = statement.line, rank = 2, prefix = "" })
		if not seen[statement.line] then
			seen[statement.line] = true
			table.insert(lines, statement.line)
		end
	end
	local functions: { Function } = {}
	for index, body in bodies do
		table.insert(inserts, { start = body.start, key = -index, rank = 0, prefix = "" })
		table.insert(functions, { name = body.name, line = body.line })
	end
	local branches: { Branch } = {}
	local helpers = false
	for index, arm in arms do
		local counterKey = -(#bodies + index)
		local wrap = arm.wrap
		if wrap and arm.finish then
			helpers = true
			-- Closings first at a position, then openings, the widest (enclosing) first.
			table.insert(inserts, {
				start = arm.start,
				key = counterKey,
				rank = 1,
				prefix = "",
				text = opening(wrap, counterKey, key, resolved),
				finish = arm.finish,
			})
			table.insert(inserts, {
				start = arm.finish,
				key = counterKey,
				rank = -1,
				prefix = "",
				text = if wrap == "value" then ")) " else ") ",
			})
		else
			local rank, prefix = if arm.implicit then 3 else 1, if arm.implicit then "else " else ""
			table.insert(inserts, { start = arm.start, key = counterKey, rank = rank, prefix = prefix })
		end
		table.insert(branches, { line = arm.line, block = arm.block, arm = arm.arm })
	end
	table.sort(inserts, function(a, b)
		if a.start ~= b.start then
			return a.start < b.start
		end
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		if a.finish and b.finish and a.finish ~= b.finish then
			return a.finish > b.finish
		end
		return a.key < b.key
	end)
	local parts = {}
	local cursor = 1
	for index, insert in inserts do
		table.insert(parts, string.sub(source, cursor, insert.start - 1))
		if index == 1 then
			table.insert(parts, prelude(key, resolved, helpers))
		end
		table.insert(parts, insert.text or (insert.prefix .. counter(insert.key, key, resolved)))
		cursor = insert.start
	end
	table.insert(parts, string.sub(source, cursor))
	table.sort(lines)
	return { source = table.concat(parts), lines = lines, functions = functions, branches = branches }
end

-- Like apply, but checked: the result is compiled, the global form is tried when the local one
-- does not compile, and a file that cannot be instrumented comes back unchanged with a reason
-- (it then counts as not measured rather than breaking the run).
function instrument.safe(
	source: string,
	key: string,
	compile: (source: string) -> any,
	expressions: boolean?
): (Result, string?)
	local problem = "not valid Luau"
	for _, form: Form in { "local" :: Form, "global" :: Form } do
		local ok, result = pcall(instrument.apply, source, key, form, expressions)
		if not ok then
			return { source = source, lines = {}, functions = {}, branches = {} }, tostring(result)
		end
		local compiled, reason = pcall(compile, result.source)
		if compiled then
			return result, nil
		end
		problem = tostring(reason)
	end
	return { source = source, lines = {}, functions = {}, branches = {} }, problem
end

return instrument
