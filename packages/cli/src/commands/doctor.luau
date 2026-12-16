--!strict
-- playthrough doctor: checks that everything a run needs is here (the config, Studio, Rojo, the
-- Rojo project, the spec folders, the runtime) and says what to do about what is missing. The AI
-- agent setup is reported too, as `warn` lines: a run does not need it.

local fs = require("@lune/fs")
local process = require("@lune/process")
local agents = require("../util/agents")
local args = require("../util/args")
local config = require("../config/config")
local common = require("../levels/common")
local embedded = require("../embedded")
local runner = require("../studio/runner")
local studio = require("../studio/studio")
local vendored = require("../util/vendored")

return {
	name = "doctor",
	usage = "doctor",
	summary = "Check that everything a run needs is here",
	options = { "config", "studio", "runner" },
	run = function(parsed: args.Parsed): number
		local problems = 0
		local function line(ok: boolean, text: string)
			print(`  {if ok then "ok  " else "FAIL"}  {text}`)
			if not ok then
				problems += 1
			end
		end
		local loaded, settings = pcall(config.load, args.text(parsed, "config"))
		line(
			loaded,
			if loaded
				then `config ({if fs.isFile(config.FILE) then config.FILE else "defaults"})`
				else tostring(settings)
		)
		local found, executable =
			pcall(studio.find, args.text(parsed, "studio") or (loaded and settings.studio.path or nil))
		line(found, if found then `Roblox Studio at {executable}` else tostring(executable))
		local builder = if loaded then settings.builder else "rojo"
		local ran, version = pcall(process.exec, builder, { "--version" })
		line(
			ran and version.ok,
			if ran and version.ok
				then `{builder} {string.gsub(version.stdout, "%s+$", "")}`
				else `{builder} is not installed (rokit add {if builder == "argon"
					then "argon-rbx/argon"
					else "rojo-rbx/rojo"})`
		)
		if loaded then
			line(fs.isFile(settings.project), `project {settings.project}`)
			for _, level in common.LEVELS do
				local listed, specs = pcall(common.specs, settings, level)
				if not listed or #specs > 0 then
					line(listed, if listed then `{#specs} {level.name} spec file(s)` else tostring(specs))
				end
			end
			local runtime = settings.runtime
			local files = embedded.runtime
			if files and vendored.is(runtime) then
				line(
					true,
					if vendored.matches(runtime, files)
						then `runtime built into playthrough {embedded.version} (editor types from {runtime})`
						else `runtime built into playthrough {embedded.version} ({runtime} differs from it: run playthrough init to update the editor's types)`
				)
			else
				local fromProject = fs.isFile(runtime .. ".luau") or fs.isFile(runtime .. ".lua") or fs.isDir(runtime)
				line(
					fromProject or files ~= nil,
					if fromProject
						then `runtime from the project ({runtime})`
						else `runtime built into playthrough {embedded.version} (run playthrough init for editor types)`
				)
			end
		end
		for _, check in agents.check(embedded.skill) do
			print(`  {if check.ok then "ok  " else "warn"}  {check.text}`)
		end
		if parsed.flags.runner then
			local manager: string? = nil
			if process.os == "macos" then
				local ok, result = pcall(process.exec, "launchctl", { "managername" })
				manager = if ok and result.ok then (string.gsub(result.stdout, "%s+$", "")) else nil
			end
			line(runner.session(process.os, process.env, manager))
			local rokit = pcall(process.exec, "rokit", { "--version" })
			line(
				rokit,
				if rokit
					then "rokit"
					else `rokit is not installed (the Playthrough runner kit's {if process.os == "macos"
						then "setup.sh"
						else "setup.ps1"} installs it)`
			)
		end
		print(if problems == 0 then "\nready to run" else `\n{problems} problem(s)`)
		return if problems == 0 then 0 else 2
	end,
}
