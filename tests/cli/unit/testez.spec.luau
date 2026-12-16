--!strict
-- The TestEZ fixture (fixtures/testez) through the unit runner: specs that return a function,
-- with TestEZ's globals in it, and TestEZ's expectations and failure messages.
local Expect = require("../../../packages/runtime/src/Shared/Assertions/Expect")
local Playthrough = require("../../../packages/runtime/src")
local TestEZ = require("../../../packages/runtime/src/Shared/Spec/TestEZ")
local backstage = require("../../../packages/backstage/src")
local place = require("../../../packages/cli/src/studio/place")
local selection = require("../../../packages/cli/src/specs/selection")
local unit = require("../../../packages/cli/src/unit/run")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "fixtures/testez/src/Shared"

local function statuses(results: { any }): { [string]: string }
	local out = {}
	for _, file in results do
		expect(file.error).toBeNil()
		for _, result in file.tests do
			out[result.name] = result.status
		end
	end
	return out
end

-- The message a TestEZ expectation fails with.
local function failure(check: () -> ()): string?
	local ok, problem = pcall(check :: () -> any)
	return if ok then nil else problem.message
end

return Playthrough.spec(function()
	test("TestEZ specs run unchanged: hooks with context, the expectation chain, focus and skip", function()
		local tree = backstage.instances.new(place.sourcemap("fixtures/testez/default.project.json", "rojo"))
		local files = {}
		for _, name in { "Focus", "Inventory", "Matchers", "Skip" } do
			table.insert(files, { file = `{ROOT}/{name}.spec.lua`, path = {} })
		end
		local results = unit.run(files, { runtime = "packages/runtime/src", tree = tree })
		expect(statuses(results)).toEqual({
			["Focus › runs a focused it"] = "passed",
			["Focus › describeFOCUS › runs everything inside"] = "passed",
			["Focus › FOCUS() › focuses its describe"] = "passed",
			["Focus › skips an unfocused it"] = "skipped",
			["Inventory › add › puts an item in"] = "passed",
			["Inventory › add › refuses more than its capacity"] = "passed",
			["Inventory › weight › is a tenth per item"] = "passed",
			["Matchers › takes custom matchers from expect.extend"] = "passed",
			["Matchers › throws, with or without a message"] = "passed",
			["Matchers › resets never after each check"] = "passed",
			["Matchers › takes : as well as ."] = "passed",
			["Matchers › finds TestEZ's stand-in"] = "passed",
			["Skip › runs the rest"] = "passed",
			["Skip › skips with itSKIP"] = "skipped",
			["Skip › skips with itFIXME"] = "skipped",
			["Skip › describeSKIP › skips everything inside"] = "skipped",
			["Skip › SKIP() › skips its describe"] = "skipped",
		})
	end)

	test("expectations fail with TestEZ's messages", function()
		local testEZ = TestEZ.expect :: any
		expect(failure(function()
			testEZ(1).to.equal(2)
		end)).toBe('Expected value "2" (number), got "1" (number) instead')
		expect(failure(function()
			testEZ(1).never.to.equal(1)
		end)).toBe('Expected anything but value "1" (number)')
		expect(failure(function()
			testEZ(nil).to.be.ok()
		end)).toBe('Expected value "nil" to be non-nil')
		expect(failure(function()
			testEZ(1).to.be.a("string")
		end)).toBe('Expected value of type "string", got value "1" of type number')
		expect(failure(function()
			testEZ(1).to.be.near(2)
		end)).toBe("Expected value to be near 2.000000 (within 0.000000) but got 1.000000 instead")
		expect(failure(function()
			testEZ(function() end).to.throw()
		end)).toBe("Expected function to throw an error, but it did not throw.")
		expect(failure(function()
			testEZ(function() end).to.throw("coins")
		end)).toBe('Expected function to throw an error containing "coins", but it did not throw.')
		expect(failure(function()
			testEZ(1).to.equal(1)
		end)).toBeNil()
		expect(function()
			testEZ(1).toBe(1)
		end).toThrow("toBe is not a TestEZ matcher")
	end)

	test("fail() fails the test and lets it go on", function()
		local outer = Expect.softFailures
		Expect.softFailures = {}
		TestEZ.globals.fail()
		local recorded = Expect.softFailures
		Expect.softFailures = outer
		expect(#recorded).toBe(1)
		expect(recorded[1].message).toBe("fail() was called.")
	end)

	test("[ci] forbidOnly sees TestEZ's FOCUS", function()
		expect(selection.focused({
			{ file = `{ROOT}/Focus.spec.lua`, path = {} },
			{ file = `{ROOT}/Skip.spec.lua`, path = {} },
		})).toEqual({ `{ROOT}/Focus.spec.lua` })
	end)
end)
