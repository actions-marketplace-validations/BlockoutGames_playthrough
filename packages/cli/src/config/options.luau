--!strict
-- Every setting of playthrough.toml, in one table: its section, kind, default, limits and the
-- line the docs show. The loader, the environment overrides, `playthrough config`, the JSON
-- schema the VS Code extension validates the file with, and the docs' table all come from here,
-- so they cannot disagree.

local options = {}

export type Kind = "string" | "number" | "boolean" | "list"

export type Field = {
	key: string,
	kind: Kind,
	default: any, -- nil: unset unless given
	description: string,
	choices: { string }?,
	min: number?,
	max: number?,
	whole: boolean?,
	items: { string }?, -- a list's allowed items
}

export type Section = { name: string, description: string, fields: { Field } }

-- `name = ""` is the file's top level.
options.SECTIONS = {
	{
		name = "",
		description = "The project",
		fields = {
			{
				key = "project",
				kind = "string",
				default = "default.project.json",
				description = "The Rojo project the test place is built from.",
			},
			{
				key = "builder",
				kind = "string",
				default = "rojo",
				choices = { "rojo", "argon" },
				description = "What builds the place from `project`. Both read the same project files.",
			},
			{
				key = "runtime",
				kind = "string",
				default = "DevPackages/Playthrough",
				description = "Where specs require Playthrough from, as a path in the project: the copy `playthrough init` writes, or a copy of the project's own.",
			},
		},
	},
	{
		name = "run",
		description = "End-to-end specs (*.e2e.luau): Studio sessions with players, one per file; `playthrough run`, or the e2e level of `playthrough test`",
		fields = {
			{
				key = "specs",
				kind = "string",
				default = "tests/e2e",
				description = "A folder, or a glob: its *.spec.luau and *.test.luau files are end-to-end specs. *.e2e.luau files are, wherever they are.",
			},
			{
				key = "ignore",
				kind = "list",
				default = {},
				description = 'Spec files to leave out, as globs relative to the project: ["tests/e2e/slow/**"].',
			},
			{
				key = "timeout",
				kind = "number",
				default = 300,
				min = 1,
				description = "Seconds per spec file, Studio's start included.",
			},
			{
				key = "retries",
				kind = "number",
				default = 0,
				min = 0,
				max = 5,
				whole = true,
				description = "Times a failed spec file runs again; a test that then passes is flaky.",
			},
			{
				key = "maxFailures",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "Stop starting spec files after this many failed tests. 0: never stop.",
			},
			{
				key = "order",
				kind = "string",
				default = "path",
				choices = { "path", "random" },
				description = "The order spec files run in. random shuffles them with `seed`, to catch specs that depend on each other.",
			},
			{
				key = "seed",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "The shuffle's seed with order = random. 0: a new one each run, printed so a run can be repeated.",
			},
			{
				key = "trace",
				kind = "string",
				default = "off",
				choices = { "off", "on-failure" },
				description = "Keep each failed test's commands and screens in trace.html (--trace is on-failure).",
			},
		},
	},
	{
		name = "unit",
		description = "Unit specs (*.spec.luau, Jest-Lua's and TestEZ's too) in Lune: the unit level of `playthrough test`",
		fields = {
			{
				key = "specs",
				kind = "string",
				default = "tests/unit",
				description = "A folder, or a glob: its *.spec.luau, *.test.luau (and Jest-Lua's .lua) files are unit specs. *.unit.luau files are, wherever they are.",
			},
			{
				key = "ignore",
				kind = "list",
				default = {},
				description = 'Spec files to leave out, as globs relative to the project: ["tests/fixtures/**"].',
			},
			{
				key = "retries",
				kind = "number",
				default = 0,
				min = 0,
				max = 5,
				whole = true,
				description = "Times a failed spec file runs again; a test that then passes is flaky.",
			},
			{
				key = "maxFailures",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "Stop after this many failed tests. 0: never stop.",
			},
			{
				key = "order",
				kind = "string",
				default = "path",
				choices = { "path", "random" },
				description = "The order spec files run in: path, or random with `seed`.",
			},
			{
				key = "seed",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "The shuffle's seed with order = random. 0: a new one each run, printed.",
			},
		},
	},
	{
		name = "integration",
		description = "Integration specs (*.spec.luau, Jest-Lua's and TestEZ's too) on one Studio server with no players, every file of a worker in one session: the integration level of `playthrough test`",
		fields = {
			{
				key = "specs",
				kind = "string",
				default = "tests/integration",
				description = "A folder, or a glob: its *.spec.luau, *.test.luau (and Jest-Lua's .lua) files are integration specs. *.integration.luau files are, wherever they are.",
			},
			{
				key = "ignore",
				kind = "list",
				default = {},
				description = 'Spec files to leave out, as globs relative to the project: ["tests/integration/slow/**"].',
			},
			{
				key = "timeout",
				kind = "number",
				default = 300,
				min = 1,
				description = "Seconds per spec file inside the session; a file past it fails and the session goes on with the next.",
			},
			{
				key = "retries",
				kind = "number",
				default = 0,
				min = 0,
				max = 5,
				whole = true,
				description = "Times a failed spec file runs again, in the same session; a test that then passes is flaky.",
			},
			{
				key = "maxFailures",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "Stop starting spec files after this many failed tests. 0: never stop.",
			},
			{
				key = "order",
				kind = "string",
				default = "path",
				choices = { "path", "random" },
				description = "The order spec files run in: path, or random with `seed`, to catch files that depend on what an earlier one left on the server.",
			},
			{
				key = "seed",
				kind = "number",
				default = 0,
				min = 0,
				whole = true,
				description = "The shuffle's seed with order = random. 0: a new one each run, printed.",
			},
			{
				key = "isolate",
				kind = "boolean",
				default = false,
				description = "A fresh Studio session for each spec file: nothing carries from file to file, at the cost of a Studio start per file.",
			},
		},
	},
	{
		name = "studio",
		description = "Roblox Studio, for the integration and end-to-end levels",
		fields = {
			{
				key = "path",
				kind = "string",
				default = nil,
				description = "The RobloxStudioBeta executable. Default: found where Roblox installs it.",
			},
			{
				key = "workers",
				kind = "number",
				default = 1,
				min = 1,
				max = 8,
				whole = true,
				description = "Studio instances run side by side for integration sessions. End-to-end files run one at a time on a machine: Studio ends every Studio's multiplayer test when one ends.",
			},
			{
				key = "reuse",
				kind = "boolean",
				default = true,
				description = "Keep each worker's Studio open from one end-to-end spec file to the next (each file still gets a fresh test session). false: launch Studio for every file.",
			},
			{
				key = "keepLogs",
				kind = "boolean",
				default = false,
				description = "Keep the Studio logs in .playthrough/work/ (as --keep).",
			},
			{
				key = "headed",
				kind = "boolean",
				default = false,
				description = "Show the windows of Studio and its test players (as --headed). false: on Windows they run on a desktop of their own, out of sight and never taking focus; macOS always shows them.",
			},
			{
				key = "swap",
				kind = "list",
				default = {},
				description = 'Game files the integration and end-to-end test place builds from a test file instead, as "game file=test file": ["src/shared/Config/Features.luau=tests/studio/Features.luau"] turns systems on for the Studio levels only. A swapped file is left out of their coverage. A `.swap.luau` file in the integration or end-to-end folder does the same with no setting: `tests/integration/Config/Features.swap.luau` stands in for `src/Config/Features.luau`.',
			},
		},
	},
	{
		name = "coverage",
		description = "What --coverage measures and what it must reach",
		fields = {
			{
				key = "enabled",
				kind = "boolean",
				default = false,
				description = "Measure coverage on every run, as if --coverage were given; --no-coverage skips it once.",
			},
			{ key = "include", kind = "list", default = { "src" }, description = "Folders and files measured." },
			{
				key = "exclude",
				kind = "list",
				default = {},
				description = 'Files left out of the measure, as globs: ["src/**/Generated/**"].',
			},
			{
				key = "lines",
				kind = "number",
				default = 0,
				min = 0,
				max = 100,
				description = "The run fails below this percentage of lines run.",
			},
			{
				key = "functions",
				kind = "number",
				default = 0,
				min = 0,
				max = 100,
				description = "The run fails below this percentage of functions called.",
			},
			{
				key = "branches",
				kind = "number",
				default = 0,
				min = 0,
				max = 100,
				description = "The run fails below this percentage of branch arms taken.",
			},
			{
				key = "perFile",
				kind = "number",
				default = 0,
				min = 0,
				max = 100,
				description = "The run fails when any one file's lines are below this percentage.",
			},
			{
				key = "combine",
				kind = "boolean",
				default = false,
				description = "Hold the minimums to every level's coverage added together: a `playthrough test` that runs every level the project has checks them on the levels together, as `playthrough merge-reports` does on the reports it merges; a run of fewer levels does not.",
			},
			{
				key = "expressions",
				kind = "boolean",
				default = true,
				description = "Count the arms of and, or and if-expressions as branches, beside if statements.",
			},
			{
				key = "formats",
				kind = "list",
				default = { "html", "lcov", "cobertura", "istanbul", "markdown" },
				items = { "html", "lcov", "cobertura", "istanbul", "markdown" },
				description = "What is written: html, each file with its source on the report's Coverage page (without it the page shows the totals only); lcov.info, cobertura.xml, coverage-summary.json and summary.md in the coverage folder.",
			},
			{
				key = "folder",
				kind = "string",
				default = nil,
				description = "Where lcov.info and the other coverage files go. Default: coverage/ inside the report folder.",
			},
			{
				key = "history",
				kind = "number",
				default = 30,
				min = 1,
				max = 500,
				whole = true,
				description = "Runs whose coverage the report keeps for the Coverage page's trend and comparisons, of the [report] history runs.",
			},
			{
				key = "watermarks",
				kind = "list",
				default = { 50, 80 },
				description = "Percentages where the Coverage page's colors change: below the first is poor, from the second on is good.",
			},
		},
	},
	{
		name = "report",
		description = "The report folder and what is written to it",
		fields = {
			{
				key = "folder",
				kind = "string",
				default = ".playthrough",
				description = "Where the report, the coverage files, the data and work files go.",
			},
			{
				key = "history",
				kind = "number",
				default = 30,
				min = 1,
				max = 500,
				whole = true,
				description = "Runs kept for the report's trends, flaky tests and comparisons.",
			},
			{
				key = "open",
				kind = "string",
				default = "never",
				choices = { "never", "on-failure", "always" },
				description = "Open the report in the browser when a run ends. Never inside CI.",
			},
			{
				key = "title",
				kind = "string",
				default = nil,
				description = "The name the report shows. Default: the project folder's name.",
			},
			{
				key = "junit",
				kind = "string",
				default = nil,
				description = "Always write a JUnit XML report here, as --junit does.",
			},
			{
				key = "json",
				kind = "string",
				default = nil,
				description = "Always write the raw results as JSON here, as --json does.",
			},
		},
	},
	{
		name = "terminal",
		description = "What a run prints",
		fields = {
			{
				key = "reporter",
				kind = "string",
				default = "list",
				choices = { "list", "dots", "summary", "quiet" },
				description = "list: a line per test. dots: a character per test. summary: failures and totals. quiet: totals only.",
			},
			{
				key = "color",
				kind = "string",
				default = "auto",
				choices = { "auto", "always", "never" },
				description = "auto follows NO_COLOR, FORCE_COLOR and CI.",
			},
			{
				key = "slow",
				kind = "number",
				default = 5,
				min = 0,
				description = "Seconds after which a test is marked slow. 0: never.",
			},
			{
				key = "logs",
				kind = "string",
				default = "on-failure",
				choices = { "never", "on-failure", "always" },
				description = "When to print the logs a test captured.",
			},
		},
	},
	{
		name = "ci",
		description = "Inside CI (the CI environment variable is set)",
		fields = {
			{
				key = "annotations",
				kind = "boolean",
				default = true,
				description = "Mark failures on their spec line (GitHub Actions).",
			},
			{
				key = "summary",
				kind = "boolean",
				default = true,
				description = "Write results and coverage to the job's summary (GitHub Actions).",
			},
			{
				key = "forbidOnly",
				kind = "boolean",
				default = true,
				description = "Fail the run when a spec file uses .only, so a focused test is never merged by mistake.",
			},
		},
	},
	{
		name = "serve",
		description = "`playthrough serve`, for the Studio plugin",
		fields = {
			{
				key = "port",
				kind = "number",
				default = 34873,
				min = 1024,
				max = 65535,
				whole = true,
				description = "The port it listens on, on localhost.",
			},
		},
	},
} :: { Section }

-- Keys that moved into a section, so an old file gets told where they went.
options.MOVED = {
	specs = "[run] specs",
	unit = "[unit] specs",
	timeout = "[run] timeout",
	workers = "[run] workers",
	retries = "[run] retries",
	studio = "[run] studio",
	coverage = "[coverage] include",
	coverageThreshold = "[coverage] lines",
	coverageDir = "[coverage] folder",
	report = "[report] folder",
	-- Moved inside sections: "section.key".
	["run.studio"] = "[studio] path",
	["run.workers"] = "[studio] workers",
	["run.keepLogs"] = "[studio] keepLogs",
}

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, item in value do
		copy[key] = deepCopy(item)
	end
	return copy
end

function options.defaults(): { [string]: any }
	local result: { [string]: any } = {}
	for _, section in options.SECTIONS do
		local into = result
		if section.name ~= "" then
			into = {}
			result[section.name] = into
		end
		for _, field in section.fields do
			into[field.key] = deepCopy(field.default)
		end
	end
	return result
end

local function path(section: Section, field: Field): string
	return if section.name == "" then field.key else `{section.name}.{field.key}`
end

-- Checks one value against its field; returns the problem, or nil.
function options.check(field: Field, value: any): string?
	if field.kind == "list" then
		if type(value) ~= "table" then
			return "must be a list"
		end
		for _, item in value do
			local itemKind = if field.key == "watermarks" then "number" else "string"
			if type(item) ~= itemKind then
				return `must be a list of {itemKind}s`
			end
			if field.items and not table.find(field.items, item) then
				return `can only hold {table.concat(field.items, ", ")}`
			end
		end
		if field.key == "watermarks" and (#value ~= 2 or value[1] > value[2] or value[1] < 0 or value[2] > 100) then
			return "must be two percentages, low then high: [50, 80]"
		end
		return nil
	end
	if type(value) ~= field.kind then
		return `must be a {field.kind}`
	end
	if field.choices and not table.find(field.choices, value) then
		return `must be one of {table.concat(field.choices, ", ")}`
	end
	if field.kind == "number" then
		if field.whole and value % 1 ~= 0 then
			return "must be a whole number"
		end
		if field.min and value < field.min then
			return `must be at least {field.min}`
		end
		if field.max and value > field.max then
			return `must be at most {field.max}`
		end
	end
	return nil
end

-- Lays `decoded` (a parsed playthrough.toml) over the defaults. `sources` records where each
-- setting came from, for `playthrough config`.
function options.apply(decoded: { [string]: any }, file: string, into: { [string]: any }, sources: { [string]: string })
	local byName: { [string]: Section } = {}
	for _, section in options.SECTIONS do
		byName[section.name] = section
	end
	local function field(section: Section, key: string): Field?
		for _, candidate in section.fields do
			if candidate.key == key then
				return candidate
			end
		end
		return nil
	end
	local function set(section: Section, key: string, value: any)
		local found = field(section, key)
		local where = if section.name == "" then key else `[{section.name}] {key}`
		if not found then
			local moved = options.MOVED[`{section.name}.{key}`]
			error(`{file}: {if moved then `{where} moved to {moved}` else `unknown setting {where}`}`, 0)
		end
		local problem = options.check(found, value)
		if problem then
			error(`{file}: {where} {problem}`, 0)
		end
		local target = if section.name == "" then into else into[section.name]
		target[key] = value
		sources[path(section, found)] = file
	end
	for key, value in decoded do
		local section = byName[key]
		if section and section.name ~= "" then
			if type(value) ~= "table" or (value :: any)[1] ~= nil then
				local moved = options.MOVED[key]
				error(`{file}: {key} is a section now{if moved then `; put this under {moved}` else ""}`, 0)
			end
			for innerKey, innerValue in value :: { [string]: any } do
				set(section, innerKey, innerValue)
			end
		elseif options.MOVED[key] then
			error(`{file}: {key} moved to {options.MOVED[key]}`, 0)
		else
			set(byName[""], key, value)
		end
	end
end

-- PLAYTHROUGH_RUN_WORKERS=2, PLAYTHROUGH_TERMINAL_REPORTER=dots: every setting can be set from
-- the environment, above the file and below the command line's flags.
function options.envName(section: string, key: string): string
	local snake = string.upper((string.gsub(key, "(%l)(%u)", "%1_%2")))
	return if section == "" then `PLAYTHROUGH_{snake}` else `PLAYTHROUGH_{string.upper(section)}_{snake}`
end

local function parseEnv(field: Field, text: string): (any, string?)
	if field.kind == "number" then
		local number = tonumber(text)
		if number == nil then
			return nil, "must be a number"
		end
		return number, nil
	elseif field.kind == "boolean" then
		local lowered = string.lower(text)
		if lowered == "true" or lowered == "1" or lowered == "yes" then
			return true, nil
		elseif lowered == "false" or lowered == "0" or lowered == "no" then
			return false, nil
		end
		return nil, "must be true or false"
	elseif field.kind == "list" then
		local list = {}
		for item in string.gmatch(text, "[^,]+") do
			local trimmed = string.match(item, "^%s*(.-)%s*$") :: string
			table.insert(list, if field.key == "watermarks" then tonumber(trimmed) or trimmed else trimmed)
		end
		return list, nil
	end
	return text, nil
end

function options.applyEnv(env: { [string]: string? }, into: { [string]: any }, sources: { [string]: string })
	for key: string, moved: string in options.MOVED :: { [string]: string } do
		local section, inner = string.match(key, "^(%w+)%.(%w+)$")
		local name = if section and inner then options.envName(section, inner) else nil
		if name and env[name] ~= nil and env[name] ~= "" then
			local toSection, toKey = string.match(moved, "^%[(%w+)%] (%w+)$")
			error(`{name} moved to {moved}: set {options.envName(toSection or "", toKey or "")} instead`, 0)
		end
	end
	for _, section in options.SECTIONS do
		for _, field in section.fields do
			local name = options.envName(section.name, field.key)
			local text = env[name]
			if text ~= nil and text ~= "" then
				local value, problem = parseEnv(field, text)
				problem = problem or options.check(field, value)
				if problem then
					error(`{name} {problem}`, 0)
				end
				local target = if section.name == "" then into else into[section.name]
				target[field.key] = value
				sources[path(section, field)] = name
			end
		end
	end
end

local function jsonField(field: Field): { [string]: any }
	local entry: { [string]: any } = { description = field.description }
	if field.kind == "list" then
		entry.type = "array"
		local itemKind = if field.key == "watermarks" then "number" else "string"
		entry.items = if field.items then { type = itemKind, enum = field.items } else { type = itemKind }
		if field.key == "watermarks" then
			entry.minItems = 2
			entry.maxItems = 2
		end
	else
		entry.type = if field.kind == "number" and field.whole then "integer" else field.kind
		entry.enum = field.choices
		entry.minimum = field.min
		entry.maximum = field.max
	end
	entry.default = field.default
	return entry
end

-- The JSON schema of playthrough.toml (draft-07), for editors.
function options.schema(): { [string]: any }
	local properties: { [string]: any } = {}
	for _, section in options.SECTIONS do
		local into = properties
		if section.name ~= "" then
			into = {}
			properties[section.name] = {
				type = "object",
				description = section.description .. ".",
				additionalProperties = false,
				properties = into,
			}
		end
		for _, field in section.fields do
			into[field.key] = jsonField(field)
		end
	end
	return {
		["$schema"] = "http://json-schema.org/draft-07/schema#",
		["$id"] = "https://github.com/BlockoutGames/playthrough/packages/vscode/schemas/playthrough.schema.json",
		title = "playthrough.toml",
		description = "Playthrough's project config. Every setting is optional; an unknown one is an error.",
		type = "object",
		additionalProperties = false,
		properties = properties,
	}
end

-- A value as TOML writes it.
function options.toml(value: any): string
	if type(value) == "table" then
		local parts = {}
		for _, item in value do
			table.insert(parts, options.toml(item))
		end
		return `[{table.concat(parts, ", ")}]`
	elseif type(value) == "string" then
		return string.format("%q", value)
	end
	return tostring(value)
end

-- The playthrough.toml `playthrough init` writes: empty but for where to look, so a project's
-- file holds only the settings it changes.
function options.template(): string
	return table.concat({
		"# Playthrough's settings. Every one is optional and the defaults fit the usual layout",
		"# (tests/unit, tests/integration, tests/e2e): add only what this project changes.",
		"# `playthrough config` shows every setting and its value; the docs list them all:",
		"# https://github.com/BlockoutGames/playthrough/blob/main/docs/reference/configuration.md",
	}, "\n") .. "\n"
end

-- The docs' table of every setting, between the markers in docs/reference/configuration.md.
function options.markdown(): string
	local lines = {}
	for _, section in options.SECTIONS do
		table.insert(lines, if section.name == "" then "### Top level" else `### \`[{section.name}]\``)
		table.insert(lines, "")
		table.insert(lines, `{section.description}.`)
		table.insert(lines, "")
		table.insert(lines, "| Setting | Default | What it does |")
		table.insert(lines, "| --- | --- | --- |")
		for _, field in section.fields do
			local default = if field.default == nil then "not set" else `\`{options.toml(field.default)}\``
			local description = string.gsub(field.description, "|", "\\|")
			local allowed = if field.choices then ` One of: {table.concat(field.choices, ", ")}.` else ""
			table.insert(
				lines,
				`| \`{field.key}\` | {default} | {description}{allowed} Environment: \`{options.envName(
					section.name,
					field.key
				)}\`. |`
			)
		end
		table.insert(lines, "")
	end
	return table.concat(lines, "\n")
end

return options
