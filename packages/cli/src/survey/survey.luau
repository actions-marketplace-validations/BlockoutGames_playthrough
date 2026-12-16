--!strict
-- playthrough survey: what a game has, found by playing it. The test place is built as for a
-- run, and Studio (out of sight on Windows, as every run) starts one session with one player and
-- no spec: the server harness lists the remotes, prompts, click detectors, modules, tools and
-- spawns once the game's scripts have run, and the player's client lists the ScreenGuis it has on
-- join with their buttons and text boxes (runtime Roblox/Survey.luau). DataStore names come from
-- the game's scripts, read here: `GetDataStore("name")` and `GetOrderedDataStore("name")`.
--
-- The survey is kept in <report folder>/survey.json for `survey --write`, `--cached` and the MCP
-- server's tools.

local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local boot = require("../studio/boot")
local config = require("../config/config")
local paths = require("../util/paths")
local Survey = require("../../../runtime/src/Roblox/Survey")
local place = require("../studio/place")
local studio = require("../studio/studio")

local survey = {}

survey.VERSION = 1
survey.TIMEOUT = 180 -- seconds for Studio to start, a player to join and the survey to come back

export type Path = { string }
export type Element = { name: string, path: string, text: string?, testId: string?, visible: boolean }
export type Gui = { name: string, enabled: boolean, buttons: { Element }, inputs: { Element } }
export type DataStore = { name: string, ordered: boolean, scripts: { string } }
export type Survey = {
	version: number,
	at: number,
	project: string,
	remotes: { { path: Path, class: string, remo: string? } },
	prompts: { { path: Path, action: string, object: string, hold: number, distance: number } },
	clickDetectors: { { path: Path, distance: number } },
	guis: { Gui },
	dataStores: { DataStore },
	modules: { Path },
	tools: { Path },
	spawns: { Path },
	starterGuis: { string },
	screenError: string?, -- the player's screen could not be read
	truncated: boolean?,
}

function survey.file(settings: config.Config): string
	return paths.join(settings.report.folder, "survey.json")
end

-- The DataStore names `source` asks for with a literal string, each with whether it is ordered.
function survey.storeNames(source: string): { { name: string, ordered: boolean } }
	local found = {}
	for _, method in { "GetDataStore", "GetOrderedDataStore" } do
		for _, name in string.gmatch(source, method .. "%s*%(%s*([\"'`])(.-)%1") do
			-- An interpolated name (`Player_{id}`) is not one store.
			if name ~= "" and not string.find(name, "{", 1, true) then
				table.insert(found, { name = name, ordered = method == "GetOrderedDataStore" })
			end
		end
	end
	return found
end

-- Every store named in a script of `game`, with the scripts that name it, sorted by name.
function survey.dataStores(game: any): { DataStore }
	local byName: { [string]: DataStore } = {}
	for _, instance in game:GetDescendants() do
		if instance:IsA("LuaSourceContainer") then
			for _, store in survey.storeNames(instance.Source) do
				local key = `{store.name}\0{store.ordered}`
				local entry = byName[key] or { name = store.name, ordered = store.ordered, scripts = {} }
				byName[key] = entry
				local where = instance:GetFullName()
				if not table.find(entry.scripts, where) then
					table.insert(entry.scripts, where)
				end
			end
		end
	end
	local list = {}
	for _, entry in byName do
		table.insert(list, entry)
	end
	table.sort(list, function(a, b)
		return a.name < b.name or (a.name == b.name and not a.ordered and b.ordered)
	end)
	return list
end

-- The survey from a session's result and the game's own build. Modules come from the build: in
-- a session Roblox adds its own (PlayerModule and the rest) beside the game's.
function survey.combine(result: any, game: any, project: string): Survey
	local world = result.survey.world
	return {
		version = survey.VERSION,
		at = os.time(),
		project = project,
		remotes = world.remotes or {},
		prompts = world.prompts or {},
		clickDetectors = world.clickDetectors or {},
		guis = result.survey.screen or {},
		dataStores = survey.dataStores(game),
		modules = Survey.world(game).modules,
		tools = world.tools or {},
		spawns = world.spawns or {},
		starterGuis = world.starterGuis or {},
		screenError = result.survey.screenError,
		truncated = world.truncated,
	}
end

export type RunOptions = { executable: string, headed: boolean, keepLogs: boolean, say: (string) -> () }

-- Builds the place, runs the survey session in Studio and saves the survey.
function survey.run(settings: config.Config, options: RunOptions): Survey
	studio.headed = options.headed
	options.say(`Building the test place from {settings.project}...`)
	local built = place.build(settings.project, settings.builder, {}, settings.runtime)
	options.say("Surveying the game: one session with one player\n")
	-- Studio's session log is found by the boot file's path: a name no earlier survey used.
	local run = datetime.now().unixTimestampMillis
	local bootFile = paths.join(place.WORK, `survey-boot-{run}.luau`)
	local logFile = paths.join(place.WORK, `survey-log-{run}.txt`)
	fs.writeFile(bootFile, boot.script({ file = "survey", path = {}, survey = true }))
	local outcome = studio.run(options.executable, built.file, bootFile, logFile, survey.TIMEOUT)
	if options.keepLogs then
		fs.writeFile(logFile, outcome.log)
	else
		pcall(fs.removeFile, bootFile)
	end
	local result = boot.results(outcome.log)[1]
	if not result or not result.survey then
		local why = if result and result.error
			then result.error
			elseif outcome.timedOut then `Studio did not finish within {survey.TIMEOUT}s{studio.timeoutHint()}`
			else `Studio exited (code {outcome.code}) without a survey; run with --keep and read {logFile}`
		error(`the survey did not run: {why}`, 0)
	end
	-- The game's own build, without Playthrough's harness, for the scripts' DataStore names.
	local game = roblox.deserializePlace(fs.readFile(paths.join(place.WORK, "game.rbxl")))
	local found = survey.combine(result, game, settings.project)
	survey.save(settings, found)
	return found
end

function survey.save(settings: config.Config, found: Survey)
	local file = survey.file(settings)
	local folder = string.match(file, "^(.*)/[^/]*$")
	if folder and not fs.isDir(folder) then
		fs.writeDir(folder)
	end
	fs.writeFile(file, serde.encode("json", found, true))
end

-- The saved survey, or nil when there is none.
function survey.load(settings: config.Config): Survey?
	local file = survey.file(settings)
	if not fs.isFile(file) then
		return nil
	end
	local ok, decoded = pcall(serde.decode, "json" :: "json", fs.readFile(file))
	return if ok and type(decoded) == "table" and decoded.version == survey.VERSION then decoded else nil
end

function survey.dotted(path: Path): string
	return table.concat(path, ".")
end

-- At most `limit` items of a list as one line, with how many more.
local function line(items: { string }, limit: number): string
	local shown = { table.unpack(items, 1, math.min(#items, limit)) }
	local text = table.concat(shown, ", ")
	return if #items > limit then `{text}, +{#items - limit} more` else text
end

-- Shown buttons and text boxes of a GUI, by their text, test id or name.
local function label(element: Element): string
	return element.text or element.testId or element.name
end

-- The survey as a few lines for a person or an agent; `survey.json` has everything.
function survey.text(found: Survey, limit: number?): string
	local most = limit or 8
	local lines = {}
	local function add(title: string, items: { string })
		table.insert(lines, `{title} ({#items}){if #items > 0 then ": " .. line(items, most) else ""}`)
	end
	local remotes = {}
	for _, remote in found.remotes do
		local name = survey.dotted(remote.path)
		table.insert(remotes, if remote.remo then `{remote.remo} (Remo {remote.class})` else `{name} ({remote.class})`)
	end
	add("Remotes", remotes)
	local prompts = {}
	for _, prompt in found.prompts do
		table.insert(prompts, `{survey.dotted(prompt.path)} "{prompt.action} {prompt.object}"`)
	end
	add("ProximityPrompts", prompts)
	local detectors = {}
	for _, detector in found.clickDetectors do
		table.insert(detectors, survey.dotted(detector.path))
	end
	add("ClickDetectors", detectors)
	if found.screenError then
		table.insert(lines, `Screen on join: not read ({found.screenError})`)
	else
		for _, gui in found.guis do
			local shown, hidden, inputs = {}, 0, {}
			for _, button in gui.buttons do
				if button.visible then
					table.insert(shown, label(button))
				else
					hidden += 1
				end
			end
			for _, input in gui.inputs do
				if input.visible then
					table.insert(inputs, label(input))
				end
			end
			table.insert(
				lines,
				`ScreenGui {gui.name}{if gui.enabled then "" else " (disabled)"}: {#shown} button(s) shown{if #shown
						> 0
					then " (" .. line(shown, most) .. ")"
					else ""}, {hidden} hidden; {#inputs} text box(es){if #inputs > 0
					then " (" .. line(inputs, most) .. ")"
					else ""}`
			)
		end
		if #found.guis == 0 then
			table.insert(lines, "ScreenGuis on join (0)")
		end
	end
	local stores = {}
	for _, store in found.dataStores do
		table.insert(stores, `{store.name}{if store.ordered then " (ordered)" else ""}`)
	end
	add("DataStores", stores)
	local modules = {}
	for _, path in found.modules do
		table.insert(modules, survey.dotted(path))
	end
	add("ModuleScripts", modules)
	local tools = {}
	for _, path in found.tools do
		table.insert(tools, survey.dotted(path))
	end
	add("Tools", tools)
	local spawns = {}
	for _, path in found.spawns do
		table.insert(spawns, survey.dotted(path))
	end
	add("Spawns", spawns)
	if found.truncated then
		table.insert(lines, "(lists cut at 200 items each)")
	end
	return table.concat(lines, "\n")
end

return survey
