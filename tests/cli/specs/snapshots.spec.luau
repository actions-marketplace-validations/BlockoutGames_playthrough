--!strict
-- Snapshot files on the command line's side: where they live, reading and writing them, and a
-- unit run that writes, compares and updates them. The end-to-end path hands the same table to
-- Studio through the boot request.
local Playthrough = require("../../../packages/runtime/src")
local boot = require("../../../packages/cli/src/studio/boot")
local fs = require("@lune/fs")
local snapshots = require("../../../packages/cli/src/specs/snapshots")
local unit = require("../../../packages/cli/src/unit/run")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "build/snapshots-fixture"
local SPEC = `{ROOT}/Shop.spec.luau`
local JEST = `{ROOT}/Price.test.luau`

-- A Playthrough spec and a Jest-Lua one, each snapshotting the value `coins` holds.
local function write(coins: number)
	if fs.isDir(ROOT) then
		fs.removeDir(ROOT)
	end
	fs.writeDir(ROOT)
	fs.writeFile(
		SPEC,
		table.concat({
			'local Playthrough = require("../../packages/runtime/src")',
			"return Playthrough.spec(function()",
			'\tPlaythrough.test("stock", function()',
			`\t\tPlaythrough.expect(\{ coins = {coins}, items = \{ "sword" \} \}).toMatchSnapshot()`,
			"\tend)",
			'\tPlaythrough.test.skip("later", function() end)',
			"end)",
		}, "\n")
	)
	fs.writeFile(
		JEST,
		`describe("price", function()\n\tit("formats", function()\n\t\texpect(\{ coins = {coins} \}).toMatchSnapshot()\n\tend)\nend)\n`
	)
end

local function runBoth(options: { updateSnapshots: boolean?, ci: boolean? }?): { any }
	local given: any = options or {}
	return unit.run({ { file = SPEC, path = {} }, { file = JEST, path = {} } }, {
		runtime = "packages/runtime/src",
		updateSnapshots = given.updateSnapshots,
		ci = given.ci,
	})
end

return Playthrough.spec(function()
	test("a spec's snapshots live in __snapshots__ beside it", function()
		expect(snapshots.path("tests/Shop.spec.luau")).toBe("tests/__snapshots__/Shop.spec.snap.luau")
		expect(snapshots.path("e2e/Shop.e2e.luau")).toBe("e2e/__snapshots__/Shop.e2e.snap.luau")
		expect(snapshots.path("Price.test.lua")).toBe("__snapshots__/Price.test.snap.luau")
	end)

	test("a file holds any text exactly, brackets included", function()
		write(1)
		local saved = { ["a 1"] = "ends ]]", ["b 1"] = "{\n\tx = ']=]',\n}", ["c 1"] = "" }
		fs.writeDir(`{ROOT}/__snapshots__`)
		fs.writeFile(snapshots.path(SPEC), snapshots.encode(saved))
		expect((snapshots.read(SPEC))).toEqual(saved)
		fs.writeFile(snapshots.path(SPEC), "return 3")
		local broken, problem = snapshots.read(SPEC)
		expect(broken).toBeNil()
		expect(problem).toContain("is not a snapshot file")
	end)

	test("a first run writes the snapshots, a second compares, and an update rewrites", function()
		write(5)
		local first = runBoth()
		expect(first[1].tests[1].status).toBe("passed")
		expect(snapshots.summary(snapshots.save(first, false), false)).toBe("  2 snapshots written")
		expect(first[1].snapshots).toBeNil()
		expect((snapshots.read(SPEC))).toEqual({ ["stock 1"] = '{\n\tcoins = 5,\n\titems = {\n\t\t"sword",\n\t},\n}' })
		expect((snapshots.read(JEST))).toEqual({ ["price › formats 1"] = "{\n\tcoins = 5,\n}" })

		write(6)
		fs.writeDir(`{ROOT}/__snapshots__`)
		fs.writeFile(snapshots.path(SPEC), snapshots.encode({ ["stock 1"] = "{\n\tcoins = 5,\n}", ["gone 1"] = "1" }))
		local second = runBoth()
		expect(second[1].tests[1].error).toContain("- \tcoins = 5,\n+ \tcoins = 6,")
		expect(snapshots.summary(snapshots.save(second, false), false)).toBe(
			"  1 snapshot written, 1 obsolete (--update-snapshots removes them)"
		)
		expect((snapshots.read(SPEC) :: any)["stock 1"]).toBe("{\n\tcoins = 5,\n}")

		local third = runBoth({ updateSnapshots = true })
		expect(third[1].tests[1].status).toBe("passed")
		expect(snapshots.summary(snapshots.save(third, true), true)).toBe("  1 snapshot updated, 1 removed")
		local kept = snapshots.read(SPEC) :: { [string]: string }
		expect(kept["gone 1"]).toBeNil()
		expect(kept["stock 1"]).toContain("coins = 6")
	end)

	test("in CI a missing snapshot fails and nothing is written", function()
		write(5)
		local results = runBoth({ ci = true })
		expect(results[1].tests[1].error).toContain("CI does not write them")
		expect(snapshots.summary(snapshots.save(results, false), false)).toBeNil()
		expect(fs.isFile(snapshots.path(SPEC))).toBe(false)
	end)

	test("the snapshots of a test that did not run are kept, not obsolete", function()
		write(5)
		fs.writeDir(`{ROOT}/__snapshots__`)
		fs.writeFile(snapshots.path(SPEC), snapshots.encode({ ["later 1"] = "1" }))
		local results = runBoth({ updateSnapshots = true })
		snapshots.save(results, true)
		expect((snapshots.read(SPEC) :: any)["later 1"]).toBe("1")
	end)

	test("CI is on when the CI variable says anything but false or 0", function()
		local process = require("@lune/process")
		local before = process.env.CI
		local seen = {}
		for _, value in { "true", "1", "false", "0", "" } do
			process.env.CI = value
			seen[value] = snapshots.ci()
		end
		process.env.CI = before
		expect(seen).toEqual({ ["true"] = true, ["1"] = true, ["false"] = false, ["0"] = false, [""] = false })
	end)

	test("removing the last snapshot of a spec deletes its file, and a broken file is left alone", function()
		write(5)
		fs.writeDir(`{ROOT}/__snapshots__`)
		fs.writeFile(snapshots.path(SPEC), snapshots.encode({ ["gone 1"] = "1" }))
		fs.writeFile(snapshots.path(JEST), "not a snapshot file")
		local results: any = {
			{ file = SPEC, tests = {}, logs = {}, seconds = 0, snapshots = {} },
			{ file = JEST, tests = {}, logs = {}, seconds = 0, snapshots = { ["price 1"] = "2" } },
			{ file = `{ROOT}/None.spec.luau`, tests = {}, logs = {}, seconds = 0 } :: any,
		}
		expect(snapshots.summary(snapshots.save(results, true), true)).toBe("  1 snapshot removed")
		expect(fs.isFile(snapshots.path(SPEC))).toBe(false)
		expect(fs.readFile(snapshots.path(JEST))).toBe("not a snapshot file")
	end)

	test("the boot request carries the saved snapshots to the Studio harness", function()
		local source = boot.script({
			file = "e2e/Shop.e2e.luau",
			path = { "e2e", "Shop.e2e" },
			snapshots = { saved = { ["opens 1"] = '"Shop"' }, update = true },
		})
		expect(source).toContain('"saved":{"opens 1":"\\"Shop\\""}')
		expect(source).toContain("snapshots = request.snapshots")
	end)
end)
