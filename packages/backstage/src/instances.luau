--!strict
-- Roblox's instance tree as code in Lune sees it: a project's instances from its Rojo (or
-- Argon) sourcemap, built as Lune's own Roblox instances (@lune/roblox). `script`, `game` and
-- `workspace` have Roblox's members (names, Parent, children, attributes, FindFirstChild,
-- GetChildren, GetDescendants, IsA, Clone, Destroy), and `Instance.new` trees can be parented
-- into them. `require` of a module instance loads the file it was built from.
--
-- Lune's instances hold properties, not the engine behind them: no signals (Changed, ChildAdded,
-- GetPropertyChangedSignal) and no physics. A part's Position is its CFrame's: the project
-- file's Position moves the CFrame, as on Roblox (a stage's proxies keep the two in step).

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

-- Rojo's explicit forms ({ "<Type>": value }, rbx-dom's serde), by type: each made into the value.
local R: any = roblox
local function rect(of: any, min: { any }, max: { any }): any
	return of.new(min[1], min[2], max[1], max[2])
end
local EXPLICIT: { [string]: (any) -> any } = {
	String = function(value: any): any
		return value
	end,
	Vector3 = function(value: any): any
		return R.Vector3.new(table.unpack(value))
	end,
	Vector2 = function(value: any): any
		return R.Vector2.new(table.unpack(value))
	end,
	Color3 = function(value: any): any
		return R.Color3.new(table.unpack(value))
	end,
	Color3uint8 = function(value: any): any
		return R.Color3.fromRGB(table.unpack(value))
	end,
	UDim = function(value: any): any
		return R.UDim.new(table.unpack(value))
	end,
	UDim2 = function(value: any): any
		return rect(R.UDim2, value[1], value[2])
	end,
	NumberRange = function(value: any): any
		return R.NumberRange.new(table.unpack(value))
	end,
	Rect = function(value: any): any
		return rect(R.Rect, value[1], value[2])
	end,
	-- orientation: the rotation's rows, R00 R01 R02 first, as rbx-dom's Matrix3 keeps them
	CFrame = function(value: any): any
		local at, rows = value.position, value.orientation
		return R.CFrame.new(
			at[1],
			at[2],
			at[3],
			rows[1][1],
			rows[1][2],
			rows[1][3],
			rows[2][1],
			rows[2][2],
			rows[2][3],
			rows[3][1],
			rows[3][2],
			rows[3][3]
		)
	end,
	BrickColor = function(value: any): any
		return R.BrickColor.new(value)
	end,
	Font = function(value: any): any
		return R.Font.new(
			value.family,
			R.Enum.FontWeight[value.weight or "Regular"],
			R.Enum.FontStyle[value.style or "Normal"]
		)
	end,
	Content = function(value: any): any
		return if type(value) == "table" then R.Content.fromUri(value.Uri) else R.Content.none
	end,
}
for _, same in { "ContentId", "Bool", "Float32", "Float64", "Int32", "Int64" } do
	EXPLICIT[same] = EXPLICIT.String
end

-- `value` as the project file writes it, in the form property `name` of `instance` takes, as Rojo
-- reads it: an explicit form ({ "Vector3": [1, 2, 3] }, { "Enum": 3 }), or an implicit one (an
-- Enum item by name, a Vector3, Vector2 or Color3 from an array, a CFrame from 12 numbers, a Font
-- from its fields, a Content from its URI), or the value itself.
local function projectValue(instance: any, name: string, value: any): any
	local datatype = reflection.datatype(instance.ClassName, name) or ""
	local enum = string.match(datatype, "^Enum%.(.+)$")
	if type(value) == "table" then
		local kind, inner = next(value)
		if type(kind) == "string" and next(value, kind) == nil and (EXPLICIT[kind] or kind == "Enum") then
			if kind ~= "Enum" then
				return EXPLICIT[kind](inner)
			end
			for _, item in R.Enum[enum]:GetEnumItems() do
				if item.Value == inner then
					return item
				end
			end
		end
	end
	if enum and type(value) == "string" then
		return R.Enum[enum][value]
	elseif type(value) == "table" and (datatype == "Vector3" or datatype == "Vector2" or datatype == "Color3") then
		return R[datatype].new(table.unpack(value))
	elseif type(value) == "table" and datatype == "CFrame" then
		return R.CFrame.new(table.unpack(value))
	elseif type(value) == "table" and datatype == "Font" then
		return EXPLICIT.Font(value)
	elseif type(value) == "string" and datatype == "Content" then
		return R.Content.fromUri(value)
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
					for _, tag in value.Tags or value do -- implicit, or explicit ({ "Tags": [...] })
						instance:AddTag(tag)
					end
				elseif name == "Attributes" then
					for key, attribute in value do
						instance:SetAttribute(key, attribute)
					end
				elseif name == "Position" and instance:IsA("BasePart") then
					-- Lune keeps Position apart from CFrame; Roblox's is the CFrame's, rotation kept.
					instance.CFrame = R.CFrame.new(projectValue(instance, name, value)) * instance.CFrame.Rotation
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
