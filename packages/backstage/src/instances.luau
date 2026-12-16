--!strict
-- Roblox's instance tree as code in Lune sees it: a project's instances from its Rojo (or
-- Argon) sourcemap, built as Lune's own Roblox instances (@lune/roblox). `script`, `game` and
-- `workspace` have Roblox's members (names, Parent, children, attributes, FindFirstChild,
-- GetChildren, GetDescendants, IsA, Clone, Destroy), and `Instance.new` trees can be parented
-- into them. `require` of a module instance loads the file it was built from.
--
-- Lune's instances hold properties, not the engine behind them: no signals (Changed, ChildAdded,
-- GetPropertyChangedSignal), no physics, and a part's Position and CFrame are not linked.

local roblox = require("@lune/roblox")
local reflection = require("./reflection")

local instances = {}

-- `properties`: the project file's $properties for the instance, as its JSON gives them.
export type Node = {
	name: string,
	className: string,
	filePaths: { string }?,
	children: { Node }?,
	properties: { [string]: any }?,
}

export type Tree = {
	game: any,
	scriptOf: (file: string) -> any?, -- the instance a file became, or nil when it is not in the tree
	fileOf: (instance: any) -> string?, -- the module file behind an instance, or nil
	copied: (original: any, copy: any) -> (), -- a Clone of `original` runs the same files, as a cloned script keeps its Source
	nameOf: (instance: any) -> string?, -- the instance's name, or nil for anything else
	root: Node, -- the sourcemap it was built from, for stages that build their own
	signalBehavior: string?, -- the project's Workspace.SignalBehavior, when it sets one
	-- A ModuleScript the code made at run time: its full name and Source, or nil (stages only).
	sourceOf: ((instance: any) -> (string?, string?))?,
}

-- Set on a game whose WaitForChild gives an empty child for one that is missing (for listing
-- tests, which must not depend on what the game builds as it runs).
local LENIENT = "PlaythroughLenient"

-- Lune's instances have no WaitForChild. Nothing appears later in Lune: a child that is not there
-- now never will be.
function instances.waitForChild(self: any, name: string): any
	local child = self:FindFirstChild(name)
	if child then
		return child
	end
	if (self:FindFirstAncestorWhichIsA("DataModel") or self):GetAttribute(LENIENT) then
		local made = roblox.Instance.new("Folder")
		made.Name = name
		made.Parent = self
		return made
	end
	error(`WaitForChild: {name} is not a child of {self:GetFullName()}`, 2)
end
-- Registered once per process: a spec may load this module again, and the first copy's stays.
pcall(roblox.implementMethod, "Instance", "WaitForChild", instances.waitForChild)

-- Forward slashes, no doubled or trailing ones: a sourcemap's paths and a caller's agree.
local function normalize(path: string): string
	local forward = string.gsub(path, "\\", "/")
	local collapsed = string.gsub(forward, "//+", "/")
	return (string.gsub(collapsed, "(.)/$", "%1"))
end

local function sourceFile(node: Node): string?
	for _, file in (node.filePaths or {}) :: { string } do
		if string.match(file, "%.luau?$") then
			return normalize(file)
		end
	end
	return nil
end

-- An instance of the node's class: the service, under the game; a Folder for a class Lune
-- cannot make.
local function make(node: Node, parent: any): any
	if parent.ClassName == "DataModel" then
		local found, service = pcall(parent.GetService, parent, node.className)
		if found then
			return service
		end
	end
	local made, instance = pcall(roblox.Instance.new, node.className)
	return if made then instance else roblox.Instance.new("Folder")
end

-- `value` as the project file writes it, in the form property `name` of `instance` takes: an Enum
-- item by name, a Vector3, Vector2 or Color3 from an array, or the value itself.
-- shortcut: Rojo's explicit forms ({ "Vector3": [...] }) and other array types are left out; add them when a project sets one.
local function projectValue(instance: any, name: string, value: any): any
	local datatype = reflection.datatype(instance.ClassName, name) or ""
	local enum = string.match(datatype, "^Enum%.(.+)$")
	if enum and type(value) == "string" then
		return (roblox :: any).Enum[enum][value]
	elseif type(value) == "table" and (datatype == "Vector3" or datatype == "Vector2" or datatype == "Color3") then
		return (roblox :: any)[datatype].new(table.unpack(value))
	end
	return value
end

function instances.new(root: Node, lenient: boolean?, signalBehavior: string?): Tree
	local game = roblox.Instance.new("DataModel")
	game.Name = root.name
	local byFile: { [string]: any } = {}
	local fileOf: { [any]: string } = {}
	game:SetAttribute(LENIENT, lenient == true)

	local function assign(instance: any, node: Node)
		for name, value in (node.properties or {}) :: { [string]: any } do
			local ok = pcall(function()
				-- Rojo's two that are no property: Tags (CollectionService's) and Attributes.
				if name == "Tags" then
					for _, tag in value do
						instance:AddTag(tag)
					end
				elseif name == "Attributes" then
					for key, attribute in value do
						instance:SetAttribute(key, attribute)
					end
				else
					instance[name] = projectValue(instance, name, value)
				end
			end)
			if not ok then
				error(`the project file sets {node.name}.{name} to a value it cannot take: {tostring(value)}`, 0)
			end
		end
	end
	assign(game, root)

	local function build(node: Node, parent: any)
		local instance = make(node, parent)
		instance.Name = node.name
		instance.Parent = parent
		assign(instance, node)
		local file = sourceFile(node)
		if file then
			byFile[file] = instance
			fileOf[instance] = file
		end
		for _, child in (node.children or {}) :: { Node } do
			build(child, instance)
		end
	end
	for _, child in (root.children or {}) :: { Node } do
		build(child, game)
	end

	return {
		game = game,
		scriptOf = function(file: string): any?
			return byFile[normalize(file)]
		end,
		fileOf = function(instance: any): string?
			return fileOf[instance]
		end,
		copied = function(original: any, copy: any)
			fileOf[copy] = fileOf[original]
			local from, to = original:GetDescendants(), copy:GetDescendants()
			for index, item in from do
				fileOf[to[index]] = fileOf[item]
			end
		end,
		nameOf = function(instance: any): string?
			return if typeof(instance) == "Instance" then instance.Name else nil
		end,
		root = root,
		signalBehavior = signalBehavior,
	}
end

return instances
