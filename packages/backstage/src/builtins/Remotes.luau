--!strict
-- Remotes and bindables. Keeps: BindableEvent:Fire fires Event; BindableFunction:Invoke calls
-- OnInvoke and returns what it returns. Between a server stage and its client stages
-- (backstage({ side = "client", server = serverStage })), RemoteEvent and UnreliableRemoteEvent
-- FireServer, FireClient and FireAllClients fire OnServerEvent (with the client's Player) or
-- OnClientEvent on the remote at the same path in the other stage, at the next advance; and
-- RemoteFunction:InvokeServer runs the server's OnServerInvoke there and yields for its answer
-- (on the spec's own thread it advances the clock until the answer comes). Arguments cross as
-- Roblox copies them: tables copied without metatables, Instances as the other stage's at the
-- same path (nil if it has none), functions as nil. With no stage on the other side the calls
-- go nowhere, so a stub spies on them; a spec plays that side with stage:fire or stage:callback.
-- Does not claim replication (each stage makes its own remotes, as its code or the sourcemap
-- does), InvokeClient, Roblox's size limits or an unreliable remote's drops.

local Engine = require("../engine")

local INVOKE_LIMIT = 60 -- seconds a spec's own thread waits for an answer before giving up

-- The names from the DataModel down to `real`.
local function pathOf(real: any): { string }
	local names = {}
	while real and real.Parent do
		table.insert(names, 1, real.Name)
		real = real.Parent
	end
	return names
end

-- `real`'s counterpart in `engine`'s stage, as a proxy there, or nil.
local function counterpart(real: any, engine: Engine.Engine): any?
	local found = engine.game
	for _, name in pathOf(real) do
		found = found:FindFirstChild(name)
		if found == nil then
			return nil
		end
	end
	return engine.membrane.wrap(found)
end

-- `value` as the other stage receives it.
local function cross(value: any, from: Engine.Engine, to: Engine.Engine): any
	local real = from.membrane.real(value)
	if real then
		return counterpart(real, to)
	elseif type(value) == "function" then
		return nil
	elseif type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, item in value do
		copy[cross(key, from, to)] = cross(item, from, to)
	end
	return copy
end

local function crossAll(from: Engine.Engine, to: Engine.Engine, ...: any): { n: number, [number]: any }
	local values = table.pack(...)
	for index = 1, values.n do
		values[index] = cross(values[index], from, to)
	end
	return values
end

return function(engine: Engine.Engine)
	local membrane, scheduler = engine.membrane, engine.scheduler
	local server = engine.side == "server"

	local function from(side: boolean, method: string)
		if not side then
			error(`{method} can only be called from the {if server then "client" else "server"}`, 3)
		end
	end
	-- The remote in `peer`'s stage, which must have it.
	local function there(remote: any, peer: Engine.Peer): any
		local found = counterpart(membrane.real(remote), peer.engine)
		if found == nil then
			error(
				`{remote:GetFullName()} is not in the {peer.engine.side} stage: a stage does not replicate, so make it there too`,
				4
			)
		end
		return found
	end
	local function toClient(remote: any, peer: Engine.Peer, ...: any)
		local target = there(remote, peer)
		local args = crossAll(engine, peer.engine, ...)
		scheduler.task.delay(0, function()
			peer.engine.membrane.fire(target, "OnClientEvent", table.unpack(args, 1, args.n))
		end)
	end
	local function peerOf(player: any): Engine.Peer?
		for _, peer in engine.link.clients do
			if peer.player == player then
				return peer
			end
		end
		return nil
	end

	local remote = {
		FireServer = function(self: any, ...: any)
			from(not server, "FireServer")
			local peer = engine.link.server
			if peer then
				local target = there(self, peer)
				local args = crossAll(engine, peer.engine, ...)
				scheduler.task.delay(0, function()
					peer.engine.membrane.fire(target, "OnServerEvent", peer.player, table.unpack(args, 1, args.n))
				end)
			end
		end,
		FireClient = function(self: any, player: any, ...: any)
			from(server, "FireClient")
			local peer = peerOf(player)
			if peer then
				toClient(self, peer, ...)
			end
		end,
		FireAllClients = function(self: any, ...: any)
			from(server, "FireAllClients")
			for _, peer in engine.link.clients do
				toClient(self, peer, ...)
			end
		end,
	}
	engine.builtin("RemoteEvent", remote)
	engine.builtin("UnreliableRemoteEvent", remote)

	engine.builtin("RemoteFunction", {
		InvokeServer = function(self: any, ...: any): ...any
			from(not server, "InvokeServer")
			local peer = engine.link.server
			if peer == nil then
				error("InvokeServer has no server stage: give this stage one, or stage:stub it", 2)
			end
			local target = there(self, peer)
			local args = crossAll(engine, peer.engine, ...)
			local answer: { n: number, [number]: any }?, problem = nil, nil
			local waiting = coroutine.running()
			local owned = scheduler.owns(waiting)
			scheduler.task.delay(0, function()
				local ok, result = pcall(function(): any
					local callback = peer.engine.membrane.callback(target, "OnServerInvoke")
					if callback == nil then
						error(`{target:GetFullName()} has no OnServerInvoke`, 0)
					end
					return table.pack(callback(peer.player, table.unpack(args, 1, args.n)))
				end)
				-- The server's error is the client's, as Roblox passes it back.
				answer = if ok then crossAll(peer.engine, engine, table.unpack(result, 1, result.n)) else { n = 0 }
				problem = if ok then nil else result
				if owned then
					scheduler.resume(waiting)
				end
			end)
			if owned then
				scheduler.suspend("InvokeServer")
			else
				local waited = 0
				while answer == nil and waited < INVOKE_LIMIT do
					scheduler.advance(scheduler.frameTime)
					waited += scheduler.frameTime
				end
			end
			local got = assert(answer, `InvokeServer got no answer in {INVOKE_LIMIT} seconds`)
			if problem ~= nil then
				error(problem, 2)
			end
			return table.unpack(got, 1, got.n)
		end,
	})

	engine.builtin("BindableEvent", {
		Fire = function(bindable: any, ...: any)
			membrane.fire(bindable, "Event", ...)
		end,
	})
	engine.builtin("BindableFunction", {
		Invoke = function(bindable: any, ...: any): ...any
			local callback = membrane.callback(bindable, "OnInvoke")
			if callback == nil then
				error(`{bindable:GetFullName()} has no OnInvoke`, 2)
			end
			return callback(...)
		end,
	})
end
