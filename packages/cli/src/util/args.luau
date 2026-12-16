--!strict
-- Command-line parsing: a command, positional filters, and --flags with or without a value
-- (`--workers 2`, `--workers=2`, `--keep`). Unknown flags are an error, so a typo never runs the
-- whole suite silently.

local args = {}

export type Parsed = {
	command: string,
	positional: { string },
	flags: { [string]: string | boolean },
}

-- Every option, with its value's name when it takes one, and the line `playthrough help` shows.
-- `optional`: the value is only given with `=` (`--only-changed=main`); alone the flag is true.
-- `switchFor`: commands where the option takes no value (`inspect --json` prints JSON).
export type Option = {
	name: string,
	value: string?,
	optional: boolean?,
	switchFor: { string }?,
	description: string,
}

args.OPTIONS = {
	{ name = "unit", description = "Run the unit level (with --integration or --e2e, those too)" },
	{ name = "integration", description = "Run the integration level: one Studio server, no players" },
	{ name = "e2e", description = "Run the end-to-end level: Studio sessions with players" },
	{ name = "grep", value = "text", description = "Only tests whose full name contains the text (a|b: either)" },
	{
		name = "grep-invert",
		value = "text",
		description = "Leave out tests whose full name contains the text (a|b: either)",
	},
	{ name = "test", value = "name", description = "Only the test with this exact full name" },
	{ name = "last-failed", description = "Only the tests that failed in the last run" },
	{
		name = "only-changed",
		value = "ref",
		optional = true,
		description = "Only spec files changed since HEAD (or =<ref>), or that name a changed module",
	},
	{ name = "watch", description = "Run, then run again the specs a saved file touches (test)" },
	{
		name = "workers",
		value = "n",
		description = "Studio instances side by side for integration; e2e runs one at a time (default [studio] workers, else 1)",
	},
	{
		name = "timeout",
		value = "s",
		description = "Seconds per spec file (default [run] timeout, [integration] timeout: 300)",
	},
	{
		name = "shard",
		value = "i/n",
		description = "Run one part of the spec files: --shard 2/4 on the second of four machines",
	},
	{
		name = "retries",
		value = "n",
		description = "Run a failed spec file again up to n times; a test that then passes is flaky",
	},
	{ name = "junit", value = "file", description = "Also write a JUnit XML report (for CI)" },
	{
		name = "json",
		value = "file",
		switchFor = { "inspect", "generate" },
		description = "Also write the raw results as JSON (inspect, generate: print JSON, no file)",
	},
	{
		name = "level",
		value = "level",
		description = "The level generate writes a spec for: unit (default) or integration",
	},
	{
		name = "min-score",
		value = "percent",
		description = "Fail mutate when fewer than this percent of mutants are caught",
	},
	{ name = "dry-run", description = "Print what generate would write, and write nothing" },
	{ name = "runtime", description = "Write or refresh only the runtime copy (init)" },
	{ name = "agents", description = "Only set up AI agents: skill, MCP configs, instructions (init)" },
	{ name = "no-agents", description = "Leave out the AI agent setup (init)" },
	{ name = "member", value = "name", description = "Only the tests of this function of the module (generate)" },
	{
		name = "static",
		description = "Write tests from the module's source alone, with TODOs, without running it (generate)",
	},
	{ name = "studio", value = "path", description = "Use this RobloxStudioBeta executable" },
	{ name = "config", value = "file", description = "Read this file instead of playthrough.toml" },
	{
		name = "coverage",
		description = "Measure line, function and branch coverage, for the report's Coverage tab and lcov.info",
	},
	{ name = "no-coverage", description = "Do not measure coverage this time, even with [coverage] enabled" },
	{ name = "trace", description = "Keep each failed test's commands and screens; write .playthrough/trace.html" },
	{ name = "update-snapshots", description = "Rewrite snapshots that do not match, and remove obsolete ones" },
	{
		name = "report",
		value = "folder",
		description = "Write the report here (default .playthrough, or report in playthrough.toml)",
	},
	{ name = "keep", description = "Keep the Studio logs in .playthrough/work/" },
	{
		name = "headed",
		description = "Show the windows of Studio and its test players (Windows runs them out of sight)",
	},
	{ name = "port", value = "n", description = "The port serve listens on, on localhost (default 34873)" },
	{ name = "runner", description = "Also check this machine as a CI runner for Studio (doctor)" },
	{ name = "write", description = "Write specs from the survey, never over a file someone edited (survey)" },
	{ name = "dry-run", description = "Say which specs --write would write, without writing (survey)" },
	{ name = "cached", description = "Use the last survey instead of starting Studio (survey)" },
	{
		name = "targets",
		description = "With --json: what e2e specs can reach (locators, remotes, prompts, tests), not the survey (survey)",
	},
	{ name = "help", description = "Show the help" },
	{ name = "version", description = "Print the version" },
} :: { Option }

local VALUED: { [string]: boolean } = {}
local SWITCHES: { [string]: boolean } = {}
local OPTIONAL: { [string]: boolean } = {}
local SWITCH_FOR: { [string]: { string } } = {}
for _, option in args.OPTIONS do
	SWITCH_FOR[option.name] = option.switchFor or {}
	if option.optional then
		OPTIONAL[option.name] = true
	elseif option.value then
		VALUED[option.name] = true
	else
		SWITCHES[option.name] = true
	end
end

function args.parse(list: { string }): Parsed
	local parsed: Parsed = { command = "", positional = {}, flags = {} }
	local index = 1
	while index <= #list do
		local item = list[index]
		if item == "--" then
			-- The separator `lune run` passes through; nothing to parse.
			index += 1
			continue
		end
		local name, inline = string.match(item, "^%-%-([%w%-]+)=(.*)$")
		if not name then
			name = string.match(item, "^%-%-([%w%-]+)$")
		end
		if item == "-h" then
			name = "help"
		elseif item == "-v" then
			name = "version"
		end
		if name then
			if SWITCH_FOR[name] and table.find(SWITCH_FOR[name], parsed.command) then
				if inline ~= nil then
					error(`--{name} does not take a value here`, 0)
				end
				parsed.flags[name] = true
			elseif OPTIONAL[name] then
				parsed.flags[name] = if inline ~= nil and inline ~= "" then inline else true
			elseif VALUED[name] then
				local value = inline
				if value == nil then
					index += 1
					value = list[index]
				end
				if value == nil or value == "" then
					error(`--{name} needs a value`, 0)
				end
				parsed.flags[name] = value
			elseif SWITCHES[name] then
				if inline ~= nil then
					error(`--{name} does not take a value`, 0)
				end
				parsed.flags[name] = true
			else
				error(`unknown option --{name} (see playthrough help)`, 0)
			end
		elseif parsed.command == "" then
			parsed.command = item
		else
			table.insert(parsed.positional, item)
		end
		index += 1
	end
	return parsed
end

-- A whole number flag within bounds, or the default.
function args.integer(parsed: Parsed, name: string, default: number, min: number, max: number): number
	local raw = parsed.flags[name]
	if raw == nil then
		return default
	end
	local value = tonumber(raw)
	if value == nil or value % 1 ~= 0 or value < min or value > max then
		error(`--{name} must be a whole number from {min} to {max}`, 0)
	end
	return value
end

function args.text(parsed: Parsed, name: string): string?
	local value = parsed.flags[name]
	return if type(value) == "string" then value else nil
end

return args
