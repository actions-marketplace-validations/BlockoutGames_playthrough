--!strict
-- A module for the test generator's specs: an object that holds itself, and one that cannot be made.
local Node = {}
Node.__index = Node

export type Node = typeof(setmetatable({} :: { name: string, root: any }, Node))

function Node.new(name: string): Node
	local node = setmetatable({ name = name, root = nil :: any }, Node)
	node.root = node
	return node
end

function Node.rename(self: Node, name: string)
	self.name = name .. "!"
end

function Node.label(self: Node): string
	return self.name
end

function Node.broken(): never
	error("cannot build")
end

function Node.wait(): number
	task.wait(3)
	return 1
end

return Node
