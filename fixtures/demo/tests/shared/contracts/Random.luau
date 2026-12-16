--!strict
-- The Random contract: what a unit-spec stage's Random promises (packages/backstage/src/datatypes.luau),
-- checked on it (tests/backstage/contracts.spec.luau) and on Roblox's own Random in Studio
-- (tests/integration/contracts). Its sequences are its own, so these check what holds for any
-- seed, not the numbers.

export type Engine = { Random: any }

return function(test: any, expect: any, engine: () -> Engine)
	test("Random: one seed gives one sequence, and a clone carries on from where it is", function()
		local Random = engine().Random
		local first, second = Random.new(42), Random.new(42)
		for _ = 1, 5 do
			expect(first:NextNumber()).toBe(second:NextNumber())
		end
		first:NextInteger(1, 6)
		local copy = first:Clone()
		for _ = 1, 5 do
			expect(copy:NextInteger(1, 1000)).toBe(first:NextInteger(1, 1000))
		end
	end)

	test("Random: numbers and integers stay in their ranges, and Shuffle keeps every item", function()
		local random = engine().Random.new(7)
		local seen = {}
		for _ = 1, 200 do
			local number = random:NextNumber()
			expect(number >= 0 and number < 1).toBe(true)
			local scaled = random:NextNumber(5, 10)
			expect(scaled >= 5 and scaled < 10).toBe(true)
			local roll = random:NextInteger(1, 3)
			expect(roll == math.floor(roll) and roll >= 1 and roll <= 3).toBe(true)
			seen[roll] = true
		end
		expect(seen).toEqual({ true, true, true })
		expect(random:NextInteger(4, 4)).toBe(4)
		expect(random:NextUnitVector().Magnitude).toBeCloseTo(1, 5)
		local list = { 1, 2, 3, 4, 5, 6 }
		random:Shuffle(list)
		table.sort(list)
		expect(list).toEqual({ 1, 2, 3, 4, 5, 6 })
		for _ = 1, 20 do -- bounds the wrong way round are swapped, not an error
			local swapped = random:NextInteger(2, 1)
			expect(swapped == 1 or swapped == 2).toBe(true)
			local between = random:NextNumber(2, 1)
			expect(between >= 1 and between <= 2).toBe(true)
		end
	end)
end
