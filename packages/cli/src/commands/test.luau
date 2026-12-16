--!strict
-- playthrough test: every level that has spec files, in order: unit (Lune), integration (one
-- Studio server, no players) and end-to-end (Studio sessions with players). --unit,
-- --integration and --e2e pick levels; each writes its kind into the one report. --watch then
-- runs again, on each save, the spec files the saved files touch.

local args = require("../util/args")
local common = require("../levels/common")
local config = require("../config/config")
local opener = require("../util/opener")
local outputs = require("../output/outputs")
local site = require("../report/site")
local task = require("@lune/task")
local watch = require("../studio/watch")

type Runner = (parsed: args.Parsed, settings: config.Config, picked: common.Picked) -> (number, string)

local RUNNERS: { [string]: Runner } = {
	unit = require("../levels/unit").run,
	integration = require("../levels/integration").run,
	e2e = require("../levels/e2e").run,
}

-- One run of the chosen levels. `files` (from --watch) narrows each level to the specs they touch.
local function once(parsed: args.Parsed, settings: config.Config, reportFolder: string, files: { string }?): number
	local chosen: { common.Level } = {}
	for _, level in common.LEVELS do
		if parsed.flags[level.name] then
			table.insert(chosen, level)
		end
	end
	local named = #chosen > 0
	if not named then
		for _, level in common.LEVELS do
			if common.present(settings, level) then
				table.insert(chosen, level)
			end
		end
		if #chosen == 0 then
			error(
				`no spec files: unit and integration specs (*.spec.luau, *.test.luau) in {settings.unit.specs} and {settings.integration.specs}, end-to-end specs (*.e2e.luau) in {settings.run.specs}`,
				0
			)
		end
	end
	-- A run of unit specs alone reads as it always has; more levels, or Studio's, say which runs.
	local announce = #chosen > 1 or chosen[1] ~= common.UNIT
	local code, index, ran, nones, kinds = 0, nil, {}, {}, {}
	for _, level in chosen do
		local picked = common.pick(level, parsed, settings, reportFolder, files)
		if picked.none then
			-- Asked for by name, or the only level: no match is an error, as it always was.
			if named or #chosen == 1 then
				error(picked.none, 0)
			end
			table.insert(nones, picked.none)
			continue
		end
		if picked.skip and files then
			continue -- a save that touches no spec of this level says nothing about it
		end
		if announce then
			print(`\n{level.label} specs\n`)
		end
		if picked.skip then
			print(picked.skip)
			continue
		end
		local levelCode, levelIndex = RUNNERS[level.name](parsed, settings, picked)
		code = math.max(code, levelCode)
		index = levelIndex
		table.insert(ran, `{level.label}: {if levelCode == 0 then "passed" else "failed"}`)
		table.insert(kinds, level.kind)
	end
	if #ran == 0 and #nones > 0 and #nones == #chosen then
		error(table.concat(nones, "; "), 0)
	end
	if files and #ran == 0 then
		print("No spec file is touched by the change.")
	end
	if #ran > 1 then
		print(`\n  {table.concat(ran, " · ")}`)
	end
	-- [coverage] combine: a run of every level the project has is the whole run, so its
	-- minimums are checked here on the levels' coverage together.
	if settings.coverage.combine and common.measuring(parsed, settings) and #kinds > 0 then
		local whole = true
		for _, level in common.LEVELS do
			if common.present(settings, level) and not table.find(kinds, level.kind) then
				whole = false
			end
		end
		if whole then
			local runs, docs = site.runs(reportFolder), {}
			for _, kind in kinds do
				table.insert(docs, runs[kind])
			end
			print("")
			for _, problem in common.combined(settings, reportFolder, docs) do
				print(`  {problem}`)
				code = math.max(code, 1)
			end
		end
	end
	if index then
		print(`\n  Report: {index} (open it with playthrough show-report)`)
		if not parsed.flags.watch then
			opener.report(index, settings.report.open, code ~= 0)
		end
	end
	return code
end

-- --watch: the first run, then a run of what each save touches, until Ctrl+C. A failed run, or
-- one with nothing to run, prints and keeps watching.
-- shortcut: a change to playthrough.toml is not reloaded; restart the watch after editing it.
local function watchRuns(parsed: args.Parsed, settings: config.Config, reportFolder: string): number
	local roots, seen = {}, {}
	for _, root in
		{ settings.unit.specs, settings.integration.specs, settings.run.specs, table.unpack(settings.coverage.include) }
	do
		if not seen[root] then
			seen[root] = true
			table.insert(roots, root)
		end
	end
	local function attempt(files: { string }?)
		local ok, problem = pcall(once, parsed, settings, reportFolder, files)
		if not ok then
			print(`\n  {problem}`)
		end
		print(`\nWatching {table.concat(roots, ", ")}: save a file to run what it touches. Ctrl+C stops.`)
	end
	local watcher = watch.new(roots)
	attempt(nil)
	while true do
		task.wait(0.5)
		local files = watcher.scan()
		if #files > 0 then
			task.wait(0.2) -- an editor's save can be several writes
			for _, file in watcher.scan() do
				if not table.find(files, file) then
					table.insert(files, file)
				end
			end
			print(`\nChanged: {table.concat(files, ", ")}`)
			attempt(files)
		end
	end
end

return {
	name = "test",
	usage = "test [filters...]",
	summary = "Run every level: unit specs in Lune, then integration and end-to-end in Studio",
	options = {
		"unit",
		"integration",
		"e2e",
		"grep",
		"grep-invert",
		"test",
		"last-failed",
		"only-changed",
		"watch",
		"workers",
		"timeout",
		"shard",
		"retries",
		"junit",
		"json",
		"studio",
		"config",
		"keep",
		"headed",
		"coverage",
		"no-coverage",
		"trace",
		"report",
		"update-snapshots",
	},
	run = function(parsed: args.Parsed): number
		local settings = config.load(args.text(parsed, "config"))
		outputs.configure(settings)
		local reportFolder = args.text(parsed, "report") or settings.report.folder
		if parsed.flags.watch then
			return watchRuns(parsed, settings, reportFolder)
		end
		return once(parsed, settings, reportFolder, nil)
	end,
}
