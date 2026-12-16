--!strict
-- Integration specs as a Studio Run session runs them, in a server stage with no players: the
-- harness gets the batch of files from StudioTestService, prints each file's result for the
-- command line and ends the test.
local serde = require("@lune/serde")
local Playthrough = require("../../../packages/runtime/src")
local session = require("../session")
local test, expect = Playthrough.test, Playthrough.expect

local MARKER = "PLAYTHROUGH_RESULT "

-- The file results the session printed, put back together from their chunks.
local function printed(server: any): { any }
	local results, text = {}, ""
	for _, line in server:output() do
		local index, count, chunk = string.match(line.text, `^{MARKER}(%d+)/(%d+) (.*)$`)
		if index then
			text ..= chunk
			if index == count then
				table.insert(results, serde.decode("json", text))
				text = ""
			end
		end
	end
	return results
end

-- Runs `files` (name -> body(P) giving the module's value, or a Source string) as one batch.
-- Returns the printed results, what the test ended with, and the server stage.
local function run(files: { { name: string, body: any } }, extra: { [string]: any }?): ({ any }, any, any)
	local server, folder = session.place()
	local args: { [string]: any } = { playthrough = true, integration = true, files = {} }
	for key, value in extra or {} :: { [string]: any } do
		args[key] = value
	end
	local P = server:require(`{session.RUNTIME}/init.luau`)
	for _, file in files do
		local module = server.Instance.new("ModuleScript")
		module.Name = file.name
		module.Parent = folder.Root
		if type(file.body) == "string" then
			module.Source = file.body
		else
			server:mock(module, file.body(P, server))
		end
		table.insert(args.files, { file = `tests/{file.name}.luau`, path = { file.name } })
	end
	local jest = server.Instance.new("ModuleScript")
	jest.Name = "JestGlobals"
	jest.Parent = folder.Root
	server:mock(jest, P.jestGlobals())
	local ended = nil
	server:stub("StudioTestService", "GetTestArgs", function()
		return args
	end)
	server:stub("StudioTestService", "EndTest", function(_: any, result: any)
		ended = result
	end)
	server:require(`{session.RUNTIME}/Server/Harness.luau`).run(folder)
	return printed(server), ended, server
end

local function spec(body: (P: any) -> ()): (P: any) -> any
	return function(P: any)
		return P.spec(function()
			body(P)
		end)
	end
end

return Playthrough.spec(function()
	test("runs each file in turn, prints its result and ends the test with how many ran", function()
		local results, ended = run({
			{
				name = "Shop.spec",
				body = spec(function(P)
					P.test("sells a sword", function(s: any)
						s:step("buy", function() end)
					end)
					P.test("refunds", function()
						error("no refund", 0)
					end)
				end),
			},
			{
				name = "Jest.spec",
				body = [[
					local J = require(script.Parent.JestGlobals)
					J.describe("coins", function()
						J.test("add up", function()
							J.expect(1 + 1).toBe(2)
						end)
					end)
				]],
			},
			{
				name = "Ez.spec",
				body = [[
					return function()
						describe("bank", function()
							it("holds coins", function()
								expect(5).to.equal(5)
							end)
						end)
					end
				]],
			},
		})
		expect(#results).toBe(3)
		expect(results[1].file).toBe("tests/Shop.spec.luau")
		expect(results[1].tests[1].status).toBe("passed")
		expect(results[1].tests[1].steps[1].name).toBe("buy")
		expect(results[1].tests[2].error).toContain("no refund")
		expect(results[2].tests[1].name).toBe("coins \u{203A} add up")
		expect(results[2].tests[1].status).toBe("passed")
		expect(results[3].tests[1].status).toBe("passed")
		expect(results[3].tests[1].name).toBe("Ez \u{203A} bank \u{203A} holds coins")
		expect(ended.done).toBe(true)
		expect(ended.ran).toBe(3)
		expect(ended.coverage).toBeNil()
	end)

	test("a file that cannot run says why and the next file still runs", function()
		local results = run({
			{
				name = "Players.spec",
				body = function(P: any)
					return P.spec({ clients = 1 }, function() end)
				end,
			},
			{
				name = "Odd.spec",
				body = function()
					return 42
				end,
			},
			{ name = "Broken.spec", body = 'error("the shop is closed", 0)' },
			{
				name = "Body.spec",
				body = function(P: any)
					return P.spec(function()
						error("bad body", 0)
					end)
				end,
			},
			{
				name = "EzBody.spec",
				body = "return function() error('bad ez', 0) end",
			},
		})
		expect(results[1].error).toContain("this one asks for clients = 1")
		expect(results[2].error).toBe("the spec module does not return Playthrough.spec(...)")
		expect(results[3].error).toBe("the spec failed to load: the shop is closed")
		expect(results[4].error).toBe("the spec body failed: bad body")
		expect(results[5].error).toContain("the spec body failed: ")
		expect(results[5].error).toContain("bad ez")
	end)

	test("a spec module missing from the place says so", function()
		local server, folder = session.place()
		local ended = nil
		server:stub("StudioTestService", "GetTestArgs", function()
			return { playthrough = true, integration = true, files = { { file = "tests/A.luau", path = { "A" } } } }
		end)
		server:stub("StudioTestService", "EndTest", function(_: any, result: any)
			ended = result
		end)
		server:require(`{session.RUNTIME}/Server/Harness.luau`).run(folder)
		expect(printed(server)[1].error).toBe("the spec module is missing from the test place")
		expect((ended :: any).ran).toBe(1)
	end)

	test("a failed file runs again up to retries, and maxFailures stops starting files", function()
		local tries = 0
		local results, ended = run({
			{
				name = "Flaky.spec",
				body = spec(function(P)
					P.test("sometimes", function()
						tries += 1
						assert(tries >= 2, "not yet")
					end)
				end),
			},
			{
				name = "Bad.spec",
				body = spec(function(P)
					P.test("always", function()
						error("never", 0)
					end)
				end),
			},
			{ name = "Later.spec", body = spec(function(P)
				P.test("skipped", function() end)
			end) },
		}, { retries = 1, maxFailures = 1 })
		expect(#results).toBe(4)
		expect(results[1].tests[1].status).toBe("failed")
		expect(results[2].tests[1].status).toBe("passed")
		expect(results[3].tests[1].status).toBe("failed")
		expect(results[4].tests[1].status).toBe("failed")
		expect(ended.ran).toBe(2)
	end)

	test("a file past its timeout is stopped and the session goes on", function()
		local results = run({
			{
				name = "Slow.spec",
				body = spec(function(P)
					P.test("waits", function()
						task.wait(60)
					end)
				end),
			},
			{ name = "Quick.spec", body = spec(function(P)
				P.test("runs", function() end)
			end) },
		}, { timeout = 2 })
		expect(results[1].error).toBe(
			"timed out after 2s ([integration] timeout); the session went on with the next file"
		)
		expect(results[2].tests[1].status).toBe("passed")
	end)

	test("grep chooses tests, failOnErrors fails a test the game logged an error in", function()
		local results = run({
			{
				name = "Logs.spec",
				body = function(P: any, server: any)
					local LogService = server.game:GetService("LogService")
					return P.spec({ failOnErrors = true }, function()
						P.test("buy logs", function()
							server:fire(LogService, "MessageOut", "careful", Enum.MessageType.MessageWarning)
							server:fire(LogService, "MessageOut", "Shop broke", Enum.MessageType.MessageError)
						end)
						P.test("sell", function() end)
					end)
				end,
			},
		}, { grep = "buy" })
		local tests = results[1].tests
		expect(tests[1].status).toBe("failed")
		expect(tests[1].error).toBe("the game logged an error (server): Shop broke")
		expect(#tests[1].logs).toBe(2)
		expect(tests[2].status).toBe("skipped")
	end)

	test("with coverage on, the server's counts come back as the test ends", function()
		local _, ended = run(
			{ { name = "A.spec", body = spec(function(P)
				P.test("any", function() end)
			end) } },
			{ coverage = true }
		)
		expect(type(ended.coverage)).toBe("table")
	end)

	test("a long result is printed in numbered chunks the command line puts back together", function()
		local name = string.rep("x", 2000)
		local results = run({ { name = "Long.spec", body = spec(function(P)
			P.test(name, function() end)
		end) } })
		expect(results[1].tests[1].name).toBe(name)
	end)

	test("TestEZ specs run with their hooks, context, matchers, focus and skips", function()
		local results = run({
			{
				name = "Bank.spec",
				body = [[
					return function()
						expect.extend({
							rich = function(value)
								return { pass = value > 10, message = "not rich" }
							end,
						})
						beforeAll(function(context)
							context.bank = "Main"
						end)
						beforeEach(function(context)
							context.coins = 5
						end)
						afterEach(function() end)
						afterAll(function() end)
						describe("vault", function()
							it("holds coins", function(context)
								expect(context.coins).to:equal(5)
								expect(context.bank).to.equal("Main")
								expect(20).to.be.rich()
								expect(5).never.to.be.rich()
								expect(1).to.be.a("number")
								expect(nil).never.to.be.ok()
								expect(1).to.be.near(1.05, 0.1)
								expect(function()
									error("no coins")
								end).to.throw("coins")
								expect(function()
									context.coins = 6
								end).to.throw("Cannot reassign coins in context")
							end)
							it("is rich", function()
								expect(5).to.be.rich()
							end)
							it("calls fail", function()
								fail("by hand")
							end)
							itSKIP("is skipped", function() end)
							itFIXME("is broken", function() end)
						end)
						describe("closed", function()
							SKIP()
							it("never opens", function() end)
						end)
						describe("later", function()
							FIXME("soon")
							it("never runs", function() end)
						end)
					end
				]],
			},
			{
				name = "Focus.spec",
				body = [[
					return function()
						it("is left out", function() end)
						describe("chosen", function()
							FOCUS()
							it("runs", function() end)
						end)
						fit("runs too", function() end)
					end
				]],
			},
		})
		local function statuses(result: any): { [string]: string }
			local out = {}
			for _, case in result.tests do
				out[case.name] = case.status
			end
			return out
		end
		expect(results[1].tests[1].error).toBeNil()
		expect(statuses(results[1])).toEqual({
			["Bank \u{203A} vault \u{203A} holds coins"] = "passed",
			["Bank \u{203A} vault \u{203A} is rich"] = "failed",
			["Bank \u{203A} vault \u{203A} calls fail"] = "failed",
			["Bank \u{203A} vault \u{203A} is skipped"] = "skipped",
			["Bank \u{203A} vault \u{203A} is broken"] = "skipped",
			["Bank \u{203A} closed \u{203A} never opens"] = "skipped",
			["Bank \u{203A} later \u{203A} never runs"] = "skipped",
		})
		expect(results[1].tests[2].error).toContain("not rich")
		expect(results[1].tests[3].error).toContain("by hand")
		expect(statuses(results[2])).toEqual({
			["Focus \u{203A} is left out"] = "skipped",
			["Focus \u{203A} chosen \u{203A} runs"] = "passed",
			["Focus \u{203A} runs too"] = "passed",
		})
	end)

	test("Jest-Lua specs run with each, skip, only, todo, hooks and jest's mocks and timers", function()
		local results = run({
			{
				name = "Cart.spec",
				body = [[
					local J = require(script.Parent.JestGlobals)
					local jest = J.jest
					local log = {}
					J.beforeAll(function() table.insert(log, "all") end)
					J.beforeEach(function() table.insert(log, "each") end)
					J.afterEach(function() end)
					J.afterAll(function() end)
					J.describe("cart", function()
						J.it.each({ { 1, 2, 3 }, { 2, 2, 4 } })("adds %d and %i to %f", function(a, b, sum)
							J.expect(a + b).toBe(sum)
						end)
						J.test.each({ { item = "sword", price = 5 } })("prices $item at $price (#%#) %%", function(row)
							J.expect(row.price).toBe(5)
						end)
						J.it.skip.each({ { 1 } })("skips %s", function() end)
						J.xit("is skipped", function() end)
						J.it.todo("pays")
						J.it("has no body yet")
						J.it("waits on fake timers", function()
							jest.useFakeTimers()
							local fired = jest.fn()
							J.expect(jest.getTimerCount()).toBe(0)
							jest.advanceTimersByTime(2000)
							jest.setSystemTime(5000)
							jest.useRealTimers()
							J.expect(fired).never.toHaveBeenCalled()
							J.expect(jest.isMockFunction(fired)).toBe(true)
						end, 5000)
						J.it("refuses what jest does not have here", function()
							J.expect(function()
								return jest.mocked
							end).toThrow("jest.mocked is not supported by playthrough test yet")
							J.expect(log[1]).toBe("all")
						end)
					end)
					J.describe.each({ { "red" }, { "blue" } })("in %s", function(colour)
						J.it("paints", function()
							J.expect(colour).never.toBe("green")
						end)
					end)
					J.xdescribe("closed", function()
						J.it("never runs", function() end)
					end)
					J.describe.skip.each({ { 1 } })("skipped %d", function()
						J.it("never runs", function() end)
					end)
				]],
			},
			{
				name = "Only.spec",
				body = [[
					local J = require(script.Parent.JestGlobals)
					J.it("is left out", function() end)
					J.fit("runs", function() end)
					J.it.only.each({ { 1 } })("runs %d", function() end)
					J.fdescribe("chosen", function()
						J.it("runs inside", function() end)
					end)
					J.describe.only.each({ { 2 } })("chosen %d", function()
						J.it("runs too", function() end)
					end)
				]],
			},
		})
		local function statuses(result: any): { [string]: string }
			local out = {}
			for _, case in result.tests do
				out[case.name] = case.status
			end
			return out
		end
		local S = " \u{203A} "
		expect(results[1].error).toBeNil()
		expect(statuses(results[1])).toEqual({
			[`cart{S}adds 1 and 2 to 3`] = "passed",
			[`cart{S}adds 2 and 2 to 4`] = "passed",
			[`cart{S}prices sword at 5 (#0) %`] = "passed",
			[`cart{S}skips 1`] = "skipped",
			[`cart{S}is skipped`] = "skipped",
			[`cart{S}pays`] = "skipped",
			[`cart{S}has no body yet`] = "passed",
			[`cart{S}waits on fake timers`] = "passed",
			[`cart{S}refuses what jest does not have here`] = "passed",
			[`in red{S}paints`] = "passed",
			[`in blue{S}paints`] = "passed",
			[`closed{S}never runs`] = "skipped",
			[`skipped 1{S}never runs`] = "skipped",
		})
		expect(statuses(results[2])).toEqual({
			["is left out"] = "skipped",
			["runs"] = "passed",
			["runs 1"] = "passed",
			[`chosen{S}runs inside`] = "passed",
			[`chosen 2{S}runs too`] = "passed",
		})
	end)
end)
