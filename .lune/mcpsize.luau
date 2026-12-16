--!strict
-- lune run mcpsize
--
-- What each MCP tool's answer costs an agent: the characters of the text it reads, from a real
-- `playthrough mcp` (run from source) on two projects. One is a copy of fixtures/demo in
-- build/mcpsize, with its saved survey, a made-up run history and unit specs that fail the ways
-- real ones do (a wrong value, a deep table, an error with its stack, one error in several tests,
-- a spec that does not load); the other is this repository and its own specs. No Studio starts.
-- Exits 1 when an answer is over its budget, so a change that makes a tool chattier shows.
-- `lune run mcpsize -- --show` prints each answer too.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local ROOT = (string.gsub(string.gsub(process.cwd, "\\", "/"), "/$", ""))
local MAIN = `{ROOT}/packages/cli/src/main.luau`
local DEMO = "build/mcpsize"

-- Characters an answer may take; the tools list is what every session reads before any call.
-- About 15% over what they took when last cut.
local BUDGET: { [string]: number } = {
	["tools/list"] = 9500,
	["demo list_tests"] = 1300,
	['demo list_tests {"files":["tests/unit"]}'] = 1200,
	['demo run_tests {"level":"unit"}'] = 1400,
	["demo last_results"] = 1350,
	['demo get_failure {"file":"Shop","test":"unknown item"}'] = 450,
	['demo get_failure {"file":"Shop","test":"potions"}'] = 600,
	['demo read_log {"path":".playthrough/mcp/run_tests.log"}'] = 1650,
	['demo rerun_failed {"level":"unit"}'] = 1400,
	["demo flaky_tests"] = 300,
	["demo survey_game"] = 700,
	["demo e2e_targets"] = 1800,
	['demo generate_survey_specs {"dryRun":true}'] = 480,
	["demo get_config"] = 1100,
	["demo doctor"] = 380,
	['demo generate_tests {"dryRun":true,"module":"src/Grade.luau"}'] = 470,
	['demo generate_tests {"dryRun":true,"module":"src/Shop.luau"}'] = 330,
	['demo run_tests {"coverage":true,"level":"unit"}'] = 1480,
	["demo coverage_gaps"] = 650,
	["repo list_tests"] = 4300,
	['repo run_tests {"files":["tests/cli/util"],"level":"unit"}'] = 800,
	["repo get_config"] = 1100,
	["repo doctor"] = 420,
	['repo generate_tests {"dryRun":true,"module":"packages/cli/src/util/glob.luau"}'] = 380,
}
local SHOW = table.find(process.args, "--show") ~= nil

local SHOP = [[
local Shop = {}
local prices = { sword = 10, shield = 15, potion = 3 }
function Shop.price(item: string): number
	local price = prices[item]
	if price == nil then
		error(`no item {item}`)
	end
	return price
end
function Shop.basket(items: { string }): { total: number, count: number }
	local total = 0
	for _, item in items do
		total += Shop.price(item)
	end
	return { total = total, count = #items }
end
function Shop.discount(total: number, member: boolean): number
	return if member and total > 20 then total * 0.9 else total
end
return Shop
]]

local SPEC = [[
--!strict
local Playthrough = require("../../DevPackages/Playthrough")
local Shop = require("../../src/Shop")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local inventory: { [string]: number }? = nil
local function stock(item: string): number
	assert(inventory, "the inventory is not set up: call Inventory.load first")
	return inventory[item]
end

return Playthrough.spec(function()
	describe("prices", function()
		test("a sword costs ten", function()
			expect(Shop.price("sword")).toBe(10)
		end)
		test("a shield costs twelve", function()
			expect(Shop.price("shield")).toBe(12)
		end)
		test("an unknown item has no price", function()
			expect(Shop.price("bow")).toBe(0)
		end)
	end)
	describe("baskets", function()
		test("adds up the items", function()
			expect(Shop.basket({ "sword", "potion" })).toEqual({ total = 13, count = 2 })
		end)
		test("counts every item", function()
			expect(Shop.basket({ "sword", "sword", "shield" })).toEqual({ total = 40, count = 3 })
		end)
		test("members get ten percent off over twenty", function()
			expect(Shop.discount(30, true)).toBe(27)
		end)
		test("others pay the full price", function()
			expect(Shop.discount(30, false)).toBe(30)
		end)
	end)
	describe("stock", function()
		test("swords are in stock", function()
			expect(stock("sword")).toBe(5)
		end)
		test("shields are in stock", function()
			expect(stock("shield")).toBe(2)
		end)
		test("potions are in stock", function()
			expect(stock("potion")).toBe(9)
		end)
	end)
	for index = 1, 12 do
		test(`price list entry {index} is a number`, function()
			expect(type(Shop.price("potion"))).toBe("number")
		end)
	end
end)
]]

-- A module no spec tests: generate_tests writes its tests and says what is left.
local GRADE = [[
local Grade = {}
function Grade.of(score: number): string
	if score >= 90 then
		return "A"
	elseif score >= 75 then
		return "B"
	elseif score < 0 then
		error("a score is 0 or more")
	end
	return "C"
end
function Grade.label(name: string, score: number): string
	if name == string.rep("ab", 3) then
		return "?"
	end
	return `{name}: {Grade.of(score)}`
end
return Grade
]]

local function setup()
	if fs.isDir(DEMO) then
		fs.removeDir(DEMO)
	end
	fs.copy("fixtures/demo", DEMO)
	fs.copy("packages/runtime/src", `{DEMO}/DevPackages/Playthrough`)
	fs.writeDir(`{DEMO}/tests/unit`)
	fs.writeFile(`{DEMO}/src/Shop.luau`, SHOP)
	fs.writeFile(`{DEMO}/src/Grade.luau`, GRADE)
	fs.writeFile(`{DEMO}/tests/unit/Shop.spec.luau`, SPEC)
	fs.writeFile(`{DEMO}/tests/unit/Broken.spec.luau`, "return Playthrough.spec(function()\n\ttest(\n")
	fs.writeDir(`{DEMO}/.playthrough/data`)
	fs.copy(`{DEMO}/survey.json`, `{DEMO}/.playthrough/survey.json`)
	-- 30 runs of 40 tests, three of them unsteady.
	local runs = {}
	for at = 1, 30 do
		local tests = {}
		for index = 1, 40 do
			local unsteady = index <= 3 and (at + index) % 4 == 0
			tests[`tests/unit/Shop.spec.luau › test {index}`] =
				{ status = if unsteady then (if index == 1 then "flaky" else "failed") else "passed", seconds = 0.01 }
		end
		table.insert(
			runs,
			{ at = at, seconds = 1, passed = 40, failed = 0, flaky = 0, skipped = 0, broken = 0, tests = tests }
		)
	end
	fs.writeFile(`{DEMO}/.playthrough/data/history.json`, serde.encode("json", { unit = runs }))
end

type Call = { name: string, arguments: { [string]: any }? }

-- Each call's answer size from one server in `folder`, in order.
local function serve(folder: string, cli: string, calls: { Call }): ({ number }, number)
	local lines = {
		serde.encode(
			"json",
			{ jsonrpc = "2.0", id = 0, method = "initialize", params = { protocolVersion = "2025-11-25" } }
		),
		serde.encode("json", { jsonrpc = "2.0", id = -1, method = "tools/list" }),
	}
	for index, call in calls do
		table.insert(
			lines,
			serde.encode("json", {
				jsonrpc = "2.0",
				id = index,
				method = "tools/call",
				params = { name = call.name, arguments = call.arguments or {} },
			})
		)
	end
	local child = process.create("lune", { "run", MAIN, "mcp" }, {
		cwd = folder,
		-- PLAYTHROUGH_MCP_CLI splits on spaces, so the CLI is named by a path without the root's.
		env = { PLAYTHROUGH_MCP_CLI = `lune run {cli}`, NO_COLOR = "1" },
	})
	child.stdin:write(table.concat(lines, "\n") .. "\n")
	child.stdin:close()
	local stdout = child.stdout:readToEnd()
	child:status()
	local sizes, listing = {}, 0
	for line in string.gmatch(stdout, "[^\n]+") do
		local message = serde.decode("json", line)
		if message.id == -1 then
			listing = #serde.encode("json", message.result.tools)
		elseif type(message.id) == "number" and message.id > 0 then
			local result = message.result or {}
			sizes[message.id] = if result.content then #result.content[1].text else -1
			if result.isError or SHOW then
				print(
					`--- {calls[message.id].name}{if result.isError then " (error)" else ""}\n{result.content[1].text}`
				)
			end
		end
	end
	return sizes, listing
end

setup()
local DEMO_CALLS: { Call } = {
	{ name = "list_tests" },
	{ name = "list_tests", arguments = { files = { "tests/unit" } } },
	{ name = "run_tests", arguments = { level = "unit" } },
	{ name = "last_results" },
	{ name = "get_failure", arguments = { file = "Shop", test = "unknown item" } },
	{ name = "get_failure", arguments = { file = "Shop", test = "potions" } },
	{ name = "read_log", arguments = { path = ".playthrough/mcp/run_tests.log" } },
	{ name = "rerun_failed", arguments = { level = "unit" } },
	{ name = "flaky_tests" },
	{ name = "survey_game" },
	{ name = "e2e_targets" },
	{ name = "generate_survey_specs", arguments = { dryRun = true } },
	{ name = "get_config" },
	{ name = "doctor" },
	{ name = "generate_tests", arguments = { module = "src/Grade.luau", dryRun = true } },
	{ name = "generate_tests", arguments = { module = "src/Shop.luau", dryRun = true } },
	{ name = "run_tests", arguments = { level = "unit", coverage = true } },
	{ name = "coverage_gaps" },
}
local REPO_CALLS: { Call } = {
	{ name = "list_tests" },
	{ name = "run_tests", arguments = { level = "unit", files = { "tests/cli/util" } } },
	{ name = "get_config" },
	{ name = "doctor" },
	{ name = "generate_tests", arguments = { module = "packages/cli/src/util/glob.luau", dryRun = true } },
}

local over = 0
local function report(project: string, calls: { Call }, sizes: { number })
	for index, call in calls do
		local label =
			`{project} {call.name}{if call.arguments then " " .. serde.encode("json", call.arguments) else ""}`
		local size = sizes[index] or -1
		local budget = BUDGET[label]
		local flag = if budget and size > budget then `  OVER {budget}` else ""
		if flag ~= "" then
			over += 1
		end
		print(string.format("%7d  %s%s", size, label, flag))
	end
end

local demoSizes, listing = serve(DEMO, "../../packages/cli/src/main.luau", DEMO_CALLS)
local repoSizes = serve(".", "packages/cli/src/main.luau", REPO_CALLS)
print(string.format("%7d  tools/list", listing))
if BUDGET["tools/list"] and listing > BUDGET["tools/list"] then
	over += 1
	print(`         OVER {BUDGET["tools/list"]}`)
end
report("demo", DEMO_CALLS, demoSizes)
report("repo", REPO_CALLS, repoSizes)
process.exit(if over > 0 then 1 else 0)
