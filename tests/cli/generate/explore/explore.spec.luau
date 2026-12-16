--!strict
-- The explorer: tests from running a module, each expecting exactly what a call did.
local Playthrough = require("../../../../packages/runtime/src")
local explore = require("../../../../packages/cli/src/generate/explore")
local render = require("../../../../packages/cli/src/generate/explore/render")
local fs = require("@lune/fs")
local inspect = require("../../../../packages/cli/src/generate/inspect")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local FIXTURES = "tests/cli/generate/explore/fixtures"
local RUNTIME = "packages/runtime/src"
local SPEC = "build/explore/Shop.spec.luau"

local function plan(module: string, options: { [string]: any }?): explore.Plan
	local given: { [string]: any } = options or {}
	return explore.plan(inspect.module(module, {}), given.specFile or SPEC, {
		runtime = RUNTIME,
		existing = given.existing,
		member = given.member,
		specs = given.specs,
	})
end

-- One test's code from a plan, by its name.
local function code(made: explore.Plan, name: string): string?
	for _, each in made.tests do
		if each.name == name then
			return each.code
		end
	end
	return nil
end

local shop = plan(`{FIXTURES}/Shop.luau`)

return Playthrough.spec(function()
	describe("a new spec", function()
		test("expects the exact value each call returned", function()
			expect(code(shop, "price(1) returns 10")).toBe(
				'test("price(1) returns 10", function()\n\texpect(Shop.price(1)).toBe(10)\nend)'
			)
			expect(code(shop, 'split("text") returns "TEXT", 4')).toContain(
				'local first, second = Shop.split("text")\n\texpect(first).toBe("TEXT")\n\texpect(second).toBe(4)'
			)
			expect(code(shop, "many() returns 1, 2, 3, 4, 5")).toContain("expect(fifth).toBe(5)")
			expect(code(shop, "handlers() returns a table")).toContain(
				'expect(Shop.handlers()).toEqual({ name = "buy", run = expect.any("function") })'
			)
			expect(code(shop, "counter() returns a function")).toContain(
				'expect(typeof(Shop.counter())).toBe("function")'
			)
			expect(code(shop, "loop() returns a table")).toContain('expect(typeof(Shop.loop())).toBe("table")')
			expect(code(shop, "stock() returns a table")).toContain("expect(#Shop.stock()).toBe(2000)")
			expect(code(shop, "noop() runs")).toContain("\tShop.noop()\nend)")
		end)

		test("expects the error a call raised, by its message", function()
			expect(code(shop, 'price(-1) errors with "level must be 0 or more"')).toBe(
				"test('price(-1) errors with \"level must be 0 or more\"', function()\n"
					.. '\texpect(function()\n\t\tShop.price(-1)\n\tend).toThrow("level must be 0 or more")\nend)'
			)
			expect(code(shop, 'explain() errors with "out of stock"')).toContain('end).toThrow("out of stock")')
			expect(code(shop, "refuse() errors")).toContain("end).toThrow()")
		end)

		test("expects what a call changed: its arguments, its object, the mocked libraries", function()
			expect(code(shop, 'add({ "text" }, "text") changes items')).toContain(
				'local items = { "text" }\n\tShop.add(items, "text")\n\texpect(items).toEqual({ "text", "text" })'
			)
			expect(code(shop, "earn(1) changes shop")).toContain(
				'local shop = Shop.new("text")\n\tshop:earn(1)\n\texpect(shop).toEqual({ coins = 1, owner = "text" })'
			)
			expect(code(shop, 'save("text") calls fs.writeFile')).toContain(
				'expect(fs.writeFile).toHaveBeenCalledWith("text", "saved")'
			)
			expect(shop.text).toContain('local fs = Playthrough.mock("@lune/fs")\nlocal Shop = require(')
			expect(shop.text).never.toContain("@lune/process")
		end)

		test("arguments it cannot build are empty tables, or left out when optional", function()
			expect(code(shop, 'describe({}) returns "table"')).toContain('expect(Shop.describe({})).toBe("table")')
			expect(code(shop, "maybe() returns true")).toContain("expect(Shop.maybe()).toBe(true)")
			expect(code(shop, 'greet() returns "hi you"')).toContain('expect(Shop.greet()).toBe("hi you")')
			expect(code(shop, "apply(1, discount) returns 1")).toContain(
				"local function discount()\n\t\treturn 1\n\tend\n\texpect(Shop.apply(1, discount)).toBe(1)"
			)
		end)

		test("a value too wide for one line is spread out, and nil is expected as nil", function()
			expect(code(shop, "catalog() returns a table")).toContain(
				`local result = Shop.catalog()\n\texpect(result).toEqual(\{\n\t\t"{string.rep("x", 50)}",`
			)
			expect(code(shop, 'find("text") returns nil')).toContain('expect(Shop.find("text")).toBeNil()')
		end)

		test("a long error message is cut, never inside a character", function()
			local name = `complain() errors with "a{string.rep(utf8.char(233), 19)}..."`
			expect(code(shop, name)).toContain(`end).toThrow("a{string.rep(utf8.char(233), 49)}")`)
		end)

		test("an argument named like a local of the test gets a name of its own", function()
			expect(code(shop, "fill({ 1 }) changes resultValue")).toContain(
				"local resultValue = { 1 }\n\tShop.fill(resultValue)\n\texpect(resultValue).toEqual({ 1, 1 })"
			)
		end)

		test("an object that holds itself is checked by its type", function()
			local node = plan(`{FIXTURES}/Node.luau`)
			expect(code(node, 'rename("text") changes node')).toContain(
				'node:rename("text")\n\texpect(typeof(node)).toBe("table")'
			)
			expect(node.findings).toEqual({ "Node.wait() never finished: timed out after 2s" })
		end)

		test("names a call with long arguments by the member, and gives each argument a line", function()
			expect(code(shop, 'label returns "text (text/text): 1"')).toContain(
				'\tlocal item = { description = "text", category = "text", subcategory = "text", price = 1 }\n'
					.. '\texpect(Shop.label(item)).toBe("text (text/text): 1")'
			)
		end)

		test("crashes and hangs are findings, never tests", function()
			expect(shop.findings).toEqual({
				"Shop.crash({ name = \"text\", price = 1 }) crashed: attempt to index nil with 'value'",
				"Shop.spin(math.huge) never finished: playthrough: stopped, a loop ran too long",
			})
			for _, each in shop.tests do
				expect(each.name).never.toMatch("^crash%(%{ name")
				expect(each.name).never.toMatch("^spin%(math.huge%)")
			end
		end)

		test("cuts off a call that never ends, even one that catches the stop or reads a field per step", function()
			local started = os.clock()
			local hang = plan(`{FIXTURES}/Hang.luau`, { specFile = "build/explore/Hang.spec.luau" })
			expect(os.clock() - started).toBeLessThan(60)
			expect(hang.findings).toContain("Hang.swallow() never finished: playthrough: stopped, a loop ran too long")
			for _, each in hang.tests do
				expect(#each.code).toBeLessThan(2000) -- a learned `skip` holds a few steps, not millions
			end
		end)

		test(
			"a value that names this machine's folders is left out; one that changes is checked by its type",
			function()
				expect(shop.dropped).toEqual({ "Shop.folder(): what it gives holds this machine's folders" })
				expect(code(shop, "now() returns a number")).toContain(
					'expect(Shop.now()).toEqual(expect.any("number"))'
				)
			end
		)

		test("starts with what it is, and is the same file each time", function()
			expect(shop.text).toContain(
				"-- Characterises tests/cli/generate/explore/fixtures/Shop.luau as it behaves today (playthrough\n"
			)
			expect(shop.text).toContain('local Shop = require("../../tests/cli/generate/explore/fixtures/Shop")')
			expect(plan(`{FIXTURES}/Shop.luau`, { member = "price" }).tests[1].name).toBe("price(1) returns 10")
			expect(#plan(`{FIXTURES}/Shop.luau`, { member = "nothing" }).tests).toBe(0)
		end)
	end)

	describe("the search", function()
		local found = plan(`{FIXTURES}/Search.luau`, { specs = {} })

		test("tries the numbers the source compares against, and keeps one that takes another branch", function()
			expect(code(found, 'grade(50) returns "B"')).toContain('expect(Search.grade(50)).toBe("B")')
			expect(code(found, 'grade(90) returns "A"')).toContain('expect(Search.grade(90)).toBe("A")')
			expect(code(found, 'grade(51) returns "B"')).toBeNil() -- the same branch as grade(50)
		end)

		test(
			"tries what no one change finds: a field equal to another argument, a string the pattern matches, the settings it requires and a length it compares",
			function()
				local guessed = plan(`{FIXTURES}/Guess.luau`)
				expect(code(guessed, 'owner({ from = 1 }, 1) returns "mine"')).never.toBeNil()
				expect(code(guessed, 'year("1111-11") returns 1111')).never.toBeNil()
				expect(code(guessed, "fits(64) returns true")).never.toBeNil()
				expect(code(guessed, 'price("sword") returns 10')).never.toBeNil()
				expect(code(guessed, 'seat returns "full"')).toContain(
					'Guess.seat({ "text", "text", "text", "text", "text" })'
				)
			end
		)

		test("changes a field it learned to text, when the code checks its type", function()
			expect(code(plan(`{FIXTURES}/Guess.luau`), 'label({ id = "text" }) returns "#text"')).never.toBeNil()
		end)

		test("passes the state each call returns to the calls that take it", function()
			local guessed = plan(`{FIXTURES}/Guess.luau`)
			expect(code(guessed, 'count(cart, "text") returns 1')).toContain("local cart = Guess.add(")
		end)

		test("learns an argument of no type from what the code does with it", function()
			expect(code(found, "total({ count = 0, price = 1 }) returns 0")).toContain(
				"expect(Search.total({ count = 0, price = 1 })).toBe(0)"
			)
			expect(code(found, "cap({ max = 1 }) returns 1")).never.toBeNil() -- learned from math.min's error
			expect(found.findings).toEqual({
				"Search.total({}) crashed: attempt to perform arithmetic (mul) on nil",
				"Search.cap({}) crashed: invalid argument #1 to 'min' (number expected, got nil)",
			})
		end)

		test("spreads an argument too wide for one line over lines", function()
			expect(code(found, 'card returns "text of text"')).toContain(
				'\tlocal profile = {\n\t\tcountry = "text",\n\t\tguild = "text",'
			)
		end)

		test("past its time it keeps the calls it made and stops searching", function()
			local budget = explore.BUDGET
			explore.BUDGET = 0
			local quick = plan(`{FIXTURES}/Search.luau`)
			explore.BUDGET = budget
			expect(code(quick, 'grade(1) returns "C"')).never.toBeNil()
			expect(code(quick, 'grade(50) returns "B"')).toBeNil()
		end)

		test("calls the functions of an object a call returned, and calls them again after another", function()
			expect(code(found, "counter().add(1) returns 1")).toBe(
				'test("counter().add(1) returns 1", function()\n'
					.. "\tlocal counter = Search.counter()\n"
					.. "\texpect(counter.add(1)).toBe(1)\nend)"
			)
			expect(code(found, 'after add(1), counter().get() returns "1 so far"')).toBe(
				"test('after add(1), counter().get() returns \"1 so far\"', function()\n"
					.. "\tlocal counter = Search.counter()\n"
					.. "\tcounter.add(1)\n"
					.. '\texpect(counter.get()).toBe("1 so far")\nend)'
			)
		end)

		test("passes what one function makes to the functions that take its type", function()
			local timer = plan(`{FIXTURES}/Timer.luau`)
			expect(code(timer, "tick(state, 1) returns true")).toBe(
				'test("tick(state, 1) returns true", function()\n'
					.. "\tlocal state = Timer.start(1)\n"
					.. "\texpect(Timer.tick(state, 1)).toBe(true)\n"
					.. "\texpect(state).toEqual({ done = true, left = 0 })\nend)"
			)
		end)

		test("writes an edge case only when it does other than the first call", function()
			local timer = plan(`{FIXTURES}/Timer.luau`)
			expect(code(shop, "price(0) returns 0")).never.toBeNil()
			expect(code(timer, "tick({ left = 1, done = true }, 0) returns false")).toBeNil()
		end)

		test("an error that only repeats an argument's text is not a new one", function()
			local lookups = 0
			for _, each in found.tests do
				lookups += if each.member == "lookup" then 1 else 0
			end
			expect(lookups).toBe(1) -- its edge cases, "" and a long string, raise the same error
			expect(code(found, 'lookup("A") errors with "A is not a setting"')).toBeNil()
		end)

		test("tests functions the module only gains as it runs", function()
			expect(code(found, "double(1) returns 2")).toContain("expect(Search.double(1)).toBe(2)")
		end)

		test("keeps the call that catches a code change the others miss, and names the changes none catch", function()
			-- total({ count = 1, price = 1 }) returns 1 either way when `*` becomes `/`; count 0 tells them apart.
			expect(code(found, "total({ count = 0, price = 1 }) returns 0")).never.toBeNil()
			expect(code(found, "total({ count = 1, price = 1 }) returns 1")).toBeNil()
			expect(found.survivors).toContainEqual({
				line = 69,
				change = "* -> /",
				code = "return value * 1",
				likely = "x * 1 is x / 1",
			})
		end)

		test("says what the specs reached and caught before the tests and after", function()
			local before, after = found.before :: any, found.after :: any
			expect({ before.lines, before.killed }).toEqual({ 0, 0 })
			expect(after.lines).toBe(after.linesTotal)
			expect(after.killed).toBeGreaterThan(0)
		end)

		test("keeps what it learned when a round has more calls than it runs", function()
			local cap = explore.POOL
			explore.POOL = 20
			local crowded = plan(`{FIXTURES}/Guess.luau`)
			explore.POOL = cap
			expect(code(crowded, 'owner({ from = 1 }, 1) returns "mine"')).never.toBeNil()
			expect(code(crowded, 'label({ id = "text" }) returns "#text"')).never.toBeNil()
		end)

		test("changes each field of a wide record, and names a call by the branch it took", function()
			expect(code(found, "valid returns false when profile.score < 0")).never.toBeNil()
		end)

		test("learns the shape of a record whose fields it could not know", function()
			expect(code(shop, "crash({ missing = { value = true } }) returns true")).toContain(
				"expect(Shop.crash({ missing = { value = true } })).toBe(true)"
			)
		end)
	end)

	describe("a module that needs the engine", function()
		local engine = plan(`{FIXTURES}/Engine.luau`, { specFile = "build/explore/Engine.spec.luau" })

		test("each test makes a stage and requires the module in it, with what it lacks stubbed", function()
			expect(engine.text).toContain(
				"\tlocal stage: any, Engine: any\n\ttest.beforeEach(function()\n\t\tstage = Playthrough.backstage()\n"
					.. '\t\tstage:stub("StudioTestService", "GetTestArgs", function() end)\n'
					.. '\t\tEngine = stage:require("tests/cli/generate/explore/fixtures/Engine.luau")\n\tend)'
			)
			expect(engine.text).never.toContain("local Engine = require")
			expect(code(engine, "count() returns 0")).toContain("expect(Engine.count()).toBe(0)")
		end)

		test("expects an Instance by its class and full name, and what the stage printed", function()
			expect(code(engine, "part() returns a Part")).toContain(
				'local result = Engine.part()\n\texpect(result.ClassName).toBe("Part")\n'
					.. '\texpect(result:GetFullName()).toBe("Block")'
			)
			expect(code(engine, 'shout("text") prints')).toContain(
				'expect(stage:output()).toEqual({ { kind = "print", text = "text" } })'
			)
		end)

		test("runs the stage's waits and delays before it reads what a call changed", function()
			expect(code(engine, 'later({ "text" }) changes log')).toContain(
				'Engine.later(log)\n\tstage:advance(3)\n\texpect(log).toEqual({ "text", "done" })'
			)
		end)

		test("passes a player who joined where a parameter is one by type, name or use", function()
			local roster = plan(`{FIXTURES}/Roster.luau`, { specFile = "build/explore/Roster.spec.luau" })
			local joined = "local player = stage:join(1)\n\tstage:spawn(player)\n\t"
			expect(code(roster, 'name(player) returns "Player1"')).toContain(
				joined .. 'expect(Roster.name(player)).toBe("Player1")'
			)
			expect(code(roster, "id(player) returns 1")).toContain(joined .. "expect(Roster.id(player)).toBe(1)")
			expect(code(roster, 'owner(player) returns "Player1 owns it"')).toContain(joined)
			expect(code(roster, 'root(player) returns "HumanoidRootPart"')).toContain(joined)
			expect(code(roster, "health(character) returns 100")).toContain(
				"local player = stage:join(1)\n\tlocal character = stage:spawn(player)\n"
			)
			expect(code(roster, 'label(Instance.new("Part")) returns "Part"')).never.toBeNil()
		end)

		test("leaves an existing spec as it is", function()
			local merged = plan(`{FIXTURES}/Engine.luau`, { existing = "return 1\n" })
			expect(merged.problem).toMatch("uses the engine; its tests each make a stage")
		end)
	end)

	describe("a module that reads the clock or waits", function()
		test("gets fake timers, runs the waits a call started, and checks what reads the clock by its type", function()
			local cooldown = plan(`{FIXTURES}/Cooldown.luau`)
			expect(cooldown.text).toContain(
				"\ttest.beforeEach(function()\n\t\tPlaythrough.timers.useFake()\n"
					.. "\t\tPlaythrough.timers.setSystemTime(0)\n\tend)"
			)
			-- Run again with os.time starting later, what reads the clock is checked by its type.
			expect(code(cooldown, "stamp() returns a number")).toContain(
				'expect(Cooldown.stamp()).toEqual(expect.any("number"))'
			)
			expect(code(cooldown, "since() returns a table")).toContain(
				'expect(Cooldown.since()).toEqual({ label = "since", started = expect.any("number") })'
			)
			expect(code(cooldown, 'later({ "text" }) changes log')).toContain(
				'Cooldown.later(log)\n\tPlaythrough.timers.advance(2)\n\texpect(log).toEqual({ "text", "done" })'
			)
		end)
	end)

	describe("a record of functions", function()
		test("is passed as a mock, and the test checks the calls the module made to it", function()
			local notify = plan(`{FIXTURES}/Notify.luau`)
			expect(code(notify, 'shout(sender, "text") returns true')).toBe(
				"test('shout(sender, \"text\") returns true', function()\n"
					.. '\tlocal sender = Playthrough.mock({ send = function() end, retries = function() end, name = "text" })\n'
					.. "\tPlaythrough.mocked(sender.send).mockReturnValue(true)\n"
					.. "\tPlaythrough.mocked(sender.retries).mockReturnValue(1)\n"
					.. '\texpect(Notify.shout(sender, "text")).toBe(true)\n'
					.. '\texpect(sender.send).toHaveBeenCalledWith(sender, "TEXT")\nend)'
			)
			expect(code(notify, 'announce(sender, "text") calls sender.send')).toContain(
				"expect(sender.send).toHaveBeenCalledWith(\n\t\tsender,\n"
					.. '\t\t"An announcement for everyone on this server, from the moderators of the game: text"\n\t)'
			)
		end)
	end)

	describe("a module that is one function", function()
		test("calls it as itself", function()
			local switch = plan(`{FIXTURES}/Switch.luau`)
			expect(code(switch, 'Switch(true) returns "on"')).toContain('expect(Switch(true)).toBe("on")')
		end)
	end)

	describe("an existing spec", function()
		test("gains only tests it lacks, and none that need a library mocked", function()
			local existing = 'local Playthrough = require("../../packages/runtime/src")\n'
				.. "local test, expect = Playthrough.test, Playthrough.expect\n"
				.. "return Playthrough.spec(function()\n"
				.. '\ttest("price(1) returns 10", function() end)\n'
				.. "end)\n"
			local merged = plan(`{FIXTURES}/Shop.luau`, { existing = existing })
			expect(merged.text).toContain('local Shop = require("../../tests/cli/generate/explore/fixtures/Shop")')
			expect(code(merged, "price(1) returns 10")).toBeNil()
			expect(code(merged, "price(0) returns 0")).never.toBeNil()
			expect(merged.text).never.toContain("@lune/fs")
			expect(
				table.find(
					merged.dropped,
					'Shop.save("text") calls Lune\'s libraries, which ' .. SPEC .. " does not mock"
				)
			).never.toBeNil()
		end)
	end)

	describe("members with tests", function()
		test("are searched for what their specs leave unrun, and kept only for that", function()
			local file = "build/explore/Graded.spec.luau"
			fs.writeDir("build/explore")
			fs.writeFile(
				file,
				'local Playthrough = require("../../packages/runtime/src")\n'
					.. 'local Search = require("../../tests/cli/generate/explore/fixtures/Search")\n'
					.. "local test, expect = Playthrough.test, Playthrough.expect\n"
					.. "return Playthrough.spec(function()\n"
					.. '\ttest("a B", function() expect(Search.grade(50)).toBe("B") end)\n'
					.. '\ttest("a C", function() expect(Search.grade(1)).toBe("C") end)\n'
					.. "end)\n"
			)
			local report = inspect.module(`{FIXTURES}/Search.luau`, { file })
			local found = explore.plan(report, SPEC, {
				runtime = RUNTIME,
				member = "grade",
				specs = { { file = file, path = { "build", "explore", "Graded" } } },
			})
			fs.removeFile(file)
			expect(code(found, 'grade(90) returns "A"')).never.toBeNil()
			expect(code(found, 'grade(1) returns "C"')).toBeNil() -- the spec reaches that already
			expect((found.before :: any).lines).toBeLessThan((found.after :: any).lines)
		end)
	end)

	describe("modules it cannot run", function()
		test("a member whose object cannot be made is left out, with why", function()
			local broken = plan(`{FIXTURES}/Broken.luau`)
			expect(broken.dropped).toEqual({ "broken:use(): its setup failed: cannot build" })
		end)

		test("a spec that would not load is a problem, never a file", function()
			local real = render.test
			render.test = function(...)
				local made = real(...)
				made.code ..= " oops("
				return made
			end
			local made = plan(`{FIXTURES}/Broken.luau`)
			render.test = real
			expect(made.problem).toMatch("^the generated spec did not load: ")
			expect(made.text).toBeNil()
		end)

		test("a test that fails when the written spec runs is left out, with why", function()
			local real = render.test
			render.test = function(...)
				local made = real(...)
				if made.member == "start" then
					made.code = string.gsub(made.code, "\nend%)$", '\n\terror("changed")\nend)')
				end
				return made
			end
			local made = plan(`{FIXTURES}/Timer.luau`)
			render.test = real
			expect(made.dropped[#made.dropped]).toMatch(
				"^start%(1%) returns .*: it failed when the spec ran: .*changed"
			)
			expect(code(made, "tick(state, 1) returns true")).never.toBeNil()
		end)

		test("one that fails to load, or exports nothing, gives no tests", function()
			fs.writeDir("build/explore")
			fs.writeFile(
				"build/explore/Fails.luau",
				'local M = {}\nfunction M.go(): number\n\treturn 1\nend\nerror("no")\nreturn M\n'
			)
			fs.writeFile("build/explore/Empty.luau", "return {}\n")
			local fails = plan("build/explore/Fails.luau")
			expect(#fails.tests).toBe(0)
			expect(fails.dropped[1]).toMatch("^Fails.go%(%): its setup failed: the spec failed to load: ")
			expect(#plan("build/explore/Empty.luau").tests).toBe(0)
		end)
	end)
end)
