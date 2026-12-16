--!strict
-- Recording proxies: an argument whose shape the generator does not know (no type, `any`, a type
-- from somewhere it cannot read) is passed as a proxy that writes down what the code does with it:
-- the fields it reads, and whether a value is added to (a number), joined to text or given to a
-- string function (a string), called (a function), measured or looped over (an array). The call's
-- outcome is thrown away; what was learned builds the argument the next time (Pynguin's type
-- tracing). A value the code compares with a number, or hands to a library that wants one, is
-- learned from the error that makes: it is the last value read.

local literal = require("./literal")

local trace = {}

export type Node = {
	fields: { [any]: Node },
	kind: ("number" | "string" | "function")?,
	array: boolean, -- measured with # or looped over
	count: number, -- fields recorded
}

export type State = { last: Node?, learned: boolean }

-- Fields one value records at most: code that reads a field per step of a long loop (`disabled[i]`
-- up to math.huge) would build an argument of millions of them.
local FIELDS = 20

local STRING_METHODS = {}
for _, name in string.split("byte find format gmatch gsub len lower match rep reverse split sub upper", " ") do
	STRING_METHODS[name] = true
end

-- What an error says about the last value read.
local BLAME: { { pattern: string, kind: "number" | "string" } } = {
	{ pattern = "attempt to compare", kind = "number" },
	{ pattern = "number expected, got table", kind = "number" },
	{ pattern = "invalid 'for'", kind = "number" },
	{ pattern = "string expected, got table", kind = "string" },
	{ pattern = "attempt to concatenate", kind = "string" },
}

function trace.node(): Node
	return { fields = {}, array = false, count = 0 }
end

local function learn(state: State, node: Node, kind: "number" | "string" | "function")
	if node.kind == nil and next(node.fields) == nil then
		node.kind = kind
		state.learned = true
	end
end

local proxy: (node: Node, state: State) -> any

-- A value for `node` that records what is still unknown: a known leaf is its value, the rest are
-- proxies.
local function instance(node: Node, state: State): any
	if node.kind == "number" then
		return 1
	elseif node.kind == "string" then
		return "text"
	elseif node.kind == "function" then
		return function() end
	end
	return proxy(node, state)
end

function proxy(node: Node, state: State): any
	local function child(key: any): Node
		if node.fields[key] == nil then
			if node.count >= FIELDS then
				return trace.node() -- read, not recorded
			end
			node.fields[key], node.count = trace.node(), node.count + 1
			state.learned = true
		end
		return node.fields[key]
	end
	local function number(): number
		learn(state, node, "number")
		return 1
	end
	local self = {}
	return setmetatable(self, {
		__index = function(_, key: any): any
			local found = child(key)
			state.last = found
			if STRING_METHODS[key] then
				-- `value:upper()`: a function whose first argument is this value says it is a string.
				return function(first: any): any
					if first == self and next(found.fields) == nil and node.fields[key] == found then
						node.fields[key], node.count = nil, node.count - 1
						learn(state, node, "string")
					end
					return nil
				end
			end
			return instance(found, state)
		end,
		__len = function(): number
			if not node.array then
				node.array, state.learned = true, true
			end
			return 1
		end,
		__iter = function(): any
			if not node.array then
				node.array, state.learned = true, true
			end
			local done = false
			return function(): (any, any)
				if done then
					return nil, nil
				end
				done = true
				local found = child(1)
				state.last = found
				return 1, instance(found, state)
			end
		end,
		__call = function(): any
			learn(state, node, "function")
			return nil
		end,
		__concat = function(): string
			learn(state, node, "string")
			return "text"
		end,
		__add = number,
		__sub = number,
		__mul = number,
		__div = number,
		__idiv = number,
		__mod = number,
		__pow = number,
		__unm = number,
		-- No __lt: Luau compares only values that share it, so `x < 1` errors and blame learns.
	})
end

-- A fresh proxy for `node`, recording into `state`. Until a field is read, an error blames the
-- value itself (`amount >= 1` with `amount` a proxy).
function trace.proxy(node: Node, state: State): any
	state.last = node
	return instance(node, state)
end

-- Learns from the error a call raised: the last value it read was the wrong kind.
function trace.blame(state: State, message: string)
	local last = state.last
	if not last or last.kind ~= nil or next(last.fields) ~= nil then
		return
	end
	for _, rule in BLAME do
		if string.find(message, rule.pattern, 1, true) then
			learn(state, last, rule.kind)
			return
		end
	end
end

-- The argument `node` describes, as a value the literal writer writes: a record of its fields, an
-- array of its first element, its kind's example, or `true` for a value only ever tested.
function trace.value(node: Node, depth: number?): any
	local level = depth or 0
	if node.kind == "number" then
		return 1
	elseif node.kind == "string" then
		return "text"
	elseif node.kind == "function" then
		return literal.raw("function() end")
	elseif level > 6 then
		return {}
	end
	if next(node.fields) == nil and not node.array then
		return true
	end
	local out: { [any]: any } = {}
	for key, child in node.fields do
		if type(key) == "string" or type(key) == "number" then
			out[key] = trace.value(child, level + 1)
		end
	end
	if node.array and out[1] == nil then
		out[1] = true
	end
	return out
end

return trace
