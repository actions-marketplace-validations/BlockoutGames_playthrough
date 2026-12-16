--!strict
-- The membrane between a stage's code and Lune's real instances (@lune/roblox): code only ever
-- holds proxies, one per instance. Reads and writes go through to Lune, so names, classes,
-- property types and defaults are Roblox's own; values going in are unwrapped and values coming
-- out wrapped. The proxy adds what Lune lacks, by Roblox's reflection (reflection.luau):
--   every event (Changed, GetPropertyChangedSignal, ChildAdded/Removed, DescendantAdded/Removing,
--   AncestryChanged, Destroying, AttributeChanged, GetAttributeChangedSignal), fired by writes
--   made through a proxy; callbacks (OnServerInvoke...) kept for stage:callback; read-only
--   properties refused; Destroy as Roblox does it (Parent nil and locked, connections gone, the
--   instance still readable); WaitForChild that waits on a stage thread (on the spec's own, the
--   clock moves until the child comes); Roblox's conversions
--   where Lune is stricter (a number for a string, an Enum item's name or value for an Enum, a
--   reference set to nil); a
--   BasePart's Position read and written through its CFrame; a text object's ContentText read
--   from its Text (RichText tags out, line breaks and the five escapes in); an attribute's number
--   kept whole (Lune stores a whole number as a 32-bit integer read back as a float); a method
--   with no stand-in errors and names stage:stub.
-- Does not claim physics, rendering, replication or Roblox's thread-safety and security checks.

local roblox: any = require("@lune/roblox")
local datatypes = require("./datatypes")
local Scheduler = require("./scheduler")
local Signal = require("./signal")
local reflection = require("./reflection")

local membrane = {}

export type Method = (self: any, ...any) -> ...any

export type Membrane = {
	wrap: (value: any) -> any,
	real: (value: any) -> any?, -- the Lune instance behind a proxy, or nil
	fire: (instance: any, event: string, ...any) -> (),
	-- `quiet`: as physics moves a part, firing no change events (stage:physics).
	write: (instance: any, property: string, value: any, engine: boolean, quiet: boolean?) -> (),
	destroy: (instance: any) -> (),
	callback: (instance: any, name: string) -> any,
	-- A member's stand-in, looked up by class from the instance's own class up: stage:stub
	-- puts stubs in `stubs`, the built-ins in `builtins`.
	stubs: { [any]: { [string]: Method } }, -- by Lune instance or class name
	builtins: { [string]: { [string]: Method } }, -- by class name
	-- stage:set(className, ...): a value for every instance of the class the engine gave none.
	classValues: { [string]: { [string]: any } },
	original: (instance: any, member: string) -> Method?, -- the member without stubs
	onParented: { (instance: any, moved: { any }, wasInGame: boolean, inGame: boolean) -> () },
	onTagged: { (instance: any, tag: string, added: boolean) -> () },
	instances: () -> number, -- instances in the game
	-- Instances code made that are out of the game and not destroyed: each such top instance, and
	-- what is inside it, while Lune still holds it (one nothing refers to goes when it is collected).
	detached: () -> number,
	-- What code did through proxies since the stage began: property writes, and the instances it
	-- made (Instance.new, Clone) by class.
	-- writesBy: the writes by "Class.Property".
	counts: { writes: number, writesBy: { [string]: number }, made: { [string]: number } },
	made: (instance: any) -> (), -- counts `instance` and its descendants as made
}

local function weak(): any
	return setmetatable({}, { __mode = "k" })
end

local function noStandIn(class: string, member: string): Method
	return function()
		error(`{class}:{member} has no stand-in in unit specs: stage:stub it, or test this at the integration level`, 2)
	end
end

-- What `owned` holds for a reference set to nil, which Lune cannot do.
local NONE = table.freeze({})

local ESCAPES = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }

-- A text object's Text as the player reads it, as ContentText gives it.
local function contentText(real: any): string
	local text = real.Text
	if not real.RichText then
		return text
	end
	text = string.gsub(text, "<br%s*/?>", "\n")
	text = string.gsub(text, "<[^>]*>", "")
	return (string.gsub(text, "&(%a+);", ESCAPES))
end

-- A ContentId property's Content twin, or the reverse (Image and ImageContent, MeshId and
-- MeshContent, TextureID and TextureContent), which Roblox keeps in step; nil for none.
local function twinOf(class: string, key: string): string?
	local datatype = reflection.datatype(class, key)
	local base = string.match(key, "^(.+)Content$") or key
	local names: { string } = if datatype == "ContentId"
		then { key .. "Content", (string.gsub(key, "I[dD]$", "")) .. "Content" }
		else { base, base .. "Id", base .. "ID" }
	for _, name in names do
		local other = reflection.datatype(class, name)
		if (datatype == "ContentId" and other == "Content") or (datatype == "Content" and other == "ContentId") then
			return name
		end
	end
	return nil
end

-- `value` as Roblox would convert it for a property of type `datatype`, or nil.
local function coerce(datatype: string?, value: any): any
	if datatype == "String" and type(value) == "number" then
		return tostring(value)
	end
	local enum = if datatype then string.match(datatype, "^Enum%.(.+)$") else nil
	if enum and type(value) == "string" then
		return roblox.Enum[enum][value]
	elseif enum and type(value) == "number" then
		for _, item in roblox.Enum[enum]:GetEnumItems() do
			if item.Value == value then
				return item
			end
		end
	end
	return nil
end

-- The game's DataModel (a Lune instance) and the stage's scheduler-driven signals.
function membrane.new(game: any, hub: Signal.Hub, scheduler: Scheduler.Scheduler): Membrane
	local proxies: { [any]: any } = setmetatable({}, { __mode = "v" }) :: any
	local reals: { [any]: any } = weak()
	local events: { [any]: { [string]: any } } = weak() -- by instance, then event name
	local propertySignals: { [any]: { [string]: any } } = weak()
	local attributeSignals: { [any]: { [string]: any } } = weak()
	local owned: { [any]: { [string]: any } } = weak() -- engine values Lune cannot hold
	-- Attribute numbers Lune would not give back as set, by instance then name: Roblox keeps a double.
	local exact: { [any]: { [string]: number } } = weak()
	local callbacks: { [any]: { [string]: any } } = weak()
	local destroyed: { [any]: boolean } = weak()
	local madeHere: { [any]: boolean } = weak() -- what code made, each tree by its top
	local nativeMethods: { [string]: Method } = {}
	local self: Membrane
	local proxyFor: (real: any) -> any

	local function realOf(value: any): any
		return reals[value] or (if typeof(value) == "Instance" then value else nil)
	end

	local function wrap(value: any): any
		if typeof(value) == "Instance" then
			local proxy = proxies[value]
			if proxy == nil then
				proxy = proxyFor(value)
				proxies[value] = proxy
				reals[proxy] = value
				datatypes.proxy(proxy, value)
			end
			return proxy
		elseif typeof(value) == "EnumItem" then
			return datatypes.standIn(value)
		elseif type(value) == "table" and reals[value] == nil then
			local out = {}
			for key, item in value do
				out[key] = wrap(item)
			end
			return out
		end
		return value
	end

	-- No Lune property or method takes a table, so only an instance, or an EnumItem's stand-in,
	-- is unwrapped.
	local function unwrap(value: any): any
		return reals[value] or datatypes.real(value)
	end

	local function wrapAll(...: any): ...any
		local values = table.pack(...)
		for index = 1, values.n do
			values[index] = wrap(values[index])
		end
		return table.unpack(values, 1, values.n)
	end

	local function unwrapAll(...: any): ...any
		local values = table.pack(...)
		for index = 1, values.n do
			values[index] = unwrap(values[index])
		end
		return table.unpack(values, 1, values.n)
	end

	local function signalIn(store: { [any]: { [string]: any } }, real: any, name: string, label: string): any
		local byName = store[real]
		if byName == nil then
			byName = {}
			store[real] = byName
		end
		local found = byName[name]
		if found == nil then
			found = hub.new(label)
			byName[name] = found
		end
		return found
	end

	local function fireIn(store: { [any]: { [string]: any } }, real: any, name: string, ...: any)
		local byName = store[real]
		local found = byName and byName[name]
		if found then
			hub.fire(found, wrapAll(...))
		end
	end

	local function read(real: any, key: string): (boolean, any)
		local over = owned[real]
		if over and over[key] ~= nil then
			return true, if over[key] == NONE then nil else over[key]
		elseif key == "Position" and real:IsA("BasePart") then
			return true, real.CFrame.Position
		elseif key == "ContentText" and (real:IsA("TextLabel") or real:IsA("TextButton") or real:IsA("TextBox")) then
			return true, contentText(real)
		elseif key == "LocalizedText" and (real:IsA("TextLabel") or real:IsA("TextButton")) then
			return true, real.Text -- a stage has no localization table to translate it with
		end
		local ok, value = pcall(function()
			return real[key]
		end)
		if not ok then -- no default, or a member Lune's reflection lacks (TextChatMessage.Timestamp)
			for _, class in reflection.lineage(real.ClassName) do
				local given = self.classValues[class]
				if given and given[key] ~= nil then
					return true, given[key]
				end
			end
			-- Lune keeps no asset id's default: Roblox's is empty, but for the few built-ins give.
			if reflection.datatype(real.ClassName, key) == "ContentId" then
				return true, ""
			end
		end
		return ok, value
	end

	-- Whether `key` is a member newer than Lune's database: Roblox's API dump names it, or a class
	-- value does for `real`'s class.
	local function newer(real: any, key: string): boolean
		if reflection.kind(real.ClassName, key) == "newer" then
			return true
		end
		for _, class in reflection.lineage(real.ClassName) do
			local given = self.classValues[class]
			if given and given[key] ~= nil then
				return true
			end
		end
		return false
	end

	local function changed(real: any, key: string, value: any)
		if real:IsA("ValueBase") then
			if key == "Value" then
				fireIn(events, real, "Changed", value)
			end
		else
			fireIn(events, real, "Changed", key)
		end
		fireIn(propertySignals, real, key)
	end

	-- `real`'s descendants in tree order, each child before what is inside it, as Roblox lists
	-- them (Lune lists them level by level).
	local function descendants(real: any, into: { any }?): { any }
		local out = into or {}
		for _, child in real:GetChildren() do
			table.insert(out, child)
			descendants(child, out)
		end
		return out
	end

	local function inGame(real: any): boolean
		return real == game or real:IsDescendantOf(game)
	end

	-- Parent changes with their events, in Roblox's order.
	local function setParent(real: any, parent: any)
		local old = real.Parent
		-- Roblox checks for no change before the lock: Parent = nil on a destroyed instance is quiet.
		if old == parent then
			return
		elseif destroyed[real] then
			error(
				`The Parent property of {real.Name} is locked, current parent: NULL, new parent {if parent
					then parent.Name
					else "NULL"}`,
				0
			)
		elseif parent and (parent == real or parent:IsDescendantOf(real)) then
			error(
				`Attempt to set parent of {real:GetFullName()} to {parent:GetFullName()} would result in circular reference`,
				0
			)
		end
		local moved = descendants(real, { real })
		local wasInGame = inGame(real)
		-- An ancestor of both the old and the new parent keeps the instance: Roblox tells only the
		-- ancestors it leaves and the ones it joins.
		local function holds(ancestor: any, other: any): boolean
			return other ~= nil and (ancestor == other or other:IsDescendantOf(ancestor))
		end
		local ancestor = old
		while ancestor and not holds(ancestor, parent) do
			for _, item in moved do
				fireIn(events, ancestor, "DescendantRemoving", item)
			end
			ancestor = ancestor.Parent
		end
		real.Parent = parent
		if old then
			fireIn(events, old, "ChildRemoved", real)
		end
		if parent then
			ancestor = parent
			while ancestor and not holds(ancestor, old) do
				for _, item in moved do
					fireIn(events, ancestor, "DescendantAdded", item)
				end
				ancestor = ancestor.Parent
			end
			fireIn(events, parent, "ChildAdded", real)
		end
		for _, item in moved do
			fireIn(events, item, "AncestryChanged", real, parent)
		end
		changed(real, "Parent", parent)
		for _, hook in self.onParented do
			hook(real, moved, wasInGame, inGame(real))
		end
	end

	local function write(instance: any, key: string, value: any, engine: boolean, quiet: boolean?)
		local real = realOf(instance)
		local raw = unwrap(value)
		if key == "Parent" then
			setParent(real, raw)
			return
		end
		local _, old = read(real, key)
		local datatype = reflection.datatype(real.ClassName, key)
		if key == "Position" and real:IsA("BasePart") then
			real.CFrame = datatypes.call(roblox.CFrame.new, raw) * real.CFrame.Rotation
			if not quiet then
				changed(real, "CFrame", real.CFrame)
			end
		else
			local ok, problem = pcall(function()
				real[key] = raw
			end)
			if not ok then
				local converted = coerce(datatype, raw)
				if converted ~= nil then
					raw = converted
					ok, problem = pcall(function()
						real[key] = raw
					end)
				end
			end
			local over = owned[real]
			if ok then
				if over then
					over[key] = nil
				end
			elseif engine or (raw == nil and datatype == "Ref") or newer(real, key) then
				-- An engine value Lune cannot hold (a property newer than its reflection database),
				-- a reference set back to nil, or a newer property a built-in gave a default.
				if over == nil then
					over = {}
					owned[real] = over
				end
				over[key] = if raw == nil then NONE else raw
			elseif datatype == nil and reflection.kind(real.ClassName, key) == nil then
				error(`{key} is not a valid member of {real.ClassName} "{real:GetFullName()}"`, 0)
			else
				error(datatypes.message(problem), 0)
			end
		end
		local _, new = read(real, key)
		-- In step before either change event fires, so a handler of one reads the other's new value.
		local twin = if datatype == "ContentId" or datatype == "Content" then twinOf(real.ClassName, key) else nil
		local before, after
		if twin then
			_, before = read(real, twin)
			after = if datatype == "ContentId" then roblox.Content.fromUri(new) else new.Uri or ""
			real[twin] = after
		end
		if new ~= old and not quiet then
			changed(real, key, new)
		end
		if twin and after ~= before and not quiet then
			changed(real, twin, after)
		end
	end

	local function destroy(instance: any)
		local real = realOf(instance)
		if destroyed[real] then
			return
		end
		fireIn(events, real, "Destroying")
		if real.Parent then
			setParent(real, nil)
		end
		destroyed[real] = true
		for _, child in real:GetChildren() do
			destroy(child)
		end
		for _, store in { events, propertySignals, attributeSignals } do
			for _, found in (store[real] or {}) :: { [string]: any } do
				hub.disconnectAll(found)
			end
		end
	end

	-- Remove, as Roblox does it: the instance and each of its descendants are unparented.
	local function remove(real: any)
		setParent(real, nil)
		for _, child in real:GetChildren() do
			remove(child)
		end
	end

	local function attribute(real: any, name: string): any
		local numbers = exact[real]
		local value = numbers and numbers[name]
		if value ~= nil then
			return value
		end
		return real:GetAttribute(name)
	end

	-- Copies the exact attribute numbers of `from`'s tree onto its clone `to`.
	local function copyExact(from: any, to: any)
		if exact[from] then
			exact[to] = table.clone(exact[from])
		end
		local copies = to:GetChildren()
		for index, child in from:GetChildren() do
			copyExact(child, copies[index])
		end
	end

	-- The instance a method of `member` was called on, refusing a call made with '.'.
	local function selfOf(proxy: any, member: string): any
		local real = reals[proxy]
		if real == nil then
			error(`Expected ':' not '.' calling member function {member}`, 0)
		end
		return real
	end

	-- Instance members the membrane itself stands in for: those that fire events, wait, or keep
	-- what Lune would lose.
	local instanceMethods: { [string]: Method } = {
		Destroy = function(proxy)
			destroy(proxy)
		end,
		Remove = function(proxy)
			remove(realOf(proxy))
		end,
		GetDescendants = function(proxy): { any }
			return wrap(descendants(realOf(proxy)))
		end,
		ClearAllChildren = function(proxy)
			for _, child in realOf(proxy):GetChildren() do
				destroy(child)
			end
		end,
		SetAttribute = function(proxy, name: string, value: any)
			local real = realOf(proxy)
			local old = attribute(real, name)
			local raw = unwrap(value)
			real:SetAttribute(name, raw)
			local numbers = exact[real] or {}
			exact[real] = numbers
			numbers[name] = if type(raw) == "number" and real:GetAttribute(name) ~= raw then raw else nil
			if attribute(real, name) ~= old then
				fireIn(events, real, "AttributeChanged", name)
				fireIn(attributeSignals, real, name)
			end
		end,
		GetAttribute = function(proxy, name: string): any
			return wrap(attribute(selfOf(proxy, "GetAttribute"), name))
		end,
		GetAttributes = function(proxy): { [string]: any }
			local real = selfOf(proxy, "GetAttributes")
			local all = real:GetAttributes()
			local numbers: { [string]: number } = exact[real] or {}
			for name, value in numbers do
				all[name] = value
			end
			return wrap(all)
		end,
		Clone = function(proxy): any
			local real = selfOf(proxy, "Clone")
			local copy = real:Clone()
			copyExact(real, copy)
			self.made(copy)
			return wrap(copy)
		end,
		AddTag = function(proxy, tag: string)
			local real = realOf(proxy)
			if not real:HasTag(tag) then
				real:AddTag(tag)
				for _, hook in self.onTagged do
					hook(real, tag, true)
				end
			end
		end,
		RemoveTag = function(proxy, tag: string)
			local real = realOf(proxy)
			if real:HasTag(tag) then
				real:RemoveTag(tag)
				for _, hook in self.onTagged do
					hook(real, tag, false)
				end
			end
		end,
		GetPropertyChangedSignal = function(proxy, property: string)
			local real = realOf(proxy)
			if
				reflection.datatype(real.ClassName, property) == nil
				and reflection.kind(real.ClassName, property) == nil
				and not newer(real, property)
			then
				error(`{property} is not a valid property name.`, 0)
			end
			return signalIn(propertySignals, real, property, `{real.Name}.{property} changed`)
		end,
		WaitForChild = function(proxy, name: string, timeout: number?): any
			local real = realOf(proxy)
			local child = real:FindFirstChild(name)
			if child then
				return wrap(child)
			elseif not scheduler.owns(coroutine.running()) then
				local deadline = if timeout then scheduler.now() + timeout else math.huge
				scheduler.block(`WaitForChild("{name}")`, function()
					child = real:FindFirstChild(name)
					return child ~= nil or scheduler.now() >= deadline - 1e-9
				end)
				return wrap(child)
			end
			local thread = coroutine.running()
			local timer: thread? = nil
			local connection
			connection = signalIn(events, real, "ChildAdded", `{real.Name}.ChildAdded`):Connect(function(added: any)
				if added.Name == name then
					connection:Disconnect()
					if timer then
						scheduler.task.cancel(timer)
					end
					scheduler.resume(thread, added)
				end
			end)
			if timeout then
				timer = scheduler.task.delay(timeout, function()
					connection:Disconnect()
					scheduler.resume(thread, nil)
				end)
			end
			return scheduler.suspend(`WaitForChild("{name}")`)
		end,
		GetAttributeChangedSignal = function(proxy, name: string)
			local real = realOf(proxy)
			return signalIn(attributeSignals, real, name, `{real.Name} attribute {name} changed`)
		end,
	}

	-- Each raises Lune's errors as the strings Roblox's engine raises.
	for name, method in instanceMethods do
		instanceMethods[name] = function(...: any): ...any
			return datatypes.call(method, ...)
		end
	end

	-- A stub's or built-in's spec-side view: it gets Lune's EnumItems and its own come back as the
	-- stage's stand-ins, as a native method's do.
	local crossings: { [Method]: Method } = weak()
	local function crossed(method: Method): Method
		local found = crossings[method]
		if found == nil then
			found = function(proxy: any, ...: any): ...any
				return datatypes.outward(datatypes.call(method, proxy, datatypes.inward(...)))
			end
			crossings[method] = found
		end
		return found
	end

	local function original(instance: any, member: string): Method?
		local real = realOf(instance)
		for _, class in reflection.lineage(real.ClassName) do
			local builtin = self.builtins[class] and self.builtins[class][member]
			if builtin then
				return crossed(builtin)
			end
		end
		if instanceMethods[member] then
			return instanceMethods[member]
		end
		local ok, value = pcall(function()
			return real[member]
		end)
		if ok and type(value) == "function" then
			local method = nativeMethods[member]
			if method == nil then
				method = function(proxy: any, ...: any): ...any
					local target = reals[proxy]
					if target == nil then
						error(`Expected ':' not '.' calling member function {member}`, 0)
					end
					return wrapAll(datatypes.call(target[member], target, unwrapAll(...)))
				end
				nativeMethods[member] = method
			end
			return method
		end
		return nil
	end

	local function stubbed(real: any, member: string): Method?
		local own = self.stubs[real]
		if own and own[member] then
			return own[member]
		end
		for _, class in reflection.lineage(real.ClassName) do
			local byClass = self.stubs[class]
			if byClass and byClass[member] then
				return byClass[member]
			end
		end
		return nil
	end

	local function index(real: any, key: string): any
		local over = owned[real]
		if over and over[key] ~= nil then
			return if over[key] == NONE then nil else wrap(over[key])
		end
		local stub = stubbed(real, key)
		if stub then
			return crossed(stub)
		end
		local method = original(real, key)
		if method then
			return method
		end
		local class = real.ClassName
		local kind = reflection.kind(class, key)
		if kind == "event" then
			return signalIn(events, real, key, `{real.Name}.{key}`)
		elseif kind == "callback" then
			error(`{key} is a callback member of {class}; you can only set the callback value, get is not available`, 0)
		elseif kind == "method" then
			return noStandIn(class, key)
		end
		local ok, value = read(real, key)
		if ok then
			return wrap(value)
		elseif kind == "newer" then
			error(
				`{class}.{key} is newer than Lune's reflection database: it has no value in unit specs until code writes one, or stage:set gives it (or its class) one`,
				3
			)
		elseif
			kind == "readOnly"
			or string.find(tostring(value), "missing default value", 1, true)
			or string.find(tostring(value), "malformed property info", 1, true)
		then
			error(`{class}.{key} has no value in unit specs until the engine sets one: stage:set it, or its class`, 3)
		end
		error(`{key} is not a valid member of {class} "{real:GetFullName()}"`, 0)
	end

	local function newindex(real: any, key: string, value: any)
		local class = real.ClassName
		local kind = reflection.kind(class, key)
		if kind == "callback" then
			local byName = callbacks[real] or {}
			callbacks[real] = byName
			byName[key] = value
			return
		elseif kind == "readOnly" then
			error(`Unable to assign property {key}. Property is read only`, 0)
		elseif kind == "event" or kind == "method" then
			error(`{key} is not a valid member of {class} "{real:GetFullName()}"`, 0)
		end
		write(real, key, value, false)
		self.counts.writes += 1
		local name = `{class}.{key}`
		self.counts.writesBy[name] = (self.counts.writesBy[name] or 0) + 1
	end

	-- A locked table whose reads and writes go through the membrane.
	function proxyFor(real: any): any
		return setmetatable({}, {
			__index = function(_, key: string): any
				return index(real, key)
			end,
			__newindex = function(_, key: string, value: any)
				newindex(real, key, value)
			end,
			__tostring = function(): string
				return real.Name
			end,
			__metatable = "The metatable is locked",
		})
	end

	self = {
		wrap = wrap,
		real = function(value: any): any?
			return reals[value]
		end,
		fire = function(instance: any, event: string, ...: any)
			local real = realOf(instance)
			local kind = reflection.kind(real.ClassName, event)
			if kind ~= "event" then
				error(`{event} is not an event of {real.ClassName}`, 3)
			end
			-- A remote's or a bindable's tables arrive as copies, as Roblox sends them; an engine
			-- event's as they are, unless they hold EnumItems to give as the stage's (a copy then).
			local copies = real:IsA("BaseRemoteEvent") or real:IsA("BindableEvent")
			local found = events[real] and events[real][event]
			if found then
				local values = table.pack(...)
				for at = 1, values.n do
					local value = values[at]
					values[at] = if copies or type(value) ~= "table" then wrap(value) else datatypes.outward(value)
				end
				hub.fire(found, table.unpack(values, 1, values.n))
			end
		end,
		write = write,
		destroy = destroy,
		callback = function(instance: any, name: string): any
			local byName = callbacks[realOf(instance)]
			return byName and byName[name]
		end,
		stubs = weak(),
		builtins = {},
		classValues = {},
		original = original,
		onParented = {},
		onTagged = {},
		instances = function(): number
			return #game:GetDescendants()
		end,
		detached = function(): number
			local count = 0
			for real in madeHere do
				if real.Parent == nil and not destroyed[real] then
					count += 1 + #real:GetDescendants()
				end
			end
			return count
		end,
		counts = { writes = 0, writesBy = {}, made = {} },
		made = function(instance: any)
			madeHere[instance] = true
			for _, item in descendants(instance, { instance }) do
				self.counts.made[item.ClassName] = (self.counts.made[item.ClassName] or 0) + 1
			end
		end,
	}
	return self
end

return membrane
