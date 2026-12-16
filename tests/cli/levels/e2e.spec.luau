--!strict
-- playthrough run: the end-to-end level against a fake Studio (tests/cli/system.luau), which runs
-- each spec file the CLI hands it and answers as Roblox Studio does.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")
local system = require("../system")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local machine = system.install("e2e")
local args = require("../../../packages/cli/src/util/args")
local place = require("../../../packages/cli/src/studio/place")
place.WORK = `{machine.root}/work`
local host = require("../../../packages/cli/src/studio/host")
host.POLL = 0.2
local boot = require("../../../packages/cli/src/studio/boot")
local run = require("../../../packages/cli/src/commands/run")
local studio = require("../../../packages/cli/src/studio/studio")

local TWO = {
	["tests/e2e/Shop.spec.luau"] = machine.spec(),
	["tests/e2e/Bag.spec.luau"] = machine.spec(),
}

-- `playthrough run` with these words after it: its exit code and what it printed.
local function playthrough(config: string, ...: string): (number, string)
	machine.installStudio()
	studio.headed = false
	local code = run.run(args.parse({ "run", "--config", config, ... }))
	return code, machine.output()
end

return Playthrough.spec(function()
	describe("one Studio kept open", function()
		test("runs each file in its own session in one Studio, and reports", function()
			machine.studio.answer = system.passed
			local config = machine.project(nil, TWO)
			local before = #machine.launches
			local code, out = playthrough(config)
			expect(code).toBe(0)
			expect(out).toContain(`Building the test place from {machine.root}/default.project.json...`)
			expect(out).toContain("Running 2 spec files with 1 Studio instance (runtime: project)")
			expect(out).toContain("2 passed")
			expect(out).toContain(`Report: {machine.root}/report/index.html`)
			expect(#machine.launches - before).toBe(1)
			local launch = machine.launches[#machine.launches]
			expect(#launch.requests).toBe(2)
			expect(launch.requests[1].file).toBe(`{machine.root}/tests/e2e/Bag.spec.luau`)
			expect(launch.finished).toBe(true)
			expect(fs.isFile(`{machine.root}/report/index.html`)).toBe(true)
		end)

		test("the test place has the game, the specs, the runtime and the harness", function()
			machine.studio.answer = system.passed
			playthrough(machine.project(nil, TWO))
			local game: any = roblox.deserializePlace(fs.readFile(`{place.WORK}/test.rbxl`))
			local folder = game:GetService("ReplicatedStorage"):FindFirstChild("Playthrough")
			expect(game:GetService("ReplicatedStorage"):FindFirstChild("Shared"):FindFirstChild("Shop")).toBeDefined()
			local tests = folder.Root.build.system[string.match(machine.root, "[^/]+$")].tests.e2e
			expect(tests:FindFirstChild("Shop.spec")).toBeDefined()
			expect(folder.Root.packages.runtime.src:FindFirstChild("init")).toBeNil() -- init is its folder
			expect(game:GetService("ServerScriptService"):FindFirstChild("PlaythroughServer").Source).toContain(
				"require(node).runServer(folder)"
			)
			expect(folder:FindFirstChild("DataStores").Source).toContain("return require(node).dataStores()")
		end)

		test("a failed file runs again with retries, and the run fails when it keeps failing", function()
			local seen = 0
			machine.studio.answer = function(request)
				seen += 1
				return if seen == 1 then system.failed(request, "no coins") else system.passed(request)
			end
			local code, out = playthrough(machine.project({ run = { retries = 1 } }, {
				["tests/e2e/Shop.spec.luau"] = machine.spec(),
			}))
			expect(code).toBe(0)
			expect(out).toContain("failed; running it again (2 of 2)")
			expect(out).toContain("1 flaky")
			machine.studio.answer = function(request)
				return system.failed(request, "no coins")
			end
			code, out = playthrough(machine.project({ run = { retries = 0 } }, {
				["tests/e2e/Shop.spec.luau"] = machine.spec(),
			}))
			expect(code).toBe(1)
			expect(out).toContain("no coins")
		end)

		test("a Studio that dies mid-file fails that file, and the next file opens a new one", function()
			local count = 0
			machine.studio.answer = function(request)
				count += 1
				return if count == 1 then { outcome = "crash" } else system.passed(request)
			end
			local before = #machine.launches
			local code, out = playthrough(machine.project(nil, TWO))
			expect(code).toBe(1)
			expect(out).toContain("Studio exited (code 1) without a result; run with --keep")
			expect(out).toContain("1 passed")
			expect(#machine.launches - before).toBe(2)
		end)

		test("a file past its timeout is stopped, saying a hidden dialog may hold Studio up", function()
			Playthrough.timers.useFake()
			machine.studio.answer = function()
				return { outcome = "hang" }
			end
			local code, out =
				playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }), "--timeout", "10")
			expect(code).toBe(1)
			expect(out).toContain(
				"timed out after 10s (raise [run] timeout in playthrough.toml, or --timeout); Studio ran out of sight: run with --headed to see a dialog that held it up"
			)
			expect(machine.launches[#machine.launches].killed).toBe(true)
		end)

		test("closed input stops every Studio the run launched, then exits 130", function()
			local exited
			machine.studio.answer = function()
				task.spawn(studio.untilClosed, function()
					return ""
				end, function(code: number)
					exited = code
				end)
				return { outcome = "hang" }
			end
			playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }))
			expect(machine.launches[#machine.launches].killed).toBe(true)
			expect(exited).toBe(130)
		end)

		test("a reused Studio that cannot start sessions is replaced, then each file gets its own launch", function()
			machine.studio.answer = function(request)
				return {
					result = {
						file = request.file,
						tests = {},
						logs = {},
						seconds = 0,
						error = "Studio could not start the test session",
					},
				}
			end
			local before = #machine.launches
			local three = table.clone(TWO)
			three["tests/e2e/Coin.spec.luau"] = machine.spec()
			local code, out = playthrough(machine.project(nil, three))
			expect(code).toBe(1)
			expect(out).toContain("Studio could not start the test session")
			-- A fresh Studio's answer counts; a reused one's file goes to a new Studio, and after
			-- the second such failure each file gets its own launch, with a one-file boot script.
			expect(#machine.launches - before).toBe(3)
			expect(machine.launches[#machine.launches].bootFile).toMatch("boot%-[^\\/]+%.luau$")
		end)

		test("a Studio whose HTTP never reaches the CLI makes the worker launch Studio per file", function()
			machine.studio.answer = system.passed
			machine.studio.http = false
			local code, out = playthrough(machine.project(nil, TWO))
			machine.studio.http = true
			expect(code).toBe(0)
			expect(out).toContain(
				"Studio worker 1 quit without asking for a spec file over localhost; it now launches Studio for each file"
			)
			expect(out).toContain("2 passed")
		end)

		test("no free port: each file gets its own launch", function()
			for port = host.PORTS[1], host.PORTS[2] do
				machine.taken[port] = true
			end
			machine.studio.answer = system.passed
			local before = #machine.launches
			local code = playthrough(machine.project(nil, TWO))
			table.clear(machine.taken)
			expect(code).toBe(0)
			expect(#machine.launches - before).toBe(2)
		end)
	end)

	test("a Studio that quits right after a file is replaced before the next", function()
		local count = 0
		machine.studio.answer = function(request)
			count += 1
			local answer = system.passed(request)
			answer.outcome = if count == 1 then "quit" else nil
			return answer
		end
		machine.studio.logs = false -- nothing to write, so it is gone before the next file
		local before = #machine.launches
		local code, out = playthrough(machine.project(nil, TWO))
		machine.studio.logs = true
		expect(code).toBe(0)
		expect(out).toContain("2 passed")
		expect(#machine.launches - before).toBe(2)
	end)

	test("a Studio that quits as the next file is offered is replaced, and --keep keeps each log", function()
		local count = 0
		machine.studio.answer = function(request)
			count += 1
			local answer = system.passed(request)
			answer.outcome = if count == 1 then "closing" else nil
			return answer
		end
		local before = #machine.launches
		local code, out = playthrough(machine.project(nil, TWO), "--keep")
		expect(code).toBe(0)
		expect(out).toContain("2 passed")
		expect(#machine.launches - before).toBe(2)
		expect(fs.isFile(`{place.WORK}/log-worker-1-1.txt`)).toBe(true)
		expect(fs.isFile(`{place.WORK}/log-worker-1-2.txt`)).toBe(true)
	end)

	test("the host answers only its own routes", function()
		local studios = host.new("studio", false, true)
		local token = string.match(studios.url, "/(%x+)$")
		local server = machine.servers[host.PORTS[1]]
		expect(server.handleRequest({ method = "GET", path = `/{token}/1/elsewhere` }).status).toBe(404)
		expect(server.handleRequest({ method = "GET", path = "/0000/1/next" }).status).toBe(404)
		host.close(studios)
		expect(machine.servers[host.PORTS[1]]).toBeNil()
	end)

	describe("a Studio launch per file", function()
		test("reuse off launches per file and keeps the logs with --keep", function()
			machine.studio.answer = system.passed
			local code, out = playthrough(machine.project({ studio = { reuse = false } }, TWO), "--keep")
			expect(code).toBe(0)
			expect(out).toContain("2 passed")
			local logs = 0
			for _, name in fs.readDir(place.WORK) do
				if string.match(name, "^log%-") then
					logs += 1
					expect(fs.readFile(`{place.WORK}/{name}`)).toContain(boot.MARKER)
				end
			end
			expect(logs).toBe(2)
		end)

		test("a launch that gives no result says Studio exited", function()
			machine.studio.answer = function()
				return { outcome = "crash" }
			end
			local code, out = playthrough(machine.project({ studio = { reuse = false } }, TWO))
			expect(code).toBe(1)
			expect(out).toContain("Studio exited (code 1) without a result")
		end)

		test("network values a stopped run left are put back by the next launch", function()
			machine.studio.answer = function(request)
				local answer = system.passed(request)
				answer.log = { `{boot.NETWORK_BEFORE}{serde.encode("json", { IncomingReplicationLag = 0 })}` }
				return answer
			end
			local config = machine.project(
				{ studio = { reuse = false } },
				{ ["tests/e2e/Shop.spec.luau"] = machine.spec() }
			)
			playthrough(config)
			local restore = `{place.WORK}/network-restore.json`
			expect(serde.decode("json", fs.readFile(restore))).toEqual({ IncomingReplicationLag = 0 })
			machine.studio.answer = function(request)
				local answer = system.passed(request)
				answer.log = { boot.NETWORK_RESET }
				return answer
			end
			playthrough(config)
			local launch = machine.launches[#machine.launches]
			expect(launch.requests[1].restoreNetwork).toEqual({ IncomingReplicationLag = 0 })
			expect(fs.isFile(restore)).toBe(false)
		end)
	end)

	test("a launch reads the log older Studio builds wrote to --outputFile, or finds none", function()
		machine.studio.answer = system.passed
		machine.studio.outputFile = true
		local code, out = playthrough(machine.project({ studio = { reuse = false } }, TWO))
		machine.studio.outputFile = false
		expect(code).toBe(0)
		expect(out).toContain("2 passed")
		machine.studio.logs = false
		code, out = playthrough(machine.project({ studio = { reuse = false } }, TWO))
		machine.studio.logs = true
		expect(code).toBe(1)
		expect(out).toContain("Studio exited (code 0) without a result")
	end)

	describe("the run's limits", function()
		test("maxFailures stops the run; more workers run one at a time", function()
			machine.studio.answer = function(request)
				return system.failed(request, "broken")
			end
			local code, out = playthrough(machine.project({ run = { maxFailures = 1 } }, TWO), "--workers", "2")
			expect(code).toBe(1)
			expect(out).toContain("Running end-to-end files one at a time")
			expect(out).toContain("Stopped after 1 failed tests ([run] maxFailures); 1 spec file(s) not run")
		end)

		test("coverage counts the lines each file's session ran", function()
			machine.studio.answer = function(request)
				local answer: any = system.passed(request)
				answer.result.coverage = { [`{machine.root}/src/Shop.luau`] = "1:1,2:1,3:1" }
				return answer
			end
			local code, out =
				playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }), "--coverage")
			expect(out).toContain("Measuring coverage in 1 script")
			expect(out).toContain("src/Shop.luau")
			expect(code).toBe(0)
		end)

		test("no spec file, or a selection that leaves none, says so", function()
			local config = machine.project(nil, TWO)
			local ok, problem: any = pcall(playthrough :: any, config, "nothing-matches")
			expect(ok).toBe(false)
			expect(tostring(problem)).toContain("no e2e spec files")
			local code, out = playthrough(config, "--shard", "3/3")
			expect(code).toBe(0)
			expect(out).toBe("shard 3/3 has no spec files")
		end)
	end)

	describe("what a file brings back", function()
		test("a broken snapshot file fails its spec before Studio runs it", function()
			local snapshots = require("../../../packages/cli/src/specs/snapshots")
			machine.studio.answer = system.passed
			local config = machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() })
			local file = snapshots.path(`{machine.root}/tests/e2e/Shop.spec.luau`)
			machine.write({ [string.sub(file, #machine.root + 2)] = "return 5" })
			local code, out = playthrough(config)
			expect(code).toBe(1)
			expect(out).toContain("is not a snapshot file: it does not return a table")
		end)

		test("a failed test's trace becomes the trace page", function()
			local trace = require("../../../packages/cli/src/report/trace")
			trace.FILE = `{machine.root}/trace.html`
			machine.studio.answer = function(request)
				local answer = system.failed(request, "no coins")
				answer.result.tests[1].trace = {
					{
						at = 0.5,
						ok = false,
						client = 1,
						detail = 'click(getByText("Shop"))',
						seconds = 0.1,
						error = "not found",
					},
				}
				return answer
			end
			local code, out = playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }))
			expect(code).toBe(1)
			expect(out).toContain(`Trace of each failed test: {machine.root}/trace.html`)
			expect(fs.readFile(trace.FILE)).toContain("no coins")
		end)
	end)

	describe("finding and stopping Studio", function()
		test("Studio's windows show when the hidden desktop cannot start", function()
			machine.studio.answer = system.passed
			machine.studio.desktop = false
			local code, out = playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }))
			machine.studio.desktop = true
			expect(code).toBe(0)
			expect(out).toContain(
				'Studio could not start in the background (Exception calling "Start": Access is denied); its windows show for this run'
			)
		end)

		test("on macOS Studio is looked for in Applications, and stopped with kill", function()
			machine.process.os = "macos"
			local ok, problem = pcall(studio.find, nil)
			expect(problem).toBe(
				"Roblox Studio was not found; install it, or set studio under [run] in playthrough.toml, or PLAYTHROUGH_STUDIO"
			)
			expect(ok).toBe(false)
			Playthrough.timers.useFake()
			machine.studio.answer = function()
				return { outcome = "hang" }
			end
			local executable = machine.installStudio()
			local code = playthrough(
				machine.project({ studio = { path = executable } }, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }),
				"--timeout",
				"10"
			)
			machine.process.os = "windows"
			expect(code).toBe(1)
			expect(machine.launches[#machine.launches].killed).toBe(true)
		end)

		test("on macOS an installed Studio is found in Applications", function()
			machine.process.os = "macos"
			local app = "/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudioBeta"
			Playthrough.when(machine.fs.isFile, app).returns(true)
			local found = studio.find(nil)
			machine.process.os = "windows"
			expect(found).toBe(app)
		end)

		test("without PowerShell, or with a helper that never starts, Studio shows", function()
			machine.studio.answer = system.passed
			machine.studio.powershell = false
			local code, out = playthrough(machine.project(nil, { ["tests/e2e/Shop.spec.luau"] = machine.spec() }))
			machine.studio.powershell = true
			expect(code).toBe(0)
			expect(out).toContain("Studio could not start in the background (program not found)")
		end)

		test("Studio is found where it was asked for, or explains", function()
			machine.process.os = "linux"
			local ok, problem = pcall(studio.find, nil)
			machine.process.os = "windows"
			expect(ok).toBe(false)
			expect(problem).toBe("Roblox Studio runs on Windows and macOS only; run Playthrough there")
			ok, problem = pcall(studio.find, `{machine.root}/nowhere.exe`)
			expect(problem).toContain(`Roblox Studio is not at {machine.root}/nowhere.exe: fix --studio`)
			machine.process.env.PLAYTHROUGH_STUDIO = machine.installStudio()
			expect(studio.find(nil)).toBe(machine.process.env.PLAYTHROUGH_STUDIO)
			machine.process.env.PLAYTHROUGH_STUDIO = nil
			machine.process.env.LOCALAPPDATA = nil
			ok, problem = pcall(studio.find, nil)
			machine.process.env.LOCALAPPDATA = `{machine.root}/LocalAppData`
			expect(tostring(problem)).toContain("Roblox Studio was not found")
		end)
	end)
end)
