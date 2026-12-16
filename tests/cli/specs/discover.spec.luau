--!strict
local Playthrough = require("../../../packages/runtime/src")
local discover = require("../../../packages/cli/src/specs/discover")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("two levels in the same folder both claim its specs, and the run refuses the file", function()
		local roots = { unit = "tests", integration = "tests", e2e = "e2e" }
		expect(discover.claims("tests/A.spec.luau", roots)).toEqual({ "unit", "integration" })
		expect(function()
			discover.level("unit", { unit = "tests/cli/specs", integration = "tests/cli/specs", e2e = "e2e" })
		end).toThrow("is claimed by two levels, unit (tests/cli/specs) and integration (tests/cli/specs)")
	end)

	test("filters keep the files whose path holds one of them, in any case", function()
		local roots = { unit = "tests/cli/specs", integration = "build/no-integration", e2e = "build/no-e2e" }
		local found = discover.level("unit", roots, { "SNAPSHOTS", "nothing-like-this" })
		expect(#found).toBe(1)
		expect(found[1].file).toBe("tests/cli/specs/snapshots.spec.luau")
		expect(#discover.level("unit", roots, {})).toBe(#discover.level("unit", roots))
	end)
end)
