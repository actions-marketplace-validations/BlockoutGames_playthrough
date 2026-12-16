--!strict
-- playthrough: the command line. Each command is a module in commands/ with its name, usage,
-- summary, the options it reads and `run`; the help is built from them.
--
-- Exit codes: 0 every test passed, 1 a test failed or a spec file did not run, 2 the run could
-- not start (no Studio, a build error, a bad option).

local process = require("@lune/process")
local stdio = require("@lune/stdio")
local task = require("@lune/task")
local args = require("./util/args")
local completions = require("./util/completions")
local embedded = require("./embedded")
local studio = require("./studio/studio")

export type Command = {
	name: string,
	usage: string,
	summary: string,
	options: { string },
	run: (parsed: args.Parsed) -> number,
}

local COMMANDS: { Command } = {
	require("./commands/run") :: Command,
	require("./commands/test") :: Command,
	require("./commands/list") :: Command,
	require("./commands/inspect") :: Command,
	require("./commands/generate") :: Command,
	require("./commands/mutate") :: Command,
	require("./commands/survey") :: Command,
	require("./commands/showReport") :: Command,
	require("./commands/mergeReports") :: Command,
	require("./commands/serve") :: Command,
	require("./commands/initialize") :: Command,
	require("./commands/doctor") :: Command,
	require("./commands/showConfig") :: Command,
	require("./commands/hooks") :: Command,
	require("./commands/mcp") :: Command,
}

-- `rows` ({ left, right }) as lines, the right column lined up one space past the longest left.
local function columns(rows: { { string } }): { string }
	local width = 0
	for _, row in rows do
		width = math.max(width, #row[1])
	end
	local lines = {}
	for _, row in rows do
		table.insert(lines, `  {row[1]}{string.rep(" ", width + 2 - #row[1])}{row[2]}`)
	end
	return lines
end

local function optionLines(names: { string }, command: string): { string }
	local rows = {}
	for _, name in names do
		for _, option in args.OPTIONS do
			if option.name == name then
				local switch = option.switchFor and table.find(option.switchFor, command)
				local flag = if switch
					then `--{name}`
					elseif option.optional then `--{name}[=<{option.value}>]`
					elseif option.value then `--{name} <{option.value}>`
					else `--{name}`
				table.insert(rows, { flag, option.description })
			end
		end
	end
	return columns(rows)
end

local function help(): string
	local lines = { "playthrough: unit, integration and end-to-end tests for Roblox games.", "", "Usage" }
	local rows = {}
	for _, command in COMMANDS do
		table.insert(rows, { `playthrough {command.usage}`, command.summary })
	end
	table.insert(rows, { "playthrough completions <shell>", "Print shell completions: bash, zsh, fish, powershell" })
	table.insert(rows, { "playthrough help", "Show this" })
	table.insert(rows, { "playthrough --version", "Print the version" })
	table.move(columns(rows), 1, #rows, #lines + 1, lines)
	-- Each option list once: commands with the same options share a heading, and a command that
	-- takes all of an earlier one's options lists only its own.
	local shown: { Command } = {}
	for _, command in COMMANDS do
		if #command.options == 0 then
			continue
		end
		local names, base = { command.name }, nil
		for _, other in COMMANDS do
			if other ~= command and table.concat(other.options, " ") == table.concat(command.options, " ") then
				if table.find(shown, other) then
					names = {}
					break
				end
				table.insert(names, other.name)
			end
		end
		if #names == 0 then
			continue
		end
		local own = command.options
		for _, earlier in shown do
			local extra = {}
			for _, name in command.options do
				if not table.find(earlier.options, name) then
					table.insert(extra, name)
				end
			end
			if #extra < #command.options - 1 and #extra + #earlier.options == #command.options then
				base, own = earlier, extra
				break
			end
		end
		table.insert(shown, command)
		table.insert(lines, "")
		table.insert(
			lines,
			if base
				then `Options for {table.concat(names, ", ")}: every option of {base.name}, and`
				else `Options for {table.concat(names, ", ")}`
		)
		for _, line in optionLines(own, command.name) do
			table.insert(lines, line)
		end
	end
	table.insert(lines, "")
	table.insert(lines, "Filters keep the spec files whose path contains any of them: playthrough run shop")
	table.insert(lines, "")
	table.insert(lines, "Docs: https://github.com/BlockoutGames/playthrough")
	return table.concat(lines, "\n")
end

local function main(list: { string }): number
	local parsed = args.parse(list)
	if parsed.flags.version then
		print(`playthrough {embedded.version}`)
		return 0
	end
	if parsed.flags.help or parsed.command == "" or parsed.command == "help" then
		print(help())
		return 0
	end
	if parsed.command == "completions" then
		local shell = parsed.positional[1] or ""
		local script = completions.script(shell, COMMANDS :: any)
		if not script then
			error(`completions takes one of {table.concat(completions.SHELLS, ", ")}`, 0)
		end
		print(script)
		return 0
	end
	for _, command in COMMANDS do
		if command.name == parsed.command then
			for name in parsed.flags do
				if not table.find(command.options, name) then
					error(`{command.name} does not take --{name} (see playthrough help)`, 0)
				end
			end
			return command.run(parsed)
		end
	end
	error(`unknown command {string.format("%q", parsed.command)} (see playthrough help)`, 0)
end

if process.env.PLAYTHROUGH_STOP_ON_EOF == "1" then
	task.spawn(studio.untilClosed, stdio.readLine, process.exit)
end
local ok, code = pcall(main, process.args)
if not ok then
	stdio.ewrite(`playthrough: {code}\n`)
	process.exit(2)
end
process.exit(code)
