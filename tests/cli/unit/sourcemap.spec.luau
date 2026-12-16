--!strict
-- The project's tree for unit specs (packages/cli/src/unit/sourcemap.luau): why a project gives none.
local Playthrough = require("../../../packages/runtime/src")
local sourcemap = require("../../../packages/cli/src/unit/sourcemap")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("a project gives no tree without its file or its builder, and says why", function()
		expect({ sourcemap.tree("fixtures/nowhere.project.json", "rojo") }).toEqual({
			nil :: any,
			"there is no project file at fixtures/nowhere.project.json",
		})
		local tree, problem = sourcemap.tree("fixtures/backstage/default.project.json", "no-such-builder")
		expect(tree).toBeNil()
		expect(problem).toMatch("could not run no%-such%-builder")
	end)
end)
