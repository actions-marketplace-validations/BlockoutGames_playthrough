--!strict
-- The plugin's state and what the panel's buttons do. It is a test explorer that runs this
-- project's spec files in the open place through `playthrough serve` (which reads them from disk,
-- prints each result in its terminal and writes the HTML report). It lists each spec's tests, runs
-- a file or a single test, reruns the failures, reruns on save (Watch), opens failures at their
-- line, and shows the last coverage. Its Picker tab shows the locators for the GUI element
-- selected in the Explorer, and its Recorder tab the last recording from a play session.

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local RunService = game:GetService("RunService")
local ScriptEditorService = game:GetService("ScriptEditorService")
local Selection = game:GetService("Selection")
local ServerStorage = game:GetService("ServerStorage")
local Connection = require("./Net/Connection")
local Format = require("./Model/Format")
local Locations = require("./Locations")
local Panel = require("./Ui/Panel")
local Pick = require("./Record/Pick")
local Recorder = require("./Model/Recorder")
local Results = require("./Model/Results")
local Run = require("./Run/Run")
local Types = require("./Model/Types")
local Watch = require("./Model/Watch")

local ADDRESS_SETTING = "PlaythroughServeAddress"
local TRACE_SETTING = "PlaythroughTrace"
local RECORDINGS = "PlaythroughRecordings" -- the folder in ServerStorage saved recordings go to

local App = {}

export type App = { destroy: () -> () }

-- The instance a path of names leads to in the edit place, or nil.
local function resolve(path: { string }): Instance?
	local node: Instance? = nil
	for index, name in path do
		if index == 1 then
			local ok, service = pcall(game.GetService, game, name)
			node = if ok then service else game:FindFirstChild(name)
		elseif node then
			node = node:FindFirstChild(name)
		end
		if not node then
			return nil
		end
	end
	return node
end

-- `host` is the plugin (typed any: the type definitions leave out its plugin-only methods).
function App.new(host: any, parent: Instance): App
	local connection: Connection.Connection? = nil
	local specs: { Types.Spec } = {}
	local results: { [string]: Types.Result } = {} -- the last result of each spec file
	local watching = false
	local tracing = host:GetSetting(TRACE_SETTING) == true
	local busy = false
	local panel: Panel.Panel

	local function openInStudio(path: { string }, line: number?): boolean
		local target = resolve(path)
		if target and target:IsA("LuaSourceContainer") then
			host:OpenScript(target, line or 1)
			return true
		end
		return false
	end

	-- Lists every spec's tests in the panel (loading the specs in the edit place, no session).
	local function refreshList(current: Connection.Connection)
		local ok, listings = pcall(function()
			return Run.list(current.harness(), specs)
		end)
		panel.setSpecs(specs, if ok then listings else nil)
		for _, spec in specs do
			local last = results[spec.file]
			if last then
				panel.showResult(spec, last)
			end
		end
		if not ok then
			panel.setStatus(`Could not list the tests: {listings}`, "bad")
		end
	end

	-- Runs `chosen` one after another; `names` (by file) runs only those tests of a file.
	local function runSpecs(chosen: { Types.Spec }, names: { [string]: { string } }?)
		local current = connection
		if not current then
			panel.setStatus("Connect to playthrough serve first.", "bad")
			return
		end
		if #chosen == 0 or busy then
			return
		end
		if RunService:IsRunning() then
			panel.setStatus("Stop the running test first: a run starts its own.", "bad")
			return
		end
		busy = true
		panel.setRunning(true)
		for _, spec in chosen do
			panel.markRunning(spec.file, if names then names[spec.file] else nil)
		end
		panel.setStatus(`Running {Format.plural(#chosen, "spec file")}...`, "text")
		local failed = 0
		local ok, problem = pcall(Run.all, current, chosen, { trace = tracing }, function(spec, result)
			results[spec.file] = result
			panel.showResult(spec, result)
			failed += Results.failures(result)
		end, names)
		busy = false
		panel.setRunning(false)
		if not ok then
			panel.setStatus(tostring(problem), "bad")
		else
			panel.setStatus(Format.runEnded(failed))
		end
	end

	-- Watch mode: wait for serve to see a save, then rerun the specs it touches (a spec file
	-- itself, or all of them for a change to the game's code, which Rojo syncs into the place first).
	local function watchLoop()
		local version = 0
		local current = connection
		if current then
			-- A version past any serve has gives back its current one at once.
			local ok, now = pcall(current.changes, 1e9)
			version = if ok then now.version else 0
		end
		while watching do
			current = connection
			if not current then
				-- a failed Connect dropped it: say watch is off, as it is
				watching = false
				panel.setToggles(watching, tracing)
				break
			end
			local ok, changes = pcall(current.changes, version)
			if not watching then
				break
			end
			if not ok then
				panel.setStatus(`Watch stopped: {changes}`, "bad")
				watching = false
				panel.setToggles(watching, tracing)
				break
			end
			local plan = Watch.plan(version, changes, specs)
			version = changes.version
			if not plan then
				continue
			end
			if plan.relist then
				local okSpecs, found = pcall(current.specs)
				if okSpecs then
					specs = found
				end
			end
			refreshList(current)
			local chosen = if plan.codeChanged then specs else plan.touched
			if #chosen > 0 and not busy then
				task.wait(1) -- give Rojo a moment to sync the change into the place
				runSpecs(chosen)
			end
		end
	end

	panel = Panel.new(parent, host:GetSetting(ADDRESS_SETTING) or Connection.DEFAULT_ADDRESS, {
		connect = function(address: string)
			host:SetSetting(ADDRESS_SETTING, address)
			local candidate = Connection.new(address)
			local ok, problem = pcall(function()
				local info = candidate.info()
				specs = candidate.specs()
				connection = candidate
				panel.setStatus(
					`Connected to playthrough {info.version}: {Format.plural(#specs, "spec file")}.`,
					"good"
				)
				refreshList(candidate) -- after the status, so a listing that fails says so
			end)
			if not ok then
				connection = nil
				panel.setStatus(`Could not reach playthrough serve at {address}: {problem}`, "bad")
			end
		end,
		runAll = function()
			runSpecs(specs)
		end,
		runFailed = function()
			local chosen, names = Results.failed(specs, results)
			if #chosen == 0 then
				panel.setStatus("Nothing failed in the last run.", "muted")
				return
			end
			runSpecs(chosen, names)
		end,
		runSpec = function(spec)
			runSpecs({ spec })
		end,
		runTest = function(spec, name)
			runSpecs({ spec }, { [spec.file] = { name } })
		end,
		toggleWatch = function()
			if not connection then
				panel.setStatus("Connect to playthrough serve first.", "bad")
				return
			end
			watching = not watching
			panel.setToggles(watching, tracing)
			if watching then
				panel.setStatus("Watching: saving a spec or the game's code runs the specs again.", "text")
				task.spawn(watchLoop)
			else
				panel.setStatus("Stopped watching.", "muted")
			end
		end,
		toggleTrace = function()
			tracing = not tracing
			host:SetSetting(TRACE_SETTING, tracing)
			panel.setToggles(watching, tracing)
			panel.setStatus(
				if tracing
					then "Trace on: each failed test keeps its commands and screens, in the report."
					else "Trace off.",
				"muted"
			)
		end,
		showReport = function()
			local current = connection
			if not current then
				panel.setStatus("Connect to playthrough serve first.", "bad")
				return
			end
			local ok, problem = pcall(current.showReport)
			if not ok then
				panel.setStatus(tostring(problem), "bad")
			end
		end,
		refreshCoverage = function()
			local current = connection
			if not current then
				return
			end
			local ok, coverage = pcall(current.coverage)
			if ok then
				panel.setCoverage(coverage)
			else
				panel.setStatus(`Could not read the coverage: {coverage}`, "bad")
			end
		end,
		openSpec = function(file: string, line: number?)
			local current = connection
			if not current then
				return
			end
			local ok, problem = pcall(current.open, file, line)
			if not ok then
				panel.setStatus(tostring(problem), "bad")
			end
		end,
		openScript = function(location: Locations.Location)
			for _, path in Locations.candidates(location.path) do
				if openInStudio(path, location.line) then
					return
				end
			end
			panel.setStatus(`{location.text} is not in the edit place (it may be made while the game runs).`, "muted")
		end,
		openCoverage = function(entry: Types.CoverageFile)
			local first = entry.missed[1]
			if entry.instance and openInStudio(entry.instance, first) then
				return
			end
			local current = connection
			if current then
				pcall(current.open, entry.file, first)
			end
		end,
		loadRecording = function()
			local source = host:GetSetting(Recorder.SETTING)
			panel.setRecording(if type(source) == "string" then source else Recorder.generate({}))
		end,
		saveRecordingAsSpec = function()
			local current = connection
			if not current then
				panel.setStatus("Connect to playthrough serve first: it writes the spec into your project.", "bad")
				return
			end
			local source = host:GetSetting(Recorder.SETTING)
			if type(source) ~= "string" or source == "" then
				panel.setStatus("Nothing recorded yet: press Play, then Record in the Recorder window.", "muted")
				return
			end
			local ok, file = pcall(current.saveSpec, source)
			if not ok then
				panel.setStatus(tostring(file), "bad")
				return
			end
			pcall(current.open, file, nil)
			local listed, found = pcall(current.specs)
			if listed then
				specs = found
				refreshList(current)
			end
			panel.setStatus(`Saved {file}. It runs with the other end-to-end specs.`, "good")
		end,
		saveRecording = function()
			if RunService:IsRunning() then
				panel.setStatus("Stop the game first: a script made while it runs is gone when it stops.", "bad")
				return
			end
			local source = host:GetSetting(Recorder.SETTING)
			if type(source) ~= "string" or source == "" then
				panel.setStatus("Nothing recorded yet: press Play, then Record in the Recorder window.", "muted")
				return
			end
			local recording = ChangeHistoryService:TryBeginRecording("Save Playthrough recording")
			local folder = ServerStorage:FindFirstChild(RECORDINGS)
			if not folder then
				folder = Instance.new("Folder")
				folder.Name = RECORDINGS
				folder.Parent = ServerStorage
			end
			-- Never overwrite a script: the next free name.
			local name, count = "Recorded.e2e", 1
			while folder:FindFirstChild(name) do
				count += 1
				name = `Recorded{count}.e2e`
			end
			local module = Instance.new("ModuleScript")
			module.Name = name
			module.Source = source
			module.Parent = folder
			if recording then
				ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
			end
			pcall(ScriptEditorService.OpenScriptDocumentAsync, ScriptEditorService, module)
			panel.setStatus(
				`Saved ServerStorage.{RECORDINGS}.{name}. Specs run from disk: save it as e2e/<Name>.e2e.luau in your project.`,
				"good"
			)
		end,
	})
	panel.setToggles(watching, tracing)

	-- The Picker tab follows the Explorer's selection.
	local selectionChanged = Selection.SelectionChanged:Connect(function()
		local selected = Selection:Get()[1]
		if selected and selected:IsA("GuiObject") then
			local candidates, _, problem = Pick.read(selected)
			panel.showPick(candidates, problem)
		end
	end)

	return {
		-- Ends watch mode: the loop stops when serve answers its waiting request.
		destroy = function()
			watching = false
			selectionChanged:Disconnect()
			panel.root:Destroy()
		end,
	}
end

return App
