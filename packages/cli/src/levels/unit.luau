--!strict
-- The unit level: spec files in Lune with Roblox stand-ins, no Studio.

local Protocol = require("../../../runtime/src/Shared/Protocol")
local args = require("../util/args")
local common = require("./common")
local config = require("../config/config")
local embedded = require("../embedded")
local sourcemap = require("../unit/sourcemap")
local prepare = require("../coverage/prepare")
local snapshots = require("../specs/snapshots")
local terminal = require("../output/terminal")
local unit = require("../unit/run")

local level = {}

function level.run(parsed: args.Parsed, settings: config.Config, picked: common.Picked): (number, string)
	local started = os.clock()
	local retries = args.integer(parsed, "retries", settings.unit.retries, 0, 5)
	local measuring = common.measuring(parsed, settings)
	local prepared: prepare.Prepared = if measuring
		then prepare.files(settings.coverage.include, settings.coverage.exclude, settings.coverage.expressions)
		else {}
	local replace = {}
	for file, result in prepared do
		replace[file] = result.source
	end
	local tree, treeProblem = sourcemap.tree(settings.project, settings.builder)
	local globals = {}
	local results = unit.run(picked.specs, {
		tree = tree,
		treeProblem = treeProblem,
		runtime = settings.runtime,
		runtimeFiles = embedded.runtime,
		grep = args.text(parsed, "grep"),
		grepInvert = args.text(parsed, "grep-invert"),
		names = picked.names,
		replace = replace,
		globals = globals,
		updateSnapshots = parsed.flags["update-snapshots"] == true,
		ci = snapshots.ci(),
		retries = retries,
		maxFailures = settings.unit.maxFailures,
		onRetry = function(file, attempt, total)
			print(terminal.retryLine(file, attempt, total))
		end,
	}, function(result)
		terminal.printFile(result)
	end)
	local hits: Protocol.Coverage = globals[Protocol.COVERAGE_GLOBAL] or {}
	return common.finish(
		common.UNIT,
		parsed,
		settings,
		results,
		os.clock() - started,
		if measuring then { prepared = prepared, hits = hits } else nil,
		{ retries = retries }
	)
end

return level
