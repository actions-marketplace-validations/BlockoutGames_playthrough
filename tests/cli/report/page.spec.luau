--!strict
-- The HTML report's data: the compact history, the failure snippets, the attempts and the model
-- the page script reads. One test writes a report of a made-up end-to-end run with every kind of
-- failure to .playthrough/work/report-fixture/index.html, to look at in a browser.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local attempts = require("../../../packages/cli/src/report/attempts")
local document = require("../../../packages/cli/src/report/document")
local history = require("../../../packages/cli/src/report/history")
local page = require("../../../packages/cli/src/report/page")
local source = require("../../../packages/cli/src/report/source")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local FIXTURE = ".playthrough/work/report-fixture"

local function make(name: string, status: string, seconds: number, extra: any?): any
	local out: any = { name = name, status = status, seconds = seconds, steps = {}, logs = {} }
	for key, value in extra or {} do
		out[key] = value
	end
	return out
end

local function modelOf(html: string): any
	local json = string.match(html, '<script id="playthrough%-data" type="application/json">(.-)</script>') :: string
	return serde.decode("json", (string.gsub(json, "\\u003c", "<")))
end

-- A made-up end-to-end run: real spec files (so the failing lines have source), generated ones
-- for volume, every matcher message the page reads, retries, a trace, steps and logs.
local function fixtureRun(variant: number): { any }
	local shopFailure = 'expect(getByText("Coins")).toHaveText("Coins: 90"): got "Coins: 100" after 5s'
	local results: { any } = {
		{
			file = "fixtures/demo/e2e/Shop.e2e.luau",
			seconds = 21.4,
			logs = {},
			attempts = 2,
			tests = {
				make("the shop › opens and closes", "passed", 3.2, {
					steps = { { name = "open the shop", seconds = 1.1 }, { name = "close it", seconds = 0.8 } },
				}),
				make("the shop › an item below the fold is scrolled to and bought", "failed", 7.9, {
					line = 23,
					error = shopFailure,
					snapshot = 'ScreenGui "Shop"\n  Frame "List"\n    TextButton "Buy sword" (visible)\n    TextLabel "Coins: 100"',
					steps = {
						{ name = "open the shop", seconds = 1.2 },
						{ name = "scroll to the sword", seconds = 0.9 },
						{ name = "buy it", seconds = 5.1 },
					},
					logs = {
						{
							source = "server",
							level = "error",
							message = "ServerScriptService.Shop:41: attempt to perform arithmetic on nil",
							at = 2.4,
						},
						{
							source = "client 1",
							level = "warning",
							message = "Infinite yield possible on 'Coins'",
							at = 3.1,
						},
						{ source = "client 1", level = "error", message = "[Roblox] CoreGui failed to load", at = 0.2 },
					},
					trace = {
						{
							client = 1,
							command = "click",
							detail = 'getByText("Shop").click()',
							at = 0.4,
							seconds = 0.3,
							ok = true,
							screen = 'TextButton "Shop"',
						},
						{
							client = 1,
							command = "scroll",
							detail = 'getByText("Buy sword").scrollIntoView()',
							at = 1.6,
							seconds = 0.9,
							ok = true,
							screen = 'Frame "List" (scrolled 240px)',
						},
						{
							client = 1,
							command = "expect",
							detail = 'expect(getByText("Coins")).toHaveText("Coins: 90")',
							at = 2.8,
							seconds = 5,
							ok = false,
							error = shopFailure,
							screen = 'TextLabel "Coins: 100"',
						},
					},
				}),
				make("the shop › a locked button cannot be clicked", "passed", 2.1, {
					flaky = true,
					earlier = {
						{
							status = "failed",
							seconds = 5.3,
							error = 'expect(getByText("Buy shield")).toBeDisabled(): got enabled after 5s',
						},
					},
				}),
				make("typing a name and pressing Enter greets the player", "passed", 4.4),
			},
		},
		{
			file = "fixtures/demo/e2e/Saves.e2e.luau",
			seconds = 6.2,
			logs = {},
			tests = {
				make("each player starts from the save the spec gave them", "failed", 2.9, {
					line = 16,
					error = "not equal: .coins: got 10, expected 25",
				}),
				make("what the game saved is read back from the session", "passed", 3.1),
			},
		},
		{
			file = "fixtures/demo/e2e/World.e2e.luau",
			seconds = 14.8,
			logs = {},
			tests = {
				make("a prompt out of reach is refused, then opened after walking to it", "passed", 4.2),
				make("clicking a part in the world clicks its ClickDetector", "passed", 2.2),
				make("a part behind another cannot be clicked", "skipped", 0),
				make("a place the character cannot reach in time fails with how far it got", "failed", 8.1, {
					line = 45,
					error = "fixtures/demo/e2e/World.e2e.luau:45: attempt to index nil with 'Position'\nstack traceback:\nfixtures/demo/e2e/World.e2e.luau:45 function walk\nfixtures/demo/e2e/Shop.e2e.luau:12\nReplicatedStorage.Playthrough.Runtime.Session:120 function call",
				}),
			},
		},
		{
			file = "fixtures/demo/e2e/Network.e2e.luau",
			seconds = 300,
			logs = {},
			tests = {},
			error = "Studio did not start the test session within 300s",
		},
	}
	for index = 1, 6 do
		local tests = {}
		for number = 1, 8 do
			local status, extra = "passed", nil
			if index == 2 and number == 3 and variant % 2 == 1 then
				status = "failed"
				extra = { error = `expected {variant} to be {variant + 1}` }
			elseif index >= 3 and number == 5 then
				status = "failed"
				extra =
					{ error = `expected the mock to have been called {index} times, it was called {index + 2} times` }
			elseif index == 6 and number == 8 then
				status = "failed"
				extra = {
					error = 'snapshot "inventory › lists items 1" does not match (- snapshot, + received):\n  Sword\n- Shield\n+ Bow\n  Potion\nRun with --update-snapshots to accept the new value.',
				}
			end
			table.insert(
				tests,
				make(
					`inventory › case {number}`,
					status,
					0.2 + ((number * 37 + index * 11 + variant * 7) % 23) / 10,
					extra
				)
			)
		end
		table.insert(
			results,
			{ file = `e2e/inventory/Case{index}.e2e.luau`, seconds = 9 + index, logs = {}, tests = tests }
		)
	end
	return results
end

-- The kept runs before the fixture's: the shop test fails in the last three, a save test that
-- now fails used to pass, and a test that is gone now was there.
local function fixtureHistory(): history.History
	local runs = {}
	for variant = 1, 14 do
		local results = fixtureRun(variant)
		local shop = results[1].tests[2]
		shop.status = if variant >= 12 then "failed" else "passed"
		results[2].tests[1].status = "passed"
		results[1].tests[3].flaky = if variant % 4 == 0 then true else nil
		results[3].tests[4].status = if variant % 3 == 0 then "passed" else "failed"
		table.insert(results[2].tests, make("a removed test", "passed", 1))
		results[4].error = nil
		results[4].tests = { make("the network test", if variant == 14 then "failed" else "passed", 12) }
		table.insert(runs, history.entry(1765500000 + variant * 3600, 90 + variant * 3, results))
	end
	return { ["end-to-end"] = runs }
end

return Playthrough.spec(function()
	describe("compact history", function()
		test("each run keeps a letter and a time per test, in one list of ids", function()
			local compact = page.compact({
				history.entry(1, 2, {
					{
						file = "a",
						logs = {},
						seconds = 1,
						tests = { make("x", "passed", 0.25), make("y", "failed", 1) },
					},
				}),
				history.entry(2, 3, {
					{
						file = "a",
						logs = {},
						seconds = 1,
						tests = { make("y", "passed", 0.5, { flaky = true }), make("z", "skipped", 0) },
					},
				}),
			})
			expect(compact.ids).toEqual({ "a › x", "a › y", "a › z" })
			expect(compact.runs[1].s).toBe("pf.")
			expect(compact.runs[2].s).toBe(".ks")
			expect(compact.runs[1].d).toEqual({ 250, 1000, 0 })
			expect(compact.runs[2].passed).toBe(0)
			expect(compact.runs[2].flaky).toBe(1)
		end)
	end)

	describe("source", function()
		test("a snippet is the lines around the failing one, cut where the file ends", function()
			local lines = { "1", "2", "3", "4", "5", "6" }
			expect(source.snippet(lines, 2)).toEqual({ start = 1, lines = { "1", "2", "3", "4", "5", "6" } })
			expect((source.snippet(lines, 6) :: any).start).toBe(2)
			expect(source.snippet(lines, 9)).toBeNil()
		end)

		test("frames are the project files a stack names, once each", function()
			local frames = source.frames("a/b.luau:3: boom\na/b.luau:3 function f\nc\\d.lua:9\nGame.Script:4")
			expect(frames).toEqual({ "a/b.luau:3", "c/d.lua:9" })
		end)

		test("collect reads the failing line of each failed test, and only files in the project", function()
			local snippets = source.collect({
				{
					file = "fixtures/demo/e2e/Shop.e2e.luau",
					logs = {},
					seconds = 1,
					tests = {
						make("a", "failed", 1, { line = 10, error = "../secret.luau:1: no\n/etc/x.luau:2" }),
						make("c", "failed", 1, {
							error = "a.luau:1: x\nb.luau:1\nc.luau:1\nfixtures/demo/e2e/Shop.e2e.luau:20",
						}),
						make("b", "passed", 1, { line = 12 }),
					},
				},
			})
			local snippet = snippets["fixtures/demo/e2e/Shop.e2e.luau:10"]
			expect(snippet).toBeDefined()
			expect(snippet.start).toBe(6)
			expect(snippet.lines[5]).toContain("opens and closes")
			expect(snippets["fixtures/demo/e2e/Shop.e2e.luau:12"]).toBeNil()
			expect(snippets["../secret.luau:1"]).toBeNil()
			expect(snippets["/etc/x.luau:2"]).toBeNil()
			expect(snippets["fixtures/demo/e2e/Shop.e2e.luau:20"]).toBeNil() -- past the first three frames
		end)
	end)

	test("each test keeps what its earlier attempts did", function()
		local function file(statuses: { [string]: string }, broken: boolean?): any
			local tests = {}
			for name, status in statuses do
				table.insert(tests, make(name, status, 1, { error = if status == "failed" then "boom" else nil }))
			end
			table.sort(tests, function(a, b)
				return a.name < b.name
			end)
			return { file = "f", logs = {}, seconds = 1, tests = tests, error = if broken then "timed out" else nil }
		end
		local combined: any = attempts.combine({ file({}, true), file({ a = "failed" }), file({ a = "passed" }) })
		expect(combined.tests[1].earlier).toEqual({
			{ status = "missing", seconds = 0, error = "timed out" },
			{ status = "failed", seconds = 1, error = "boom" },
		})
	end)

	test("the model carries the snippets, the environment, the coverage and the history", function()
		local doc = document.new("end-to-end", fixtureRun(15), 120)
		doc.coverage = {
			lines = { ["src/A.luau"] = { 1, 2 } },
			functions = { ["src/A.luau"] = {} },
			branches = { ["src/A.luau"] = {} },
			hits = { ["src/A.luau"] = "1:1" },
			sources = { ["src/A.luau"] = "local A = {}\nreturn A\n" },
			threshold = 0,
		}
		local model = page.model("Game", { ["end-to-end"] = doc }, fixtureHistory(), { traceFile = "trace.html" })
		local run = model.runs["end-to-end"]
		expect(run.coverage.percent).toBe(50)
		-- A document from before the settings were kept lists its files, coloured at 50 and 80.
		expect(run.coverage.files[1]).toMatchObject({
			file = "src/A.luau",
			covered = 1,
			total = 2,
			unrun = 1,
			ranges = "2",
		})
		expect(run.coverage.watermarks).toEqual({ 50, 80 })
		expect(run.coverage.files[1].source).toBeNil() -- the source waits in its own block
		local coverage = doc.coverage :: document.Coverage
		coverage.html = false
		local totalsOnly = page.model("Game", { ["end-to-end"] = doc }, {}).runs["end-to-end"].coverage
		expect(#totalsOnly.files).toBe(0)
		expect(totalsOnly.html).toBe(false)
		expect(run.snippets["fixtures/demo/e2e/World.e2e.luau:45"]).toBeDefined()
		expect(run.environment.os).toBeDefined()
		expect(model.traceFile).toBe("trace.html")
		expect(#model.history["end-to-end"].runs).toBe(14)
		expect(model.history["end-to-end"].ids).toContain("fixtures/demo/e2e/Saves.e2e.luau › a removed test")
	end)

	test("merge keeps every shard's snippets", function()
		local first = document.new("end-to-end", { fixtureRun(1)[2] }, 1)
		local second = document.new("end-to-end", { fixtureRun(1)[3] }, 1)
		local merged = document.merge({ first, second })
		expect((merged.snippets :: any)["fixtures/demo/e2e/Saves.e2e.luau:16"]).toBeDefined()
		expect((merged.snippets :: any)["fixtures/demo/e2e/World.e2e.luau:45"]).toBeDefined()
	end)

	test("the fixture report is written, with its data escaped and its parts in place", function()
		local doc = document.new("end-to-end", fixtureRun(15), 412.6)
		doc.startedAt = 1765500000 + 15 * 3600
		local env = doc.environment :: any
		env.workers, env.retries, env.placeBuild = 2, 1, 3.4
		-- Each Studio session's phases; the one that never started stops after its wait.
		for index, result in doc.results do
			result.timings = if result.error
				then { launch = 9.5, wait = 290.5 }
				else {
					launch = 6 + index % 3,
					wait = 1.5,
					start = 2 + index % 2,
					join = 3.2,
					tests = result.seconds,
					teardown = 1.1,
				}
		end
		local unit = document.new("unit", {
			{
				file = "tests/Inventory.spec.luau",
				logs = {},
				seconds = 0.4,
				tests = { make("adds an item", "passed", 0.01), make("<b>removes</b> an item", "passed", 0.02) },
			},
		}, 0.5)
		local integration = document.new("integration", {
			{
				file = "tests/Economy.spec.luau",
				logs = {},
				seconds = 2.1,
				timings = { launch = 7.2, wait = 1.5, start = 2.4, join = 0, tests = 2.1, teardown = 1 },
				tests = {
					make("a purchase saves the coins", "passed", 0.8),
					make("a refund reaches every server", "failed", 1.2, {
						line = 12,
						error = "expected 40 to be 50",
					}),
				},
			},
		}, 2.4)
		local integrationEnv = integration.environment :: any
		integrationEnv.placeBuild = 2.2
		local html = page.html(
			"Demo game",
			{ ["end-to-end"] = doc, unit = unit, integration = integration },
			fixtureHistory(),
			{ traceFile = "trace.html" }
		)
		expect(html).never.toContain("<b>removes")
		expect(html).toContain('aria-live="polite"')
		local model = modelOf(html)
		expect(model.runs.unit.results[1].tests[2].name).toBe("<b>removes</b> an item")
		expect(model.history.unit.ids).toEqual({})
		expect(model.runs.integration.results[1].tests[2].status).toBe("failed")
		-- the Performance page's phases and the Environment's place build
		expect(model.runs["end-to-end"].results[1].timings.launch).toBe(7)
		expect(model.runs["end-to-end"].environment.placeBuild).toBe(3.4)
		if not fs.isDir(FIXTURE) then
			fs.writeDir(FIXTURE)
		end
		fs.writeFile(`{FIXTURE}/index.html`, html)
	end)
end)
