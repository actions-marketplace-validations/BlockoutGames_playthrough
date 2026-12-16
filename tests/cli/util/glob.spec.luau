--!strict
local Playthrough = require("../../../packages/runtime/src")
local glob = require("../../../packages/cli/src/util/glob")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("* and ? stay inside a folder, ** crosses any number of them", function()
		expect(glob.match("src/*.luau", "src/Shop.luau")).toBe(true)
		expect(glob.match("src/*.luau", "src/server/Shop.luau")).toBe(false)
		expect(glob.match("src/Sho?.luau", "src/Shop.luau")).toBe(true)
		expect(glob.match("src/Sho?.luau", "src/Sho.luau")).toBe(false)
		expect(glob.match("src/**/Shop.luau", "src/Shop.luau")).toBe(true)
		expect(glob.match("src/**/Shop.luau", "src/a/b/Shop.luau")).toBe(true)
		expect(glob.match("src/(x).luau", "src/(x).luau")).toBe(true)
	end)

	test("a pattern with no / matches a file name in any folder", function()
		expect(glob.match("*.spec.luau", "tests/deep/Shop.spec.luau")).toBe(true)
		expect(glob.match("*.spec.luau", "tests/Shop.luau")).toBe(false)
	end)

	test("any matches when one pattern does", function()
		expect(glob.any({ "*.md", "vendor/**" }, "vendor/lib/x.luau")).toBe(true)
		expect(glob.any({ "*.md", "vendor/**" }, "src/x.luau")).toBe(false)
	end)
end)
