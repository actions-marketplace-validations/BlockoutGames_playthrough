--!strict
-- playthrough test: every level a project has, in order, in one report.
local Playthrough = require("../../../packages/runtime/src")
local system = require("../system")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local machine = system.install("test")
local args = require("../../../packages/cli/src/util/args")
local place = require("../../../packages/cli/src/studio/place")
place.WORK = `{machine.root}/work`
local testCommand = require("../../../packages/cli/src/commands/test")

local function playthrough(config: string, ...: string): (number, string)
	machine.installStudio()
	local code = testCommand.run(args.parse({ "test", "--config", config, ... }))
	return code, machine.output()
end

local function failure(run: () -> any): string
	local ok, problem = pcall(run)
	expect(ok).toBe(false)
	return tostring(problem)
end

local UNIT = { ["tests/unit/Price.spec.luau"] = machine.spec() }
local BOTH = {
	["tests/unit/Price.spec.luau"] = machine.spec(),
	["tests/integration/Saves.spec.luau"] = machine.spec(),
}

return Playthrough.spec(function()
	describe("the levels a run takes", function()
		test("unit specs alone run in Lune and read as they always have", function()
			local code, out = playthrough(machine.project(nil, UNIT))
			expect(code).toBe(0)
			expect(out).never.toContain("Unit specs")
			expect(out).toContain("1 passed")
			expect(out).toContain(`Report: {machine.root}/report/index.html`)
		end)

		test("every level present runs in order, each announced, with a line for the whole", function()
			machine.studio.answer = system.passed
			local code, out = playthrough(machine.project(nil, BOTH))
			expect(code).toBe(0)
			local unitAt, integrationAt =
				string.find(out, "Unit specs", 1, true), string.find(out, "Integration specs", 1, true)
			expect(unitAt).toBeLessThan(integrationAt :: number)
			expect(out).toContain("Unit: passed · Integration: passed")
		end)

		test("no spec files at all, or none a named level matches, is an error", function()
			expect(failure(function()
				return playthrough(machine.project())
			end)).toContain("no spec files: unit and integration specs")
			expect(failure(function()
				return playthrough(machine.project(nil, UNIT), "--e2e")
			end)).toContain("no e2e spec files")
			-- A filter that leaves one level with nothing skips it; with nothing anywhere it is an error.
			machine.studio.answer = system.passed
			local code, out = playthrough(machine.project(nil, BOTH), "Saves")
			expect(code).toBe(0)
			expect(out).toContain("Integration specs")
			expect(failure(function()
				return playthrough(machine.project(nil, BOTH), "Nothing")
			end)).toContain(
				"no unit spec files (*.unit.luau, or *.spec.luau and *.test.luau in [unit] specs) match; no integration"
			)
		end)

		test("a selection that leaves a level nothing says why", function()
			local code, out = playthrough(machine.project(nil, BOTH), "--shard", "2/2")
			expect(code).toBe(0)
			expect(out).toContain("shard 2/2 has no spec files")
		end)
	end)

	describe("[coverage] combine", function()
		test("a run of every level checks the minimums on their coverage together", function()
			machine.studio.answer = system.passed
			machine.studio.coverage = { [`{machine.root}/src/Shop.luau`] = "1:1" }
			local code, out =
				playthrough(machine.project({ coverage = { enabled = true, combine = true, lines = 100 } }, BOTH))
			machine.studio.coverage = nil
			expect(out).toContain("all levels: ")
			expect(out).toContain("% of lines")
			expect(code).toBe(1)
			code, out = playthrough(
				machine.project({ coverage = { enabled = true, combine = true, lines = 100 } }, BOTH),
				"--unit"
			)
			expect(out).never.toContain("all levels: ")
		end)

		test("a unit spec that failed runs again with retries", function()
			local code, out = playthrough(machine.project({ unit = { retries = 1 } }, {
				["tests/unit/Flaky.spec.luau"] = machine.spec(
					'\tPlaythrough.test("second time", function()\n\t\t_G.tries = (_G.tries or 0) + 1\n\t\tPlaythrough.expect(_G.tries).toBe(2)\n\tend)\n'
				),
			}))
			expect(code).toBe(0)
			expect(out).toContain("failed; running it again (2 of 2)")
		end)
	end)

	describe("--watch", function()
		test("runs once, then again on each save, until stopped", function()
			local STOP = {}
			local scans = {
				{},
				{ `{machine.root}/src/Shop.luau` },
				{},
				{ `{machine.root}/tests/unit/Price.spec.luau` },
				{ `{machine.root}/tests/unit/Price.spec.luau`, `{machine.root}/src/Shop.luau` },
			}
			Playthrough.mock("packages/cli/src/studio/watch.luau", {
				new = function(roots: { string })
					expect(roots).toContain(`{machine.root}/src`)
					return {
						scan = function(): { string }
							if #scans == 0 then
								error(STOP)
							end
							return table.remove(scans, 1) :: { string }
						end,
					}
				end,
			})
			Playthrough.timers.useFake()
			local watching = require("../../../packages/cli/src/commands/test")
			machine.studio.answer = system.passed
			-- Unit specs only: fake timers move os.time ahead, past the integration session's log.
			local config = machine.project(nil, { ["tests/unit/Price.spec.luau"] = BOTH["tests/unit/Price.spec.luau"] })
			local ok, problem = pcall(watching.run, args.parse({ "test", "--config", config, "--watch" }))
			expect(ok).toBe(false)
			expect(problem).toBe(STOP)
			local out = machine.output()
			expect(out).toContain(`Watching {machine.root}/tests/unit, {machine.root}/tests/integration`)
			expect(out).toContain(`Changed: {machine.root}/src/Shop.luau\nNo spec file is touched by the change.`)
			expect(out).toContain(
				`Changed: {machine.root}/tests/unit/Price.spec.luau, {machine.root}/src/Shop.luau\n  ✓`
			)
			local _, runs = string.gsub(out, "1 passed", "")
			expect(runs).toBe(2)
		end)

		test("a run that fails to start prints why and keeps watching", function()
			Playthrough.mock("packages/cli/src/studio/watch.luau", {
				new = function()
					return {
						scan = function(): { string }
							error("stop", 0)
						end,
					}
				end,
			})
			Playthrough.timers.useFake()
			local watching = require("../../../packages/cli/src/commands/test")
			local ok = pcall(watching.run, args.parse({ "test", "--config", machine.project(), "--watch" }))
			expect(ok).toBe(false)
			expect(machine.output()).toContain("\n  no spec files: unit and integration specs")
		end)
	end)
end)
