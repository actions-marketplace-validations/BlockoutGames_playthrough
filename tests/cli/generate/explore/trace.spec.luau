--!strict
-- Recording proxies: an argument that writes down what the code does with it.
local Playthrough = require("../../../../packages/runtime/src")
local literal = require("../../../../packages/cli/src/generate/explore/literal")
local trace = require("../../../../packages/cli/src/generate/explore/trace")
local test, expect = Playthrough.test, Playthrough.expect

-- A proxy, what it learned, and the value it builds now.
local function recorder(): (any, trace.State, () -> any)
	local node = trace.node()
	local state: trace.State = { learned = false }
	return trace.proxy(node, state), state, function()
		return trace.value(node)
	end
end

return Playthrough.spec(function()
	test("a value never read is just tested, so it is true", function()
		local _, state, value = recorder()
		expect(value()).toBe(true)
		expect(state.learned).toBe(false)
	end)

	test("the fields read become a record, each as the code used it", function()
		local item: any, state, value = recorder()
		local _ = item.price + 1
		local _ = item.name .. "!"
		item.onBuy()
		local _ = item.owner.id
		expect(state.learned).toBe(true)
		-- Read again, a field it knows is its example value.
		expect(item.price).toBe(1)
		expect(item.name).toBe("text")
		expect(typeof(item.onBuy)).toBe("function")
		expect(value()).toEqual({
			name = "text",
			onBuy = expect.any("table"),
			owner = { id = true },
			price = 1,
		})
		expect(literal.write(value().onBuy)).toBe("function() end")
	end)

	test("arithmetic makes a number; a string function makes a string", function()
		for _, use in
			{
				function(x: any)
					return x - 1
				end,
				function(x: any)
					return x * 2
				end,
				function(x: any)
					return x / 2
				end,
				function(x: any)
					return x // 2
				end,
				function(x: any)
					return x % 2
				end,
				function(x: any)
					return x ^ 2
				end,
				function(x: any)
					return -x
				end,
			}
		do
			local holder: any, _, value = recorder()
			use(holder.amount)
			expect(value()).toEqual({ amount = 1 })
		end
		local holder: any, _, value = recorder()
		holder.name:upper()
		expect(value()).toEqual({ name = "text" })
	end)

	test("a value measured or looped over is an array of its first element", function()
		local list: any, _, value = recorder()
		expect(#list).toBe(1)
		expect(value()).toEqual({ true })
		local looped: any, _, again = recorder()
		for _, each in looped do
			local _ = each.id + 1
		end
		local count = 0
		for _ in looped do
			count += 1
		end
		expect(count).toBe(1)
		expect(#looped).toBe(1)
		expect(again()).toEqual({ { id = 1 } })
	end)

	test("an error blames the last value read, for the kind it wanted", function()
		for _, case in
			{
				{ message = "attempt to compare table < number", kind = 1 },
				{ message = "invalid argument #1 to 'floor' (number expected, got table)", kind = 1 },
				{ message = "invalid 'for' initial value (number expected, got table)", kind = 1 },
				{ message = "invalid argument #1 to 'upper' (string expected, got table)", kind = "text" },
				{ message = "attempt to concatenate table with string", kind = "text" },
			} :: { { message: string, kind: any } }
		do
			local holder: any, state, value = recorder()
			local _ = holder.size
			trace.blame(state, case.message)
			expect(value()).toEqual({ size = case.kind })
		end
		local _, alone, itself = recorder()
		trace.blame(alone, "attempt to compare table < number") -- nothing read yet: the value itself
		expect(itself()).toBe(1)
		local holder: any, state, value = recorder()
		local _ = holder.size.width
		local _ = holder.size
		trace.blame(state, "attempt to compare table < number") -- size has fields: not a number
		local _ = holder.size.width + 1
		trace.blame(state, "attempt to concatenate table with string") -- width is a number already
		local _ = holder.other
		trace.blame(state, "something else went wrong")
		expect(value()).toEqual({ other = true, size = { width = 1 } })
	end)

	test("a string method used with another value, or on a known field, learns nothing", function()
		local holder: any, _, value = recorder()
		holder.name.upper("other")
		expect(value()).toEqual({ name = { upper = true } })
		local known: any, _, again = recorder()
		local _ = known.name.first
		known.name:upper()
		expect(again()).toEqual({ name = { first = true } })
	end)

	test("deep values stop at seven levels, and keys that are not names or numbers are left out", function()
		local holder: any, _, value = recorder()
		local _ = holder.a.b.c.d.e.f.g.h
		local _ = holder[true]
		expect(value()).toEqual({ a = { b = { c = { d = { e = { f = { g = {} } } } } } } })
	end)
end)
