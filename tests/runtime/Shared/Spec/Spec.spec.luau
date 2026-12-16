--!strict
local Playthrough = require("../../../../packages/runtime/src")
local Spec = require("../../../../packages/runtime/src/Shared/Spec/Spec")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec(function()
	test("spec takes options and a body, or a body alone", function()
		local withOptions = Spec.define({ clients = 3 }, function() end)
		expect(withOptions.options.clients).toBe(3)
		local bodyOnly = Spec.define(function() end)
		expect(bodyOnly.options).toEqual({})
		expect(bodyOnly.kind).toBe("PlaythroughSpec")
	end)

	test("clients must be a whole number from 0 to 8", function()
		expect(Spec.define({ clients = 0 }, function() end).options.clients).toBe(0)
		for _, bad in { -1, 9, 1.5 } do
			expect(function()
				Spec.define({ clients = bad }, function() end)
			end).toThrow("clients must be a whole number from 0 to 8")
		end
	end)

	test("collect registers tests and hooks in order", function()
		local calls = {}
		local definition = Spec.define(function()
			Spec.test.beforeAll(function()
				table.insert(calls, "beforeAll")
			end)
			Spec.test("first", function() end)
			Spec.test("second", { timeout = 60 }, function() end)
			Spec.test.skip("skipped", function() end)
			Spec.test.only("focused", function() end)
		end)
		local collected = Spec.collect(definition)
		local names = {}
		for _, case in collected.tests do
			table.insert(names, case.name)
		end
		expect(names).toEqual({ "first", "second", "skipped", "focused" })
		expect(collected.tests[2].options.timeout).toBe(60)
		expect(collected.tests[3].options.skip).toBe(true)
		expect(collected.tests[4].options.only).toBe(true)
		expect(#collected.root.beforeAll).toBe(1)
		expect(calls).toEqual({})
	end)

	test("describe blocks prefix names and hold their own hooks and flags", function()
		local definition = Spec.define(function()
			Spec.test.describe("shop", function()
				Spec.test.beforeEach(function() end)
				Spec.test("opens", function() end)
				Spec.test.describe.skip("buying", function()
					Spec.test("takes the coins", function() end)
				end)
			end)
			Spec.test.describe.only("inventory", function()
				Spec.test("lists items", function() end)
			end)
		end)
		local collected = Spec.collect(definition)
		expect(collected.tests[1].name).toBe("shop › opens")
		expect(collected.tests[1].title).toBe("opens")
		expect(collected.tests[2].name).toBe("shop › buying › takes the coins")
		expect(#collected.tests[1].scope.beforeEach).toBe(1)
		expect(collected.tests[2].scope.skip).toBe(true)
		expect(collected.tests[3].scope.only).toBe(true)
		local chain = Spec.chain(collected.tests[2].scope)
		expect(#chain).toBe(3)
		expect(chain[1]).toBe(collected.root)
		expect(chain[2].name).toBe("shop")
	end)

	test("a test may share its title with one in another describe block", function()
		local definition = Spec.define(function()
			Spec.test.describe("a", function()
				Spec.test("same", function() end)
			end)
			Spec.test.describe("b", function()
				Spec.test("same", function() end)
			end)
		end)
		expect(#Spec.collect(definition).tests).toBe(2)
	end)

	test("two tests with one name are refused", function()
		local definition = Spec.define(function()
			Spec.test("same", function() end)
			Spec.test("same", function() end)
		end)
		expect(function()
			Spec.collect(definition)
		end).toThrow('two tests are named "same"')
	end)

	test("test() outside a spec body is refused", function()
		expect(function()
			Spec.test("loose", function() end)
		end).toThrow("inside a Playthrough.spec body")
	end)

	test("client functions are found by name, and a name is used once", function()
		local fn = Spec.clientFunction("specTestReader", function()
			return 7
		end)
		expect(fn.kind).toBe("PlaythroughClientFunction")
		expect((Spec.findClientFunction("specTestReader") :: any)()).toBe(7)
		expect(Spec.findClientFunction("nobody")).toBeNil()
	end)

	test("a test registered with numbered duplicates gets the next free number", function()
		local collected = Spec.collect(Spec.define(function()
			Spec.test("pays", function() end)
			Spec.test("pays", { numberDuplicates = true }, function() end)
			Spec.test("pays", { numberDuplicates = true }, function() end)
		end))
		expect(collected.tests[2].name).toBe("pays (2)")
		expect(collected.tests[3].name).toBe("pays (3)")
	end)

	test("a test declared from no spec line has no line", function()
		local collected = Spec.collect(Spec.define(function()
			-- Called straight from a coroutine, and from under runtime and C frames only.
			local register = getmetatable(Spec.test :: any).__call
			coroutine.wrap(register)(Spec.test, "from a coroutine", function() end)
			pcall(
				pcall,
				pcall,
				pcall,
				pcall,
				pcall,
				pcall,
				pcall,
				pcall,
				pcall,
				register,
				Spec.test,
				"deep",
				function() end
			)
		end))
		expect(collected.tests[1].line).toBeNil()
		expect(collected.tests[2].line).toBeNil()
	end)
end)
