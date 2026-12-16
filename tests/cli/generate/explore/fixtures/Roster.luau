--!strict
-- A module for the test generator's specs that takes players: typed so, named so and used as one,
-- a character, and a class the engine makes.
local Players: any = game:GetService("Players")

local Roster = {}

function Roster.name(player: Player): string
	return player.Name
end

function Roster.id(plr): number
	return plr.UserId
end

function Roster.owner(who): string
	return `{who.DisplayName} owns it`
end

function Roster.root(player: Player): string?
	local character = player.Character
	return if character and character.PrimaryPart then character.PrimaryPart.Name else nil
end

function Roster.health(character: Model): number
	return (character:FindFirstChildOfClass("Humanoid") :: any).Health
end

function Roster.label(part: Part): string
	return part.ClassName
end

function Roster.count(): number
	return #Players:GetPlayers()
end

return Roster
