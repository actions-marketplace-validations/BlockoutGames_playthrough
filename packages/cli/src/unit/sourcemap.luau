--!strict
-- The project's instance tree for unit specs: its builder's sourcemap, built by Backstage
-- (packages/backstage, `backstage.instances`), with the Workspace.SignalBehavior the project file sets.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local backstage = require("../../../backstage/src")
local place = require("../studio/place")

local sourcemap = {}

export type Tree = backstage.Tree
export type Node = backstage.Node

-- The project's tree (each instance with the $properties the project file gives it), for specs written for Roblox (require(script.Parent.Module)), or why there
-- is none: a project with no builder installed still runs its path-based specs.
function sourcemap.tree(project: string, builder: string, lenient: boolean?): (Tree?, string?)
	if not fs.isFile(project) then
		return nil, `there is no project file at {project}`
	end
	local made, map = pcall(place.sourcemap, project, builder)
	if not made then
		return nil, tostring(map)
	end
	local ok, config = pcall(serde.decode, "json" :: "json", fs.readFile(project))
	local workspace = if ok
			and type(config) == "table"
			and type(config.tree) == "table"
		then config.tree.Workspace
		else nil
	local properties = if type(workspace) == "table" then workspace["$properties"] else nil
	local behavior = if type(properties) == "table" then properties.SignalBehavior else nil
	-- Each node's $properties onto the instance of the same name in the sourcemap.
	local function attach(entry: any, node: Node)
		if type(entry["$properties"]) == "table" then
			node.properties = entry["$properties"]
		end
		for name, child in entry do
			if type(child) == "table" and string.sub(name, 1, 1) ~= "$" then
				for _, found in (node.children or {}) :: { Node } do
					if found.name == name then
						attach(child, found)
					end
				end
			end
		end
	end
	if ok and type(config) == "table" and type(config.tree) == "table" then
		attach(config.tree, map)
	end
	return backstage.instances.new(map, lenient, if type(behavior) == "string" then behavior else nil), nil
end

return sourcemap
