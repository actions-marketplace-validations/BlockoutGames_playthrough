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

	test("a node's properties take Rojo's explicit forms and its implicit ones", function()
		local function built(className: string, properties: { [string]: any }): any
			return instances.new({
				name = "Game",
				className = "DataModel",
				children = { { name = "It", className = className, properties = properties } },
			}).game.It
		end
		-- a rotation's rows, as rbx-dom keeps them: a quarter turn about Y
		local turned = CFrame.new(1, 2, 3, 0, 0, 1, 0, 1, 0, -1, 0, 0)
		local part = built("Part", {
			CFrame = { CFrame = { position = { 1, 2, 3 }, orientation = { { 0, 0, 1 }, { 0, 1, 0 }, { -1, 0, 0 } } } },
			Size = { Vector3 = { 4, 5, 6 } },
			Color = { Color3 = { 1, 0.5, 0 } },
			Material = { Enum = 288 },
			Anchored = { Bool = true },
			Transparency = { Float32 = 0.25 },
			Tags = { Tags = { "Lit" } },
		})
		expect({ part.CFrame, part.Size, part.Color, part.Material, part.Anchored, part.Transparency }).toEqual({
			turned,
			Vector3.new(4, 5, 6),
			Color3.new(1, 0.5, 0),
			Enum.Material.Neon,
			true,
			0.25,
		} :: { any })
		expect(part:HasTag("Lit")).toBe(true)
		expect(built("Part", { CFrame = { 1, 2, 3, 0, 0, 1, 0, 1, 0, -1, 0, 0 } }).CFrame).toBe(turned)
		expect(built("Part", { BrickColor = { BrickColor = 194 } }).BrickColor).toBe(BrickColor.new(194))
		-- Position is the CFrame's on Roblox: it moves the part and keeps no copy of its own
		expect(built("Part", { Position = { 0, 7, -24 } }).CFrame).toBe(CFrame.new(0, 7, -24))
		expect(built("Part", { Position = { Vector3 = { 0, 7, -24 } } }).CFrame).toBe(CFrame.new(0, 7, -24))

		local frame = built(
			"Frame",
			{ Size = { UDim2 = { { 0.5, 10 }, { 1, -20 } } }, BackgroundColor3 = { Color3uint8 = { 255, 0, 51 } } }
		)
		expect({ frame.Size, frame.BackgroundColor3 }).toEqual({
			UDim2.new(0.5, 10, 1, -20),
			Color3.fromRGB(255, 0, 51),
		} :: { any })
		expect(built("UICorner", { CornerRadius = { UDim = { 0, 8 } } }).CornerRadius).toBe(UDim.new(0, 8))
		expect(built("ParticleEmitter", { Lifetime = { NumberRange = { 1, 2 } } }).Lifetime).toBe(NumberRange.new(1, 2))
		local image = built("ImageLabel", {
			SliceCenter = { Rect = { { 1, 2 }, { 3, 4 } } },
			Image = { ContentId = "rbxassetid://1" },
			ImageRectOffset = { Vector2 = { 5, 6 } },
			ImageContent = { Content = { Uri = "rbxassetid://2" } },
		})
		expect({ image.SliceCenter, image.Image, image.ImageRectOffset, image.ImageContent }).toEqual({
			Rect.new(1, 2, 3, 4),
			"rbxassetid://1",
			Vector2.new(5, 6),
			Content.fromUri("rbxassetid://2"),
		} :: { any })
		expect(built("ImageLabel", { ImageContent = { Content = "None" } }).ImageContent).toBe(Content.none)
		expect(built("ImageLabel", { ImageContent = "rbxassetid://3" }).ImageContent).toBe(
			Content.fromUri("rbxassetid://3")
		)
		local bold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic)
		local label = built("TextLabel", {
			FontFace = {
				Font = { family = "rbxasset://fonts/families/GothamSSm.json", weight = "Bold", style = "Italic" },
			},
			Text = { String = "Hi" },
			LayoutOrder = { Int32 = 2 },
		})
		expect({ label.FontFace, label.Text, label.LayoutOrder }).toEqual({ bold, "Hi", 2 } :: { any })
		expect(built("TextLabel", { FontFace = { family = "rbxasset://fonts/families/GothamSSm.json" } }).FontFace).toBe(
			Font.new("rbxasset://fonts/families/GothamSSm.json")
		)
		expect(built("NumberValue", { Value = { Float64 = 0.1 } }).Value).toBe(0.1)
		expect(built("IntValue", { Value = { Int64 = 7 } }).Value).toBe(7)
		expect(built("StringValue", { Value = { ContentId = "x" } }).Value).toBe("x")
		expect(function()
			built("Part", { Material = { Enum = 99999 } })
		end).toThrow("the project file sets It.Material to a value it cannot take")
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
