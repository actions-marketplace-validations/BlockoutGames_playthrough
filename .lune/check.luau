--!strict
-- lune run check
--
-- Everything CI checks, in one command: formatting (StyLua), lint (Selene, actionlint), strict types
-- (luau-lsp: the runtime and the Studio plugin against the Roblox API, the CLI, tests and scripts against Lune's),
-- and the unit specs. Stops at the first step that fails. The end-to-end self-test needs
-- Roblox Studio, so it runs separately: lune run selftest.

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")

-- Pinned to the luau-lsp release in rokit.toml: bump both together.
local LUAU_LSP_VERSION = "1.70.1"
local DEFINITIONS = `build/globalTypes-{LUAU_LSP_VERSION}.d.luau`

local function step(label: string, program: string, arguments: { string })
	print(`> {label}`)
	local result = process.exec(program, arguments, { stdio = "inherit" })
	if not result.ok then
		print(`\n{label} failed`)
		process.exit(1)
	end
end

if not fs.isDir("build") then
	fs.writeDir("build")
end
if not fs.isFile(DEFINITIONS) then
	print("Downloading the Roblox type definitions...")
	local response = net.request(
		`https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/{LUAU_LSP_VERSION}/scripts/globalTypes.None.d.luau`
	)
	assert(response.ok, `could not download the type definitions: {response.statusCode}`)
	fs.writeFile(DEFINITIONS, response.body)
end

local FOLDERS = { "packages", "tests", ".lune", "fixtures" }

step("format", "stylua", { "--check", table.unpack(FOLDERS) })
step("lint", "selene", FOLDERS)
step("workflows", "actionlint", {})

-- The HTML report's app is built with Node into packages/cli/src/report/bundle.luau, so the CLI
-- needs no Node. Hashing its sources the way packages/report-app/scripts/bundle.ts does tells
-- when someone changed the app without building it.
do
	print("> report app bundle")
	local APP = "packages/report-app"
	local INPUTS = { "src", "package.json", "package-lock.json", "tsconfig.json", "vite.config.ts" }
	local files: { string } = {}
	local function collect(path: string)
		if fs.isDir(`{APP}/{path}`) then
			for _, name in fs.readDir(`{APP}/{path}`) do
				collect(`{path}/{name}`)
			end
		else
			table.insert(files, path)
		end
	end
	for _, input in INPUTS do
		collect(input)
	end
	table.sort(files)
	local parts = {}
	for _, path in files do
		table.insert(parts, path .. "\0" .. (string.gsub(fs.readFile(`{APP}/{path}`), "\r", "")) .. "\0")
	end
	local bundle = require("../packages/cli/src/report/bundle")
	if serde.hash("sha256", table.concat(parts)) ~= bundle.hash then
		print("\nreport app bundle failed: packages/cli/src/report/bundle.luau is older than packages/report-app.")
		print("Build it: cd packages/report-app && npm ci && npm run build")
		process.exit(1)
	end
end
step("sourcemap", "rojo", { "sourcemap", "packages/runtime/default.project.json", "--output", "sourcemap.json" })
step("types: runtime, plugin", "luau-lsp", {
	"analyze",
	"--platform=roblox",
	`--definitions={DEFINITIONS}`,
	"--sourcemap=sourcemap.json",
	"packages/runtime/src",
	"packages/plugin/src",
})
-- The runtime is checked above, against the Roblox API; here the files that run in Lune.
step("types: backstage, cli, tests, scripts", "luau-lsp", {
	"analyze",
	"--platform=standard",
	`--definitions={DEFINITIONS}`,
	"--ignore=packages/runtime/**",
	"packages/backstage/src",
	"packages/cli/src",
	"tests",
	".lune",
})
step("unit specs", "lune", { "run", "test" })
print("\nall checks passed")
