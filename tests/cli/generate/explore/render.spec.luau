--!strict
-- A generated test's name: what the call did, and what tells it from another that did the same.
local Playthrough = require("../../../../packages/runtime/src")
local render = require("../../../../packages/cli/src/generate/explore/render")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local GRADE = {
	"if score >= 90 then",
	'\treturn "A"',
	"elseif score >= 50 then",
	'\treturn "B"',
	"end",
	"return x and y",
}
-- Every arm of the `if` counts at its line; `x and y` is an arm with no condition to read.
local BRANCHES = {
	{ line = 1, block = 1, arm = 0 },
	{ line = 1, block = 1, arm = 1 },
	{ line = 1, block = 1, arm = 2 },
	{ line = 6, block = 2, arm = 0 },
}

local function call(member: string, value: any): (any, any)
	return { member = member, setup = {}, target = `M.{member}`, args = {} }, {
		ok = true,
		values = table.pack(value),
		changed = {},
		io = {},
		hits = {},
	}
end

return Playthrough.spec(function()
	describe("names", function()
		test("a branch one call took and the other did not is named by its condition", function()
			local function when(key: number): string?
				return render.when(GRADE, BRANCHES, 2, { [key] = 1 }, {})
			end
			expect(when(-3)).toBe("when score >= 90")
			expect(when(-4)).toBe("when score >= 50")
			expect(when(-5)).toBe("unless score >= 50")
			expect(when(-6)).toBeNil()
			expect(render.when(GRADE, BRANCHES, 2, { [-3] = 1 }, { [-3] = 2 })).toBeNil()
		end)

		test("a name already taken gets what tells the calls apart, or a number", function()
			local candidate, observation = call("grade", "A")
			local used = { ['grade() returns "A"'] = true }
			expect(render.test(candidate, observation, "main", {}, used, function()
				return "when score >= 90"
			end).name).toBe('grade() returns "A" when score >= 90')
			expect(render.test(candidate, observation, "main", {}, used, function()
				return nil
			end).name).toBe('grade() returns "A" (2)')
		end)

		test("a number that is not a number is expected to be NaN", function()
			local candidate, observation = call("ratio", 0 / 0)
			expect(render.test(candidate, observation, "main", {}, {}).code).toContain("expect(M.ratio()).toBeNan()")
		end)
	end)
end)
