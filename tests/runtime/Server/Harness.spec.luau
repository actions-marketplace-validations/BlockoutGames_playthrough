--!strict
-- The server harness running a spec file as a Studio multiplayer test does, in a server stage with
-- client stages as its players: StudioTestService hands it the run's arguments and takes the
-- result back.
local Playthrough = require("../../../packages/runtime/src")
local session = require("../session")
local test, expect = Playthrough.test, Playthrough.expect

-- A place ready for a run: `body(P, server)` builds the spec with the server's own runtime `P`.
-- Returns the result the harness ended the test with, and the server stage. `ready(server, clients)`
-- runs once the client stages are made.
local function run(
	args: { [string]: any },
	body: ((P: any, server: any) -> any)?,
	clients: number?,
	ready: ((server: any, clients: { any }) -> ())?
): (any, any)
	local server, folder = session.place()
	local ended = nil
	server:stub("StudioTestService", "GetTestArgs", function()
		return args
	end)
	server:stub("StudioTestService", "EndTest", function(_: any, result: any)
		ended = result
	end)
	if body then
		local module = server.Instance.new("ModuleScript")
		module.Name = "Spec"
		module.Parent = folder.Root
		server:mock(module, body(server:require(`{session.RUNTIME}/init.luau`), server))
	end
	local made = {}
	for index = 1, clients or 0 do
		made[index] = session.client(server)
	end
	if ready then
		ready(server, made)
	end
	server:require(`{session.RUNTIME}/Server/Harness.luau`).run(folder)
	return ended, server
end

local ARGS = { playthrough = true, spec = { "Spec" }, file = "e2e/Shop.e2e.luau" }

local function with(extra: { [string]: any }): { [string]: any }
	local args = table.clone(ARGS)
	for key, value in extra do
		args[key] = value
	end
	return args
end

return Playthrough.spec(function()
	test("a session Playthrough did not start is left alone", function()
		expect(run({ playthrough = false })).toBeNil()
	end)

	test("runs the spec's tests with its players and ends the test with the file's result", function()
		local result = run(ARGS, function(P: any)
			return P.spec({ clients = 1 }, function()
				P.test("the shop opens", function(s: any)
					s:step("look", function()
						expect(s:client(1):snapshot()).toBe("(nothing on screen)")
					end)
				end)
				P.test("this one fails", function()
					error("no sword", 0)
				end)
			end)
		end, 1)
		expect(result.file).toBe("e2e/Shop.e2e.luau")
		expect(result.error).toBeNil()
		expect(#result.tests).toBe(2)
		expect(result.tests[1].status).toBe("passed")
		expect(result.tests[1].steps[1].name).toBe("look")
		expect(result.tests[2].status).toBe("failed")
		expect(result.tests[2].error).toContain("no sword")
		expect(result.marks.server).never.toBeNil()
		expect(result.marks.tests).never.toBeNil()
	end)

	test("grep and names choose the tests, and a traced failure keeps its commands", function()
		local result = run(with({ grep = "buy", trace = true }), function(P: any)
			return P.spec({ clients = 1, recordRemotes = false }, function()
				P.test("buy a sword", function(s: any)
					s:client(1):press("E")
					expect(s:client(1):getByText("Sword")).toBeVisible({ timeout = 0.1 })
				end)
				P.test("sell a sword", function() end)
			end)
		end, 1)
		expect(result.tests[1].status).toBe("failed")
		expect(result.tests[1].trace[1].detail).toBe('press("E")')
		expect(result.tests[1].trace[2].ok).toBe(false)
		expect(result.tests[2].status).toBe("skipped")
	end)

	test("with failOnErrors a test the game logged an error in fails", function()
		local result = run(ARGS, function(P: any, server: any)
			return P.spec({ clients = 1, failOnErrors = true }, function()
				P.test("logs", function()
					server:fire(
						server.game:GetService("LogService"),
						"MessageOut",
						"Shop broke",
						Enum.MessageType.MessageError
					)
					server:fire(
						server.game:GetService("LogService"),
						"MessageOut",
						"careful",
						Enum.MessageType.MessageWarning
					)
				end)
			end)
		end, 1)
		expect(result.tests[1].status).toBe("failed")
		expect(result.tests[1].error).toBe("the game logged an error (server): Shop broke")
		expect(#result.logs).toBe(2)
		expect(result.logs[2].level).toBe("warning")
		local warned = run(ARGS, function(P: any, server: any)
			return P.spec({ clients = 1, failOnErrors = true }, function()
				P.test("warns", function()
					server:fire(
						server.game:GetService("LogService"),
						"MessageOut",
						"careful",
						Enum.MessageType.MessageWarning
					)
				end)
			end)
		end, 1)
		expect(warned.tests[1].status).toBe("passed")
	end)

	test("a test over a perf budget fails and says what grew; one within it passes", function()
		local function measured(limits: any): any
			return run(
				ARGS,
				function(P: any)
					return P.spec({ clients = 1, budgets = limits }, function()
						P.test("plays", function() end)
					end)
				end,
				1,
				function(_, clients)
					local memory = 100
					clients[1]:stub("Stats", "GetTotalMemoryUsageMb", function()
						memory += 50
						return memory
					end)
				end
			).tests[1]
		end
		local over = measured({ memory = 10 })
		expect(over.status).toBe("failed")
		expect(over.error).toContain("client 1: memory grew")
		expect(measured({ memory = 100000, frameTime = 1000 }).status).toBe("passed")
	end)

	test("with coverage on, the server's and each client's counts come back", function()
		local result = run(with({ coverage = true }), function(P: any)
			return P.spec({ clients = 1 }, function()
				P.test("anything", function() end)
			end)
		end, 1)
		expect(type(result.coverage)).toBe("table")
	end)

	test("a file that cannot run says why", function()
		local function problem(body: any, clients: number?, args: any?): string
			return (run(args or ARGS, body, clients)).error
		end
		expect(problem(function()
			return { kind = "Something" }
		end)).toBe("the spec module does not return Playthrough.spec(...)")
		expect(problem(function(P: any)
			return P.spec(function()
				error("bad body", 0)
			end)
		end)).toBe("the spec body failed: bad body")
		expect(problem(function(P: any)
			return P.spec({ clients = 2 }, function() end)
		end, 1)).toBe("only 1 of 2 clients joined within 90s")
	end)

	test("a spec module that fails as it loads says so", function()
		local server, folder = session.place()
		local ended = nil
		server:stub("StudioTestService", "GetTestArgs", function()
			return ARGS
		end)
		server:stub("StudioTestService", "EndTest", function(_: any, result: any)
			ended = result
		end)
		local module = server.Instance.new("ModuleScript")
		module.Name = "Spec"
		module.Source = 'error("the shop is closed", 0)'
		module.Parent = folder.Root
		server:require(`{session.RUNTIME}/Server/Harness.luau`).run(folder)
		expect((ended :: any).error).toBe("the spec failed to load: the shop is closed")
	end)

	test("a survey reports the world and the first player's screen", function()
		local result = run(with({ survey = true }), nil, 1, function(server, clients)
			server:spawn(server.game:GetService("Players"):GetPlayers()[1])
			-- the game builds its interface a moment after the player joins; the survey waits for it
			local client, frames = clients[1], 0
			local building
			building = client.game:GetService("RunService").Heartbeat:Connect(function()
				frames += 1
				if frames == 60 then
					building:Disconnect()
					client.Instance.new("ScreenGui", client.player.PlayerGui).Name = "Shop"
				end
			end)
		end)
		expect(result.survey.world.modules).toEqual({})
		expect(result.survey.screen).toEqual({ { name = "Shop", enabled = true, buttons = {}, inputs = {} } })
		expect(result.survey.screenError).toBeNil()
		local alone = run(with({ survey = true }))
		expect(alone.error).toBe("only 0 of 1 clients joined within 90s")
	end)
end)
