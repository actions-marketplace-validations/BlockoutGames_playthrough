--!strict
-- Records remote events on one side of the session: what clients send the server (on the
-- server) or what the server sends a client (on that client), for `session:remoteEvents` and
-- `client:remoteEvents`. Times are the server's clock (workspace:GetServerTimeNow), which every
-- side shares, so a test can ask for what happened since it started.
--
-- Roblox queues an event fired before anything listens and hands the queue to the first
-- listener. So the recorder starts only once the session is ready (the game's own scripts have
-- connected by then), and listens to a remote added later only after LATE_DELAY seconds: it
-- never takes queued events from the game.
--
-- Not in Shared/: it uses the engine. Used by the server and the client harness alike.

local Network = {}

local LATE_DELAY = 1
local MAX_EVENTS = 2000

export type Event = {
	remote: string, -- the remote's Name
	path: string, -- its full name: "ReplicatedStorage.Remotes.Buy"
	client: number?, -- on the server: which client sent it
	args: { any },
	at: number, -- server time when it arrived
}

export type Recorder = {
	events: { Event },
}

local function isRemoteEvent(instance: Instance): boolean
	return instance:IsA("RemoteEvent") or instance:IsA("UnreliableRemoteEvent")
end

-- Starts recording. `connect` returns the remote's signal to listen to (OnServerEvent or
-- OnClientEvent); `describe` turns the signal's arguments into who sent it and the arguments.
function Network.record(
	skip: Instance,
	signalOf: (remote: Instance) -> RBXScriptSignal,
	describe: (...any) -> (number?, { any })
): Recorder
	local events: { Event } = {}
	local watched: { [Instance]: boolean } = {}

	local function watch(remote: Instance)
		if watched[remote] or remote == skip or remote.Parent == nil then
			return
		end
		watched[remote] = true
		signalOf(remote):Connect(function(...)
			if #events >= MAX_EVENTS then
				return
			end
			local client, args = describe(...)
			-- table.pack's count: `args` is only the arguments, so toEqual({ "sword" }) holds
			local packed: any = args
			packed.n = nil
			table.insert(events, {
				remote = remote.Name,
				path = remote:GetFullName(),
				client = client,
				args = args,
				at = workspace:GetServerTimeNow(),
			})
		end)
	end

	local ok, descendants = pcall(game.GetDescendants, game)
	local found: { Instance } = if ok then descendants else {}
	for _, instance in found do
		if isRemoteEvent(instance) then
			watch(instance)
		end
	end
	game.DescendantAdded:Connect(function(instance)
		if isRemoteEvent(instance) then
			task.delay(LATE_DELAY, watch, instance)
		end
	end)

	return { events = events }
end

-- The events at or after `since` whose remote is called `name` (its Name, which is the dotted
-- name for a Remo remote, or full path), or all.
function Network.filter(events: { Event }, since: number, name: string?): { Event }
	local found = {}
	for _, event in events do
		if event.at >= since and (name == nil or event.remote == name or event.path == name) then
			table.insert(found, event)
		end
	end
	return found
end

-- The remote a test names, by full path ("ReplicatedStorage.Remotes.Buy") or by a Name only one
-- remote in the game has. Remo's names ("shop.buy") are such Names: Remo (littensy/remo) makes
-- one remote per declared remote, named with its whole dotted path, in a flat Configuration
-- called "container" inside the Remo module. `root` is for Lune specs; the game by default.
function Network.find(name: string, className: string?, root: Instance?): Instance
	local matches = {}
	local scope: Instance = root or game
	local ok, descendants = pcall(scope.GetDescendants, scope)
	local list: { Instance } = if ok then descendants else {}
	for _, instance in list do
		local kind = if className then instance:IsA(className) else isRemoteEvent(instance)
		if kind and (instance.Name == name or instance:GetFullName() == name) then
			table.insert(matches, instance)
		end
	end
	if #matches == 0 then
		error(`no {className or "RemoteEvent"} named {string.format("%q", name)}`, 0)
	elseif #matches > 1 then
		local paths = {}
		for _, instance in matches do
			table.insert(paths, instance:GetFullName())
		end
		error(
			`{#matches} remotes are named {string.format("%q", name)}; use the full path: {table.concat(paths, ", ")}`,
			0
		)
	end
	return matches[1]
end

return Network
