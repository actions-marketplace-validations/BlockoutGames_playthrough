--!strict
-- A module for the test generator's specs: one function for each thing it watches.
local fs = require("@lune/fs")
local process = require("@lune/process")

local Shop = {}
Shop.__index = Shop

export type Item = { name: string, price: number }
export type Mystery = typeof(newproxy())
export type Label = { description: string, category: string, subcategory: string, price: number }

function Shop.price(level: number): number
	if level < 0 then
		error("level must be 0 or more")
	end
	return level * 10
end

function Shop.add(items: { string }, item: string)
	table.insert(items, item)
end

function Shop.split(text: string): (string, number)
	return string.upper(text), #text
end

function Shop.many(): (number, number, number, number, number, number)
	return 1, 2, 3, 4, 5, 6
end

function Shop.crash(item: Item): number
	return (item :: any).missing.value
end

function Shop.spin(times: number): number
	local count = 0
	while count < times do
		count += 1
	end
	return count
end

function Shop.save(name: string)
	fs.writeFile(name, "saved")
end

function Shop.now(): number
	return os.clock()
end

function Shop.folder(): string
	return process.cwd
end

function Shop.label(item: Label): string
	return `{item.description} ({item.category}/{item.subcategory}): {item.price}`
end

function Shop.refuse(): never
	error({ code = 1 })
end

function Shop.explain(): never
	error({ message = "out of stock" })
end

function Shop.counter(): () -> number
	return function()
		return 1
	end
end

function Shop.loop(): { [string]: any }
	local node: { [string]: any } = {}
	node.next = node
	return node
end

function Shop.stock(): { number }
	local all = {}
	for index = 1, 2000 do
		all[index] = index
	end
	return all
end

function Shop.handlers(): { name: string, run: () -> () }
	return { name = "buy", run = function() end }
end

function Shop.noop() end

function Shop.apply(price: number, discount: (number) -> number): number
	return discount(price)
end

function Shop.describe(thing: Mystery): string
	return typeof(thing)
end

function Shop.maybe(thing: Mystery?): boolean
	return thing == nil
end

function Shop.greet(name: string?): string
	return "hi " .. (name or "you")
end

function Shop.find(_name: string): Item?
	return nil
end

function Shop.fill(result: { number })
	table.insert(result, 1)
end

function Shop.catalog(): { string }
	return { string.rep("x", 50), string.rep("y", 50), "z" }
end

function Shop.complain()
	error("a" .. string.rep(utf8.char(233), 60))
end

function Shop.new(owner: string): Shop
	return setmetatable({ owner = owner, coins = 0 }, Shop) :: any
end

function Shop.earn(self: Shop, amount: number)
	self.coins += amount
end

export type Shop = typeof(setmetatable({} :: { owner: string, coins: number }, Shop))

return Shop
