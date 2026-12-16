--!strict
-- What a run ends with (packages/cli/src/output/outputs.luau): the report files of every level
-- so far, GitHub's job summary inside GitHub Actions, and the exit code.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local args = require("../../../packages/cli/src/util/args")
local config = require("../../../packages/cli/src/config/config")
local outputs = require("../../../packages/cli/src/output/outputs")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "build/outputs-fixture"

local function passing(file: string): any
	return {
		file = file,
		seconds = 0,
		logs = {},
		tests = { { name = "works", status = "passed", seconds = 0, steps = {}, logs = {} } },
	}
end

-- Runs `body` as inside GitHub Actions, its job summary in `summary`, then restores the environment.
local function inActions(summary: string, body: () -> ())
	local saved = { process.env.GITHUB_ACTIONS, process.env.GITHUB_STEP_SUMMARY }
	process.env.GITHUB_ACTIONS = "true"
	process.env.GITHUB_STEP_SUMMARY = summary
	local ok, problem = pcall(body :: any)
	process.env.GITHUB_ACTIONS = saved[1]
	process.env.GITHUB_STEP_SUMMARY = saved[2]
	assert(ok, problem)
end

return Playthrough.spec(function()
	test(
		"finish writes every level's results to JUnit and JSON, summarises in Actions, exits 1 on a failure",
		function()
			if fs.isDir(ROOT) then
				fs.removeDir(ROOT)
			end
			fs.writeDir(ROOT)
			local settings = config.defaults()
			settings.report.junit = `{ROOT}/junit.xml`
			-- Annotations print workflow commands, which would mark this repository's own CI run.
			settings.ci.annotations = false
			outputs.configure(settings)
			local summary = `{ROOT}/summary.md`
			local codes = {}
			inActions(summary, function()
				table.insert(
					codes,
					outputs.finish({ passing("b.spec.luau"), passing("a.spec.luau") }, args.parse({}), 1, "unit")
				)
				local broken = { file = "c.spec.luau", seconds = 0, logs = {}, tests = {}, error = "did not load" }
				local parsed = args.parse({ "--json", `{ROOT}/results.json` })
				table.insert(codes, outputs.finish({ broken :: any }, parsed, 1, "integration"))
			end)
			expect(codes).toEqual({ 0, 1 })
			local written = serde.decode("json", fs.readFile(`{ROOT}/results.json`))
			local files = {}
			for _, result in written do
				table.insert(files, `{result.kind} {result.file}`)
			end
			expect(files).toEqual({ "unit a.spec.luau", "unit b.spec.luau", "integration c.spec.luau" })
			expect(fs.readFile(`{ROOT}/junit.xml`)).toMatch("c%.spec%.luau")
			local markdown = fs.readFile(summary)
			expect(markdown).toMatch("unit")
			expect(markdown).toMatch("integration")
		end
	)
end)
