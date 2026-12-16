--!strict
-- A module for the test generator's specs that takes an interface: a record of functions.
local Notify = {}

export type Sender = {
	send: (self: Sender, text: string) -> boolean,
	retries: (self: Sender) -> number,
	name: string,
}

function Notify.shout(sender: Sender, text: string): boolean
	return sender:send(string.upper(text))
end

function Notify.announce(sender: Sender, text: string)
	sender:send(`An announcement for everyone on this server, from the moderators of the game: {text}`)
end

return Notify
