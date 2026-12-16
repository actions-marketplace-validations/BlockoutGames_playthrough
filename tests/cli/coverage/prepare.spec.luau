--!strict
-- A run's coverage from start to end: the files instrumented before it (packages/cli/src/coverage/prepare.luau),
-- the report written after it (coverage/report.luau's write) and the report document that keeps them.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local process = require("@lune/process")
local document = require("../../../packages/cli/src/report/document")
local prepare = require("../../../packages/cli/src/coverage/prepare")
local report = require("../../../packages/cli/src/coverage/report")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "build/prepare-fixture"
local FILES: { [string]: string } = {
	["src/Shop.luau"] = "local Shop = {}\nfunction Shop.buy(n)\n\tif n > 0 then\n\t\treturn true\n\tend\n\treturn false\nend\nreturn Shop",
	["src/Broken.luau"] = "local = 1",
	["src/vendor/Lib.luau"] = "return 1",
	["src/Shop.spec.luau"] = "return nil",
	["src/notes.txt"] = "not code",
}
local SHOP = `{ROOT}/src/Shop.luau`

local function make(): prepare.Prepared
	if fs.isDir(ROOT) then
		fs.removeDir(ROOT)
	end
	for path, source in FILES do
		local file = `{ROOT}/{path}`
		fs.writeDir(string.match(file, "^(.*)/[^/]*$") :: string)
		fs.writeFile(file, source)
	end
	return prepare.files({ `{ROOT}/src` }, { "**/vendor/**" })
end

local function settings(changes: { [string]: any }?): any
	local made: { [string]: any } = {
		include = {},
		exclude = {},
		lines = 0,
		functions = 0,
		branches = 0,
		perFile = 0,
		formats = { "markdown" },
		folder = `{ROOT}/coverage`,
		history = 30,
		watermarks = { 50, 80 },
	}
	for key, value in (changes or {}) :: { [string]: any } do
		made[key] = value
	end
	return made
end

return Playthrough.spec(function()
	test("instruments the measured Luau files, less the excluded and those it cannot read", function()
		local prepared = make()
		local files = {}
		for file in prepared do
			table.insert(files, file)
		end
		expect(files).toEqual({ SHOP })
		expect(prepare.lines(prepared)[SHOP]).toEqual({ 1, 2, 3, 4, 6, 8 })
		expect(prepare.functions(prepared)[SHOP][1].name).toBe("Shop.buy")
		expect(#prepare.branches(prepared)[SHOP]).toBe(2)
	end)

	test(
		"write says whether the minimums were met, leaving them to merge-reports for shards and combined runs",
		function()
			local prepared = make()
			local hits = { [SHOP] = { [1] = 1, [2] = 1, [8] = 1 } }
			expect(report.write(prepared, hits, settings(), `{ROOT}/report`, "unit")).toBe(true)
			expect(fs.readFile(`{ROOT}/coverage/summary.md`)).toContain("50.0%")
			expect(report.write(prepared, hits, settings({ lines = 80 }), `{ROOT}/report`, "unit")).toBe(false)
			expect(report.write(prepared, hits, settings({ lines = 80 }), `{ROOT}/report`, "unit", true)).toBe(true)
			expect(report.write(prepared, hits, settings({ lines = 80, combine = true }), `{ROOT}/report`, "unit")).toBe(
				true
			)
			expect(report.write(prepared, hits, settings({ formats = {} }), `{ROOT}/report`, "unit")).toBe(true)
		end
	)

	test("the run's document keeps each prepared file's lines, hits, source and settings", function()
		local prepared = make()
		local doc = document.new("unit", {}, 1, prepared, { [SHOP] = { [1] = 1 } }, settings({ lines = 70 }) :: any)
		local coverage = doc.coverage :: document.Coverage
		expect(coverage.lines[SHOP]).toEqual({ 1, 2, 3, 4, 6, 8 })
		expect(coverage.sources[SHOP]).toBe(FILES["src/Shop.luau"])
		expect(coverage.threshold).toBe(70)
		expect(coverage.html).toBe(false)
		fs.removeFile(SHOP) -- gone by the time the report is written: an empty source
		expect((document.new("unit", {}, 1, prepared) :: any).coverage.sources[SHOP]).toBe("")
	end)

	test("files adds the summary to GitHub's job summary inside GitHub Actions", function()
		local prepared = make()
		local saved = { process.env.GITHUB_ACTIONS, process.env.GITHUB_STEP_SUMMARY }
		process.env.GITHUB_ACTIONS = "true"
		process.env.GITHUB_STEP_SUMMARY = `{ROOT}/job.md`
		local ok, problem = pcall(report.write, prepared, {}, settings({ formats = {} }), `{ROOT}/report`, "unit")
		process.env.GITHUB_ACTIONS = saved[1]
		process.env.GITHUB_STEP_SUMMARY = saved[2]
		assert(ok, problem)
		expect(fs.readFile(`{ROOT}/job.md`)).toContain("0.0%")
	end)
end)
