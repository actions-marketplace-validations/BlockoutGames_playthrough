--!strict
-- Pivots and network ownership on a stage (packages/backstage/src/builtins/PVInstance.luau).
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Playthrough = require("../../packages/runtime/src")
local Stage = require("../../packages/cli/src/unit/stage")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

return Playthrough.spec(function()
	local function near(a: CFrame, b: CFrame)
		expect((a.Position - b.Position).Magnitude).toBeLessThan(1e-4)
		expect((a.LookVector - b.LookVector).Magnitude).toBeLessThan(1e-4)
		expect((a.UpVector - b.UpVector).Magnitude).toBeLessThan(1e-4)
	end
	local function block(stage: any, at: Vector3, parent: any): any
		local made = stage.Instance.new("Part")
		made.Size = Vector3.new(2, 2, 2)
		made.CFrame = CFrame.new(at)
		made.Parent = parent
		return made
	end

	describe("pivots", function()
		test("a part's pivot is its CFrame times its PivotOffset, and PivotTo moves what is inside it", function()
			local stage = Stage.new({ runtime = "packages/runtime/src" }, nil, Mock)
			local part = block(stage, Vector3.new(1, 2, 3), stage.game.Workspace)
			local inner = block(stage, Vector3.new(1, 5, 3), part)
			part.PivotOffset = CFrame.new(0, -1, 0)
			near(part:GetPivot(), CFrame.new(1, 1, 3))
			local moves = 0
			part:GetPropertyChangedSignal("CFrame"):Connect(function()
				moves += 1
			end)
			local target = CFrame.new(10, 1, 0) * CFrame.Angles(0, math.rad(90), 0)
			part:PivotTo(target)
			stage:advance(0)
			near(part:GetPivot(), target)
			near(part.CFrame, target * CFrame.new(0, 1, 0))
			near(inner.CFrame, target * CFrame.new(0, 4, 0))
			expect(moves).toBe(1)
		end)

		test("a model's pivot: its PrimaryPart's, else its WorldPivot, else its bounding box's center", function()
			local stage = Stage.new({ runtime = "packages/runtime/src" }, nil, Mock)
			local model = stage.Instance.new("Model")
			model.Parent = stage.game.Workspace
			near(model:GetPivot(), CFrame.identity)
			local a = block(stage, Vector3.new(0, 1, 0), model)
			local b = block(stage, Vector3.new(4, 1, 0), model)
			local nested = stage.Instance.new("Model")
			nested.Parent = model
			local c = block(stage, Vector3.new(2, 5, 0), nested)
			nested.WorldPivot = CFrame.new(2, 5, 0)
			near(model:GetPivot(), CFrame.new(2, 3, 0))
			model:PivotTo(CFrame.new(2, 13, 0))
			near(a.CFrame, CFrame.new(0, 11, 0))
			near(b.CFrame, CFrame.new(4, 11, 0))
			near(c.CFrame, CFrame.new(2, 15, 0))
			near(nested:GetPivot(), CFrame.new(2, 15, 0))
			-- Its WorldPivot is set now: it stays where it is as parts move.
			near(model.WorldPivot, CFrame.new(2, 13, 0))
			b.CFrame = CFrame.new(40, 0, 0)
			near(model:GetPivot(), CFrame.new(2, 13, 0))
			model.PrimaryPart = a
			a.PivotOffset = CFrame.new(0, -1, 0)
			near(model:GetPivot(), CFrame.new(0, 10, 0))
			model:PivotTo(CFrame.new(0, 0, 0))
			near(a.CFrame, CFrame.new(0, 1, 0))
			near(model.WorldPivot, CFrame.new(2, 13, 0)) -- ignored with a PrimaryPart
		end)
	end)

	describe("network ownership", function()
		test("a character's parts are its player's, any other part the server's, until code sets it", function()
			local stage = Stage.new({ runtime = "packages/runtime/src" }, nil, Mock)
			local player = stage:join(1)
			local character = stage:spawn(player)
			local root = character:FindFirstChild("HumanoidRootPart")
			expect(root:GetNetworkOwner()).toBe(player)
			local hat = stage.Instance.new("Model")
			hat.Parent = character
			expect(block(stage, Vector3.zero, hat):GetNetworkOwner()).toBe(player)
			local crate = block(stage, Vector3.zero, stage.game.Workspace)
			expect(crate:GetNetworkOwner()).toBeNil()
			expect(crate:GetNetworkOwnershipAuto()).toBe(true)
			expect(crate:CanSetNetworkOwnership()).toBe(true)
			crate:SetNetworkOwner(player)
			expect(crate:GetNetworkOwner()).toBe(player)
			expect(crate:GetNetworkOwnershipAuto()).toBe(false)
			root:SetNetworkOwner(nil)
			expect(root:GetNetworkOwner()).toBeNil()
			root:SetNetworkOwnershipAuto()
			expect(root:GetNetworkOwner()).toBe(player)
			expect(function()
				crate:SetNetworkOwner(crate)
			end).toThrow("takes a Player")
			crate.Anchored = true
			local can, why = crate:CanSetNetworkOwnership()
			expect(can).toBe(false)
			expect(why).toBe(
				"Network Ownership API cannot be called on Anchored parts or parts welded to Anchored parts"
			)
			expect(function()
				crate:GetNetworkOwner()
			end).toThrow("cannot be called on Anchored parts")
		end)

		test("is the server's alone to ask", function()
			local stage = Stage.new({ runtime = "packages/runtime/src" }, { side = "client" }, Mock)
			local part = block(stage, Vector3.zero, stage.game.Workspace)
			for _, call in { "GetNetworkOwner", "CanSetNetworkOwnership" } do
				expect(function()
					part[call](part)
				end).toThrow("can only be called from the Server")
			end
		end)
	end)
end)
