--!strict
-- Writes Playthrough tests from an inspected module: per untested member, one test that calls it
-- with arguments built from its parameter types and checks what its return type promises, and
-- one test per edge case of each parameter. Where the exact result cannot be known, a TODO asks
-- for it. The same module, specs and settings always give the same text.
--
-- An existing spec only gains tests: they go before its spec function's closing `end)`, and
-- nothing it has is changed or removed.

local fs = require("@lune/fs")

local discover = require("../specs/discover")
local inspect = require("./inspect")
local paths = require("../util/paths")
local values = require("./values")

local spec = {}

export type Test = {
	name: string,
	member: string,
	kind: "main" | "edge",
	code: string, -- the test call, its first line unindented, its body indented one tab
	snippet: string, -- the same as a VS Code snippet, each argument a tab stop
}

type Member = inspect.Member
type Param = inspect.Param

local WIDTH = 120 -- StyLua's column_width, so generated lines are already formatted
local OPEN, MID, CLOSE = string.char(1), string.char(2), string.char(3) -- marks an argument
-- Names a generated test declares or uses, which a parameter's name must not shadow.
local ANY = { any = true, unknown = true }
local RESERVED = { result = true, test = true, expect = true, Playthrough = true, instance = true }

-- A require path from the spec file's folder to `target` (a path from the project root).
function spec.requirePath(specFile: string, target: string): string
	local segments = paths.segments(specFile)
	table.remove(segments)
	local relative = paths.relative(table.concat(segments, "/"), target)
	return if string.sub(relative, 1, 1) == "." then relative else "./" .. relative
end

-- How a spec requires Playthrough: the runtime's path from playthrough.toml, as the example spec
-- and fixtures/demo write it. The one place generated specs say it.
function spec.runtimeRequire(specFile: string, runtime: string): string
	return `local Playthrough = require("{spec.requirePath(specFile, runtime)}")`
end

-- The path a module is required by: without its extension; an init file by its folder.
function spec.moduleTarget(file: string): string
	return (string.gsub(string.gsub(file, "/init%.luau?$", ""), "%.luau?$", ""))
end

-- Where a module's spec goes. Inside `folder` (the level's `specs`) at the module's path, with
-- `src` folders and a leading `packages` left out: src/shop/Prices.luau is
-- tests/unit/shop/Prices.spec.luau. When `folder` is a glob, or the folder would not put the file
-- in `level` alone (`roots`), the file gets the level's suffix, which wins anywhere.
function spec.location(moduleFile: string, level: discover.Kind, roots: discover.Roots): string
	local segments = paths.segments(spec.moduleTarget(moduleFile))
	local name = table.remove(segments) :: string
	local folder = roots[level]
	local file
	if string.find(folder, "[%*%?%[{]") then
		file = paths.join(table.concat(segments, "/"), `{name}.{level}.luau`)
	else
		local mirrored = {}
		for index, segment in segments do
			if segment ~= "src" and not (index == 1 and segment == "packages") then
				table.insert(mirrored, segment)
			end
		end
		file = paths.join(folder, table.concat(mirrored, "/"), `{name}.spec.luau`)
		local claims = discover.claims(file, roots)
		if not (#claims == 1 and claims[1] == level) then
			file = (string.gsub(file, "%.spec%.luau$", `.{level}.luau`))
		end
	end
	return paths.normalize(file)
end

local function article(word: string): string
	return if string.match(word, "^[aeioAEIO]") then "an" else "a"
end

local NUMBERS = { "one", "two", "three", "four" }

-- What a test title calls a parameter's value: "number", "Vector3", a type's name, or "value".
local function noun(param: Param, aliases: values.Aliases): string
	if not param.type then
		return "value"
	end
	local base = values.optional(param.type)
	local kind = values.kind(base, aliases)
	if (kind == nil or kind == "table") and string.match(base, "^[%a_][%w_%.]*$") and not ANY[base] then
		return base
	end
	return kind or "value"
end

-- "two numbers", "a number and a string".
local function describeArgs(params: { Param }, aliases: values.Aliases): string
	local order, counts = {}, {}
	for _, param in params do
		local word = noun(param, aliases)
		if not counts[word] then
			table.insert(order, word)
		end
		counts[word] = (counts[word] or 0) + 1
	end
	local parts = {}
	for _, word in order do
		local count = counts[word]
		table.insert(
			parts,
			if count == 1 then `{article(word)} {word}` else `{NUMBERS[count] or tostring(count)} {word}s`
		)
	end
	if #parts <= 1 then
		return parts[1] or ""
	end
	return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
end

-- The return type a test checks: the first value of a pack, nil when there is nothing to check.
local function firstReturn(member: Member): (string?, boolean)
	local text = member.returns
	if not text then
		return nil, not member.returnsValue
	end
	text = string.match(text, "^%s*(.-)%s*$") :: string
	if text == "()" or text == "nil" then
		return nil, true
	end
	if string.sub(text, 1, 1) == "(" and string.sub(text, -1) == ")" then
		local parts = values.split(string.sub(text, 2, -2), ",")
		if #parts > 1 then
			text = parts[1]
		end
	end
	if string.sub(text, 1, 3) == "..." then
		return nil, false
	end
	return text, false
end

-- An argument for each parameter, and the TODO lines for those no rule could build.
function spec.arguments(params: { Param }, aliases: values.Aliases): ({ string }, { string })
	local args, todos = {}, {}
	for _, param in params do
		local mockName = if RESERVED[param.name] then param.name .. "Value" else param.name
		local interface = if param.type then values.interface(param.type, aliases, mockName) else nil
		local value = if param.type and not interface then values.example(param.type, aliases) else nil
		if interface then
			-- A record of functions: mocks, made above the call, that the test can check.
			table.move(interface, 1, #interface, #todos + 1, todos)
			value = mockName
		elseif value == nil and param.optional then
			value = "nil"
		elseif value == nil then
			value = "{} :: any"
			local wanted = if param.type then values.optional(param.type) else "value"
			table.insert(todos, `-- TODO: pass a real {wanted} for {param.name}`)
		end
		-- A callback that returns a value goes above the call: StyLua would spread it out there.
		local returned = string.match(value :: string, "^function%(%) return (.*) end$")
		if returned then
			local name = if RESERVED[param.name] then param.name .. "Function" else param.name
			table.insert(todos, `local function {name}()\n\treturn {returned}\nend`)
			value = name
		end
		table.insert(args, value :: string)
	end
	return args, todos
end

-- A call, its arguments marked for the snippet, trailing nils left out.
local function call(target: string, args: { string }, first: number): string
	local last = #args
	while last > 0 and args[last] == "nil" do
		last -= 1
	end
	local marked = {}
	for index = 1, last do
		table.insert(marked, `{OPEN}{first + index - 1}{MID}{args[index]}{CLOSE}`)
	end
	return `{target}({table.concat(marked, ", ")})`
end

local function unmarked(text: string): string
	return (string.gsub(text, OPEN .. "%d+" .. MID .. "(.-)" .. CLOSE, "%1"))
end

-- Marks `text` as tab stop `index` of a snippet (see spec.finish).
function spec.mark(index: number, text: string): string
	return `{OPEN}{index}{MID}{text}{CLOSE}`
end

-- Code with marked tab stops, as plain code and as a VS Code snippet.
function spec.finish(text: string): (string, string)
	local escaped = string.gsub(text, "[%$}\\]", "\\%0")
	return unmarked(text), (string.gsub(escaped, OPEN .. "(%d+)" .. MID .. "(.-)" .. CLOSE, "${%1:%2}"))
end

-- The width of a line as StyLua counts it: a tab is four.
local function width(line: string): number
	return #unmarked(line) + 3 * #(string.match(line, "^\t*") :: string)
end

-- Breaks a call line that is too wide one argument per line, as StyLua does.
local function wrapLine(line: string): string
	if width(line) <= WIDTH then
		return line
	end
	local indent, head, inner = string.match(line, "^(\t*)(.-%()(.*)%)$")
	if not indent then
		return line
	end
	local parts = {}
	for part in string.gmatch(inner :: string, OPEN .. "[^" .. CLOSE .. "]*" .. CLOSE) do
		table.insert(parts, `{indent}\t{part}`)
	end
	if #parts == 0 then
		return line
	end
	return `{indent}{head}\n{table.concat(parts, ",\n")}\n{indent})`
end

local function indent(code: string, prefix: string): string
	return (string.gsub(code, "[^\n]+", function(line)
		return prefix .. line
	end))
end

local function build(name: string, member: Member, kind: "main" | "edge", lines: { string }): Test
	local body = {}
	for _, line in lines do
		table.insert(body, wrapLine(line))
	end
	local text = `test("{name}", function()\n{indent(table.concat(body, "\n"), "\t")}\nend)`
	local code, snippet = spec.finish(text)
	return { name = name, member = member.name, kind = kind, code = code, snippet = snippet }
end

function spec.instanceName(alias: string): string
	local name = string.lower(string.sub(alias, 1, 1)) .. string.sub(alias, 2)
	return if name == alias or name == "result" or name == "test" or name == "expect" then "instance" else name
end

-- The module's type declarations, by name, as values.luau reads them.
-- The file a string require in `file` names (`require("./Result")`), if it exists.
local function requiredFile(file: string, path: string): string?
	local folder = string.match(file, "^(.*)/[^/]*$") or "."
	local inside = string.match(path, "^@self/(.*)$") -- an init file's own folder
	if not inside and string.match(file, "/init%.luau?$") then
		folder = string.match(folder, "^(.*)/[^/]*$") or "." -- an init file requires beside its folder
	end
	local parts = paths.segments(folder)
	for _, part in string.split(inside or path, "/") do
		if part == ".." then
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	local base = (if string.sub(folder, 1, 1) == "/" then "/" else "") .. table.concat(parts, "/")
	for _, ending in { ".luau", ".lua", "/init.luau", "/init.lua" } do
		if fs.isFile(base .. ending) then
			return base .. ending
		end
	end
	return nil
end

-- What a type declaration's text says the type is, without its comments.
local function typeText(text: string): string
	local uncommented = string.gsub(text, "%-%-[^\n]*", "")
	return string.match(uncommented, "=%s*(.*)$") or ""
end

-- The modules `source` (the module at `file`) requires into locals, by local name: by string
-- (`require("../Config")`) and, given the project's tree, by instance
-- (`require(ReplicatedStorage.Shared.Config)`, `require(script.Parent.Util)`).
function spec.requires(source: string, file: string, tree: any?): { { name: string, file: string } }
	local out = {}
	for name, path in string.gmatch(source, "local%s+([%a_][%w_]*)%s*=%s*require%s*%(%s*[\"'`]([^\"'`]+)") do
		local found = requiredFile(file, path :: string)
		if found then
			table.insert(out, { name = name, file = found })
		end
	end
	for name, path in string.gmatch(source, "local%s+([%a_][%w_]*)%s*=%s*require%s*%(%s*([%a_][%w_%.]*)%s*%)") do
		local parts = string.split(path :: string, ".")
		local service = string.match(source, `local%s+{parts[1]}%s*=%s*game:GetService%(%s*["']([%w_]+)["']`)
		local ok, found = pcall(function()
			local at = if parts[1] == "script" then tree.scriptOf(file) else tree.game:GetService(service)
			for index = 2, #parts do
				at = if parts[index] == "Parent" then at.Parent else at:FindFirstChild(parts[index])
			end
			return tree.fileOf(at)
		end)
		if ok and found then
			table.insert(out, { name = name :: string, file = found })
		end
	end
	return out
end

-- The module's own types, and those of the modules it requires (`Result.Result`).
function spec.typeAliases(report: inspect.Report, tree: any?): values.Aliases
	local aliases: values.Aliases = {}
	for _, info in report.types do
		aliases[info.name] = typeText(info.text)
	end
	local source = if fs.isFile(report.module) then fs.readFile(report.module) else ""
	for _, required in spec.requires(source, report.module, tree) do
		local name = required.name
		local read, _, types = pcall(inspect.source, fs.readFile(required.file))
		local found: { inspect.TypeInfo } = if read then types else {}
		for _, info in found do
			local text = typeText(info.text)
			aliases[`{name}.{info.name}`] = text
			aliases[info.name] = aliases[info.name] or text -- its types name each other unqualified
		end
	end
	return aliases
end

-- The tests of one member: the main one, then one per edge case of each parameter.
function spec.memberTests(member: Member, alias: string, report: inspect.Report): { Test }
	local aliases = spec.typeAliases(report)
	local setup, target, firstStop = {}, `{alias}.{member.name}`, 1
	if member.kind == "method" then
		target = `{alias}:{member.name}`
		for _, other in report.members do
			if other.kind == "constructor" then
				local args, todos = spec.arguments(other.params, aliases)
				local instance = spec.instanceName(alias)
				table.move(todos, 1, #todos, #setup + 1, setup)
				table.insert(setup, `local {instance} = {call(`{alias}.new`, args, 1)}`)
				target, firstStop = `{instance}:{member.name}`, #args + 1
				break
			end
		end
	end
	local args, todos = spec.arguments(member.params, aliases)
	local returned, void = firstReturn(member)
	local kind = if returned then values.kind(returned, aliases) else nil
	-- `any` may be nil, so it is checked as an optional value is.
	local optional = returned ~= nil and (select(2, values.optional(returned)) or ANY[returned] == true)
	local described = describeArgs(member.params, aliases)
	local with = if described == "" then "" else ` for {described}`

	-- The lines that call the member with `callArgs` and check its result.
	local function body(callArgs: { string }, todo: string): { string }
		local lines = table.clone(setup)
		local invoked = call(target, callArgs, firstStop)
		if void or (optional and not kind) then
			table.insert(lines, todo)
			table.insert(lines, "expect(function()")
			table.insert(lines, `\t{invoked}`)
			table.insert(lines, "end).never.toThrow()")
			return lines
		end
		table.insert(lines, `local result = {invoked}`)
		table.insert(lines, todo)
		if kind and optional then
			table.insert(lines, `expect(result == nil or typeof(result) == "{kind}").toBe(true)`)
		elseif kind then
			table.insert(lines, `expect(typeof(result)).toBe("{kind}")`)
		else
			table.insert(lines, "expect(result).toBeDefined()")
		end
		return lines
	end

	local title
	if member.kind == "constructor" then
		title = `new creates {article(alias)} {alias}` .. (if described == "" then "" else ` from {described}`)
	elseif void then
		title = `{member.name} runs` .. (if described == "" then "" else ` with {described}`)
	elseif kind then
		title = `{member.name} returns {article(kind)} {kind}{with}`
	elseif returned and string.match(returned, "^[%a_][%w_%.]*$") and not ANY[returned] then
		title = `{member.name} returns {article(returned)} {returned}{with}`
	else
		title = `{member.name} returns a value{with}`
	end
	local exact = if void
		then `-- TODO: expect what {member.name} changes`
		elseif optional and not kind then `-- TODO: expect({target}(...)).toEqual(<the exact value>)`
		else "-- TODO: expect(result).toEqual(<the exact value>)"
	local mainLines = table.clone(todos)
	for _, line in body(args, exact) do
		table.insert(mainLines, line)
	end
	local tests = { build(title, member, "main", mainLines) }

	for index, param in member.params do
		if param.name == "..." or not param.type then
			continue
		end
		for _, edge in values.edges(param.type, aliases) do
			local edgeArgs = table.clone(args)
			edgeArgs[index] = edge.code
			local todo = `-- TODO: expect the exact outcome; if {edge.label} should be refused, expect an error`
			local lines = table.clone(todos)
			for _, line in body(edgeArgs, todo) do
				table.insert(lines, line)
			end
			table.insert(tests, build(`{member.name} handles {edge.label} for {param.name}`, member, "edge", lines))
		end
	end
	return tests
end

-- The tests for every member no spec tests yet.
function spec.tests(report: inspect.Report, alias: string): { Test }
	local out = {}
	for _, member in report.members do
		if #member.tests == 0 then
			for _, generated in spec.memberTests(member, alias, report) do
				table.insert(out, generated)
			end
		end
	end
	return out
end

-- A safe local name for the module.
function spec.alias(report: inspect.Report): string
	local name = string.gsub(report.name, "[^%w_]", "")
	if name == "" or string.match(name, "^%d") then
		name = "Module" .. name
	end
	return if name == "Playthrough" or name == "test" or name == "expect" then name .. "Module" else name
end

-- A new spec file with `tests`. `header` replaces the comment at its top; `before` are lines
-- between the runtime's require and the module's (the explorer's library mocks).
function spec.render(
	report: inspect.Report,
	specFile: string,
	runtime: string,
	alias: string,
	tests: { Test },
	header: string?,
	before: { string }?,
	hook: { string }?, -- what each test does first
	backstage: boolean? -- the hook makes a stage and requires the module in it
): string
	local blocks = {}
	if hook then
		local lines = { "test.beforeEach(function()" }
		for _, line in hook do
			table.insert(lines, "\t" .. line)
		end
		table.insert(lines, "end)")
		if backstage then
			table.insert(lines, 1, `local stage: any, {alias}: any`)
		end
		table.insert(blocks, indent(table.concat(lines, "\n"), "\t"))
	end
	for _, generated in tests do
		table.insert(blocks, indent(generated.code, "\t"))
	end
	local top = { spec.runtimeRequire(specFile, runtime) }
	table.move(before or {}, 1, #(before or {}), 2, top)
	if not backstage then
		table.insert(top, `local {alias} = require("{spec.requirePath(specFile, spec.moduleTarget(report.module))}")`)
	end
	return table.concat({
		"--!strict",
		header or `-- Tests for {report.module}, written by playthrough generate. Each TODO asks for an exact value.`,
		"",
		table.concat(top, "\n"),
		"local test, expect = Playthrough.test, Playthrough.expect",
		"",
		"return Playthrough.spec(function()",
		table.concat(blocks, "\n\n"),
		"end)",
		"",
	}, "\n")
end

-- The alias an existing spec gives the module, if it requires it.
function spec.existingAlias(text: string, name: string): string?
	return inspect.aliases(text, name)[1]
end

-- `text` (an existing spec) with `tests` added before its spec function's closing `end)`, and a
-- require of the module after the runtime's when it has none. Nothing else changes. Returns nil
-- and why, when the file is not a Playthrough spec it can add to.
function spec.merge(text: string, report: inspect.Report, specFile: string, tests: { Test }): (string?, string?)
	if not string.find(text, "%.spec%s*%(") then
		return nil, `{specFile} is not a Playthrough spec (Playthrough.spec(...)); add the tests by hand`
	end
	for _, needed in { "test", "expect" } do
		if not string.find("\n" .. text, `\nlocal [^\n]*%f[%w_]{needed}%f[^%w_][^\n]*=[^\n]*Playthrough`) then
			return nil, `{specFile} has no local {needed} from Playthrough to add tests with`
		end
	end
	-- The last `end)` of the file closes the spec function.
	local closeAt: number? = nil
	for at in string.gmatch(text, "\n()[ \t]*end%)") do
		closeAt = at
	end
	if not closeAt then
		return nil, `{specFile}: could not find where its spec function ends`
	end
	local before, after = string.sub(text, 1, closeAt - 1), string.sub(text, closeAt)
	local prefix = (string.match(after, "^[ \t]*") :: string) .. "\t"
	local blocks = {}
	for _, generated in tests do
		table.insert(blocks, indent(generated.code, prefix))
	end
	local gap = if string.match(before, "\n%s*\n$") or string.match(before, "%(function%([^\n]*%)\n$") then "" else "\n"
	local merged = before .. gap .. table.concat(blocks, "\n\n") .. "\n" .. after
	if not spec.existingAlias(merged, report.name) then
		local line =
			`local {spec.alias(report)} = require("{spec.requirePath(specFile, spec.moduleTarget(report.module))}")`
		local runtimeEnd = string.match("\n" .. merged, "\nlocal Playthrough%s*=[^\n]*()\n")
		if not runtimeEnd then
			return nil, `{specFile} does not require Playthrough as local Playthrough`
		end
		local at = runtimeEnd - 1 -- in `merged`, without the newline put before it
		merged = string.sub(merged, 1, at - 1) .. "\n" .. line .. string.sub(merged, at)
	end
	return merged, nil
end

export type Plan = { alias: string, tests: { Test }, text: string?, problem: string? }

-- What to write for `report` at `specFile`, whose current text is `existing` (nil: no file yet):
-- the tests for untested members whose names the file does not have, and the whole new text
-- (nil when there is nothing to add, or `problem` says why it cannot be added to). `member`
-- keeps one member's tests.
function spec.plan(report: inspect.Report, specFile: string, runtime: string, existing: string?, member: string?): Plan
	local alias = (if existing then spec.existingAlias(existing, report.name) else nil) or spec.alias(report)
	local tests = {}
	for _, generated in spec.tests(report, alias) do
		local wanted = member == nil or generated.member == member
		if wanted and not (existing and string.find(existing, `"{generated.name}"`, 1, true)) then
			table.insert(tests, generated)
		end
	end
	if #tests == 0 then
		return { alias = alias, tests = tests }
	elseif existing then
		local text, problem = spec.merge(existing, report, specFile, tests)
		return { alias = alias, tests = tests, text = text, problem = problem }
	end
	return { alias = alias, tests = tests, text = spec.render(report, specFile, runtime, alias, tests) }
end

return spec
