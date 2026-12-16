--!strict
-- Playthrough.mock / spy with a module path: the modules a spec file loads after it get the mock.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local loader = require("../../../packages/cli/src/unit/loader")
local test, expect, describe, when = Playthrough.test, Playthrough.expect, Playthrough.describe, Playthrough.when

-- Mocked before anything requires it: every module this file loads from here on gets the fake.
local process = Playthrough.mock("@lune/process")
when(process.exec, "hostname").returns({ ok = true, stdout = "box\n" })
local hostname = require("./mocking/Hostname")

return Playthrough.spec(function()
	describe("a module path", function()
		test("a Lune library's mock reaches the modules loaded after it", function()
			expect(hostname()).toBe("hello box")
			expect(process.exec).toHaveBeenCalledWith("hostname")
			expect(process.env).toBe(require("@lune/process").env)
			expect(table.isfrozen(process)).toBe(false)
		end)

		test("a stub made in a test lasts for that test", function()
			when(process.exec, "hostname").returns({ ok = false, stdout = "" })
			expect(hostname()).toBe("no host")
		end)

		test("the next test has the file's stub back", function()
			expect(hostname()).toBe("hello box")
		end)

		test("a value replaces a project file for the modules required after it", function()
			Playthrough.mock("tests/cli/unit/mocking/Greeting.luau", {
				hello = function(name: string): string
					return `hi {name}`
				end,
			})
			expect(require("./mocking/Hostname")()).toBe("hi box")
		end)

		test("a mock made in a test is gone after it", function()
			expect(require("./mocking/Hostname")()).toBe("hello box")
		end)

		test("a spy of a module calls the real one and records the calls", function()
			local greeting = Playthrough.spy("tests/cli/unit/mocking/Greeting")
			expect(require("./mocking/Hostname")()).toBe("hello box")
			expect(greeting.hello).toHaveBeenCalledWith("box")
		end)

		test("a path with no file says so", function()
			local ok, problem = pcall(Playthrough.mock, "tests/cli/unit/mocking/Missing", {})
			expect(ok).toBe(false)
			expect(tostring(problem)).toMatch("no file at tests/cli/unit/mocking/Missing")
		end)
	end)

	describe("stubGlobal", function()
		test("the modules loaded after it see the stub; the next test sees the real global", function()
			local printed = Playthrough.stubGlobal("print", (Playthrough.jest.fn()))
			require("./mocking/Shout")("hi")
			expect(printed).toHaveBeenCalledWith("HI")
		end)

		test("a stub reloads the modules required after it", function()
			local shout = require("./mocking/Shout")
			local seen = {}
			Playthrough.stubGlobal("print", function(text: string)
				table.insert(seen, text)
			end)
			expect(require("./mocking/Shout")).never.toBe(shout)
			require("./mocking/Shout")("again")
			expect(seen).toEqual({ "AGAIN" })
		end)

		test("outside a unit spec it explains itself", function()
			-- selene: allow(global_usage) -- hides the unit run's module mocks, as Studio has none
			local globals: any = _G
			local saved = globals.__PT_MOCK
			globals.__PT_MOCK = nil
			local ok, problem = pcall(Playthrough.stubGlobal, "print", print)
			globals.__PT_MOCK = saved
			expect(ok).toBe(false)
			expect(tostring(problem)).toMatch("Playthrough.stubGlobal is for unit specs")
		end)
	end)

	describe("in a stage", function()
		test("stage:mock takes the same forms: a path alone mocks every function", function()
			local stage = Playthrough.backstage()
			local stageProcess = stage:mock("@lune/process")
			when(stageProcess.exec, "hostname").returns({ ok = true, stdout = "server\n" })
			local greeting = stage:mock("tests/cli/unit/mocking/Greeting.luau")
			when(greeting.hello, "server").returns("hey server")
			expect(stage:require("tests/cli/unit/mocking/Hostname")()).toBe("hey server")
			expect(stageProcess.exec).toHaveBeenCalledBefore(greeting.hello)
		end)

		test("a stage's modules see the spec's stubGlobal stubs too", function()
			local printed = Playthrough.stubGlobal("print", (Playthrough.jest.fn()))
			Playthrough.backstage():require("tests/cli/unit/mocking/Shout")("hi")
			expect(printed).toHaveBeenCalledWith("HI")
		end)

		test("a datatype constructor is spied on with stubGlobal, calling through to the stage's", function()
			local made = Playthrough.jest.fn(RaycastParams.new)
			Playthrough.stubGlobal("RaycastParams", { new = made })
			local stage = Playthrough.backstage()
			local floor = stage.Instance.new("Part")
			floor.Anchored = true
			floor.Parent = stage.game.Workspace
			local aim = stage:require("tests/cli/unit/mocking/Aim")
			expect(aim(Vector3.new(0, 10, 0), {}).Instance).toBe(floor)
			expect(aim(Vector3.new(0, 10, 0), { floor })).toBeNil()
			expect(made).toHaveBeenCalledTimes(2)
		end)

		test("stage:spy calls through, and a value still replaces", function()
			local stage = Playthrough.backstage()
			stage:mock("@lune/process", {
				exec = function()
					return { ok = true, stdout = "w" }
				end,
			})
			local greeting = stage:spy("tests/cli/unit/mocking/Greeting.luau")
			expect(stage:require("tests/cli/unit/mocking/Hostname")()).toBe("hello w")
			expect(greeting.hello).toHaveBeenCalledWith("w")
		end)
	end)

	describe("the loader", function()
		local ROOT = "build/mock-fixture"

		local function project(): loader.Loader
			if fs.isDir(ROOT) then
				fs.removeDir(ROOT)
			end
			fs.writeDir(`{ROOT}/src`)
			fs.writeFile(`{ROOT}/src/Name.luau`, 'return "real"')
			fs.writeFile(`{ROOT}/src/Uses.luau`, 'return require("./Name")')
			return loader.new({ runtime = `{ROOT}/DevPackages/Playthrough` })
		end

		test("isolate keeps a spec file's mocks and modules to itself until restore", function()
			local modules = project()
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("real")
			modules.isolate()
			modules.mock(`{ROOT}/src/Name`, "fake")
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("fake")
			modules.restore(`{ROOT}/src/Spec.luau`)
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("real")
		end)

		test("stubbed gives the globals stubbed now, and a loader given them as stubs loads with them", function()
			local modules = project()
			modules.global("main", 1)
			modules.isolate()
			modules.global("scoped", 2)
			expect(modules.stubbed()).toEqual({ main = 1, scoped = 2 })
			fs.writeFile(`{ROOT}/src/Reads.luau`, "return { main, scoped }")
			local other = loader.new({ runtime = `{ROOT}/DevPackages/Playthrough`, stubs = modules.stubbed })
			expect(other.require(`{ROOT}/src/Reads`)).toEqual({ 1, 2 })
		end)

		test("each mock in a scope reloads the modules after it; undo brings the last one back", function()
			local modules = project()
			modules.isolate()
			local undo = modules.mock("@lune/serde", "first")
			modules.mock(`{ROOT}/src/Name`, "one")
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("one")
			local undoTwo = modules.mock(`{ROOT}/src/Name`, "two")
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("two")
			undoTwo()
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("one")
			expect(modules.require("@lune/serde")).toBe("first")
			undo()
			expect(modules.require("@lune/serde")).toBe(require("@lune/serde"))
		end)

		test("outside a scope a mock is shared and leaves loaded modules alone, as a stage's are", function()
			local modules = project()
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("real")
			modules.mock(`{ROOT}/src/Name`, "fake")
			expect(modules.require(`{ROOT}/src/Uses`)).toBe("real")
			expect(modules.require(`{ROOT}/src/Name`)).toBe("fake")
			expect(modules.loaded()).toEqual({ `{ROOT}/src/Name.luau`, `{ROOT}/src/Uses.luau` })
		end)
	end)
end)
