--!strict
-- Reads the GUI an element is in into Picker's plain tree and asks Picker for its locators. The
-- tree is the whole PlayerGui (or StarterGui, in edit mode), which is what a locator searches,
-- so a candidate is checked against everything that could also match it.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Picker = require("../Model/Picker")

local Pick = {}

local function ownText(instance: Instance): string?
	if instance:IsA("TextBox") then
		return instance.Text
	elseif instance:IsA("TextLabel") or instance:IsA("TextButton") then
		return instance.ContentText
	end
	return nil
end

local function describe(instance: Instance, nodes: { [Instance]: Picker.Node }): Picker.Node
	local children = {}
	for _, child in instance:GetChildren() do
		table.insert(children, describe(child, nodes))
	end
	local testId = instance:GetAttribute("TestId")
	local node: Picker.Node = {
		className = instance.ClassName,
		name = instance.Name,
		text = ownText(instance),
		testId = if type(testId) == "string" then testId else nil,
		visible = if instance:IsA("GuiObject") then instance.Visible else nil,
		children = children,
	}
	nodes[instance] = node
	return node
end

local function rootOf(instance: Instance): Instance?
	local node = instance.Parent
	while node do
		if node:IsA("PlayerGui") or node:IsA("StarterGui") then
			return node
		end
		node = node.Parent
	end
	return nil
end

-- The locators for `target`, a GuiObject, best first, and the text toHaveText would compare; or why not.
function Pick.read(target: Instance): ({ Picker.Candidate }, string, string?)
	local root = rootOf(target)
	if not root then
		return {},
			"",
			"Locators search the player's PlayerGui: pick an element under StarterGui, or under PlayerGui while playing."
	end
	local nodes = {}
	local tree = describe(root, nodes)
	local node = nodes[target]
	local found = Picker.candidates(tree, node)
	return found, Picker.textOf(node), if #found == 0 then "No locator finds it alone." else nil
end

-- The topmost GUI element under the mouse in the local player's PlayerGui (play mode only).
function Pick.underMouse(): GuiObject?
	local player = Players.LocalPlayer
	local gui = player and player:FindFirstChildOfClass("PlayerGui")
	if not gui then
		return nil
	end
	-- GetMouseLocation counts the top bar; GUI positions start below it.
	local point = UserInputService:GetMouseLocation() - GuiService:GetGuiInset()
	return gui:GetGuiObjectsAtPosition(point.X, point.Y)[1]
end

return Pick
