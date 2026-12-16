--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Runner = require("../../../../packages/runtime/src/Shared/Spec/Runner")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local task = require("@lune/task")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local scheduler: Runner.Scheduler = {
	spawn = function(fn)
		return task.spawn(fn)
	end,
	cancel = function(thread)
		task.cancel(thread)
	end,
	step = function()
		task.wait()
	end,
	clock = os.clock,
}

-- Collects a body with its own Spec and runs it, returning the results by test name.
type RunOptions = { grep: string?, grepInvert: string?, timeout: number?, names: { string }? }

local function run(body: () -> (), options: RunOptions?): { [string]: any }
	local collected = Spec.collect(Spec.define(body))
	local results = Runner.run(collected, {
		scheduler = scheduler,
		context = "context",
		grep = options and options.grep,
		grepInvert = options and options.grepInvert,
		names = options and options.names,
		timeout = options and options.timeout,
	})
	local byName = {}
	for _, result in results do
		byName[result.name] = result
	end
	return byName
end

return Playthrough.spec(function()
	describe("hooks", function()
		test("run outer to inner before, inner to outer after, once per block", function()
			local calls = {}
			local function log(text: string)
				return function()
					table.insert(calls, text)
				end
			end
			run(function()
				Spec.test.beforeAll(log("root beforeAll"))
				Spec.test.afterAll(log("root afterAll"))
				Spec.test.beforeEach(log("root beforeEach"))
				Spec.test.afterEach(log("root afterEach"))
				Spec.test.describe("block", function()
					Spec.test.beforeAll(log("block beforeAll"))
					Spec.test.afterAll(log("block afterAll"))
					Spec.test.beforeEach(log("block beforeEach"))
					Spec.test.afterEach(log("block afterEach"))
					Spec.test("one", log("one"))
					Spec.test("two", log("two"))
				end)
				Spec.test("three", log("three"))
			end)
			expect(calls).toEqual({
				"root beforeAll",
				"block beforeAll",
				"root beforeEach",
				"block beforeEach",
				"one",
				"block afterEach",
				"root afterEach",
				"root beforeEach",
				"block beforeEach",
				"two",
				"block afterEach",
				"root afterEach",
				"block afterAll",
				"root beforeEach",
				"three",
				"root afterEach",
				"root afterAll",
			})
		end)

		test("a failing beforeAll fails its block's tests and runs nothing else in it", function()
			local ran = false
			local results = run(function()
				Spec.test.describe("broken", function()
					Spec.test.beforeAll(function()
						error("no database")
					end)
					Spec.test("inside", function()
						ran = true
					end)
				end)
				Spec.test("outside", function() end)
			end)
			expect(ran).toBe(false)
			expect(results["broken › inside"].status).toBe("failed")
			expect(results["broken › inside"].error).toContain("beforeAll failed: ")
			expect(results["broken › inside"].error).toContain("no database")
			expect(results["outside"].status).toBe("passed")
		end)

		test("a block with no selected test runs none of its hooks", function()
			local ran = false
			run(function()
				Spec.test.describe("skipped", function()
					Spec.test.beforeAll(function()
						ran = true
					end)
					Spec.test.skip("nothing", function() end)
				end)
			end)
			expect(ran).toBe(false)
		end)

		test("an afterEach failure fails a test that passed", function()
			local results = run(function()
				Spec.test.afterEach(function()
					error("cleanup broke")
				end)
				Spec.test("passes", function() end)
			end)
			expect(results["passes"].status).toBe("failed")
			expect(results["passes"].error).toContain("cleanup broke")
		end)
	end)

	describe("selection", function()
		test("only in a block or a test keeps just those; skip in a block skips it all", function()
			local results = run(function()
				Spec.test("plain", function() end)
				Spec.test.describe.only("focused", function()
					Spec.test("a", function() end)
				end)
				Spec.test.only("also focused", function() end)
				Spec.test.describe.skip("off", function()
					Spec.test.only("even with only", function() end)
				end)
			end)
			expect(results["plain"].status).toBe("skipped")
			expect(results["focused › a"].status).toBe("passed")
			expect(results["also focused"].status).toBe("passed")
			expect(results["off › even with only"].status).toBe("skipped")
		end)

		test("grep matches the full name, case ignored", function()
			local results = run(function()
				Spec.test.describe("Shop", function()
					Spec.test("buys", function() end)
				end)
				Spec.test("sells", function() end)
			end, { grep = "shop › B" })
			expect(results["Shop › buys"].status).toBe("passed")
			expect(results["sells"].status).toBe("skipped")
		end)

		test("grepInvert leaves out the tests whose full name contains it, case ignored", function()
			local results = run(function()
				Spec.test("buys @slow", function() end)
				Spec.test("sells", function() end)
				Spec.test("counts @perf", function() end)
			end, { grepInvert = "@SLOW|@perf" })
			expect(results["buys @slow"].status).toBe("skipped")
			expect(results["counts @perf"].status).toBe("skipped")
			expect(results["sells"].status).toBe("passed")
		end)

		test("each registers one test per row, spreading array rows and naming from them", function()
			local seen: { any } = {}
			local results = run(function()
				Spec.test.each({ { 1, "a" } :: { any }, { 2, "b" } :: { any } })("maps %s to %s", function(n, letter)
					table.insert(seen, `{n}{letter}`)
				end)
				Spec.test.each({ { coins = 5 } })("pays $coins", function(row)
					table.insert(seen, row.coins)
				end)
				Spec.test.each({ { item = { "sword" } } })("carries $item, not $gems", function() end)
				Spec.test.each({ { { "sword" } } })("holds %j", function() end)
			end)
			expect(results['carries { "sword" }, not $gems'].status).toBe("passed")
			expect(results['holds { "sword" }'].status).toBe("passed")
			expect(results["maps 1 to a"].status).toBe("passed")
			expect(results["maps 2 to b"].status).toBe("passed")
			expect(results["pays 5"].status).toBe("passed")
			expect(seen).toEqual({ "1a", "2b", 5 } :: { any })
		end)

		test("names run exactly those tests, beside an only, but not a skipped one", function()
			local results = run(function()
				Spec.test.describe("Shop", function()
					Spec.test("buys", function() end)
					Spec.test("buys more", function() end)
				end)
				Spec.test.only("focused", function() end)
				Spec.test.skip("off", function() end)
			end, { names = { "Shop › buys", "off" } })
			expect(results["Shop › buys"].status).toBe("passed")
			expect(results["Shop › buys more"].status).toBe("skipped")
			expect(results["focused"].status).toBe("skipped")
			expect(results["off"].status).toBe("skipped")
			local inSkipped = run(function()
				Spec.test.describe.skip("Closed", function()
					Spec.test("buys", function() end)
				end)
			end, { names = { "Closed › buys" } })
			expect(inSkipped["Closed › buys"].status).toBe("skipped")
		end)

		test("each test knows the spec line that declared it", function()
			local collected = Spec.collect(Spec.define(function()
				Spec.test("first", function() end)
				Spec.test.describe("block", function()
					Spec.test.skip("second", function() end)
				end)
			end))
			local here: number = debug.info(1, "l") :: any
			expect(collected.tests[1].line).toBe(here - 5)
			expect(collected.tests[2].line).toBe(here - 3)
		end)
	end)

	describe("failures", function()
		test("an expectation fails with its message alone; an error keeps its trace", function()
			local results = run(function()
				Spec.test("expectation", function()
					Playthrough.expect(1).toBe(2)
				end)
				Spec.test("error", function()
					error("plain")
				end)
			end)
			expect(results["expectation"].error).toBe("expected 1 to be 2")
			expect(results["error"].error).toContain("plain")
			expect(results["error"].error).toContain("\n")
		end)

		test("a test that runs past its timeout fails and is stopped", function()
			local finished = false
			local results = run(function()
				Spec.test("slow", { timeout = 0.05 }, function()
					task.wait(1)
					finished = true
				end)
			end)
			expect(results["slow"].status).toBe("failed")
			expect(results["slow"].error).toBe("timed out after 0.05s")
			task.wait(0.1)
			expect(finished).toBe(false)
		end)

		test("lineIn finds the test's own line in a traceback, below a helper in the spec", function()
			local trace =
				"Shared/Expect:20\ntests/shop.spec.luau:12 function helper\ntests/shop.spec.luau:40\nRunner:239"
			expect(Runner.lineIn(trace, "tests/shop.spec.luau")).toBe(40)
			expect(Runner.lineIn(trace, "elsewhere")).toBeNil()
		end)

		test("an error's traceback stops at the spec's last frame, without the runner's", function()
			local caught = {
				problem = "src/Shop.luau:6: no item",
				trace = "src/Shop.luau:6\ntests/shop.spec.luau:9\nRunner:239\nRunner:47",
			}
			expect((Runner.describe(caught, "tests/shop.spec.luau"))).toBe(
				"src/Shop.luau:6: no item\nsrc/Shop.luau:6\ntests/shop.spec.luau:9"
			)
			expect((Runner.describe(caught))).toBe(`src/Shop.luau:6: no item\n{caught.trace}`)
		end)
	end)

	describe("soft assertions", function()
		test("record each failure, let the test finish, then fail it with all of them", function()
			local reachedEnd = false
			local results = run(function()
				Spec.test("soft", function()
					expect.soft(1).toBe(2)
					expect.soft("a").never.toBe("a")
					expect.soft(3).toBe(3)
					reachedEnd = true
				end)
				Spec.test("clean", function()
					expect.soft(1).toBe(1)
				end)
			end)
			expect(reachedEnd).toBe(true)
			expect(results["soft"].status).toBe("failed")
			expect(results["soft"].error).toBe('expected 1 to be 2\nexpected "a" not to be "a"')
			expect(results["clean"].status).toBe("passed")
		end)

		test("come before a hard failure in the message", function()
			local results = run(function()
				Spec.test("both", function()
					expect.soft(1).toBe(2)
					expect(3).toBe(4)
				end)
			end)
			expect(results["both"].error).toBe("expected 1 to be 2\nexpected 3 to be 4")
		end)

		test("of a test inside another test stay with the inner test", function()
			run(function()
				Spec.test("inner", function()
					expect.soft(1).toBe(2)
				end)
			end)
			-- This (outer) test would fail at its end if the inner failure had leaked into its list.
			expect(true).toBe(true)
		end)
	end)
end)
