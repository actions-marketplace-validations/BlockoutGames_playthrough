--!strict
-- Roblox's DateTime for a stage, on the stage's clock: DateTime.now() moves with stage:advance.
-- Keeps now, fromUnixTimestamp(Millis), fromIsoDate, fromUniversalTime, UnixTimestamp(Millis),
-- ToIsoDate, ToUniversalTime and ToLocalTime (on Lune's @lune/datetime), and FormatUniversalTime
-- and FormatLocalTime with Roblox's tokens (YYYY, MMMM, Do, dddd, hh, A, LL, LTS, [escaped]...)
-- in English ("en-us", "en"). Does not claim other locales: those error.

local LuneDateTime = require("@lune/datetime")

local datetime = {}

local function fields(time: any): { [string]: number }
	return {
		Year = time.year,
		Month = time.month,
		Day = time.day,
		Hour = time.hour,
		Minute = time.minute,
		Second = time.second,
		Millisecond = time.millisecond,
	}
end

local MONTHS = {
	"January",
	"February",
	"March",
	"April",
	"May",
	"June",
	"July",
	"August",
	"September",
	"October",
	"November",
	"December",
}
local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
-- `text` in Roblox's tokens for time fields `t`, in `locale`.
local format: (t: any, text: string, locale: string) -> string

-- An en-us localized format, written in the other tokens.
local function localized(text: string): (t: any) -> string
	return function(t: any): string
		return format(t, text, "en-us")
	end
end

-- Days since 1970-01-01 of a civil date (Howard Hinnant's days_from_civil).
local function daysOf(year: number, month: number, day: number): number
	year -= if month <= 2 then 1 else 0
	local era = year // 400
	local yearOfEra = year - era * 400
	local dayOfYear = (153 * (month + (if month > 2 then -3 else 9)) + 2) // 5 + day - 1
	return era * 146097 + yearOfEra * 365 + yearOfEra // 4 - yearOfEra // 100 + dayOfYear - 719468
end

-- Each token's text for time fields `t` (Lune's), longest tokens first.
local TOKENS: { { string | (t: any) -> string } } = {
	{ "LTS", localized("h:mm:ss A") },
	{ "LT", localized("h:mm A") },
	{ "LLLL", localized("dddd, MMMM D, YYYY h:mm A") },
	{ "LLL", localized("MMMM D, YYYY h:mm A") },
	{ "LL", localized("MMMM D, YYYY") },
	{ "L", localized("MM/DD/YYYY") },
	{ "llll", localized("ddd, MMM D, YYYY h:mm A") },
	{ "lll", localized("MMM D, YYYY h:mm A") },
	{ "ll", localized("MMM D, YYYY") },
	{ "l", localized("M/D/YYYY") },
	{
		"YYYY",
		function(t)
			return string.format("%04d", t.year)
		end,
	},
	{
		"YY",
		function(t)
			return string.format("%02d", t.year % 100)
		end,
	},
	{
		"MMMM",
		function(t)
			return MONTHS[t.month]
		end,
	},
	{
		"MMM",
		function(t)
			return string.sub(MONTHS[t.month], 1, 3)
		end,
	},
	{
		"MM",
		function(t)
			return string.format("%02d", t.month)
		end,
	},
	{
		"M",
		function(t)
			return tostring(t.month)
		end,
	},
	{
		"DDDD",
		function(t)
			return string.format("%03d", daysOf(t.year, t.month, t.day) - daysOf(t.year, 1, 1) + 1)
		end,
	},
	{
		"DDD",
		function(t)
			return tostring(daysOf(t.year, t.month, t.day) - daysOf(t.year, 1, 1) + 1)
		end,
	},
	{
		"DD",
		function(t)
			return string.format("%02d", t.day)
		end,
	},
	{
		"D",
		function(t)
			return tostring(t.day)
		end,
	},
	{
		"dddd",
		function(t)
			return DAYS[(daysOf(t.year, t.month, t.day) + 4) % 7 + 1]
		end,
	},
	{
		"ddd",
		function(t)
			return string.sub(DAYS[(daysOf(t.year, t.month, t.day) + 4) % 7 + 1], 1, 3)
		end,
	},
	{
		"dd",
		function(t)
			return string.sub(DAYS[(daysOf(t.year, t.month, t.day) + 4) % 7 + 1], 1, 2)
		end,
	},
	{
		"d",
		function(t)
			return tostring((daysOf(t.year, t.month, t.day) + 4) % 7)
		end,
	},
	{
		"HH",
		function(t)
			return string.format("%02d", t.hour)
		end,
	},
	{
		"H",
		function(t)
			return tostring(t.hour)
		end,
	},
	{
		"hh",
		function(t)
			return string.format("%02d", (t.hour - 1) % 12 + 1)
		end,
	},
	{
		"h",
		function(t)
			return tostring((t.hour - 1) % 12 + 1)
		end,
	},
	{
		"mm",
		function(t)
			return string.format("%02d", t.minute)
		end,
	},
	{
		"m",
		function(t)
			return tostring(t.minute)
		end,
	},
	{
		"ss",
		function(t)
			return string.format("%02d", t.second)
		end,
	},
	{
		"s",
		function(t)
			return tostring(t.second)
		end,
	},
	{
		"SSS",
		function(t)
			return string.format("%03d", t.millisecond)
		end,
	},
	{
		"SS",
		function(t)
			return string.format("%02d", t.millisecond // 10)
		end,
	},
	{
		"S",
		function(t)
			return tostring(t.millisecond // 100)
		end,
	},
	{
		"A",
		function(t)
			return if t.hour < 12 then "AM" else "PM"
		end,
	},
	{
		"a",
		function(t)
			return if t.hour < 12 then "am" else "pm"
		end,
	},
}

function format(t: any, text: string, locale: string): string
	local lower = string.lower(locale)
	if lower ~= "en-us" and lower ~= "en" then
		error(
			`DateTime: locale {locale} has no stand-in in unit specs (en-us has): test it at the integration level`,
			3
		)
	end
	local out, index = {}, 1
	while index <= #text do
		local escaped = string.match(text, "^%[([^%]]*)%]", index)
		if escaped then
			table.insert(out, escaped)
			index += #escaped + 2
			continue
		end
		local matched = false
		for _, token in TOKENS do
			local name = token[1] :: string
			if string.sub(text, index, index + #name - 1) == name then
				table.insert(out, (token[2] :: (any) -> string)(t))
				index += #name
				matched = true
				break
			end
		end
		if not matched then
			table.insert(out, string.sub(text, index, index))
			index += 1
		end
	end
	return table.concat(out)
end

-- The DateTime global for a stage whose Unix time in seconds is `now()`.
function datetime.new(now: () -> number): any
	local DateTime = {}

	local function make(millis: number): any
		local inner = LuneDateTime.fromUnixTimestamp(millis / 1000)
		return table.freeze({
			UnixTimestamp = millis // 1000,
			UnixTimestampMillis = millis,
			-- Whole seconds, as Roblox writes it.
			ToIsoDate = function(): string
				local t = inner:toUniversalTime()
				return string.format(
					"%04d-%02d-%02dT%02d:%02d:%02dZ",
					t.year,
					t.month,
					t.day,
					t.hour,
					t.minute,
					t.second
				)
			end,
			ToUniversalTime = function()
				return fields(inner:toUniversalTime())
			end,
			ToLocalTime = function()
				return fields(inner:toLocalTime())
			end,
			FormatUniversalTime = function(_: any, text: string, locale: string): string
				return format(inner:toUniversalTime(), text, locale)
			end,
			FormatLocalTime = function(_: any, text: string, locale: string): string
				return format(inner:toLocalTime(), text, locale)
			end,
		})
	end

	function DateTime.now(): any
		return make(math.floor(now() * 1000))
	end
	function DateTime.fromUnixTimestamp(seconds: number): any
		return make(math.floor(seconds * 1000))
	end
	function DateTime.fromUnixTimestampMillis(millis: number): any
		return make(math.floor(millis))
	end
	function DateTime.fromIsoDate(text: string): any?
		local ok, parsed = pcall(LuneDateTime.fromIsoDate, text)
		return if ok then make(parsed.unixTimestampMillis) else nil
	end
	function DateTime.fromUniversalTime(
		year: number?,
		month: number?,
		day: number?,
		hour: number?,
		minute: number?,
		second: number?,
		millisecond: number?
	): any
		local made = LuneDateTime.fromUniversalTime({
			year = year or 1970,
			month = month or 1,
			day = day or 1,
			hour = hour or 0,
			minute = minute or 0,
			second = second or 0,
			millisecond = millisecond or 0,
		})
		return make(made.unixTimestampMillis)
	end
	return table.freeze(DateTime)
end

return datetime
