--!strict
-- What the three levels share: their names and settings, picking the spec files a run takes
-- (filters, --test, --last-failed, --only-changed, --shard, order) and ending a run (summary,
-- snapshots, coverage and the level's kind in the one report).

local fs = require("@lune/fs")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local args = require("../util/args")
local changed = require("../specs/changed")
local config = require("../config/config")
local coverageReport = require("../coverage/report")
local discover = require("../specs/discover")
local document = require("../report/document")
local environment = require("../report/environment")
local options = require("../config/options")
local outputs = require("../output/outputs")
local paths = require("../util/paths")
local prepare = require("../coverage/prepare")
local selection = require("../specs/selection")
local site = require("../report/site")
local snapshots = require("../specs/snapshots")

local common = {}

export type Level = {
	name: string, -- as --unit, --integration and --e2e name it
	discover: discover.Kind,
	kind: string, -- the report's kind
	section: string, -- its settings in playthrough.toml
	label: string,
	patterns: string,
}

common.UNIT = {
	name = "unit",
	discover = "unit",
	kind = "unit",
	section = "unit",
	label = "Unit",
	patterns = "*.unit.luau, or *.spec.luau and *.test.luau in [unit] specs",
} :: Level
common.INTEGRATION = {
	name = "integration",
	discover = "integration",
	kind = "integration",
	section = "integration",
	label = "Integration",
	patterns = "*.integration.luau, or *.spec.luau and *.test.luau in [integration] specs",
} :: Level
common.E2E = {
	name = "e2e",
	discover = "e2e",
	kind = "end-to-end",
	section = "run",
	label = "End-to-end",
	patterns = "*.e2e.luau, or *.spec.luau and *.test.luau in [run] specs",
} :: Level

-- In the order `playthrough test` runs them.
common.LEVELS = { common.UNIT, common.INTEGRATION, common.E2E }

function common.section(settings: config.Config, level: Level): any
	return (settings :: any)[level.section]
end

-- Every level's `specs`, for telling which level a file belongs to.
function common.roots(settings: config.Config): discover.Roots
	return { unit = settings.unit.specs, integration = settings.integration.specs, e2e = settings.run.specs }
end

-- A level's spec files, before the command line's selection.
function common.specs(settings: config.Config, level: Level, filters: { string }?): { discover.SpecFile }
	return discover.level(level.discover, common.roots(settings), filters, common.section(settings, level).ignore)
end

-- Whether the level has spec files at all.
function common.present(settings: config.Config, level: Level): boolean
	return #common.specs(settings, level) > 0
end

-- The `.swap.luau` files under the integration and end-to-end folders, as "game file=test file":
-- `<folder>/a/B.swap.luau` stands in for `a/B.luau` under the first `[coverage] include` folder
-- that has it (`src/a/B.luau` by default).
function common.swapFiles(settings: config.Config): { string }
	local found = {}
	local function walk(folder: string, top: string)
		for _, name in fs.readDir(folder) do
			local full = paths.join(folder, name)
			local stem, extension = string.match(name, "^(.+)%.swap(%.luau?)$")
			if fs.isDir(full) then
				if string.sub(name, 1, 1) ~= "." then
					walk(full, top)
				end
			elseif stem then
				local relative = string.sub(paths.join(folder, stem .. (extension :: string)), #top + 2)
				local game
				for _, include in settings.coverage.include do
					local candidate = paths.join(paths.normalize(include), relative)
					if fs.isDir(include) and fs.isFile(candidate) then
						game = candidate
						break
					end
				end
				if game == nil then
					error(
						`{full}: no game file {relative} in {table.concat(settings.coverage.include, ", ")} to stand in for`,
						0
					)
				end
				table.insert(found, `{game}={full}`)
			end
		end
	end
	local seen: { [string]: boolean } = {}
	for _, root in { settings.integration.specs, settings.run.specs } do
		local folder = paths.normalize(root)
		if not seen[folder] and not string.find(folder, "[%*%?]") and fs.isDir(folder) then
			seen[folder] = true
			walk(folder, folder)
		end
	end
	table.sort(found)
	return found
end

-- The sources the Studio test place uses in place of the game's files: swap files and [studio]
-- swap's test files, and coverage's instrumented copies of the rest (a swapped file is not measured).
function common.studioSources(settings: config.Config, prepared: prepare.Prepared): { [string]: string }?
	local sources: { [string]: string } = {}
	local any = false
	for file, result in prepared do
		sources[file] = result.source
		any = true
	end
	local entries = common.swapFiles(settings)
	table.move(settings.studio.swap, 1, #settings.studio.swap, #entries + 1, entries)
	for _, entry in entries do
		local target, replacement = string.match(entry, "^(.-)=(.+)$")
		if not target or target == "" then
			error(`[studio] swap: "{entry}" is not "game file=test file"`, 0)
		end
		local game, test = paths.normalize(target), paths.normalize(replacement :: string)
		if not fs.isFile(game) then
			error(`[studio] swap: {game} is not a file`, 0)
		elseif not fs.isFile(test) then
			error(`[studio] swap: {test} is not a file`, 0)
		end
		sources[game] = fs.readFile(test)
		prepared[game] = nil
		any = true
	end
	return if any then sources else nil
end

-- [coverage] combine: the minimums held to `docs` (one run of each level) added together. Writes
-- the combined coverage's files (lcov.info and the rest) in `folder` and returns what is missed.
function common.combined(settings: config.Config, folder: string, docs: { document.Document }): { string }
	local combined = document.combine(docs)
	local result = document.summary(combined)
	if result == nil then
		return {}
	end
	coverageReport.files(result, settings.coverage, folder, combined.startedAt, nil)
	print(`all levels: {string.format("%.2f", result.percent)}% of lines`)
	local missed = {}
	for _, problem in coverageReport.missed(result, settings.coverage) do
		table.insert(missed, `all levels: {problem}`)
	end
	return missed
end

function common.measuring(parsed: args.Parsed, settings: config.Config): boolean
	return (parsed.flags.coverage == true or settings.coverage.enabled) and parsed.flags["no-coverage"] ~= true
end

export type Picked = {
	specs: { discover.SpecFile },
	names: { [string]: { string } }?,
	none: string?, -- no spec file matches the filters
	skip: string?, -- files matched, but the selection left nothing to run, saying why
}

-- The spec files of a level this run takes, in order. `files`, from --watch: only the specs those
-- changed files touch, as --only-changed picks them.
function common.pick(
	level: Level,
	parsed: args.Parsed,
	settings: config.Config,
	reportFolder: string,
	files: { string }?
): Picked
	local section = common.section(settings, level)
	local specs = common.specs(settings, level, parsed.positional)
	if #specs == 0 then
		return { specs = {}, none = `no {level.name} spec files ({level.patterns}) match` }
	end
	local chosen = selection.choose(
		specs,
		args.text(parsed, "test"),
		parsed.flags["last-failed"] == true,
		site.runs(reportFolder)[level.kind]
	)
	if chosen.empty then
		return { specs = {}, skip = chosen.empty }
	end
	local nothing
	specs, nothing = changed.apply(chosen.specs, parsed.flags["only-changed"])
	if files and not nothing then
		specs = changed.select(specs, files)
		nothing = if #specs == 0 then "No spec file is touched by the change." else nil
	end
	if nothing then
		return { specs = {}, skip = nothing }
	end
	local shard = args.text(parsed, "shard")
	if shard then
		specs = discover.shard(specs, shard)
		if #specs == 0 then
			-- More machines than files: this one has nothing to do, which is not a failure.
			return { specs = {}, skip = `shard {shard} has no spec files` }
		end
	end
	selection.refuseFocused(specs, settings.ci.forbidOnly and snapshots.ci())
	local seed
	specs, seed = selection.order(specs, section.order, section.seed)
	if seed then
		print(`Spec files in random order, seed {seed} (to repeat: {options.envName(level.section, "seed")}={seed})`)
	end
	return { specs = specs, names = chosen.names }
end

-- Ends a level's run: the summary and the files the flags ask for, snapshots, coverage, and the
-- level's kind in the report. Returns the exit code and the report's index.html.
function common.finish(
	level: Level,
	parsed: args.Parsed,
	settings: config.Config,
	results: { Protocol.FileResult },
	elapsed: number,
	measured: { prepared: prepare.Prepared, hits: Protocol.Coverage }?,
	facts: { [string]: any }?
): (number, string)
	local reportFolder = args.text(parsed, "report") or settings.report.folder
	local updating = parsed.flags["update-snapshots"] == true
	local snapshotLine = snapshots.summary(snapshots.save(results, updating), updating)
	local code = outputs.finish(results, parsed, elapsed, level.kind)
	if snapshotLine then
		print(snapshotLine)
	end
	if measured then
		local met = coverageReport.write(
			measured.prepared,
			measured.hits,
			settings.coverage,
			reportFolder,
			level.kind,
			parsed.flags.shard ~= nil
		)
		if not met and code == 0 then
			code = 1
		end
	end
	local doc = document.new(
		level.kind,
		results,
		elapsed,
		if measured then measured.prepared else nil,
		if measured then measured.hits else nil,
		settings.coverage
	)
	if doc.environment then
		for key, value in (facts or {}) :: { [string]: any } do
			(doc.environment :: any)[key] = value
		end
		doc.environment.filter = environment.filter(
			parsed.positional,
			args.text(parsed, "grep"),
			args.text(parsed, "test"),
			args.text(parsed, "grep-invert")
		)
	end
	return code, site.write(reportFolder, doc)
end

return common
