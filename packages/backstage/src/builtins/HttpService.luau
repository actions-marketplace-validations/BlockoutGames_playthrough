--!strict
-- HttpService in a stage. Keeps: JSONEncode and JSONDecode (through @lune/serde; a table with a
-- first item is an array of its items up to the first nil, other keys dropped, and a value JSON
-- cannot hold, such as a function, an Instance or a Vector3, is null, as on Roblox; a cyclic table
-- errors) and
-- GenerateGUID (random, braces by default). Does not claim requests (RequestAsync, GetAsync,
-- PostAsync error until stubbed), UrlEncode or Roblox's exact number formatting.

local serde = require("@lune/serde")
local Engine = require("../engine")

local JSON_TYPES = { ["nil"] = true, boolean = true, number = true, string = true, table = true }
-- Stands for null, which serde cannot write from a table, until the text is written.
local NULL = "<playthrough json null>"

-- The value Roblox's encoder writes: a table with a first item is the array of its items up to
-- the first nil (other keys dropped); functions, Instances (`isInstance`) and datatypes are null.
-- A table inside itself errors, as Roblox's does; `open` holds the tables being written.
local function encodable(value: any, isInstance: (any) -> boolean, open: { [any]: boolean }): any
	local kind = typeof(value)
	if not JSON_TYPES[kind] or isInstance(value) then
		return NULL
	elseif kind ~= "table" then
		return value
	elseif open[value] then
		error("Tables cannot be cyclic", 0)
	end
	open[value] = true
	local out = {}
	if value[1] ~= nil then
		for index, item in ipairs(value) do
			out[index] = encodable(item, isInstance, open)
		end
	else
		for key, item in value do
			out[key] = encodable(item, isInstance, open)
		end
	end
	open[value] = nil
	return out
end

return function(engine: Engine.Engine)
	local function isInstance(value: any): boolean
		return engine.membrane.real(value) ~= nil
	end
	engine.builtin("HttpService", {
		JSONEncode = function(_, value: any): string
			return (string.gsub(serde.encode("json", encodable(value, isInstance, {})), `"{NULL}"`, "null"))
		end,
		JSONDecode = function(_, text: string): any
			local ok, value = pcall(serde.decode, "json" :: "json", text)
			if not ok then
				error(`Can't parse JSON: {value}`, 2)
			end
			return value
		end,
		GenerateGUID = function(_, braces: boolean?): string
			local guid = string.gsub("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx", "[xy]", function(digit: string): string
				local value = if digit == "x" then math.random(0, 15) else math.random(8, 11)
				return string.format("%X", value)
			end)
			return if braces == false then guid else `\{{guid}\}`
		end,
	})
end
