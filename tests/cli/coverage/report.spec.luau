--!strict
-- The coverage files beside the report: lcov and the rest, the change since the last run in
-- summary.md, and the old coverage site's pages cleared away while everything else stays.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local cobertura = require("../../../packages/cli/src/coverage/formats/cobertura")
local history = require("../../../packages/cli/src/report/history")
local istanbul = require("../../../packages/cli/src/coverage/formats/istanbul")
local report = require("../../../packages/cli/src/coverage/report")
local summary = require("../../../packages/cli/src/coverage/summary")
local test, expect = Playthrough.test, Playthrough.expect

local FOLDER = ".playthrough/work/test-coverage-report"

local function result(hits: { [number]: number }): summary.Summary
	return summary.build(
		{ ["src/shop/Buy.luau"] = { 1, 2, 3, 6 }, ["src/Top.luau"] = { 1 } },
		{ ["src/shop/Buy.luau"] = hits, ["src/Top.luau"] = { [1] = 1 } },
		{ ["src/shop/Buy.luau"] = { { name = "buy", line = 2 } } },
		{ ["src/shop/Buy.luau"] = { { line = 2, block = 1, arm = 1 }, { line = 2, block = 1, arm = 2 } } }
	)
end

local function settings(formats: { string }): any
	return {
		include = {},
		exclude = {},
		lines = 0,
		functions = 0,
		branches = 0,
		perFile = 0,
		expressions = true,
		formats = formats,
		folder = FOLDER,
		history = 30,
		watermarks = { 50, 80 },
	}
end

local function fresh()
	if fs.isDir(FOLDER) then
		fs.removeDir(FOLDER)
	end
	fs.writeDir(FOLDER)
end

return Playthrough.spec({}, function()
	test("files writes what formats asks for, with the change since the last run in summary.md", function()
		fresh()
		local before = history.coverage(result({ [1] = 1, [2] = 1 }))
		local folder = report.files(
			result({ [1] = 1, [2] = 1, [3] = 1, [6] = 1 }),
			settings({ "html", "lcov", "markdown" }),
			".",
			10,
			before
		)
		expect(folder).toBe(FOLDER)
		expect(fs.isFile(`{FOLDER}/lcov.info`)).toBe(true)
		expect(fs.isFile(`{FOLDER}/cobertura.xml`)).toBe(false)
		expect(fs.isFile(`{FOLDER}/index.html`)).toBe(false) -- html is the report's Coverage page now
		local markdown = fs.readFile(`{FOLDER}/summary.md`)
		expect(markdown).toContain("Since the last run")
		expect(markdown).toContain("| Lines | 60.0% | 100.0% | +40.0 pts |")
		expect(markdown).toContain("`src/shop/Buy.luau` | 50.0% → 100.0%")
		expect(report.files(result({}), settings({ "html" }), ".", 10, nil)).toBeNil()
		expect(report.changes(result({}), nil)).toBe("")
	end)

	test("files clears the old coverage site's pages and nothing else", function()
		fresh()
		local page = '<link rel="stylesheet" href="../../_playthrough/coverage.css">'
		fs.writeDir(`{FOLDER}/_playthrough`)
		fs.writeDir(`{FOLDER}/src/shop`)
		fs.writeDir(`{FOLDER}/notes`)
		for _, name in { "coverage.css", "coverage.js", "icon.png", "history.json" } do
			fs.writeFile(`{FOLDER}/_playthrough/{name}`, "")
		end
		fs.writeFile(
			`{FOLDER}/_playthrough/pages.json`,
			serde.encode(
				"json",
				{ "index.html", "files.html", "src/index.html", "src/shop/Buy.luau.html", "../../x.html" }
			)
		)
		for _, name in { "index.html", "files.html", "src/index.html", "src/shop/Buy.luau.html" } do
			fs.writeFile(`{FOLDER}/{name}`, page)
		end
		fs.writeFile(`{FOLDER}/lcov.info`, "TN:")
		fs.writeFile(`{FOLDER}/src/mine.html`, page) -- not on the list: kept
		fs.writeFile(`{FOLDER}/notes/index.html`, "<p>mine</p>")
		fs.writeFile(`{FOLDER}/_playthrough/other.txt`, "mine")
		report.files(result({ [1] = 1 }), settings({ "lcov" }), ".", 10, nil)
		for _, gone in { "index.html", "files.html", "src/index.html", "src/shop", "_playthrough/coverage.css" } do
			expect(fs.isFile(`{FOLDER}/{gone}`) or fs.isDir(`{FOLDER}/{gone}`)).toBe(false)
		end
		expect(fs.isFile(`{FOLDER}/lcov.info`)).toBe(true)
		expect(fs.isFile(`{FOLDER}/src/mine.html`)).toBe(true)
		expect(fs.isFile(`{FOLDER}/notes/index.html`)).toBe(true)
		expect(fs.isFile(`{FOLDER}/_playthrough/other.txt`)).toBe(true)
		-- A top page that is not the site's stays too.
		fs.writeFile(`{FOLDER}/index.html`, "<p>mine</p>")
		report.clean(FOLDER)
		expect(fs.isFile(`{FOLDER}/index.html`)).toBe(true)
		fs.removeDir(FOLDER)
	end)

	test("changes lists the files that moved, the most first, then new ones, at most 15", function()
		local lines, hits, before = {}, {}, { l = { 9999, 10000 }, f = { 0, 0 }, b = { 0, 0 }, files = {} }
		for index = 1, 17 do
			local file = string.format("src/F%02d.luau", index)
			lines[file] = { 1, 2 }
			hits[file] = { [1] = 1, [2] = 1 }
			before.files[file] = { if index <= 2 then 0 else 1, 2 }
		end
		before.files["src/F17.luau"] = nil
		local text = report.changes(summary.build(lines, hits), before :: any)
		expect(text).toContain("| Lines | 99.9% | 100.0% | +0.0 pts |") -- short of 100 never shows as 100
		expect(text).toContain(
			"| `src/F17.luau` | new, 100.0% |\n| `src/F01.luau` | 0.0% → 100.0% |\n| `src/F02.luau`"
		)
		expect(text).toContain("| … and 2 more | |")
	end)

	test("cobertura and istanbul carry the same totals", function()
		local built = result({ [1] = 2, [2] = 2, [6] = 2, [-2] = 1 })
		local xml = cobertura.write(built, 10)
		expect(xml).toContain('lines-covered="4" lines-valid="5"')
		expect(xml).toContain('<package name="src.shop"')
		expect(xml).toContain('<class name="Buy" filename="src/shop/Buy.luau"')
		expect(xml).toContain('<line number="2" hits="2" branch="true" condition-coverage="50% (1/2)"/>')
		expect(xml).toContain('<method name="buy"')
		local json = serde.decode("json", istanbul.write(built))
		expect(json.total.lines).toEqual({ total = 5, covered = 4, skipped = 0, pct = 80 })
		expect(json["src/Top.luau"].branches.pct).toBe(100)
	end)
end)
