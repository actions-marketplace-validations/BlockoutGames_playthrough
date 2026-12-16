--!strict
-- lune run selftest [-- <test options>]
--
-- Builds the executable and runs `playthrough test` against the demo game in fixtures/demo:
-- Playthrough's own integration and end-to-end test. Needs Roblox Studio installed and signed
-- in. On Windows Studio runs out of sight; with `-- --headed` (and on macOS) its windows open, and
-- real mouse or keyboard input on them can disturb a test. Fails unless each level passed exactly
-- the tests the demo has.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

-- Passed tests per level in the demo; change these with the demo's specs.
local EXPECTED: { [string]: number } = { integration = 55, ["end-to-end"] = 35 }
local RESULTS = ".playthrough/selftest.json"

local function run(program: string, arguments: { string }, cwd: string?)
	local result = process.exec(program, arguments, { stdio = "inherit", cwd = cwd })
	if not result.ok then
		process.exit(result.code)
	end
end

run("lune", { "run", "bundle" })
-- Absolute: a program path is resolved from this folder, not from the child's cwd.
local executable = `{process.cwd}build/playthrough{if process.os == "windows" then ".exe" else ""}`
local arguments = { "test", "--json", RESULTS }
-- Options that run fewer tests than the demo has, and options whose next argument is a value.
local NARROWING =
	{ "--grep", "--test", "--last-failed", "--only-changed", "--shard", "--unit", "--integration", "--e2e" }
local VALUED = { "--workers", "--timeout", "--retries", "--studio", "--config", "--junit", "--report" }
local filtered = false
for _, value in process.args do
	if value ~= "--" then
		local previous = arguments[#arguments]
		filtered = filtered
			or table.find(NARROWING, value) ~= nil
			or (string.sub(value, 1, 1) ~= "-" and table.find(VALUED, previous) == nil)
		table.insert(arguments, value)
	end
end
run(executable, arguments, "fixtures/demo")

-- A filtered run has fewer tests than the demo, so only a full run is counted.
if not filtered then
	local passed: { [string]: number } = {}
	for _, file in serde.decode("json", fs.readFile(`fixtures/demo/{RESULTS}`)) do
		for _, test in file.tests do
			if test.status == "passed" then
				passed[file.kind] = (passed[file.kind] or 0) + 1
			end
		end
	end
	local wrong = false
	for kind, count in EXPECTED do
		local got = passed[kind] or 0
		print(`selftest: {kind} {got}/{count} passed`)
		wrong = wrong or got ~= count
	end
	if wrong then
		process.exit(1)
	end
end
