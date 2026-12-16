--!strict
-- playthrough merge-reports <paths...>: joins the reports of several runs into one, such as the
-- shards of a CI job. Each path is a report folder, a folder of downloaded report folders, or a
-- data file; runs of the same kind are merged, and the result is written as a report of its own.

local args = require("../util/args")
local common = require("../levels/common")
local coverageReport = require("../coverage/report")
local config = require("../config/config")
local document = require("../report/document")
local history = require("../report/history")
local site = require("../report/site")

return {
	name = "merge-reports",
	usage = "merge-reports <paths...>",
	summary = "Join the reports of several runs (CI shards) into one",
	options = { "report", "config" },
	run = function(parsed: args.Parsed): number
		if #parsed.positional == 0 then
			error("name the reports to merge: playthrough merge-reports shard-1 shard-2", 0)
		end
		local settings = config.load(args.text(parsed, "config"))
		site.configure(settings.report, settings.coverage)
		local folder = args.text(parsed, "report") or settings.report.folder
		local byKind: { [string]: { document.Document } } = {}
		local kinds = {}
		for _, path in parsed.positional do
			for _, doc in site.find(path) do
				if not byKind[doc.kind] then
					byKind[doc.kind] = {}
					table.insert(kinds, doc.kind)
				end
				table.insert(byKind[doc.kind], doc)
			end
		end
		if #kinds == 0 then
			error(
				`no report data in {table.concat(parsed.positional, ", ")} (look for data/*.json in each report folder)`,
				0
			)
		end
		table.sort(kinds)
		local index = ""
		local missed: { string } = {}
		for _, kind in kinds do
			local merged = document.merge(byKind[kind])
			-- The merged coverage's files (lcov.info and the rest), compared with the last run of
			-- this kind in the folder; the Coverage page reads the merged data itself.
			local result = document.summary(merged)
			if result then
				coverageReport.files(
					result,
					settings.coverage,
					folder,
					merged.startedAt,
					history.lastCoverage(site.history(folder)[kind])
				)
				-- The merged run is the whole run, so its minimums are checked here, not in each part.
				if not settings.coverage.combine then
					for _, problem in coverageReport.missed(result, settings.coverage) do
						table.insert(missed, `{kind}: {problem}`)
					end
				end
			end
			index = site.write(folder, merged)
			local entry = history.entry(merged.startedAt, merged.seconds, merged.results)
			print(
				`{kind}: {#byKind[kind]} report{if #byKind[kind] == 1 then "" else "s"}, {entry.passed} passed, {entry.flaky} flaky, {entry.failed} failed, {entry.skipped} skipped`
					.. if entry.broken > 0
						then `, {entry.broken} spec file{if entry.broken == 1 then "" else "s"} did not run`
						else ""
			)
		end
		-- [coverage] combine: the minimums hold for every level's coverage added together, whose
		-- files (lcov.info and the rest) replace the last kind's.
		if settings.coverage.combine then
			local all = {}
			for _, kind in kinds do
				table.move(byKind[kind], 1, #byKind[kind], #all + 1, all)
			end
			for _, problem in common.combined(settings, folder, all) do
				table.insert(missed, problem)
			end
		end
		print(`\n  Wrote {index}; open it with playthrough show-report {folder}`)
		for _, problem in missed do
			print(`  {problem}`)
		end
		return if #missed > 0 then 1 else 0
	end,
}
