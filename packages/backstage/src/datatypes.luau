--!strict
-- Roblox's datatypes for the modules unit specs load in Lune: Lune's own (@lune/roblox), so
-- Vector3, Vector2, CFrame, Color3, UDim, UDim2, Enum, Instance.new and the rest behave and print
-- as Roblox's do (`typeof` already knows them), and TweenInfo, RaycastParams, OverlapParams,
-- DockWidgetPluginGuiInfo, Random, FloatCurveKey and Path2DControlPoint, which Lune lacks. In a
-- stage, a datatype given a stage instance (Content.fromObject) gets Lune's instance behind it.
-- Each EnumItem is one value, as on Roblox, so code can key a table by one (Lune makes a new
-- EnumItem each time one is read). In a stage each is a stand-in whose EnumType is the stage's
-- Enum, so `item.EnumType == Enum.SortDirection` holds there too; the stage's membrane and
-- datatypes give Lune its own item and hand the stand-in back (stageGlobals).

local roblox: any = require("@lune/roblox") -- its typedefs leave the datatypes out

local engine = {}

-- Lune raises its errors as LuaError userdata, where Roblox's engine raises strings that code
-- matches on: the message alone, from Lune's "runtime error: <message>\nstack traceback:...".
function engine.message(problem: any): any
	if type(problem) ~= "userdata" then
		return problem
	end
	local text = tostring(problem)
	return (string.gsub(string.match(text, "^(.-)\nstack traceback:") or text, "^runtime error: ", ""))
end

-- `fn(...)`, its error raised as Roblox's engine would raise it (message).
function engine.call(fn: (...any) -> ...any, ...: any): ...any
	local results = table.pack(pcall(fn, ...))
	if not results[1] then
		error(engine.message(results[2]), 0)
	end
	return table.unpack(results, 2, results.n)
end

-- Lune 0.10.5's CFrame.lookAt (and CFrame.new(at, target)) turns the wrong way: its rotation is
-- the inverse of Roblox's. Built from the axes instead, which Lune gets right.
local function lookAt(at: any, target: any, up: any?): any
	local look = (target - at).Unit
	local right = look:Cross(up or roblox.Vector3.yAxis)
	if right.Magnitude < 1e-6 then
		right = roblox.Vector3.xAxis -- looking straight along `up`
	end
	right = right.Unit
	return roblox.CFrame.fromMatrix(at, right, right:Cross(look), -look)
end

local CFrame = setmetatable({
	lookAt = lookAt,
	new = function(...: any): any
		local first, second = ...
		if select("#", ...) == 2 and typeof(first) == "Vector3" and typeof(second) == "Vector3" then
			return lookAt(first, second)
		end
		return roblox.CFrame.new(...)
	end,
}, { __index = roblox.CFrame })

-- Roblox's TweenInfo, which Lune lacks: its fields, frozen, with Roblox's defaults. Its metatable
-- names the type, so a second loaded copy of this module knows it too (Playthrough's own specs).
local TWEEN_INFO = table.freeze({ __type = "TweenInfo" })
local dockInfos: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- The filter lists a query's params take, which start nil.
local LISTS = { ExcludeInstances = true, IncludeInstances = true }

-- A new RaycastParams or OverlapParams (`kind`) with `defaults`, as Roblox's: an unknown member
-- refused, and each instance list copied going in and coming out, so code adds to
-- FilterDescendantsInstances with AddToFilter. Its metatable names the type, as TweenInfo's does.
local function queryParams(kind: string, defaults: { [string]: any }): any
	local values = table.clone(defaults)
	local function known(key: string)
		if defaults[key] == nil and not LISTS[key] then
			error(`{key} is not a valid member of {kind}`, 3)
		end
	end
	local function copy(list: any): any
		return if type(list) == "table" then table.clone(list) else list
	end
	local function addToFilter(_: any, instances: any)
		-- An array, or one instance (a stage's is a table whose metatable is locked).
		local added = if type(instances) == "table" and getmetatable(instances) == nil then instances else { instances }
		table.move(added, 1, #added, #values.FilterDescendantsInstances + 1, values.FilterDescendantsInstances)
	end
	return setmetatable({}, {
		__type = kind,
		__index = function(_, key: string): any
			if key == "AddToFilter" then
				return addToFilter
			end
			known(key)
			return copy(values[key])
		end,
		__newindex = function(_, key: string, value: any)
			known(key)
			values[key] = copy(value)
		end,
		__tostring = function(): string
			return kind
		end,
	})
end

-- TweenInfo, RaycastParams, OverlapParams and DockWidgetPluginGuiInfo, their default EnumItems
-- through `item` (a stage's stand-ins, or Lune's own outside stages).
local function madeDatatypes(item: (any) -> any): (any, any, any, any)
	local TweenInfo = table.freeze({
		new = function(
			time: number?,
			easingStyle: any?,
			easingDirection: any?,
			repeatCount: number?,
			reverses: boolean?,
			delayTime: number?
		): any
			return table.freeze(setmetatable({
				Time = time or 1,
				EasingStyle = easingStyle or item(roblox.Enum.EasingStyle.Quad),
				EasingDirection = easingDirection or item(roblox.Enum.EasingDirection.Out),
				RepeatCount = repeatCount or 0,
				Reverses = reverses == true,
				DelayTime = delayTime or 0,
			}, TWEEN_INFO))
		end,
	})

	-- Roblox's RaycastParams and OverlapParams, with Roblox's defaults, for code that builds one
	-- for a query (builtins/WorldRoot.luau).
	local function filterDefaults(): { [string]: any }
		return {
			FilterDescendantsInstances = {},
			FilterType = item(roblox.Enum.RaycastFilterType.Exclude),
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
		}
	end
	local RaycastParams = table.freeze({
		new = function(): any
			local defaults = filterDefaults()
			defaults.IgnoreWater = false
			defaults.Margin = 0
			defaults.SizeGradient = 0
			return queryParams("RaycastParams", defaults)
		end,
	})
	local OverlapParams = table.freeze({
		new = function(): any
			local defaults = filterDefaults()
			defaults.MaxParts = 0 -- no limit
			defaults.Tolerance = 0
			return queryParams("OverlapParams", defaults)
		end,
	})

	-- Roblox's DockWidgetPluginGuiInfo, which Lune lacks: its fields, frozen, for plugin code that
	-- makes a dock widget.
	local DockWidgetPluginGuiInfo = table.freeze({
		new = function(
			dockState: any?,
			enabled: boolean?,
			overrideRestore: boolean?,
			floatX: number?,
			floatY: number?,
			minWidth: number?,
			minHeight: number?
		): any
			local info = table.freeze({
				InitialDockState = dockState or item(roblox.Enum.InitialDockState.Right),
				InitialEnabled = enabled == true,
				InitialEnabledShouldOverrideRestore = overrideRestore == true,
				FloatingXSize = floatX or 0,
				FloatingYSize = floatY or 0,
				MinWidth = minWidth or 0,
				MinHeight = minHeight or 0,
			})
			dockInfos[info] = true
			return info
		end,
	})
	return TweenInfo, RaycastParams, OverlapParams, DockWidgetPluginGuiInfo
end

-- Roblox's Random, which Lune lacks: a generator of its own per object, so a seed gives one
-- sequence and Clone carries on from where the original is. xorshift128: Roblox's own sequence
-- per seed (PCG32) is not reproduced, only its API and ranges.
local RANDOM = { __type = "Random" }
RANDOM.__index = RANDOM

local function nextWord(state: { number }): number
	local t = bit32.bxor(state[1], bit32.lshift(state[1], 11))
	state[1], state[2], state[3] = state[2], state[3], state[4]
	state[4] = bit32.bxor(state[4], bit32.rshift(state[4], 19), t, bit32.rshift(t, 8))
	return state[4]
end

-- A number in [0, 1), from 53 random bits.
local function unit(self: any): number
	return (bit32.rshift(nextWord(self.state), 5) * 67108864 + bit32.rshift(nextWord(self.state), 6)) / 2 ^ 53
end

function RANDOM.NextNumber(self: any, min: number?, max: number?): number
	local low = min or 0
	return low + unit(self) * ((max or 1) - low)
end

function RANDOM.NextInteger(self: any, min: number, max: number): number
	min, max = math.floor(min), math.floor(max)
	if max < min then
		min, max = max, min -- Roblox swaps them rather than erroring (Studio: NextInteger(2, 1) gives 1 or 2)
	end
	return min + math.floor(unit(self) * (max - min + 1))
end

function RANDOM.NextUnitVector(self: any): any
	local z, angle = unit(self) * 2 - 1, unit(self) * 2 * math.pi
	local radius = math.sqrt(1 - z * z)
	return roblox.Vector3.new(radius * math.cos(angle), radius * math.sin(angle), z)
end

function RANDOM.Shuffle(self: any, list: { any })
	if type(list) ~= "table" then
		error(`invalid argument #1 to 'Shuffle' (table expected, got {typeof(list)})`, 2)
	end
	for index = #list, 2, -1 do
		local other = 1 + math.floor(unit(self) * index)
		list[index], list[other] = list[other], list[index]
	end
end

function RANDOM.Clone(self: any): any
	return setmetatable({ state = table.clone(self.state) }, RANDOM)
end

RANDOM.__tostring = function(): string
	return "Random"
end

local Random = table.freeze({
	new = function(seed: number?): any
		local whole = math.floor(seed or math.random(0, 2 ^ 31 - 2))
		local low, high = whole % 2 ^ 32, (whole // 2 ^ 32) % 2 ^ 32
		local state = { bit32.bxor(low, 0x9E3779B9), bit32.bxor(high, 0x243F6A88), 0xB7E15162, 0x6A09E667 }
		for _ = 1, 16 do -- mixes the seed through every word
			nextWord(state)
		end
		return setmetatable({ state = state }, RANDOM)
	end,
})

-- Roblox's FloatCurveKey and Path2DControlPoint, which Lune lacks: their fields, frozen.
local FLOAT_CURVE_KEY = table.freeze({ __type = "FloatCurveKey" })
local FloatCurveKey = table.freeze({
	new = function(time: number, value: number, interpolation: any): any
		return table.freeze(setmetatable({
			Time = time,
			Value = value,
			Interpolation = interpolation,
			LeftTangent = nil,
			RightTangent = nil,
		}, FLOAT_CURVE_KEY))
	end,
})
local CONTROL_POINT = table.freeze({ __type = "Path2DControlPoint" })
local Path2DControlPoint = table.freeze({
	new = function(position: any?, leftTangent: any?, rightTangent: any?): any
		return table.freeze(setmetatable({
			Position = position or roblox.UDim2.new(),
			LeftTangent = leftTangent or roblox.UDim2.new(),
			RightTangent = rightTangent or roblox.UDim2.new(),
		}, CONTROL_POINT))
	end,
})

-- Stage instances' proxies and the Lune instances behind them (membrane.luau registers each), so
-- a datatype that takes an instance (Content.fromObject) gets Lune's.
-- shortcut: a datatype's instance fields (content.Object) read back Lune's; wrap them when a spec needs the proxy.
local instanceOf: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
function engine.proxy(proxy: any, real: any)
	instanceOf[proxy] = real
end

-- The one EnumItem equal to `item`. In a copy of this module a unit run loaded (a spec's stage),
-- the global Enum is the run's own, whose items are the ones specs name: this copy hands those out.
local items: { [string]: any } = {}
local runEnum: any = Enum
function engine.enumItem(item: any): any
	local key = tostring(item)
	local found = items[key]
	if found == nil then
		local enum, name = string.match(key, "^Enum%.([^.]+)%.(.+)$")
		found = if runEnum and enum then runEnum[enum][name] else item
		items[key] = found
	end
	return found
end

-- The kind of each Enum wrapper: "Enums" (Enum itself) or "Enum".
local enums: { [any]: string } = setmetatable({}, { __mode = "k" }) :: any

-- The metatable field `field` of a TweenInfo or a stage's EnumItem, read raw (a strict class's
-- metatable errors on a key it lacks), or nil.
local function marked(value: any, field: string): any
	local meta = if type(value) == "table" or type(value) == "userdata" then getmetatable(value) else nil
	return if type(meta) == "table" then rawget(meta, field) else nil
end

-- The value Lune takes for `value`: Lune's own EnumItem for a stage's stand-in, else `value`.
function engine.real(value: any): any
	local real = if type(value) == "userdata" then marked(value, "__real") else nil
	return if real ~= nil then real else value
end

-- The datatype name of a value Lune's typeof does not know ("TweenInfo"), or nil.
function engine.typeof(value: any): string?
	local named = marked(value, "__type")
	return if named == "TweenInfo"
			or named == "EnumItem"
			or named == "RaycastParams"
			or named == "OverlapParams"
			or named == "RaycastResult"
			or named == "Random"
			or named == "FloatCurveKey"
			or named == "Path2DControlPoint"
		then named
		elseif dockInfos[value] then "DockWidgetPluginGuiInfo"
		else enums[value]
end

-- `value` with each EnumItem in it (Lune's or a stage's) through `item`: a plain table holding one
-- is copied, keys and cycles too; any other table (a stub's mock, a signal, a RaycastParams) is kept.
local function through(item: (any) -> any, value: any, seen: { [any]: any }): any
	local named = engine.typeof(value)
	if named == "EnumItem" or typeof(value) == "EnumItem" or instanceOf[value] then
		return item(value)
	elseif type(value) ~= "table" or getmetatable(value) ~= nil or named then
		return value
	elseif seen[value] then
		return seen[value]
	end
	local copy, changed = table.clone(value), false
	seen[value] = copy -- a cycle back to `value` holds the copy, which counts as a change
	for key, entry in value do
		local newKey, newEntry = through(item, key, seen), through(item, entry, seen)
		if not rawequal(newKey, key) or not rawequal(newEntry, entry) then
			changed = true
			copy[key] = nil
			copy[newKey] = newEntry
		end
	end
	seen[value] = if changed then copy else value
	return seen[value]
end

-- Each of `...` through `through`.
local function converted(item: (any) -> any, ...: any): ...any
	local values = table.pack(...)
	local seen = {}
	for index = 1, values.n do
		values[index] = through(item, values[index], seen)
	end
	return table.unpack(values, 1, values.n)
end

-- Lune's `Enum`, or one of its enums, handing out the one EnumItem of each through `item`;
-- `made` keeps the wrappers of one kind of item.
local function enumOf(real: any, kind: string, item: (any) -> any, made: { [string]: any }): any
	local key = tostring(real)
	if made[key] then
		return made[key]
	end
	local wrapper = setmetatable({}, {
		__index = function(_, name: string): any
			local value = engine.call(function(): any
				return real[name]
			end)
			if type(value) == "function" then
				return function(_: any, ...: any): ...any
					return converted(item, value(real, ...))
				end
			elseif typeof(value) == "Enum" then
				return enumOf(value, "Enum", item, made)
			end
			return converted(item, value)
		end,
		__tostring = function(): string
			return tostring(real)
		end,
	})
	enums[wrapper] = kind
	made[key] = wrapper
	return wrapper
end

-- A stage's EnumItem: one stand-in per item, read as Lune's (Name, Value, IsA, tostring), its
-- EnumType the stage's Enum. Its metatable names the type and holds Lune's item, so a second
-- loaded copy of this module knows it too (Playthrough's own specs).
local standIns: { [string]: any } = {}
local stageEnum: any
function engine.standIn(item: any): any
	local key = tostring(item)
	local found = standIns[key]
	if found == nil then
		local real = engine.enumItem(item)
		local enumName = string.match(key, "^Enum%.([^.]+)%.")
		found = newproxy(true)
		local meta = getmetatable(found)
		meta.__type = "EnumItem"
		meta.__real = real
		meta.__index = function(_, name: string): any
			if name == "EnumType" then
				return stageEnum[enumName]
			elseif name == "IsA" then -- Roblox's, which Lune's EnumItem lacks
				return function(_: any, enum: string): boolean
					return enum == enumName
				end
			end
			return real[name]
		end
		meta.__tostring = function(): string
			return key
		end
		standIns[key] = found
	end
	return found
end
stageEnum = enumOf(roblox.Enum, "Enums", engine.standIn, {})

-- Values from Lune or from code outside stages, as a stage's code takes them.
local function outward(...: any): ...any
	return converted(function(value: any): any
		return if instanceOf[value] then value else engine.standIn(value)
	end, ...)
end

-- Values from a stage's code, as Lune and code outside stages take them.
local function inward(...: any): ...any
	return converted(engine.real, ...)
end
engine.inward = inward
engine.outward = outward

-- Every datatype and Enum, by its global name, as code outside stages sees them: Lune's EnumItems.
engine.globals = {} :: { [string]: any }
for name, value in roblox do
	if type(value) ~= "function" then
		engine.globals[name] = value
	end
end
engine.globals.CFrame = CFrame
engine.globals.Random = Random
engine.globals.FloatCurveKey = FloatCurveKey
engine.globals.Path2DControlPoint = Path2DControlPoint
engine.globals.TweenInfo, engine.globals.RaycastParams, engine.globals.OverlapParams, engine.globals.DockWidgetPluginGuiInfo = madeDatatypes(
	function(item: any): any
		return item
	end
)
engine.globals.Enum = enumOf(roblox.Enum, "Enums", engine.enumItem, {})
engine.globals.typeof = function(value: any): string
	return engine.typeof(value) or typeof(value)
end

-- The same as a stage's code sees them: its Enum's stand-ins, given to Lune as Lune's own items.
-- shortcut: a Lune datatype's own EnumItem fields (font.Weight) stay Lune's; wrap its values if code compares them.
engine.stageGlobals = {} :: { [string]: any }
for name, value in engine.globals do
	engine.stageGlobals[name] = if type(value) == "table"
		then setmetatable({}, {
			__index = function(_, key: string): any
				local field = value[key]
				if type(field) == "function" then
					return function(...: any): ...any
						return outward(engine.call(
							field,
							converted(function(given: any): any
								return instanceOf[given] or engine.real(given)
							end, ...)
						))
					end
				end
				return outward(field)
			end,
		})
		else value
end
engine.stageGlobals.TweenInfo, engine.stageGlobals.RaycastParams, engine.stageGlobals.OverlapParams, engine.stageGlobals.DockWidgetPluginGuiInfo =
	madeDatatypes(engine.standIn)
engine.stageGlobals.Enum = stageEnum

return engine
