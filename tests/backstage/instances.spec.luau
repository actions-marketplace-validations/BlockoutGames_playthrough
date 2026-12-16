--!strict
-- A project's instance tree (packages/backstage/src/instances.luau): Lune's WaitForChild, and
-- the project file's properties.
local Playthrough = require("../../packages/runtime/src")
local instances = require("../../packages/backstage/src/instances")
local test, expect = Playthrough.test, Playthrough.expect

local EMPTY = { name = "Game", className = "DataModel", children = {} }

return Playthrough.spec(function()
	test("WaitForChild finds a child, makes an empty one in a lenient tree, and errors in a strict one", function()
		local lenient = instances.new(EMPTY, true).game:GetService("Workspace")
		local built = instances.waitForChild(lenient, "Built")
		expect(built.Parent).toBe(lenient)
		expect(instances.waitForChild(lenient, "Built")).toBe(built)
		expect(instances.waitForChild(built, "Deeper").Parent).toBe(built)
		local strict = instances.new(EMPTY).game:GetService("Workspace")
		expect(function()
			instances.waitForChild(strict, "Built")
		end).toThrow("WaitForChild: Built is not a child of Workspace")
		expect(function()
			strict:WaitForChild("Built") -- the method Lune's instances get
		end).toThrow("is not a child")
	end)

	test("a node's properties are set on its instance, and one it cannot take errors", function()
		local root = {
			name = "Game",
			className = "DataModel",
			children = { { name = "Lighting", className = "Lighting", properties = { Brightness = "bright" } } },
		}
		expect(function()
			instances.new(root)
		end).toThrow("the project file sets Lighting.Brightness to a value it cannot take: bright")
	end)

	test("a copy of a script folder runs the same files, as a cloned script keeps its Source", function()
		local tree = instances.new({
			name = "Game",
			className = "DataModel",
			children = {
				{
					name = "StarterPlayer",
					className = "StarterPlayer",
					children = {
						{
							name = "StarterPlayerScripts",
							className = "StarterPlayerScripts",
							children = {
								{
									name = "Client",
									className = "Folder",
									children = {
										{
											name = "State",
											className = "ModuleScript",
											filePaths = { "src/client/State.luau" },
										},
									},
								},
							},
						},
					},
				},
			},
		})
		local client = tree.game:GetService("StarterPlayer").StarterPlayerScripts.Client
		local copy = client:Clone()
		tree.copied(client, copy)
		expect(tree.fileOf(copy.State)).toBe("src/client/State.luau")
		expect(tree.scriptOf("src/client/State.luau")).toBe(client.State) -- the file's own instance stays the original
	end)

	test("a node's Tags and Attributes become its tags and attributes, as Rojo builds them", function()
		local tree = instances.new({
			name = "Game",
			className = "DataModel",
			children = {
				{
					name = "Workspace",
					className = "Workspace",
					children = {
						{
							name = "Board",
							className = "Part",
							properties = { Tags = { "Leaderboard", "Lit" }, Attributes = { Rank = 3 } },
						},
					},
				},
			},
		})
		local board = tree.game:GetService("Workspace").Board
		expect(board:GetTags()).toEqual({ "Leaderboard", "Lit" })
		expect(board:GetAttribute("Rank")).toBe(3)
	end)
end)
