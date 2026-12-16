--!strict
-- The engine of one stage: its DataModel (built from the project's sourcemap as Lune instances),
-- its signals and the membrane code sees it through, on its cloud's clock. The built-ins (builtins/) stand
-- in for services on top of it.

local roblox: any = require("@lune/roblox")
local Cloud = require("./cloud")
local Membrane = require("./membrane")
local Scheduler = require("./scheduler")
local Signal = require("./signal")
local instances = require("./instances")

local engine = {}

export type Side = "server" | "client"

export type Peer = { engine: Engine, player: any }

export type Engine = {
	side: Side,
	game: any, -- the DataModel, a Lune instance
	tree: instances.Tree,
	cloud: Cloud.Cloud,
	membrane: Membrane.Membrane,
	scheduler: Scheduler.Scheduler,
	hub: Signal.Hub,
	frames: { (dt: number) -> () }, -- run each frame, in order
	-- The stages this one's remotes reach: a client's server, a server's clients, each with the
	-- client's Player in the server stage.
	link: { server: Peer?, clients: { Peer } },
	closing: { () -> () }, -- run by stage:close
	output: { { kind: string, text: string } }, -- what the stage's code printed, for stage:output
	service: (name: string) -> any, -- a service's proxy
	builtin: (class: string, methods: { [string]: Membrane.Method }) -> (),
	-- Fires ScriptContext.Error for an error in one of this stage's threads (Scheduler.Owner).
	failed: (problem: any, thread: thread) -> (),
	reporting: boolean,
}

-- Lune's coroutine error ("runtime error: <message>\nstack traceback:...") as Roblox gives it.
local function messageOf(problem: any): string
	local text = tostring(problem)
	return string.match(text, "^runtime error: (.-)\nstack traceback:") or text
end

-- `behavior` is the place's Workspace.SignalBehavior ("Immediate", "Deferred"), or nil for Roblox's default.
function engine.new(root: instances.Node, side: Side, behavior: string?, cloud: Cloud.Cloud): Engine
	local tree = instances.new(root)
	local game = tree.game
	-- What a live server reads where Lune has no value: a JobId of its own and an unpublished place.
	game.JobId = string.format("%08x-0000-4000-8000-%012x", math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
	game.PlaceId = 0
	local workspace = game:GetService("Workspace")
	if behavior then
		workspace.SignalBehavior = roblox.Enum.SignalBehavior[behavior]
	end
	-- Filled in below: the scheduler marks this stage's threads with it.
	local self: Engine = {} :: any
	local scheduler = cloud.scheduler.as(self)
	local hub = Signal.hub(scheduler, function()
		return workspace.SignalBehavior == roblox.Enum.SignalBehavior.Immediate
	end)
	local membrane = Membrane.new(game, hub, scheduler)
	local fields: { [string]: any } = {
		side = side,
		game = game,
		tree = tree,
		cloud = cloud,
		membrane = membrane,
		scheduler = scheduler,
		hub = hub,
		frames = {},
		link = { clients = {} },
		closing = {},
		output = {},
		service = function(name: string): any
			return membrane.wrap(game:GetService(name))
		end,
		builtin = function(class: string, methods: { [string]: Membrane.Method })
			local into = membrane.builtins[class] or {}
			membrane.builtins[class] = into
			for name, method in methods do
				into[name] = method
			end
		end,
		-- As Roblox reports it: scripts by their full name in the message ("ServerScriptService.Shop:3:
		-- no stock") and the trace ("ServerScriptService.Shop, line 3 - function buy"), `script`
		-- the innermost script in the trace. Frames outside the stage's scripts are left out.
		failed = function(problem: any, thread: thread)
			local message, trace, script = messageOf(problem), {}, nil
			for line in string.gmatch(debug.traceback(thread), "[^\n]+") do
				local file, at, rest = string.match(line, "^(.-):(%d+)(.*)$")
				local found = if file then tree.scriptOf(file) else nil
				if found then
					script = script or found
					local named = if rest ~= "" then ` -{rest}` else ""
					table.insert(trace, `{found:GetFullName()}, line {at}{named}\n`)
				end
			end
			local file, rest = string.match(message, "^(.-)(:%d+: .*)$")
			local found = if file then tree.scriptOf(file) else nil
			if found then
				message = found:GetFullName() .. rest
			end
			self.reporting = true
			membrane.fire(game:GetService("ScriptContext"), "Error", message, table.concat(trace), script)
			self.reporting = false
		end,
		reporting = false,
	}
	for key, value in fields do
		(self :: any)[key] = value
	end
	table.insert(cloud.frames, self.frames)
	return self
end

return engine
