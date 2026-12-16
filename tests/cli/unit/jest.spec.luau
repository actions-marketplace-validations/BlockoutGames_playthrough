--!strict
-- The Jest-Lua fixture (fixtures/jest) through the unit runner: specs that require by instance
-- and return nothing, with Rojo's sourcemap of the fixture.
local Playthrough = require("../../../packages/runtime/src")
local backstage = require("../../../packages/backstage/src")
local place = require("../../../packages/cli/src/studio/place")
local unit = require("../../../packages/cli/src/unit/run")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "fixtures/jest/src/Shared/__tests__"

local function statuses(results: { any }): { [string]: string }
	local out = {}
	for _, file in results do
		expect(file.error).toBeNil()
		for _, result in file.tests do
			out[result.name] = result.status
		end
	end
	return out
end

return Playthrough.spec(function()
	test("Jest-Lua specs run unchanged: requires by instance, each, todo, mocks and spies", function()
		local tree = backstage.instances.new(place.sourcemap("fixtures/jest/default.project.json", "rojo"))
		local results = unit.run({
			{ file = `{ROOT}/Price.spec.lua`, path = {} },
			{ file = `{ROOT}/Spies.test.lua`, path = {} },
		}, { runtime = "packages/runtime/src", tree = tree })
		expect(statuses(results)).toEqual({
			["Price › adds tax"] = "passed",
			["Price › adds tax (2)"] = "passed",
			["Price › doubles 1 to 2"] = "passed",
			["Price › doubles 2 to 4"] = "passed",
			["Price › formats with a callback"] = "passed",
			["Price › matches objects"] = "passed",
			["Price › refunds"] = "skipped",
			["spies › spyOn records calls and keeps the original"] = "passed",
			["spies › a small amount › doubles"] = "passed",
			["spies › a large amount › doubles"] = "passed",
		})
	end)

	test("game modules run on Lune's datatypes and instances, and follow Jest's fake timers", function()
		local tree = backstage.instances.new(place.sourcemap("fixtures/jest/default.project.json", "rojo"))
		local results = unit.run({
			{ file = `{ROOT}/Spawner.spec.lua`, path = {} },
			{ file = `{ROOT}/Cooldown.spec.lua`, path = {} },
		}, { runtime = "packages/runtime/src", tree = tree })
		expect(statuses(results)).toEqual({
			["Spawner › finds the point ahead with Vector3 and CFrame math"] = "passed",
			["Spawner › faces a target as Roblox's CFrame.lookAt does"] = "passed",
			["Spawner › builds an instance tree with attributes in the Workspace"] = "passed",
			["Cooldown › recharges after its delay, without waiting"] = "passed",
			["Cooldown › runs every pending timer at once"] = "passed",
		})
	end)

	test("without a sourcemap, script says why", function()
		local results = unit.run(
			{ { file = `{ROOT}/Price.spec.lua`, path = {} } },
			{ runtime = "packages/runtime/src", treeProblem = "rojo is not installed" }
		)
		expect(results[1].error).toContain("rojo is not installed")
	end)

	test("the instance tree: names, parents, children and services", function()
		local tree = backstage.instances.new({
			name = "Game",
			className = "DataModel",
			children = {
				{
					name = "ReplicatedStorage",
					className = "ReplicatedStorage",
					children = { { name = "M", className = "ModuleScript", filePaths = { "src/M.luau" } } },
				},
			},
		})
		local module = tree.scriptOf("src/M.luau") :: any
		expect(module.Name).toBe("M")
		expect(module.Parent).toBe(tree.game:GetService("ReplicatedStorage"))
		expect(module:GetFullName()).toBe("ReplicatedStorage.M")
		expect(module.Parent:FindFirstChild("Nope")).toBeNil()
		expect(#tree.game.ReplicatedStorage:GetChildren()).toBe(1)
		expect(tree.fileOf(module)).toBe("src/M.luau")
		-- As in Roblox, an unknown member is an error, not nil.
		expect(function()
			return module.Parent.Nope
		end).toThrow("Nope is not a valid member")
	end)
end)
