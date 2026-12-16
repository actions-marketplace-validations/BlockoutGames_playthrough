--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Runner = require("../../../../packages/runtime/src/Shared/Spec/Runner")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local task = require("@lune/task")
local test, expect = Playthrough.test, Playthrough.expect

local scheduler: Runner.Scheduler = {
	spawn = function(fn)
		return task.spawn(fn)
	end,
	cancel = function(thread)
		task.cancel(thread)
	end,
	step = function()
		task.wait()
	end,
	clock = os.clock,
}

-- Collects a body and runs it with `context`, returning the results by test name.
local function run(body: () -> (), context: any?): { [string]: any }
	local results = Runner.run(
		Spec.collect(Spec.define(body)),
		{ scheduler = scheduler, context = context, chunkName = "tests/runtime/Shared/Spec/Fixtures.spec.luau" }
	)
	local byName = {}
	for _, result in results do
		byName[result.name] = result
	end
	return byName
end

return Playthrough.spec(function()
	test("every fixture of the test is set up before it and its hooks, and torn down after", function()
		local calls = {}
		local results = run(function()
			local shopTest = Spec.test.extend({
				shop = function(use)
					table.insert(calls, "shop up")
					use({ stock = 3 })
					table.insert(calls, "shop down")
				end,
				unread = function(use)
					table.insert(calls, "unread up")
					use(true)
					table.insert(calls, "unread down")
				end,
			})
			shopTest.describe("shop", function()
				shopTest.beforeEach(function(context)
					table.insert(calls, `hook sees {context.shop.stock}`)
				end)
				shopTest("buys", function(context)
					table.insert(calls, `test sees {context.shop.stock}`)
				end)
			end)
			Spec.test("plain", function(context)
				table.insert(calls, `plain gets {context}`)
			end)
		end)
		expect(results["shop › buys"].status).toBe("passed")
		expect(calls).toEqual({
			"shop up",
			"unread up",
			"hook sees 3",
			"test sees 3",
			"unread down",
			"shop down",
			"plain gets nil",
		})
	end)

	test("teardown runs when the test fails, and a fixture's dependencies come down after it", function()
		local calls = {}
		local results = run(function()
			local withCoins = Spec.test.extend({
				coins = function(use)
					-- Setting up may wait, as a session's commands do.
					task.wait()
					use(100)
					table.insert(calls, "coins down")
				end,
			})
			local shopTest = withCoins.extend({
				-- "price" sorts after "account" but is read by it: it starts there.
				account = function(use, context)
					use({ coins = context.coins, price = context.price })
					table.insert(calls, "account down")
				end,
				price = function(use)
					use(25)
					table.insert(calls, "price down")
				end,
			})
			shopTest("fails", function(context)
				expect(context.account).toEqual({ coins = 100, price = 25 })
				error("broke")
			end)
		end)
		expect(results["fails"].status).toBe("failed")
		expect(results["fails"].error).toContain("broke")
		expect(results["fails"].line).toBe(98)
		expect(calls).toEqual({ "account down", "price down", "coins down" })
	end)

	test("a fixture read before its turn that waits, and fixtures that read each other, are named", function()
		local results = run(function()
			local early = Spec.test.extend({
				account = function(use, context)
					use(context.slow)
				end,
				slow = function(use)
					task.wait()
					use(1)
				end,
			})
			local tangled = Spec.test.extend({
				left = function(use, context)
					use(context.right)
				end,
				right = function(use, context)
					use(context.left)
				end,
			})
			early("early", function() end)
			tangled("cycle", function() end)
		end)
		expect(results["early"].error).toContain(
			'fixture "slow" was read before it was set up, and it waits while it sets up: declare it in an earlier test.extend'
		)
		expect(results["cycle"].error).toContain('fixtures "right" and "left" read each other')
	end)

	test("extend chains, and the context shows through with its methods", function()
		local session = {
			name = "session",
			greet = function(self: any, who: string): string
				return `{self.name} greets {who}`
			end,
		}
		local seen = {}
		local results = run(function()
			local base = Spec.test.extend({
				player = function(use)
					use("alice")
				end,
			})
			local extended = base.extend({
				greeting = function(use, context)
					use(context:greet(context.player))
				end,
			})
			extended.beforeEach(function(context)
				table.insert(seen, `hook sees {context.player}`)
			end)
			extended.describe("block", function()
				extended("greets", function(context)
					table.insert(seen, context.greeting)
				end)
				extended.skip("skipped", function() end)
			end)
		end, session)
		expect(results["block › greets"].status).toBe("passed")
		expect(results["block › skipped"].status).toBe("skipped")
		expect(seen).toEqual({ "hook sees alice", "session greets alice" })
	end)

	test("a fixture that fails names itself, in setup and in teardown", function()
		local results = run(function()
			local function only(name: string, fixture: Spec.Fixture)
				Spec.test.extend({ [name] = fixture })(name, function() end)
			end
			only("shop", function()
				error("no stock table")
			end)
			only("lazy", function() end)
			only("leaky", function(use)
				use(1)
				error("could not close")
			end)
			only("loop", function(use, context)
				use(context.loop)
			end)
		end)
		expect(results["shop"].error).toContain('fixture "shop" failed: ')
		expect(results["shop"].error).toContain("no stock table")
		expect(results["lazy"].error).toContain('fixture "lazy" failed: it returned without calling use(value)')
		expect(results["leaky"].error).toContain('fixture "leaky" failed in its teardown: ')
		expect(results["loop"].error).toContain('fixture "loop" depends on itself')
	end)

	test("extend refuses what is not a table of functions", function()
		expect(function()
			Spec.test.extend({ shop = 3 } :: any)
		end).toThrow("fixtures is a table of name = function(use, context)")
	end)

	test("a test with fixtures still reads the session's own values, and nothing else without one", function()
		local seen = {}
		local withShop = Spec.test.extend({
			shop = function(use)
				use("open")
			end,
		})
		run(function()
			withShop("with a session", function(context)
				table.insert(seen, context.clients)
				table.insert(seen, context.shop)
			end)
		end, { clients = 2 })
		run(function()
			withShop("alone", function(context)
				table.insert(seen, context.clients == nil)
			end)
		end)
		expect(seen).toEqual({ 2, "open", true } :: { any })
	end)
end)
