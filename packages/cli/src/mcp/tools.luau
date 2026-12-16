--!strict
-- The MCP server's tools, one entry each. An agent pays for every character it reads, so each
-- tool answers in plain text, as little as answers the usual question: counts, then only what
-- failed, each with its message, file:line and the source lines around it, an identical failure
-- named once, lists capped with how many more and where to find them. `lune run mcpsize` measures
-- the answers on real projects.
--
-- Tools that run something run the `playthrough` command itself (context.exec), with fixed
-- subcommands and checked arguments: never a shell, never a path outside the project. The rest
-- read what runs leave in the report folder (data/<kind>.json, data/history.json, survey.json).
--
-- Adding a tool is one entry in TOOLS: a name, a description, its arguments' schema and `run`,
-- which returns the answer's text (or a table, sent as JSON: see inspect_module). Descriptions
-- are read in every session, so they are short.

local fs = require("@lune/fs")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local answer = require("../generate/answer")
local config = require("../config/config")
local json = require("./json")
local paths = require("../util/paths")
local site = require("../report/site")
local specsWriter = require("../survey/specs")
local summary = require("../coverage/summary")
local survey = require("../survey/survey")
local targets = require("../survey/targets")
local traceReport = require("../report/trace")

type Tool = {
	name: string,
	title: string?,
	description: string,
	input: { [string]: any },
	required: { string }?,
	readOnly: boolean?,
	run: (arguments: { [string]: any }, context: Context) -> any,
}

-- `output` is stdout and stderr together, as the log holds them.
export type Exec = { code: number, stdout: string, output: string, log: string }
export type Context = {
	settings: () -> config.Config,
	-- Runs `playthrough <arguments>` in the project; `label` names its log (<report>/mcp/<label>.log).
	exec: (arguments: { string }, label: string) -> Exec,
}

local tools = {}

tools.MAX_FAILURES = 10 -- failures listed in a run's summary; get_failure has the rest
tools.MESSAGE = 240 -- characters of a failure's message in a summary
tools.LISTED = 10 -- items of each list in generate_tests' and coverage_gaps' answers

local function mcpFolder(settings: config.Config): string
	return paths.join(settings.report.folder, "mcp")
end

-- A path the caller gave, as a path inside the project; an error for one outside it.
function tools.inside(path: string): string
	local normal = paths.normalize(path)
	if paths.isAbsolute(normal) then
		local root = paths.absolute("") -- the working folder, with no "/." at its end
		if string.lower(string.sub(normal, 1, #root + 1)) ~= string.lower(root .. "/") then
			error(`{path} is outside the project`, 0)
		end
		normal = string.sub(normal, #root + 2)
	end
	for _, segment in paths.segments(normal) do
		if segment == ".." then
			error(`{path} leaves the project folder ("..")`, 0)
		end
	end
	return normal
end

function tools.firstLine(text: string, limit: number): string
	local line = string.match(text, "^[^\r\n]*") or text
	-- A line ending in ":" introduces the reason ("got 1 issue:"), so the reason comes with it.
	local reason = if string.match(line, ":%s*$") then string.match(text, "^[^\r\n]*\r?\n%s*([^\r\n]+)") else nil
	if reason then
		line = string.gsub(line, "%s*$", "") .. " " .. reason
	end
	return if #line > limit then string.sub(line, 1, limit) .. "..." else line
end

-- Text as an agent should read it: no terminal colours, no carriage returns.
function tools.clean(text: string): string
	return (string.gsub(string.gsub(text, "\27%[[%d;]*m", ""), "\r\n?", "\n"))
end

local function tail(text: string, count: number): { string }
	local lines = {}
	for line in string.gmatch(tools.clean(text), "[^\n]+") do
		table.insert(lines, line)
	end
	return { table.unpack(lines, math.max(1, #lines - count + 1), #lines) }
end

-- Lines of a file around `line`, numbered, the line itself marked with ">", their common
-- indentation taken off.
local function snippet(file: string, line: number?, around: number): { string }?
	if not line or not fs.isFile(file) then
		return nil
	end
	local lines = string.split(tools.clean(fs.readFile(file)), "\n")
	local first, last = math.max(1, line - around), math.min(#lines, line + around)
	local indent: string? = nil
	for number = first, last do
		local lead = string.match(lines[number], "^%s*") :: string
		if lead ~= lines[number] and (indent == nil or #lead < #indent) then
			indent = lead
		end
	end
	local width = #tostring(last)
	local out = {}
	for number = first, last do
		local text = lines[number]
		if indent and string.sub(text, 1, #indent) == indent then
			text = string.sub(text, #indent + 1)
		end
		local mark = if number == line then ">" else "|"
		table.insert(out, `{string.rep(" ", width - #tostring(number))}{number}{mark} {text}`)
	end
	return out
end

local function plural(count: number, word: string): string
	return `{count} {word}{if count == 1 then "" else "s"}`
end

-- What a run did, as an agent reads it: one line of counts, then each file's failures, each with
-- its line, test, message and the source lines around it. A failure with the same message as one
-- listed before is named, not repeated. At most MAX_FAILURES are listed.
function tools.report(results: { Protocol.FileResult }): { string }
	local counts = { failed = 0, passed = 0, flaky = 0, skipped = 0, ["did not run"] = 0 }
	local lines = { "" }
	local listed, more = 0, 0
	local seen: { [string]: { file: string, line: number? } } = {} -- each message, where it was listed
	for _, result in results do
		local header = false
		local function add(entry: { string })
			if listed >= tools.MAX_FAILURES then
				more += 1
				return
			end
			listed += 1
			if not header then
				header = true
				table.insert(lines, "")
				table.insert(lines, result.file)
			end
			table.move(entry, 1, #entry, #lines + 1, lines)
		end
		if result.error then
			counts["did not run"] += 1
			add({ `  did not run: {tools.firstLine(tools.clean(result.error), tools.MESSAGE)}` })
		end
		for _, test in result.tests do
			if test.status == "passed" then
				counts.passed += 1
				counts.flaky += if test.flaky then 1 else 0
			elseif test.status == "failed" then
				counts.failed += 1
				local message = tools.firstLine(tools.clean(test.error or ""), tools.MESSAGE)
				local at = `{test.line or "?"} {test.name}`
				local before = seen[message]
				if before then
					local where = if before.file == result.file
						then `line {before.line or "?"}`
						else `{before.file}:{before.line or "?"}`
					add({ `  {at}: same error as {where}` })
				else
					seen[message] = { file = result.file, line = test.line }
					local entry = { `  {at}: {message}` }
					for _, source in (snippet(result.file, test.line, 1) or {}) :: { string } do
						table.insert(entry, `    {source}`)
					end
					add(entry)
				end
			else
				counts.skipped += 1
			end
		end
	end
	local parts = {}
	for _, name in { "failed", "passed", "flaky", "skipped", "did not run" } do
		if counts[name] > 0 or name == "passed" then
			table.insert(parts, `{counts[name]} {name}`)
		end
	end
	lines[1] = table.concat(parts, ", ")
	if more > 0 then
		table.insert(lines, "")
		table.insert(lines, `{more} more failed (get_failure with the file for any of them)`)
	end
	return lines
end

-- The last run of each level, from the report folder.
local function lastRuns(settings: config.Config): { [string]: any }
	return site.runs(settings.report.folder)
end

-- Every file result of the last runs, each with its kind.
local function lastResults(settings: config.Config, level: string?): { Protocol.FileResult }
	local all = {}
	local wanted = if level == "e2e" then "end-to-end" else level
	for kind, doc in lastRuns(settings) do
		if wanted == nil or wanted == kind then
			for _, result in doc.results do
				result.kind = kind
				table.insert(all, result)
			end
		end
	end
	table.sort(all, function(a, b)
		return a.file < b.file
	end)
	return all
end

local function cap(text: string, limit: number): string
	if #text <= limit then
		return text
	end
	return string.sub(text, 1, limit) .. `\n... ({#text - limit} more characters)`
end

local LEVEL = { type = "string", enum = { "unit", "integration", "e2e" }, description = "Default: every level" }
local FILES = { type = "array", items = { type = "string" }, description = "Spec paths containing any of these" }

-- run_tests' switches, by the `playthrough test` flag each sets.
local SWITCHES: { [string]: string } =
	{ ["last-failed"] = "lastFailed", ["only-changed"] = "onlyChanged", coverage = "coverage", headed = "headed" }

-- `playthrough test` with the run's options, reported.
local function runTests(input: { [string]: any }, context: Context, label: string): string
	local settings = context.settings()
	local folder = mcpFolder(settings)
	local resultsFile = paths.join(folder, `{label}.json`)
	if fs.isFile(resultsFile) then
		fs.removeFile(resultsFile)
	end
	local arguments = { "test", `--json={resultsFile}` }
	if input.level then
		table.insert(arguments, `--{input.level}`)
	end
	for _, filter in input.files or {} do
		if string.sub(filter, 1, 1) == "-" then
			error(`a file filter cannot start with "-": {filter}`, 0)
		end
		table.insert(arguments, tools.inside(filter))
	end
	for _, name in { "grep", "test" } do
		if input[name] then
			table.insert(arguments, `--{name}={input[name]}`)
		end
	end
	for flag, key in SWITCHES do
		if input[key] then
			table.insert(arguments, `--{flag}`)
		end
	end
	local started = os.clock()
	local ran = context.exec(arguments, label)
	if not fs.isFile(resultsFile) then
		-- Exit code 2: the run could not start. The reason is in the last lines.
		error(
			`the run did not start (exit code {ran.code}):\n{table.concat(tail(ran.output, 12), "\n")}\nFull output: {ran.log}`,
			0
		)
	end
	local lines = tools.report(json.decode(fs.readFile(resultsFile)))
	lines[1] ..= ` (exit {ran.code}, {string.format("%.1f", os.clock() - started)}s)`
	local quiet = #lines == 1
	if input.coverage then
		local gaps = tools.coverage(settings)
		if gaps then
			local total = gaps.total
			table.insert(
				lines,
				2,
				`coverage: lines {total.lines}, functions {total.functions}, branches {total.branches}`
			)
		end
	end
	if ran.code ~= 0 then
		if quiet then
			-- Failed with every test passing (a coverage minimum, a forbidden .only): the reason ends the output.
			table.insert(lines, "")
			for _, line in tail(string.gsub(ran.output, "\n%s*Report: [^\n]*", ""), 6) do
				table.insert(lines, (string.gsub(line, "^%s+", "")))
			end
		end
		table.insert(lines, `log: {ran.log}`)
	end
	return table.concat(lines, "\n")
end

-- Coverage of the last runs, every level's hits added up: the total and each file's gaps.
function tools.coverage(settings: config.Config): any?
	local lines: { [string]: { number } } = {}
	local functions: summary.Functions = {}
	local branches: summary.Branches = {}
	local hits: Protocol.Coverage = {}
	local measured = false
	for _, doc in lastRuns(settings) do
		local coverage = doc.coverage
		if coverage then
			measured = true
			for file, list in coverage.lines do
				lines[file] = lines[file] or list
			end
			for file, list in coverage.functions or {} do
				functions[file] = functions[file] or list
			end
			for file, list in coverage.branches or {} do
				branches[file] = branches[file] or list
			end
			Protocol.mergeCoverage(hits, coverage.hits or {})
		end
	end
	if not measured then
		return nil
	end
	local built = summary.build(lines, hits, functions, branches)
	local function percent(covered: number, total: number): string
		return string.format("%.1f%% (%d/%d)", if total == 0 then 100 else covered / total * 100, covered, total)
	end
	return {
		built = built,
		total = {
			lines = percent(built.covered, built.total),
			functions = percent(built.functionsCovered, built.functionsTotal),
			branches = percent(built.branchesCovered, built.branchesTotal),
		},
	}
end

local TOOLS: { Tool } = {
	{
		name = "list_tests",
		title = "List tests",
		description = "Spec files and their tests with line numbers, without running. Many tests: files and counts only; narrow with files or grep.",
		input = {
			level = LEVEL,
			files = FILES,
			grep = { type = "string", description = "Tests whose full name contains this (a|b: either, case ignored)" },
			limit = { type = "integer", minimum = 1, maximum = 1000, description = "Most tests named (default 50)" },
		},
		readOnly = true,
		run = function(input, context)
			local arguments = { "list" }
			for _, filter in input.files or {} do
				table.insert(arguments, tools.inside(filter))
			end
			local ran = context.exec(arguments, "list_tests")
			local ok, listed = pcall(json.decode, ran.stdout)
			if not ok or type(listed) ~= "table" or type(listed.files) ~= "table" then
				error(`playthrough list failed (exit code {ran.code}): {table.concat(tail(ran.output, 8), "\n")}`, 0)
			end
			local function matches(name: string): boolean
				for _, part in string.split(string.lower(input.grep or ""), "|") do
					if string.find(string.lower(name), part, 1, true) then
						return true
					end
				end
				return false
			end
			local files, counts, broken, total = {}, {}, {}, 0
			for _, file in listed.files do
				if input.level and file.kind ~= input.level then
					continue
				end
				if file.error then
					table.insert(broken, `  {file.file}: {tools.firstLine(tools.clean(file.error), tools.MESSAGE)}`)
				end
				local tests = {}
				for _, test in file.tests or {} do
					if matches(test.name) then
						table.insert(tests, `  {test.line or "?"} {test.name}{if test.skip then " (skipped)" else ""}`)
					end
				end
				if #tests > 0 then
					total += #tests
					counts[file.kind] = (counts[file.kind] or 0) + #tests
					table.insert(files, { name = file.file, kind = file.kind, tests = tests })
				end
			end
			local levels = {}
			for kind, count in counts do
				table.insert(levels, `{kind} {count}`)
			end
			table.sort(levels)
			local lines = {
				`{plural(total, "test")} in {plural(#files, "file")}{if #levels > 1
					then ": " .. table.concat(levels, ", ")
					else ""}`,
			}
			if #broken > 0 then
				table.insert(lines, "did not load:")
				table.move(broken, 1, #broken, #lines + 1, lines)
			end
			local named = total <= (input.limit or 50)
			if not named then
				table.insert(lines, "too many to name: narrow with files or grep")
			end
			for _, file in files do
				local name = if #levels > 1 then `{file.name} ({file.kind})` else file.name
				table.insert(lines, if named then name else `{name} {#file.tests}`)
				if named then
					table.move(file.tests, 1, #file.tests, #lines + 1, lines)
				end
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "run_tests",
		title = "Run tests",
		description = "Runs specs (playthrough test): counts, then each failure with its message and source lines. Narrow with level, files, grep, test, onlyChanged. Unit takes seconds; integration and e2e start Studio and take minutes. One run at a time.",
		input = {
			level = LEVEL,
			files = FILES,
			grep = { type = "string", description = "Tests whose full name contains this (a|b: either)" },
			test = { type = "string", description = "The test with this exact full name" },
			lastFailed = { type = "boolean", description = "The tests that failed last time" },
			onlyChanged = {
				type = "boolean",
				description = "Spec files changed since HEAD, or requiring a changed module",
			},
			coverage = { type = "boolean", description = "Measure coverage (totals here; coverage_gaps for files)" },
			headed = { type = "boolean", description = "Show Studio's windows" },
		},
		run = function(input, context)
			return runTests(input, context, "run_tests")
		end,
	},
	{
		name = "rerun_failed",
		title = "Rerun failed tests",
		description = "run_tests with lastFailed: only what failed in each level's last run.",
		input = { level = LEVEL },
		run = function(input, context)
			return runTests({ level = input.level, lastFailed = true }, context, "rerun_failed")
		end,
	},
	{
		name = "last_results",
		title = "Last results",
		description = "The last run of each level as run_tests reports it, without running.",
		input = { level = LEVEL },
		readOnly = true,
		run = function(input, context)
			return table.concat(tools.report(lastResults(context.settings(), input.level)), "\n")
		end,
	},
	{
		name = "get_failure",
		title = "Failure detail",
		description = "One failed test from the last run in full: error, source, the player's screen, game logs, steps, earlier attempts, and the other tests that failed the same way.",
		input = {
			file = { type = "string", description = "The spec file, or part of its path" },
			test = { type = "string", description = "Part of the test's name; default: the file's first failure" },
		},
		required = { "file" },
		readOnly = true,
		run = function(input, context)
			local results = lastResults(context.settings())
			for _, result in results do
				if not string.find(result.file, input.file, 1, true) then
					continue
				end
				if result.error and not input.test then
					return `{result.file} ({result.kind}) did not run:\n{cap(tools.clean(result.error), 4000)}`
				end
				for _, test in result.tests do
					if test.status ~= "failed" or (input.test and not string.find(test.name, input.test, 1, true)) then
						continue
					end
					local message = tools.firstLine(tools.clean(test.error or ""), tools.MESSAGE)
					local lines = {
						`{result.file}:{test.line or "?"} {test.name} ({result.kind})`,
						(string.gsub(cap(tools.clean(test.error or ""), 4000), "%s+$", "")),
					}
					local source = snippet(result.file, test.line, 3)
					if source then
						table.insert(lines, "")
						table.move(source, 1, #source, #lines + 1, lines)
					end
					if test.snapshot then
						table.insert(lines, "\nscreen:")
						table.insert(lines, cap(tools.clean(test.snapshot), 3000))
					end
					local logs = test.logs or {}
					if #logs > 0 then
						table.insert(lines, "\ngame logs:")
						for index, entry in logs :: { any } do
							if index > 10 then
								table.insert(lines, `  ... {#logs - 10} more`)
								break
							end
							local text = tools.firstLine(tools.clean(entry.message or ""), 300)
							table.insert(lines, `  {entry.source} {entry.level}: {text}`)
						end
					end
					local steps = {}
					for _, step in (test.steps or {}) :: { any } do
						table.insert(steps, step.name)
					end
					if #steps > 0 then
						table.insert(lines, `\nsteps: {table.concat(steps, " > ")}`)
					end
					for index, attempt in (test.earlier or {}) :: { any } do
						local why = if attempt.error
							then ": " .. tools.firstLine(tools.clean(attempt.error), 200)
							else ""
						table.insert(lines, `attempt {index}: {attempt.status}{why}`)
					end
					if test.trace and fs.isFile(traceReport.FILE) then
						table.insert(lines, `trace: {traceReport.FILE}`)
					end
					local same = {}
					for _, other in results do
						for _, each in other.tests do
							local alike = each ~= test
								and each.status == "failed"
								and tools.firstLine(tools.clean(each.error or ""), tools.MESSAGE) == message
							if alike then
								local at = if other.file == result.file then "" else other.file .. ":"
								table.insert(same, `  {at}{each.line or "?"} {each.name}`)
							end
						end
					end
					if #same > 0 then
						table.insert(lines, `\nsame error in {plural(#same, "other test")}:`)
						table.move(same, 1, #same, #lines + 1, lines)
					end
					return table.concat(lines, "\n")
				end
			end
			error(
				`no failed test matches file "{input.file}"{if input.test then ` and test "{input.test}"` else ""} in the last run (see last_results)`,
				0
			)
		end,
	},
	{
		name = "flaky_tests",
		title = "Flaky tests",
		description = "Tests that passed after a retry, or both passed and failed, over the report's history; most unsteady first.",
		input = {
			limit = { type = "integer", minimum = 1, maximum = 100, description = "Most tests listed (default 10)" },
		},
		readOnly = true,
		run = function(input, context)
			local settings = context.settings()
			local found = {}
			for kind, runs in site.history(settings.report.folder) do
				local byTest: { [string]: any } = {}
				for _, run in runs do
					for id, test in run.tests do
						local entry = byTest[id]
							or { test = id, kind = kind, runs = 0, passed = 0, failed = 0, flaky = 0 }
						byTest[id] = entry
						entry.runs += 1
						if test.status == "passed" or test.status == "failed" or test.status == "flaky" then
							entry[test.status] += 1
						end
						entry.last = test.status
					end
				end
				for _, entry in byTest do
					if entry.flaky > 0 or (entry.passed > 0 and entry.failed > 0) then
						entry.unsteady = (entry.flaky + math.min(entry.passed, entry.failed)) / entry.runs
						table.insert(found, entry)
					end
				end
			end
			table.sort(found, function(a, b)
				return if a.unsteady == b.unsteady then a.test < b.test else a.unsteady > b.unsteady
			end)
			if #found == 0 then
				return "no unsteady tests in the report's history"
			end
			local limit = input.limit or 10
			local lines = {}
			for index, entry in found do
				if index > limit then
					table.insert(lines, `{#found - limit} more (limit)`)
					break
				end
				local parts = {}
				for _, status in { "passed", "failed", "flaky" } do
					if entry[status] > 0 then
						table.insert(parts, `{entry[status]} {status}`)
					end
				end
				table.insert(
					lines,
					`{entry.test} ({entry.kind}): {table.concat(parts, ", ")} of {entry.runs}, last {entry.last}`
				)
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "coverage_gaps",
		title = "Coverage gaps",
		description = "From the last runs with coverage (run_tests with coverage = true): the totals, then the files with the most not covered: functions never called, lines never run, and lines whose branches went one way only. generate_tests on a module says which condition and way.",
		input = {
			limit = { type = "integer", minimum = 1, maximum = 100, description = "Files listed at most (default 10)" },
			file = { type = "string", description = "Only files whose path contains this" },
		},
		readOnly = true,
		run = function(input, context)
			local measured = tools.coverage(context.settings())
			if not measured then
				error("no coverage in the last runs: call run_tests with coverage = true first", 0)
			end
			local files = {}
			for _, file in measured.built.files do
				local uncalled, oneWay = {}, {}
				for _, fn in file.functions do
					if fn.calls == 0 then
						table.insert(uncalled, `{fn.name}:{fn.line}`)
					end
				end
				for _, branch in file.branches do
					if
						branch.taken == 0
						and (file.hits[branch.line] or 0) > 0
						and not table.find(oneWay, branch.line)
					then
						table.insert(oneWay, branch.line)
					end
				end
				if
					(#file.missed > 0 or #oneWay > 0)
					and (input.file == nil or string.find(file.file, input.file, 1, true))
				then
					local parts = {}
					if #uncalled > 0 then
						local shown = { table.unpack(uncalled, 1, math.min(#uncalled, tools.LISTED)) }
						local more = if #uncalled > tools.LISTED then ` and {#uncalled - tools.LISTED} more` else ""
						table.insert(parts, `never called {table.concat(shown, ", ")}{more}`)
					end
					if #file.missed > 0 then
						table.insert(
							parts,
							`lines never run {tools.firstLine(summary.ranges(file.missed, file.lines), 200)}`
						)
					end
					if #oneWay > 0 then
						table.insert(parts, `one way only at {tools.firstLine(table.concat(oneWay, ", "), 120)}`)
					end
					table.insert(files, {
						text = string.format(
							"%s %.0f%% (%d/%d): %s",
							file.file,
							file.percent,
							file.covered,
							file.total,
							table.concat(parts, "; ")
						),
						file = file.file,
						missed = #file.missed,
						uncalled = #uncalled,
					})
				end
			end
			-- What matters first: functions nothing calls, then the most lines missed.
			table.sort(files, function(a, b)
				if a.uncalled ~= b.uncalled then
					return a.uncalled > b.uncalled
				end
				return if a.missed == b.missed then a.file < b.file else a.missed > b.missed
			end)
			local total = measured.total
			local lines = { `lines {total.lines}, functions {total.functions}, branches {total.branches}` }
			local limit = input.limit or tools.LISTED
			for index, file in files do
				if index > limit then
					table.insert(lines, `{#files - limit} more files (coverage_gaps with a file or a higher limit)`)
					break
				end
				table.insert(lines, file.text)
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "inspect_module",
		title = "Inspect a module",
		description = "What a ModuleScript exports, read from its source without running it: each function with its parameters, types, optional parameters and line, its type declarations, the specs that require it and which functions they test. Call it before writing a unit spec by hand.",
		input = { module = { type = "string", description = "The module's path, inside the project" } },
		required = { "module" },
		readOnly = true,
		run = function(input, context)
			local ran = context.exec({ "inspect", tools.inside(input.module), "--json" }, "inspect_module")
			local ok, inspected = pcall(json.decode, ran.stdout)
			if ran.code ~= 0 or not ok then
				error(`inspect failed (exit code {ran.code}):\n{table.concat(tail(ran.output, 12), "\n")}`, 0)
			end
			return inspected
		end,
	},
	{
		name = "generate_tests",
		title = "Write a module's tests",
		description = "Runs a module's untested functions and writes what they do as tests into its spec. Says what the module's unit specs cover before and after, and what is left: each branch no test reaches (the condition and the way it must go) and each code change no test catches. Write tests only for those, then call it again.",
		input = {
			module = { type = "string", description = "The module's path, inside the project" },
			level = {
				type = "string",
				enum = { "unit", "integration" },
				description = "The spec's level (default unit)",
			},
			member = { type = "string", description = "Only this function's tests" },
			dryRun = { type = "boolean", description = "Say what would be written, write nothing" },
		},
		required = { "module" },
		run = function(input, context)
			local arguments = { "generate", tools.inside(input.module), "--json" }
			if input.level then
				table.insert(arguments, "--level")
				table.insert(arguments, input.level)
			end
			if input.member then
				table.insert(arguments, "--member")
				table.insert(arguments, input.member)
			end
			if input.dryRun then
				table.insert(arguments, "--dry-run")
			end
			local ran = context.exec(arguments, "generate_tests")
			local ok, generated = pcall(json.decode, ran.stdout)
			if ran.code ~= 0 or not ok then
				error(`generate failed (exit code {ran.code}):\n{table.concat(tail(ran.output, 12), "\n")}`, 0)
			end
			local members = {}
			for _, made in generated.tests do
				if not table.find(members, made.member) then
					table.insert(members, made.member)
				end
			end
			local count = #generated.tests
			local verb = if generated.written then "wrote" else "would write"
			local lines = {
				if count == 0
					then `{generated.file}: no new tests`
					else `{verb} {generated.file}: {plural(count, "test")} for {table.concat(members, ", ")}`,
			}
			local dropped = #(generated.dropped or {})
			if dropped > 0 then
				lines[1] ..= ` ({plural(dropped, "call")} left out)`
			end
			local listed = answer.lines(generated, tools.LISTED, ran.log)
			table.move(listed, 1, #listed, 2, lines)
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "get_config",
		title = "Project settings",
		description = "The resolved playthrough.toml, a line per section; * marks a value the file set, (VAR) one the environment set.",
		input = {},
		readOnly = true,
		run = function(_, context)
			local settings = context.settings() :: any
			local function value(item: any): string
				return if type(item) == "table" then json.encode(item) else tostring(item)
			end
			local function isSection(item: any): boolean
				return type(item) == "table" and #item == 0 and next(item) ~= nil
			end
			-- A section's settings; at the top, the settings outside any section.
			local function list(section: { [string]: any }, prefix: string): string
				local keys = {}
				for key, item in section do
					if prefix ~= "" or not isSection(item) then
						table.insert(keys, key)
					end
				end
				table.sort(keys)
				local parts = {}
				for _, key in keys do
					local source = settings.sources[prefix .. key]
					local mark = if source == nil
						then ""
						elseif string.match(source, "^PLAYTHROUGH_") then ` ({source})`
						else "*"
					table.insert(parts, `{key} = {value(section[key])}{mark}`)
				end
				return table.concat(parts, ", ")
			end
			local lines = { list(settings, "") }
			local sections = {}
			for key, item in settings do
				if key ~= "sources" and isSection(item) then
					table.insert(sections, key)
				end
			end
			table.sort(sections)
			for _, key in sections do
				table.insert(lines, `[{key}] {list(settings[key], key .. ".")}`)
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "doctor",
		title = "Check the setup",
		description = "Whether a run can start (config, Studio, Rojo, project, specs, runtime), each problem with its fix.",
		input = {},
		readOnly = true,
		run = function(_, context)
			local ran = context.exec({ "doctor" }, "doctor")
			local lines, ok = {}, 0
			local fixes, byFix = {}, {} -- warnings sharing a fix are named on one line
			for line in string.gmatch(tools.clean(ran.output), "[^\n]+") do
				local status, text = string.match(line, "^%s+(%a+)%s+(.+)$")
				local what, fix = string.match(text or "", "^(.-) (%b())$")
				if status == "ok" then
					ok += 1
				elseif status == "warn" and fix then
					if not byFix[fix] then
						byFix[fix] = {}
						table.insert(fixes, fix)
					end
					table.insert(byFix[fix], what)
				elseif status then
					table.insert(lines, `{status}: {text}`)
				end
			end
			for _, fix in fixes do
				table.insert(lines, `warn: {table.concat(byFix[fix], "; ")} {fix}`)
			end
			table.insert(lines, 1, `{if ran.code == 0 then "ready" else "not ready"}: {ok} checks passed`)
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "survey_game",
		title = "Survey the game",
		description = "What the game has: remotes, prompts, click detectors, ScreenGuis and their buttons, DataStores, modules, tools, spawns. Reuses the last survey unless refresh (Studio, about a minute).",
		input = {
			refresh = { type = "boolean", description = "Survey again in Studio" },
		},
		run = function(input, context)
			local settings = context.settings()
			local found = if input.refresh then nil else survey.load(settings)
			if not found then
				local ran = context.exec({ "survey" }, "survey_game")
				found = survey.load(settings)
				if ran.code ~= 0 or not found then
					error(
						`the survey did not run (exit code {ran.code}):\n{table.concat(tail(ran.output, 12), "\n")}\nFull output: {ran.log}`,
						0
					)
				end
			end
			local surveyed = found :: survey.Survey
			return `{survey.text(surveyed, 20)}\n(surveyed {os.date("!%Y-%m-%d %H:%M", surveyed.at)} UTC; all of it: {survey.file(
				settings
			)})`
		end,
	},
	{
		name = "generate_survey_specs",
		title = "Write specs from the survey",
		description = "Writes editable specs from the last survey: smoke, DataStores, remotes against bad arguments, join, interface, prompts, click detectors, tools. Never over an edited file.",
		input = {
			dryRun = { type = "boolean", description = "Say what would be written, write nothing" },
		},
		run = function(input, context)
			local settings = context.settings()
			local found = survey.load(settings)
			if not found then
				error("no survey yet: call survey_game first", 0)
			end
			local lines = { if input.dryRun then "dry run, nothing written:" else nil }
			for _, written in specsWriter.write(specsWriter.plan(found, settings), input.dryRun == true) do
				table.insert(
					lines,
					`{written.status} {written.file}{if written.reason then ": " .. written.reason else ""}`
				)
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "e2e_targets",
		title = "What e2e specs can reach",
		description = "From the last survey, e2e spec code for the game: a locator per button and text box, the call per remote, prompt and click detector. withTests adds a test per element. Use before writing an e2e spec.",
		input = {
			withTests = { type = "boolean", description = "Also a whole test per element (longer)" },
		},
		readOnly = true,
		run = function(input, context)
			local found = survey.load(context.settings())
			if not found then
				error("no survey yet: call survey_game first", 0)
			end
			local built = targets.build(found)
			local lines = { "locators, on session:client(n):" }
			local group = nil
			for _, locator in built.locators do
				-- Locators under one parent share a heading, so its path is written once.
				local parent, name = string.match(`{locator.gui} > {locator.path}`, "^(.*) > (.-)$")
				local heading = ` {parent}{if locator.visible then "" else " (hidden on join)"}:`
				if heading ~= group then
					group = heading
					table.insert(lines, heading)
				end
				table.insert(lines, `  {locator.code} -- {name}`)
			end
			if #built.remotes > 0 then
				table.insert(lines, "remotes, on a client:")
				for _, remote in built.remotes do
					local method = if remote.class == "RemoteFunction" then "invokeServer" else "fireServer"
					table.insert(lines, `  {method}({string.format("%q", remote.name)}, ...)`)
				end
			end
			local world = {}
			for _, list in { built.prompts, built.clickDetectors } do
				for _, entry in list do
					table.insert(world, `  {entry.call} -- {entry.label}: {entry.path}`)
				end
			end
			if #world > 0 then
				table.insert(lines, "world, on a client:")
				table.move(world, 1, #world, #lines + 1, lines)
			end
			if #built.tools > 0 then
				table.insert(lines, `tools: {#built.tools} (see survey_game)`)
			end
			if input.withTests then
				for _, each in built.tests do
					table.insert(lines, "\n" .. each.code)
				end
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "read_log",
		title = "Read a log",
		description = "Lines of a project file a tool named: those containing grep, or the last tail lines; numbered, at most 100.",
		input = {
			path = { type = "string", description = "The file, inside the project" },
			grep = { type = "string", description = "Lines containing this (case ignored)" },
			tail = { type = "integer", minimum = 1, maximum = 100, description = "The last n lines (default 30)" },
		},
		required = { "path" },
		readOnly = true,
		run = function(input)
			local file = tools.inside(input.path)
			if not fs.isFile(file) then
				error(`no file {file}`, 0)
			end
			local lines = string.split(tools.clean(fs.readFile(file)), "\n")
			local picked = {}
			local function pick(number: number)
				table.insert(picked, `{number}| {string.sub(string.gsub(lines[number], "%s+$", ""), 1, 300)}`)
			end
			local header
			if input.grep then
				local needle = string.lower(input.grep)
				for number, line in lines do
					if string.find(string.lower(line), needle, 1, true) then
						pick(number)
					end
				end
				header = `{file}: {#picked} of {#lines} lines contain "{input.grep}"`
			else
				local first = math.max(1, #lines - (input.tail or 30) + 1)
				for number = first, #lines do
					pick(number)
				end
				header = `{file}: lines {first}-{#lines} of {#lines}`
			end
			local shown = { header, table.unpack(picked, 1, math.min(#picked, 100)) }
			if #picked > 100 then
				table.insert(shown, `{#picked - 100} more: narrow grep`)
			end
			return table.concat(shown, "\n")
		end,
	},
}

tools.TOOLS = TOOLS

return tools
