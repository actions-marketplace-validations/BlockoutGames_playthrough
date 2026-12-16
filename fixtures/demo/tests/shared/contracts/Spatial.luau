--!strict
-- The spatial contract: what Workspace's queries over parts answer, which a unit-spec stage
-- promises too (packages/backstage/src/builtins/WorldRoot.luau). Written against an engine
-- adapter, so the same checks run on a stage (tests/backstage/contracts.spec.luau) and on the real
-- engine in Studio (tests/integration/contracts). The scene is anchored parts far from the place's
-- own, each check filtered to its folder.

export type Engine = { game: any, Instance: any, Enum: any, advance: (seconds: number) -> () }

local SETTLE = 1 / 30
local AT = Vector3.new(0, 500, 5000)

return function(test: any, expect: any, engine: () -> Engine)
	-- A floor, a block on it and a ball beside it, in a folder of the check's own.
	local function scene(): (Engine, any, { [string]: any })
		local e = engine()
		local folder = e.Instance.new("Folder")
		folder.Name = "Contract"
		folder.Parent = e.game:GetService("Workspace")
		local function part(name: string, at: Vector3, size: Vector3): any
			local made = e.Instance.new("Part")
			made.Name = name
			made.Anchored = true
			made.Size = size
			made.CFrame = CFrame.new(AT + at)
			made.Parent = folder
			return made
		end
		local parts = {
			floor = part("Floor", Vector3.new(0, -0.5, 0), Vector3.new(20, 1, 20)),
			block = part("Block", Vector3.new(0, 1, 0), Vector3.new(2, 2, 2)),
			ball = part("Ball", Vector3.new(6, 2, 0), Vector3.new(4, 4, 4)),
		}
		parts.floor.Material = e.Enum.Material.Slate
		parts.ball.Shape = e.Enum.PartType.Ball
		e.advance(SETTLE)
		return e, folder, parts
	end
	local function only(folder: any, params: any): any
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { folder }
		return params
	end
	local function near(a: Vector3, b: Vector3)
		expect((a - b).Magnitude).toBeLessThan(1e-3)
	end

	test("Workspace:Raycast hits the first face, with its point, normal, distance and material", function()
		local e, folder, parts = scene()
		local workspace = e.game:GetService("Workspace")
		local params = only(folder, RaycastParams.new())
		local hit = workspace:Raycast(AT + Vector3.new(4, 10, 3), Vector3.new(0, -20, 0), params)
		expect(hit.Instance).toBe(parts.floor)
		near(hit.Position, AT + Vector3.new(4, 0, 3))
		near(hit.Normal, Vector3.yAxis)
		expect(hit.Distance).toBeCloseTo(10, 3)
		expect(hit.Material).toBe(e.Enum.Material.Slate)
		local side = workspace:Raycast(AT + Vector3.new(-10, 1, 0), Vector3.new(20, 0, 0), params)
		expect(side.Instance).toBe(parts.block)
		near(side.Normal, -Vector3.xAxis)
		local round = workspace:Raycast(AT + Vector3.new(6, 10, 0), Vector3.new(0, -20, 0), params)
		expect(round.Instance).toBe(parts.ball)
		near(round.Position, AT + Vector3.new(6, 4, 0))
		-- Starting inside a part, a ray does not hit it; excluded, a part is not hit.
		expect(workspace:Raycast(AT + Vector3.new(0, 1, 0), Vector3.new(0, 0, 20), params)).toBeNil()
		local exclude = RaycastParams.new()
		exclude.FilterDescendantsInstances = { parts.block }
		local through = workspace:Raycast(AT + Vector3.new(0, 10, 0), Vector3.new(0, -20, 0), exclude)
		expect(through.Instance).toBe(parts.floor)
		folder:Destroy()
	end)

	test("Workspace:Blockcast and Spherecast stop where they first touch", function()
		local e, folder, parts = scene()
		local workspace = e.game:GetService("Workspace")
		local params = only(folder, RaycastParams.new())
		local block = workspace:Blockcast(
			CFrame.new(AT + Vector3.new(0, 10, 0)),
			Vector3.new(1, 1, 1),
			Vector3.new(0, -20, 0),
			params
		)
		expect(block.Instance).toBe(parts.block)
		expect(block.Distance).toBeCloseTo(7.5, 2)
		near(block.Normal, Vector3.yAxis)
		local sphere = workspace:Spherecast(AT + Vector3.new(6, 10, 0), 1, Vector3.new(0, -20, 0), params)
		expect(sphere.Instance).toBe(parts.ball)
		expect(sphere.Distance).toBeCloseTo(5, 2)
		folder:Destroy()
	end)

	test("Workspace:Raycast meets a wedge, a corner wedge and a cylinder on their own shapes", function()
		local e = engine()
		local workspace = e.game:GetService("Workspace")
		local folder = e.Instance.new("Folder")
		folder.Name = "Contract"
		folder.Parent = workspace
		local function solid(class: string, at: Vector3, size: Vector3, shape: any?): any
			local made = e.Instance.new(class)
			made.Anchored = true
			made.Size = size
			made.CFrame = CFrame.new(AT + at)
			if shape then
				made.Shape = shape
			end
			made.Parent = folder
			return made
		end
		-- A wedge rises to its back (+Z); a corner wedge to its corner at +X, +Y, -Z; a cylinder lies
		-- along X.
		local wedge = solid("WedgePart", Vector3.new(0, 0, 0), Vector3.new(4, 4, 4))
		local corner = solid("CornerWedgePart", Vector3.new(10, 0, 0), Vector3.new(4, 4, 4))
		local cylinder = solid("Part", Vector3.new(20, 0, 0), Vector3.new(4, 2, 2), e.Enum.PartType.Cylinder)
		local turned = solid("Part", Vector3.new(30, 0, 0), Vector3.new(4, 4, 4), e.Enum.PartType.Wedge)
		e.advance(SETTLE)
		local params = only(folder, RaycastParams.new())
		local down = Vector3.new(0, -20, 0)
		local onWedge = workspace:Raycast(AT + Vector3.new(0, 10, 1), down, params)
		expect(onWedge.Instance).toBe(wedge)
		near(onWedge.Position, AT + Vector3.new(0, 1, 1))
		near(onWedge.Normal, Vector3.new(0, 1, -1).Unit)
		local onCorner = workspace:Raycast(AT + Vector3.new(11, 10, -0.5), down, params)
		expect(onCorner.Instance).toBe(corner)
		near(onCorner.Position, AT + Vector3.new(11, 0.5, -0.5))
		near(onCorner.Normal, Vector3.new(0, 1, 1).Unit)
		local onCylinder = workspace:Raycast(AT + Vector3.new(20, 10, 0.6), down, params)
		expect(onCylinder.Instance).toBe(cylinder)
		near(onCylinder.Position, AT + Vector3.new(20, 0.8, 0.6))
		near(onCylinder.Normal, Vector3.new(0, 0.8, 0.6))
		expect(workspace:Raycast(AT + Vector3.new(20, 10, 0.98), Vector3.new(0, -9.5, 0), params)).toBeNil()
		local onShape = workspace:Raycast(AT + Vector3.new(30, 10, -1), down, params)
		expect(onShape.Instance).toBe(turned)
		near(onShape.Position, AT + Vector3.new(30, -1, -1))
		folder:Destroy()
	end)

	test("Terrain keeps 4-stud voxels, and a ray hits its water unless IgnoreWater", function()
		local e = engine()
		local workspace = e.game:GetService("Workspace")
		local terrain = workspace.Terrain
		local Water, Air = e.Enum.Material.Water, e.Enum.Material.Air
		-- 16 x 12 x 16 studs of water on the grid, its top at AT.
		terrain:FillBlock(CFrame.new(AT + Vector3.new(0, -6, 0)), Vector3.new(16, 12, 16), Water)
		local region = Region3.new(AT + Vector3.new(-8, -12, -8), AT + Vector3.new(8, 4, 8))
		local materials, occupancies = terrain:ReadVoxels(region, 4)
		expect(materials.Size).toEqual(Vector3.new(4, 4, 4))
		expect(materials[2][3][2]).toBe(Water)
		expect(occupancies[2][3][2]).toBeCloseTo(1, 3)
		expect(materials[2][4][2]).toBe(Air)
		expect(occupancies[2][4][2]).toBe(0)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { terrain }
		-- A cast sees the edit only once physics has stepped.
		expect(workspace:Raycast(AT + Vector3.new(2, 10, 2), Vector3.new(0, -20, 0), params)).toBeNil()
		e.advance(SETTLE)
		local hit = workspace:Raycast(AT + Vector3.new(2, 10, 2), Vector3.new(0, -20, 0), params)
		expect(hit.Instance).toBe(terrain)
		expect(hit.Material).toBe(Water)
		expect(math.abs(hit.Position.Y - AT.Y)).toBeLessThan(0.5)
		params.IgnoreWater = true
		expect(workspace:Raycast(AT + Vector3.new(2, 10, 2), Vector3.new(0, -20, 0), params)).toBeNil()
		terrain:FillBlock(CFrame.new(AT + Vector3.new(0, -6, 0)), Vector3.new(16, 12, 16), Air)
		local _, cleared = terrain:ReadVoxels(region, 4)
		expect(cleared[2][3][2]).toBe(0)
	end)

	test("GetPivot and PivotTo: a part by its PivotOffset, a model by its PrimaryPart or its bounds", function()
		local e = engine()
		local model = e.Instance.new("Model")
		local function block(at: Vector3): any
			local made = e.Instance.new("Part")
			made.Anchored = true
			made.Size = Vector3.new(2, 2, 2)
			made.CFrame = CFrame.new(AT + at)
			made.Parent = model
			return made
		end
		local a, b = block(Vector3.new(0, 1, 0)), block(Vector3.new(4, 1, 0))
		model.Parent = e.game:GetService("Workspace")
		near(model:GetPivot().Position, AT + Vector3.new(2, 1, 0))
		model:PivotTo(CFrame.new(AT + Vector3.new(2, 11, 0)))
		near(a.Position, AT + Vector3.new(0, 11, 0))
		near(b.Position, AT + Vector3.new(4, 11, 0))
		a.PivotOffset = CFrame.new(0, -1, 0)
		near(a:GetPivot().Position, AT + Vector3.new(0, 10, 0))
		model.PrimaryPart = a
		near(model:GetPivot().Position, AT + Vector3.new(0, 10, 0))
		model:PivotTo(CFrame.new(AT) * CFrame.Angles(0, math.rad(90), 0))
		near(a.Position, AT + Vector3.new(0, 1, 0))
		near(b.Position, AT + Vector3.new(0, 1, -4))
		model:Destroy()
	end)

	test("Workspace's overlap queries find parts by bounds and by shape", function()
		local e, folder, parts = scene()
		local workspace = e.game:GetService("Workspace")
		local params = only(folder, OverlapParams.new())
		local inBox =
			workspace:GetPartBoundsInBox(CFrame.new(AT + Vector3.new(0, 1.5, 0)), Vector3.new(1, 0.8, 1), params)
		expect(inBox).toEqual({ parts.block })
		local inRadius = workspace:GetPartBoundsInRadius(AT + Vector3.new(3, 3, 0), 1.2, params)
		expect(inRadius).toEqual({ parts.ball })
		local probe = e.Instance.new("Part")
		probe.Anchored = true
		probe.Size = Vector3.new(0.4, 0.4, 0.4)
		-- Inside the ball's bounding box, outside the ball; outside the folder the queries see.
		probe.CFrame = CFrame.new(AT + Vector3.new(4.25, 3.75, 0))
		probe.Parent = workspace
		e.advance(SETTLE)
		expect(workspace:GetPartsInPart(probe, params)).toEqual({})
		probe.CFrame = CFrame.new(AT + Vector3.new(6, 2, 0))
		e.advance(SETTLE)
		expect(workspace:GetPartsInPart(probe, params)).toEqual({ parts.ball })
		probe:Destroy()
		folder:Destroy()
	end)
end
