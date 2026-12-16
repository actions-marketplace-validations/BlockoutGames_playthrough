--!strict
-- The DateTime contract: the conversions a unit-spec stage's DateTime promises
-- (packages/backstage/src/datetime.luau), checked on it (tests/backstage/contracts.spec.luau) and on Roblox's own
-- DateTime in Studio (tests/integration/contracts).

export type Engine = { DateTime: any }

return function(test: any, expect: any, engine: () -> Engine)
	test("DateTime: converts between Unix time, ISO dates and universal time", function()
		local DateTime = engine().DateTime
		local moment = DateTime.fromUnixTimestamp(90061)
		expect(moment.UnixTimestamp).toBe(90061)
		expect(moment.UnixTimestampMillis).toBe(90061000)
		expect(moment:ToIsoDate()).toBe("1970-01-02T01:01:01Z")
		local late = DateTime.fromUnixTimestampMillis(1500)
		expect(late.UnixTimestamp).toBe(1)
		expect(late:ToIsoDate()).toBe("1970-01-01T00:00:01Z") -- no milliseconds
		expect(moment:ToUniversalTime()).toEqual({
			Year = 1970,
			Month = 1,
			Day = 2,
			Hour = 1,
			Minute = 1,
			Second = 1,
			Millisecond = 0,
		})
		expect(moment:ToLocalTime().Second).toBe(1)
		expect(DateTime.fromIsoDate("1970-01-02T01:01:01Z").UnixTimestamp).toBe(90061)
		expect(DateTime.fromIsoDate("not a date")).toBeNil()
		expect(DateTime.fromUniversalTime(1970, 1, 2, 1, 1, 1).UnixTimestamp).toBe(90061)
		expect(DateTime.fromUniversalTime().UnixTimestamp).toBe(0)
	end)

	test("DateTime: formats universal time with Roblox's tokens in en-us", function()
		local moment = engine().DateTime.fromUniversalTime(2020, 1, 2, 15, 4, 5, 6)
		expect(moment:FormatUniversalTime("LLLL", "en-us")).toBe("Thursday, January 2, 2020 3:04 PM")
		expect(moment:FormatUniversalTime("Do MMM YY [at] HH:mm:ss.SSS a", "en-us")).toBe(
			"2o Jan 20 at 15:04:05.006 pm" -- Roblox has no ordinals: D, then the letter o
		)
		expect(moment:FormatUniversalTime("L LTS", "en-us")).toBe("01/02/2020 3:04:05 PM")
	end)
end
