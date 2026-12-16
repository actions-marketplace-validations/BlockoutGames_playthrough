--!strict
-- Which calls become tests: the fewest that keep what the others reach and catch.
local Playthrough = require("../../../../packages/runtime/src")
local minimise = require("../../../../packages/cli/src/generate/explore/minimise")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("a mutant only a huge argument reaches is never run", function()
		local entry: any = {
			candidate = { member = "go", args = { 'string.rep("a", 10000)' }, seed = true },
			observation = { hits = { [1] = 1 } },
		}
		expect(minimise.select({} :: any, "local x = 1 + 1\n", { entry })).toEqual({ entry })
	end)
end)
