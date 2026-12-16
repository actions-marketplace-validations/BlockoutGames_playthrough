--!strict
-- playthrough list: every spec file and its tests, with each test's line, as JSON on stdout,
-- without running anything. Editors build their test trees from it.
--
-- { "version": 1, "files": [{ "file", "kind": "e2e" | "unit" | "integration", "tests": [{ "name", "line", "skip" }], "error" }] }
-- `kind` is the spec's level.

local stdio = require("@lune/stdio")
local json = require("../util/json")
local args = require("../util/args")
local common = require("../levels/common")
local config = require("../config/config")
local embedded = require("../embedded")
local sourcemap = require("../unit/sourcemap")
local unit = require("../unit/run")

-- What a spec prints while it loads goes to stderr, so stdout stays the JSON alone.
local function toStderr(...: any)
	local parts = table.pack(...)
	for index = 1, parts.n do
		parts[index] = tostring(parts[index])
	end
	stdio.ewrite(table.concat(parts :: any, " ", 1, parts.n) .. "\n")
end

return {
	name = "list",
	usage = "list [filters...]",
	summary = "List the spec files and their tests as JSON, without running them",
	options = { "config" },
	run = function(parsed: args.Parsed): number
		local settings = config.load(args.text(parsed, "config"))
		local tree, treeProblem = sourcemap.tree(settings.project, settings.builder, true)
		local files = {}
		-- End-to-end and unit first, in the order editors have always had them.
		local order: { common.Level } = { common.E2E, common.UNIT, common.INTEGRATION }
		for _, level in order do
			local specs = common.specs(settings, level, parsed.positional)
			for _, listed in
				unit.list(specs, {
					runtime = settings.runtime,
					runtimeFiles = embedded.runtime,
					tree = tree,
					treeProblem = treeProblem,
					environment = { print = toStderr, warn = toStderr },
				})
			do
				table.insert(files, {
					file = listed.file,
					kind = level.discover,
					tests = listed.tests,
					error = listed.error, -- left out when the file loaded
				})
			end
		end
		print(json.encode({ version = 1, files = files }))
		return 0
	end,
}
