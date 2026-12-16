--!strict
-- The Playthrough plugin in Studio's edit place, in a stage with the `plugin` global: its toolbar
-- button and window, and the test explorer talking to a stand-in for `playthrough serve`.
local serde = require("@lune/serde")
local Playthrough = require("../../packages/runtime/src")
local test, expect = Playthrough.test, Playthrough.expect

local SRC = "packages/plugin/src"

local SPEC = [[
return {
	kind = "PlaythroughSpec",
	options = { clients = 1 },
	network = { IncomingReplicationLag = 0.25 },
	collect = function()
		return { tests = { { name = "buys a sword", line = 4 }, { name = "sells it", line = 9 } } }
	end,
}
]]

local function node(className: string, name: string, children: { any }?, source: string?): any
	return { className = className, name = name, children = children or {}, source = source }
end

-- A stand-in for `playthrough serve`: what each request gets back, and the requests it got.
local function serve(stage: any): any
	local self = {
		calls = {},
		fail = nil :: string?,
		version = 1,
		changed = { "tests/Shop.spec.luau" },
		specs = { { file = "tests/Shop.spec.luau", path = { "Shop.spec" } } },
		harness = {
			folder = node(
				"Folder",
				"Playthrough",
				{ node("Folder", "Root", { node("ModuleScript", "Shop.spec", nil, SPEC) }) }
			),
			server = node("Script", "PlaythroughServer"),
			client = node("LocalScript", "PlaythroughClient"),
		},
		coverage = {
			percent = 50,
			files = {
				{
					file = "src/Shop.luau",
					percent = 50,
					covered = 1,
					total = 2,
					missed = { 7 },
					instance = { "ServerScriptService", "Shop" },
				},
			},
		},
	}
	local answers = {
		["GET /api/info"] = function()
			return { version = "1.2.3", project = "Shop" }
		end,
		["GET /api/specs"] = function()
			return self.specs
		end,
		["GET /api/harness"] = function()
			return self.harness
		end,
		["GET /api/coverage"] = function()
			return self.coverage
		end,
		["GET /api/changes"] = function(query: string)
			local since = tonumber(string.match(query, "since=([%d%.e+]+)"))
			local version = self.version
			if since and since >= version then
				-- serve holds the request a while before it answers "none".
				stage.game:GetService("RunService").Heartbeat:Wait()
				return { version = version, files = {} }
			end
			return { version = self.version, files = self.changed }
		end,
		["POST /api/finish"] = function()
			return { report = "report.html" }
		end,
		["POST /api/save-spec"] = function()
			return { file = "e2e/Recorded.e2e.luau" }
		end,
	}
	stage:stub("HttpService", "RequestAsync", function(_: any, request: any): any
		local path, query = string.match(request.Url, "^http://[^/]+(/[^?]*)%??(.*)$")
		local body = if request.Body then serde.decode("json", request.Body) else nil
		table.insert(self.calls, { method = request.Method, path = path, body = body })
		if self.fail then
			return {
				Success = false,
				StatusCode = 500,
				StatusMessage = "Internal",
				Body = serde.encode("json", { error = self.fail }),
			}
		end
		local answer = answers[`{request.Method} {path}`]
		local value = if answer then answer(query) else {}
		return { Success = true, StatusCode = 200, StatusMessage = "OK", Body = serde.encode("json", value) }
	end)
	return self
end

-- Whether any text under `root` contains `part`.
local function shows(root: any, part: string): boolean
	for _, descendant in root:GetDescendants() do
		if
			(descendant:IsA("TextButton") or descendant:IsA("TextLabel"))
			and string.find(descendant.Text, part, 1, true)
		then
			return true
		end
	end
	return false
end

-- The first TextButton or TextLabel under `root` showing `text`; a label inside a button stands
-- for the button.
local function find(root: any, text: string): any
	for _, descendant in root:GetDescendants() do
		if (descendant:IsA("TextButton") or descendant:IsA("TextLabel")) and descendant.Text == text then
			return if descendant.Parent:IsA("GuiButton") then descendant.Parent else descendant
		end
	end
	return nil
end

-- The spec module `name` in the stand-in's harness, with `source`.
local function addSpec(server: any, name: string, source: string)
	table.insert(server.specs, { file = `tests/{name}.luau`, path = { name } })
	table.insert(server.harness.folder.children[1].children, node("ModuleScript", name, nil, source))
end

-- The ▶ button beside the label showing `text`: a spec's or a test's own run button.
local function runButton(widget: any, text: string): any
	for _, sibling in find(widget, text).Parent:GetChildren() do
		if sibling:IsA("TextButton") and sibling.Text == "\u{25B6}" then
			return sibling
		end
	end
	return nil
end

-- The plugin loaded in an edit place, its window open: the stage, the window, the serve stand-in,
-- and helpers to click a button by its text and read the status line.
local function studio(): (any, any, any, (string) -> (), () -> string)
	local stage = Playthrough.backstage({ plugin = true })
	stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(380, 120))
	stage:set("NetworkSettings", "IncomingReplicationLag", 0)
	stage:stub("RunService", "IsRunning", function()
		return false
	end)
	stage.Instance.new("StarterPlayerScripts").Parent = stage.game:GetService("StarterPlayer")
	local server = serve(stage)
	stage:require(`{SRC}/init.server.luau`)
	local toolbar = stage.plugin:FindFirstChild("Playthrough")
	stage:fire(toolbar:FindFirstChild("Playthrough"), "Click")
	local widget = stage.plugin:FindFirstChild("Playthrough") :: any
	if not widget:IsA("DockWidgetPluginGui") then
		widget = stage.plugin:FindFirstChildOfClass("DockWidgetPluginGui")
	end
	local function click(text: string)
		local button = nil
		for _, descendant in widget:GetDescendants() do
			if descendant:IsA("TextButton") and descendant.Text == text then
				button = descendant
				break
			end
		end
		button = button or find(widget, text)
		assert(button and button:IsA("GuiButton"), `no button {text}`)
		stage:fire(button, "Activated")
		stage:advance(5)
	end
	local function status(): string
		for _, child in widget.Playthrough.Top:GetChildren() do
			if child:IsA("TextLabel") then
				return child.Text
			end
		end
		return ""
	end
	return stage, widget, server, click, status
end

return Playthrough.spec(function()
	test("the toolbar button opens and closes the window, and unloading takes the panel out", function()
		local stage = Playthrough.backstage({ plugin = true })
		stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(380, 120))
		stage:require(`{SRC}/init.server.luau`)
		local toolbar = stage.plugin:FindFirstChildOfClass("PluginToolbar")
		local button = toolbar:FindFirstChildOfClass("PluginToolbarButton")
		local widget = stage.plugin:FindFirstChildOfClass("DockWidgetPluginGui")
		expect(toolbar.Name).toBe("Playthrough")
		expect(button.ClickableWhenViewportHidden).toBe(true)
		expect(widget.Title).toBe("Playthrough")
		expect(widget.Enabled).toBe(false)
		stage:fire(button, "Click")
		expect(widget.Enabled).toBe(true)
		expect(find(widget, "Start `playthrough serve` in your project, then Connect.")).never.toBeNil()
		stage:fire(stage.plugin, "Unloading")
		expect(#widget:GetChildren()).toBe(0)
	end)

	test("connecting lists each spec's tests, and remembers the address", function()
		local stage, widget, _, click, status = studio()
		click("Connect")
		expect(status()).toBe("Connected to playthrough 1.2.3: 1 spec file.")
		expect(stage.plugin:GetSetting("PlaythroughServeAddress")).toBe("localhost:34873")
		expect(find(widget, "tests/Shop.spec.luau")).never.toBeNil()
		expect(find(widget, "buys a sword")).never.toBeNil()
		expect(find(widget, "sells it")).never.toBeNil()
	end)

	test("a serve that does not answer says why, and the run buttons ask to connect first", function()
		local _, _, server, click, status = studio()
		click("Run all")
		expect(status()).toBe("Connect to playthrough serve first.")
		server.fail = "no project here"
		click("Connect")
		expect(status()).toBe(
			"Could not reach playthrough serve at localhost:34873: playthrough serve: no project here"
		)
		click("Watch")
		expect(status()).toBe("Connect to playthrough serve first.")
		click("Report")
		expect(status()).toBe("Connect to playthrough serve first.")
	end)

	test("Run all runs each spec in a test session and shows its results; Rerun failed runs the failures", function()
		local stage, widget, server, click, status = studio()
		local sessions = {}
		stage:stub("StudioTestService", "ExecuteMultiplayerTestAsync", function(_: any, clients: number, args: any): any
			table.insert(sessions, { clients = clients, args = args })
			return {
				file = args.file,
				seconds = 2,
				tests = {
					{ name = "buys a sword", status = "passed", seconds = 0.5 },
					{
						name = "sells it",
						status = "failed",
						seconds = 1,
						line = 9,
						error = "ServerScriptService.Shop:12: no buyer",
					},
				},
			}
		end)
		local opened = stage:stub(stage.plugin, "OpenScript", function() end)
		local shop = stage.Instance.new("Script")
		shop.Name = "Shop"
		shop.Parent = stage.game:GetService("ServerScriptService")
		click("Connect")
		click("Run all")
		expect(status()).toBe("1 failed. The report and the terminal running playthrough serve have the details.")
		expect(#sessions).toBe(1)
		expect(sessions[1].clients).toBe(1)
		expect(sessions[1].args.file).toBe("tests/Shop.spec.luau")
		expect(sessions[1].args.spec).toEqual({ "Shop.spec" })
		expect(find(widget, "ServerScriptService.Shop:12: no buyer")).never.toBeNil()
		local posted = {}
		for _, call in server.calls do
			if call.method == "POST" then
				table.insert(posted, call.path)
			end
		end
		expect(posted).toEqual({ "/api/results", "/api/finish" })
		-- The harness is out of the place again.
		expect(stage.game:GetService("ReplicatedStorage"):FindFirstChild("Playthrough")).toBeNil()

		click("Open ServerScriptService.Shop:12 in Studio")
		expect(opened).toHaveBeenCalledWith(stage.plugin, shop, 12)
		click("Open tests/Shop.spec.luau:9")
		expect(server.calls[#server.calls].path).toBe("/api/open")
		expect(server.calls[#server.calls].body).toEqual({ file = "tests/Shop.spec.luau", line = 9 })

		click("Rerun failed")
		expect(sessions[2].args.names).toEqual({ "sells it" })
	end)

	test("a spec that cannot run, or a test session that cannot start, shows why", function()
		local stage, widget, server, click, status = studio()
		server.specs = {
			{ file = "tests/Shop.spec.luau", path = { "Shop.spec" } },
			{ file = "tests/Gone.spec.luau", path = { "Gone.spec" } },
		}
		stage:stub("StudioTestService", "ExecuteMultiplayerTestAsync", function(): any
			error("Studio is busy", 0)
		end)
		click("Connect")
		expect(shows(widget, "the spec module is missing from the harness")).toBe(true)
		click("Run all")
		expect(status()).toBe("2 failed. The report and the terminal running playthrough serve have the details.")
		expect(shows(widget, "Studio could not start the test: Studio is busy")).toBe(true)
	end)

	test("Trace, Report, Coverage and the Recorder tab do what they say", function()
		local stage, widget, server, click, status = studio()
		local opened = stage:stub(stage.plugin, "OpenScript", function() end)
		click("Connect")
		click("Trace")
		expect(status()).toBe("Trace on: each failed test keeps its commands and screens, in the report.")
		expect(stage.plugin:GetSetting("PlaythroughTrace")).toBe(true)
		click("Trace")
		expect(status()).toBe("Trace off.")
		click("Report")
		expect(server.calls[#server.calls].path).toBe("/api/show-report")

		click("Coverage")
		expect(find(widget, "50.0%")).never.toBeNil()
		click("src/Shop.luau  (1/2)")
		expect(server.calls[#server.calls].path).toBe("/api/open")
		local shop = stage.Instance.new("Script")
		shop.Name = "Shop"
		shop.Parent = stage.game:GetService("ServerScriptService")
		click("src/Shop.luau  (1/2)")
		expect(opened).toHaveBeenCalledWith(stage.plugin, shop, 7)

		click("Recorder")
		click("Save as script")
		expect(status()).toBe("Nothing recorded yet: press Play, then Record in the Recorder window.")
		stage.plugin:SetSetting("PlaythroughRecording", "-- a recording")
		stage:stub("ChangeHistoryService", "TryBeginRecording", function()
			return "save"
		end)
		local committed = stage:stub("ChangeHistoryService", "FinishRecording", function() end)
		click("Save as script")
		click("Save as script")
		local saved = stage.game:GetService("ServerStorage").PlaythroughRecordings
		expect(saved:FindFirstChild("Recorded.e2e").Source).toBe("-- a recording")
		expect(saved:FindFirstChild("Recorded2.e2e")).never.toBeNil()
		expect(committed).toHaveBeenCalledTimes(2)
		click("Save as spec")
		expect(status()).toBe("Saved e2e/Recorded.e2e.luau. It runs with the other end-to-end specs.")
	end)

	test("each button says why it cannot do its work now", function()
		local stage, widget, server, click, status = studio()
		click("Coverage")
		click("Recorder")
		click("Save as spec")
		expect(status()).toBe("Connect to playthrough serve first: it writes the spec into your project.")
		click("Connect")
		click("Save as spec")
		expect(status()).toBe("Nothing recorded yet: press Play, then Record in the Recorder window.")
		stage.plugin:SetSetting("PlaythroughRecording", "-- a recording")
		server.fail = "disk full"
		click("Save as spec")
		expect(status()).toBe("playthrough serve: disk full")
		click("Report")
		expect(status()).toBe("playthrough serve: disk full")
		click("Coverage")
		expect(status()).toBe("Could not read the coverage: playthrough serve: disk full")
		click("Tests")
		click("Run all")
		expect(status()).toBe("playthrough serve: disk full")
		server.fail = nil
		click("Rerun failed")
		expect(status()).toBe("Nothing failed in the last run.")
		stage:stub("RunService", "IsRunning", function()
			return true
		end)
		click("Run all")
		expect(status()).toBe("Stop the running test first: a run starts its own.")
		click("Recorder")
		click("Save as script")
		expect(status()).toBe("Stop the game first: a script made while it runs is gone when it stops.")
		click("Load last recording")
		local code = nil
		for _, descendant in widget:GetDescendants() do
			if descendant:IsA("TextBox") and descendant.Text == "-- a recording" then
				code = descendant
			end
		end
		stage:fire(code, "Focused") -- the whole recording is selected, ready to copy
		expect(code.SelectionStart).toBe(1)
		expect(code.CursorPosition).toBe(#code.Text + 1)
	end)

	test("with no spec files Run all has nothing to run", function()
		local _, _, server, click, status = studio()
		server.specs = {}
		click("Connect")
		click("Run all")
		expect(status()).toBe("Connected to playthrough 1.2.3: 0 spec files.")
	end)

	test("a spec's and a test's own buttons run it, and a test's name opens it", function()
		local stage, widget, server, click = studio()
		local names = {}
		stage:stub(
			"StudioTestService",
			"ExecuteMultiplayerTestAsync",
			function(_: any, _clients: number, args: any): any
				table.insert(names, args.names or "all")
				return { file = args.file, seconds = 1, tests = {} }
			end
		)
		click("Connect")
		stage:fire(runButton(widget, "tests/Shop.spec.luau"), "Activated")
		stage:advance(5)
		stage:fire(runButton(widget, "sells it"), "Activated")
		stage:advance(5)
		expect(names).toEqual({ "all", { "sells it" } } :: { any })
		stage:fire(find(widget, "buys a sword"), "Activated")
		expect(server.calls[#server.calls].body).toEqual({ file = "tests/Shop.spec.luau", line = 4 })
	end)

	test("a failure's links say when they cannot open what they name", function()
		local stage, widget, server, click, status = studio()
		stage:stub(
			"StudioTestService",
			"ExecuteMultiplayerTestAsync",
			function(_: any, _clients: number, args: any): any
				return {
					file = args.file,
					seconds = 1,
					tests = {
						{
							name = "sells it",
							status = "failed",
							line = 9,
							error = "ServerScriptService.Shop:12: no buyer",
						},
					},
				}
			end
		)
		click("Connect")
		click("Run all")
		click("Connect") -- listing again keeps each spec's last result
		expect(find(widget, "ServerScriptService.Shop:12: no buyer")).never.toBeNil()
		click("Open ServerScriptService.Shop:12 in Studio")
		expect(status()).toBe(
			"ServerScriptService.Shop:12 is not in the edit place (it may be made while the game runs)."
		)
		server.fail = "no editor"
		click("Open tests/Shop.spec.luau:9")
		expect(status()).toBe("playthrough serve: no editor")
		click("Connect")
		local asked = #server.calls
		click("Open tests/Shop.spec.luau:9")
		expect(#server.calls).toBe(asked) -- not connected: nothing to ask
	end)

	test("specs that cannot be listed say why, and a harness in the way is named", function()
		local stage, widget, server, click, status = studio()
		local storage = stage.game:GetService("ReplicatedStorage")
		local leftover = stage.Instance.new("Folder")
		leftover:SetAttribute("PlaythroughHarness", true)
		leftover.Parent = storage
		addSpec(server, "Broken.spec", "error('typo', 0)")
		addSpec(server, "Plain.spec", "return {}")
		addSpec(
			server,
			"Throws.spec",
			"return { kind = 'PlaythroughSpec', collect = function() error('bad body', 0) end }"
		)
		click("Connect")
		expect(leftover.Parent).toBeNil()
		expect(shows(widget, "the spec failed to load: typo")).toBe(true)
		expect(shows(widget, "the spec module does not return Playthrough.spec(...)")).toBe(true)
		expect(shows(widget, "the spec body failed: bad body")).toBe(true)
		addSpec(server, "Odd.spec", "return { kind = 'PlaythroughSpec', collect = function() return {} end }")
		click("Connect")
		expect(status()).toContain("Could not list the tests: ")
		local mine = stage.Instance.new("Folder")
		mine.Name = "Playthrough"
		mine.Parent = storage
		click("Connect")
		expect(status()).toBe(
			"Could not list the tests: ReplicatedStorage already has a Playthrough; rename it so Playthrough can add its own"
		)
		click("Run all")
		expect(shows(widget, "ReplicatedStorage already has a Playthrough")).toBe(true)
	end)

	test("a test session that ends at once is tried again, and a Run session waits for an idle place", function()
		local stage, widget, server, click = studio()
		server.specs = {}
		server.harness.folder.children[1].children = {}
		addSpec(
			server,
			"Solo.spec",
			"return { kind = 'PlaythroughSpec', options = { clients = 0 }, collect = function() return { tests = {} } end }"
		)
		addSpec(
			server,
			"Typo.spec",
			"return { kind = 'PlaythroughSpec', options = {}, network = { Bogus = 1 }, collect = function() return { tests = {} } end }"
		)
		addSpec(server, "Gone.spec", SPEC)
		local tries = 0
		stage:stub("StudioTestService", "ExecuteRunModeAsync", function(_: any, args: any): any
			return { file = args.file, seconds = 1, tests = { { name = "alone", status = "passed", seconds = 1 } } }
		end)
		stage:stub("StudioTestService", "ExecuteMultiplayerTestAsync", function(): any
			tries += 1
			return nil
		end)
		click("Connect")
		click("Run all")
		stage:advance(10)
		expect(shows(widget, "alone")).toBe(true)
		expect(shows(widget, "Bogus is not a valid member")).toBe(true)
		expect(tries).toBe(2)
		expect(shows(widget, "the test session ended without a result")).toBe(true)
	end)

	test("selecting a GUI element in the Explorer shows its locators on the Picker tab", function()
		local stage, widget = studio()
		local hud = stage.Instance.new("ScreenGui")
		hud.Name = "Hud"
		local buy = stage.Instance.new("TextButton")
		buy.Name = "Buy"
		buy.Text = "Buy"
		buy.Parent = hud
		hud.Parent = stage.game:GetService("StarterGui")
		local selected = { buy }
		stage:stub("Selection", "Get", function()
			return selected
		end)
		stage:fire(stage.game:GetService("Selection"), "SelectionChanged")
		expect(shows(widget, 'the only button with "Buy" in its text')).toBe(true)
		buy.Parent = stage.game:GetService("ReplicatedStorage")
		stage:fire(stage.game:GetService("Selection"), "SelectionChanged")
		expect(shows(widget, "Locators search the player's PlayerGui")).toBe(true)
	end)

	test("the window takes Studio's theme colours and follows a change of theme", function()
		local stage = Playthrough.backstage({ plugin = true })
		stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(380, 120))
		local colour = Color3.new(1, 0, 0)
		stage:stub("StudioTheme", "GetColor", function()
			return colour
		end)
		stage:require(`{SRC}/init.server.luau`)
		local widget = stage.plugin:FindFirstChildOfClass("DockWidgetPluginGui")
		local hint = find(widget, "Start `playthrough serve` in your project, then Connect.")
		expect(hint.TextColor3).toBe(colour)
		colour = Color3.new(0, 0, 1)
		stage:fire(stage.settings.Studio, "ThemeChanged")
		expect(hint.TextColor3).toBe(colour)
		stage:fire(stage.plugin, "Unloading")
		colour = Color3.new(0, 1, 0)
		stage:fire(stage.settings.Studio, "ThemeChanged")
		expect(hint.TextColor3).toBe(Color3.new(0, 0, 1))
	end)

	test("Watch runs the specs a save touches, until it is turned off", function()
		local stage, widget, server, click, status = studio()
		local runs = 0
		stage:stub(
			"StudioTestService",
			"ExecuteMultiplayerTestAsync",
			function(_: any, _clients: number, args: any): any
				runs += 1
				return {
					file = args.file,
					seconds = 1,
					tests = { { name = "buys a sword", status = "passed", seconds = 1 } },
				}
			end
		)
		click("Connect")
		click("Watch")
		expect(status()).toBe("Watching: saving a spec or the game's code runs the specs again.")
		server.version = 2
		stage:advance(5)
		expect(runs).toBe(1)
		expect(status()).toBe("All passed.")
		-- a new end-to-end spec lists the specs again and runs them all
		table.insert(server.specs, { file = "e2e/Shop.e2e.luau", path = { "Shop.spec" } })
		server.changed = { "e2e/Shop.e2e.luau" }
		server.version = 3
		stage:advance(5)
		expect(runs).toBe(3)
		server.fail = "serve stopped"
		stage:advance(5)
		expect(status()).toBe("Watch stopped: playthrough serve: serve stopped")
		expect(find(widget, "Watch")).never.toBeNil()
		server.fail = nil
		click("Watch")
		server.fail = "gone"
		click("Connect")
		expect(find(widget, "Watch")).never.toBeNil() -- no connection, no watching
		server.fail = nil
		click("Connect")
		click("Watch")
		click("Watching")
		expect(status()).toBe("Stopped watching.")
		server.version = 4
		stage:advance(5)
		expect(runs).toBe(3)
	end)
end)
