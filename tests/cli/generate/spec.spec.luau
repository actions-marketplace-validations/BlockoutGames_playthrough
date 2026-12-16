--!strict
local fs = require("@lune/fs")
local Playthrough = require("../../../packages/runtime/src")
local inspect = require("../../../packages/cli/src/generate/inspect")
local spec = require("../../../packages/cli/src/generate/spec")
local values = require("../../../packages/cli/src/generate/values")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local MATH = [[
local MathUtil = {}
export type Range = { low: number, high: number, label: string? }
function MathUtil.add(a: number, b: number): number
	return a + b
end
function MathUtil.clamp(value: number, range: Range): number
	return value
end
function MathUtil.log(message: string?)
	print(message)
end
return MathUtil
]]

local ROOTS = { unit = "tests/unit", integration = "tests/integration", e2e = "tests/e2e" }

local function report(): inspect.Report
	local members, types = inspect.source(MATH)
	return {
		version = 1,
		module = "src/shared/MathUtil.luau",
		name = "MathUtil",
		members = members,
		types = types,
		specs = {},
	}
end

local STORE = [[
local Store = {}
Store.__index = Store
function Store.new(name: string): Store
	return setmetatable({}, Store) :: any
end
function Store:count(): number?
	return nil
end
function Store.find(id: Thing): Thing
	return id
end
function Store.pair(): (number, string)
	return 1, ""
end
function Store.rest(): ...number
	return 1
end
function Store.clear(): ()
end
function Store.each(callback: () -> number, test: () -> string, maybe: Thing?)
end
function Store.raw(value, ...: number)
end
function Store.place(a: Vector3, b: Vector3, c: Vector3, d: Vector3, e: Vector3, f: Vector3)
end
function Store.load(settings: { firstSetting: Owner, secondSetting: Owner, thirdSetting: Owner, fourthSetting: Owner })
end
function Store.aMemberWhoseNameIsSoLongThatItsTodoLineRunsPastTheColumnLimitThatStyLuaKeeps(): Thing?
	return nil
end
return Store
]]

local function store(): inspect.Report
	local members, types = inspect.source(STORE)
	return { version = 1, module = "src/Store.luau", name = "Store", members = members, types = types, specs = {} }
end

-- The main test of each member, by member name.
local function mains(tests: { spec.Test }): { [string]: spec.Test }
	local out = {}
	for _, generated in tests do
		if generated.kind == "main" then
			out[generated.member] = generated
		end
	end
	return out
end

local function names(tests: { spec.Test }): { string }
	local out = {}
	for _, generated in tests do
		table.insert(out, generated.name)
	end
	return out
end

return Playthrough.spec(function()
	describe("values", function()
		test("builds an example of each type, and nil for what it does not know", function()
			local aliases = { Range = "{ low: number, high: number, label: string? }" }
			expect(values.example("number", aliases)).toBe("1")
			expect(values.example("string?", aliases)).toBe('"text"')
			expect(values.example("Range", aliases)).toBe("{ low = 1, high = 1 }")
			expect(values.example("{ string }", aliases)).toBe('{ "text" }')
			expect(values.example("(value: any) -> boolean", aliases)).toBe("function() return true end")
			expect(values.example("() -> ()", aliases)).toBe("function() end")
			expect(values.example('"left" | "right"', aliases)).toBe('"left"')
			expect(values.example("Vector3", aliases)).toBe("Vector3.new(1, 2, 3)")
			expect(values.example("Enum.KeyCode", aliases)).toBe("Enum.KeyCode:GetEnumItems()[1]")
			expect(values.example("Owner", aliases)).toBeNil()
		end)

		test("builds a record of functions as a mock, each returning an example of its result", function()
			local aliases =
				{ Sender = "{ send: (self: any, text: string) -> boolean, log: (any) -> any, id: number, }" }
			expect(values.interface("Sender", aliases, "sender")).toEqual({
				"local sender = Playthrough.mock({ send = function() end, log = function() end, id = 1 })",
				"Playthrough.mocked(sender.send).mockReturnValue(true)",
			})
			expect(values.interface("{ id: number }", aliases, "x")).toBeNil() -- no functions
			expect(values.interface("{ [string]: () -> () }", aliases, "x")).toBeNil()
			expect(values.interface("{ run: () -> (), owner: Owner }", aliases, "x")).toBeNil()
			expect(values.interface("number", aliases, "x")).toBeNil()
		end)

		test("knows optional types and what typeof gives", function()
			expect((select(2, values.optional("number?")))).toBe(true)
			expect((select(2, values.optional("(string | nil)")))).toBe(true)
			expect((values.optional("(string | nil)"))).toBe("string")
			expect((select(2, values.optional("number")))).toBe(false)
			expect(values.kind('"a" | "b"', {})).toBe("string")
			expect(values.kind("{ [string]: number }", {})).toBe("table")
			expect(values.kind("number | string", {})).toBeNil()
		end)

		test("builds no example for what it cannot build, and knows a type's kind in more spellings", function()
			local aliases = { Node = "{ next: Node }", Ping = "Pong", Pong = "Ping" }
			expect(values.example("{ }", aliases)).toBe("{}")
			expect(values.example("{ [string]: number }", aliases)).toBe("{ text = 1 }")
			expect(values.example("{ [number]: string }", aliases)).toBe('{ "text" }')
			expect(values.example("{ [Enum.KeyCode]: number }", aliases)).toBe("{}")
			expect(values.example("{ [string]: () -> number }", aliases)).toBe("{}")
			expect(values.example("{ name: string, 2: number }", aliases)).toBeNil()
			expect(values.example("{ owner: Owner }", aliases)).toBeNil()
			expect(values.example("Node", aliases)).toBeNil()
			expect(values.example("any", aliases)).toBe("{}")
			expect(values.example("Owner | Thing", aliases)).toBeNil()
			expect(values.kind("Ping", aliases)).toBeNil()
			expect(values.kind("true", aliases)).toBe("boolean")
			expect(values.kind("() -> ()", aliases)).toBe("function")
		end)

		test("edge cases per type", function()
			local function labels(text: string): { string }
				local out = {}
				for _, edge in values.edges(text, {}) do
					table.insert(out, edge.label)
				end
				return out
			end
			expect(labels("number")).toEqual({ "0", "a negative number", "a huge number", "NaN" })
			expect(labels("string?")).toEqual({ "an empty string", "a long string", "nil" })
			expect(labels("boolean")).toEqual({ "false" })
			expect(labels("{ number }")).toEqual({ "an empty table" })
			expect(labels("CFrame")).toEqual({ "the identity CFrame" })
			expect(labels("any")).toEqual({ "a number", "text" })
			expect(labels("string | BigNum")).toEqual({ "an empty string", "a long string" })
		end)
	end)

	describe("tests", function()
		test("a test per behaviour slot: the call with typed arguments, a typed check and a TODO", function()
			local generated = spec.memberTests(report().members[1], "MathUtil", report())
			expect(generated[1].name).toBe("add returns a number for two numbers")
			expect(generated[1].code).toBe(table.concat({
				'test("add returns a number for two numbers", function()',
				"\tlocal result = MathUtil.add(1, 1)",
				"\t-- TODO: expect(result).toEqual(<the exact value>)",
				'\texpect(typeof(result)).toBe("number")',
				"end)",
			}, "\n"))
			expect(generated[1].snippet).toContain("MathUtil.add(${1:1}, ${2:1})")
			expect(generated[9].name).toBe("add handles NaN for b")
			expect(generated[9].code).toContain("MathUtil.add(1, 0 / 0)")
			expect(#generated).toBe(9)
		end)

		test(
			"a record argument is built from the module's type, and a function without a result must not throw",
			function()
				local all = spec.tests(report(), "MathUtil")
				local clamp = all[10]
				expect(clamp.name).toBe("clamp returns a number for a number and a Range")
				expect(clamp.code).toContain("MathUtil.clamp(1, { low = 1, high = 1 })")
				local log = all[#all - 3]
				expect(log.name).toBe("log runs with a string")
				expect(log.code).toContain("end).never.toThrow()")
				expect(all[#all].name).toBe("log handles nil for message")
				expect(all[#all].code).toContain("\t\tMathUtil.log()") -- a trailing nil is left out
			end
		)
		test("each kind of member gets the call and check that fits it", function()
			local all = spec.tests(store(), "Store")
			local main = mains(all)
			expect(main.new.name).toBe("new creates a Store from a string")
			expect(main.count.code).toContain('\tlocal store = Store.new("text")\n\tlocal result = store:count()')
			expect(main.count.code).toContain('expect(result == nil or typeof(result) == "number").toBe(true)')
			expect(main.find.name).toBe("find returns a Thing for a Thing")
			expect(main.find.code).toContain("-- TODO: pass a real Thing for id")
			expect(main.find.code).toContain("Store.find({} :: any)")
			expect(main.find.code).toContain("expect(result).toBeDefined()")
			expect(main.pair.name).toBe("pair returns a number")
			expect(main.rest.name).toBe("rest returns a value")
			expect(main.clear.name).toBe("clear runs")
			expect(main.each.code).toContain("local function callback()\n\t\treturn 1\n\tend")
			expect(main.each.code).toContain("local function testFunction()")
			expect(main.each.code).toContain("Store.each(callback, testFunction)")
			expect(main.raw.name).toBe("raw runs with a value and a number")
			local rawEdges = 0
			for _, generated in all do
				if generated.member == "raw" and generated.kind == "edge" then
					rawEdges += 1
				end
			end
			expect(rawEdges).toBe(0) -- an untyped value and ... have no edge cases
		end)

		test("a call too wide for one line puts each argument on its own, other lines stay whole", function()
			local main = mains(spec.tests(store(), "Store"))
			expect(main.place.code).toContain("\t\tStore.place(\n\t\t\tVector3.new(1, 2, 3),\n")
			expect(main.load.code).toContain(
				"\t-- TODO: pass a real { firstSetting: Owner, secondSetting: Owner, thirdSetting: Owner, fourthSetting: Owner } for settings\n"
			)
			local long = main.aMemberWhoseNameIsSoLongThatItsTodoLineRunsPastTheColumnLimitThatStyLuaKeeps
			expect(long.code).toContain(
				"\t-- TODO: expect(Store.aMemberWhoseNameIsSoLongThatItsTodoLineRunsPastTheColumnLimitThatStyLuaKeeps(...)).toEqual(<the exact value>)\n"
			)
		end)

		test("a module's local name is a safe Luau name", function()
			local named = report()
			named.name = "3d-Math"
			expect(spec.alias(named)).toBe("Module3dMath")
			named.name = "test"
			expect(spec.alias(named)).toBe("testModule")
		end)
	end)

	describe("types", function()
		test("knows the types of the modules it requires by string, by their qualified names", function()
			fs.writeDir("build/aliases/lib")
			fs.writeFile(
				"build/aliases/Types.luau",
				"export type Point = { x: number, -- across\n\ty: number }\nreturn {}\n"
			)
			fs.writeFile("build/aliases/lib/Inner.lua", "export type Size = number\nreturn {}\n")
			local source = 'local Types = require("./Types")\nlocal Inner = require("@self/Inner")\n'
				.. 'local Gone = require("../gone")\nlocal M = {}\nfunction M.move(p: Types.Point, s: Inner.Size) end\nreturn M\n'
			fs.writeFile("build/aliases/lib/init.luau", source)
			local members, types = inspect.source(source)
			local aliases = spec.typeAliases({
				version = 1,
				module = "build/aliases/lib/init.luau",
				name = "lib",
				members = members,
				types = types,
				specs = {},
			})
			expect(aliases["Types.Point"]).toBe("{ x: number, \n\ty: number }")
			expect(aliases.Point).toBe(aliases["Types.Point"])
			expect(aliases["Inner.Size"]).toBe("number")
			expect(spec.arguments(members[1].params, aliases)).toEqual({ "{ x = 1, y = 1 }", "1" })
		end)

		test("finds a module required by instance in the project's tree", function()
			local function node(file: string?, children: { [string]: any }?): any
				local self: any = { file = file, children = children or {} }
				function self.FindFirstChild(_: any, name: string): any
					return self.children[name]
				end
				for _, child in self.children do
					child.Parent = self
				end
				return self
			end
			local script = node("build/aliases/lib/init.luau")
			node(nil, { init = script, Inner = node("build/aliases/lib/Inner.lua") })
			local storage = node(nil, { Shared = node(nil, { Types = node("build/aliases/Types.luau") }) })
			local tree = {
				game = {
					GetService = function(_: any, name: string): any
						return if name == "ReplicatedStorage" then storage else nil
					end,
				},
				scriptOf = function(): any
					return script
				end,
				fileOf = function(instance: any): string?
					return instance.file
				end,
			}
			local source = 'local ReplicatedStorage = game:GetService("ReplicatedStorage")\n'
				.. "local Types = require(ReplicatedStorage.Shared.Types)\n"
				.. "local Inner = require(script.Parent.Inner)\n"
				.. "local Lost = require(ReplicatedStorage.Missing.Thing)\n"
			expect(spec.requires(source, "build/aliases/lib/init.luau", tree)).toEqual({
				{ name = "Types", file = "build/aliases/Types.luau" },
				{ name = "Inner", file = "build/aliases/lib/Inner.lua" },
			})
		end)
	end)

	describe("where specs go", function()
		test("mirrors the module's path in the level's folder, without src or a leading packages", function()
			expect(spec.location("src/shared/Prices.luau", "unit", ROOTS)).toBe("tests/unit/shared/Prices.spec.luau")
			expect(spec.location("src/shop/Cart/init.luau", "unit", ROOTS)).toBe("tests/unit/shop/Cart.spec.luau")
			local repo = { unit = "tests", integration = "tests/integration", e2e = "tests/e2e" }
			expect(spec.location("packages/runtime/src/Shared/Values.luau", "unit", repo)).toBe(
				"tests/runtime/Shared/Values.spec.luau"
			)
			expect(spec.location("src/shared/Prices.luau", "integration", ROOTS)).toBe(
				"tests/integration/shared/Prices.spec.luau"
			)
		end)

		test("a level folder inside another needs no suffix; a glob gets the level's", function()
			local nested = { unit = "tests", integration = "tests/integration", e2e = "tests/e2e" }
			expect(spec.location("src/Prices.luau", "integration", nested)).toBe("tests/integration/Prices.spec.luau")
			local globbed = { unit = "src/**/*.spec.luau", integration = "tests/integration", e2e = "e2e" }
			expect(spec.location("src/shop/Prices.luau", "unit", globbed)).toBe("src/shop/Prices.unit.luau")
			expect(spec.location("src/integration/Saves.luau", "unit", nested)).toBe(
				"tests/integration/Saves.unit.luau"
			)
		end)

		test("requires Playthrough from the runtime's path, as the example spec does", function()
			expect(spec.runtimeRequire("tests/unit/shop/Prices.spec.luau", "DevPackages/Playthrough")).toBe(
				'local Playthrough = require("../../../DevPackages/Playthrough")'
			)
		end)
	end)

	describe("plan", function()
		test("a new spec file requires the runtime and the module, and holds every test", function()
			local plan = spec.plan(report(), "tests/unit/shared/MathUtil.spec.luau", "DevPackages/Playthrough", nil)
			local text = plan.text :: string
			expect(text).toContain('local MathUtil = require("../../../src/shared/MathUtil")')
			expect(text).toContain('local Playthrough = require("../../../DevPackages/Playthrough")')
			expect(text).toContain('\ttest("add returns a number for two numbers", function()')
			expect(string.sub(text, -6)).toBe("\nend)\n")
		end)

		test("an existing spec keeps every line it had and gains only tests for untested members", function()
			local existing = table.concat({
				"--!strict",
				'local Playthrough = require("../../../DevPackages/Playthrough")',
				'local Maths = require("../../../src/shared/MathUtil")',
				"local test, expect = Playthrough.test, Playthrough.expect",
				"",
				"return Playthrough.spec(function()",
				'\ttest("adds", function()',
				"\t\texpect(Maths.add(1, 2)).toBe(3) -- mine",
				"\tend)",
				"end)",
				"",
			}, "\n")
			local inspected = report()
			local found = inspect.usages("x.spec.luau", existing, "MathUtil", inspected.members) :: any
			for _, member in inspected.members do
				member.tests = found[member.name]
			end
			local plan =
				spec.plan(inspected, "tests/unit/shared/MathUtil.spec.luau", "DevPackages/Playthrough", existing)
			local text = plan.text :: string
			expect(plan.alias).toBe("Maths")
			expect(names(plan.tests)).never.toContain("add returns a number for two numbers")
			expect(plan.tests[1].name).toBe("clamp returns a number for a number and a Range")
			expect(text).toContain("Maths.clamp(1, ")
			-- Everything the user wrote is still there, in order: the tests go in before the last end).
			local head = string.sub(existing, 1, #existing - #"end)\n")
			expect(string.sub(text, 1, #head)).toBe(head)
			expect(string.sub(text, -6)).toBe("\nend)\n")
		end)

		test("never adds a test whose name the spec has, and adds a require when it has none", function()
			local existing = table.concat({
				'local Playthrough = require("../../../DevPackages/Playthrough")',
				"local test, expect = Playthrough.test, Playthrough.expect",
				"return Playthrough.spec(function()",
				'\ttest("add returns a number for two numbers", function() end)',
				"end)",
			}, "\n")
			local plan =
				spec.plan(report(), "tests/unit/shared/MathUtil.spec.luau", "DevPackages/Playthrough", existing)
			expect(names(plan.tests)).never.toContain("add returns a number for two numbers")
			expect(plan.text).toContain(
				'Playthrough")\nlocal MathUtil = require("../../../src/shared/MathUtil")\nlocal test, expect'
			)
			-- Run again on its own result: nothing left to add.
			local again = spec.plan(report(), "tests/unit/shared/MathUtil.spec.luau", "x", plan.text)
			expect(#again.tests).toBe(0)
			expect(again.text).toBeNil()
		end)

		test("a spec it cannot add to safely is refused, not changed", function()
			local testEZ = 'return function()\n\tit("adds", function() end)\nend\n'
			local plan = spec.plan(report(), "tests/unit/MathUtil.spec.luau", "x", testEZ)
			expect(plan.text).toBeNil()
			expect(plan.problem).toContain("is not a Playthrough spec")
			local tests = spec.tests(report(), "MathUtil")
			local noExpect =
				'local Playthrough = require("x")\nlocal test = Playthrough.test\nreturn Playthrough.spec(function()\nend)\n'
			expect(select(2, spec.merge(noExpect, report(), "a.spec.luau", tests))).toBe(
				"a.spec.luau has no local expect from Playthrough to add tests with"
			)
			local locals = "local test, expect = Playthrough.test, Playthrough.expect\n"
			expect(
				select(
					2,
					spec.merge(locals .. "return Playthrough.spec(function() end)", report(), "a.spec.luau", tests)
				)
			).toBe("a.spec.luau: could not find where its spec function ends")
			expect(
				select(
					2,
					spec.merge(locals .. "return Playthrough.spec(function()\nend)\n", report(), "a.spec.luau", tests)
				)
			).toBe("a.spec.luau does not require Playthrough as local Playthrough")
		end)
	end)
end)
