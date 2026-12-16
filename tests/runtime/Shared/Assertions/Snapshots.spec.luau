--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Runner = require("../../../../packages/runtime/src/Shared/Spec/Runner")
local Snapshots = require("../../../../packages/runtime/src/Shared/Assertions/Snapshots")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local task = require("@lune/task")
local test, expect = Playthrough.test, Playthrough.expect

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

-- Runs a body with saved snapshots: the results by name, and what the file should hold.
local function run(body: () -> (), snapshots: Snapshots.Options): ({ [string]: any }, { [string]: string })
	local results, checked =
		Runner.run(Spec.collect(Spec.define(body)), { scheduler = scheduler, snapshots = snapshots })
	local byName = {}
	for _, result in results do
		byName[result.name] = result
	end
	return byName, checked :: { [string]: string }
end

local function shop()
	Spec.test.describe("shop", function()
		Spec.test("lists items", function()
			expect({ coins = 5, items = { "sword" } }).toMatchSnapshot()
			expect("second").toMatchSnapshot()
			expect(1).toMatchSnapshot("price")
		end)
	end)
end

return Playthrough.spec(function()
	test("serialize sorts keys, quotes strings, indents tables and marks cycles", function()
		local value: any = { b = 1, a = "x", list = { 1, 2 }, [2] = true, ["two words"] = false, nested = {} }
		value.self = value
		expect(Snapshots.serialize(value)).toBe(table.concat({
			"{",
			"\t[2] = true,",
			'\ta = "x",',
			"\tb = 1,",
			"\tlist = {",
			"\t\t1,",
			"\t\t2,",
			"\t},",
			"\tnested = {},",
			"\tself = <cycle>,",
			'\t["two words"] = false,',
			"}",
		}, "\n"))
		expect(Snapshots.serialize(print)).toBe("<function>")
		expect(Snapshots.serialize(nil)).toBe("nil")
	end)

	test("diff marks the lines only in the snapshot and only in the received value", function()
		expect(Snapshots.diff("{\n\tcoins = 5,\n}", "{\n\tcoins = 6,\n}")).toBe(
			"  {\n- \tcoins = 5,\n+ \tcoins = 6,\n  }"
		)
	end)

	test("new snapshots are recorded by test name and count, with a hint when given", function()
		local results, checked = run(shop, { saved = {} })
		expect(results["shop › lists items"].status).toBe("passed")
		expect(checked).toEqual({
			["shop › lists items 1"] = Snapshots.serialize({ coins = 5, items = { "sword" } }),
			["shop › lists items 2"] = '"second"',
			["shop › lists items: price 3"] = "1",
		})
	end)

	test("a changed value fails with a diff, unless updating", function()
		local saved = {
			["shop › lists items 1"] = Snapshots.serialize({ coins = 4, items = { "sword" } }),
			["shop › lists items 2"] = '"second"',
			["shop › lists items: price 3"] = "1",
		}
		local results, checked = run(shop, { saved = saved })
		local error = results["shop › lists items"].error
		expect(error).toContain('snapshot "shop › lists items 1" does not match')
		expect(error).toContain("- \tcoins = 4,\n+ \tcoins = 5,")
		expect(error).toContain("--update-snapshots")
		expect(checked["shop › lists items 1"]).toBe(saved["shop › lists items 1"])

		local updated, rewritten = run(shop, { saved = saved, update = true })
		expect(updated["shop › lists items"].status).toBe("passed")
		expect(rewritten["shop › lists items 1"]).toContain("coins = 5")
	end)

	test("in CI a missing snapshot fails instead of being written", function()
		local results, checked = run(shop, { saved = {}, ci = true })
		expect(results["shop › lists items"].error).toContain("CI does not write them")
		expect(checked).toEqual({})
	end)

	test("without the spec's snapshots, toMatchSnapshot says what it needs", function()
		local results = Runner.run(
			Spec.collect(Spec.define(function()
				Spec.test("snaps", function()
					expect(1).toMatchSnapshot()
				end)
			end)),
			{ scheduler = scheduler }
		)
		expect(results[1].error).toContain("needs the spec's snapshot file")
	end)

	test("serialize orders keys of mixed kinds the same way every run, and names datatypes", function()
		local key, other = {}, {}
		local text = Snapshots.serialize({ [true :: any] = 1, b = 2, [2] = 3, [key] = 4, [other] = 5 })
		expect(text).toBe(Snapshots.serialize({ [other :: any] = 5, [key] = 4, [2] = 3, b = 2, [true] = 1 }))
		expect(string.find(text, "%[2%]") < string.find(text, "%[true%]")).toBe(true)
		expect(string.find(text, "%[true%]") < string.find(text, "b =")).toBe(true)
		expect(Snapshots.serialize(Vector3.new(1, 2, 3))).toBe("Vector3(1, 2, 3)")
	end)
end)
