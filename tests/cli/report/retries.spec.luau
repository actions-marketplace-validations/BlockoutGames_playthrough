--!strict
local process = require("@lune/process")

local Playthrough = require("../../../packages/runtime/src")
local Protocol = require("../../../packages/runtime/src/Shared/Protocol")
local attempts = require("../../../packages/cli/src/report/attempts")
local discover = require("../../../packages/cli/src/specs/discover")
local github = require("../../../packages/cli/src/output/github")
local terminal = require("../../../packages/cli/src/output/terminal")
local test, expect = Playthrough.test, Playthrough.expect

local function result(statuses: { [string]: Protocol.TestStatus }, broken: boolean?): Protocol.FileResult
	local tests: { Protocol.TestResult } = {}
	for name, status in statuses do
		table.insert(tests, { name = name, status = status :: Protocol.TestStatus, seconds = 0, steps = {}, logs = {} })
	end
	table.sort(tests, function(a, b)
		return a.name < b.name
	end)
	return {
		file = "e2e/Shop.e2e.luau",
		tests = if broken then {} else tests,
		error = if broken then "Studio exited" else nil,
		logs = {},
		seconds = 1,
	}
end

local function files(count: number): { discover.SpecFile }
	local list = {}
	for index = 1, count do
		table.insert(list, { file = `e2e/{index}.e2e.luau`, path = {} })
	end
	return list
end

local function names(list: { discover.SpecFile }): string
	local out = {}
	for _, spec in list do
		table.insert(out, string.match(spec.file, "(%d+)%.e2e") :: string)
	end
	return table.concat(out, ",")
end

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

	test("a file with a failed test or no result runs again; a passing one does not", function()
		expect(attempts.failed(result({ a = "passed", b = "failed" }))).toBe(true)
		expect(attempts.failed(result({}, true))).toBe(true)
		expect(attempts.failed(result({ a = "passed", b = "skipped" }))).toBe(false)
	end)

	test("a test that failed and then passed is flaky; the rest are as they were last", function()
		local combined = attempts.combine({
			result({ a = "failed", b = "passed", c = "failed" }),
			result({ a = "passed", b = "passed", c = "failed" }),
		})
		expect(combined.attempts).toBe(2)
		expect(combined.tests[1].flaky).toBe(true)
		expect(combined.tests[2].flaky).toBe(nil)
		expect(combined.tests[3].status).toBe("failed")
		expect(combined.tests[3].flaky).toBe(nil)
	end)

	test("after a file that did not run, every test that passes is flaky", function()
		local combined = attempts.combine({ result({}, true), result({ a = "passed", b = "skipped" }) })
		expect(combined.tests[1].flaky).toBe(true)
		expect(combined.tests[2].flaky).toBe(nil)
	end)

	test("a flaky test is counted, marked, and a warning on GitHub; the run still passes", function()
		local combined = attempts.combine({ result({ a = "failed" }), result({ a = "passed" }) })
		local totals = terminal.totals({ combined })
		expect(totals.passed).toBe(1)
		expect(totals.flaky).toBe(1)
		expect(totals.failed).toBe(0)
		expect(terminal.fileLine(combined)).toContain("a (0.0s) flaky")
		expect(terminal.summary({ combined }, 1)).toContain("1 passed, 1 flaky")
		local lines = github.annotations({ combined })
		expect(lines).toHaveLength(1)
		expect(lines[1]).toContain("::warning file=e2e/Shop.e2e.luau,title=Flaky%3A a::")
		expect(github.summary({ combined }, 1, "end-to-end")).toContain("**1** passed (1 flaky)")
	end)

	test("an earlier attempt's long error is cut short", function()
		local long = string.rep("x", attempts.ERROR_LENGTH + 10)
		local first = result({ a = "failed" })
		first.tests[1].error = long
		local combined: any = attempts.combine({ first, result({ a = "passed" }) })
		expect(combined.tests[1].earlier[1].error).toBe(string.sub(long, 1, attempts.ERROR_LENGTH) .. "…")
	end)

	test("one attempt is returned as it is", function()
		local only = result({ a = "passed" })
		expect(attempts.combine({ only })).toBe(only)
		expect(only.attempts).toBe(nil)
	end)

	test("shards take every nth file, together exactly once", function()
		local list = files(7)
		expect(names(discover.shard(list, "1/3"))).toBe("1,4,7")
		expect(names(discover.shard(list, "2/3"))).toBe("2,5")
		expect(names(discover.shard(list, "3/3"))).toBe("3,6")
		expect(#discover.shard(files(1), "2/2")).toBe(0)
		expect(names(discover.shard(list, "1/1"))).toBe("1,2,3,4,5,6,7")
	end)

	test("a shard that is not i/n with i from 1 to n is refused", function()
		for _, bad in { "0/2", "3/2", "2", "a/b", "1/0", "-1/2" } do
			expect(function()
				discover.shard(files(3), bad)
			end).toThrow("--shard takes i/n")
		end
	end)
end)
