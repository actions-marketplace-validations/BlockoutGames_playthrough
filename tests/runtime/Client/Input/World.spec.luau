--!strict
-- The 3D world from a client stage: walking the character, holding a prompt, clicking a part. The
-- engine's movement, projection and raycasts are stubbed in; each refusal says why a player could
-- not do it either.
local Playthrough = require("../../../../packages/runtime/src")
local session = require("../../session")
local test, expect = Playthrough.test, Playthrough.expect

-- A client stage with a character whose MoveTo walks `speed` studs a frame towards its goal (all
-- the way when nil), a camera that shows everything at (640, 331) unless `shown` says otherwise,
-- and raycasts that hit `blocking`.
local function scene(speed: number?): (any, any, any, { blocking: any, shown: boolean, moves: number })
	local stage, _, sent = session.screen()
	local character = stage:spawn(stage.player)
	local root = character.HumanoidRootPart
	local state = { blocking = nil :: any, shown = true, moves = 0 }
	local goal: Vector3? = nil
	stage:stub("Model", "GetPivot", function(model: any)
		return if model == character then root.CFrame else CFrame.new()
	end)
	stage:stub("Humanoid", "MoveTo", function(_: any, target: Vector3)
		state.moves += 1
		goal = target
	end)
	stage.game:GetService("RunService").Heartbeat:Connect(function()
		if goal then
			local away = goal - root.Position
			local step = if speed and away.Magnitude > speed then away.Unit * speed else away
			root.CFrame = CFrame.new(root.Position + step)
		end
	end)
	stage:stub("Camera", "WorldToScreenPoint", function()
		return Vector3.new(640, 331, 10), state.shown
	end)
	stage:stub("Workspace", "Raycast", function()
		return if state.blocking then { Instance = state.blocking } else nil
	end)
	local World = stage:require(`{session.RUNTIME}/Client/Input/World.luau`)
	return stage, World, sent, state
end

local function part(stage: any, name: string, position: Vector3, size: Vector3?): any
	local made = stage.Instance.new("Part")
	made.Name = name
	made.Position = position
	made.Size = size or Vector3.new(4, 4, 4)
	made.Parent = stage.game.Workspace
	return made
end

return Playthrough.spec(function()
	test("moveTo walks to a point, or to the side of a part or a model, and says how far it stopped", function()
		local stage, World = scene()
		expect(World.moveTo(Vector3.new(10, 0, 0), 5)).toBe(0)
		local crate = part(stage, "Crate", Vector3.new(30, 0, 0), Vector3.new(10, 4, 10))
		expect(World.moveTo(crate, 5)).toBeLessThanOrEqual(2)
		local model = stage.Instance.new("Model", stage.game.Workspace)
		stage:stub(model, "GetBoundingBox", function()
			return CFrame.new(-20, 0, 0), Vector3.new(4, 4, 4)
		end)
		stage:stub(model, "GetPivot", function()
			return CFrame.new(-20, 0, 0)
		end)
		expect(World.moveTo(model, 5)).toBeLessThanOrEqual(2)
		local spot = stage.Instance.new("Attachment", crate)
		stage:set(spot, "WorldPosition", Vector3.new(0, 0, 15))
		expect(World.moveTo(spot, 5)).toBe(0)
		expect(function()
			World.moveTo("there", 5)
		end).toThrow("expected a Vector3, a part, a model or an attachment; got string")
	end)

	test("a walk that does not arrive asks again each second and fails with how far it got", function()
		local stage, World, _, state = scene(0.05) -- 3 studs a second
		local far = part(stage, "Far", Vector3.new(100, 0, 0))
		expect(function()
			World.moveTo(far, 3)
		end).toThrow("could not reach Workspace.Far: stopped ")
		expect(state.moves).toBe(4) -- once a second, then once more to stop
		expect(function()
			World.moveTo(Vector3.new(0, 0, 500), 1)
		end).toThrow("studs away after 1s")
	end)

	test("a character that is dead, or never comes, cannot walk", function()
		local stage, World = scene()
		stage.player.Character.Humanoid.Health = 0
		expect(function()
			World.moveTo(Vector3.zero, 1)
		end).toThrow("the player has no living character")
		stage.player.Character.Humanoid:Destroy()
		expect(function()
			World.moveTo(Vector3.zero, 1)
		end).toThrow("the player has no living character")
	end)

	test("triggerPrompt holds a prompt in range for its HoldDuration until it triggers", function()
		local stage, World = scene()
		local kiosk = part(stage, "Kiosk", Vector3.new(5, 0, 0))
		local prompt = stage.Instance.new("ProximityPrompt", kiosk)
		prompt.HoldDuration = 0.5
		local holds = {}
		stage:stub(prompt, "InputHoldBegin", function()
			table.insert(holds, "begin")
		end)
		stage:stub(prompt, "InputHoldEnd", function()
			table.insert(holds, "end")
			stage:fire(prompt, "Triggered", stage.player)
		end)
		World.triggerPrompt(prompt, 1)
		expect(holds).toEqual({ "begin", "end" })
	end)

	test("a prompt that does not trigger is held again each second, then fails", function()
		local stage, World = scene()
		local prompt = stage.Instance.new("ProximityPrompt", part(stage, "Kiosk", Vector3.new(5, 0, 0)))
		local holds = stage:stub(prompt, "InputHoldBegin")
		stage:stub(prompt, "InputHoldEnd")
		expect(function()
			World.triggerPrompt(prompt, 1)
		end).toThrow("Workspace.Kiosk.ProximityPrompt did not trigger: another prompt may be shown in its place")
		expect(holds).toHaveBeenCalledTimes(5)
	end)

	test("a prompt a player could not use says why, once the time is up", function()
		local stage, World = scene()
		local kiosk = part(stage, "Kiosk", Vector3.new(50, 0, 0))
		local prompt = stage.Instance.new("ProximityPrompt", kiosk)
		local function problem(): string
			local ok, message = pcall(World.triggerPrompt, prompt, 0.2)
			assert(not ok, "the prompt triggered")
			return message
		end
		expect(problem()).toBe(
			"Workspace.Kiosk.ProximityPrompt is 50.0 studs away; its MaxActivationDistance is 10 (moveTo it first)"
		)
		prompt.Enabled = false
		expect(problem()).toBe("Workspace.Kiosk.ProximityPrompt is not enabled")
		prompt.Enabled = true
		stage.game:GetService("ProximityPromptService").Enabled = false
		expect(problem()).toBe("ProximityPromptService is disabled")
		stage.game:GetService("ProximityPromptService").Enabled = true
		prompt.Parent = stage.Instance.new("Folder", stage.game.Workspace)
		expect(problem()).toBe("Workspace.Folder.ProximityPrompt is not in a part, a model or an attachment")
		local attachment = stage.Instance.new("Attachment", kiosk)
		stage:set(attachment, "WorldPosition", Vector3.new(0, 0, 30))
		prompt.Parent = attachment
		expect(problem()).toContain("is 30.0 studs away")
		local model = stage.Instance.new("Model", stage.game.Workspace)
		stage:stub(model, "GetPivot", function()
			return CFrame.new(0, 0, 40)
		end)
		prompt.Parent = model
		expect(problem()).toContain("is 40.0 studs away")
		prompt.Parent = nil
		expect(problem()).toBe("ProximityPrompt is not in a part, a model or an attachment")
		expect(function()
			World.triggerPrompt(kiosk, 1)
		end).toThrow("triggerPrompt takes a ProximityPrompt; got Instance")
	end)

	test("clickPart clicks a part where the camera shows it, unless it is off screen or hidden", function()
		local stage, World, sent, state = scene()
		local button = part(stage, "Button", Vector3.new(0, 0, -10))
		World.clickPart(button, "left")
		expect(sent[1].method).toBe("SendMousePosition")
		expect(sent[1].args[1]).toBe(Vector2.new(640, 389))
		state.blocking = part(stage, "Wall", Vector3.new(0, 0, -5))
		expect(function()
			World.clickPart(button)
		end).toThrow("Workspace.Button is behind Workspace.Wall")
		state.blocking = nil
		state.shown = false
		expect(function()
			World.clickPart(button)
		end).toThrow("Workspace.Button is not on screen; turn the camera or move the character so it shows")
		expect(function()
			World.clickPart(stage.Instance.new("Folder"))
		end).toThrow("clickPart takes a part; got Instance")
	end)
end)
