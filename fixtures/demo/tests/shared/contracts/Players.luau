--!strict
-- The Players contract: joining, spawning and leaving as a unit-spec stage promises them
-- (packages/backstage/src/builtins/Players.luau). It needs an engine that can add players,
-- so only stages run it for now (tests/backstage/contracts.spec.luau); an end-to-end run can hold Studio to it later.

export type Engine = {
	game: any,
	Instance: any,
	advance: (seconds: number) -> (),
	join: (userId: number?) -> any,
	leave: (player: any) -> (),
	spawn: (player: any) -> any,
	defer: (callback: () -> ()) -> (), -- the engine's task.defer
}

local SETTLE = 1 / 30

return function(test: any, expect: any, engine: () -> Engine)
	test("Players: a join fires PlayerAdded and the player is found", function()
		local e = engine()
		local players = e.game:GetService("Players")
		local added = {}
		players.PlayerAdded:Connect(function(player: any)
			table.insert(added, player)
		end)
		local player = e.join(7)
		e.advance(SETTLE)
		expect(added).toEqual({ player })
		expect(player.UserId).toBe(7)
		expect(players:GetPlayers()).toEqual({ player })
		expect(players:GetPlayerByUserId(7)).toBe(player)
		expect(player:FindFirstChildOfClass("PlayerGui")).never.toBeNil()
		expect(player:FindFirstChildOfClass("Backpack")).never.toBeNil()
	end)

	test("Players: a spawn gives a character at full health in Workspace and fires CharacterAdded", function()
		local e = engine()
		local player = e.join()
		local characters = {}
		player.CharacterAdded:Connect(function(character: any)
			table.insert(characters, character)
		end)
		local character = e.spawn(player)
		e.advance(SETTLE)
		expect(characters).toEqual({ character })
		expect(player.Character).toBe(character)
		expect(character.Parent).toBe(e.game:GetService("Workspace"))
		expect(character:FindFirstChildOfClass("Humanoid").Health).toBe(100)
		expect(character.PrimaryPart).toBe(character:FindFirstChild("HumanoidRootPart"))
		expect(e.game:GetService("Players"):GetPlayerFromCharacter(character)).toBe(player)
	end)

	test("Players: a leave fires PlayerRemoving, and the player is out before work it defers runs", function()
		local e = engine()
		local players = e.game:GetService("Players")
		local player = e.join()
		local character = e.spawn(player)
		local removing, listed = nil, nil
		players.PlayerRemoving:Connect(function(leaving: any)
			removing = leaving
			e.defer(function()
				listed = #players:GetPlayers()
			end)
		end)
		e.leave(player)
		e.advance(SETTLE)
		expect(removing).toBe(player)
		expect(listed).toBe(0)
		expect(player.Parent).toBeNil()
		expect(character.Parent).toBeNil()
		expect(players:GetPlayerByUserId(player.UserId)).toBeNil()
		expect(players:GetPlayerFromCharacter(character)).toBeNil()
	end)

	test("Players: a player taken out of Players by code fires PlayerRemoving", function()
		local e = engine()
		local players = e.game:GetService("Players")
		local player = e.join()
		local removing = nil
		players.PlayerRemoving:Connect(function(leaving: any)
			removing = leaving
		end)
		player.Parent = nil
		e.advance(SETTLE)
		expect(removing).toBe(player)
		expect(players:GetPlayers()).toEqual({})
	end)

	test(
		"Players: a spawn copies StarterCharacterScripts into the character and StarterPack into the Backpack",
		function()
			local e = engine()
			local characterScripts = e.Instance.new("StarterCharacterScripts")
			e.Instance.new("Script", characterScripts).Name = "Health"
			characterScripts.Parent = e.game:GetService("StarterPlayer")
			e.Instance.new("Tool", e.game:GetService("StarterPack")).Name = "Sword"
			local player = e.join()
			local character = e.spawn(player)
			local backpack = player:FindFirstChildOfClass("Backpack")
			expect(character:FindFirstChild("Health")).never.toBeNil()
			expect(backpack:FindFirstChild("Sword")).never.toBeNil()
			e.spawn(player)
			-- a respawn starts the Backpack over: one Sword, never two
			expect(#player:FindFirstChildOfClass("Backpack"):GetChildren()).toBe(1)
		end
	)

	test("Players: LoadCharacter copies the StarterGui's screens that reset, and keeps the rest", function()
		local e = engine()
		local starterGui = e.game:GetService("StarterGui")
		local kept = e.Instance.new("ScreenGui")
		kept.Name = "Kept"
		kept.ResetOnSpawn = false
		kept.Parent = starterGui
		local reset = e.Instance.new("ScreenGui")
		reset.Name = "Reset"
		reset.Parent = starterGui
		local player = e.join()
		local gui = player:FindFirstChildOfClass("PlayerGui")
		local before = { kept = gui:FindFirstChild("Kept"), reset = gui:FindFirstChild("Reset") }
		player:LoadCharacter()
		e.advance(SETTLE)
		expect(player.Character).never.toBeNil()
		expect(gui:FindFirstChild("Kept")).toBe(before.kept)
		expect(gui:FindFirstChild("Reset")).never.toBe(before.reset)
		expect(gui:FindFirstChild("Reset")).never.toBeNil()
	end)
end
