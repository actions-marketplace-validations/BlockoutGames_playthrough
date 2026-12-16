--!strict
-- The stage's spatial queries (packages/backstage/src/builtins/WorldRoot.luau) where they go beyond
-- the contract Studio also runs: each shape against each, the filters, and collision groups.
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../packages/runtime/src")
local Stage = require("../../packages/cli/src/unit/stage")
local WorldRoot = require("../../packages/backstage/src/builtins/WorldRoot")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

return Playthrough.spec(function()
	local function world(): (any, any)
		local stage = Stage.new({ runtime = "packages/runtime/src" }, nil, Mock)
		return stage, stage.game:GetService("Workspace")
	end
	local function part(stage: any, at: Vector3, size: Vector3, fields: { [string]: any }?): any
		local made = stage.Instance.new("Part")
		made.Anchored = true
		made.Size = size
		made.CFrame = CFrame.new(at)
		for key, value in (fields or {}) :: { [string]: any } do
			made[key] = value
		end
		made.Parent = stage.game:GetService("Workspace")
		return made
	end
	local function near(a: Vector3, b: Vector3)
		expect((a - b).Magnitude).toBeLessThan(1e-3)
	end

	describe("casts", function()
		test("a ray hits the nearest face it enters, with its point, normal, distance and material", function()
			local stage, workspace = world()
			local floor =
				part(stage, Vector3.new(0, -0.5, 0), Vector3.new(20, 1, 20), { Material = Enum.Material.Grass })
			part(stage, Vector3.new(0, -5, 0), Vector3.new(20, 1, 20))
			local hit = workspace:Raycast(Vector3.new(1, 10, 2), Vector3.new(0, -20, 0))
			expect(typeof(hit)).toBe("RaycastResult")
			expect(hit.Instance).toBe(floor)
			near(hit.Position, Vector3.new(1, 0, 2))
			near(hit.Normal, Vector3.yAxis)
			expect(hit.Distance).toBeCloseTo(10)
			expect(hit.Material).toBe(Enum.Material.Grass)
			-- Too short, pointing away, or starting inside: no hit.
			expect(workspace:Raycast(Vector3.new(1, 10, 2), Vector3.new(0, -5, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(1, 10, 2), Vector3.new(0, 5, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(0, -0.5, 0), Vector3.new(0, -3, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(30, 10, 0), Vector3.new(0, -20, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(-20, 1, 0), Vector3.new(10, 10, 0))).toBeNil()
		end)

		test("a ray meets a turned box on its face and a ball on its sphere", function()
			local stage, workspace = world()
			local wall = part(stage, Vector3.zero, Vector3.new(2, 10, 10))
			wall.CFrame = CFrame.Angles(0, math.rad(45), 0)
			local hit = workspace:Raycast(Vector3.new(-10, 0, 0), Vector3.new(20, 0, 0))
			expect(hit.Position.X).toBeCloseTo(-math.sqrt(2), 3)
			near(hit.Normal, Vector3.new(-1, 0, 1).Unit)
			wall:Destroy()
			local ball = part(stage, Vector3.new(0, 0, 0), Vector3.new(4, 4, 4), { Shape = Enum.PartType.Ball })
			local round = workspace:Raycast(Vector3.new(-10, 1, 0), Vector3.new(20, 0, 0))
			expect(round.Instance).toBe(ball)
			near(round.Position, Vector3.new(-math.sqrt(3), 1, 0))
			near(round.Normal, Vector3.new(-math.sqrt(3), 1, 0) / 2)
			expect(workspace:Raycast(Vector3.new(-10, 3, 0), Vector3.new(20, 0, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.zero, Vector3.new(20, 0, 0))).toBeNil()
		end)

		test("a block cast stops where it first touches, and skips a part it starts inside", function()
			local stage, workspace = world()
			local floor = part(stage, Vector3.new(0, -0.5, 0), Vector3.new(20, 1, 20))
			part(stage, Vector3.new(0, 10, 0), Vector3.new(6, 6, 6), { CanCollide = false }) -- around the cast
			local hit = workspace:Blockcast(CFrame.new(0, 10, 0), Vector3.new(2, 2, 2), Vector3.new(0, -20, 0))
			expect(hit.Instance).toBe(floor)
			expect(hit.Distance).toBeCloseTo(9)
			near(hit.Normal, Vector3.yAxis)
			near(hit.Position, Vector3.new(0, 0, 0))
			-- A turned box reaches lower: its corner touches first.
			local turned = workspace:Blockcast(
				CFrame.Angles(0, 0, math.rad(45)) + Vector3.new(0, 10, 0),
				Vector3.new(2, 2, 2),
				Vector3.new(0, -20, 0)
			)
			expect(turned.Distance).toBeCloseTo(10 - math.sqrt(2), 3)
		end)

		test("a block cast meets a ball, and a sphere cast meets a box and a ball", function()
			local stage, workspace = world()
			local ball = part(stage, Vector3.zero, Vector3.new(2, 2, 2), { Shape = Enum.PartType.Ball })
			local onBall = workspace:Blockcast(CFrame.new(0, 10, 0), Vector3.new(2, 2, 2), Vector3.new(0, -20, 0))
			expect(onBall.Instance).toBe(ball)
			expect(onBall.Distance).toBeCloseTo(8, 3)
			near(onBall.Normal, Vector3.yAxis)
			near(onBall.Position, Vector3.new(0, 1, 0))
			local sphere = workspace:Spherecast(Vector3.new(0, 10, 0), 1, Vector3.new(0, -20, 0))
			expect(sphere.Distance).toBeCloseTo(8)
			near(sphere.Position, Vector3.new(0, 1, 0))
			expect(workspace:Spherecast(Vector3.new(5, 10, 0), 1, Vector3.new(0, -20, 0))).toBeNil()
			expect(workspace:Spherecast(Vector3.new(0, 0.5, 0), 1, Vector3.new(0, -20, 0))).toBeNil()
			ball:Destroy()
			local box = part(stage, Vector3.new(0, -0.5, 0), Vector3.new(4, 1, 4))
			local onBox = workspace:Spherecast(Vector3.new(0, 10, 0), 1, Vector3.new(0, -20, 0))
			expect(onBox.Instance).toBe(box)
			expect(onBox.Distance).toBeCloseTo(9, 3)
			near(onBox.Normal, Vector3.yAxis)
			-- Past the edge, the ball meets the box's corner.
			local edge = workspace:Spherecast(Vector3.new(2.6, 10, 0), 1, Vector3.new(0, -20, 0))
			expect(edge.Distance).toBeCloseTo(10 - math.sqrt(1 - 0.6 ^ 2), 3)
			expect(workspace:Spherecast(Vector3.new(0, 0, 0), 1, Vector3.new(0, -20, 0))).toBeNil()
			expect(workspace:Spherecast(Vector3.new(0, 10, 0), 1, Vector3.new(0, -5, 0))).toBeNil()
			expect(workspace:Blockcast(CFrame.new(5, 10, 0), Vector3.new(2, 2, 2), Vector3.new(0, -20, 0))).toBeNil()
			box:Destroy()
			part(stage, Vector3.zero, Vector3.new(2, 2, 2), { Shape = Enum.PartType.Ball })
			expect(workspace:Blockcast(CFrame.new(0, 0, 0), Vector3.new(2, 2, 2), Vector3.new(0, -20, 0))).toBeNil()
		end)
	end)

	describe("shapes", function()
		local down = Vector3.new(0, -20, 0)

		test("a wedge is hit on its slope, which rises to the back, as a WedgePart or a Part", function()
			local stage, workspace = world()
			for _, make in { "WedgePart", "Part" } do
				local wedge = stage.Instance.new(make)
				wedge.Anchored = true
				wedge.Size = Vector3.new(4, 4, 4)
				if make == "Part" then
					wedge.Shape = Enum.PartType.Wedge
				end
				wedge.Parent = workspace
				local slope = Vector3.new(0, 1, -1).Unit
				local top = workspace:Raycast(Vector3.new(0, 10, 1), down)
				expect(top.Instance).toBe(wedge)
				near(top.Position, Vector3.new(0, 1, 1))
				near(top.Normal, slope)
				-- Its box would be hit 3.9 studs higher.
				expect(workspace:Raycast(Vector3.new(0, 10, -1.9), down).Position.Y).toBeCloseTo(-1.9, 3)
				local front = workspace:Raycast(Vector3.new(0, -1, -10), Vector3.new(0, 0, 20))
				near(front.Position, Vector3.new(0, -1, -1))
				near(workspace:Raycast(Vector3.new(0, 1.5, 10), Vector3.new(0, 0, -20)).Normal, Vector3.zAxis)
				local onSlope = workspace:Spherecast(Vector3.new(0, 10, 0), 1, down)
				expect(onSlope.Distance).toBeCloseTo(10 - math.sqrt(2), 3)
				near(onSlope.Normal, slope)
				local block = workspace:Blockcast(CFrame.new(0, 10, 0), Vector3.new(2, 2, 2), down)
				expect(block.Distance).toBeCloseTo(8, 3) -- its back bottom edge meets the slope at y = 1
				near(block.Normal, slope)
				local probe = stage.Instance.new("Part")
				probe.Size = Vector3.new(0.4, 0.4, 0.4)
				probe.CFrame = CFrame.new(0, 1.5, -1.5) -- in its box, above the slope
				expect(workspace:GetPartsInPart(probe)).toEqual({})
				probe.CFrame = CFrame.new(0, -1.5, 1.5)
				expect(workspace:GetPartsInPart(probe)).toEqual({ wedge })
				wedge:Destroy()
			end
		end)

		test("a corner wedge rises to its corner at +X, +Y, -Z", function()
			local stage, workspace = world()
			local corner = stage.Instance.new("CornerWedgePart")
			corner.Anchored = true
			corner.Size = Vector3.new(4, 4, 4)
			corner.Parent = workspace
			local one = workspace:Raycast(Vector3.new(1, 10, -0.5), down)
			expect(one.Position.Y).toBeCloseTo(0.5, 3)
			near(one.Normal, Vector3.new(0, 1, 1).Unit)
			local other = workspace:Raycast(Vector3.new(-1, 10, -1.5), down)
			expect(other.Position.Y).toBeCloseTo(-1, 3)
			near(other.Normal, Vector3.new(-1, 1, 0).Unit)
			corner:Destroy()
			local shaped = part(stage, Vector3.zero, Vector3.new(4, 4, 4), { Shape = Enum.PartType.CornerWedge })
			expect(workspace:Raycast(Vector3.new(1.9, 10, -1.9), down).Position.Y).toBeCloseTo(1.9, 3)
			-- A ball meets the ridge where the slopes meet, and does not report a wedge it starts in.
			local ridge = workspace:Spherecast(Vector3.new(0.5, 10, -0.5), 0.5, down)
			expect(ridge.Instance).toBe(shaped)
			expect(ridge.Distance).toBeCloseTo(9.5 - math.sqrt(1.5) / 2, 3)
			expect(workspace:Spherecast(Vector3.new(1, -1.5, -1), 0.2, down)).toBeNil()
		end)

		test("a cylinder lies along X, as wide as the smaller of Y and Z", function()
			local stage, workspace = world()
			local cylinder = part(stage, Vector3.zero, Vector3.new(4, 2, 3), { Shape = Enum.PartType.Cylinder })
			local top = workspace:Raycast(Vector3.new(0, 10, 0.6), down)
			expect(top.Position.Y).toBeCloseTo(0.8, 3)
			near(top.Normal, Vector3.new(0, 0.8, 0.6))
			expect(workspace:Raycast(Vector3.new(0, 10, 1.05), down)).toBeNil()
			local cap = workspace:Raycast(Vector3.new(-10, 0.3, 0), Vector3.new(20, 0, 0))
			near(cap.Position, Vector3.new(-2, 0.3, 0))
			near(cap.Normal, -Vector3.xAxis)
			near(workspace:Raycast(Vector3.new(10, 0, 0), Vector3.new(-20, 0, 0)).Normal, Vector3.xAxis)
			expect(workspace:Raycast(Vector3.new(0, 0, 10), Vector3.new(0, 0, -20)).Position.Z).toBeCloseTo(1, 3)
			-- Along its axis: through its caps, or past it outside its radius.
			expect(workspace:Raycast(Vector3.new(-10, 1.2, 0), Vector3.new(20, 0, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(-10, 0.5, 0), Vector3.new(20, 0, 0)).Distance).toBeCloseTo(8, 3)
			expect(workspace:Raycast(Vector3.new(3, 10, 0), down)).toBeNil()
			expect(workspace:Raycast(Vector3.new(3, 10, 0), Vector3.new(0.5, -20, 0))).toBeNil()
			expect(workspace:Raycast(Vector3.new(0, 10, 3), Vector3.new(0, 0, -1))).toBeNil()
			expect(workspace:Raycast(Vector3.zero, Vector3.new(0, 0, 10))).toBeNil()
			-- Inside its box (by its Size) but outside it: beside it along its axis, and past its end.
			expect(workspace:Raycast(Vector3.new(-10, 0, 1.2), Vector3.new(20, 0, 0))).toBeNil()
			cylinder.CFrame = CFrame.Angles(0, math.rad(45), 0)
			expect(workspace:Raycast(Vector3.new(1.9, 10, -1.9), down)).toBeNil()
			cylinder.CFrame = CFrame.identity
			expect(workspace:Spherecast(Vector3.new(0, 10, 0), 0.5, down).Distance).toBeCloseTo(8.5, 3)
			expect(workspace:Blockcast(CFrame.new(0, 10, 0), Vector3.new(1, 1, 1), down).Distance).toBeCloseTo(8.5, 3)
			local probe = stage.Instance.new("Part")
			probe.Size = Vector3.new(0.2, 0.2, 0.2)
			probe.CFrame = CFrame.new(0, 0.95, 0.95) -- in its box, outside it
			expect(workspace:GetPartsInPart(probe)).toEqual({})
			probe.Shape = Enum.PartType.Ball
			probe.Size = Vector3.new(0.6, 0.6, 0.6)
			probe.CFrame = CFrame.new(0, 1.2, 1.2)
			expect(workspace:GetPartsInPart(probe)).toEqual({})
			probe.CFrame = CFrame.new(1, 0, 1.2)
			expect(workspace:GetPartsInPart(probe)).toEqual({ cylinder })
			probe.Shape = Enum.PartType.Cylinder
			probe.Size = Vector3.new(2, 1, 1)
			probe.CFrame = CFrame.new(0, 1.4, 0)
			expect(workspace:GetPartsInPart(probe)).toEqual({ cylinder })
			probe.CFrame = CFrame.new(0, 1.4, 1.2)
			expect(workspace:GetPartsInPart(probe)).toEqual({})
		end)

		test("a MeshPart is its box until the spec gives its collision geometry", function()
			local stage, workspace = world()
			local mesh = stage.Instance.new("MeshPart")
			mesh.Anchored = true
			mesh.Size = Vector3.new(10, 10, 10)
			mesh.Parent = workspace
			expect(workspace:Raycast(Vector3.new(0, 10, -4), down).Position.Y).toBeCloseTo(5, 3)
			stage:collision(mesh, {
				{ CFrame = CFrame.new(0, -4.5, 0), Size = Vector3.new(10, 1, 10) },
				{ CFrame = CFrame.new(0, -2, 2), Size = Vector3.new(10, 4, 6), Shape = Enum.PartType.Wedge },
			})
			expect(workspace:Raycast(Vector3.new(0, 10, -4), down).Position.Y).toBeCloseTo(-4, 3)
			local ramp = workspace:Raycast(Vector3.new(0, 10, 2), down)
			expect(ramp.Instance).toBe(mesh)
			expect(ramp.Position.Y).toBeCloseTo(-2, 3)
			-- A cast starting inside one piece starts inside the part.
			expect(workspace:Blockcast(CFrame.new(0, -4.5, -3), Vector3.one, Vector3.new(0, 0, 10))).toBeNil()
			expect(workspace:Blockcast(CFrame.new(0, 0, -3), Vector3.one, down).Distance).toBeCloseTo(3.5, 3)
			mesh.CollisionFidelity = Enum.CollisionFidelity.Box
			expect(workspace:Raycast(Vector3.new(0, 10, -4), down).Position.Y).toBeCloseTo(5, 3)
			mesh.CollisionFidelity = Enum.CollisionFidelity.Hull
			stage:collision(mesh, nil)
			expect(workspace:Raycast(Vector3.new(0, 10, -4), down).Position.Y).toBeCloseTo(5, 3)
			expect(function()
				stage:collision(mesh, { { CFrame = CFrame.identity } })
			end).toThrow("piece 1 has no Size")
			expect(function()
				stage:collision(workspace, nil)
			end).toThrow("shapes a BasePart, not a Workspace")
		end)
	end)

	describe("terrain", function()
		local function region(low: Vector3, high: Vector3): Region3
			return Region3.new(low, high)
		end

		test("fills, reads and writes 4-stud voxels of a material and an occupancy", function()
			local _, workspace = world()
			local terrain = workspace.Terrain
			expect(terrain.ClassName).toBe("Terrain")
			terrain:FillBlock(CFrame.new(0, -6, 0), Vector3.new(16, 12, 16), Enum.Material.Water)
			local materials, occupancies = terrain:ReadVoxels(region(Vector3.new(-8, -12, -8), Vector3.new(8, 4, 8)), 4)
			expect(materials.Size).toEqual(Vector3.new(4, 4, 4))
			expect(occupancies.Size).toEqual(Vector3.new(4, 4, 4))
			expect(materials[1][3][4]).toBe(Enum.Material.Water)
			expect(occupancies[4][1][1]).toBe(1)
			expect(materials[2][4][2]).toBe(Enum.Material.Air)
			expect(occupancies[2][4][2]).toBe(0)
			-- Half a cell of rock; air takes a quarter of the water's top layer away.
			terrain:FillBlock(CFrame.new(18, 1, 2), Vector3.new(4, 2, 4), Enum.Material.Rock)
			terrain:FillBlock(CFrame.new(0, -0.5, 0), Vector3.new(16, 1, 16), Enum.Material.Air)
			terrain:FillBlock(CFrame.new(18, 3, 2), Vector3.new(4, 2, 4), Enum.Material.Air) -- nothing there
			local m, o = terrain:ReadVoxels(region(Vector3.new(0, -4, 0), Vector3.new(20, 4, 4)), 4)
			expect(o[1][1][1]).toBe(0.75)
			expect(m[5][2][1]).toBe(Enum.Material.Rock)
			expect(o[5][2][1]).toBe(0.5)
			-- A material fills a cell it covers at least as much as the cell holds, and tops up its own.
			terrain:FillBlock(CFrame.new(18, 0.5, 2), Vector3.new(4, 1, 4), Enum.Material.Sand)
			terrain:FillBlock(CFrame.new(18, 1.5, 2), Vector3.new(4, 3, 4), Enum.Material.Rock)
			m, o = terrain:ReadVoxels(region(Vector3.new(16, 0, 0), Vector3.new(20, 4, 4)), 4)
			expect(m[1][1][1]).toBe(Enum.Material.Rock)
			expect(o[1][1][1]).toBe(0.75)
			terrain:FillBlock(CFrame.new(18, 2, 2), Vector3.new(4, 4, 4), Enum.Material.Sand)
			m = terrain:ReadVoxels(region(Vector3.new(16, 0, 0), Vector3.new(20, 4, 4)), 4)
			expect(m[1][1][1]).toBe(Enum.Material.Sand)
			-- A turned block, a ball, a region, and voxels written back.
			terrain:FillBlock(
				CFrame.new(40, 2, 2) * CFrame.Angles(0, math.rad(45), 0),
				Vector3.new(2, 4, 2),
				Enum.Material.Grass
			)
			terrain:FillBall(Vector3.new(60, 2, 2), 1.5, Enum.Material.Mud)
			terrain:FillBall(Vector3.new(64, 4, 4), 0.8, Enum.Material.Rock) -- between the samples: fills nothing
			terrain:FillRegion(region(Vector3.new(80, 0, 0), Vector3.new(88, 4, 4)), 4, Enum.Material.Snow)
			m, o = terrain:ReadVoxels(region(Vector3.new(40, 0, 0), Vector3.new(88, 4, 4)), 4)
			expect(m[1][1][1]).toBe(Enum.Material.Grass)
			expect(m[6][1][1]).toBe(Enum.Material.Mud)
			expect(o[6][1][1] > 0 and o[6][1][1] < 1).toBe(true)
			expect(o[7][1][1]).toBe(0)
			expect(m[12][1][1]).toBe(Enum.Material.Snow)
			o[12][1][1] = 0.25
			m[11][1][1] = Enum.Material.Air
			terrain:WriteVoxels(region(Vector3.new(40, 0, 0), Vector3.new(88, 4, 4)), 4, m, o)
			local after, full = terrain:ReadVoxels(region(Vector3.new(80, 0, 0), Vector3.new(88, 4, 4)), 4)
			expect(after[1][1][1]).toBe(Enum.Material.Air)
			expect(full[2][1][1]).toBe(0.25)
			expect(function()
				terrain:ReadVoxels(region(Vector3.new(1, 0, 0), Vector3.new(5, 4, 4)), 4)
			end).toThrow("aligned to the grid")
			expect(function()
				terrain:FillRegion(region(Vector3.zero, Vector3.new(4, 4, 4)), 2, Enum.Material.Rock)
			end).toThrow("resolution has to be 4")
			expect(function()
				terrain:WriteVoxels(
					region(Vector3.zero, Vector3.new(8, 4, 4)),
					4,
					{ { { Enum.Material.Rock } } },
					{ { { 1 } } }
				)
			end).toThrow("as big as the region")
		end)

		test("a cast hits terrain's surface, water unless IgnoreWater, and passes through what it starts in", function()
			local stage, workspace = world()
			local terrain = workspace.Terrain
			terrain:FillBlock(CFrame.new(0, -6, 0), Vector3.new(16, 12, 16), Enum.Material.Water)
			terrain:FillBlock(CFrame.new(0, -14, 0), Vector3.new(16, 4, 16), Enum.Material.Rock)
			terrain:FillBlock(CFrame.new(18, 1, 2), Vector3.new(4, 2, 4), Enum.Material.Rock)
			local down = Vector3.new(0, -40, 0)
			-- Casts see an edit from the next frame, as Roblox's physics takes it in at its next step.
			expect(workspace:Raycast(Vector3.new(2, 10, 2), down)).toBeNil()
			stage:advance(1 / 60)
			local wet = workspace:Raycast(Vector3.new(2, 10, 2), down)
			expect(wet.Instance).toBe(terrain)
			expect(wet.Material).toBe(Enum.Material.Water)
			near(wet.Position, Vector3.new(2, 0, 2))
			near(wet.Normal, Vector3.yAxis)
			local params = RaycastParams.new()
			params.IgnoreWater = true
			local dry = workspace:Raycast(Vector3.new(2, 10, 2), down, params)
			expect(dry.Material).toBe(Enum.Material.Rock)
			near(dry.Position, Vector3.new(2, -12, 2))
			-- From inside the water: down to the rock, and nothing going up.
			expect(workspace:Raycast(Vector3.new(2, -3, 2), down).Position.Y).toBeCloseTo(-12, 3)
			expect(workspace:Raycast(Vector3.new(2, -3, 2), Vector3.new(0, 40, 0))).toBeNil()
			-- A half-filled cell's top is halfway up.
			expect(workspace:Raycast(Vector3.new(18, 10, 2), down).Position.Y).toBeCloseTo(2, 3)
			-- A long diagonal ray and a sphere cast.
			local diagonal = workspace:Raycast(Vector3.new(-40, 40, -40), Vector3.new(80, -80, 80))
			expect(diagonal.Material).toBe(Enum.Material.Water)
			expect(workspace:Spherecast(Vector3.new(2, 10, 2), 1, down).Distance).toBeCloseTo(9, 3)
			expect(workspace:Raycast(Vector3.new(100, 10, 2), down)).toBeNil()
			params.FilterDescendantsInstances = { terrain }
			params.IgnoreWater = false
			expect(workspace:Raycast(Vector3.new(2, 10, 2), down, params)).toBeNil()
		end)
	end)

	describe("filters", function()
		test("Exclude and Include by descendants, RespectCanCollide, and CanQuery off", function()
			local stage, workspace = world()
			local model = stage.Instance.new("Model", workspace)
			local top = part(stage, Vector3.new(0, 5, 0), Vector3.new(4, 1, 4))
			top.Parent = model
			local ghost = part(stage, Vector3.new(0, 3, 0), Vector3.new(4, 1, 4), { CanCollide = false })
			part(stage, Vector3.new(0, 2, 0), Vector3.new(4, 1, 4), { CanCollide = false, CanQuery = false })
			local floor = part(stage, Vector3.new(0, 0, 0), Vector3.new(4, 1, 4))
			local down = Vector3.new(0, -20, 0)
			local from = Vector3.new(0, 10, 0)
			expect(workspace:Raycast(from, down).Instance).toBe(top)
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { model }
			expect(workspace:Raycast(from, down, params).Instance).toBe(ghost)
			params.RespectCanCollide = true
			expect(workspace:Raycast(from, down, params).Instance).toBe(floor)
			params.FilterType = Enum.RaycastFilterType.Include
			params.RespectCanCollide = false
			expect(workspace:Raycast(from, down, params).Instance).toBe(top)
		end)

		test("overlap queries: bounds in a box and a radius, parts in a part, MaxParts", function()
			local stage, workspace = world()
			local a = part(stage, Vector3.new(0, 0, 0), Vector3.new(2, 2, 2))
			local b = part(stage, Vector3.new(3, 0, 0), Vector3.new(2, 2, 2))
			local ball = part(stage, Vector3.new(0, 3, 0), Vector3.new(2, 2, 2), { Shape = Enum.PartType.Ball })
			expect(workspace:GetPartBoundsInBox(CFrame.new(1.5, 0, 0), Vector3.new(0.8, 1, 1))).toEqual({})
			expect(workspace:GetPartBoundsInBox(CFrame.new(1.5, 0, 0), Vector3.new(2, 1, 1))).toEqual({ a, b })
			expect(workspace:GetPartBoundsInRadius(Vector3.new(0, 1.5, 0), 0.6)).toEqual({ a, ball })
			local one = OverlapParams.new()
			one.MaxParts = 1
			expect(workspace:GetPartBoundsInRadius(Vector3.new(0, 1.5, 0), 0.6, one)).toEqual({ a })
			-- A turned part's bounds are wider than the part.
			b.CFrame = CFrame.new(3, 0, 0) * CFrame.Angles(0, math.rad(45), 0)
			expect(workspace:GetPartBoundsInRadius(Vector3.new(4.5, 0, 1.3), 0.1)).toEqual({ b })
			expect(workspace:GetPartsInPart(b)).toEqual({})
			local probe = stage.Instance.new("Part")
			probe.Size = Vector3.new(1, 1, 1)
			probe.CFrame = CFrame.new(0, 2.8, 0)
			expect(workspace:GetPartsInPart(probe)).toEqual({ ball })
			probe.Shape = Enum.PartType.Ball
			probe.CFrame = CFrame.new(-1.3, 1.3, 0)
			expect(workspace:GetPartsInPart(probe)).toEqual({ a })
			probe.CFrame = CFrame.new(0, 4.4, 0)
			expect(workspace:GetPartsInPart(probe)).toEqual({ ball })
		end)
	end)

	describe("physics", function()
		test("moves a part with no change events, where stage:set fires them", function()
			local stage, workspace = world()
			local body = part(stage, Vector3.new(0, 10, 0), Vector3.new(2, 2, 2), { Anchored = false })
			local fired = {}
			for _, name in { "CFrame", "Position", "AssemblyLinearVelocity" } do
				body:GetPropertyChangedSignal(name):Connect(function()
					table.insert(fired, name)
				end)
			end
			body.Changed:Connect(function(name: string)
				table.insert(fired, `Changed {name}`)
			end)
			stage:physics(body, { CFrame = CFrame.new(0, 20, 0), AssemblyLinearVelocity = Vector3.new(0, -5, 0) })
			stage:physics(body, { Position = Vector3.new(1, 20, 0) })
			expect(fired).toEqual({})
			near(body.Position, Vector3.new(1, 20, 0))
			near(body.AssemblyLinearVelocity, Vector3.new(0, -5, 0))
			stage:set(body, "CFrame", CFrame.new(0, 30, 0))
			expect(fired).toEqual({ "Changed CFrame", "CFrame" })
			expect(function()
				stage:physics(body, { Size = Vector3.one })
			end).toThrow("physics does not move Size")
			expect(function()
				stage:physics(workspace, { CFrame = CFrame.identity })
			end).toThrow("moves a BasePart, not a Workspace")
			expect(workspace:Raycast(Vector3.new(0, 40, 0), Vector3.new(0, -20, 0)).Instance).toBe(body)
		end)

		test("fires Touched and TouchEnded on both parts as contact starts and ends", function()
			local stage = world()
			local floor = part(stage, Vector3.new(0, -0.5, 0), Vector3.new(20, 1, 20))
			local wall = part(stage, Vector3.new(5, 0, 0), Vector3.new(1, 10, 1), { CanTouch = false })
			local body = part(stage, Vector3.new(0, 10, 0), Vector3.new(2, 2, 2), { Anchored = false })
			local events = {}
			for _, item in { floor, body } do
				for _, event in { "Touched", "TouchEnded" } do
					item[event]:Connect(function(other: any)
						table.insert(events, `{item.Name}.{event}({other.Name})`)
					end)
				end
			end
			floor.Name, body.Name = "Floor", "Body"
			stage:physics(body, { CFrame = CFrame.new(0, 1, 0) })
			stage:physics(body, { CFrame = CFrame.new(1, 1, 0) }) -- still touching: nothing new
			stage:physics(body, { CFrame = CFrame.new(5, 3, 0) }) -- into the wall, which cannot be touched
			expect(events).toEqual({
				"Body.Touched(Floor)",
				"Floor.Touched(Body)",
				"Body.TouchEnded(Floor)",
				"Floor.TouchEnded(Body)",
			})
			-- Anchored parts do not touch each other, and a part out of Workspace touches nothing.
			body.Anchored = true
			stage:physics(body, { CFrame = CFrame.new(0, 1, 0) })
			body.Anchored = false
			body.Parent = nil
			stage:physics(body, { CFrame = CFrame.new(0, 1, 0) })
			expect(#events).toBe(4)
			expect(wall.CanTouch).toBe(false)
		end)
	end)

	describe("collision groups", function()
		test("are registered on Workspace and PhysicsService alike, and filter a query", function()
			local stage, workspace = world()
			local physics = stage.game:GetService("PhysicsService")
			workspace:RegisterCollisionGroup("Players")
			physics:RegisterCollisionGroup("Players")
			physics:RegisterCollisionGroup("Effects")
			expect(physics:IsCollisionGroupRegistered("Players")).toBe(true)
			expect(workspace:GetMaxCollisionGroups()).toBe(32)
			workspace:CollisionGroupSetCollidable("Players", "Effects", false)
			expect(physics:CollisionGroupsAreCollidable("Effects", "Players")).toBe(false)
			expect(physics:GetRegisteredCollisionGroups()).toEqual({
				{ id = 0, mask = 7, name = "Default" },
				{ id = 1, mask = 3, name = "Players" },
				{ id = 2, mask = 5, name = "Effects" },
			})
			local effect = part(stage, Vector3.new(0, 5, 0), Vector3.new(4, 1, 4), { CollisionGroup = "Effects" })
			local floor = part(stage, Vector3.zero, Vector3.new(4, 1, 4))
			local params = RaycastParams.new()
			params.CollisionGroup = "Players"
			expect(workspace:Raycast(Vector3.new(0, 10, 0), Vector3.new(0, -20, 0), params).Instance).toBe(floor)
			expect(workspace:Raycast(Vector3.new(0, 10, 0), Vector3.new(0, -20, 0)).Instance).toBe(effect)
			workspace:UnregisterCollisionGroup("Effects")
			expect(workspace:IsCollisionGroupRegistered("Effects")).toBe(false)
			expect(workspace:CollisionGroupsAreCollidable("Players", "Default")).toBe(true)
			expect(function()
				workspace:CollisionGroupsAreCollidable("Players", "Effects")
			end).toThrow('Collision group "Effects" is not registered')
			expect(function()
				workspace:UnregisterCollisionGroup("Default")
			end).toThrow("cannot be unregistered")
			for index = 1, 30 do
				workspace:RegisterCollisionGroup(`Group{index}`)
			end
			expect(function()
				workspace:RegisterCollisionGroup("OneTooMany")
			end).toThrow("32 groups are registered")
		end)
	end)

	describe("broad phase", function()
		test("finds what testing every part finds, in random scenes of every shape", function()
			-- A fixed sequence (a linear congruential one), so a failure repeats.
			local seed = 7
			local function random(low: number, high: number): number
				seed = (seed * 1103515245 + 12345) % 2147483648
				return low + seed / 2147483648 * (high - low)
			end
			local function vector(size: number): Vector3
				return Vector3.new(random(-size, size), random(-size, size), random(-size, size))
			end
			local function turn(): CFrame
				return CFrame.Angles(random(-3, 3), random(-3, 3), random(-3, 3))
			end
			local shapes = {
				Enum.PartType.Block,
				Enum.PartType.Ball,
				Enum.PartType.Cylinder,
				Enum.PartType.Wedge,
				Enum.PartType.CornerWedge,
			}
			-- Each query's answer, flattened: a cast's instance and numbers, or a list's names.
			local function answer(result: any): { any }
				if result == nil then
					return { "none" }
				elseif typeof(result) == "RaycastResult" then
					return { result.Instance.Name, result.Position, result.Normal, result.Distance }
				end
				local names = {}
				for _, found in result do
					table.insert(names, found.Name)
				end
				return names
			end
			for _ = 1, 2 do
				local stage, workspace = world()
				local parts = {}
				for index = 1, 30 do
					local at = vector(15)
					local made = part(stage, at, Vector3.new(random(1, 8), random(1, 8), random(1, 8)), {
						Name = `Part{index}`,
						Shape = shapes[index % #shapes + 1],
					})
					made.CFrame = CFrame.new(at) * turn()
					table.insert(parts, made)
				end
				local queries = {}
				for _ = 1, 20 do
					local from, direction = vector(20), vector(40)
					local box = CFrame.new(vector(15)) * turn()
					local size, radius = Vector3.new(random(1, 6), random(1, 6), random(1, 6)), random(1, 10)
					local probe = parts[math.floor(random(1, #parts + 1))]
					table.insert(queries, function(): any
						return workspace:Raycast(from, direction)
					end)
					table.insert(queries, function(): any
						return workspace:Blockcast(box, size, direction)
					end)
					table.insert(queries, function(): any
						return workspace:Spherecast(from, radius / 3, direction)
					end)
					table.insert(queries, function(): any
						return workspace:GetPartBoundsInBox(box, size * 2)
					end)
					table.insert(queries, function(): any
						return workspace:GetPartBoundsInRadius(from, radius)
					end)
					table.insert(queries, function(): any
						return workspace:GetPartsInPart(probe)
					end)
				end
				local hits = 0
				for _, query in queries do
					WorldRoot.broadPhase = false
					local every = answer(query())
					WorldRoot.broadPhase = true
					expect(answer(query())).toEqual(every)
					hits += if every[1] == "none" or #every == 0 then 0 else 1
				end
				expect(hits).toBeGreaterThan(#queries / 4) -- the scenes are full enough to test it
			end
		end)
	end)
end)
