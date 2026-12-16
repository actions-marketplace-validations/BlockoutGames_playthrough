--!strict
-- The commands that do not run specs in Studio: doctor, hooks, inspect, generate, list, mutate,
-- merge-reports, show-report, survey, serve and mcp, each on the fake OS (tests/cli/system.luau).
local Playthrough = require("../../../packages/runtime/src")
local system = require("../system")
local test, expect, describe, when = Playthrough.test, Playthrough.expect, Playthrough.describe, Playthrough.when

local machine = system.install("commands")
local args = require("../../../packages/cli/src/util/args")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local place = require("../../../packages/cli/src/studio/place")
place.WORK = `{machine.root}/work`

local COMMANDS = {}
for _, name in
	{
		"initialize",
		"doctor",
		"hooks",
		"inspect",
		"generate",
		"list",
		"mutate",
		"mergeReports",
		"showReport",
		"survey",
		"serve",
		"mcp",
	}
do
	COMMANDS[name] = (require :: any)(`../../../packages/cli/src/commands/{name}`)
end

-- Runs a command (by its module name) with these words: its exit code and what it printed.
local function playthrough(name: string, ...: string): (number, string)
	local command = COMMANDS[name]
	local code = command.run(args.parse({ command.name, ... }))
	return code, machine.output()
end

local function failure(name: string, ...: string): string
	local ok, problem = pcall(playthrough :: any, name, ...)
	expect(ok).toBe(false)
	machine.output()
	return tostring(problem)
end

local SHOP_SPEC = 'local Playthrough = require("../../../../../packages/runtime/src")\n'
	.. 'local Shop = require("../../src/Shop")\n'
	.. "return Playthrough.spec(function()\n"
	.. '\tPlaythrough.test("price is ten", function()\n'
	.. "\t\tPlaythrough.expect(Shop.price()).toBe(10)\n"
	.. "\tend)\n"
	.. "end)\n"

return Playthrough.spec(function()
	describe("doctor", function()
		test("lists what a run needs, and exits 2 for each thing missing", function()
			machine.installStudio()
			local config = machine.project(nil, { ["tests/unit/Shop.spec.luau"] = SHOP_SPEC })
			local code, out = playthrough("doctor", "--config", config)
			expect(code).toBe(0)
			expect(out).toContain(`ok    Roblox Studio at {machine.root}/LocalAppData`)
			expect(out).toContain("ok    rojo Rojo 7.4.4")
			expect(out).toContain(`ok    project {machine.root}/default.project.json`)
			expect(out).toContain("ok    1 unit spec file(s)")
			expect(out).toContain("ok    runtime from the project (packages/runtime/src)")
			expect(out).toContain("ready to run")
			-- On a CI runner: the desktop session and Rokit.
			code, out = playthrough("doctor", "--config", config, "--runner")
			expect(code).toBe(2)
			expect(out).toContain("ok    desktop session (Console)")
			expect(out).toContain("FAIL  rokit is not installed (the Playthrough runner kit's setup.ps1 installs it)")
			machine.programs.rokit = function()
				return system.result(true, "rokit 1.0.0")
			end
			machine.process.os = "macos"
			machine.programs.launchctl = function()
				return system.result(true, "Aqua\n")
			end
			code, out = playthrough("doctor", "--config", config, "--runner", "--studio", machine.installStudio())
			machine.process.os = "windows"
			expect(code).toBe(0)
			expect(out).toContain("ok    desktop session (Aqua)")
			expect(out).toContain("ok    rokit")
		end)

		test("a broken config, no Studio and no builder each fail with what to do", function()
			machine.write({ ["broken.toml"] = "runtime = [" })
			system.discard(`{machine.root}/LocalAppData`)
			local rojo = machine.programs.rojo
			machine.programs.rojo = nil
			local code, out = playthrough("doctor", "--config", `{machine.root}/broken.toml`)
			machine.programs.rojo = rojo
			expect(code).toBe(2)
			expect(out).toContain(`FAIL  {machine.root}/broken.toml is not valid TOML`)
			expect(out).toContain("FAIL  Roblox Studio was not found")
			expect(out).toContain("FAIL  rojo is not installed (rokit add rojo-rbx/rojo)")
			expect(out).toContain("problem(s)")
			machine.installStudio()
			local config = machine.project({ builder = "argon", runtime = `{machine.root}/Packages/Playthrough` })
			code, out = playthrough("doctor", "--config", config)
			expect(code).toBe(2)
			expect(out).toContain("FAIL  argon is not installed (rokit add argon-rbx/argon)")
			expect(out).toContain("FAIL  runtime built into playthrough dev (run playthrough init for editor types)")
		end)
	end)

	describe("hooks", function()
		test("install writes Playthrough's hooks, leaves others', and uninstall removes only its own", function()
			machine.programs.git = function()
				return system.result(true, `{machine.root}/git-hooks\n`)
			end
			machine.write({ ["git-hooks/pre-push"] = "#!/bin/sh\necho mine\n" })
			local code, out = playthrough("hooks", "install")
			expect(code).toBe(0)
			expect(out).toContain("pre-commit: installed")
			expect(out).toContain("pre-push: left as it is: someone else wrote it")
			expect(fs.readFile(`{machine.root}/git-hooks/pre-commit`)).toContain("# playthrough-hook")
			code, out = playthrough("hooks", "uninstall")
			expect(out).toContain("pre-commit: removed")
			expect(fs.isFile(`{machine.root}/git-hooks/pre-push`)).toBe(true)
			code, out = playthrough("hooks", "uninstall")
			expect(out).toBe("  no Playthrough hooks to remove")
		end)

		test("off Windows the hooks are made runnable; outside git, or without hooks, it says so", function()
			local made = {}
			machine.programs.git = function()
				return system.result(true, `{machine.root}/unix-hooks\n`)
			end
			machine.programs.chmod = function(arguments: { string })
				table.insert(made, arguments[2])
				return system.result(true)
			end
			machine.process.os = "linux"
			playthrough("hooks", "install")
			machine.process.os = "windows"
			expect(made).toContain(`{machine.root}/unix-hooks/pre-commit`)
			machine.programs.git = function()
				return system.result(false, "", "fatal: not a git repository")
			end
			expect(failure("hooks", "install")).toBe(
				"hooks install works in a git repository: git rev-parse found none here"
			)
			machine.chdir(machine.root)
			expect(failure("hooks", "install")).toBe(
				"this playthrough has no git hooks built in; build it with lune run bundle"
			)
		end)
	end)

	describe("inspect and generate", function()
		test("inspect shows a module's functions, which are tested, and its specs", function()
			machine.chdir(machine.root)
			machine.project(nil, { ["tests/unit/Shop.spec.luau"] = SHOP_SPEC })
			fs.writeFile("playthrough.toml", "")
			local code, out = playthrough("inspect", "src/Shop.luau")
			expect(code).toBe(0)
			expect(out).toContain("src/Shop.luau (Shop)")
			expect(out).toContain("  Shop.price(): number  line 2, untested")
			expect(out).toContain("specs: tests/unit/Shop.spec.luau")
			code, out = playthrough("inspect", "src/Shop.luau", "--json")
			expect(serde.decode("json", out).name).toBe("Shop")
			fs.writeFile("src/Empty.luau", "--!strict\nexport type Coins = number\nreturn {}\n")
			code, out = playthrough("inspect", "src/Empty.luau")
			expect(out).toContain("no exported functions found")
			expect(out).toContain("types: Coins")
			expect(out).toContain("specs: none require it")
			fs.writeFile("src/Untyped.luau", "local M = {}\nfunction M.add(a, b)\n\treturn a + b\nend\nreturn M\n")
			code, out = playthrough("inspect", "src/Untyped.luau")
			expect(out).toContain("Untyped.add(a, b)  line 2, untested")
			expect(failure("inspect")).toBe("inspect takes one module file: playthrough inspect src/shared/Prices.luau")
			expect(failure("inspect", "src/Nope.luau")).toBe("there is no module at src/Nope.luau")
		end)

		test("generate --static writes TODO tests for untested functions, once", function()
			machine.chdir(machine.root)
			machine.project()
			fs.writeFile("playthrough.toml", "")
			fs.writeFile(
				"src/Bag.luau",
				"local Bag = {}\nfunction Bag.add(item: string): boolean\n\treturn true\nend\nfunction Bag.count(): number\n\treturn 0\nend\nreturn Bag\n"
			)
			local code, out = playthrough("generate", "--static", "src/Bag.luau", "--dry-run")
			expect(code).toBe(0)
			expect(out).toContain("Bag.add")
			code, out = playthrough("generate", "--static", "src/Bag.luau", "--member", "add")
			expect(out).toMatch("^wrote tests/unit/Bag%.spec%.luau: %d+ tests for add")
			code, out = playthrough("generate", "--static", "src/Bag.luau", "--json")
			local report = serde.decode("json", out)
			expect(report.exists).toBe(true)
			expect(report.written).toBe(true)
			code, out = playthrough("generate", "--static", "src/Bag.luau")
			expect(out).toContain("every function of src/Bag.luau is tested already")
			-- A spec where discovery does not look (a dot folder) is still the one generate adds to.
			fs.writeDir("src/.secret")
			fs.writeDir("tests/unit/.secret")
			fs.writeFile(
				"src/.secret/Key.luau",
				"local Key = {}\nfunction Key.open(): boolean\n\treturn true\nend\nreturn Key\n"
			)
			fs.writeFile("tests/unit/.secret/Key.spec.luau", "return 1\n")
			code, out = playthrough("generate", "--static", "src/.secret/Key.luau", "--json")
			expect(code).toBe(1)
			report = serde.decode("json", out)
			expect(report.exists).toBe(true)
			expect(report.problem).toBe(
				"tests/unit/.secret/Key.spec.luau is not a Playthrough spec (Playthrough.spec(...)); add the tests by hand"
			)
			fs.writeFile("src/None.luau", "return {}\n")
			code, out = playthrough("generate", "--static", "src/None.luau")
			expect(out).toBe("src/None.luau exports no functions to test")
			fs.writeFile("src/Odd.luau", "local Odd = {}\nfunction Odd.one(): number\n\treturn 1\nend\nreturn Odd\n")
			fs.writeFile("tests/unit/Odd.spec.luau", "return 1\n")
			expect(failure("generate", "--static", "src/Odd.luau")).toBe(
				"tests/unit/Odd.spec.luau is not a Playthrough spec (Playthrough.spec(...)); add the tests by hand"
			)
			expect(failure("generate", "src/Bag.luau", "--level", "e2e")).toBe("--level takes unit or integration")
			expect(failure("generate", "src/Bag.luau", "--member", "nope")).toBe(
				"src/Bag.luau exports no function named nope"
			)
		end)

		test("generate runs the module and writes what each call did", function()
			local config = machine.project()
			local module = `{machine.root}/src/Shop.luau`
			local code, out = playthrough("generate", module, "--config", config, "--dry-run")
			expect(code).toBe(0)
			expect(out).toContain('test("price() returns 10", function()\n\t\texpect(Shop.price()).toBe(10)\n\tend)')
			code, out = playthrough("generate", module, "--config", config)
			expect(out).toContain("tests for price")
			expect(out).toContain("Each test expects what the module does today: review them")
			-- What it finds and leaves out is said, and in the JSON.
			fs.writeFile(
				`{machine.root}/src/Loop.luau`,
				"local Loop = {}\nfunction Loop.spin(): number\n\twhile true do\n\tend\nend\n"
					.. 'function Loop.here(): string\n\treturn require("@lune/process").cwd\nend\n'
					.. "function Loop.same(value: number): number\n\treturn value * 1\nend\nreturn Loop\n"
			)
			code, out = playthrough("generate", `{machine.root}/src/Loop.luau`, "--config", config)
			expect(out).toContain(
				"findings 1 (calls that crashed or never finished):\n  Loop.spin() never finished: playthrough: stopped, a loop ran too long"
			)
			expect(out).toContain("left out: Loop.here(): what it gives holds this machine's folders")
			expect(out).toContain("lines 0% -> ")
			expect(out).toContain("  line 10: * -> / in `return value * 1`")
			code, out = playthrough("generate", `{machine.root}/src/Loop.luau`, "--config", config, "--json")
			local report = serde.decode("json", out)
			expect(#report.findings).toBe(1)
			expect(#report.dropped).toBe(1)
		end)
	end)

	describe("list and mutate", function()
		test("list prints every spec and its tests as JSON, with the file's level", function()
			local config = machine.project(nil, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC,
				["tests/e2e/Join.spec.luau"] = machine.spec(),
			})
			local code, out = playthrough("list", "--config", config)
			expect(code).toBe(0)
			local listed = serde.decode("json", out)
			expect(listed.files[1].kind).toBe("e2e")
			expect(listed.files[2].tests[1].name).toBe("price is ten")
		end)

		test("what a spec prints while it loads goes to stderr, so list's output stays JSON", function()
			local config = machine.project(nil, {
				["tests/unit/Loud.spec.luau"] = 'print("loading", 1)\nwarn("careful")\n' .. SHOP_SPEC,
			})
			table.clear(machine.stderr)
			local code, out = playthrough("list", "--config", config)
			expect(code).toBe(0)
			expect(serde.decode("json", out).files[1].tests[1].name).toBe("price is ten")
			expect(machine.stderr).toEqual({ "loading 1\n", "careful\n" })
		end)

		test("mutate lists the bugs no spec caught, and holds the score to --min-score", function()
			local config = machine.project(nil, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC,
				["src/Weak.luau"] = "return { big = function(n: number) return n > 5 end }\n",
				["tests/unit/Weak.spec.luau"] = SHOP_SPEC:gsub("Shop", "Weak")
					:gsub("price%(%)%).toBe%(10%)", "big(10)).toBe(true)"),
				["src/Loop.luau"] = "return { count = function() local i = 0 while i < 3 do i += 1 end return i end }\n",
				["tests/unit/Loop.spec.luau"] = SHOP_SPEC:gsub("Shop", "Loop")
					:gsub("price%(%)%).toBe%(10%)", "count()).toBe(3)"),
				["src/Load.luau"] = "local LIMIT = 5\nassert(LIMIT == 5)\nreturn { limit = function() return LIMIT end }\n",
				["tests/unit/Load.spec.luau"] = SHOP_SPEC:gsub("Shop", "Load")
					:gsub("price%(%)%).toBe%(10%)", "limit()).toBe(5)"),
				["src/Neg.luau"] = "return { neg = function() return -1 end }\n",
				["tests/unit/Neg.spec.luau"] = SHOP_SPEC:gsub("Shop", "Neg")
					:gsub("price%(%)%).toBe%(10%)", "neg()).toBe(-1)"),
				["src/Lonely.luau"] = "return { one = function() return 1 end }\n",
				-- a spec whose helper builds the path names no module: the run finds it loads one
				["src/Hidden.luau"] = "return { two = function() return 1 + 1 end }\n",
				["tests/unit/Built.spec.luau"] = SHOP_SPEC:gsub('"../../src/Shop"', '"../../src/" .. "Hid" .. "den"')
					:gsub("price%(%)%).toBe%(10%)", "two()).toBe(2)"),
				["src/Broken.luau"] = "return { two = function() return 2 end }\n",
				["tests/unit/Broken.spec.luau"] = SHOP_SPEC:gsub("Shop", "Broken")
					:gsub("price%(%)%).toBe%(10%)", "two()).toBe(3)"),
			})
			local code, out = playthrough("mutate", "--config", config, `{machine.root}/src/Shop.luau`)
			expect(code).toBe(0)
			expect(out).toContain("mutants caught")
			expect(out).toContain("Mutation score: 100%")
			code, out = playthrough("mutate", "--config", config, `{machine.root}/src`, "--min-score", "100")
			expect(code).toBe(1)
			expect(out).toContain("src/Loop.luau: 2 of 2 mutants caught (100%)")
			expect(out).toContain("  (1 more did not compile and were left out)")
			expect(out).toContain("src/Load.luau: 1 of 1 mutants caught (100%)")
			expect(out).toContain("src/Hidden.luau: 1 of 1 mutants caught (100%) by")
			expect(out).toContain("tests/unit/Built.spec.luau\n")
			expect(out).toContain("line 1: > → >= survived    return { big = function(n: number) return n > 5 end }")
			expect(out).toContain("src/Lonely.luau: no unit spec requires it, so nothing can catch a mutant")
			expect(out).toContain("src/Broken.luau: its unit specs fail without a mutant; make them pass first")
			expect(out).toContain("below --min-score 100")
			code, out = playthrough("mutate", "--config", config, `{machine.root}/src/Lonely.luau`)
			expect(code).toBe(1)
			expect(failure("mutate", "--config", config)).toBe(
				"mutate takes the modules to mutate: playthrough mutate src/shared/Prices.luau"
			)
			expect(failure("mutate", "--config", config, "nowhere")).toBe("there is no module or folder at nowhere")
		end)
	end)

	describe("reports", function()
		test("merge-reports joins runs of each kind and checks the minimums on the whole", function()
			local config = machine.project({ coverage = { enabled = true, lines = 100 } }, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC,
				["src/Lonely.luau"] = "local x = 1\nreturn x\n",
			})
			local testCommand = require("../../../packages/cli/src/commands/test")
			testCommand.run(args.parse({ "test", "--config", config, "--report", `{machine.root}/shard-1` }))
			machine.output()
			local code, out = playthrough("mergeReports", "--config", config, `{machine.root}/shard-1`)
			expect(code).toBe(1)
			expect(out).toContain("unit: Line coverage 66.7% is below 100%")
			expect(out).toContain("unit: 1 report, 1 passed, 0 flaky, 0 failed, 0 skipped")
			expect(out).toContain(`Wrote {machine.root}/report/index.html`)
			machine.write({ ["combine.toml"] = fs.readFile(config) .. "" })
			local combined = machine.project({ coverage = { enabled = true, lines = 100, combine = true } })
			code, out = playthrough("mergeReports", "--config", combined, `{machine.root}/shard-1`)
			expect(out).toContain("all levels: 66.67% of lines")
			expect(out).toContain("all levels: Line coverage 66.7% is below 100%")
			expect(failure("mergeReports", "--config", config)).toBe(
				"name the reports to merge: playthrough merge-reports shard-1 shard-2"
			)
			expect(failure("mergeReports", "--config", config, `{machine.root}/src`)).toContain("no report data in")
		end)

		test("merge-reports with [coverage] combine and no coverage in the runs checks no minimums", function()
			local config = machine.project({ coverage = { combine = true, lines = 100 } }, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC,
			})
			local testCommand = require("../../../packages/cli/src/commands/test")
			testCommand.run(args.parse({ "test", "--config", config, "--report", `{machine.root}/plain` }))
			machine.output()
			local code, out = playthrough("mergeReports", "--config", config, `{machine.root}/plain`)
			expect(code).toBe(0)
			expect(out).never.toContain("all levels:")
		end)

		test("on GitHub Actions a run annotates each failure and writes the job summary", function()
			local config = machine.project(nil, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC:gsub("toBe%(10%)", "toBe(11)"),
			})
			machine.process.env.GITHUB_ACTIONS = "true"
			machine.process.env.GITHUB_STEP_SUMMARY = `{machine.root}/summary.md`
			local testCommand = require("../../../packages/cli/src/commands/test")
			local code = testCommand.run(args.parse({ "test", "--config", config }))
			machine.process.env.GITHUB_ACTIONS = nil
			machine.process.env.GITHUB_STEP_SUMMARY = nil
			expect(code).toBe(1)
			expect(machine.output()).toMatch("::error file=[^\n]*Shop%.spec%.luau")
			expect(fs.readFile(`{machine.root}/summary.md`)).toContain("price is ten")
		end)

		test("show-report opens the report in the browser, or says where it is", function()
			local config = machine.project()
			system.discard(`{machine.root}/report`)
			expect(failure("showReport", "--config", config)).toBe(
				`there is no report at {machine.root}/report/index.html: run playthrough run or playthrough test first`
			)
			machine.write({ ["report/index.html"] = "<html></html>" })
			local code, out = playthrough("showReport", "--config", config)
			expect(code).toBe(0)
			expect(out).toMatch("^Could not open a browser; open .*index%.html yourself%.$")
			local opened = {}
			machine.programs.rundll32 = function(arguments: { string })
				table.insert(opened, arguments[2])
				return system.result(true)
			end
			code, out = playthrough("showReport", `{machine.root}/report`)
			expect(out).toMatch("^Opened .*index%.html$")
			expect(opened[1]).toMatch("\\report\\index%.html$")
		end)
	end)

	describe("survey", function()
		test("prints what the game has, as JSON too, and writes specs from it", function()
			local survey = Playthrough.spy("packages/cli/src/survey/survey.luau")
			local found = {
				version = 1,
				at = 0,
				project = "default.project.json",
				remotes = {},
				prompts = {},
				clickDetectors = {},
				guis = {},
				dataStores = {},
				modules = {},
				tools = {},
				spawns = {},
				starterGuis = {},
			}
			when(survey.run, expect.anything(), expect.anything()).returns(found)
			local surveyCommand = require("../../../packages/cli/src/commands/survey")
			local config = machine.project()
			machine.installStudio()
			local code =
				surveyCommand.run(args.parse({ "survey", "--config", config, "--json", `{machine.root}/survey.json` }))
			expect(code).toBe(0)
			expect(serde.decode("json", fs.readFile(`{machine.root}/survey.json`)).version).toBe(1)
			expect(machine.output()).toContain("Survey: ")
			table.clear(machine.stderr)
			surveyCommand.run(args.parse({ "survey", "--config", config, "--json", "-", "--targets" }))
			expect(table.concat(machine.stderr)).toContain("Survey: ")
			expect(machine.output()).toMatch("^{")
			when(survey.load, expect.anything()).returns(found)
			surveyCommand.run(args.parse({ "survey", "--config", config, "--cached", "--dry-run" }))
			expect(machine.output()).toContain("Would write:")
			surveyCommand.run(args.parse({ "survey", "--config", config, "--cached", "--write" }))
			expect(machine.output()).toContain("Specs:")
			when(survey.load, expect.anything()).returns(nil)
			local ok, problem = pcall(surveyCommand.run, args.parse({ "survey", "--config", config, "--cached" }))
			expect(ok).toBe(false)
			expect(tostring(problem)).toContain("no saved survey at")
		end)
	end)

	describe("survey in Studio", function()
		local function survey(...: string): (boolean, string)
			local surveyCommand = require("../../../packages/cli/src/commands/survey")
			local places = require("../../../packages/cli/src/studio/place")
			places.WORK = place.WORK
			local ok, problem = pcall(surveyCommand.run, args.parse({ "survey", "--config", machine.project(), ... }))
			local out = machine.output()
			return ok, if ok then out else tostring(problem)
		end

		test("runs one session in Studio and saves what the game has", function()
			machine.installStudio()
			machine.studio.answer = function(request: any): any
				local world = { remotes = { { path = { "ReplicatedStorage", "Buy" }, class = "RemoteEvent" } } }
				return {
					result = { file = request.file, tests = {}, logs = {}, seconds = 1, survey = { world = world } },
				}
			end
			local ok, out = survey("--keep")
			machine.studio.answer = system.passed
			expect(ok).toBe(true)
			expect(out).toContain(`Building the test place from {machine.root}/default.project.json...`)
			expect(out).toContain("Buy (RemoteEvent)")
			expect(serde.decode("json", fs.readFile(`{machine.root}/report/survey.json`)).remotes[1].class).toBe(
				"RemoteEvent"
			)
			local kept = false
			for _, name in fs.readDir(place.WORK) do
				kept = kept or string.match(name, "^survey%-log%-%d+%.txt$") ~= nil
			end
			expect(kept).toBe(true)
		end)

		test("a survey that fails, crashes or runs too long says why", function()
			machine.installStudio()
			machine.studio.answer = function(request: any): any
				return { result = { file = request.file, tests = {}, logs = {}, seconds = 1, error = "the game broke" } }
			end
			local _, problem = survey()
			expect(problem).toBe("the survey did not run: the game broke")
			machine.studio.answer = function(): any
				return { outcome = "crash" }
			end
			_, problem = survey()
			expect(problem).toMatch(
				"^the survey did not run: Studio exited %(code 1%) without a survey; run with %-%-keep and read .*/survey%-log%-%d+%.txt$"
			)
			machine.studio.answer = function(): any
				return { outcome = "hang" }
			end
			local surveys = require("../../../packages/cli/src/survey/survey")
			local limit = surveys.TIMEOUT
			surveys.TIMEOUT = 0.3
			_, problem = survey()
			surveys.TIMEOUT = limit
			machine.studio.answer = system.passed
			expect(problem).toMatch("^the survey did not run: Studio did not finish within 0%.3s")
		end)
	end)

	describe("serve", function()
		test("answers the Studio plugin: results, the report, files, coverage", function()
			local opened = {}
			machine.programs.code = function(arguments: { string })
				table.insert(opened, arguments[2])
				return system.result(true)
			end
			machine.programs.rundll32 = function()
				return system.result(true)
			end
			local config = machine.project({ coverage = { enabled = true } }, {
				["tests/e2e/Join.spec.luau"] = machine.spec(),
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC,
				["src/Lonely.luau"] = "local x = 1\nreturn x\n",
				["src/Alone.luau"] = "local x = 1\nreturn x\n",
			})
			system.discard(`{machine.root}/report`)
			local problems = {}
			local thread = task.spawn(function()
				local ok, problem =
					pcall(COMMANDS.serve.run, args.parse({ "serve", "--config", config, "--port", "34990" }))
				table.insert(problems, if ok then "returned" else problem)
			end)
			-- File reads yield, so the server is up a moment after the command starts.
			while not machine.servers[34990] and #problems == 0 do
				task.wait()
			end
			expect(problems).toEqual({})
			local server = machine.servers[34990]
			local function post(path: string, body: any): (number, any)
				local response = server.handleRequest({
					method = "POST",
					path = path,
					body = serde.encode("json", body),
					query = {},
					headers = { ["x-playthrough"] = "1" },
				})
				return response.status, serde.decode("json", response.body)
			end
			local started = machine.output()
			expect(started).toContain("Playthrough serve · localhost:34990")
			expect(started).toContain("Waiting for the Studio plugin")
			server.handleRequest({ method = "GET", path = "/api/info", query = {}, headers = {} })
			expect(machine.output()).toContain("● Studio connected")
			local function coverage(): any
				local response =
					server.handleRequest({ method = "GET", path = "/api/coverage", query = {}, headers = {} })
				return serde.decode("json", response.body)
			end
			expect(coverage()).toEqual({ files = {} })
			-- The plugin's coverage view shows the last run measured, the least covered file first.
			local testCommand = require("../../../packages/cli/src/commands/test")
			testCommand.run(args.parse({ "test", "--config", config, "--unit" }))
			machine.output()
			local measured = coverage()
			expect(measured.files[1].file).toMatch("src/Alone%.luau$")
			expect(measured.files[2].file).toMatch("src/Lonely%.luau$")
			expect(measured.files[3].percent).toBe(100)
			local result = system.passed({ file = `{machine.root}/tests/e2e/Join.spec.luau` }).result
			expect(post("/api/results", result)).toBe(200)
			expect(post("/api/results", result)).toBe(200)
			local _, finished = post("/api/finish", { seconds = 1 })
			expect(finished.report).toBe(`{machine.root}/report/index.html`)
			-- One run: its header, the file's line once (sent twice, the second replaces it), then the totals.
			local run = machine.output()
			expect(run).toContain("▶ running in Studio")
			expect(run).toContain("1 passed")
			expect(run).toContain("Report: ")
			local _, again = post("/api/finish", { seconds = 1 })
			expect(again.report).toBeNil()
			expect(post("/api/open", { file = "src/Shop.luau", line = 2 })).toBe(200)
			expect(opened[1]).toMatch("Shop%.luau:2$")
			expect(post("/api/show-report", {})).toBe(200)
			-- Watch mode: a save shows up as a change within a second or so.
			fs.writeFile(`{machine.root}/src/Saved.luau`, "return nil\n")
			local changes =
				server.handleRequest({ method = "GET", path = "/api/changes", query = { since = "0" }, headers = {} })
			expect(changes.status).toBe(200)
			expect(serde.decode("json", changes.body).files[1]).toMatch("src/Saved%.luau$")
			local watched = machine.output()
			expect(watched).toContain("● Studio is watching")
			expect(watched).toMatch("↻ changed [^\n]*src/Saved%.luau")
			-- Nothing asked for two minutes: the plugin stopped watching.
			local wait = Playthrough.mocked(machine.task.wait)
			local waits = wait.getMockImplementation()
			wait.mockImplementation(function(): number
				task.wait()
				return 1
			end)
			local said = ""
			for _ = 1, 5000 do
				said ..= machine.output()
				if string.find(said, "stopped watching") then
					break
				end
				task.wait()
			end
			wait.mockImplementation(waits)
			expect(said).toContain("Studio stopped watching")
			-- Stopped, serve leaves nothing running: no watcher still scanning (and holding on to
			-- everything the run loaded).
			task.cancel(thread)
			Playthrough.mocked(machine.fs.isDir).mockClear()
			task.wait(1.5)
			expect(machine.fs.isDir).toHaveBeenCalledTimes(0)
		end)
	end)

	describe("mcp", function()
		test("answers JSON-RPC from stdin, running playthrough as a child for its tools", function()
			local ran = {}
			machine.programs.lune = function(arguments: { string }, options: any)
				table.insert(ran, { arguments = arguments, env = options.env })
				return { ok = true, code = 0, stdout = "1 passed", stderr = "" }
			end
			machine.process.env.PLAYTHROUGH_MCP_CLI = "lune run packages/cli/src/main.luau"
			local config = machine.project()
			machine.input = {
				'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n',
				"\n",
				'{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"doctor","arguments":{}}}\n',
				'{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_config","arguments":{}}}\n',
				'{"jsonrpc":"1.0","id":5,"method":"tools/list"}\n',
				'{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"run_tests","arguments":"all"}}\n',
				'{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"run_tests","arguments":{"level":"all"}}}\n',
				'{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"run_tests","arguments":{"files":["Shop",3]}}}\n',
			}
			table.clear(machine.stdout)
			table.clear(machine.stderr)
			local code = COMMANDS.mcp.run(args.parse({ "mcp", "--config", config }))
			machine.process.env.PLAYTHROUGH_MCP_CLI = nil
			expect(code).toBe(0)
			expect(table.concat(machine.stderr)).toMatch(
				"^playthrough mcp dev: %d+ tools, reading JSON%-RPC from stdin"
			)
			local answers = table.concat(machine.stdout)
			expect(#machine.stdout).toBe(7)
			expect(answers).toContain(`project = {machine.root}/default.project.json*`)
			expect(answers).toContain("not a JSON-RPC 2.0 request")
			expect(answers).toContain("arguments must be an object")
			expect(answers).toContain("level must be one of unit, integration, e2e")
			expect(answers).toContain("files must be a list of strings")
			expect(serde.decode("json", machine.stdout[1]).result.serverInfo.name).toBe("playthrough")
			expect(ran[1].arguments).toEqual({ "run", "packages/cli/src/main.luau", "doctor", `--config={config}` })
			expect(ran[1].env.NO_COLOR).toBe("1")
			expect(fs.readFile(`{machine.root}/report/mcp/doctor.log`)).toBe("1 passed")
			-- A command line that does not start is the tool's answer, not the server's end.
			machine.input = {
				'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n',
				'{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"doctor","arguments":{}}}\n',
			}
			table.clear(machine.stdout)
			COMMANDS.mcp.run(args.parse({ "mcp", "--config", config }))
			expect(machine.stdout[2]).toContain('"text":"not ready: 0 checks passed"')
			expect(fs.readFile(`{machine.root}/report/mcp/doctor.log`)).toBe(
				"could not start playthrough: program not found"
			)
		end)
	end)

	describe("init", function()
		local function fresh()
			local folder = `{machine.root}/fresh`
			system.discard(folder)
			fs.writeDir(folder)
			machine.chdir(folder)
		end

		test("writes the config, an empty game and a spec per level, and leaves what is there", function()
			fresh()
			fs.writeFile(".gitignore", "node_modules")
			fs.writeDir(".claude/skills")
			local code, out = playthrough("initialize")
			expect(code).toBe(0)
			expect(out).toContain("wrote playthrough.toml")
			expect(out).toContain("wrote default.project.json")
			expect(out).toContain("not written: this development build has no runtime built in")
			expect(out).toContain("wrote tests/unit/Example.spec.luau")
			expect(out).toContain("added /.playthrough/ to .gitignore")
			expect(out).toContain(
				".claude/skills/playthrough/SKILL.md not written: this development build has no skill built in"
			)
			expect(out).toContain("next: playthrough doctor, then playthrough test")
			expect(fs.readFile(".gitignore")).toBe("node_modules\n/.playthrough/\n")
			-- Run again over a broken config and another project file, nothing is written over.
			system.discard(`{machine.root}/fresh/.claude`)
			fs.writeFile("playthrough.toml", "runtime = [")
			fs.removeFile("default.project.json")
			fs.writeFile("game.project.json", "{}")
			code, out = playthrough("initialize")
			expect(out).toContain("playthrough.toml already exists; left as it is")
			expect(out).toContain("; the rest uses the defaults")
			expect(out).toContain(
				"no default.project.json: set project in playthrough.toml to your Rojo project (game.project.json)"
			)
			expect(out).toContain("tests/unit/Example.spec.luau already exists; left as it is")
			expect(fs.readFile(".gitignore")).toBe("node_modules\n/.playthrough/\n")
			-- The rule written another way is not added twice.
			fs.writeFile(".gitignore", "node_modules\r\n.playthrough/\r\n")
			playthrough("initialize")
			expect(fs.readFile(".gitignore")).toBe("node_modules\r\n.playthrough/\r\n")
			-- A runtime the project installed itself is its own; specs found by a glob get the
			-- example in the level's default folder.
			fs.writeFile("playthrough.toml", 'runtime = "Packages/Playthrough"\n[unit]\nspecs = "**/*.unit.luau"\n')
			fs.writeDir("Packages/Playthrough")
			code, out = playthrough("initialize")
			expect(out).toContain("Packages/Playthrough is the project's own runtime (a Wally install); left as it is")
			expect(out).toMatch("wrote tests/unit/Example%.%a+%.luau")
		end)

		test("a bundled playthrough writes its runtime, skill and hooks, and keeps them up to date", function()
			Playthrough.mock("packages/cli/src/embedded.luau", {
				version = "9.9.9",
				runtime = { ["init.luau"] = "return {}\n" },
				skill = "# skill\n",
				hooks = { ["pre-commit"] = "#!/bin/sh\n# playthrough-hook\nlune run check\n" },
			})
			local initialize = require("../../../packages/cli/src/commands/initialize")
			local doctor = require("../../../packages/cli/src/commands/doctor")
			local hooks = require("../../../packages/cli/src/commands/hooks")
			fresh()
			fs.writeDir(".agents/skills")
			initialize.run(args.parse({ "init" }))
			local out = machine.output()
			expect(out).toMatch("wrote (%S+) %(the runtime, playthrough 9%.9%.9%)")
			expect(out).toContain("wrote .agents/skills/playthrough/SKILL.md (the agent skill, playthrough 9.9.9)")
			expect(fs.readFile(".agents/skills/playthrough/SKILL.md")).toMatch("^# skill\n\n<!%-%- playthrough init")
			local runtime = string.match(out, "wrote (%S+) %(the runtime") :: string
			initialize.run(args.parse({ "init", "--runtime" }))
			expect(machine.output()).toBe(`{runtime} is up to date`)
			initialize.run(args.parse({ "init" }))
			expect(machine.output()).toContain(".agents/skills/playthrough/SKILL.md is up to date")
			doctor.run(args.parse({ "doctor" }))
			expect(machine.output()).toContain(
				`ok    runtime built into playthrough 9.9.9 (editor types from {runtime})`
			)
			fs.writeFile(`{runtime}/init.luau`, "return 1\n")
			doctor.run(args.parse({ "doctor" }))
			expect(machine.output()).toContain(
				`runtime built into playthrough 9.9.9 ({runtime} differs from it: run playthrough init to update the editor's types)`
			)
			initialize.run(args.parse({ "init", "--runtime" }))
			expect(machine.output()).toBe(`updated {runtime} (the runtime, playthrough 9.9.9)`)
			machine.programs.git = function()
				return system.result(true, ".git/hooks\n")
			end
			hooks.run(args.parse({ "hooks", "install" }))
			machine.output()
			expect(fs.readFile(".git/hooks/pre-commit")).toContain("lune run check")
		end)
	end)

	describe("init for AI agents", function()
		local agents = require("../../../packages/cli/src/util/agents")
		local function fresh()
			local folder = `{machine.root}/agents`
			system.discard(folder)
			fs.writeDir(folder)
			machine.chdir(folder)
		end

		test("a fresh project gets the skill, the MCP server, instructions and the extension", function()
			fresh()
			agents.install("# skill\n", "1.0.0")
			expect(machine.output()).toBe(table.concat({
				"wrote .agents/skills/playthrough/SKILL.md (the agent skill, playthrough 1.0.0)",
				"wrote .claude/skills/playthrough/SKILL.md (the agent skill, playthrough 1.0.0)",
				"wrote .mcp.json (the playthrough MCP server)",
				"wrote .vscode/mcp.json (the playthrough MCP server)",
				"wrote AGENTS.md (tells agents to use Playthrough)",
				"wrote .vscode/extensions.json (the Playthrough extension)",
			}, "\n"))
			expect(serde.decode("json", fs.readFile(".mcp.json"))).toEqual({
				mcpServers = { playthrough = { type = "stdio", command = "playthrough", args = { "mcp" } } },
			})
			expect(serde.decode("json", fs.readFile(".vscode/mcp.json")).servers.playthrough.command).toBe(
				"playthrough"
			)
			expect(serde.decode("json", fs.readFile(".vscode/extensions.json"))).toEqual({
				recommendations = { "blockoutgames.playthrough" },
			})
			expect(fs.readFile("AGENTS.md")).toContain("load the `playthrough` skill")
			expect(fs.isDir(".cursor")).toBe(false)
			-- Again: nothing changes, and each step says so.
			agents.install("# skill\n", "1.0.0")
			expect(machine.output()).toBe(table.concat({
				".agents/skills/playthrough/SKILL.md is up to date",
				".claude/skills/playthrough/SKILL.md is up to date",
				".mcp.json already has the playthrough MCP server",
				".vscode/mcp.json already has the playthrough MCP server",
				"AGENTS.md already tells agents to use Playthrough",
				".vscode/extensions.json already has the Playthrough extension",
			}, "\n"))
			for _, check in agents.check("# skill\n") do
				expect(check.ok).toBe(true)
			end
			-- A new Playthrough brings a new skill: init's own copies follow it.
			agents.install("# skill 2\n", "1.1.0")
			expect(machine.output()).toContain(
				"updated .claude/skills/playthrough/SKILL.md (the agent skill, playthrough 1.1.0)"
			)
		end)

		test("a project's own files keep everything in them, and broken ones are left alone", function()
			fresh()
			fs.writeDir(".claude/skills/playthrough")
			fs.writeFile(".claude/skills/playthrough/SKILL.md", "# my own notes\n")
			fs.writeFile(".mcp.json", '{\n\t"mcpServers": {\n\t\t"other": { "command": "other" }\n\t}\n}\n')
			fs.writeDir(".vscode")
			fs.writeFile(".vscode/mcp.json", '{\n\t// mine\n\t"servers": {}\n}\n')
			fs.writeFile(".vscode/extensions.json", '{ "unwantedRecommendations": [] }')
			fs.writeDir(".cursor")
			fs.writeFile(".cursor/mcp.json", '{ "mcpServers": ')
			fs.writeFile("CLAUDE.md", "# Game\n\n<!-- playthrough:start -->old<!-- playthrough:end -->\n\nMore.\n")
			agents.install("# skill\n", "1.0.0")
			local out = machine.output()
			expect(out).toContain(
				".claude/skills/playthrough/SKILL.md was edited; left as it is (delete it and run playthrough init --agents for the current skill)"
			)
			expect(out).toContain("added the playthrough MCP server to .mcp.json")
			expect(out).toContain(
				'.cursor/mcp.json is not JSON with "mcpServers" at its top; left as it is (add the playthrough MCP server by hand: docs/tools/ai.md)'
			)
			expect(out).toContain("added the playthrough MCP server to .vscode/mcp.json")
			expect(out).toContain("updated the Playthrough block in CLAUDE.md")
			expect(out).toContain("added the Playthrough extension to .vscode/extensions.json")
			expect(fs.readFile(".claude/skills/playthrough/SKILL.md")).toBe("# my own notes\n")
			expect(fs.readFile(".mcp.json")).toBe(
				'{\n\t"mcpServers": {\n\t\t"playthrough": { "type": "stdio", "command": "playthrough", "args": ["mcp"] },\n\t\t"other": { "command": "other" }\n\t}\n}\n'
			)
			expect(fs.readFile(".vscode/mcp.json")).toBe(
				'{\n\t// mine\n\t"servers": {"playthrough": { "type": "stdio", "command": "playthrough", "args": ["mcp"] }}\n}\n'
			)
			expect(fs.readFile(".cursor/mcp.json")).toBe('{ "mcpServers": ')
			expect(fs.readFile(".vscode/extensions.json")).toBe(
				'{ "recommendations": [ "blockoutgames.playthrough" ], "unwantedRecommendations": [] }'
			)
			local claude = fs.readFile("CLAUDE.md")
			expect(claude).toMatch("^# Game\n\n<!%-%- playthrough:start %-%->\n## Tests: Playthrough\n")
			expect(claude).toMatch("<!%-%- playthrough:end %-%->\n\nMore%.\n$")
			expect(fs.isFile("AGENTS.md")).toBe(false)
			-- Doctor names what is not as init leaves it, with the command that fixes it.
			fs.writeFile("AGENTS.md", "Be nice.")
			local lines = {}
			for _, check in agents.check("# skill\n") do
				table.insert(lines, `{check.ok} {check.text}`)
			end
			expect(lines).toEqual({
				"true agent skill .agents/skills/playthrough/SKILL.md",
				"true agent skill .claude/skills/playthrough/SKILL.md (edited, so init no longer updates it)",
				"true MCP server in .mcp.json",
				"true MCP server in .vscode/mcp.json",
				"false no playthrough MCP server in .cursor/mcp.json (playthrough init --agents)",
				"false AGENTS.md does not mention Playthrough (playthrough init --agents)",
				"true agent instructions in CLAUDE.md",
			})
			agents.install("# skill\n", "1.0.0")
			expect(machine.output()).toContain("added the Playthrough block to AGENTS.md")
			expect(fs.readFile("AGENTS.md")).toMatch("^Be nice%.\n\n<!%-%- playthrough:start")
			-- A block someone cut in half is theirs now.
			fs.writeFile("AGENTS.md", "<!-- playthrough:start -->\nmine\n")
			agents.install("# skill\n", "1.0.0")
			expect(machine.output()).toContain(
				"AGENTS.md has <!-- playthrough:start --> with no <!-- playthrough:end -->; left as it is"
			)
			expect(fs.readFile("AGENTS.md")).toBe("<!-- playthrough:start -->\nmine\n")
		end)

		test("doctor warns about a missing setup without failing, and --agents and --no-agents choose it", function()
			fresh()
			fs.writeFile("CLAUDE.md", "Notes\n")
			fs.writeFile("default.project.json", "{}")
			local code, out = playthrough("doctor")
			expect(out).toContain(
				"warn  no agent skill at .claude/skills/playthrough/SKILL.md (playthrough init --agents)"
			)
			expect(out).toContain("warn  no playthrough MCP server in .mcp.json (playthrough init --agents)")
			expect(out).toContain("warn  CLAUDE.md does not mention Playthrough (playthrough init --agents)")
			local _, failures = string.gsub(out, "FAIL", "")
			expect(out).toContain(`\n{failures} problem(s)`) -- the warnings are not problems
			fs.removeFile("CLAUDE.md")
			code, out = playthrough("doctor")
			expect(out).toContain("warn  no AGENTS.md or CLAUDE.md telling agents to use Playthrough")
			code, out = playthrough("initialize", "--no-agents")
			expect(out).toContain("wrote playthrough.toml")
			expect(fs.isFile(".mcp.json")).toBe(false)
			code, out = playthrough("initialize", "--agents")
			expect(code).toBe(0)
			expect(out).toContain(
				".agents/skills/playthrough/SKILL.md not written: this development build has no skill built in"
			)
			expect(out).toContain("wrote .mcp.json (the playthrough MCP server)")
			expect(out).never.toContain("playthrough.toml")
			fs.writeDir(".claude/skills/playthrough")
			fs.writeFile(".claude/skills/playthrough/SKILL.md", "# skill\n")
			expect(agents.check(nil)[1]).toEqual({
				ok = false,
				text = "no agent skill at .agents/skills/playthrough/SKILL.md (playthrough init --agents)",
			})
			agents.install("# old\n", "0.9.0")
			machine.output()
			expect(agents.check(nil)[1].ok).toBe(true)
			expect(agents.check("# new\n")[1]).toEqual({
				ok = false,
				text = "agent skill .agents/skills/playthrough/SKILL.md is outdated (playthrough init --agents)",
			})
		end)
	end)

	describe("opener", function()
		test("opens a file with each system's own program, and the editor at a line", function()
			local opener = require("../../../packages/cli/src/util/opener")
			local ran = {}
			for _, program in { "open", "xdg-open", "rundll32" } do
				machine.programs[program] = function(arguments: { string })
					table.insert(ran, `{program} {arguments[#arguments]}`)
					return system.result(true)
				end
			end
			machine.process.os = "macos"
			expect((opener.file("a.html"))).toBe(true)
			machine.process.os = "linux"
			opener.file("b.html")
			machine.process.os = "windows"
			expect(ran).toEqual({ "open a.html", "xdg-open b.html" })

			machine.process.env.PLAYTHROUGH_EDITOR = "subl"
			local _, problem = opener.atLine("C:/game/src/Shop.luau", 3)
			expect(problem).toBe(
				"could not start subl: program not found (set PLAYTHROUGH_EDITOR to your editor's command)"
			)
			machine.programs.subl = function()
				return system.result(false, "", "no such window")
			end
			_, problem = opener.atLine("C:/game/src/Shop.luau")
			expect(problem).toMatch("^subl exited with %d+: no such window$")
			machine.process.env.PLAYTHROUGH_EDITOR = nil

			-- The report opens when a run ends as [report] open asks, and never in CI.
			machine.process.env.CI = "true"
			opener.report("r.html", "always", false)
			machine.process.env.CI = nil
			opener.report("s.html", "on-failure", false)
			opener.report("t.html", "on-failure", true)
			expect(ran[3]).toBe("rundll32 t.html")
			expect(ran[4]).toBeNil()
		end)
	end)

	describe("a level's run", function()
		test("random order prints its seed, and a snapshot written is counted", function()
			local testCommand = require("../../../packages/cli/src/commands/test")
			local config = machine.project({ unit = { order = "random" } }, {
				["tests/unit/Shop.spec.luau"] = SHOP_SPEC:gsub("toBe%(10%)", "toMatchSnapshot()"),
				["tests/unit/Price.spec.luau"] = SHOP_SPEC,
			})
			system.discard(`{machine.root}/tests/unit/__snapshots__`)
			local code = testCommand.run(args.parse({ "test", "--config", config, "--unit" }))
			local out = machine.output()
			expect(code).toBe(0)
			expect(out).toMatch("Spec files in random order, seed (%d+) %(to repeat: PLAYTHROUGH_UNIT_SEED=%1%)")
			expect(out).toContain("1 snapshot written")
			code = testCommand.run(args.parse({ "test", "--config", config, "--unit", "--last-failed" }))
			expect(code).toBe(0)
			expect(machine.output()).toBe("no test failed in the last run")
		end)

		test("a swap whose game file is missing stops the run", function()
			local runCommand = require("../../../packages/cli/src/commands/run")
			local config = machine.project({ studio = { swap = { "src/Nope.luau=src/Shop.luau" } } }, {
				["tests/e2e/Join.spec.luau"] = machine.spec(),
			})
			local ok, problem = pcall(runCommand.run, args.parse({ "run", "--config", config }))
			machine.output()
			expect(ok).toBe(false)
			expect(problem).toBe("[studio] swap: src/Nope.luau is not a file")
		end)
	end)

	describe("the test place", function()
		local function problem(call: (...any) -> ...any, ...: any): string
			local ok, message = pcall(call, ...)
			expect(ok).toBe(false)
			return tostring(message)
		end

		test("says what stops a build: no project, no builder, a failed build, overlapping mounts", function()
			machine.project()
			local root = machine.root
			expect(problem(place.build, `{root}/none.project.json`, "rojo", {}, "packages/runtime/src")).toBe(
				`the project {root}/none.project.json does not exist (set project in playthrough.toml)`
			)
			expect(problem(place.build, `{root}/default.project.json`, "argon", {}, "packages/runtime/src")).toBe(
				"could not run argon (program not found); install it with Rokit and run playthrough from the project folder"
			)
			local rojo = machine.programs.rojo
			machine.programs.rojo = function()
				return system.result(false, "", "bad project")
			end
			local failed = problem(place.build, `{root}/default.project.json`, "rojo", {}, "packages/runtime/src")
			machine.programs.rojo = rojo
			expect(failed).toBe(
				`rojo build {root}/default.project.json --output {place.WORK}/game.rbxl failed:\nbad project`
			)
			system.discard(place.WORK)
			expect(problem(place.harness, "rojo", { "tests/e2e", "tests/e2e" }, "packages/runtime/src")).toBe(
				"tests/e2e is mounted twice; keep specs and runtime apart"
			)
			expect(problem(place.harness, "rojo", { "tests", "tests/e2e" }, "packages/runtime/src")).toBe(
				"tests/e2e sits inside another mount; keep specs and runtime apart"
			)
		end)

		test("a game that has StarterPlayerScripts and a Playthrough folder gets one harness of each", function()
			machine.project(nil, { ["tests/e2e/Join.spec.luau"] = machine.spec() })
			machine.write({
				["default.project.json"] = serde.encode("json", {
					name = "Game",
					tree = {
						["$className"] = "DataModel",
						ReplicatedStorage = {
							["$className"] = "ReplicatedStorage",
							Playthrough = { ["$className"] = "Folder", Old = { ["$className"] = "Folder" } },
						},
						StarterPlayer = {
							["$className"] = "StarterPlayer",
							StarterPlayerScripts = { ["$className"] = "StarterPlayerScripts" },
						},
					},
				}),
			})
			local specs = { { file = `{machine.root}/tests/e2e/Join.spec.luau`, path = {} } }
			local built =
				place.build(`{machine.root}/default.project.json`, "rojo", specs :: any, "packages/runtime/src")
			local game = roblox.deserializePlace(fs.readFile(built.file))
			local replicated = game:GetService("ReplicatedStorage")
			local harnesses = 0
			for _, child in replicated:GetChildren() do
				if child.Name == "Playthrough" then
					harnesses += 1
					expect(child:FindFirstChild("Old")).toBeNil()
				end
			end
			expect(harnesses).toBe(1)
			local scripts = game:GetService("StarterPlayer"):GetChildren()
			expect(#scripts).toBe(1)
			expect(scripts[1]:FindFirstChild("PlaythroughClient")).never.toBeNil()
		end)

		test("a spec at the project's top is mounted under its own name", function()
			machine.chdir(machine.root)
			fs.writeFile("Top.spec.luau", "return nil\n")
			fs.writeFile("Playthrough.luau", "return {}\n") -- a runtime that is one file
			local work = place.WORK
			place.WORK = "work"
			local made = place.harness("rojo", { "Top.spec.luau" }, "Playthrough")
			place.WORK = work
			expect(made.folder.Root:FindFirstChild("Top.spec")).never.toBeNil()
			expect(made.runtimeFrom).toBe("project")
			expect(made.folder.Root.Playthrough.Source).toBe("return {}\n")
		end)

		test("the runtime comes from the project, or the copy built in, or nowhere", function()
			machine.chdir(machine.root)
			fs.writeFile("Playthrough.luau", "return {}\n")
			local mount, from = place.runtimeMount("Playthrough")
			expect(mount).toEqual({ segments = { "Playthrough" }, source = "Playthrough.luau" })
			expect(from).toBe("project")
			fs.removeFile("Playthrough.luau")
			expect(problem(place.runtimeMount, "Nowhere/Playthrough")).toBe(
				"no runtime at Nowhere/Playthrough and none built in; run from a bundled build (lune run bundle)"
			)
			Playthrough.mock(
				"packages/cli/src/embedded.luau",
				{ version = "9.9.9", runtime = { ["init.luau"] = "return {}\n" } }
			)
			local bundled = require("../../../packages/cli/src/studio/place")
			bundled.WORK = place.WORK
			mount, from = bundled.runtimeMount("Nowhere/Playthrough")
			expect(from).toBe("built-in")
			expect(mount).toEqual({
				segments = { "Nowhere", "Playthrough" },
				source = `{place.WORK}/runtime/Playthrough`,
			})
			expect(fs.readFile(`{place.WORK}/runtime/Playthrough/init.luau`)).toBe("return {}\n")
		end)
	end)
end)
