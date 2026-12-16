--!strict
local fs = require("@lune/fs")
local Playthrough = require("../../../packages/runtime/src")
local vendored = require("../../../packages/cli/src/util/vendored")
local test, expect = Playthrough.test, Playthrough.expect

local FOLDER = "build/vendored-fixture"
local FILES = { ["init.luau"] = "return {}", ["Shared/Spec.luau"] = "return 1" }

return Playthrough.spec(function()
	test.afterEach(function()
		if fs.isDir(FOLDER) then
			fs.removeDir(FOLDER)
		end
	end)

	test("a copy init wrote is marked, and matches its files until one changes", function()
		vendored.write(`{FOLDER}/Playthrough`, FILES, "0.1.0")
		expect(vendored.is(`{FOLDER}/Playthrough`)).toBe(true)
		expect(vendored.matches(`{FOLDER}/Playthrough`, FILES)).toBe(true)
		expect(vendored.matches(`{FOLDER}/Playthrough`, { ["init.luau"] = "return { changed = true }" })).toBe(false)
		fs.removeFile(`{FOLDER}/Playthrough/Shared/Spec.luau`)
		expect(vendored.matches(`{FOLDER}/Playthrough`, FILES)).toBe(false)
	end)

	test("a copy empties the folder first", function()
		vendored.copy(`{FOLDER}/Playthrough`, { ["Old.luau"] = "return 0" })
		vendored.copy(`{FOLDER}/Playthrough`, FILES)
		expect(fs.isFile(`{FOLDER}/Playthrough/Old.luau`)).toBe(false)
		expect(fs.readFile(`{FOLDER}/Playthrough/init.luau`)).toBe("return {}")
	end)

	test("a folder of the project's own is not a copy init wrote", function()
		vendored.copy(`{FOLDER}/Playthrough`, FILES)
		expect(vendored.is(`{FOLDER}/Playthrough`)).toBe(false)
		expect(vendored.is(`{FOLDER}/Missing`)).toBe(false)
	end)
end)
