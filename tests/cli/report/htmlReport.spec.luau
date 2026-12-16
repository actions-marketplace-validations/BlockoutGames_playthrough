--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local bundle = require("../../../packages/cli/src/report/bundle")
local common = require("../../../packages/cli/src/levels/common")
local config = require("../../../packages/cli/src/config/config")
local document = require("../../../packages/cli/src/report/document")
local history = require("../../../packages/cli/src/report/history")
local page = require("../../../packages/cli/src/report/page")
local site = require("../../../packages/cli/src/report/site")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local FOLDER = ".playthrough/work/test-report"

local function result(file: string, statuses: { string }, extra: any?): any
	local tests = {}
	for index, status in statuses do
		local flaky = status == "flaky"
		table.insert(tests, {
			name = `test {index}`,
			status = if flaky then "passed" else status,
			flaky = if flaky then true else nil,
			seconds = index,
			steps = {},
			logs = {},
		})
	end
	local out: any = { file = file, tests = tests, logs = {}, seconds = 10 }
	for key, value in extra or {} do
		out[key] = value
	end
	return out
end

-- A document as a shard of a run would write it, with coverage of one file.
local function shard(kind: string, results: { any }, hits: string?): document.Document
	return {
		version = document.VERSION,
		kind = kind,
		startedAt = 1000,
		seconds = 20,
		shards = 1,
		results = results,
		coverage = if hits
			then {
				lines = { ["src/A.luau"] = { 1, 2, 3 } },
				functions = { ["src/A.luau"] = { { name = "A.go", line = 1 } } },
				branches = { ["src/A.luau"] = { { line = 2, block = 1, arm = 1 } } },
				hits = { ["src/A.luau"] = hits },
				sources = { ["src/A.luau"] = "local A = {}\nfunction A.go() end\nreturn A\n" },
				threshold = 50,
			}
			else nil,
	}
end

return Playthrough.spec(function()
	describe("document", function()
		test("new keeps the coverage once, not in each file's result", function()
			local doc = document.new("unit", { result("a.spec.luau", { "passed" }, { coverage = { x = "1:1" } }) }, 3)
			expect(doc.results[1].coverage).toBeNil()
			expect(doc.coverage).toBeNil()
			expect(doc.kind).toBe("unit")
			expect(doc.shards).toBe(1)
		end)

		test("merge joins shards: results, the longest time and the coverage of both", function()
			local first = shard("end-to-end", { result("e2e/B.e2e.luau", { "passed" }) }, "1:1,2:1")
			first.seconds = 30
			local second = shard("end-to-end", { result("e2e/A.e2e.luau", { "failed" }) }, "1:2,-1:1")
			local merged = document.merge({ first, second })
			expect(#merged.results).toBe(2)
			expect(merged.results[1].file).toBe("e2e/A.e2e.luau")
			expect(merged.seconds).toBe(30)
			expect(merged.shards).toBe(2)
			local summary = document.summary(merged) :: any
			expect(summary.files[1].hits[1]).toBe(3)
			expect(summary.covered).toBe(2)
			expect(summary.functionsCovered).toBe(1)
		end)

		test("combine adds up the coverage of runs of different kinds", function()
			local combined = document.combine({ shard("unit", {}, "1:1"), shard("end-to-end", {}, "3:1") })
			expect(combined.kind).toBe("combined")
			expect((document.summary(combined) :: any).covered).toBe(2)
		end)

		test("the combined minimums count a line any level ran", function()
			local settings = config.defaults()
			settings.coverage.perFile = 100
			local folder = `{FOLDER}/combined`
			local missed =
				common.combined(settings, folder, { shard("unit", {}, "1:1"), shard("end-to-end", {}, "3:1") })
			expect(#missed).toBe(1)
			expect(missed[1]).toContain("src/A.luau")
			local all = { shard("unit", {}, "1:1,2:1"), shard("end-to-end", {}, "3:1") }
			expect(common.combined(settings, folder, all)).toEqual({})
			expect(fs.isFile(`{folder}/coverage/lcov.info`)).toBe(true)
		end)

		test("merge refuses runs of different kinds", function()
			expect(function()
				document.merge({ shard("unit", {}), shard("end-to-end", {}) })
			end).toThrow("cannot merge")
		end)

		test("check tells a report from other JSON", function()
			expect((document.check(shard("unit", {})))).toBe(true)
			local ok, reason = document.check({ results = {} })
			expect(ok).toBe(false)
			expect(reason).toContain("not a Playthrough report")
			local doc: any = shard("unit", {})
			doc.version = 99
			local _, why = document.check(doc)
			expect(why).toContain("version 99")
		end)
	end)

	describe("history", function()
		test("an entry counts each status, flaky apart from passed, and files that did not run", function()
			local entry = history.entry(5, 9, {
				result("a", { "passed", "flaky", "failed", "skipped" }),
				result("b", {}, { error = "timed out" }),
			})
			expect(entry).toMatchObject({
				at = 5,
				seconds = 9,
				passed = 1,
				flaky = 1,
				failed = 1,
				skipped = 1,
				broken = 1,
			})
			expect(entry.tests["a › test 2"]).toEqual({ status = "flaky", seconds = 2 })
		end)

		test("add keeps only the latest runs", function()
			local all: history.History = {}
			for index = 1, 5 do
				history.add(all, "unit", history.entry(index, 1, {}), 3)
			end
			expect(#all.unit).toBe(3)
			expect(all.unit[1].at).toBe(3)
		end)

		test(
			"a run with coverage keeps its totals and each file's lines, for the last [coverage] history runs",
			function()
				local all: history.History = {}
				local measured = document.summary(shard("unit", {}, "1:1,2:1"))
				for index = 1, 4 do
					history.add(all, "unit", history.entry(index, 1, {}, measured), 10, 2)
				end
				history.add(all, "unit", history.entry(5, 1, {}), 10, 2)
				expect(all.unit[4].coverage).toEqual({
					l = { 2, 3 },
					f = { 0, 1 },
					b = { 0, 1 },
					files = { ["src/A.luau"] = { 2, 3 } },
				})
				expect(all.unit[2].coverage).toBeNil()
				expect(all.unit[3].coverage).never.toBeNil()
				expect((history.lastCoverage(all.unit) :: history.Coverage).l).toEqual({ 2, 3 })
				expect(history.lastCoverage(nil)).toBeNil()
			end
		)

		test("read drops what is not a run", function()
			local mixed: { any } = { { at = 1, tests = {} }, { nonsense = true }, 4 }
			local all = history.read({ unit = mixed })
			expect(#all.unit).toBe(1)
			expect(history.read("not a table")).toEqual({})
		end)
	end)

	describe("page", function()
		test("text in the data cannot close the script tag", function()
			local doc = shard("unit", { result("a", { "failed" }) })
			doc.results[1].tests[1].name = "</script><script>alert(1)</script>"
			local html = page.html("Game", { unit = doc }, {})
			local _, closings = string.gsub(html, "</script>", "")
			expect(closings).toBe(3) -- the theme, the data and the app, nothing from the name
			expect(html).toContain("\\u003c/script>")
		end)

		test("it carries every kind, the history and the coverage totals", function()
			local html = page.html("Game", {
				unit = shard("unit", { result("a", { "passed" }) }, "1:1"),
				["end-to-end"] = shard("end-to-end", { result("b", { "passed" }) }),
			}, { unit = { history.entry(1, 2, {}) } })
			local json =
				string.match(html, '<script id="playthrough%-data" type="application/json">(.-)</script>') :: string
			local data = serde.decode("json", (string.gsub(json, "\\u003c", "<")))
			expect(data.project).toBe("Game")
			expect(data.runs.unit.coverage.percent).toBeCloseTo(33.33, 1)
			expect(data.runs.unit.coverage.files[1]).toMatchObject({
				file = "src/A.luau",
				covered = 1,
				total = 3,
				fc = 0,
				ft = 1,
			})
			expect(data.runs["end-to-end"].coverage).toBeNil()
			expect(#data.history.unit.runs).toBe(1)
			-- Each file's counts and source wait in a block of their own, read when the file opens.
			local block =
				string.match(html, '<script id="playthrough%-coverage" type="application/json">(.-)</script>') :: string
			local details = serde.decode("json", (string.gsub(block, "\\u003c", "<")))
			expect(details.unit["src/A.luau"].c).toEqual({ 1, 1, 2, 0, 3, 0 })
			expect(details.unit["src/A.luau"].b).toEqual({ { 2, 1, 0 } })
			expect(details.unit["src/A.luau"].s).toContain("function A.go()")
			expect(details["end-to-end"]).toBeNil()
		end)

		test("the page is the report app with the data before it, and stands alone", function()
			local html = page.html("Game", { unit = shard("unit", { result("a", { "failed", "flaky" }) }) }, {})
			expect(html).toContain(`<style>{bundle.css}</style>`)
			expect(html).toContain(`<script type="module">{bundle.js}</script>`)
			expect(html).toContain('<div id="app"></div>')
			expect(html).toContain('aria-live="polite"')
			-- The theme is set before the first draw; the app's script comes after the data it reads.
			local theme, data, app =
				string.find(html, page.THEME, 1, true),
				string.find(html, 'id="playthrough-data"', 1, true),
				string.find(html, '<script type="module">', 1, true)
			expect(theme and data and app and theme < data and data < app).toBe(true)
			-- Nothing is fetched: no stylesheet, script or font from anywhere else.
			expect(html).never.toContain('<script src="')
			expect(html).never.toContain('<link rel="stylesheet"')
			expect(html).never.toContain("@import url(")
		end)

		test("Coverage is always a page, empty until a run measures it, for every kind", function()
			local html = page.html("Game", { integration = shard("integration", { result("a", { "passed" }) }) }, {})
			local data =
				string.match(html, '<script id="playthrough%-data" type="application/json">(.-)</script>') :: string
			local model = serde.decode("json", (string.gsub(data, "\\u003c", "<")))
			expect(model.runs.integration.kind).toBe("integration")
			expect(model.runs.integration.coverage).toBeNil()
			-- The app says how to measure it, rather than leaving the page out.
			expect(bundle.js).toContain("No coverage measured for ")
			expect(bundle.js).toContain("[coverage] enabled = true")
		end)
	end)

	describe("site", function()
		test.beforeEach(function()
			if fs.isDir(FOLDER) then
				fs.removeDir(FOLDER)
			end
		end)
		test.afterAll(function()
			if fs.isDir(FOLDER) then
				fs.removeDir(FOLDER)
			end
		end)

		test("write keeps each kind's last run and adds to the history", function()
			site.write(FOLDER, shard("unit", { result("a", { "passed" }) }, "1:1"))
			site.write(FOLDER, shard("unit", { result("a", { "failed" }) }))
			local index = site.write(FOLDER, shard("end-to-end", { result("b", { "passed" }) }))
			expect(fs.isFile(index)).toBe(true)
			expect(site.runs(`{FOLDER}/nowhere`)).toEqual({})
			local runs = site.runs(FOLDER)
			expect(runs.unit.results[1].tests[1].status).toBe("failed")
			expect(runs["end-to-end"]).toBeDefined()
			local past = site.history(FOLDER)
			expect(#past.unit).toBe(2)
			expect(#past["end-to-end"]).toBe(1)
			expect((past.unit[1].coverage :: history.Coverage).l).toEqual({ 1, 3 })
			expect(past.unit[2].coverage).toBeNil()
		end)

		test("a run without coverage keeps showing the kind's last coverage, labelled with its run", function()
			local measured = shard("unit", { result("a", { "passed" }) }, "1:1")
			measured.startedAt = 500
			site.write(FOLDER, measured)
			local index = site.write(FOLDER, shard("unit", { result("a", { "failed" }) }))
			-- The run's own data stays as it ran: merge-reports and --last-failed read it.
			expect(site.runs(FOLDER).unit.coverage).toBeNil()
			local shown = site.shown(FOLDER)
			expect(shown.unit.coverage).toBeDefined()
			expect(shown.unit.coverageFrom).toBe(500)
			local html = fs.readFile(index)
			expect(html).toContain('"from":500')
			expect(html).toContain("this run didn't measure coverage")
			-- A kind that never measured any carries nothing.
			site.write(FOLDER, shard("integration", { result("b", { "passed" }) }))
			expect(site.shown(FOLDER).integration.coverage).toBeNil()
		end)

		test("find gathers the shards' reports and passes over other JSON", function()
			site.write(`{FOLDER}/shard-1`, shard("end-to-end", { result("a", { "passed" }) }))
			site.write(`{FOLDER}/shard-2`, shard("end-to-end", { result("b", { "passed" }) }))
			fs.writeFile(`{FOLDER}/results.json`, "[1, 2]")
			local found = site.find(FOLDER)
			expect(#found).toBe(2)
			expect(function()
				site.find(`{FOLDER}/results.json`)
			end).toThrow("cannot be merged")
			expect(function()
				site.find(`{FOLDER}/missing`)
			end).toThrow("does not exist")
		end)
	end)
end)
