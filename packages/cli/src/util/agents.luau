--!strict
-- What `playthrough init` sets up for AI agents and `playthrough doctor` checks: the skill in each
-- agent's skill folder, the playthrough MCP server in each agent's MCP config, a short block in the
-- project's agent instructions, and the editor extension's recommendation. The user's own content
-- is never written over: JSON files gain one entry, and only init's own copy and block change.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local paths = require("./paths")

local agents = {}

-- Where agents look for skills: the Agent Skills folder (Codex, Gemini CLI, Copilot, Cursor) and
-- Claude Code's.
agents.SKILLS = { ".agents/skills/playthrough/SKILL.md", ".claude/skills/playthrough/SKILL.md" }

-- Each agent's project MCP config, with the key its servers go under. Cursor's only when the
-- project uses Cursor.
local MCP = {
	{ file = ".mcp.json", key = "mcpServers" }, -- Claude Code, Copilot
	{ file = ".vscode/mcp.json", key = "servers" }, -- VS Code's agents
	{ file = ".cursor/mcp.json", key = "mcpServers", only = ".cursor" },
}
local SERVER = '"playthrough": { "type": "stdio", "command": "playthrough", "args": ["mcp"] }'
local EXTENSION = "blockoutgames.playthrough"

local START, FINISH = "<!-- playthrough:start -->", "<!-- playthrough:end -->"
local BLOCK = START
	.. [[

## Tests: Playthrough

This Roblox game is tested with Playthrough. For any test work (running, writing, fixing,
coverage), load the `playthrough` skill and use the `playthrough` MCP tools: `last_results`,
`run_tests` narrowed by files or grep, `get_failure`, `coverage_gaps`. To write tests, run
`generate_tests` first, write by hand only its `left` and `survivors`, then run it again to
check they are gone. Never read whole logs or rerun the
whole suite to find one failure. Before calling a change done, run the specs it touches.
]]
	.. FINISH

local SKILL_MARK = "<!-- playthrough init wrote this file"

local function hash(text: string): string
	return string.sub(serde.hash("sha256", text), 1, 16)
end

local function write(file: string, text: string)
	local folder = paths.segments(file)
	table.remove(folder)
	if #folder > 0 then
		fs.writeDir(table.concat(folder, "/"))
	end
	fs.writeFile(file, text)
end

-- A skill copy: "missing", "current", "outdated" (init's copy of another skill), or "edited"
-- (changed by hand, or never init's).
function agents.skillState(file: string, skill: string?): string
	if not fs.isFile(file) then
		return "missing"
	end
	local text = fs.readFile(file)
	local mark = string.find(text, "\n" .. SKILL_MARK, 1, true)
	local body = string.sub(text, 1, (mark or 1) - 1)
	if not mark or string.match(text, "sha256 (%x+)", mark) ~= hash(body) then
		return "edited"
	end
	return if body == skill then "current" else "outdated"
end

-- A JSON file's object (comments allowed, as VS Code's files have them), or nil.
local function decode(text: string): any
	local ok, value = pcall(function()
		return serde.decode("jsonc", text)
	end)
	return if ok and type(value) == "table" then value else nil
end

-- Whether a decoded MCP config has the playthrough server under `key`.
local function hasServer(key: string): (any) -> boolean
	return function(config: any): boolean
		return config ~= nil and type(config[key]) == "table" and config[key].playthrough ~= nil
	end
end

local function recommends(config: any): boolean
	return config ~= nil
		and type(config.recommendations) == "table"
		and table.find(config.recommendations, EXTENSION) ~= nil
end

-- `entry` as the first item of the object or list that opens at `at`, spaced as its next item is.
local function insertAt(text: string, at: number, entry: string): string
	local rest = string.sub(text, at + 1)
	local space = string.match(rest, "^%s*") :: string
	local empty = string.match(rest, "^%s*[%]}]") ~= nil
	return string.sub(text, 1, at) .. space .. entry .. (if empty then "" else ",") .. rest
end

-- Adds `item` under `key` (an object, or with `list` a list) in a JSON file, made when missing.
-- The file's text is kept as it is around the new entry, and nothing is written unless the result
-- is JSON that has the item.
local function merge(file: string, key: string, item: string, list: boolean, has: (any) -> boolean, what: string)
	local open, close = if list then "[" else "{", if list then "]" else "}"
	if not fs.isFile(file) then
		write(file, `\{\n\t"{key}": {open}\n\t\t{item}\n\t{close}\n}\n`)
		print(`wrote {file} ({what})`)
		return
	end
	local text = fs.readFile(file)
	local config = decode(text)
	if has(config) then
		print(`{file} already has {what}`)
		return
	end
	local _, at = string.find(text, `"{key}"%s*:%s*%{open}`)
	local merged = if at
		then insertAt(text, at, item)
		else insertAt(text, string.find(text, "{", 1, true) or 0, `"{key}": {open} {item} {close}`)
	if config ~= nil and has(decode(merged)) then
		fs.writeFile(file, merged)
		print(`added {what} to {file}`)
	else
		print(`{file} is not JSON with "{key}" at its top; left as it is (add {what} by hand: docs/tools/ai.md)`)
	end
end

-- The files that tell agents what to do: those the project has, else a new AGENTS.md.
local function instructionFiles(): { string }
	local files = {}
	for _, file in { "AGENTS.md", "CLAUDE.md" } do
		if fs.isFile(file) then
			table.insert(files, file)
		end
	end
	return files
end

local function instruct(file: string)
	local text = if fs.isFile(file) then fs.readFile(file) else ""
	local start = string.find(text, START, 1, true)
	local _, finish = string.find(text, FINISH, start or 1, true)
	if start and not finish then
		print(`{file} has {START} with no {FINISH}; left as it is`)
		return
	end
	local updated
	if start and finish then
		updated = string.sub(text, 1, start - 1) .. BLOCK .. string.sub(text, finish + 1)
	else
		local separator = if text == "" or string.sub(text, -2) == "\n\n"
			then ""
			elseif string.sub(text, -1) == "\n" then "\n"
			else "\n\n"
		updated = text .. separator .. BLOCK .. "\n"
	end
	if updated == text then
		print(`{file} already tells agents to use Playthrough`)
		return
	end
	fs.writeFile(file, updated)
	print(
		if text == ""
			then `wrote {file} (tells agents to use Playthrough)`
			elseif start then `updated the Playthrough block in {file}`
			else `added the Playthrough block to {file}`
	)
end

-- Sets up the project for AI agents, a line printed per step. `skill` is the skill built into the
-- CLI (nil in a development build).
function agents.install(skill: string?, version: string)
	for _, file in agents.SKILLS do
		local state = agents.skillState(file, skill)
		if skill == nil then
			print(`{file} not written: this development build has no skill built in`)
		elseif state == "current" then
			print(`{file} is up to date`)
		elseif state == "edited" then
			print(
				`{file} was edited; left as it is (delete it and run playthrough init --agents for the current skill)`
			)
		else
			write(
				file,
				`{skill}\n{SKILL_MARK} (playthrough {version}, sha256 {hash(skill)}); edit it and init leaves it alone -->\n`
			)
			print(`{if state == "missing" then "wrote" else "updated"} {file} (the agent skill, playthrough {version})`)
		end
	end
	for _, config in MCP do
		if config.only == nil or fs.isDir(config.only) then
			merge(config.file, config.key, SERVER, false, hasServer(config.key), "the playthrough MCP server")
		end
	end
	local files = instructionFiles()
	if #files == 0 then
		files = { "AGENTS.md" }
	end
	for _, file in files do
		instruct(file)
	end
	merge(".vscode/extensions.json", "recommendations", `"{EXTENSION}"`, true, recommends, "the Playthrough extension")
end

-- What doctor reports of the agent setup: each line, and whether it is as init leaves it.
function agents.check(skill: string?): { { ok: boolean, text: string } }
	local lines = {}
	local function line(ok: boolean, text: string)
		table.insert(lines, { ok = ok, text = if ok then text else `{text} (playthrough init --agents)` })
	end
	for _, file in agents.SKILLS do
		local state = agents.skillState(file, skill)
		if state == "missing" then
			line(false, `no agent skill at {file}`)
		elseif state == "edited" then
			line(true, `agent skill {file} (edited, so init no longer updates it)`)
		else
			local current = state == "current" or skill == nil -- a development build has none to compare
			line(current, `agent skill {file}{if current then "" else " is outdated"}`)
		end
	end
	for _, config in MCP do
		if config.only == nil or fs.isDir(config.only) then
			local has = hasServer(config.key)(decode(if fs.isFile(config.file) then fs.readFile(config.file) else ""))
			line(has, if has then `MCP server in {config.file}` else `no playthrough MCP server in {config.file}`)
		end
	end
	local files = instructionFiles()
	for _, file in files do
		local has = string.find(fs.readFile(file), START, 1, true) ~= nil
		line(has, if has then `agent instructions in {file}` else `{file} does not mention Playthrough`)
	end
	if #files == 0 then
		line(false, "no AGENTS.md or CLAUDE.md telling agents to use Playthrough")
	end
	return lines
end

return agents
