--!strict
-- RBXScriptSignal and RBXScriptConnection for a stage: Connect, Once, Wait and ConnectParallel
-- (which connects as Connect does), Disconnect and Connected; a Wait on the spec's own thread
-- moves the clock until the signal fires. Handlers run in their own stage
-- threads, now under SignalBehavior Immediate or at the next resumption point under Deferred
-- (a handler disconnected meanwhile does not run). Only the stage fires them: code sees no Fire,
-- and no GetConnections, which Roblox gives no script (a spec counts with stage:listeners).
-- Every connection still connected counts in `live`. Does not claim parallel Luau.

local Scheduler = require("./scheduler")

local signal = {}

type Connection = { Connected: boolean, Disconnect: (self: Connection) -> () }
type Handler = { connection: Connection, callback: (...any) -> (), once: boolean }
type State = { name: string, handlers: { Handler } }

export type Hub = {
	new: (name: string) -> any,
	fire: (signal: any, ...any) -> (),
	disconnectAll: (signal: any) -> (),
	kind: (value: any) -> string?, -- "RBXScriptSignal", "RBXScriptConnection" or nil
	live: () -> number,
	listeners: (signal: any) -> number, -- the connections connected to `signal`
}

-- The signals of one stage; `immediate()` says whether handlers run at once.
function signal.hub(scheduler: Scheduler.Scheduler, immediate: () -> boolean): Hub
	local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
	local connections: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
	local live = 0

	local function disconnect(handlers: { Handler }, handler: Handler)
		if handler.connection.Connected then
			handler.connection.Connected = false
			live -= 1
			local index = table.find(handlers, handler)
			if index then
				table.remove(handlers, index)
			end
		end
	end

	local methods = {}
	local function connect(self: any, callback: (...any) -> (), once: boolean): Connection
		local state = states[self]
		assert(state, "Connect must be called with ':'")
		assert(type(callback) == "function", `Attempt to connect failed: Passed value is not a function`)
		local handler: Handler
		local connection = setmetatable({ Connected = true }, {
			__index = {
				Disconnect = function()
					disconnect(state.handlers, handler)
				end,
			},
			__tostring = function()
				return "Connection"
			end,
		}) :: any
		handler = { connection = connection, callback = callback, once = once }
		connections[connection] = true
		table.insert(state.handlers, handler)
		live += 1
		return connection
	end
	function methods.Connect(self: any, callback: (...any) -> ()): Connection
		return connect(self, callback, false)
	end
	methods.ConnectParallel = methods.Connect
	function methods.Once(self: any, callback: (...any) -> ()): Connection
		return connect(self, callback, true)
	end
	function methods.Wait(self: any): ...any
		local thread = coroutine.running()
		local what = `{states[self].name}:Wait()`
		local connection: Connection
		if not scheduler.owns(thread) then
			local got: { n: number, [number]: any }? = nil
			connection = connect(self, function(...: any)
				got = table.pack(...)
			end, true)
			scheduler.block(what, function()
				return got ~= nil
			end)
			local values = got :: { n: number, [number]: any }
			return table.unpack(values, 1, values.n)
		end
		connection = connect(self, function(...: any)
			connection:Disconnect()
			scheduler.resume(thread, ...)
		end, true)
		return scheduler.suspend(what)
	end

	local hub: Hub
	hub = {
		new = function(name: string): any
			local made = setmetatable({}, {
				-- Any other member errors as Roblox's does: scripts get no GetConnections there.
				__index = function(_, key: any): any
					local method = methods[key]
					if method == nil then
						error(`{key} is not a valid member of RBXScriptSignal`, 2)
					end
					return method
				end,
				__tostring = function()
					return `Signal {name}`
				end,
			})
			states[made] = { name = name, handlers = {} }
			return made
		end,
		fire = function(target: any, ...: any)
			local state = states[target]
			for _, handler in table.clone(state.handlers) do
				if not handler.connection.Connected then
					continue
				end
				if handler.once then
					disconnect(state.handlers, handler)
				end
				if immediate() then
					scheduler.spawn(handler.callback, ...)
				else
					scheduler.defer(function(...: any)
						if handler.once or handler.connection.Connected then
							handler.callback(...)
						end
					end, ...)
				end
			end
		end,
		disconnectAll = function(target: any)
			local state = states[target]
			for _, handler in table.clone(state.handlers) do
				disconnect(state.handlers, handler)
			end
		end,
		kind = function(value: any): string?
			return if states[value] then "RBXScriptSignal" elseif connections[value] then "RBXScriptConnection" else nil
		end,
		live = function(): number
			return live
		end,
		listeners = function(target: any): number
			return #states[target].handlers
		end,
	}
	return hub
end

return signal
