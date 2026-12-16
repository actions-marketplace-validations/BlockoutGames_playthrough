--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local inspect = require("../../../packages/cli/src/generate/inspect")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local SHOP = [[
--!strict
local Shop = {}
Shop.__index = Shop

export type Item = { name: string, price: number }
type Private = number

function Shop.new(owner: string, discount: number?): Shop
	return setmetatable({ owner = owner }, Shop) :: any
end

function Shop.price(item: Item, count: number): number
	local function helper(x: number): number
		return x
	end
	return helper(item.price * count)
end

function Shop:buy(name: string, quantity: number | nil)
	self.last = name
end

function Shop.label(self: Shop, text: string?): string
	return text or ""
end

Shop.total = function(prices: { number }, ...: number): number
	return 0
end

local function describeItem(item: Item)
	return item.name
end
Shop.describe = describeItem

function Shop._internal() end

return Shop
]]

local function byName(members: { inspect.Member }): { [string]: inspect.Member }
	local out = {}
	for _, member in members do
		out[member.name] = member
	end
	return out
end

return Playthrough.spec(function()
	describe("inspect.source", function()
		test("finds every exported function, in source order, and leaves private ones out", function()
			local members = inspect.source(SHOP)
			local names = {}
			for _, member in members do
				table.insert(names, member.name)
			end
			expect(names).toEqual({ "new", "price", "buy", "label", "total", "describe" })
		end)

		test("reads signatures: parameter types, optional parameters, return types and lines", function()
			local members = byName((inspect.source(SHOP)))
			expect(members.new.kind).toBe("constructor")
			expect(members.new.line).toBe(8)
			expect(members.new.returns).toBe("Shop")
			expect(members.new.params).toEqual({
				{ name = "owner", type = "string", optional = false },
				{ name = "discount", type = "number?", optional = true },
			})
			expect(members.price.params[1]).toEqual({ name = "item", type = "Item", optional = false })
			expect(members.price.returns).toBe("number")
			expect(members.total.params).toEqual({
				{ name = "prices", type = "{ number }", optional = false },
				{ name = "...", type = "number", optional = true },
			})
		end)

		test("a : function and one whose first parameter is self are methods, without self", function()
			local members = byName((inspect.source(SHOP)))
			expect(members.buy.kind).toBe("method")
			expect(members.buy.params[2]).toEqual({ name = "quantity", type = "number | nil", optional = true })
			expect(members.buy.returns).toBeNil()
			expect(members.buy.returnsValue).toBe(false)
			expect(members.label.kind).toBe("method")
			expect(#members.label.params).toBe(1)
			expect(members.label.params[1].name).toBe("text")
		end)

		test("a local function assigned to the module is its member, without a return type", function()
			local described = byName((inspect.source(SHOP))).describe
			expect(described.line).toBe(31)
			expect(described.returns).toBeNil()
			expect(described.returnsValue).toBe(true)
		end)

		test("lists type declarations with their text, exported or not", function()
			local _, types = inspect.source(SHOP)
			expect(types).toEqual({
				{
					name = "Item",
					line = 5,
					text = "export type Item = { name: string, price: number }",
					exported = true,
				},
				{ name = "Private", line = 6, text = "type Private = number", exported = false },
			})
		end)

		test("a returned table constructor's entries are members", function()
			local members = inspect.source([[
local function add(a: number, b: number): number
	return a + b
end
return {
	add = add,
	sub = function(a: number, b: number): number
		local x, y = a, b
		return x - y
	end,
	version = "1",
}
]])
			expect(#members).toBe(2)
			expect(members[1].name).toBe("add")
			expect(members[2].name).toBe("sub")
			expect(members[2].params[2]).toEqual({ name = "b", type = "number", optional = false })
		end)

		test("an untyped parameter is not optional, and a nested table is not a member", function()
			local members = inspect.source("return { config = { depth = 1 }, double = function(a) return a * 2 end }")
			expect(#members).toBe(1)
			expect(members[1].name).toBe("double")
			expect(members[1].params[1].optional).toBe(false)
		end)

		test("a frozen module exports what it would unfrozen", function()
			local named = inspect.source("local M = {}\nfunction M.add(a: number) end\nreturn table.freeze(M)")
			expect(#named).toBe(1)
			expect(named[1].name).toBe("add")
			local literal = inspect.source("return table.freeze({ sub = function(a: number) end })")
			expect(#literal).toBe(1)
			expect(literal[1].name).toBe("sub")
		end)

		test("a module that returns no table exports nothing", function()
			expect((inspect.source("return function(a: number) end"))).toEqual({})
		end)
	end)

	describe("inspect.usages", function()
		local members = inspect.source(SHOP)

		test("a test that calls a member through the require's local tests it", function()
			local found = inspect.usages(
				"tests/Shop.spec.luau",
				[[
local Store = require("../src/Shop")
return Playthrough.spec(function()
	test("prices add up", function()
		expect(Store.price({ name = "a", price = 2 }, 3)).toBe(6)
	end)
	describe("total", function()
		test("is zero when empty", function() end)
	end)
	test("a shop can buy", function()
		local shop = Store.new("me")
		shop:buy("sword")
	end)
end)
]],
				"Shop",
				members
			) :: any
			expect(found.price).toEqual({ { file = "tests/Shop.spec.luau", line = 3, name = "prices add up" } })
			expect(#found.total).toBe(1) -- by its describe title
			expect(#found.new).toBe(1)
			expect(#found.buy).toBe(1) -- a method, called on an instance
			expect(found.label).toEqual({})
		end)

		test("a focused test counts, a test titled by a variable does not, and a broken spec tests nothing", function()
			local found = inspect.usages(
				"tests/Shop.spec.luau",
				[[
local Shop = require("../src/Shop")
local name = "computed"
test.only("prices", function()
	Shop.price({ name = "a", price = 1 }, 1)
end)
test(name, function()
	Shop.label(nil)
end)
test("unclosed", function()
	Shop.total({})
]],
				"Shop",
				members
			) :: any
			expect(found.price).toEqual({ { file = "tests/Shop.spec.luau", line = 3, name = "prices" } })
			expect(found.label).toEqual({})
			expect(#found.total).toBe(1)
			expect(inspect.usages("b.spec.luau", 'local Shop = require("Shop")\nlocal s = "open', "Shop", members)).toEqual({})
		end)

		test("a spec that does not require the module tests none of it", function()
			expect(inspect.usages("a.spec.luau", 'test("price", function() end)', "Shop", members)).toBeNil()
		end)
	end)
	describe("inspect.module", function()
		local ROOT = "build/inspect-fixture"

		test("reads a module and the specs that require it", function()
			if fs.isDir(ROOT) then
				fs.removeDir(ROOT)
			end
			fs.writeDir(ROOT)
			fs.writeFile(`{ROOT}/Shop.luau`, SHOP)
			fs.writeFile(
				`{ROOT}/Shop.spec.luau`,
				'local Shop = require("./Shop")\ntest("prices", function()\n\tShop.price({}, 1)\nend)\n'
			)
			fs.writeFile(`{ROOT}/Other.spec.luau`, 'test("other", function() end)')
			local report = inspect.module(
				`{ROOT}/Shop.luau`,
				{ `{ROOT}/Shop.luau`, `{ROOT}/Shop.spec.luau`, `{ROOT}/Other.spec.luau`, `{ROOT}/Gone.spec.luau` }
			)
			expect(report.name).toBe("Shop")
			expect(report.specs).toEqual({ `{ROOT}/Shop.spec.luau` })
			local price = byName(report.members).price
			expect(price.tests).toEqual({ { file = `{ROOT}/Shop.spec.luau`, line = 2, name = "prices" } })
		end)

		test("refuses a file that is not Luau, or Luau it cannot read", function()
			fs.writeFile(`{ROOT}/notes.txt`, "hello")
			fs.writeFile(`{ROOT}/Broken.luau`, 'return { name = "open')
			expect(function()
				inspect.module(`{ROOT}/notes.txt`, {})
			end).toThrow("notes.txt is not a Luau file")
			expect(function()
				inspect.module(`{ROOT}/Broken.luau`, {})
			end).toThrow("Broken.luau: ")
			fs.removeDir(ROOT)
		end)
	end)
end)
