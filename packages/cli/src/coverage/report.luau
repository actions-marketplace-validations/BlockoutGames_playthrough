--!strict
-- The end of a run with --coverage: the table in the terminal; the coverage files [coverage]
-- formats asks for (lcov.info, cobertura.xml, coverage-summary.json, summary.md) in the coverage
-- folder inside the report, or [coverage] folder; the job summary inside GitHub Actions; and
-- whether the run reached the [coverage] minimums. The files and their source show on the
-- report's Coverage page ("html" in formats), from the run's data, so nothing here writes HTML.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local github = require("../output/github")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local config = require("../config/config")
local cobertura = require("./formats/cobertura")
local history = require("../report/history")
local istanbul = require("./formats/istanbul")
local lcov = require("./formats/lcov")
local paths = require("../util/paths")
local prepare = require("./prepare")
local reportSite = require("../report/site")
local summary = require("./summary")

local report = {}

export type Settings = config.Coverage

-- Where the coverage files go: [coverage] folder, else the coverage folder of the report.
function report.folder(settings: Settings, reportFolder: string): string
	return settings.folder or paths.join(reportFolder, "coverage")
end

local function percent(covered: number, total: number): number
	return if total == 0 then 100 else covered / total * 100
end

-- One decimal; anything short of 100 never shows as 100.
local function shown(value: number): string
	local text = string.format("%.1f", value)
	if text == "100.0" and value < 100 then
		text = "99.9"
	end
	return text .. "%"
end

-- What changed since the earlier run, as Markdown for summary.md and pull request comments.
function report.changes(result: summary.Summary, previous: history.Coverage?): string
	if not previous then
		return ""
	end
	local now = history.coverage(result)
	local lines = { "", "**Since the last run**", "", "| | Before | Now | Change |", "| --- | ---: | ---: | ---: |" }
	for _, metric in { { "Lines", "l" }, { "Functions", "f" }, { "Branches", "b" } } do
		local a: { number } = (now :: any)[metric[2]]
		local b: { number } = (previous :: any)[metric[2]]
		local x, y = percent(a[1], a[2]), percent(b[1], b[2])
		table.insert(lines, `| {metric[1]} | {shown(y)} | {shown(x)} | {string.format("%+.1f pts", x - y)} |`)
	end
	local moved = {}
	for file, values in now.files do
		local earlier = previous.files[file]
		local x = percent(values[1], values[2])
		if not earlier then
			table.insert(moved, { file = file, text = `new, {shown(x)}`, size = 1000 })
		else
			local y = percent(earlier[1], earlier[2])
			if math.abs(x - y) >= 0.05 then
				table.insert(moved, { file = file, text = `{shown(y)} → {shown(x)}`, size = math.abs(x - y) })
			end
		end
	end
	table.sort(moved, function(a, b)
		if a.size ~= b.size then
			return a.size > b.size
		end
		return a.file < b.file
	end)
	if #moved > 0 then
		table.insert(lines, "")
		table.insert(lines, "| Changed file | Lines |")
		table.insert(lines, "| --- | ---: |")
		for index = 1, math.min(15, #moved) do
			table.insert(lines, `| \`{moved[index].file}\` | {moved[index].text} |`)
		end
		if #moved > 15 then
			table.insert(lines, `| … and {#moved - 15} more | |`)
		end
	end
	return table.concat(lines, "\n") .. "\n"
end

-- The old coverage site's pages, which now live on the report's Coverage page. Removes only what
-- that site wrote: the pages its list (_playthrough/pages.json) names and the two top pages, each
-- only when it links the site's stylesheet, then its own assets and the folders this empties.
-- lcov.info and the other files, and anything else, stay.
local SITE_ASSETS = { "coverage.css", "coverage.js", "icon.png", "history.json", "pages.json" }

function report.clean(folder: string)
	local assets = paths.join(folder, "_playthrough")
	local pages = { "index.html", "files.html" }
	local manifest = paths.join(assets, "pages.json")
	if fs.isFile(manifest) then
		local ok, listed = pcall(serde.decode, "json" :: "json", fs.readFile(manifest))
		if ok and type(listed) == "table" then
			for _, relative in listed do
				if
					type(relative) == "string"
					and string.match(relative, "%.html$")
					and not string.find(relative, "..", 1, true)
					and not string.match(relative, "^[/\\]")
				then
					table.insert(pages, relative)
				end
			end
		end
	end
	local parents: { [string]: boolean } = {}
	for _, relative in pages do
		local target = paths.join(folder, relative)
		if fs.isFile(target) and string.find(fs.readFile(target), "_playthrough/coverage.css", 1, true) then
			fs.removeFile(target)
			local parent = string.match(relative, "^(.+)/[^/]+$")
			while parent do
				parents[parent] = true
				parent = string.match(parent, "^(.+)/[^/]+$")
			end
		end
	end
	if fs.isDir(assets) then
		for _, name in SITE_ASSETS do
			local file = paths.join(assets, name)
			if fs.isFile(file) then
				fs.removeFile(file)
			end
		end
		parents["_playthrough"] = true
	end
	-- Deepest first, so a folder's emptied folders go before it.
	local order = {}
	for parent in parents do
		table.insert(order, parent)
	end
	table.sort(order, function(a, b)
		return #a > #b
	end)
	for _, relative in order do
		local dir = paths.join(folder, relative)
		if fs.isDir(dir) and #fs.readDir(dir) == 0 then
			fs.removeDir(dir)
		end
	end
end

-- Writes the coverage files [coverage] formats asks for, with what changed since `previous` (the
-- last run's coverage) in summary.md. Returns the folder, or nil when no file was asked for.
function report.files(
	result: summary.Summary,
	settings: Settings,
	reportFolder: string,
	at: number,
	previous: history.Coverage?
): string?
	local folder = report.folder(settings, reportFolder)
	if fs.isDir(folder) then
		report.clean(folder)
	end
	local function wants(format: string): boolean
		return table.find(settings.formats, format) ~= nil
	end
	local markdown = summary.markdown(result) .. report.changes(result, previous)
	local files = {}
	local function write(name: string, content: string)
		if not fs.isDir(folder) then
			fs.writeDir(folder)
		end
		fs.writeFile(paths.join(folder, name), content)
		table.insert(files, name)
	end
	if wants("lcov") then
		write("lcov.info", lcov.write(result))
	end
	if wants("cobertura") then
		write("cobertura.xml", cobertura.write(result, at))
	end
	if wants("istanbul") then
		write("coverage-summary.json", istanbul.write(result))
	end
	if wants("markdown") then
		write("summary.md", markdown)
	end
	if github.active() then
		github.appendSummary(markdown)
	end
	return if #files > 0 then folder else nil
end

-- The [coverage] minimums `result` misses, each as a line to print.
function report.missed(result: summary.Summary, settings: Settings): { string }
	local problems = {}
	local function check(name: string, value: number, minimum: number, setting: string)
		if minimum > 0 and value + 1e-9 < minimum then
			table.insert(
				problems,
				`{name} {string.format("%.1f", value)}% is below {minimum}% ([coverage] {setting} in playthrough.toml)`
			)
		end
	end
	check("Line coverage", result.percent, settings.lines, "lines")
	check("Function coverage", percent(result.functionsCovered, result.functionsTotal), settings.functions, "functions")
	check("Branch coverage", percent(result.branchesCovered, result.branchesTotal), settings.branches, "branches")
	if settings.perFile > 0 then
		for _, file in result.files do
			check(file.file, file.percent, settings.perFile, "perFile")
		end
	end
	return problems
end

-- Reports a run's coverage of `kind` and returns whether every minimum was met. A shard is one part
-- of a run, so its minimums are left to merge-reports, which sees the whole run.
function report.write(
	prepared: prepare.Prepared,
	hits: Protocol.Coverage,
	settings: Settings,
	reportFolder: string,
	kind: string,
	shard: boolean?
): boolean
	local result = summary.build(prepare.lines(prepared), hits, prepare.functions(prepared), prepare.branches(prepared))
	print("\nCoverage")
	print(summary.table(result))
	local previous = history.lastCoverage(reportSite.history(reportFolder)[kind])
	local folder = report.files(result, settings, reportFolder, os.time(), previous)
	if folder then
		print(`\n  Coverage files: {folder}`)
	end
	if settings.combine then
		print(
			"  Minimums are checked on every level's coverage together: when one run has them all, or by playthrough merge-reports."
		)
		return true
	elseif shard then
		print("  Minimums are checked when the shards' reports are merged (playthrough merge-reports).")
		return true
	end
	local problems = report.missed(result, settings)
	for _, problem in problems do
		print(`  {problem}`)
	end
	return #problems == 0
end

return report
