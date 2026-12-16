--!strict
-- playthrough mcp: an MCP server on stdin and stdout for AI agents (mcp/protocol.luau), with the
-- tools in mcp/tools.luau. Add it to Claude Code with `claude mcp add playthrough -- playthrough mcp`.
--
-- Tools that run something start `playthrough` again as a child process, so its output goes to a
-- log file instead of the protocol's stdout. PLAYTHROUGH_MCP_CLI names another command line for
-- it (`lune run packages/cli/src/main.luau` from Playthrough's own repository).

local fs = require("@lune/fs")
local process = require("@lune/process")
local stdio = require("@lune/stdio")
local args = require("../util/args")
local config = require("../config/config")
local embedded = require("../embedded")
local paths = require("../util/paths")
local protocol = require("../mcp/protocol")
local tools = require("../mcp/tools")

local INSTRUCTIONS = table.concat({
	"Playthrough tests this Roblox game: unit specs (Lune, seconds), integration and e2e (Studio, minutes).",
	"Start with last_results or list_tests; run as little as answers the question (run_tests with level, files, grep or onlyChanged);",
	"get_failure for one failure; read_log with grep, never a whole log. No tests yet: survey_game, then generate_survey_specs.",
	"Fix the game when the game is wrong; fix a test only when the test is.",
}, " ")

-- The command line that runs Playthrough: PLAYTHROUGH_MCP_CLI split on spaces, or `playthrough`.
-- shortcut: no quoting in PLAYTHROUGH_MCP_CLI; quote-aware splitting when a path needs spaces.
local function commandLine(): (string, { string })
	local words = {}
	for word in string.gmatch(process.env.PLAYTHROUGH_MCP_CLI or "playthrough", "%S+") do
		table.insert(words, word)
	end
	local program = table.remove(words, 1) :: string
	return program, words
end

local function context(configFile: string?): tools.Context
	return {
		settings = function()
			return config.load(configFile)
		end,
		exec = function(arguments: { string }, label: string): tools.Exec
			local program, prefix = commandLine()
			local full = table.clone(prefix)
			table.move(arguments, 1, #arguments, #full + 1, full)
			if configFile then
				table.insert(full, `--config={configFile}`)
			end
			local ok, result = pcall(process.exec, program, full, { env = { NO_COLOR = "1" } })
			local output = if ok then result.stdout .. result.stderr else `could not start {program}: {result}`
			local folder = paths.join(config.load(configFile).report.folder, "mcp")
			if not fs.isDir(folder) then
				fs.writeDir(folder)
			end
			local log = paths.join(folder, `{label}.log`)
			fs.writeFile(log, output)
			return {
				code = if ok then result.code else 2,
				stdout = if ok then result.stdout else "",
				output = output,
				log = log,
			}
		end,
	}
end

return {
	name = "mcp",
	usage = "mcp",
	summary = "Serve Playthrough's tools to AI agents over MCP (stdio)",
	options = { "config" },
	run = function(parsed: args.Parsed): number
		local server: protocol.Server = {
			name = "playthrough",
			version = embedded.version,
			instructions = INSTRUCTIONS,
			tools = tools.TOOLS :: any,
			context = context(args.text(parsed, "config")),
		}
		stdio.ewrite(`playthrough mcp {embedded.version}: {#tools.TOOLS} tools, reading JSON-RPC from stdin\n`)
		while true do
			-- readLine keeps the newline, so only the end of input reads as "".
			local line = stdio.readLine()
			if line == "" then
				break
			end
			local answer = protocol.line(server, line)
			if answer then
				stdio.write(answer .. "\n")
			end
		end
		return 0
	end,
}
