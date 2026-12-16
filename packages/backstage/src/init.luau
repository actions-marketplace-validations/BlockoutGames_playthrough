--!strict
-- Backstage: a small Roblox engine in Lune, for unit specs. One stage is one side of one game
-- (a server, or a client with its LocalPlayer): its own DataModel built from the project's
-- sourcemap and its own module cache, on a cloud (cloud.luau) whose clock, scheduler and stores
-- it may share with other stages. Shapes come from Roblox's reflection
-- (membrane.luau); behaviour is the short list in builtins/; any other engine method errors
-- until the spec stubs it. Playthrough makes stages for its specs (Playthrough.backstage); what
-- Backstage needs from its host, the host passes in (Context, Mock, Timers).
--
--   local stage = Playthrough.backstage({ side = "client" })
--   stage:mock("src/client/Controllers/SoundController.luau", { play = function() end })
--   local Effects = stage:require("src/client/Controllers/EffectsController.luau")
--   stage:advance(1)

local roblox: any = require("@lune/roblox")
local Cloud = require("@self/cloud")
local Engine = require("@self/engine")
local datatypes = require("@self/datatypes")
local datetime = require("@self/datetime")
local instances = require("@self/instances")
local reflection = require("@self/reflection")

local backstage = {}

export type Tree = instances.Tree
export type Node = instances.Node

-- The project code a stage runs, loaded by the host: Roblox's require by path and by instance.
export type Modules = {
	require: (path: string) -> any,
	-- Every later require of `path` returns `value`; returns what puts the previous one back.
	mock: (path: any, value: any) -> () -> (),
	-- Each module loaded so far, once: its file, or a ModuleScript made at run time by its full name.
	loaded: () -> { string },
}

-- What the host gives every stage.
export type Context = {
	tree: Tree?, -- the project's tree: each stage builds its own DataModel from its root
	-- A loader of project code that sees `tree` as `script` and `game`, with `environment` as its
	-- globals (the stage's Instance, task, print...).
	modules: (tree: Tree, environment: { [string]: any }) -> Modules,
	DataStores: any, -- the DataStores module a new cloud keeps its stores in (cloud.luau)
}

export type Options = {
	side: Engine.Side?,
	userId: number?,
	signals: ("immediate" | "deferred")?,
	cloud: Cloud.Cloud?,
	server: any, -- a server stage, for a client stage whose remotes reach it
	plugin: boolean?, -- give code the `plugin` global, as Studio gives a plugin's scripts
	frameRate: number?, -- the frames a second of the stage's own cloud: 60 by default
	now: any, -- the moment the stage's own cloud's clock starts at: a DateTime or a Unix time
}

export type Stats = {
	connections: number, -- connected
	threads: number, -- waiting
	timers: number, -- delays and deferred threads pending
	instances: number, -- in the game
	detached: number, -- made by code, out of the game and not destroyed, while still held
	requires: { string }, -- the modules required, each once: its file (a module made at run time: its full name)
	writes: number, -- properties code wrote
	writesBy: { [string]: number }, -- those writes by "Class.Property"
	made: { [string]: number }, -- instances code made (Instance.new, Clone), by class
}

local OPTIONS = {
	side = true,
	userId = true,
	signals = true,
	cloud = true,
	server = true,
	plugin = true,
	frameRate = true,
	now = true,
}
-- The key a stage keeps its engine and Players under, for a client stage joining a server one.
-- On the stage itself, not in a weak table here: a stub that refers to its stage would make such
-- a table's value refer to its key, and weak keys alone would then keep every stage for the run.
local INTERNALS = table.freeze({})
local EMPTY: instances.Node = { name = "Game", className = "DataModel", children = {} }

local function noop() end

-- A stage for `context` (the host's), with the mocks of the runtime the spec loaded (`Mock`),
-- so expect's call matchers know the stubs.
-- `Timers` is the spec's fake timers module: while they are on, they drive this stage's clock.
function backstage.new(context: Context, given: Options?, Mock: any, Timers: any): any
	local options: Options = given or {}
	for key in options :: any do
		if not OPTIONS[key] then
			error(`backstage(): unknown option {key}`, 3)
		end
	end
	local side: Engine.Side = options.side or "server"
	assert(side == "server" or side == "client", `backstage(): side is "server" or "client", not {side}`)
	assert(options.userId == nil or side == "client", 'backstage(): userId is for side = "client"')
	assert(options.cloud == nil or Cloud.is(options.cloud), "backstage(): cloud is a Playthrough.cloud()")
	local host = if type(options.server) == "table" then options.server[INTERNALS] else nil
	if options.server ~= nil then
		assert(host and host.engine.side == "server", "backstage(): server is a server stage")
		assert(side == "client", 'backstage(): server is for side = "client"')
		assert(options.cloud == nil, "backstage(): a client stage is on its server's cloud")
	end
	assert(
		options.frameRate == nil or (host == nil and options.cloud == nil),
		"backstage(): frameRate is the cloud's: give it to Playthrough.cloud({ frameRate = ... })"
	)
	assert(
		options.now == nil or (host == nil and options.cloud == nil),
		"backstage(): now is the cloud's: give it to Playthrough.cloud({ now = ... })"
	)
	local cloud = if host
		then host.engine.cloud
		else options.cloud or Cloud.new(context.DataStores, options.frameRate, options.now)
	local behavior = if options.signals == "immediate"
		then "Immediate"
		elseif options.signals == "deferred" then "Deferred"
		else context.tree and context.tree.signalBehavior
	local engine = Engine.new(if context.tree then context.tree.root else EMPTY, side, behavior, cloud)
	local membrane, scheduler = engine.membrane, engine.scheduler

	local api: { [string]: any } = {}
	for _, install in
		{
			require("@self/builtins/DataModel"),
			require("@self/builtins/Players"),
			require("@self/builtins/RunService"),
			require("@self/builtins/Remotes"),
			require("@self/builtins/HttpService"),
			require("@self/builtins/CollectionService"),
			require("@self/builtins/TweenService"),
			require("@self/builtins/WorldRoot").install,
			require("@self/builtins/PVInstance"),
			require("@self/builtins/DataStoreService"),
			require("@self/builtins/MessagingService"),
			require("@self/builtins/MemoryStoreService"),
			require("@self/builtins/MarketplaceService"),
			require("@self/builtins/Plugin"),
			require("@self/builtins/TextBox"),
			require("@self/builtins/Settings"),
			require("@self/builtins/Client"),
			require("@self/builtins/Sound"),
		} :: { (Engine.Engine) -> any }
	do
		for name, value in install(engine) or {} do
			api[name] = value
		end
	end

	local function stageTypeof(value: any): string
		if membrane.real(value) then
			return "Instance"
		end
		return engine.hub.kind(value) or datatypes.typeof(value) or typeof(value)
	end

	local Instance = table.freeze({
		new = function(className: string, parent: any?): any
			local created, real = pcall(roblox.Instance.new, className)
			if not created and #reflection.lineage(className) > 0 then
				error(
					`{className} is newer than Lune's reflection database, so a stage cannot make one: stage:mock the module that makes it, or test this at the integration level`,
					2
				)
			elseif not created then
				error(`Unable to create an Instance of type "{className}"`, 0)
			end
			membrane.made(real)
			local made = membrane.wrap(real)
			if parent ~= nil then
				made.Parent = parent
			end
			return made
		end,
		-- A copy of the instance alone: Roblox copies no children.
		fromExisting = function(instance: any): any
			local copy = assert(membrane.real(instance), "Instance.fromExisting takes an Instance"):Clone()
			copy:ClearAllChildren()
			membrane.made(copy)
			return membrane.wrap(copy)
		end,
	})

	local tree = engine.tree
	local game = membrane.wrap(engine.game)
	local plugin = if options.plugin then membrane.wrap(roblox.Instance.new("Plugin")) else nil
	-- settings(): Studio's GlobalSettings, with the Network settings a script may change.
	local globalSettings = roblox.Instance.new("GlobalSettings")
	roblox.Instance.new("NetworkSettings").Parent = globalSettings
	globalSettings:FindFirstChildOfClass("NetworkSettings").Name = "Network"
	if options.plugin then
		-- and settings().Studio, as Studio gives a plugin: its Theme (stub StudioTheme's GetColor)
		-- and ThemeChanged to fire.
		local studio = roblox.Instance.new("Studio")
		studio.Name = "Studio"
		studio.Theme = roblox.Instance.new("StudioTheme")
		studio.Parent = globalSettings
	end
	local wrappedSettings = membrane.wrap(globalSettings)
	local function writer(kind: string): (...any) -> ()
		return function(...: any)
			local parts = table.pack(...)
			for index = 1, parts.n do
				parts[index] = tostring(parts[index])
			end
			table.insert(engine.output, { kind = kind, text = table.concat(parts :: any, " ", 1, parts.n) })
		end
	end
	-- The stage's own globals over the datatypes and Enum its code sees (datatypes.stageGlobals).
	local function withStageGlobals(environment: { [string]: any }): { [string]: any }
		for name, value in datatypes.stageGlobals do
			if environment[name] == nil then
				environment[name] = value
			end
		end
		return environment
	end

	local modules = context.modules(
		{
			game = game,
			scriptOf = function(file: string): any?
				local found = tree.scriptOf(file)
				return if found then membrane.wrap(found) else nil
			end,
			fileOf = function(instance: any): string?
				local real = membrane.real(instance)
				return if real then tree.fileOf(real) else nil
			end,
			nameOf = function(instance: any): string?
				return if membrane.real(instance) then instance.Name else nil
			end,
			copied = tree.copied,
			sourceOf = function(instance: any): (string?, string?)
				local real = membrane.real(instance)
				if real and real:IsA("ModuleScript") and real.Source ~= "" then
					return real:GetFullName(), real.Source
				end
				return nil, nil
			end,
			root = tree.root,
		},
		withStageGlobals({
			Instance = Instance,
			typeof = stageTypeof,
			print = writer("print"),
			warn = writer("warn"),
			task = scheduler.task,
			os = scheduler.os,
			DateTime = datetime.new(scheduler.unixTime),
			tick = scheduler.unixTime,
			time = scheduler.now,
			elapsedTime = scheduler.now,
			shared = {},
			plugin = plugin,
			settings = function(): any
				return wrappedSettings
			end,
			UserSettings = api.UserSettings,
			debug = setmetatable({
				profilebegin = noop,
				profileend = noop,
				setmemorycategory = noop,
				resetmemorycategory = noop,
			}, { __index = debug }),
		})
	)

	-- The end of every stage call that drives the engine: deferred work runs, and an error a stage
	-- thread raised meanwhile is raised here.
	local function finish()
		scheduler.flush()
		scheduler.raise()
	end

	local function realOf(instance: any, call: string): any
		local real = membrane.real(instance)
		if real == nil then
			error(`stage:{call} takes an Instance of this stage, got {stageTypeof(instance)}`, 3)
		end
		return real
	end

	local self = {}
	self.game = game
	self.Instance = Instance
	self.plugin = plugin
	self.settings = wrappedSettings
	self.UserSettings = api.UserSettings -- as the stage's code calls it: stage.UserSettings().GameSettings
	self.Enum = datatypes.stageGlobals.Enum
	-- typeof as the stage's code sees it: in the spec's Lune a stage instance is a table.
	self.typeof = stageTypeof
	-- The stage's task library, for a spec to run code as the engine would: a service's loop in a
	-- thread of its own (`stage.task.spawn(Service.start)`). spawn and wait end as a stage call
	-- does (deferred work runs, a stage thread's error is raised); defer and delay only queue.
	local function finishing(run: (...any) -> ...any): (...any) -> ...any
		return function(...: any): ...any
			local results = table.pack(run(...))
			finish()
			return table.unpack(results, 1, results.n)
		end
	end
	self.task = table.freeze({
		spawn = finishing(scheduler.task.spawn),
		defer = scheduler.task.defer,
		delay = scheduler.task.delay,
		cancel = scheduler.task.cancel,
		wait = finishing(scheduler.task.wait),
	})

	-- Loads a project file with this stage's engine, its own module cache, and the mocks given.
	function self.require(_: any, path: string): any
		local value = modules.require(path)
		finish()
		return value
	end

	-- Every later require of `path` (a file, "@lune/<name>" or a ModuleScript of this stage: a
	-- module the code makes at run time has no file) in this stage returns `value`, or
	-- without one a copy of the real module whose functions are mocks returning nil; spy's call
	-- the real ones. Made in a test, it lasts until the test ends. Returns what requires get.
	local function double(path: any, spy: boolean, ...: any): any
		if type(path) ~= "string" then
			local real = realOf(path, "mock")
			assert(real:IsA("ModuleScript"), `stage:mock takes a path or a ModuleScript, got a {real.ClassName}`)
			assert(select("#", ...) > 0, "stage:mock of a ModuleScript takes the value its requires get")
		end
		local value = if select("#", ...) > 0
			then ...
			else Mock.of(
				modules.require(path),
				spy,
				(string.gsub(string.match(path, "([^/]+)$") or path, "%.luau?$", ""))
			)
		Mock.afterTest(modules.mock(path, value))
		return value
	end

	function self.mock(_: any, path: any, ...: any): any
		return double(path, false, ...)
	end

	function self.spy(_: any, path: string): any
		return double(path, true)
	end

	-- Stands in for an engine method on one instance or on every instance of a class. Without
	-- `implementation`, a spy that calls the built-in or Lune's own method, or does nothing.
	-- Returns the mock. Inside the implementation, the same method on the same instance is that
	-- built-in, as a spy's call through, not the stub again: an implementation acts, then lets
	-- the engine answer by calling it.
	function self.stub(_: any, target: any, member: string, implementation: ((...any) -> ...any)?): any
		local key: any, class: string
		if type(target) == "string" then
			key, class = target, target
			assert(#reflection.lineage(class) > 0, `stage:stub: {class} is not a Roblox class`)
		else
			key = realOf(target, "stub")
			class = key.ClassName
		end
		if reflection.kind(class, member) ~= "method" then
			error(`stage:stub: {member} is not a method of {class}`, 2)
		end
		local function builtin(instance: any, ...: any): ...any
			local original = membrane.original(instance, member)
			if original then
				return original(instance, ...)
			end
			return
		end
		local mock, fn = Mock.fn(implementation or builtin)
		-- The instances each thread is inside this stub for.
		local inside: { [thread]: { [any]: boolean } } = setmetatable({}, { __mode = "k" }) :: any
		local byMember = membrane.stubs[key] or {}
		membrane.stubs[key] = byMember
		byMember[member] = function(instance: any, ...: any): ...any
			local thread = coroutine.running()
			local mine = inside[thread] or {}
			inside[thread] = mine
			if mine[instance] then
				return builtin(instance, ...)
			end
			mine[instance] = true
			local results = table.pack(pcall(fn, instance, ...))
			mine[instance] = nil
			if not results[1] then
				error(results[2], 0)
			end
			return table.unpack(results, 2, results.n)
		end
		return mock
	end

	-- Fires an engine event (Touched, Activated, OnServerEvent...) with `...`; or, given a signal
	-- the engine made (CollectionService:GetInstanceAddedSignal(tag)), that signal with the rest.
	function self.fire(_: any, instance: any, ...: any)
		if engine.hub.kind(instance) == "RBXScriptSignal" then
			local values = table.pack(...)
			for index = 1, values.n do
				local value = values[index]
				values[index] = if type(value) == "table" then datatypes.outward(value) else membrane.wrap(value)
			end
			engine.hub.fire(instance, table.unpack(values, 1, values.n))
		else
			membrane.fire(realOf(instance, "fire"), ...)
		end
		finish()
	end

	-- How many connections are connected to an engine signal (`part.Touched`) now.
	function self.listeners(_: any, signal: any): number
		if engine.hub.kind(signal) ~= "RBXScriptSignal" then
			error(`stage:listeners takes a signal of this stage, got {stageTypeof(signal)}`, 2)
		end
		return engine.hub.listeners(signal)
	end

	-- The function the code assigned to a callback (OnServerInvoke, ProcessReceipt...), or nil.
	function self.callback(_: any, instance: any, name: string): ((...any) -> ...any)?
		local real = realOf(instance, "callback")
		if reflection.kind(real.ClassName, name) ~= "callback" then
			error(`stage:callback: {name} is not a callback of {real.ClassName}`, 2)
		end
		return membrane.callback(real, name)
	end

	-- Sets a value the engine owns (UserId, AbsoluteSize, Health...), firing its change events.
	-- Given a class name, the value every instance of the class reads while the engine gave it none.
	-- Given a table of properties, sets them all before deferred work runs, as one engine step.
	function self.set(_: any, instance: any, property: string | { [string]: any }, value: any)
		if type(property) == "table" then
			local real = realOf(instance, "set")
			for name, each in property do
				membrane.write(real, name, each, true)
			end
			finish()
			return
		elseif type(instance) == "string" then
			assert(#reflection.lineage(instance) > 0, `stage:set: {instance} is not a Roblox class`)
			local values = membrane.classValues[instance] or {}
			membrane.classValues[instance] = values
			values[property] = value
			return
		end
		membrane.write(realOf(instance, "set"), property, value, true)
		finish()
	end

	-- Moves a part as physics does (a client's character replicating to the server, a falling
	-- part): its CFrame, Position or assembly velocities change with no change events, and Touched
	-- and TouchEnded fire for the parts it starts or stops touching. stage:set is a script's write.
	function self.physics(_: any, part: any, values: { [string]: any })
		api.physics(realOf(part, "physics"), values)
		finish()
	end

	-- Gives a part (a MeshPart, a union) the collision geometry Roblox reads from its mesh, which a
	-- stage cannot: pieces of { CFrame (from the part, identity by default), Size, Shape (an
	-- Enum.PartType, Block by default) }, or nil for the part's own box again.
	function self.collision(_: any, part: any, pieces: { any }?)
		api.collision(realOf(part, "collision"), pieces)
	end

	function self.join(_: any, userId: number?): any
		local player = api.join(userId)
		api.rejoined(player)
		finish()
		return player
	end

	function self.leave(_: any, player: any)
		api.leave(player)
		finish()
	end

	function self.spawn(_: any, player: any): any
		local character = api.spawn(player)
		finish()
		return character
	end

	-- Moves the cloud's clock on in frames (60 Hz unless the cloud's frameRate says): every stage's
	-- RunService events, then the waits and delays due. `{ frames = false }`: no frames, the clock
	-- jumping from each wait and delay due to the next, for days of waiting loops in seconds.
	function self.advance(_: any, seconds: number, how: { frames: boolean? }?)
		for key in (how or {}) :: any do
			if key ~= "frames" then
				error(`stage:advance: unknown option {key}`, 2)
			end
		end
		scheduler.advance(seconds, if how then how.frames else nil)
		finish()
	end

	-- Shuts the stage down as a server does: every player leaves, BindToClose runs, and its frames
	-- stop.
	function self.close(_: any)
		for _, player in game:GetService("Players"):GetPlayers() do
			api.leave(player)
		end
		scheduler.flush()
		for _, closing in engine.closing do
			closing()
		end
		table.remove(cloud.frames, table.find(cloud.frames, engine.frames))
		-- A client stage closing is its player leaving the server.
		if host then
			local clients = host.engine.link.clients
			for index, peer in clients do
				if peer.engine == engine then
					table.remove(clients, index)
					host.api.leave(peer.player)
				end
			end
		end
		finish()
	end

	-- What the stage's code printed and warned, and the errors the engine logged, each as
	-- { kind = "print" | "warn" | "error", text }.
	function self.output(_: any): { { kind: string, text: string } }
		return table.clone(engine.output)
	end

	-- A player buys a developer product: ProcessReceipt runs with Roblox's receipt. Returns its
	-- decision, or nil while it is still running.
	function self.purchase(_: any, player: any, productId: number): any
		local decision = api.purchase(player, productId)
		finish()
		return decision
	end

	-- The cloud's DataStores, with their levers (fail, budget, requests).
	function self.dataStores(_: any): any
		return cloud.dataStores
	end

	-- What is live, and what code did so far. Given an earlier stats() (`mark`), each count is the
	-- change since it, and `made` holds only the classes made since.
	function self.stats(_: any, mark: Stats?): Stats
		local threads, timers = scheduler.stats()
		local stats: Stats = {
			connections = engine.hub.live(),
			threads = threads,
			timers = timers,
			instances = membrane.instances(),
			detached = membrane.detached(),
			requires = modules.loaded(),
			writes = membrane.counts.writes,
			writesBy = table.clone(membrane.counts.writesBy),
			made = table.clone(membrane.counts.made),
		}
		if mark then
			for key, value in stats :: any do
				if type(value) == "number" then
					(stats :: any)[key] = value - (mark :: any)[key]
				end
			end
			-- each module once, in load order: those after the mark's are new since
			stats.requires = table.move(stats.requires, #mark.requires + 1, #stats.requires, 1, {})
			for _, key in { "made", "writesBy" } do
				local counts: { [string]: number? } = (stats :: any)[key]
				for name, count in (mark :: any)[key] do
					local since = (counts[name] :: number) - count
					counts[name] = if since == 0 then nil else since
				end
			end
		end
		return stats
	end

	if side == "client" then
		-- On a server, the player joins there first, so it takes an id no other player has.
		local there = if host then host.api.join(options.userId) else nil
		self.player = api.join(if there then there.UserId else options.userId)
		if host then
			engine.link.server = { engine = host.engine, player = there }
			table.insert(host.engine.link.clients, { engine = engine, player = there })
			host.api.rejoined(there)
		end
		finish()
	end
	local clock = {
		id = cloud.scheduler, -- one per cloud: its stages share it
		advance = function(seconds: number)
			scheduler.advance(seconds)
			finish()
		end,
		timers = scheduler.timers,
		owns = scheduler.owns,
		task = scheduler.task,
	}
	self[INTERNALS] = { engine = engine, api = api, clock = clock } -- the clock lives as long as the stage
	if Timers then
		Timers.attach(self, clock)
	end
	return table.freeze(self)
end

-- A cloud for several stages to share (cloud.luau), its stores made by the host's `DataStores`.
backstage.cloud = Cloud.new
-- The pieces a host uses outside stages: a project's instance tree from its sourcemap, and
-- Roblox's datatypes for code that runs in no stage (datatypes.globals).
backstage.instances = instances
backstage.datatypes = datatypes

return backstage
