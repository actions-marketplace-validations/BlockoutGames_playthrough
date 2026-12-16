--!strict
-- Each MCP tool's answer, through the protocol, with a stand-in for the `playthrough` command
-- (no Studio) and a report folder written here: the text agents read, and that it stays small.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local config = require("../../../packages/cli/src/config/config")
local json = require("../../../packages/cli/src/mcp/json")
local protocol = require("../../../packages/cli/src/mcp/protocol")
local tools = require("../../../packages/cli/src/mcp/tools")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = ".playthrough/work/test-mcp"
local SPEC = `{ROOT}/e2e/Shop.e2e.luau`

local function write(file: string, text: string)
	local folder = string.match(file, "^(.*)/[^/]*$") :: string
	if not fs.isDir(folder) then
		fs.writeDir(folder)
	end
	fs.writeFile(file, text)
end

local RESULTS: { any } = {
	{
		file = SPEC,
		kind = "end-to-end",
		seconds = 3,
		logs = {},
		tests = {
			{
				name = "the shop › buys a sword",
				status = "failed",
				seconds = 1,
				line = 3,
				error = "expected Coins: 0\nbut found Coins: 100",
				snapshot = "ScreenGui DemoGui\n  button Shop",
				steps = { { name = "open the shop", seconds = 0.1 } },
				logs = { { source = "server", level = "error", message = "Buy failed: nil item", at = 0.5 } },
			},
			{ name = "the shop › opens", status = "passed", seconds = 1, steps = {}, logs = {}, flaky = true },
			{ name = "the shop › closes", status = "skipped", seconds = 0, steps = {}, logs = {} },
		} :: { any },
	},
	{
		file = `{ROOT}/e2e/Broken.e2e.luau`,
		kind = "end-to-end",
		seconds = 0,
		logs = {},
		tests = {},
		error = "the spec failed to load: oops",
	},
}

local SURVEY = {
	version = 1,
	at = 1700000000,
	project = "default.project.json",
	remotes = { { path = { "ReplicatedStorage", "Remotes", "Buy" }, class = "RemoteEvent" } },
	prompts = {},
	clickDetectors = {},
	guis = {
		{
			name = "Hud",
			enabled = true,
			buttons = { { name = "Shop", path = "Shop", text = "Shop", visible = true } },
			inputs = {},
		},
	},
	dataStores = {},
	modules = {},
	tools = {},
	spawns = { { "Workspace", "SpawnLocation" } },
	starterGuis = {},
}

local function fixture()
	if fs.isDir(ROOT) then
		fs.removeDir(ROOT)
	end
	write(SPEC, "local a = 1\nlocal b = 2\nexpect(coins).toBe(0)\nlocal c = 3\n")
	write(
		`{ROOT}/data/end-to-end.json`,
		serde.encode("json", {
			version = 1,
			kind = "end-to-end",
			startedAt = 1,
			seconds = 3,
			shards = 1,
			results = RESULTS,
			coverage = {
				lines = { ["src/Shop.luau"] = { 1, 2, 3, 5, 6 } },
				functions = { ["src/Shop.luau"] = { { name = "buy", line = 1 }, { name = "refund", line = 5 } } },
				branches = {},
				hits = { ["src/Shop.luau"] = "1:1,2:1,3:1,-1:1" },
				sources = {},
				threshold = 0,
			},
		})
	)
	local function run(at: number, status: string): any
		return {
			at = at,
			seconds = 1,
			passed = 0,
			failed = 0,
			flaky = 0,
			skipped = 0,
			broken = 0,
			tests = {
				["e2e/Shop › opens"] = { status = status, seconds = 1 },
				["e2e/Shop › steady"] = { status = "passed", seconds = 1 },
			},
		}
	end
	write(
		`{ROOT}/data/history.json`,
		serde.encode("json", { ["end-to-end"] = { run(1, "passed"), run(2, "failed"), run(3, "flaky") } })
	)
	write(`{ROOT}/survey.json`, serde.encode("json", SURVEY))
end

local calls: { { string } } = {}
local failing = false -- every playthrough command fails to start
local testResults: { any }?, testCode: number?, testOutput: string? = nil, nil, nil -- what `test` answers

local function context(): tools.Context
	local settings = config.load()
	settings.report.folder = ROOT
	settings.run.specs = `{ROOT}/e2e`
	settings.integration.specs = `{ROOT}/integration`
	return {
		settings = function()
			return settings
		end,
		exec = function(arguments, label)
			table.insert(calls, arguments)
			local log = `{ROOT}/mcp/{label}.log`
			local command = arguments[1]
			if failing then
				return { code = 2, stdout = "", output = "playthrough: could not start", log = log }
			elseif command == "test" then
				local file = string.match(arguments[2], "^%-%-json=(.+)$") :: string
				write(file, serde.encode("json", testResults or RESULTS))
				return { code = testCode or 1, stdout = "", output = testOutput or "", log = log }
			elseif command == "list" then
				local listed = {
					version = 1,
					files = {
						{
							file = "e2e/Shop.e2e.luau",
							kind = "e2e",
							tests = { { name = "opens", line = 4 }, { name = "buys", line = 9 } },
						},
						{
							file = "tests/unit/Price.spec.luau",
							kind = "unit",
							tests = { { name = "adds", line = 2, skip = true } },
						},
						{
							file = "tests/unit/Bad.spec.luau",
							kind = "unit",
							tests = {},
							error = "the spec failed to load: x",
						},
					},
				}
				return { code = 0, stdout = serde.encode("json", listed), output = "", log = log }
			elseif command == "doctor" then
				local text = "  ok    config (playthrough.toml)\n  FAIL  rojo is not installed (rokit add rojo-rbx/rojo)\n"
					.. "  ok    project default.project.json\n  warn  no skill at a (playthrough init --agents)\n"
					.. "  warn  no skill at b (playthrough init --agents)\n  warn  odd\n\n1 problem(s)\n"
				return { code = 2, stdout = text, output = text, log = log }
			elseif command == "survey" then
				return { code = 0, stdout = "", output = "", log = log } -- leaves the saved survey as it is
			elseif command == "inspect" then
				local text = serde.encode("json", { module = arguments[2], members = { { name = "total", line = 3 } } })
				return { code = 0, stdout = text, output = text, log = log }
			elseif command == "generate" then
				local left: { any } = { { line = 2, member = "Basket.add" } }
				for line = 3, 13 do
					table.insert(left, { line = line, member = "Basket.total", condition = `n > {line}`, way = false })
				end
				left[2].closest, left[2].way = "Basket.total(1)", true
				local made = arguments[2] == "src/Basket.luau"
				local text = serde.encode("json", {
					file = "tests/unit/Basket.spec.luau",
					written = not table.find(arguments, "--dry-run"),
					exists = false,
					text = "-- the whole spec",
					tests = if made
						then {
							{ name = "total returns a number", member = "total", code = "...", snippet = "..." },
							{ name = "total(0) returns 0", member = "total", code = "...", snippet = "..." },
						}
						else {},
					before = { lines = 0, linesTotal = 10, branches = 0, branchesTotal = 4, killed = 0, mutants = 6 },
					after = { lines = 8, linesTotal = 10, branches = 3, branchesTotal = 4, killed = 3, mutants = 6 },
					left = if made then left else {},
					survivors = {
						{ line = 4, change = "> -> >=", code = "if n > 0 then" },
						{ line = 9, change = "* -> /", code = "return n * 1", likely = "x * 1 is x / 1" },
					},
					findings = { "Basket.total(nil) crashed: attempt to compare nil < number" },
					dropped = { "Basket.path(): what it gives holds this machine's folders" },
				})
				return { code = 0, stdout = text, output = text, log = log }
			end
			return { code = 2, stdout = "", output = "playthrough: could not start", log = log }
		end,
	}
end

-- A tool's answer through the protocol: its text, and whether it is an error.
local function call(name: string, arguments: any): (string, boolean)
	local target: protocol.Server = {
		name = "playthrough",
		version = "test",
		instructions = "",
		tools = tools.TOOLS :: any,
		context = context(),
	}
	local line = protocol.line(
		target,
		json.encode({
			jsonrpc = "2.0",
			id = 1,
			method = "tools/call",
			params = {
				name = name,
				arguments = arguments,
				_meta = { ["io.modelcontextprotocol/protocolVersion"] = "2026-07-28" },
			},
		})
	) :: string
	local result = json.decode(line).result
	return result.content[1].text, result.isError
end

-- The answer of a tool that answers in JSON.
local function data(name: string, arguments: any): any
	return json.decode((call(name, arguments)))
end

local function results(list: { any })
	write(
		`{ROOT}/data/end-to-end.json`,
		serde.encode(
			"json",
			{ version = 1, kind = "end-to-end", startedAt = 1, seconds = 1, shards = 1, results = list }
		)
	)
end

local function failed(name: string, line: number?, error: string, extra: any?): any
	local result = { name = name, status = "failed", seconds = 1, line = line, error = error, steps = {}, logs = {} }
	for key, value in extra or {} do
		result[key] = value
	end
	return result
end

return Playthrough.spec(function()
	test.beforeEach(function()
		fixture()
		table.clear(calls)
		failing = false
		testResults, testCode, testOutput = nil, nil, nil
	end)

	test("every tool has a name, a short description and a closed schema", function()
		for _, tool in protocol.listing(tools.TOOLS :: any) do
			expect(string.match(tool.name, "^[%l%d_]+$")).toBeTruthy()
			expect(#tool.description > 20 and #tool.description <= 350).toBe(true)
			expect(tool.inputSchema.additionalProperties).toBe(false)
		end
	end)

	test("run_tests passes the options to playthrough test and answers with counts, then each failure", function()
		local text, isError = call("run_tests", { level = "e2e", files = { "shop" }, grep = "buys", coverage = true })
		expect(isError).toBe(false)
		expect(calls[1][1]).toBe("test")
		expect(calls[1]).toContain("--e2e")
		expect(calls[1]).toContain("shop")
		expect(calls[1]).toContain("--grep=buys")
		expect(calls[1]).toContain("--coverage")
		local lines = string.split(text, "\n")
		expect(lines[1]).toMatch("^1 failed, 1 passed, 1 flaky, 1 skipped, 1 did not run %(exit 1, %d+%.%ds%)$")
		expect(lines[2]).toMatch("^coverage: lines 60%.0%% %(3/5%), functions ")
		expect(table.concat(lines, "\n", 3)).toBe(table.concat({
			"",
			SPEC,
			"  3 the shop › buys a sword: expected Coins: 0",
			"    2| local b = 2",
			"    3> expect(coins).toBe(0)",
			"    4| local c = 3",
			"",
			`{ROOT}/e2e/Broken.e2e.luau`,
			"  did not run: the spec failed to load: oops",
			`log: {ROOT}/mcp/run_tests.log`,
		}, "\n"))
	end)

	test("run_tests refuses a filter that is a flag or leaves the project", function()
		local text, isError = call("run_tests", { files = { "--studio=x" } })
		expect(isError).toBe(true)
		expect(text).toMatch("cannot start with")
		local why, outside = call("run_tests", { files = { "../other" } })
		expect(outside).toBe(true)
		expect(why).toMatch("leaves the project")
		expect(#calls).toBe(0)
	end)

	test("a run that cannot start is an error with the end of its output", function()
		local target = context()
		local exec = target.exec
		target.exec = function(_, label)
			local ran = exec({ "nothing" }, label)
			return ran
		end
		local runTests
		for _, tool in tools.TOOLS do
			if tool.name == "run_tests" then
				runTests = tool
			end
		end
		local ok, problem = pcall(runTests.run, {}, target)
		expect(ok).toBe(false)
		expect(tostring(problem)).toMatch("did not start")
		expect(tostring(problem)).toMatch("could not start")
	end)

	test("rerun_failed runs with --last-failed, and onlyChanged with --only-changed", function()
		expect((call("rerun_failed", {}))).toMatch("^1 failed")
		expect(calls[1]).toContain("--last-failed")
		call("run_tests", { onlyChanged = true })
		expect(calls[2]).toContain("--only-changed")
	end)

	test("a run that fails with every test passing ends with what the output says", function()
		testResults = { { file = SPEC, kind = "unit", seconds = 1, logs = {}, tests = {} } }
		testOutput = "\27[32m0 passed\27[0m\n  src/Shop.luau 50.0% is below 100%\n\n  Report: .playthrough/index.html\n"
		local text = call("run_tests", { coverage = true })
		expect(text).toMatch("^0 passed %(exit 1, ")
		expect(text).toContain(`\n\n0 passed\nsrc/Shop.luau 50.0% is below 100%\nlog: {ROOT}/mcp/run_tests.log`)
		expect(text).never.toMatch("Report:")
		-- A run that passes says only so.
		testCode, testOutput = 0, nil
		fs.removeFile(`{ROOT}/data/end-to-end.json`)
		expect((call("run_tests", { coverage = true }))).toMatch("^0 passed %(exit 0, %d+%.%ds%)$")
	end)

	test("last_results reads the report without running", function()
		expect((call("last_results", {}))).toBe(table.concat({
			"1 failed, 1 passed, 1 flaky, 1 skipped, 1 did not run",
			"",
			`{ROOT}/e2e/Broken.e2e.luau`,
			"  did not run: the spec failed to load: oops",
			"",
			SPEC,
			"  3 the shop › buys a sword: expected Coins: 0",
			"    2| local b = 2",
			"    3> expect(coins).toBe(0)",
			"    4| local c = 3",
		}, "\n"))
		expect(#calls).toBe(0)
		expect((call("last_results", { level = "unit" }))).toBe("0 passed")
	end)

	test("one error in several tests is listed once, then named, and the list stops at its cap", function()
		local other = `{ROOT}/e2e/Zed.e2e.luau` -- listed after Shop
		write(other, "x\n")
		local twice = "\27[31mServer error\27[0m: no Inventory\nstack"
		results({
			{
				file = SPEC,
				kind = "end-to-end",
				seconds = 1,
				logs = {},
				tests = { failed("a", 1, twice), failed("b", 3, twice), failed("c", nil, "lost") },
			},
			{ file = other, kind = "end-to-end", seconds = 1, logs = {}, tests = { failed("d", 1, twice) } },
		})
		local text = call("last_results", {})
		expect(text).toContain("  1 a: Server error: no Inventory\n    1> local a = 1\n    2| local b = 2\n")
		expect(text).toContain("  3 b: same error as line 1\n")
		expect(text).toContain("  ? c: lost\n")
		expect(text).toContain(`\n{other}\n  1 d: same error as {SPEC}:1`)
		local most = tools.MAX_FAILURES
		tools.MAX_FAILURES = 2
		text = call("last_results", {})
		tools.MAX_FAILURES = most
		expect(text).toMatch("\n2 more failed %(get_failure with the file for any of them%)$")
		-- get_failure names the others that failed the same way.
		text = call("get_failure", { file = "Shop", test = "b" })
		expect(text).toContain(`same error in 2 other tests:\n  1 a\n  {other}:1 d`)
	end)

	test("get_failure has the whole error, the source around it, the screen and the game's errors", function()
		local text = call("get_failure", { file = "Shop", test = "buys" })
		expect(text).toBe(table.concat({
			`{SPEC}:3 the shop › buys a sword (end-to-end)`,
			"expected Coins: 0",
			"but found Coins: 100",
			"",
			"1| local a = 1",
			"2| local b = 2",
			"3> expect(coins).toBe(0)",
			"4| local c = 3",
			"5| ",
			"",
			"screen:",
			"ScreenGui DemoGui",
			"  button Shop",
			"",
			"game logs:",
			"  server error: Buy failed: nil item",
			"",
			"steps: open the shop",
		}, "\n"))
		expect((call("get_failure", { file = "Broken" }))).toBe(
			`{ROOT}/e2e/Broken.e2e.luau (end-to-end) did not run:\nthe spec failed to load: oops`
		)
		local why, isError = call("get_failure", { file = "Shop", test = "opens" })
		expect(isError).toBe(true)
		expect(why).toMatch("no failed test matches")
	end)

	test("get_failure cuts a long error and the game's logs, and has earlier attempts and the trace", function()
		local logs = {}
		for index = 1, 12 do
			table.insert(
				logs,
				{ source = "server", level = "warning", message = if index == 1 then nil else `w{index}`, at = 0 }
			)
		end
		local trace = require("../../../packages/cli/src/report/trace")
		write(trace.FILE, "<html>")
		results({
			{
				file = SPEC,
				kind = "end-to-end",
				seconds = 1,
				logs = {},
				tests = {
					failed("long", nil, string.rep("x", 4100), {
						logs = logs,
						earlier = {
							{ status = "failed", seconds = 1, error = "first\nmore" },
							{ status = "missing", seconds = 0 },
						} :: { any },
						trace = {},
					}),
				},
			},
		})
		local text = call("get_failure", { file = SPEC })
		fs.removeFile(trace.FILE)
		local start = `{SPEC}:? long (end-to-end)\n{string.rep("x", 4000)}\n... (100 more characters)\n`
		expect(string.sub(text, 1, #start)).toBe(start)
		expect(text).toContain("game logs:\n  server warning: \n  server warning: w2\n")
		expect(text).toContain("  server warning: w10\n  ... 2 more\n")
		expect(text).toContain("attempt 1: failed: first\nattempt 2: missing\n")
		expect(text).toContain(`trace: {trace.FILE}`)
	end)

	test("flaky_tests finds the tests whose status changed, from the history", function()
		expect((call("flaky_tests", {}))).toBe(
			"e2e/Shop › opens (end-to-end): 1 passed, 1 failed, 1 flaky of 3, last flaky"
		)
		write(`{ROOT}/data/history.json`, "{}")
		expect((call("flaky_tests", {}))).toBe("no unsteady tests in the report's history")
	end)

	test("coverage_gaps lists the uncalled functions and the lines never run", function()
		expect((call("coverage_gaps", {}))).toBe(
			"lines 60.0% (3/5), functions 50.0% (1/2), branches 100.0% (0/0)\n"
				.. "src/Shop.luau 60% (3/5): never called refund:5; lines never run 5-6"
		)
		local _, isError = call("coverage_gaps", { file = "nothing-matches" })
		expect(isError).toBe(false)
	end)

	test("list_tests names each file's tests, or with too many only the files, and filters", function()
		expect((call("list_tests", {}))).toBe(table.concat({
			"3 tests in 2 files: e2e 2, unit 1",
			"did not load:",
			"  tests/unit/Bad.spec.luau: the spec failed to load: x",
			"e2e/Shop.e2e.luau (e2e)",
			"  4 opens",
			"  9 buys",
			"tests/unit/Price.spec.luau (unit)",
			"  2 adds (skipped)",
		}, "\n"))
		expect((call("list_tests", { limit = 2 }))).toContain(
			"too many to name: narrow with files or grep\ne2e/Shop.e2e.luau (e2e) 2\ntests/unit/Price.spec.luau (unit) 1"
		)
		expect((call("list_tests", { level = "unit" }))).toMatch(
			"^1 test in 1 file\n.*\ntests/unit/Price%.spec%.luau\n"
		)
		expect((call("list_tests", { grep = "BUY|nothing" }))).toBe(
			"1 test in 1 file\ndid not load:\n  tests/unit/Bad.spec.luau: the spec failed to load: x\ne2e/Shop.e2e.luau\n  9 buys"
		)
	end)

	test("doctor answers ready or not, each problem, and warnings that share a fix on one line", function()
		expect((call("doctor", {}))).toBe(table.concat({
			"not ready: 2 checks passed",
			"FAIL: rojo is not installed (rokit add rojo-rbx/rojo)",
			"warn: odd",
			"warn: no skill at a; no skill at b (playthrough init --agents)",
		}, "\n"))
	end)

	test("a failure's summary keeps its first line, and the reason a line ending in a colon introduces", function()
		expect(tools.firstLine("expected Coins: 0\nbut found Coins: 100", 240)).toBe("expected Coins: 0")
		expect(tools.firstLine("toBeAccessible(): got 1 issue:\n  text contrast 4.00:1, under 4.5:1\n  more", 240)).toBe(
			"toBeAccessible(): got 1 issue: text contrast 4.00:1, under 4.5:1"
		)
		expect(tools.firstLine("got 1 issue:", 240)).toBe("got 1 issue:")
		expect(tools.firstLine(string.rep("x", 300), 240)).toBe(string.rep("x", 240) .. "...")
	end)

	test("inspect_module gives the inspector's JSON, and a path outside the project is refused", function()
		expect(data("inspect_module", { module = "src/Basket.luau" }).members[1].name).toBe("total")
		local _, isError = call("inspect_module", { module = "../elsewhere/Basket.luau" })
		expect(isError).toBe(true)
	end)

	test("generate_tests says what it wrote, what the specs cover before and after, and what is left", function()
		expect((call("generate_tests", { module = "src/Basket.luau" }))).toBe(table.concat({
			"wrote tests/unit/Basket.spec.luau: 2 tests for total (1 call left out)",
			"lines 0% -> 80% (8/10), branches 0% -> 75% (3/4), mutation 0% -> 50% (3/6)",
			"left 12 (no test reaches these: write a test for each):",
			"  line 2 Basket.add: never called",
			"  line 3 Basket.total: make `n > 3` true; closest call: Basket.total(1)",
			"  line 4 Basket.total: make `n > 4` false",
			"  line 5 Basket.total: make `n > 5` false",
			"  line 6 Basket.total: make `n > 6` false",
			"  line 7 Basket.total: make `n > 7` false",
			"  line 8 Basket.total: make `n > 8` false",
			"  line 9 Basket.total: make `n > 9` false",
			"  line 10 Basket.total: make `n > 10` false",
			"  line 11 Basket.total: make `n > 11` false",
			`  ... 2 more: {ROOT}/mcp/generate_tests.log`,
			"survivors 2 (no test fails when the code changes so: check what it does):",
			"  line 4: > -> >= in `if n > 0 then`",
			"  line 9: * -> / in `return n * 1` (likely equivalent: x * 1 is x / 1)",
			"findings 1 (calls that crashed or never finished):",
			"  Basket.total(nil) crashed: attempt to compare nil < number",
		}, "\n"))
	end)

	test("generate_tests with nothing new to write says so, with what is left", function()
		local text = call("generate_tests", { module = "src/Shop.luau", dryRun = true })
		expect(text).toMatch("^tests/unit/Basket%.spec%.luau: no new tests %(1 call left out%)\nlines ")
	end)

	test("get_config gives a line per section, marking what the file or the environment set", function()
		local text = call("get_config", {})
		expect(text).toMatch("^builder = rojo, ")
		expect(text).toContain("runtime = packages/runtime/src*")
		expect(text).toContain(`\n[report] folder = {ROOT}, `)
		expect(text).toContain('include = ["packages"]*')
		expect(text).toContain("exclude = []")
		local loaded = config.load
		config.load = function(...)
			local settings = loaded(...)
			settings.sources["report.history"] = "PLAYTHROUGH_HISTORY"
			return settings
		end
		text = call("get_config", {})
		config.load = loaded
		expect(text).toContain("history = 30 (PLAYTHROUGH_HISTORY)")
	end)

	test("survey_game reuses the last survey and answers in a few lines", function()
		local text = call("survey_game", {})
		expect(#calls).toBe(0)
		expect(string.split(text, "\n")[1]).toBe("Remotes (1): ReplicatedStorage.Remotes.Buy (RemoteEvent)")
		expect(text).toContain("\nScreenGui Hud: 1 button(s) shown (Shop), 0 hidden; 0 text box(es)\n")
		expect(text).toContain(`\n(surveyed 2023-11-14 22:13 UTC; all of it: {ROOT}/survey.json)`)
		local again, isError = call("survey_game", { refresh = true })
		expect(calls[1]).toEqual({ "survey" })
		expect(isError).toBe(false)
		expect(#again > 0).toBe(true)
	end)

	test("generate_survey_specs writes into the levels' generated folders, and a dry run writes nothing", function()
		local dry = call("generate_survey_specs", { dryRun = true })
		expect(dry).toMatch("^dry run, nothing written:\n")
		expect(fs.isDir(`{ROOT}/e2e/generated`)).toBe(false)
		expect(dry).toContain(`created {ROOT}/integration/generated/smoke/Smoke.integration.luau`)
		expect(dry).toContain(`created {ROOT}/e2e/generated/interface/Interface.e2e.luau`)
		expect(dry).never.toContain("Prompts.e2e.luau") -- no prompts
		local written = call("generate_survey_specs", {})
		expect(written).toMatch("^created ")
		expect(fs.isFile(`{ROOT}/e2e/generated/join/Join.e2e.luau`)).toBe(true)
		fs.writeFile(`{ROOT}/e2e/generated/join/Join.e2e.luau`, "-- mine\n")
		expect((call("generate_survey_specs", {}))).toContain(`skipped {ROOT}/e2e/generated/join/Join.e2e.luau: `)
	end)

	test("e2e_targets hands back the survey's locators, remotes and world calls, and tests on request", function()
		local surveyed = table.clone(SURVEY)
		surveyed.guis = { table.clone(SURVEY.guis[1]) }
		surveyed.guis[1].buttons = {
			{ name = "Shop", path = "Shop", text = "Shop", visible = true },
			{ name = "Close", path = "Shop.Window.Close", text = "Close", visible = false },
		}
		surveyed.prompts =
			{ { path = { "Workspace", "Door", "Prompt" }, action = "Open", object = "Door", hold = 0, distance = 10 } }
		surveyed.clickDetectors = { { path = { "Workspace", "Button", "ClickDetector" }, distance = 32 } } :: any
		surveyed.tools = { { "StarterPack", "Sword" } } :: any
		write(`{ROOT}/survey.json`, serde.encode("json", surveyed))
		local text = call("e2e_targets", {})
		expect(text).toMatch(
			'^locators, on session:client%(n%):\n Hud:\n  getByRole%("button", { name = "Shop", exact = true }%) %-%- Shop\n'
		)
		expect(text).toContain(" (hidden on join):\n")
		expect(text).toContain('remotes, on a client:\n  fireServer("ReplicatedStorage.Remotes.Buy", ...)\n')
		expect(text).toContain("-- Open Door: Workspace.Door.Prompt\n")
		expect(text).toContain("-- Button: Workspace.Button.ClickDetector")
		expect(text).toContain("tools: 1 (see survey_game)")
		expect((call("e2e_targets", { withTests = true }))).toContain(
			'\n\ntest("clicking Shop opens what it should", function(session)'
		)
		write(`{ROOT}/survey.json`, serde.encode("json", SURVEY))
		expect((call("e2e_targets", {}))).never.toContain("world")
		fs.removeFile(`{ROOT}/survey.json`)
		local why, isError = call("e2e_targets", {})
		expect(isError).toBe(true)
		expect(why).toMatch("call survey_game first")
	end)

	test("read_log reads a project file's last lines or its matches, never outside the project", function()
		write(`{ROOT}/mcp/run.log`, "one\r\n\27[31mtwo ERROR here\27[0m  \nthree\n")
		expect((call("read_log", { path = `{ROOT}/mcp/run.log`, grep = "error" }))).toBe(
			`{ROOT}/mcp/run.log: 1 of 4 lines contain "error"\n2| two ERROR here`
		)
		expect((call("read_log", { path = `{ROOT}/mcp/run.log`, tail = 2 }))).toBe(
			`{ROOT}/mcp/run.log: lines 3-4 of 4\n3| three\n4| `
		)
		write(`{ROOT}/mcp/run.log`, string.rep("hit\n", 103))
		expect((call("read_log", { path = `{ROOT}/mcp/run.log`, grep = "hit" }))).toMatch(
			"\n100| hit\n3 more: narrow grep$"
		)
		local why, isError = call("read_log", { path = "C:/Windows/win.ini" })
		expect(isError).toBe(true)
		expect(why).toMatch("outside the project")
	end)

	test(
		"run_tests takes a test name, headed Studio and a path inside the project, and clears the last results",
		function()
			local paths = require("../../../packages/cli/src/util/paths")
			call("run_tests", { test = "opens", headed = true, files = { paths.absolute("e2e/Shop.e2e.luau") } })
			call("run_tests", {})
			expect(calls[1]).toContain("--test=opens")
			expect(calls[1]).toContain("--headed")
			expect(calls[1]).toContain("e2e/Shop.e2e.luau")
			expect(fs.isFile(`{ROOT}/mcp/run_tests.json`)).toBe(true)
		end
	)

	test("a command that fails, or a file or run that is not there, is the tool's error", function()
		failing = true
		local text, isError = call("list_tests", { files = { "e2e" } })
		expect(isError).toBe(true)
		expect(text).toBe("playthrough list failed (exit code 2): playthrough: could not start")
		expect(calls[1]).toEqual({ "list", "e2e" })
		text = call("inspect_module", { module = "src/Shop.luau" })
		expect(text).toBe("inspect failed (exit code 2):\nplaythrough: could not start")
		text =
			call("generate_tests", { module = "src/Shop.luau", level = "integration", member = "total", dryRun = true })
		expect(text).toBe("generate failed (exit code 2):\nplaythrough: could not start")
		expect(calls[3]).toEqual({
			"generate",
			"src/Shop.luau",
			"--json",
			"--level",
			"integration",
			"--member",
			"total",
			"--dry-run",
		})
		text = call("survey_game", { refresh = true })
		expect(text).toBe(
			`the survey did not run (exit code 2):\nplaythrough: could not start\nFull output: {ROOT}/mcp/survey_game.log`
		)
		fs.removeFile(`{ROOT}/survey.json`)
		text = call("generate_survey_specs", {})
		expect(text).toBe("no survey yet: call survey_game first")
		fs.removeFile(`{ROOT}/data/end-to-end.json`)
		text = call("coverage_gaps", {})
		expect(text).toBe("no coverage in the last runs: call run_tests with coverage = true first")
		text = call("read_log", { path = `{ROOT}/none.log` })
		expect(text).toBe(`no file {ROOT}/none.log`)
	end)

	test("coverage_gaps puts uncalled functions first, then the most lines missed, then the name", function()
		local uncalled = {}
		for line = 1, 11 do
			table.insert(uncalled, { name = `f{line}`, line = line })
		end
		write(
			`{ROOT}/data/end-to-end.json`,
			serde.encode("json", {
				version = 1,
				kind = "end-to-end",
				startedAt = 1,
				seconds = 1,
				shards = 1,
				results = {},
				coverage = {
					lines = { ["src/A.luau"] = { 1, 2 }, ["src/C.luau"] = { 1, 2, 3 }, ["src/B.luau"] = { 1, 2, 3 } },
					functions = { ["src/A.luau"] = uncalled },
					branches = {
						["src/B.luau"] = { { line = 1, block = 1, arm = 0 }, { line = 1, block = 1, arm = 1 } },
					},
					hits = { ["src/B.luau"] = "1:1,-1:1", ["src/C.luau"] = "1:1" },
					sources = {},
					threshold = 0,
				},
			})
		)
		local lines = string.split((call("coverage_gaps", {})), "\n")
		expect(lines[2]).toBe(
			"src/A.luau 0% (0/2): never called f1:1, f2:2, f3:3, f4:4, f5:5, f6:6, f7:7, f8:8, f9:9, f10:10 and 1 more; lines never run 1-2"
		)
		expect(lines[3]).toBe("src/B.luau 33% (1/3): lines never run 2-3; one way only at 1")
		expect(lines[4]).toMatch("^src/C%.luau")
		expect((call("coverage_gaps", { limit = 1 }))).toContain(
			"\n2 more files (coverage_gaps with a file or a higher limit)"
		)
	end)

	test("flaky_tests lists equally unsteady tests by name, up to the limit", function()
		local function run(at: number, status: string): any
			return {
				at = at,
				seconds = 1,
				passed = 0,
				failed = 0,
				flaky = 0,
				skipped = 0,
				broken = 0,
				tests = {
					["e2e/Shop › b"] = { status = status, seconds = 1 },
					["e2e/Shop › a"] = { status = status, seconds = 1 },
				},
			}
		end
		write(
			`{ROOT}/data/history.json`,
			serde.encode("json", { ["end-to-end"] = { run(1, "passed"), run(2, "flaky") } })
		)
		expect((call("flaky_tests", { limit = 1 }))).toBe(
			"e2e/Shop › a (end-to-end): 1 passed, 1 flaky of 2, last flaky\n1 more (limit)"
		)
	end)
end)
