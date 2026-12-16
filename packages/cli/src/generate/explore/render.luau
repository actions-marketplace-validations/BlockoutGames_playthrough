--!strict
-- A test from a call the generator ran and what it saw: the call, then an expectation of the exact
-- value it returned, the error it raised, the arguments or subject it changed, and the calls it
-- made to a mocked library. Laid out as StyLua would, for a test body two tabs deep.

local literal = require("./literal")
local sandbox = require("./sandbox")
local search = require("./search")

local render = {}

export type Test = {
	name: string,
	member: string,
	kind: "main" | "edge",
	code: string,
	snippet: string,
}

local WIDTH = 120
local BODY = 8 -- columns before a test body's lines: two tabs
local ORDINALS = { "first", "second", "third", "fourth", "fifth" }
local RESERVED = { result = true, test = true, expect = true, Playthrough = true, describe = true }

-- At most `size` bytes of `text`, never half a character.
local function cut(text: string, size: number): string
	local out = string.sub(text, 1, size)
	while utf8.len(out) == nil do
		out = string.sub(out, 1, -2)
	end
	return out
end

-- The first line of an error's message, at most 100 bytes of it, for toThrow.
local function fragment(message: string): string
	return cut(string.match(message, "^[^\n]*") :: string, 100)
end

-- At most 40 bytes of `text`, cut at a space, for a test's name.
local function clip(text: string): string
	if #text <= 40 then
		return text
	end
	return (string.match(string.sub(text, 1, 41), "^(.*%S)%s") or cut(text, 40)) .. "..."
end

-- A short word for a value, for a test's name: its literal when short, else its kind.
local function short(value: any): string
	if type(value) == "table" and value.className then
		return `a {value.className}`
	end
	local text = literal.write(value, { budget = 40 })
	local any = if text then string.match(text, '^expect%.any%("(%a+)"%)$') else nil
	if any then
		return `a {any}`
	elseif text and #text <= 30 and not string.find(text, "\n") then
		return text
	end
	local kind = typeof(value)
	return if kind == "table" then "a table" elseif kind == "string" then "a string" else `a {kind}`
end

-- Whether `line` fits at the body's depth.
local function fits(line: string, extra: number?): boolean
	return BODY + (extra or 0) + #line <= WIDTH and not string.find(line, "\n")
end

-- The lines that expect `subject` (an expression) to be `value`.
local function expectation(subject: string, value: any): string
	local kind = typeof(value)
	if value == nil then
		return `expect({subject}).toBeNil()`
	elseif kind == "number" and value ~= value then
		return `expect({subject}).toBeNan()`
	elseif kind == "boolean" or kind == "number" or kind == "string" then
		local head = `expect({subject}).toBe(`
		return `{head}{literal.write(value, { used = #head + 1, indent = 2 }) or "nil"})`
	elseif kind == "function" then
		return `expect(typeof({subject})).toBe("function")`
	elseif kind == "table" and value.className then -- a stage's Instance (sandbox's copy)
		return `expect({subject}.ClassName).toBe({literal.string(value.className)})\n`
			.. `expect({subject}:GetFullName()).toBe({literal.string(value.fullName)})`
	end
	local head = `expect({subject}).toEqual(`
	local text = literal.write(value, { matchers = true, indent = 2, used = #head + 1 })
	if text then
		-- Written two tabs deep; the lines after the first get those tabs from the test's layout.
		return `{head}{(string.gsub(text, "\n\t\t", "\n"))})`
	elseif kind == "table" and #value > 0 then
		return `expect(#{subject}).toBe({#value})`
	end
	return `expect(typeof({subject})).toBe("{kind}")`
end

-- The test for `candidate` from what it did.
function render.test(
	candidate: sandbox.Candidate,
	observation: sandbox.Observation,
	kind: "main" | "edge",
	fences: { [string]: string },
	tests: { [string]: boolean }, -- test names already used
	clash: ((name: string) -> string?)? -- what tells this test from the one named `name`
): Test
	local lines = table.clone(candidate.setup)
	local args = table.clone(candidate.args)
	local taken: { [string]: boolean } = table.clone(RESERVED)
	for _, name in fences do
		taken[name] = true
	end
	taken[string.match(candidate.target, "^[%w_]+") :: string] = true
	if candidate.subject then
		taken[candidate.subject] = true
	end
	local function nameFor(wanted: string?, index: number): string
		local name = if wanted and string.match(wanted, "^[%a_][%w_]*$") then wanted else `arg{index}`
		while taken[name] do
			name ..= "Value"
		end
		taken[name] = true
		return name
	end
	local names = candidate.names or {}
	-- Arguments the call changes are checked afterwards, so they need a name; the subject has one,
	-- and is checked as the subject.
	local hoisted: { [number]: string } = {}
	for index in observation.changed do
		if args[index] ~= candidate.subject then
			hoisted[index] = nameFor(names[index], index)
		end
	end
	local function call(): string
		local shown = {}
		for index, code in args do
			table.insert(shown, hoisted[index] or code)
		end
		return `{candidate.target}({table.concat(shown, ", ")})`
	end
	-- Too wide (inside the widest wrapper it may get): every argument gets a line of its own.
	if not fits(call(), 30) then
		for index, code in args do
			if code ~= candidate.subject then
				hoisted[index] = hoisted[index] or nameFor(names[index], index)
			end
		end
	end
	for index, code in args do
		if hoisted[index] then
			local head = `local {hoisted[index]} = `
			local plain, value = search.value(code)
			if plain and not fits(head .. code) then
				-- Laid out over lines, two tabs deep; the test's layout adds the lines' first tab.
				local spread = literal.write(value, { indent = 2, used = #head }) or code
				code = string.gsub(spread, "\n\t\t", "\n")
			end
			table.insert(lines, head .. code)
		end
	end
	local invoked = call()

	local outcome
	if not observation.ok then
		local message = observation.error
		local raw = observation.raw
		local pattern = if message and not (type(raw) == "table" and raw.message == nil)
			then `({literal.string(fragment(message))})`
			else "()"
		table.insert(lines, "expect(function()")
		table.insert(lines, `\t{invoked}`)
		table.insert(lines, `end).toThrow{pattern}`)
		outcome = if message then `errors with {literal.string(clip(fragment(message)))}` else "errors"
	else
		local values = observation.values
		if values.n == 1 then
			local inline = expectation(invoked, values[1])
			if fits(inline) then -- an Instance's two lines never fit: the call is made once
				table.insert(lines, inline)
			else
				table.insert(lines, `local result = {invoked}`)
				table.insert(lines, expectation("result", values[1]))
			end
			outcome = `returns {short(values[1])}`
		elseif values.n > 1 then
			local locals = {}
			for index = 1, math.min(values.n, #ORDINALS) do
				table.insert(locals, ORDINALS[index])
			end
			table.insert(lines, `local {table.concat(locals, ", ")} = {invoked}`)
			for index, name in locals do
				table.insert(lines, expectation(name, values[index]))
			end
			local shown = {}
			for index = 1, #locals do
				table.insert(shown, short(values[index]))
			end
			outcome = `returns {table.concat(shown, ", ")}`
		else
			table.insert(lines, invoked)
			outcome = "runs"
		end
	end
	if observation.advance then
		table.insert(lines, observation.advance)
	end
	local changedNames = {}
	for index, name in hoisted do
		if observation.changed[index] ~= nil then
			table.insert(changedNames, name)
			table.insert(lines, expectation(name, observation.changed[index]))
		end
	end
	if observation.subjectChanged and candidate.subject then
		local check = expectation(candidate.subject, observation.subject)
		if select(2, string.gsub(check, "\n", "")) <= 12 then
			table.insert(lines, check)
			table.insert(changedNames, candidate.subject)
		end
	end
	-- Calls to the mocked libraries, then to the mocks the arguments hold: three at most.
	local made = {}
	for _, io in observation.io do
		table.insert(made, { name = `{fences[io.library]}.{io.name}`, args = io.args })
	end
	for _, each in observation.calls or ({} :: { sandbox.MockCall }) do
		table.insert(made, { name = `{each.holder}.{each.name}`, args = each.args })
	end
	local seen: { [string]: boolean } = {}
	local checked = 0
	local called = {}
	for _, each in made do
		local passed = {}
		for at = 1, each.args.n or #each.args do
			table.insert(passed, literal.write(each.args[at], { matchers = true, budget = 200 }) or "expect.anything()")
		end
		local line = `expect({each.name}).toHaveBeenCalledWith({table.concat(passed, ", ")})`
		if not fits(line) then
			-- Too wide: an argument a line, as StyLua lays it out.
			local spread = {}
			for at = 1, each.args.n or #each.args do
				local text = literal.write(each.args[at], { matchers = true, budget = 400, indent = 3 })
				table.insert(spread, "\t" .. string.gsub(text or "expect.anything()", "\n\t\t", "\n"))
			end
			line = `expect({each.name}).toHaveBeenCalledWith(\n{table.concat(spread, ",\n")}\n)`
		end
		if not seen[line] and checked < 3 and select(2, string.gsub(line, "\n", "")) <= 12 then
			seen[line] = true
			checked += 1
			table.insert(lines, line)
			if not table.find(called, each.name) then
				table.insert(called, each.name)
			end
		end
	end
	if observation.output then
		local line = `expect(stage:output()).toEqual({literal.write(observation.output, { indent = 2, used = 32 })})`
		table.insert(lines, (string.gsub(line, "\n\t\t", "\n")))
	end
	table.sort(changedNames)
	if outcome == "runs" and #changedNames > 0 then
		outcome = `changes {table.concat(changedNames, " and ")}`
	elseif outcome == "runs" and #called > 0 then
		outcome = `calls {table.concat(called, " and ")}`
	elseif outcome == "runs" and observation.output then
		outcome = "prints"
	end

	local member = candidate.member
	local argsText = table.concat(candidate.args, ", ")
	local head = if #argsText <= 40 and not string.find(argsText, "\n")
		then `{member}({argsText})`
		elseif candidate.label then `{member} with {candidate.label}`
		else member
	local name = if candidate.after then `after {candidate.after}, {head} {outcome}` else `{head} {outcome}`
	local why = if tests[name] and clash then clash(name) else nil
	name = if why then `{name} {why}` else name
	local first, count = name, 1
	while tests[name] do
		count += 1
		name = `{first} ({count})`
	end
	local body = {}
	for _, line in lines do
		table.insert(body, "\t" .. string.gsub(line, "\n", "\n\t"))
	end
	local code = `test({literal.string(name)}, function()\n{table.concat(body, "\n")}\nend)`
	return {
		name = name,
		member = member,
		kind = kind,
		code = code,
		snippet = (string.gsub(code, "[%$}\\]", "\\%0")),
	}
end

-- What tells two calls apart, for their names: the first branch `mine` (coverage counters) took
-- that `theirs` did not, as `when <condition>` or `unless <condition>`, read from the source's
-- lines. Every arm of an `if` counts at the `if`'s line; arm k > 0 is its k-th `elseif`, at the
-- `if`'s indent, or the `else`, which runs unless the last condition held.
function render.when(
	lines: { string },
	branches: { { line: number, block: number, arm: number } },
	functions: number,
	mine: { [number]: number },
	theirs: { [number]: number }
): string?
	for index, branch in branches do
		local key = -(functions + index)
		local text = lines[branch.line]
		local condition = string.match(text, "if%s+(.-)%s+then")
		if not mine[key] or theirs[key] or not condition then
			continue
		elseif branch.arm == 0 then
			return `when {condition}`
		end
		local indent, arm = string.match(text, "^%s*"), branch.arm
		for at = branch.line + 1, #lines do
			local other = string.match(lines[at], `^{indent}elseif%s+(.-)%s+then`)
			if other then
				condition, arm = other, arm - 1
				if arm == 0 then
					return `when {condition}`
				end
			elseif string.match(lines[at], `^{indent}end`) then
				break
			end
		end
		return `unless {condition}`
	end
	return nil
end

return render
