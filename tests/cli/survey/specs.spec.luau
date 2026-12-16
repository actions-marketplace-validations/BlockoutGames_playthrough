--!strict
-- Specs written from a survey: which files, that each compiles, how elements are found, the
-- runtime's require, and that writing again never replaces a file someone edited.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local config = require("../../../packages/cli/src/config/config")
local specs = require("../../../packages/cli/src/survey/specs")
local survey = require("../../../packages/cli/src/survey/survey")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = ".playthrough/work/test-survey"

local function found(): survey.Survey
	return {
		version = 1,
		at = 0,
		project = "default.project.json",
		remotes = {
			{ path = { "ReplicatedStorage", "Remotes", "Buy" }, class = "RemoteEvent" },
			{
				path = { "ReplicatedStorage", "remo", "container", "shop.get" },
				class = "RemoteFunction",
				remo = "shop.get",
			},
		},
		prompts = {
			{ path = { "Workspace", "Kiosk", "Prompt" }, action = "Open", object = "Kiosk", hold = 0.5, distance = 10 },
		},
		clickDetectors = { { path = { "Workspace", "Button", "Detector" }, distance = 32 } },
		guis = {
			{
				name = "Hud",
				enabled = true,
				buttons = {
					{ name = "Shop", path = "Shop", text = "Shop", testId = "open-shop", visible = true },
					{ name = "Buy", path = "A > Buy", text = "Buy", visible = true },
					{ name = "Buy", path = "B > Buy", text = "Buy", visible = true },
					{ name = "Play", path = "Play", text = "Play", visible = true },
					{ name = "Hidden", path = "Hidden", text = "Hidden", visible = false },
				},
				inputs = { { name = "Name", path = "Name", text = "Your name", visible = true } },
			},
		},
		dataStores = {
			{ name = "PlayerData", ordered = false, scripts = {} },
			{ name = "Wins", ordered = true, scripts = {} },
		},
		modules = { { "ReplicatedStorage", "Prices" }, { "StarterPlayer", "StarterPlayerScripts", "Camera" } },
		tools = { { "StarterPack", "Sword" }, { "ServerStorage", "Bow" } },
		spawns = {},
		starterGuis = {},
	}
end

local function settings(): config.Config
	local loaded = config.load()
	loaded.integration.specs = `{ROOT}/tests/integration`
	loaded.run.specs = `{ROOT}/tests/e2e`
	loaded.runtime = `{ROOT}/DevPackages/Playthrough`
	return loaded
end

local function byName(files: { specs.File }): { [string]: string }
	local out = {}
	for _, file in files do
		out[string.sub(file.file, #ROOT + 2)] = file.source
	end
	return out
end

return Playthrough.spec(function()
	test.beforeEach(function()
		if fs.isDir(ROOT) then
			fs.removeDir(ROOT)
		end
	end)

	test("DataStore names come from literal GetDataStore and GetOrderedDataStore calls", function()
		expect(survey.storeNames([[
			local a = DataStoreService:GetDataStore("PlayerData")
			local b = DataStoreService:GetOrderedDataStore( 'Wins' )
			local c = DataStoreService:GetDataStore(`Player_{id}`)
			local d = DataStoreService:GetDataStore(name)
		]])).toEqual({ { name = "PlayerData", ordered = false }, { name = "Wins", ordered = true } })
	end)

	test("a spec per feature, in each level's generated folder, and every one compiles", function()
		local files = byName(specs.plan(found(), settings()))
		local names = {}
		for name, source in files do
			table.insert(names, name)
			local ok, problem = pcall(luau.compile, source)
			expect({ name = name, compiled = ok, problem = if ok then nil else problem }).toEqual({
				name = name,
				compiled = true,
			})
		end
		table.sort(names)
		expect(names).toEqual({
			"tests/e2e/generated/interface/Interface.e2e.luau",
			"tests/e2e/generated/join/Join.e2e.luau",
			"tests/e2e/generated/remotes/Remotes.e2e.luau",
			"tests/e2e/generated/world/ClickDetectors.e2e.luau",
			"tests/e2e/generated/world/Prompts.e2e.luau",
			"tests/e2e/generated/world/Tools.e2e.luau",
			"tests/integration/generated/datastores/DataStores.integration.luau",
			"tests/integration/generated/smoke/Smoke.integration.luau",
		})
	end)

	test(
		"what the specs say: server-side modules, remotes by path or Remo name, elements by test id, text or name",
		function()
			local files = byName(specs.plan(found(), settings()))
			local smoke = files["tests/integration/generated/smoke/Smoke.integration.luau"]
			expect(smoke).toMatch('{ "ReplicatedStorage", "Prices" }')
			expect((string.find(smoke, "Camera", 1, true))).toBeNil()
			expect(smoke).toMatch('require%("%.%./%.%./%.%./%.%./DevPackages/Playthrough"%)')
			local remotes = files["tests/e2e/generated/remotes/Remotes.e2e.luau"]
			expect(remotes).toMatch('name = "ReplicatedStorage.Remotes.Buy", class = "RemoteEvent"')
			expect(remotes).toMatch('name = "shop.get", class = "RemoteFunction"')
			expect(remotes).toMatch("failOnErrors = true")
			expect(remotes).toMatch("clients = 2") -- the other player is a hostile value
			expect(remotes).toMatch("player:fuzzServer%(remote%.name%)")
			local interface = files["tests/e2e/generated/interface/Interface.e2e.luau"]
			expect(interface).toMatch('getByTestId%("open%-shop"%)')
			expect(interface).toMatch('getByName%("Buy"%):nth%(2%)')
			expect(interface).toMatch('getByRole%("button", { name = "Play", exact = true }%)')
			expect(interface).toMatch('getByName%("Name"%)') -- a placeholder is not matched by locators
			expect((string.find(interface, "Hidden", 1, true))).toBeNil()
			local clicks = files["tests/e2e/generated/world/ClickDetectors.e2e.luau"]
			expect(clicks).toMatch(
				'clickAndSee%(session, find%({ "Workspace", "Button", "Detector" }%) :: ClickDetector%)'
			)
			local held = files["tests/e2e/generated/world/Tools.e2e.luau"]
			expect(held).toMatch('"StarterPack.Sword can be equipped"')
			expect(held).toMatch('equipAndSee%(session, { "ServerStorage", "Bow" }%)')
			local stores = files["tests/integration/generated/datastores/DataStores.integration.luau"]
			expect(stores).toMatch('{ name = "Wins", ordered = true }')
		end
	)

	test("nothing to test, no spec: no remotes, prompts, click detectors, tools, stores or screen", function()
		local empty = found()
		empty.remotes, empty.prompts, empty.dataStores, empty.guis = {}, {}, {}, {}
		empty.clickDetectors, empty.tools = {}, {}
		local names = {}
		for name in byName(specs.plan(empty, settings())) do
			table.insert(names, name)
		end
		table.sort(names)
		expect(names).toEqual({
			"tests/e2e/generated/join/Join.e2e.luau",
			"tests/integration/generated/smoke/Smoke.integration.luau",
		})
	end)

	test("writing again updates untouched files and leaves edited or hand-written ones alone", function()
		local files = specs.plan(found(), settings())
		local first = specs.write(files, false)
		for _, written in first do
			expect(written.status).toBe("created")
		end
		local again = specs.write(files, false)
		expect(again[1].status).toBe("unchanged")

		-- Untouched but out of date: rewritten. Windows line endings count as untouched.
		local smoke = files[1].file
		local changed = table.clone(files)
		changed[1] = { file = smoke, source = files[1].source .. "-- more\n" }
		fs.writeFile(smoke, (string.gsub(fs.readFile(smoke), "\n", "\r\n")))
		expect(specs.write(changed, false)[1].status).toBe("updated")

		fs.writeFile(smoke, fs.readFile(smoke) .. "\n-- my own test\n")
		local edited = specs.write(files, false)[1]
		expect(edited.status).toBe("skipped")
		expect(edited.reason).toBe("edited since it was written")
		expect(fs.readFile(smoke)).toMatch("my own test")

		fs.writeFile(smoke, "return nil\n")
		expect(specs.write(files, false)[1].reason).toMatch("not written by playthrough survey")
		expect(fs.readFile(smoke)).toBe("return nil\n")
	end)

	test("a dry run writes nothing", function()
		local written = specs.write(specs.plan(found(), settings()), true)
		expect(written[1].status).toBe("created")
		expect(fs.isDir(ROOT)).toBe(false)
	end)

	test("the stores a game's scripts name, with the scripts, saved and loaded again", function()
		local roblox = require("@lune/roblox")
		local game = roblox.Instance.new("DataModel")
		local server = roblox.Instance.new("Script")
		server.Name = "Saves"
		server.Source = 'local a = DataStore:GetDataStore("Players")\nlocal b = DataStore:GetDataStore("Players")\n'
			.. 'local w = DataStore:GetOrderedDataStore("Players")'
		server.Parent = game:GetService("ServerScriptService")
		local module = roblox.Instance.new("ModuleScript")
		module.Name = "Prices"
		module.Source = 'return DataStore:GetDataStore("Coins")'
		module.Parent = game:GetService("ReplicatedStorage")
		local result = { survey = { world = {}, screenError = "no player joined" } }
		local combined = survey.combine(result, game, "default.project.json")
		expect(combined.dataStores).toEqual({
			{ name = "Coins", ordered = false, scripts = { "ReplicatedStorage.Prices" } },
			{ name = "Players", ordered = false, scripts = { "ServerScriptService.Saves" } },
			{ name = "Players", ordered = true, scripts = { "ServerScriptService.Saves" } },
		})
		expect(combined.modules).toEqual({ { "ReplicatedStorage", "Prices" } })
		expect(combined.remotes).toEqual({})
		expect(survey.text(combined)).toContain("Screen on join: not read (no player joined)")

		local where = settings()
		where.report.folder = `{ROOT}/report`
		survey.save(where, combined)
		expect((survey.load(where) :: any).dataStores[1].name).toBe("Coins")
		fs.removeDir(ROOT)
		expect(survey.load(where)).toBeNil()
	end)

	test("a survey with no screen, a spawn and cut lists says so", function()
		local cut = found()
		cut.guis = {}
		cut.truncated = true
		cut.spawns = { { "Workspace", "SpawnLocation" } }
		local text = survey.text(cut)
		expect(text).toContain("Spawns (1): Workspace.SpawnLocation")
		expect(text).toContain("ScreenGuis on join (0)")
		expect(text).toContain("(lists cut at 200 items each)")
	end)

	test("generated specs go to a level's folder unless it is a glob, and require the runtime relatively", function()
		expect(specs.folder("tests/e2e/", "tests/e2e")).toBe("tests/e2e")
		expect(specs.folder("tests/**/*.e2e.luau", "tests/e2e")).toBe("tests/e2e")
		expect(specs.requireRuntime("Shop.spec.luau", "packages/runtime/src")).toBe(
			'local Playthrough = require("./packages/runtime/src")'
		)
	end)

	test("the survey in a few lines", function()
		local text = survey.text(found())
		expect(text).toMatch(
			"Remotes %(2%): ReplicatedStorage.Remotes.Buy %(RemoteEvent%), shop.get %(Remo RemoteFunction%)"
		)
		expect(text).toMatch('ProximityPrompts %(1%): Workspace.Kiosk.Prompt "Open Kiosk"')
		expect(text).toMatch(
			"ScreenGui Hud: 4 button%(s%) shown %(Shop, Buy, Buy, Play%), 1 hidden; 1 text box%(es%) %(Your name%)"
		)
		expect(text).toMatch("DataStores %(2%): PlayerData, Wins %(ordered%)")
	end)
end)
