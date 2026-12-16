--!strict
-- Where an element of a SurfaceGui or a BillboardGui shows on a client stage's screen. The camera
-- is a pinhole at (0, 0, 20) looking down -Z, 500 pixels per unit of depth, stubbed in for the
-- engine's projection; a raycast hits whatever the spec says is in the way.
local Playthrough = require("../../../../packages/runtime/src")
local session = require("../../session")
local test, expect = Playthrough.test, Playthrough.expect

local CENTRE = Vector2.new(640, 331)

-- A client stage with the pinhole camera. Returns the stage, the Surfaces module and a setter for
-- what a raycast hits.
local function scene(): (any, any, (hit: any) -> ())
	local stage = session.screen()
	local camera = stage.game.Workspace.CurrentCamera
	camera.CFrame = CFrame.new(0, 0, 20)
	stage:stub("Camera", "WorldToScreenPoint", function(self: any, point: Vector3)
		local relative = self.CFrame:PointToObjectSpace(point)
		local depth = -relative.Z
		if depth <= 0 then
			return Vector3.new(0, 0, depth), false
		end
		local x, y = CENTRE.X + relative.X / depth * 500, CENTRE.Y - relative.Y / depth * 500
		return Vector3.new(x, y, depth), x >= 0 and y >= 0 and x <= 1280 and y <= 662
	end)
	local hit: any = nil
	stage:stub("Workspace", "Raycast", function()
		return if hit then { Instance = hit } else nil
	end)
	local Surfaces = stage:require(`{session.RUNTIME}/Client/Query/Surfaces.luau`)
	return stage, Surfaces, function(value: any)
		hit = value
	end
end

local function part(stage: any, name: string, cframe: CFrame, size: Vector3): any
	local made = stage.Instance.new("Part")
	made.Name = name
	made.CFrame = cframe
	made.Size = size
	made.Parent = stage.game.Workspace
	return made
end

local function surface(stage: any, adornee: any, face: any): any
	local layer = stage.Instance.new("SurfaceGui")
	layer.Name = "Sign"
	layer.Face = face
	layer.Adornee = adornee
	stage:set(layer, "AbsoluteSize", Vector2.new(100, 100))
	layer.Parent = stage.player.PlayerGui
	return layer
end

local WHOLE = { min = Vector2.zero, max = Vector2.new(100, 100) }

local function close(rect: any, min: Vector2, max: Vector2)
	for _, pair in { { rect.min, min }, { rect.max, max } } do
		expect(pair[1].X).toBeCloseTo(pair[2].X, 1)
		expect(pair[1].Y).toBeCloseTo(pair[2].Y, 1)
	end
end

return Playthrough.spec(function()
	test("a SurfaceGui's canvas is laid on its face and projected through the camera", function()
		local stage, Surfaces = scene()
		local sign = part(stage, "Board", CFrame.new(), Vector3.new(10, 10, 1))
		local rect = Surfaces.toScreen(surface(stage, sign, Enum.NormalId.Back), WHOLE)
		local half = 5 / 19.5 * 500 -- the face is 19.5 studs from the camera
		close(rect, CENTRE - Vector2.new(half, half), CENTRE + Vector2.new(half, half))
		-- The top-left quarter of the canvas is the top-left quarter on screen.
		rect = Surfaces.toScreen(
			surface(stage, sign, Enum.NormalId.Back),
			{ min = Vector2.zero, max = Vector2.new(50, 50) }
		)
		close(rect, CENTRE - Vector2.new(half, half), CENTRE)
	end)

	test("a SurfaceGui a player cannot see says why", function()
		local stage, Surfaces, block = scene()
		local sign = part(stage, "Board", CFrame.new(), Vector3.new(10, 10, 1))
		local function why(layer: any): string?
			return select(2, Surfaces.toScreen(layer, WHOLE))
		end
		expect(why(surface(stage, nil, Enum.NormalId.Back))).toBe(
			"is in Sign, a SurfaceGui with no part (set its Adornee)"
		)
		expect(why(surface(stage, sign, Enum.NormalId.Front))).toBe(
			"is on the Front face of Workspace.Board, turned away from the camera"
		)
		local far = part(stage, "Far", CFrame.new(1000, 0, 0), Vector3.new(10, 10, 1))
		expect(why(surface(stage, far, Enum.NormalId.Back))).toBe("is off screen")
		local wall = part(stage, "Wall", CFrame.new(0, 0, 10), Vector3.new(20, 20, 1))
		block(wall)
		expect(why(surface(stage, sign, Enum.NormalId.Back))).toBe("is behind Workspace.Wall")
		block(nil)
		stage.game.Workspace.CurrentCamera.CFrame = CFrame.lookAt(Vector3.new(0, 0, 20), Vector3.new(0, 0, 40))
		expect(why(surface(stage, sign, Enum.NormalId.Back))).toBe("is behind the camera")
	end)

	test("the player's own character does not block their view of a sign", function()
		local stage, Surfaces = scene()
		local sign = part(stage, "Board", CFrame.new(), Vector3.new(10, 10, 1))
		local character = stage.Instance.new("Model")
		character.Name = "Player"
		character.Parent = stage.game.Workspace
		local body = part(stage, "Torso", CFrame.new(0, 0, 10), Vector3.new(4, 4, 1))
		body.Parent = character
		stage:set(stage.player, "Character", character)
		stage:stub("Workspace", "Raycast", function(_: any, _origin: any, _direction: any, params: any): any
			for _, ignored in params.FilterDescendantsInstances do
				if body == ignored or body:IsDescendantOf(ignored) then
					return nil
				end
			end
			return { Instance = body }
		end)
		expect(select(2, Surfaces.toScreen(surface(stage, sign, Enum.NormalId.Back), WHOLE))).toBeNil()
	end)

	test("every face has its own axes, so a canvas reads the right way round on each", function()
		local stage, Surfaces = scene()
		local camera = stage.game.Workspace.CurrentCamera
		local sign = part(stage, "Box", CFrame.new(), Vector3.new(4, 4, 4))
		for face, from in
			{
				[Enum.NormalId.Back] = Vector3.new(0, 0, 20),
				[Enum.NormalId.Front] = Vector3.new(0, 0, -20),
				[Enum.NormalId.Right] = Vector3.new(20, 0, 0),
				[Enum.NormalId.Left] = Vector3.new(-20, 0, 0),
				[Enum.NormalId.Top] = Vector3.new(0, 20, 0),
				[Enum.NormalId.Bottom] = Vector3.new(0, -20, 0),
			} :: { [any]: Vector3 }
		do
			camera.CFrame = CFrame.lookAt(from, Vector3.zero, if from.Y ~= 0 then Vector3.zAxis else Vector3.yAxis)
			local rect = Surfaces.toScreen(surface(stage, sign, face), WHOLE)
			expect(rect).never.toBeNil()
		end
	end)

	test("a BillboardGui shows around its part, attachment or model, its size in pixels and studs", function()
		local stage, Surfaces, block = scene()
		local post = part(stage, "Post", CFrame.new(0, 0, 0), Vector3.one)
		local board = stage.Instance.new("BillboardGui")
		board.Name = "Tag"
		board.Size = UDim2.fromOffset(100, 50)
		board.MaxDistance = 100
		board.Adornee = post
		stage:set(board, "AbsoluteSize", Vector2.new(100, 50))
		board.Parent = stage.player.PlayerGui
		close(
			Surfaces.toScreen(board, { min = Vector2.zero, max = Vector2.new(100, 50) }),
			CENTRE - Vector2.new(50, 25),
			CENTRE + Vector2.new(50, 25)
		)
		board.Size = UDim2.fromScale(1, 1) -- a stud each way: 25 pixels at 20 studs
		close(
			Surfaces.toScreen(board, { min = Vector2.zero, max = Vector2.new(100, 50) }),
			CENTRE - Vector2.new(12.5, 12.5),
			CENTRE + Vector2.new(12.5, 12.5)
		)

		local attachment = stage.Instance.new("Attachment", post)
		stage:set(attachment, "WorldPosition", Vector3.new(0, 0, 0))
		board.Adornee = attachment
		expect(Surfaces.toScreen(board, WHOLE)).never.toBeNil()
		local model = stage.Instance.new("Model", stage.game.Workspace)
		stage:stub(model, "GetPivot", function()
			return CFrame.new()
		end)
		board.Adornee = model
		expect(Surfaces.toScreen(board, WHOLE)).never.toBeNil()

		local wall = part(stage, "Wall", CFrame.new(0, 0, 10), Vector3.new(20, 20, 1))
		block(wall)
		expect(select(2, Surfaces.toScreen(board, WHOLE))).toBe("is behind Workspace.Wall")
		board.AlwaysOnTop = true
		expect(Surfaces.toScreen(board, WHOLE)).never.toBeNil()
	end)

	test("a BillboardGui a player cannot see says why", function()
		local stage, Surfaces = scene()
		local post = part(stage, "Post", CFrame.new(0, 0, 0), Vector3.one)
		local board = stage.Instance.new("BillboardGui")
		board.Name = "Tag"
		board.Size = UDim2.fromOffset(100, 50)
		board.MaxDistance = 10
		stage:set(board, "AbsoluteSize", Vector2.new(100, 50))
		board.Parent = stage.player.PlayerGui
		local function why(): string?
			return select(2, Surfaces.toScreen(board, WHOLE))
		end
		expect(why()).toBe("is in Tag, a BillboardGui with nothing to show on (set its Adornee)")
		board.Adornee = post
		expect(why()).toBe("is farther than Tag's MaxDistance (10 studs)")
		board.MaxDistance = math.huge
		board.StudsOffsetWorldSpace = Vector3.new(500, 0, 0)
		expect(why()).toBe("is off screen")
		board.StudsOffsetWorldSpace = Vector3.zero
		stage:set(board, "AbsoluteSize", Vector2.zero)
		expect(why()).toBe("is in Tag, which has no size")
		expect(select(2, Surfaces.toScreen(stage.Instance.new("ScreenGui"), WHOLE))).toBe("is inside a ScreenGui")
	end)

	test("an element on a SurfaceGui is visible where the camera shows it, within the screen", function()
		local stage, _, block = scene()
		local Query = stage:require(`{session.RUNTIME}/Client/Query/Query.luau`)
		local sign = part(stage, "Board", CFrame.new(), Vector3.new(10, 10, 1))
		local layer = surface(stage, sign, Enum.NormalId.Back)
		local label = session.builder(stage)("TextLabel", { Text = "Open", AbsoluteSize = Vector2.new(100, 100) })
		label.Parent = layer
		local rect = Query.visibility(label)
		expect(rect).never.toBeNil()
		block(sign.Parent)
		expect(select(2, Query.visibility(label))).toBe("is behind Workspace")
	end)
end)
