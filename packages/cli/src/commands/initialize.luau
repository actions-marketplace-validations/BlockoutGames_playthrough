--!strict
-- playthrough init: a playthrough.toml that sets nothing, an example spec for each level
-- (tests/unit, tests/integration, tests/e2e), a minimal Rojo project when the folder has none, the runtime at the `runtime` path when nothing is there (so specs' requires and editor
-- types work without Wally), .playthrough/ (the report and Playthrough's working files) in
-- .gitignore, and what AI agents need (util/agents: the skill, MCP configs, instructions).
-- Leaves any file that exists as it is; only a runtime copy init wrote itself is brought up to date.

local fs = require("@lune/fs")
local agents = require("../util/agents")
local args = require("../util/args")
local config = require("../config/config")
local options = require("../config/options")
local embedded = require("../embedded")
local paths = require("../util/paths")
local vendored = require("../util/vendored")

-- One per level, each passing in a fresh project. RUNTIME becomes the require path to the runtime.
local EXAMPLES = {
	{
		level = "unit",
		suffix = "unit",
		source = [[
--!strict
-- A unit spec: runs in Lune in milliseconds, no Studio. Test the game's pure modules here
-- (require them by relative path, as Roblox does).
-- Docs: https://github.com/BlockoutGames/playthrough/blob/main/docs/guide/levels.md

local Playthrough = require("RUNTIME")
local test, expect = Playthrough.test, Playthrough.expect

local function total(prices: { number }): number
	local sum = 0
	for _, price in prices do
		sum += price
	end
	return sum
end

return Playthrough.spec(function()
	test("adds up a basket", function()
		expect(total({ 10, 25, 5 })).toBe(40)
	end)
end)
]],
	},
	{
		level = "integration",
		suffix = "integration",
		source = [[
--!strict
-- An integration spec: runs on a real Roblox server in Studio with no players, beside the game's
-- own scripts. Saves are in memory, seeded from the spec's dataStores.
-- Docs: https://github.com/BlockoutGames/playthrough/blob/main/docs/guide/levels.md

local Playthrough = require("RUNTIME")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec({
	dataStores = { PlayerData = { Player_1 = { coins = 40 } } },
}, function()
	test("the seeded save is there", function(session)
		expect(session:dataStore("PlayerData"):GetAsync("Player_1")).toEqual({ coins = 40 })
	end)
end)
]],
	},
	{
		level = "run",
		suffix = "e2e",
		source = [[
--!strict
-- An end-to-end spec. Each test drives a real client through its screen.
-- Docs: https://github.com/BlockoutGames/playthrough/blob/main/docs/guide/writing-tests.md

local Playthrough = require("RUNTIME")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec({ clients = 1 }, function()
	test("the game loads for a player", function(session)
		local player = session:client(1)
		expect(player.player.Parent).toBe(game:GetService("Players"))
		print(player:snapshot())
	end)
end)
]],
	},
}

-- An empty game, for a folder with no Rojo project yet.
local PROJECT = [[
{
	"name": "Game",
	"tree": {
		"$className": "DataModel",
		"ReplicatedStorage": { "$className": "ReplicatedStorage" },
		"ServerScriptService": { "$className": "ServerScriptService" }
	}
}
]]

-- Every setting at its default, commented out, from the settings table.
local EXAMPLE_CONFIG = options.template()

local function writeNew(file: string, contents: string)
	if fs.isFile(file) then
		print(`{file} already exists; left as it is`)
		return
	end
	local folder = paths.segments(file)
	table.remove(folder)
	if #folder > 0 then
		fs.writeDir(table.concat(folder, "/"))
	end
	fs.writeFile(file, contents)
	print(`wrote {file}`)
end

-- Where a level's example goes: in its specs folder, or, when specs is a glob, in the default
-- folder with the level's suffix, which is found anywhere.
local function exampleFile(specs: string, default: string, suffix: string): string
	if string.find(specs, "[%*%?%[{]") then
		return `{default}/Example.{suffix}.luau`
	end
	return `{paths.normalize(specs)}/Example.spec.luau`
end

-- The require path from `file` to the runtime, as Roblox and Lune read it: each "../" is a folder up.
local function requirePath(file: string, runtime: string): string
	local depth = #paths.segments(file) - 1
	return (if depth == 0 then "./" else string.rep("../", depth)) .. paths.normalize(runtime)
end

-- The runtime specs require at the `runtime` path, unless the project has its own (a Wally install).
local function writeRuntime(settings: config.Config)
	local runtime = paths.normalize(settings.runtime)
	local files = embedded.runtime
	local onDisk = fs.isFile(runtime .. ".luau") or fs.isFile(runtime .. ".lua") or fs.isDir(runtime)
	if onDisk and not vendored.is(runtime) then
		print(`{runtime} is the project's own runtime (a Wally install); left as it is`)
	elseif files == nil then
		print(`{runtime} not written: this development build has no runtime built in`)
	elseif onDisk and vendored.matches(runtime, files) then
		print(`{runtime} is up to date`)
	else
		vendored.write(runtime, files, embedded.version)
		print(`{if onDisk then "updated" else "wrote"} {runtime} (the runtime, playthrough {embedded.version})`)
	end
end

return {
	name = "init",
	usage = "init [--runtime|--agents]",
	summary = "Add playthrough.toml, a spec per level, the runtime and the AI agent setup",
	options = { "runtime", "agents", "no-agents" },
	run = function(parsed: args.Parsed): number
		if parsed.flags.agents then
			agents.install(embedded.skill, embedded.version)
			return 0
		end
		if parsed.flags.runtime then
			-- Only the runtime, for a project that has the rest: editor types after a fresh clone.
			local loaded, settings = pcall(config.load)
			writeRuntime(if loaded then settings else config.defaults())
			return 0
		end
		writeNew(config.FILE, EXAMPLE_CONFIG)
		local loaded, settings = pcall(config.load)
		if not loaded then
			print(`{settings}; the rest uses the defaults`)
			settings = config.defaults()
		end

		if not fs.isFile(settings.project) then
			local others = {}
			for _, name in fs.readDir(".") do
				if string.match(name, "%.project%.json$") then
					table.insert(others, name)
				end
			end
			if #others == 0 and settings.project == "default.project.json" then
				writeNew(settings.project, PROJECT)
				print("  (an empty game: map your game's folders into it, see https://rojo.space/docs)")
			else
				print(
					`no {settings.project}: set project in {config.FILE} to your Rojo project{if #others > 0
						then ` ({table.concat(others, ", ")})`
						else ""}`
				)
			end
		end

		writeRuntime(settings)
		local runtime = paths.normalize(settings.runtime)

		local defaults: any = options.defaults()
		for _, example in EXAMPLES do
			local file =
				exampleFile((settings :: any)[example.level].specs, defaults[example.level].specs, example.suffix)
			local path = requirePath(file, runtime)
			writeNew(file, (string.gsub(example.source, "RUNTIME", function()
				return path
			end)))
		end

		if fs.isFile(".gitignore") then
			local ignore = fs.readFile(".gitignore")
			-- Any spelling of the rule counts: .playthrough, .playthrough/, /.playthrough or /.playthrough/.
			if not string.find(`\n{ignore}\n`, "\n/?%.playthrough/?%s*\n") then
				local separator = if ignore == "" or string.sub(ignore, -1) == "\n" then "" else "\n"
				fs.writeFile(".gitignore", ignore .. separator .. "/.playthrough/\n")
				print("added /.playthrough/ to .gitignore")
			end
		end
		if not parsed.flags["no-agents"] then
			agents.install(embedded.skill, embedded.version)
		end
		print("next: playthrough doctor, then playthrough test")
		return 0
	end,
}
