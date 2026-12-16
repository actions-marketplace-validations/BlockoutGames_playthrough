--!strict
-- lune run genbench [-- --project <path>] [--static] [--no-hand] [--no-mutate] [--mutants <n>] [--budget <s>] [<module or folder>...]
--
-- Measures `playthrough generate`. For each module it writes the generated spec into
-- .playthrough/genbench/ (never over a real spec), runs it alone, and reports: tests written, how
-- many compile, pass and fail, how many checks are real values against typeof/defined/TODO, the
-- module's line and branch coverage from that spec alone, and its mutation score from the tests
-- that passed. The module's hand-written unit specs get the same coverage and mutation score, for
-- comparison. With no modules named it runs the corpus below. --project runs it in another
-- project's folder, with its playthrough.toml. --mutants caps the mutants per module, picked
-- evenly through the file. --no-hand skips the hand-written specs. --static measures the generator's --static mode. Results also go to
-- .playthrough/genbench/results.json.
--
-- Each module is measured in a process of its own (this script with --one), given --budget seconds
-- (1800 by default): one still running then is stopped and reported as skipped, so a module whose
-- calls or mutants never end cannot stall the run.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Protocol = require("../packages/runtime/src/Shared/Protocol")
local common = require("../packages/cli/src/levels/common")
local changed = require("../packages/cli/src/specs/changed")
local config = require("../packages/cli/src/config/config")
local discover = require("../packages/cli/src/specs/discover")
local explore = require("../packages/cli/src/generate/explore")
local inspect = require("../packages/cli/src/generate/inspect")
local sourcemap = require("../packages/cli/src/unit/sourcemap")
local instrument = require("../packages/cli/src/coverage/instrument")
local json = require("../packages/cli/src/util/json")
local mutants = require("../packages/cli/src/mutate/mutants")
local paths = require("../packages/cli/src/util/paths")
local spec = require("../packages/cli/src/generate/spec")
local summary = require("../packages/cli/src/coverage/summary")
local unit = require("../packages/cli/src/unit/run")

-- Playthrough's own: pure util, report, coverage, config and generator modules, Roblox-side
-- runtime modules, and the fixture games.
local CORPUS = {
	"packages/cli/src/util/paths.luau",
	"packages/cli/src/util/glob.luau",
	"packages/cli/src/util/json.luau",
	"packages/cli/src/report/history.luau",
	"packages/cli/src/report/attempts.luau",
	"packages/cli/src/coverage/summary.luau",
	"packages/cli/src/coverage/instrument/lexer.luau",
	"packages/cli/src/config/options.luau",
	"packages/cli/src/generate/values.luau",
	"packages/cli/src/mutate/mutants.luau",
	"packages/cli/src/output/junit.luau",
	"packages/runtime/src/Shared/Assertions/Values.luau",
	"packages/runtime/src/Shared/Locator.luau",
	"packages/runtime/src/Shared/Doubles/Timers.luau",
	"packages/runtime/src/Server/DataStores.luau",
	"packages/runtime/src/Client/Query/Accessibility.luau",
	"fixtures/demo/src",
	"fixtures/backstage/src",
}

local OUT = ".playthrough/genbench"
local LOOP_BUDGET = 1e7 -- loop ticks a generated spec may take before a test counts as hung
local LOOP_FACTOR, LOOP_FLOOR = 20, 1e6 -- as playthrough mutate: a mutant's budget over the baseline's

local rawArgs = table.clone(process.args)
if rawArgs[1] == "--" then
	table.remove(rawArgs, 1)
end

-- Another project: run this script again in its folder, where its playthrough.toml is.
local projectAt = table.find(rawArgs, "--project")
if projectAt then
	local project = rawArgs[projectAt + 1] or error("--project takes a folder")
	table.remove(rawArgs, projectAt)
	table.remove(rawArgs, projectAt)
	local script = paths.join(process.cwd, ".lune/genbench.luau")
	local result = process.exec("lune", { "run", script, "--", table.unpack(rawArgs) }, {
		cwd = project,
		stdio = "inherit",
		env = { GENBENCH_SCRIPT = script },
	})
	process.exit(if result.ok then 0 else result.code)
end

local mutate = not table.find(rawArgs, "--no-mutate")
local static = table.find(rawArgs, "--static") ~= nil
local withHand = not table.find(rawArgs, "--no-hand")
local cap = math.huge
local moduleBudget = 1800 -- seconds one module may take
local one: string? = nil -- the module this run measures, as a child of the run of all
local flags: { string } = {} -- what a child run is given
local named: { string } = {}
local index = 1
while index <= #rawArgs do
	local value = rawArgs[index]
	if value == "--mutants" then
		cap = tonumber(rawArgs[index + 1]) or error("--mutants takes a number")
		table.insert(flags, value)
		table.insert(flags, rawArgs[index + 1])
		index += 1
	elseif value == "--budget" then
		moduleBudget = tonumber(rawArgs[index + 1]) or error("--budget takes a number of seconds")
		index += 1
	elseif value == "--one" then
		one = rawArgs[index + 1] or error("--one takes a module")
		index += 1
	elseif value == "--no-mutate" or value == "--static" or value == "--no-hand" then
		table.insert(flags, value)
	else
		table.insert(named, value)
	end
	index += 1
end

local settings = config.load(nil)
local tree, treeProblem = sourcemap.tree(settings.project, settings.builder)
local projectTree, projectProblem = tree, treeProblem

-- A module under a project of its own (a fixture game) runs with that project's tree.
local function treeFor(file: string): (sourcemap.Tree?, string?)
	local folder = string.match(file, "^(.*)/") or ""
	while folder ~= "" do
		local project = `{folder}/default.project.json`
		if fs.isFile(project) then
			return sourcemap.tree(project, settings.builder)
		end
		folder = string.match(folder, "^(.*)/") or ""
	end
	return projectTree, projectProblem
end
local handSpecs = if withHand then common.specs(settings, common.UNIT) else {}

local function modules(list: { string }): { string }
	local found = {}
	local function walk(path: string)
		if fs.isDir(path) then
			local names = fs.readDir(path)
			table.sort(names)
			for _, name in names do
				local child = paths.join(path, name)
				if fs.isDir(child) or (string.match(name, "%.luau$") and not discover.isSpec(name)) then
					walk(child)
				end
			end
		elseif fs.isFile(path) then
			table.insert(found, paths.normalize(path))
		else
			error(`there is no module or folder at {path}`)
		end
	end
	for _, path in list do
		walk(path)
	end
	return found
end

type Run = {
	passed: { [string]: { string } },
	pass: number,
	fail: number,
	errors: number,
	hits: Protocol.Coverage,
	problems: { string }, -- the first line of each failure
}

-- Runs `picked` with `replace`'s sources in place of the files; `names` keeps only those tests.
local function run(
	replace: { [string]: string },
	picked: { discover.SpecFile },
	budget: number,
	names: { [string]: { string } }?
): (Run, number)
	local ticks = 0
	local globals: { [any]: any } = {
		[mutants.TICK] = function()
			ticks += 1
			if ticks > budget then
				ticks = 0 -- the next test gets a budget of its own
				error("stopped: a loop ran too long", 0)
			end
		end,
	}
	local ok, results = pcall(unit.run, picked, {
		tree = tree,
		treeProblem = treeProblem,
		runtime = settings.runtime,
		replace = replace,
		globals = globals,
		names = names,
	})
	local out: Run = { passed = {}, pass = 0, fail = 0, errors = 0, hits = {}, problems = {} }
	if not ok then
		out.errors = #picked
		table.insert(out.problems, tostring(results))
		return out, ticks
	end
	for _, result in results do
		out.passed[result.file] = {}
		if result.error then
			out.errors += 1
			table.insert(out.problems, string.match(result.error, "^[^\n]*") or "")
		end
		for _, case in result.tests do
			if case.status == "passed" then
				out.pass += 1
				table.insert(out.passed[result.file], case.name)
			elseif case.status == "failed" then
				out.fail += 1
				table.insert(out.problems, `{case.name}: {string.match(case.error or "", "^[^\n]*")}`)
			end
		end
	end
	out.hits = globals[Protocol.COVERAGE_GLOBAL] or {}
	return out, ticks
end

-- Each module instrumented for coverage, with loop ticks so a hung test stops.
local instrumented: { [string]: instrument.Result } = {}
local function measured(file: string): instrument.Result?
	if instrumented[file] == nil then
		local result, problem = instrument.safe(fs.readFile(file), file, luau.compile, settings.coverage.expressions)
		instrumented[file] = if problem then false :: any else result
	end
	return instrumented[file] or nil
end

type Measure = {
	pass: number,
	fail: number,
	errors: number,
	lines: number?,
	branches: number?,
	mutation: number?,
	killed: number,
	mutants: number,
}

-- Line and branch coverage of `file` from `hits`.
local function coverage(file: string, hits: Protocol.Coverage, into: Measure)
	local result = measured(file)
	if not result then
		return
	end
	local built = summary.build(
		{ [file] = result.lines },
		{ [file] = hits[file] or {} },
		{ [file] = result.functions },
		{ [file] = result.branches }
	)
	local only = built.files[1]
	into.lines = if only.total == 0 then nil else only.covered / only.total * 100
	into.branches = if #only.branches == 0 then nil else only.branchesCovered / #only.branches * 100
end

-- The share of `file`'s mutants (at most `cap`, picked evenly) the `passed` tests of `picked` catch.
local function mutation(file: string, picked: { discover.SpecFile }, passed: { [string]: { string } }, into: Measure)
	local count = 0
	for _, each in picked do
		count += #(passed[each.file] or {})
	end
	if not mutate or count == 0 then
		return
	end
	local source = fs.readFile(file)
	local _, ticks = run({ [file] = mutants.baseline(source) }, picked, math.huge, passed)
	local budget = math.max(LOOP_FLOOR, ticks * LOOP_FACTOR)
	local list = mutants.of(source)
	local step = math.max(1, #list / cap)
	local at = 1
	while at <= #list do
		local outcome = run({ [file] = list[math.floor(at)].source }, picked, budget, passed)
		into.mutants += 1
		if outcome.fail > 0 or outcome.errors > 0 or outcome.pass < count then
			into.killed += 1
		end
		at += step
	end
	into.mutation = if into.mutants == 0 then nil else into.killed / into.mutants * 100
end

local function blank(): Measure
	return { pass = 0, fail = 0, errors = 0, killed = 0, mutants = 0 }
end

-- The checks of a generated spec: real values, typeof/defined/never-throws, and TODOs. An error
-- check counts as real when it names the message.
local function checks(text: string): (number, number, number)
	local real, weak, todo = 0, 0, 0
	for line in string.gmatch(text, "[^\n]+") do
		if string.find(line, "-- TODO", 1, true) then
			todo += 1
		elseif string.match(line, "^%s*end%)%.toThrow%(") then
			if string.find(line, "toThrow()", 1, true) then
				weak += 1
			else
				real += 1
			end
		elseif string.find(line, "expect(", 1, true) or string.find(line, "end).never.toThrow", 1, true) then
			if
				string.find(line, "typeof(", 1, true)
				or string.find(line, "toBeDefined()", 1, true)
				or string.find(line, "never.toThrow", 1, true)
			then
				weak += 1
			elseif not string.match(line, "^%s*expect%(function%(%)$") then
				real += 1
			end
		end
	end
	return real, weak, todo
end

local function shown(value: number?): string
	return if value then string.format("%.0f%%", value) else "-"
end

-- One module's row: the generated spec's measures and the hand-written specs' mutation score
-- (their coverage comes from the run of all). `handPassed` is the hand-written tests that passed.
local function measure(file: string, handPassed: { [string]: { string } }): { [string]: any }
	local row: { [string]: any } = { module = file }
	tree, treeProblem = treeFor(file)
	local specFile = (string.gsub(`{OUT}/{file}`, "%.luau$", ".spec.luau"))
	local okReport, report = pcall(inspect.module, file, {})
	local generatedAt = os.clock()
	local plan: any = nil
	if okReport and static then
		plan = spec.plan(report, specFile, settings.runtime, nil)
	elseif okReport then
		local explored, result = pcall(
			explore.plan,
			report,
			specFile,
			{ runtime = settings.runtime, tree = tree, treeProblem = treeProblem, specs = {} }
		)
		plan = if explored then result else { tests = {}, problem = `the generator failed: {result}` }
		row.findings, row.dropped = plan.findings, plan.dropped
		row.left, row.survivors = #(plan.left or {}), #(plan.survivors or {})
	end
	row.seconds = os.clock() - generatedAt
	row.tests = if plan then #plan.tests else 0
	row.problem = if not okReport
		then tostring(report)
		elseif plan and plan.problem then plan.problem
		elseif row.tests == 0 then "no tests"
		else nil
	if plan and plan.text then
		fs.writeDir(string.match(specFile, "^(.*)/") :: string)
		fs.writeFile(specFile, plan.text)
		row.real, row.weak, row.todo = checks(plan.text)
		local picked = { { file = specFile, path = paths.segments((string.gsub(specFile, "%.luau$", ""))) } }
		local result = measured(file)
		local generated = run(if result then { [file] = mutants.baseline(result.source) } else {}, picked, LOOP_BUDGET)
		row.gen = blank()
		row.gen.pass, row.gen.fail, row.gen.errors = generated.pass, generated.fail, generated.errors
		row.compiled = if generated.errors > 0 then 0 else row.tests
		row.unloaded = row.tests - generated.pass - generated.fail
		row.failures = generated.problems
		coverage(file, generated.hits, row.gen)
		mutation(file, picked, generated.passed, row.gen)
	end
	row.hand = blank()
	mutation(file, changed.select(handSpecs, { file }), handPassed, row.hand)
	return row
end

local function rowFile(file: string): string
	return (string.gsub(`{OUT}/{file}`, "%.luau$", ".row.json"))
end

-- A child run: one module, its row written beside its spec.
if one then
	local handPassed = if fs.isFile(`{OUT}/hand.json`) then serde.decode("json", fs.readFile(`{OUT}/hand.json`)) else {}
	local row = measure(one, handPassed)
	fs.writeDir(string.match(rowFile(one), "^(.*)/") :: string)
	fs.writeFile(rowFile(one), serde.encode("json", row))
	process.exit(0)
end

-- One module's row, from a child run given `moduleBudget` seconds: one still running then is stopped.
local script = process.env.GENBENCH_SCRIPT or paths.join(process.cwd, ".lune/genbench.luau")
local function child(file: string): { [string]: any }
	local startedAt = os.clock()
	local ok, proc = pcall(process.create, "lune", { "run", script, "--", "--one", file, table.unpack(flags) })
	if not ok then
		return { module = file, problem = `skipped: lune did not start: {proc}` }
	end
	local said = ""
	local function drain(stream: any, keep: boolean)
		task.spawn(function()
			while true do
				local chunk = stream:read()
				if chunk == nil or chunk == "" then
					break
				end
				said = if keep then string.sub(said .. chunk, 1, 2000) else said
			end
		end)
	end
	drain(proc.stdout, false)
	drain(proc.stderr, true)
	local status: any = nil
	task.spawn(function()
		status = proc:status()
	end)
	while status == nil and os.clock() - startedAt < moduleBudget do
		task.wait(0.2)
	end
	if status == nil then
		pcall(proc.kill, proc)
		return {
			module = file,
			seconds = os.clock() - startedAt,
			problem = `skipped: still running after {moduleBudget} s (generating, its spec or its mutants never ended)`,
		}
	elseif not fs.isFile(rowFile(file)) then
		local first = string.match(said, "[^\r\n]+") or `exit code {status.code}`
		return { module = file, seconds = os.clock() - startedAt, problem = `skipped: its run failed: {first}` }
	end
	local row = serde.decode("json", fs.readFile(rowFile(file)))
	row.elapsed = os.clock() - startedAt
	return row
end

local rows = {}
local totals =
	{ tests = 0, compiled = 0, pass = 0, fail = 0, unloaded = 0, real = 0, weak = 0, todo = 0, left = 0, survivors = 0 }
local sums = {
	gen = { covered = 0, lines = 0, taken = 0, branches = 0, killed = 0, mutants = 0 },
	hand = { covered = 0, lines = 0, taken = 0, branches = 0, killed = 0, mutants = 0 },
}

if fs.isDir(OUT) then
	fs.removeDir(OUT)
end

local list = modules(if #named > 0 then named else CORPUS)

-- The whole hand-written unit suite, run once with every module measured, for coverage; for the
-- mutation score, the specs that require the module, as playthrough mutate picks them.
local replace = {}
for _, file in list do
	local result = measured(file)
	if result then
		replace[file] = result.source
	end
end
local started = os.clock()
local hand = run(replace, handSpecs, math.huge)
fs.writeDir(OUT)
fs.writeFile(`{OUT}/hand.json`, serde.encode("json", hand.passed))
print(
	string.format(
		"hand-written unit suite: %d specs, %d passed, %d failed in %.0fs",
		#handSpecs,
		hand.pass,
		hand.fail,
		os.clock() - started
	)
)

for _, file in list do
	local row = child(file)
	row.tests = row.tests or 0
	row.hand = row.hand or blank()
	coverage(file, hand.hits, row.hand)
	table.insert(rows, row)

	totals.tests += row.tests
	totals.compiled += row.compiled or 0
	totals.real += row.real or 0
	totals.weak += row.weak or 0
	totals.todo += row.todo or 0
	totals.left += row.left or 0
	totals.survivors += row.survivors or 0
	if row.gen then
		totals.pass += row.gen.pass
		totals.fail += row.gen.fail
		totals.unloaded += row.unloaded
	end
	local result = measured(file)
	local lineCount = if result then #result.lines else 0
	local branchCount = if result then #result.branches else 0
	row.lineCount, row.branchCount = lineCount, branchCount
	local both: { [string]: Measure? } = { gen = row.gen, hand = row.hand }
	for key, each in both do
		local sum = sums[key]
		sum.lines += lineCount
		sum.branches += branchCount
		sum.covered += if each and each.lines then each.lines / 100 * lineCount else 0
		sum.taken += if each and each.branches then each.branches / 100 * branchCount else 0
		sum.killed += if each then each.killed else 0
		sum.mutants += if each then each.mutants else 0
	end
	local gen = row.gen or blank()
	print(
		string.format(
			"%-58s %3d tests %3d load %3d pass %3d fail %3d not run | real %3d weak %3d todo %3d | left %3d survive %3d | gen L %4s B %4s M %4s | hand L %4s B %4s M %4s%s",
			file,
			row.tests,
			row.compiled or 0,
			gen.pass,
			gen.fail,
			row.unloaded or 0,
			row.real or 0,
			row.weak or 0,
			row.todo or 0,
			row.left or 0,
			row.survivors or 0,
			shown(gen.lines),
			shown(gen.branches),
			shown(gen.mutation),
			shown(row.hand.lines),
			shown(row.hand.branches),
			shown(row.hand.mutation),
			if row.problem then `  ({row.problem})` else ""
		)
	)
end

local function ratio(a: number, b: number): number?
	return if b == 0 then nil else a / b * 100
end
local total = {
	gen = {
		lines = ratio(sums.gen.covered, sums.gen.lines),
		branches = ratio(sums.gen.taken, sums.gen.branches),
		mutation = ratio(sums.gen.killed, sums.gen.mutants),
	},
	hand = {
		lines = ratio(sums.hand.covered, sums.hand.lines),
		branches = ratio(sums.hand.taken, sums.hand.branches),
		mutation = ratio(sums.hand.killed, sums.hand.mutants),
	},
}
print(
	string.format(
		"\n%d modules: %d tests, %d in files that load, %d pass, %d fail, %d did not run | checks: %d real, %d weak, %d TODO | left %d, survivors %d",
		#list,
		totals.tests,
		totals.compiled,
		totals.pass,
		totals.fail,
		totals.unloaded,
		totals.real,
		totals.weak,
		totals.todo,
		totals.left,
		totals.survivors
	)
)
print(
	string.format(
		"generated: lines %s, branches %s, mutation %s (%d of %d)\nhand-written: lines %s, branches %s, mutation %s (%d of %d)",
		shown(total.gen.lines),
		shown(total.gen.branches),
		shown(total.gen.mutation),
		sums.gen.killed,
		sums.gen.mutants,
		shown(total.hand.lines),
		shown(total.hand.branches),
		shown(total.hand.mutation),
		sums.hand.killed,
		sums.hand.mutants
	)
)
fs.writeDir(OUT)
fs.writeFile(`{OUT}/results.json`, json.encode({ modules = rows, totals = totals, total = total }))
-- Modules can leave threads waiting (a loop of task.wait in a module the specs loaded): Lune would
-- wait for them forever.
process.exit(0)
