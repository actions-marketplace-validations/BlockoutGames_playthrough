--!nonstrict
-- A module for the test generator's specs: branches only some arguments reach, an argument of no
-- type, a record too wide for one line, an object built by a closure and a function added at run
-- time, and code no test can check.
local Search = {}

function Search.grade(score: number): string
	if score >= 90 then
		return "A"
	elseif score >= 50 then
		return "B"
	end
	return "C"
end

function Search.total(order): number
	return order.price * order.count
end

function Search.counter()
	local count = 0
	return {
		add = function(by: number): number
			count += by
			return count
		end,
		get = function(): string
			if count > 0 then
				return `{count} so far`
			end
			return "none yet"
		end,
	}
end

export type Profile = {
	name: string,
	title: string,
	guild: string,
	country: string,
	language: string,
	level: number,
	score: number,
}

function Search.card(profile: Profile): string
	return profile.name .. " of " .. profile.guild
end

function Search.valid(profile: Profile): boolean
	if profile.level < 1 then
		return false
	elseif profile.score < 0 then
		return false
	end
	return true
end

function Search.cap(options): number
	return math.min(options.max, 10)
end

function Search.lookup(name: string): number
	error(`{name} is not a setting`, 0)
end

-- No test can tell `value * 1` from `value / 1`: a mutant that survives.
function Search.same(value: number): number
	return value * 1
end

local function extend(module: any)
	module.double = function(value: number): number
		return value * 2
	end
end
extend(Search)

return Search
