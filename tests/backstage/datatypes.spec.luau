--!strict
-- Roblox's datatypes for unit specs (packages/backstage/src/datatypes.luau): the CFrame fixes over
-- Lune's and TweenInfo, which Lune lacks.
local Playthrough = require("../../packages/runtime/src")
local datatypes = require("../../packages/backstage/src/datatypes")
local test, expect = Playthrough.test, Playthrough.expect

local CFrame, TweenInfo = datatypes.globals.CFrame, datatypes.globals.TweenInfo

return Playthrough.spec(function()
	test("CFrame.lookAt and CFrame.new(at, target) face the target, straight up included", function()
		local at = Vector3.new(1, 2, 3)
		local facing = CFrame.lookAt(at, at + Vector3.new(10, 0, 0))
		expect((facing.LookVector - Vector3.xAxis).Magnitude).toBeLessThan(1e-6)
		expect(facing.Position).toBe(at)
		expect(CFrame.new(at, at + Vector3.new(10, 0, 0))).toBe(facing)
		expect((CFrame.lookAt(at, at + Vector3.new(0, 5, 0)).LookVector - Vector3.yAxis).Magnitude).toBeLessThan(1e-6)
		expect(CFrame.new(1, 2, 3).Position).toBe(at)
	end)

	test("TweenInfo has Roblox's defaults, and its typeof", function()
		local info = TweenInfo.new()
		expect(info.Time).toBe(1)
		expect(info.EasingStyle).toBe(Enum.EasingStyle.Quad)
		expect(info.EasingDirection).toBe(Enum.EasingDirection.Out)
		expect(info.RepeatCount).toBe(0)
		expect(info.Reverses).toBe(false)
		expect(info.DelayTime).toBe(0)
		expect(datatypes.typeof(info)).toBe("TweenInfo")
		expect(datatypes.typeof({ Time = 1 })).toBeNil()
		-- a strict class, as sleitnick's Signal's Connection is: reading an unknown key of it throws
		local Connection = {}
		Connection.__index = Connection
		setmetatable(Connection, {
			__index = function(_, key)
				error(`Attempt to get Connection::{key} (not a valid member)`, 2)
			end,
		})
		expect(datatypes.typeof(setmetatable({}, Connection))).toBeNil()
	end)

	test("RaycastParams, OverlapParams and DockWidgetPluginGuiInfo have Roblox's defaults, and their typeof", function()
		local params = datatypes.globals.RaycastParams.new()
		expect(params.FilterType).toBe(Enum.RaycastFilterType.Exclude)
		expect(params.FilterDescendantsInstances).toEqual({})
		expect(params.CollisionGroup).toBe("Default")
		expect(datatypes.typeof(params)).toBe("RaycastParams")
		expect({ params.IgnoreWater, params.Margin, params.SizeGradient } :: { any }).toEqual(
			{ false, 0, 0 } :: { any }
		)
		local folder = Instance.new("Folder")
		params.IncludeInstances = { folder }
		expect(params.IncludeInstances).toEqual({ folder })
		expect(tostring(params)).toBe("RaycastParams")
		expect(function()
			(params :: any).MaxParts = 1
		end).toThrow("MaxParts is not a valid member of RaycastParams")
		expect(datatypes.typeof(datatypes.globals.OverlapParams.new())).toBe("OverlapParams")
		local Info = datatypes.globals.DockWidgetPluginGuiInfo
		local info = Info.new()
		expect(info.InitialDockState).toBe(Enum.InitialDockState.Right)
		expect(info.InitialEnabled).toBe(false)
		expect(info.MinWidth).toBe(0)
		expect(datatypes.typeof(info)).toBe("DockWidgetPluginGuiInfo")
		local float = Info.new(Enum.InitialDockState.Float, true, true, 300, 200, 150, 100)
		expect({ float.FloatingXSize, float.FloatingYSize, float.MinWidth, float.MinHeight }).toEqual({
			300,
			200,
			150,
			100,
		})
		expect(float.InitialEnabledShouldOverrideRestore).toBe(true)
		expect(function()
			(float :: any).MinWidth = 1
		end).toThrow()
	end)

	test("Enum hands out one item for each name, in its lists too", function()
		local Enums = datatypes.globals.Enum
		expect(Enums.Material).toBe(Enums.Material)
		expect(tostring(Enums.Material)).toBe(tostring(Enum.Material))
		expect(Enums.Material.Plastic).toBe(Enum.Material.Plastic)
		expect(table.find(Enums.Material:GetEnumItems(), Enum.Material.Plastic)).never.toBeNil()
	end)
end)
