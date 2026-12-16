--!strict
local process = require("@lune/process")

local Playthrough = require("../../../packages/runtime/src")
local junit = require("../../../packages/cli/src/output/junit")
local report = require("../../../packages/cli/src/output/terminal")
local test, expect = Playthrough.test, Playthrough.expect

local RESULTS: { report.FileResult } = {
	{
		file = "e2e/Shop.e2e.luau",
		seconds = 3,
		logs = {},
		tests = {
			{ name = "opens", status = "passed", seconds = 1, steps = {}, logs = {} },
			{
				name = 'buys <sword> & "axe"',
				status = "failed",
				seconds = 2,
				line = 14,
				steps = { { name = "open the shop", seconds = 0.5 }, { name = "buy", seconds = 1 } },
				error = "expected 1 to be 2",
				snapshot = '- TextButton "Buy"',
				logs = { { source = "server", level = "error", message = "Script error", at = 1 } },
			},
			{ name = "later", status = "skipped", seconds = 0, steps = {}, logs = {} },
		},
	},
	{ file = "e2e/Broken.e2e.luau", seconds = 0, tests = {}, logs = {}, error = "the spec failed to load" },
}

return Playthrough.spec(function()
	-- No colour codes while each test runs, so the text can be compared. Put back after, or the
	-- runner prints every later spec file without colour.
	local noColor = process.env.NO_COLOR
	test.beforeEach(function()
		process.env.NO_COLOR = "1"
	end)
	test.afterEach(function()
		process.env.NO_COLOR = noColor
	end)

	test("totals count each status and the files that did not run", function()
		expect(report.totals(RESULTS)).toEqual({ passed = 1, failed = 1, skipped = 1, broken = 1, flaky = 0 })
	end)

	test("the summary names each failure with its line, screen and errors", function()
		local text = report.summary(RESULTS, 5)
		expect(text).toContain("e2e/Shop.e2e.luau:14")
		expect(text).toContain("expected 1 to be 2")
		expect(text).toContain('- TextButton "Buy"')
		expect(text).toContain("Script error")
		expect(text).toContain("Steps: open the shop (0.5s) › buy (1.0s)")
		expect(text).toContain("the spec failed to load")
	end)

	test("JUnit XML escapes names and marks failures and skips", function()
		local xml = junit.write(RESULTS)
		expect(xml).toContain("buys &lt;sword&gt; &amp; &quot;axe&quot;")
		expect(xml).toContain("<failure")
		expect(xml).toContain("<skipped")
		expect(xml).never.toContain("<sword>")
		expect(xml).never.toContain("<properties>")
	end)

	test("JUnit XML names each file's level when it is known", function()
		local tagged = table.clone(RESULTS[1]) :: any
		tagged.kind = "integration"
		expect(junit.write({ tagged })).toContain('<property name="kind" value="integration"/>')
	end)

	test("serve: a header with the address and aligned settings, then a line for each change", function()
		expect(report.serveHeader("localhost:34873", {
			{ "specs", "tests/e2e" },
			{ "project", "default.project.json" },
			{ "watching", "tests/e2e, src" },
		})).toBe(table.concat({
			"",
			"  Playthrough serve · localhost:34873",
			"",
			"  specs     tests/e2e",
			"  project   default.project.json",
			"  watching  tests/e2e, src",
			"",
			"  Ctrl+C to stop",
		}, "\n"))
		expect(report.serveStatus("waiting")).toBe(
			"\n  ○ Waiting for the Studio plugin: open the Playthrough panel in Studio and press Connect"
		)
		expect(report.serveStatus("connected")).toBe("\n  ● Studio connected")
		expect(report.serveStatus("watching")).toBe("\n  ● Studio is watching: a save runs the specs again")
		expect(report.serveStatus("stopped")).toBe(
			"\n  ○ Studio stopped watching (watch mode off, or the plugin closed)"
		)
		expect(report.serveChanged({ "src/Shop.luau", "tests/e2e/Shop.spec.luau" })).toBe(
			"\n  ↻ changed src/Shop.luau, tests/e2e/Shop.spec.luau"
		)
		expect(report.serveRun()).toBe("\n  ▶ running in Studio")
	end)
end)
