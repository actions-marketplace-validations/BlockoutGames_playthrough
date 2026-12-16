--!strict
-- The integration level: spec files on one real Roblox server with no players. Every file of a
-- worker runs in the same Run session, one after another, so Studio starts once per worker rather
-- than once per file ([integration] isolate gives each file its own session instead).
--
-- The server prints each file's result as the file ends (runtime Server/Integration.luau). A file
-- past [integration] timeout fails and the session goes on; a session that dies (Studio crashed,
-- or the whole session ran past its limit) keeps the results it printed, the file it was on
-- fails, and a new session runs the files left.

local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local args = require("../util/args")
local attempts = require("../report/attempts")
local boot = require("../studio/boot")
local common = require("./common")
local config = require("../config/config")
local discover = require("../specs/discover")
local paths = require("../util/paths")
local place = require("../studio/place")
local prepare = require("../coverage/prepare")
local selection = require("../specs/selection")
local snapshots = require("../specs/snapshots")
local studio = require("../studio/studio")
local terminal = require("../output/terminal")
local workerPool = require("../studio/workers")

local level = {}

-- Seconds a session may take beyond its files' own time: Studio's start and the place loading.
level.STARTUP = 120

-- The files split into one batch per worker, in order: each batch is one session. Isolated, each
-- file is a batch of its own.
function level.batches(specs: { discover.SpecFile }, workers: number, isolate: boolean): { { discover.SpecFile } }
	local batches = {}
	if isolate then
		for _, spec in specs do
			table.insert(batches, { spec })
		end
		return batches
	end
	local size = math.ceil(#specs / math.max(1, math.min(workers, #specs)))
	for index, spec in specs do
		local batch = math.ceil(index / size)
		batches[batch] = batches[batch] or {}
		table.insert(batches[batch], spec)
	end
	return batches
end

export type Outcome = {
	results: { Protocol.FileResult }, -- the files that ran, each with its attempts combined
	left: { discover.SpecFile }, -- files the session never reached because it died
	coverage: Protocol.EncodedCoverage?,
}

-- What one session's log says about its batch. `problem` explains a session that died.
function level.read(batch: { discover.SpecFile }, found: { any }, problem: string): Outcome
	local byFile: { [string]: { Protocol.FileResult } } = {}
	local done, sessionError = nil, nil
	for _, entry in found do
		if type(entry) ~= "table" then
			continue
		elseif entry.done then
			done = entry
		elseif entry.sessionError then
			sessionError = tostring(entry.sessionError)
		elseif type(entry.file) == "string" and type(entry.tests) == "table" then
			local tries = byFile[entry.file] or {}
			byFile[entry.file] = tries
			table.insert(tries, entry)
		end
	end
	local outcome: Outcome = { results = {}, left = {}, coverage = if done then done.coverage else nil }
	local blamed = false
	for _, spec in batch do
		local tries = byFile[spec.file]
		if tries then
			for attempt = 2, #tries do
				print(terminal.retryLine(spec.file, attempt, #tries))
			end
			table.insert(outcome.results, attempts.combine(tries))
		elseif done then
			continue -- not started: the session stopped at maxFailures
		elseif sessionError or not blamed then
			blamed = true
			table.insert(
				outcome.results,
				{ file = spec.file, tests = {}, logs = {}, seconds = 0, error = sessionError or problem }
			)
		else
			table.insert(outcome.left, spec)
		end
	end
	return outcome
end

function level.run(parsed: args.Parsed, settings: config.Config, picked: common.Picked): (number, string)
	local section = settings.integration
	local workers = args.integer(parsed, "workers", settings.studio.workers, 1, 8)
	local timeout = args.integer(parsed, "timeout", section.timeout, 1, 86400)
	local retries = args.integer(parsed, "retries", section.retries, 0, 5)
	local executable = studio.find(args.text(parsed, "studio") or settings.studio.path)
	local keepLogs = parsed.flags.keep == true or settings.studio.keepLogs
	studio.headed = parsed.flags.headed == true or settings.studio.headed

	local started = os.clock()
	print(`Building the integration place from {settings.project}...`)
	local measuring = common.measuring(parsed, settings)
	local prepared: prepare.Prepared = if measuring
		then prepare.files(settings.coverage.include, settings.coverage.exclude, settings.coverage.expressions)
		else {}
	local replace = common.studioSources(settings, prepared)
	local buildStarted = os.clock()
	local built = place.build(settings.project, settings.builder, picked.specs, settings.runtime, replace, true)
	local placeBuild = os.clock() - buildStarted
	if measuring then
		print(`Measuring coverage in {built.instrumented} script{if built.instrumented == 1 then "" else "s"}`)
	end
	local queue = level.batches(picked.specs, workers, section.isolate)
	workers = math.min(workers, #queue)
	print(
		`Running {#picked.specs} integration spec file{if #picked.specs == 1 then "" else "s"} in {#queue} Studio session{if #queue
				== 1
			then ""
			else "s"}, {workers} at a time (runtime: {built.runtimeFrom})\n`
	)

	local results: { Protocol.FileResult } = {}
	local hits: Protocol.Coverage = {}
	-- From the clock, as host.luau's runs: a session log is found by its boot file's path.
	local sessions = datetime.now().unixTimestampMillis

	-- One Studio session for a batch of files.
	local function session(batch: { discover.SpecFile }, placeFile: string, budget: number): Outcome
		local files, requested, refused = {}, {}, {}
		for _, spec in batch do
			local saved, snapshotProblem = snapshots.read(spec.file)
			if saved then
				table.insert(requested, spec)
				table.insert(files, {
					file = spec.file,
					path = spec.path,
					game = spec.game,
					names = if picked.names then picked.names[spec.file] else nil,
					snapshots = {
						saved = saved,
						update = parsed.flags["update-snapshots"] == true,
						ci = snapshots.ci(),
					},
				})
			else
				table.insert(refused, { file = spec.file, tests = {}, logs = {}, seconds = 0, error = snapshotProblem })
			end
		end
		if #files == 0 then
			return { results = refused, left = {} }
		end
		sessions += 1
		local bootFile = paths.join(place.WORK, `integration-boot-{sessions}.luau`)
		local logFile = paths.join(place.WORK, `integration-log-{sessions}.txt`)
		fs.writeFile(
			bootFile,
			boot.session({
				files = files,
				grep = args.text(parsed, "grep"),
				grepInvert = args.text(parsed, "grep-invert"),
				coverage = measuring,
				retries = retries,
				maxFailures = budget,
				timeout = timeout,
			})
		)
		local limit = level.STARTUP + timeout * #files
		local outcome = studio.run(executable, placeFile, bootFile, logFile, limit)
		if keepLogs then
			fs.writeFile(logFile, outcome.log)
		else
			pcall(fs.removeFile, bootFile)
			pcall(fs.removeFile, logFile)
		end
		local problem = if outcome.timedOut
			then `the session stopped during this file: it ran past {limit}s ({level.STARTUP}s to start, plus [integration] timeout per file); the files after it run in a new session{studio.timeoutHint()}`
			else `Studio exited (code {outcome.code}) during this file; the files after it run in a new session. Run with --keep and read {logFile}`
		local read = level.read(requested, boot.results(outcome.log), problem)
		-- The session's phases are shared by its files, so they go on the first one only.
		if read.results[1] then
			read.results[1].timings = boot.timings(outcome.log, outcome.launchedAt, outcome.exitedAt)
		end
		table.move(refused, 1, #refused, #read.results + 1, read.results)
		return read
	end

	local function budget(): number
		return if section.maxFailures > 0 then section.maxFailures - selection.failures(results) else 0
	end
	workerPool.run(workers, built.file, queue, function(batch: { discover.SpecFile }, placeFile)
		local outcome = session(batch, placeFile, budget())
		for _, result in outcome.results do
			table.insert(results, result)
			terminal.printFile(result)
		end
		if outcome.coverage then
			Protocol.mergeCoverage(hits, outcome.coverage)
		end
		if #outcome.left > 0 then
			table.insert(queue, 1, outcome.left)
		end
	end, function(left)
		if section.maxFailures == 0 or budget() > 0 then
			return nil
		end
		local count = 0
		for _, batch in left do
			count += #batch
		end
		return `  Stopped after {section.maxFailures} failed tests ([integration] maxFailures); {count} spec file(s) not run`
	end)

	return common.finish(
		common.INTEGRATION,
		parsed,
		settings,
		results,
		os.clock() - started,
		if measuring then { prepared = prepared, hits = hits } else nil,
		{ workers = workers, retries = retries, shard = args.text(parsed, "shard"), placeBuild = placeBuild }
	)
end

return level
