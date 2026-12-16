--!strict
local Playthrough = require("../../../packages/runtime/src")
local selection = require("../../../packages/cli/src/specs/selection")
local unit = require("../../../packages/cli/src/unit/run")
local test, expect = Playthrough.test, Playthrough.expect

local SPECS: any = {
	{ file = "tests/a.spec.luau", path = {} },
	{ file = "tests/b.spec.luau", path = {} },
	{ file = "tests/c.spec.luau", path = {} },
}

local function run(statuses: { [string]: { string } }, broken: string?): any
	local results = {}
	for file, list in statuses do
		local tests = {}
		for index, status in list do
			table.insert(tests, { name = `t{index}`, status = status, seconds = 0, steps = {}, logs = {} })
		end
		table.insert(results, { file = file, tests = tests, logs = {}, seconds = 0 })
	end
	if broken then
		table.insert(results, { file = broken, tests = {}, logs = {}, seconds = 0, error = "did not load" })
	end
	return { version = 1, kind = "unit", startedAt = 0, seconds = 0, shards = 1, results = results }
end

return Playthrough.spec({}, function()
	test("without --test or --last-failed every file runs whole", function()
		local chosen = selection.choose(SPECS, nil, false, nil)
		expect(#chosen.specs).toBe(3)
		expect(chosen.names).toBeNil()
	end)

	test("a random order is the same for the same seed, and a run without one picks its own", function()
		local first, seed = selection.order(SPECS, "random", 42)
		local again = selection.order(SPECS, "random", 42)
		expect(seed).toBe(42)
		expect(again).toEqual(first)
		expect(#first).toBe(3)
		local _, picked = selection.order(SPECS, "random", 0)
		expect((picked :: number) > 0).toBe(true)
		local same, none = selection.order(SPECS, "defined", 42)
		expect(same).toBe(SPECS)
		expect(none).toBeNil()
		expect(select(2, selection.order({ SPECS[1] }, "random", 42))).toBeNil()
	end)

	test("forbidOnly refuses a file that focuses with .only, and lets it be otherwise", function()
		local fs = require("@lune/fs")
		if not fs.isDir("build/selection-fixture") then
			fs.writeDir("build/selection-fixture")
		end
		fs.writeFile("build/selection-fixture/Focus.spec.luau", 'test.only("buys", function() end)')
		local focused: any = { { file = "build/selection-fixture/Focus.spec.luau", path = {} } }
		selection.refuseFocused(focused, false)
		expect(function()
			selection.refuseFocused(focused, true)
		end).toThrow("forbidOnly refuses inside CI")
		selection.refuseFocused(SPECS, true)
		fs.removeDir("build/selection-fixture")
	end)

	test("a file that did not load counts as a failure", function()
		expect(selection.failures(run({ ["tests/a.spec.luau"] = { "failed", "passed" } }, "tests/c.spec.luau").results)).toBe(
			2
		)
	end)

	test("--test names one test in every file", function()
		local chosen = selection.choose(SPECS, "shop › buys", false, nil)
		expect(#chosen.specs).toBe(3)
		expect((chosen.names :: any)["tests/b.spec.luau"]).toEqual({ "shop › buys" })
	end)

	test("--last-failed keeps the files with failures and names their failed tests", function()
		local last =
			run({ ["tests/a.spec.luau"] = { "passed", "failed", "failed" }, ["tests/b.spec.luau"] = { "passed" } })
		local chosen = selection.choose(SPECS, nil, true, last)
		expect(#chosen.specs).toBe(1)
		expect(chosen.specs[1].file).toBe("tests/a.spec.luau")
		expect((chosen.names :: any)["tests/a.spec.luau"]).toEqual({ "t2", "t3" })
	end)

	test("a file that did not load reruns whole", function()
		local chosen = selection.choose(SPECS, nil, true, run({}, "tests/c.spec.luau"))
		expect(#chosen.specs).toBe(1)
		expect((chosen.names :: any)["tests/c.spec.luau"]).toBeNil()
	end)

	test("nothing to rerun says why, and the two flags refuse each other", function()
		expect(selection.choose(SPECS, nil, true, nil).empty).toContain("no earlier run")
		expect(selection.choose(SPECS, nil, true, run({ ["tests/a.spec.luau"] = { "passed" } })).empty).toContain(
			"no test failed"
		)
		expect(function()
			selection.choose(SPECS, "x", true, nil)
		end).toThrow("cannot be used together")
	end)

	test("list gives each test's full name, line and skip without running it", function()
		local listed = unit.list({ { file = "fixtures/listing.spec.luau", path = {} } } :: any, {
			runtime = "packages/runtime/src",
		})
		expect(listed[1].error).toBeNil()
		expect(listed[1].tests).toEqual({
			{ name = "first", line = 6, skip = false },
			{ name = "group › second", line = 10, skip = true },
		})
	end)
end)
