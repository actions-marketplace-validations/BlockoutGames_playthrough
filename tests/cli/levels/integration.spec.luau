--!strict
local Playthrough = require("../../../packages/runtime/src")
local system = require("../system")
local machine = system.install("integration")
local args = require("../../../packages/cli/src/util/args")
local boot = require("../../../packages/cli/src/studio/boot")
local fs = require("@lune/fs")
local place = require("../../../packages/cli/src/studio/place")
place.WORK = `{machine.root}/work`
local roblox = require("@lune/roblox")
local testCommand = require("../../../packages/cli/src/commands/test")
local common = require("../../../packages/cli/src/levels/common")
local config = require("../../../packages/cli/src/config/config")
local discover = require("../../../packages/cli/src/specs/discover")
local integration = require("../../../packages/cli/src/levels/integration")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

-- `playthrough test --integration` with these words after it: its exit code and what it printed.
local function playthrough(configFile: string, ...: string): (number, string)
	machine.installStudio()
	local code = testCommand.run(args.parse({ "test", "--integration", "--config", configFile, ... }))
	return code, machine.output()
end

local THREE = {
	["tests/integration/A.spec.luau"] = machine.spec(),
	["tests/integration/B.spec.luau"] = machine.spec(),
	["tests/integration/C.spec.luau"] = machine.spec(),
}

local function specs(count: number): { any }
	local list = {}
	for index = 1, count do
		table.insert(list, { file = `integration/F{index}.spec.luau`, path = { "integration", `F{index}.spec` } })
	end
	return list
end

local function result(file: string, status: string): any
	return {
		file = file,
		tests = { { name = "t", status = status, seconds = 0, steps = {}, logs = {} } },
		logs = {},
		seconds = 1,
	}
end

return Playthrough.spec(function()
	test("files are split into one session per worker, in order; isolated, one per file", function()
		local batches = integration.batches(specs(5), 2, false)
		expect(#batches).toBe(2)
		expect(#batches[1]).toBe(3)
		expect(batches[2][1].file).toBe("integration/F4.spec.luau")
		expect(#integration.batches(specs(2), 4, false)).toBe(2)
		expect(#integration.batches(specs(3), 1, true)).toBe(3)
	end)

	test("a finished session gives each file its result, attempts combined", function()
		local batch = specs(3)
		local outcome = integration.read(batch, {
			result(batch[1].file, "passed"),
			result(batch[2].file, "failed"),
			result(batch[2].file, "passed"),
			{ done = true, ran = 2, coverage = { ["src/A.luau"] = "1:1" } },
		}, "unused")
		-- The third file never started: the session stopped at maxFailures.
		expect(#outcome.results).toBe(2)
		expect(outcome.results[2].attempts).toBe(2)
		expect(outcome.results[2].tests[1].flaky).toBe(true)
		expect(#outcome.left).toBe(0)
		expect(outcome.coverage).toEqual({ ["src/A.luau"] = "1:1" })
	end)

	test("a session that died keeps what it printed, fails the file it was on and leaves the rest", function()
		local batch = specs(4)
		local outcome = integration.read(batch, { result(batch[1].file, "passed") }, "Studio exited")
		expect(#outcome.results).toBe(2)
		expect(outcome.results[2].file).toBe(batch[2].file)
		expect(outcome.results[2].error).toBe("Studio exited")
		expect(#outcome.left).toBe(2)
		expect(outcome.left[1].file).toBe(batch[3].file)
	end)

	test("a session Studio could not start fails every file with the reason", function()
		local outcome = integration.read(specs(2), { 7, { sessionError = "no Run mode" } }, "unused")
		expect(#outcome.results).toBe(2)
		expect(outcome.results[2].error).toBe("no Run mode")
		expect(#outcome.left).toBe(0)
	end)

	test("the session's boot script asks for a Run session with every file", function()
		local script = boot.session({
			files = { { file = "integration/A.spec.luau", path = { "integration", "A.spec" } } },
			retries = 1,
			maxFailures = 0,
			timeout = 60,
		})
		expect(script).toContain("ExecuteRunModeAsync")
		expect(script).toContain("args.integration = true")
		expect(script).toContain('"integration/A.spec.luau"')
		expect(script).never.toContain("ExecuteMultiplayerTestAsync")
	end)

	test("a file's level comes from its suffix anywhere, or from the level folder that holds it", function()
		local roots = { unit = "tests/unit", integration = "tests/integration", e2e = "tests/e2e" }
		expect(discover.claims("tests/unit/shop/Buy.spec.luau", roots)).toEqual({ "unit" })
		expect(discover.claims("tests/integration/Saves.spec.lua", roots)).toEqual({ "integration" })
		expect(discover.claims("tests/shop/Buy.e2e.luau", roots)).toEqual({ "e2e" })
		expect(discover.claims("src/shop/Price.unit.luau", roots)).toEqual({ "unit" })
		-- A suffix wins over the folder.
		expect(discover.claims("tests/unit/Saves.integration.luau", roots)).toEqual({ "integration" })
		expect(discover.claims("tests/shared/helpers.luau", roots)).toEqual({})
		-- A folder inside another level's goes to its own level; an overlapping glob, which the run
		-- refuses, claims beside the folder.
		local nested = { unit = "tests", integration = "tests/integration", e2e = "**/*.flow.spec.luau" }
		expect(discover.claims("tests/integration/A.spec.luau", nested)).toEqual({ "integration" })
		expect(discover.claims("tests/shop/A.spec.luau", nested)).toEqual({ "unit" })
		expect(discover.claims("tests/Buy.flow.spec.luau", nested)).toEqual({ "unit", "e2e" })
		expect(discover.claims("src/Buy.flow.spec.luau", nested)).toEqual({ "e2e" })
	end)

	test("[studio] swap builds a game file from a test file, and leaves it out of coverage", function()
		local settings = config.defaults()
		settings.studio.swap = { "README.md=selene.toml" }
		local prepared: any = {
			["README.md"] = { source = "instrumented" },
			["src/A.luau"] = { source = "a" },
		}
		local sources = common.studioSources(settings, prepared) :: any
		expect(sources["README.md"]).toBe(fs.readFile("selene.toml"))
		expect(sources["src/A.luau"]).toBe("a")
		expect(prepared["README.md"]).toBeNil()
		expect(common.studioSources(config.defaults(), {})).toBeNil()
		settings.studio.swap = { "README.md" }
		expect(function()
			common.studioSources(settings, {})
		end).toThrow('"README.md" is not "game file=test file"')
		settings.studio.swap = { "README.md=missing.luau" }
		expect(function()
			common.studioSources(settings, {})
		end).toThrow("missing.luau is not a file")
	end)

	test("a .swap.luau file in a Studio level's folder stands in for the game file it mirrors", function()
		local folder = `{machine.root}-swap`
		fs.writeDir(`{folder}/src/Config`)
		fs.writeDir(`{folder}/tests/integration/Config`)
		fs.writeFile(`{folder}/src/Config/Features.luau`, "return { on = false }")
		fs.writeFile(`{folder}/tests/integration/Config/Features.swap.luau`, "return { on = true }")
		local settings = config.defaults()
		settings.integration.specs = `{folder}/tests/integration`
		settings.run.specs = `{folder}/tests/e2e`
		settings.coverage.include = { `{folder}/src` }
		local game = `{folder}/src/Config/Features.luau`
		expect(common.swapFiles(settings)).toEqual({ `{game}={folder}/tests/integration/Config/Features.swap.luau` })
		local prepared: any = { [game] = { source = "instrumented" } }
		local sources = common.studioSources(settings, prepared) :: any
		expect(sources[game]).toBe("return { on = true }")
		expect(prepared[game]).toBeNil()
		fs.writeFile(`{folder}/tests/integration/Missing.swap.luau`, "return nil")
		expect(function()
			common.swapFiles(settings)
		end).toThrow("no game file Missing.luau")
	end)

	test("a spec claimed by two levels is an error naming both", function()
		local settings = config.defaults()
		settings.unit.specs = "tests"
		settings.integration.specs = "tests/cli/levels/integration.*.luau"
		expect(function()
			common.specs(settings, common.UNIT)
		end).toThrow(
			"tests/cli/levels/integration.spec.luau is claimed by two levels, unit (tests) and integration (tests/cli/levels/integration.*.luau)"
		)
	end)

	describe("a run in Studio", function()
		test("one Studio session runs every file and the run reports each", function()
			machine.studio.answer = system.passed
			machine.studio.coverage = { [`{machine.root}/src/Shop.luau`] = "1:1,2:1,3:1,5:1" }
			local before = #machine.launches
			local code, out = playthrough(machine.project(nil, THREE), "--coverage")
			machine.studio.coverage = nil
			expect(code).toBe(0)
			expect(out).toContain("Measuring coverage in 1 script")
			expect(out).toContain(
				"Running 3 integration spec files in 1 Studio session, 1 at a time (runtime: project)"
			)
			expect(out).toContain("3 passed")
			expect(out).toContain("100.0%")
			expect(#machine.launches - before).toBe(1)
			expect(#machine.launches[#machine.launches].requests).toBe(3)
		end)

		test("a session that dies fails the file it was on, and a new session runs the rest", function()
			machine.studio.answer = function(request)
				return if string.find(request.file, "B.spec", 1, true)
					then { outcome = "crash" }
					else system.passed(request)
			end
			local before = #machine.launches
			local code, out = playthrough(machine.project(nil, THREE))
			expect(code).toBe(1)
			expect(out).toContain("Studio exited (code 1) during this file; the files after it run in a new session")
			expect(out).toContain("2 passed")
			expect(#machine.launches - before).toBe(2)
		end)

		test("a session past its time is stopped, and the file it was on fails", function()
			Playthrough.timers.useFake()
			integration.STARTUP = 1
			machine.studio.answer = function()
				return { outcome = "hang" }
			end
			local code, out = playthrough(
				machine.project(nil, { ["tests/integration/A.spec.luau"] = machine.spec() }),
				"--timeout",
				"1"
			)
			integration.STARTUP = 120
			expect(code).toBe(1)
			expect(out).toContain(
				"the session stopped during this file: it ran past 2s (1s to start, plus [integration] timeout per file)"
			)
		end)

		test("--keep keeps each session's log; a broken snapshot file fails its spec without a session", function()
			local snapshots = require("../../../packages/cli/src/specs/snapshots")
			machine.studio.answer = system.passed
			local project = machine.project(nil, {
				["tests/integration/A.spec.luau"] = machine.spec(),
				["tests/integration/B.spec.luau"] = machine.spec(),
			})
			local broken = snapshots.path(`{machine.root}/tests/integration/B.spec.luau`)
			machine.write({ [string.sub(broken, #machine.root + 2)] = "return 5" })
			local code, out = playthrough(project, "--keep")
			expect(code).toBe(1)
			expect(out).toContain("is not a snapshot file")
			local logs = 0
			for _, name in fs.readDir(place.WORK) do
				if string.match(name, "^integration%-log%-") then
					logs += 1
				end
			end
			expect(logs).toBe(1)
			code = playthrough(project, "B.spec")
			expect(code).toBe(1)
		end)

		test("isolated files get a session each, side by side, until maxFailures", function()
			machine.studio.answer = function(request)
				return system.failed(request, "broken")
			end
			local code, out = playthrough(
				machine.project({ integration = { isolate = true, maxFailures = 1 } }, THREE),
				"--workers",
				"1"
			)
			expect(code).toBe(1)
			expect(out).toContain("Running 3 integration spec files in 3 Studio sessions, 1 at a time")
			expect(out).toContain("Stopped after 1 failed tests ([integration] maxFailures); 2 spec file(s) not run")
			machine.studio.answer = system.passed
			code, out = playthrough(machine.project({ integration = { isolate = true } }, THREE), "--workers", "2")
			expect(code).toBe(0)
			expect(out).toContain("3 Studio sessions, 2 at a time")
		end)

		test("a spec the game builds runs where the game has it, beside Jest-Lua's stand-in", function()
			machine.studio.answer = system.passed
			local project = machine.project({ integration = { specs = machine.root } }, {
				["src/Shop.integration.luau"] = machine.spec(),
				["src/JestGlobals.luau"] = "return {}",
				["tests/integration/Jest.spec.luau"] = 'local JestGlobals = require("../../src/JestGlobals")\n',
			})
			local code = playthrough(project)
			expect(code).toBe(0)
			local requests = machine.launches[#machine.launches].requests
			local byFile = {}
			for _, request in requests do
				byFile[request.file] = request
			end
			expect(byFile[`{machine.root}/src/Shop.integration.luau`].game).toEqual({
				"ReplicatedStorage",
				"Shared",
				"Shop.integration",
			})
			local game: any = roblox.deserializePlace(fs.readFile(`{place.WORK}/test.rbxl`))
			local shared = game:GetService("ReplicatedStorage").Shared
			expect(shared.JestGlobals.Source).toContain("return require(node).jestGlobals()")
			local root = game:GetService("ReplicatedStorage").Playthrough.Root
			expect(root.packages.runtime:FindFirstChild("JestGlobals").Source).toContain("jestGlobals()")
			expect(root.build.system[string.match(machine.root, "[^/]+$")].tests.integration["Jest.spec"].Source).toContain(
				"return nil -- added by Playthrough"
			)
		end)
	end)
end)
