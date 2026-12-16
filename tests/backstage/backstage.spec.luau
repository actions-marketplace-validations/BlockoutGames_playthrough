--!strict
-- Playthrough.backstage: project code required in a stage over the fixture's sourcemap
-- (fixtures/backstage), mocks, stubs, fired events, engine-owned values, callbacks, the clock and
-- the counts stage:stats gives.
local Mock = require("../../packages/runtime/src/Shared/Doubles/Mock")
local Timers = require("../../packages/runtime/src/Shared/Doubles/Timers")
local Playthrough = require("../../packages/runtime/src")
local sourcemap = require("../../packages/cli/src/unit/sourcemap")
local Stage = require("../../packages/cli/src/unit/stage")
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local LAMP = "fixtures/backstage/src/server/Lamp.luau"
local GLOBALS = "fixtures/backstage/src/shared/Globals.luau"

local function fixture(options: any?): any
	local tree = assert(sourcemap.tree("fixtures/backstage/default.project.json", "rojo"))
	return Stage.new({ runtime = "packages/runtime/src", tree = tree }, options, Mock)
end

return Playthrough.spec(function()
	describe("require", function()
		test("loads project code with script and game from the stage's own tree", function()
			local stage = fixture()
			local Lamp = stage:require(LAMP)
			local lamp = Lamp.build()
			expect(lamp.Parent).toBe(stage.game:GetService("Workspace"))
			expect(Lamp.kind(lamp)).toBe("Instance")
			expect({ lamp = lamp }).toEqual({ lamp = expect.any("Instance") })
			expect(lamp.Touched).never.toEqual(expect.any("Instance")) -- a signal, not an Instance
			-- in the spec's Lune an instance is a table: the stage's typeof answers as its code does
			expect(typeof(lamp)).toBe("table")
			expect(stage.typeof(lamp)).toBe("Instance")
			expect(stage.typeof(lamp.Touched)).toBe("RBXScriptSignal")
			expect(function()
				return (lamp :: any)[1]
			end).toThrow('1 is not a valid member of Part "Workspace.Lamp"')
			-- each module required, once, by file, as it finished loading: the lamp's module first
			local requires = { "fixtures/backstage/src/shared/Format.luau", LAMP }
			expect(stage:stats().requires).toEqual(requires)
			local mark = stage:stats()
			stage:require(LAMP) -- loaded already
			stage:require(GLOBALS)
			expect(stage:stats(mark).requires).toEqual({ GLOBALS })
			-- a ModuleScript made at run time, by its full name
			local made = stage.Instance.new("ModuleScript", stage.game:GetService("ReplicatedStorage"))
			made.Name = "Made"
			made.Source = "return 1"
			stage:require(GLOBALS).require(made)
			expect(stage:stats(mark).requires).toEqual({ GLOBALS, "ReplicatedStorage.Made" })
		end)

		test("builds the game with the properties the project file gives its instances", function()
			local stage = fixture()
			local workspace = stage.game:GetService("Workspace")
			expect(workspace.PhysicsSteppingMethod).toBe(stage.Enum.PhysicsSteppingMethod.Adaptive)
			expect(workspace.Gravity).toBe(100)
			expect(stage.game:GetService("Lighting").Ambient).toBe(Color3.new(0.5, 0.25, 1))
		end)

		test("builds a project file that writes its values in Rojo's explicit forms", function()
			local tree = assert(sourcemap.tree("fixtures/demo/default.project.json", "rojo"))
			local stage = Stage.new({ runtime = "packages/runtime/src", tree = tree }, nil, Mock)
			local baseplate = stage.game:GetService("Workspace").Baseplate
			expect({ baseplate.CFrame, baseplate.Size }).toEqual(
				{ CFrame.new(0, -1, 0), Vector3.new(256, 2, 256) } :: { any }
			)
		end)

		test("gives each stage its own module cache", function()
			local first, second = fixture(), fixture()
			expect(first:require(LAMP)).never.toBe(second:require(LAMP))
			expect(first:require(LAMP)).toBe(first:require(LAMP))
		end)

		test("a require inside a stage thread or a coroutine loads without yielding", function()
			local stage = fixture()
			local Globals = stage:require(GLOBALS)
			local format
			stage.task.spawn(function()
				format = Globals.require("./Format")
			end)
			expect(format).toBe(stage:require("fixtures/backstage/src/shared/Format.luau"))
			local thread = coroutine.create(function()
				return Globals.require("../server/Clock")
			end)
			coroutine.resume(thread)
			expect(coroutine.status(thread)).toBe("dead")
			-- A stage thread that waits on Lune itself fails the stage call, never dies quietly.
			expect(function()
				stage.task.spawn(function()
					Globals.require("@lune/fs").readFile("README.md")
				end)
			end).toThrow("waited on Lune's own scheduler")
		end)

		test("mocks a module for every require of it in that stage", function()
			local stage = fixture()
			stage:mock("fixtures/backstage/src/shared/Format", function()
				return "mocked"
			end)
			local lamp = stage:require(LAMP).build()
			local prompt = lamp:FindFirstChildOfClass("ProximityPrompt")
			lamp:SetAttribute("On", true)
			expect(prompt.ActionText).toBe("mocked")
		end)
	end)

	test("keeps what the stage's code printed and warned, for stage:output", function()
		local stage = fixture()
		stage:require("fixtures/backstage/src/server/Talk.luau")
		expect(stage:output()).toEqual({
			{ kind = "print", text = "loaded 1 nil" },
			{ kind = "warn", text = "careful" },
		})
		expect(fixture():output()).toEqual({})
	end)

	test("a stage nothing holds is freed, even with a stub that refers back to it", function()
		local freed: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
		do
			local tree = assert(sourcemap.tree("fixtures/backstage/default.project.json", "rojo"))
			local stage = Stage.new({ runtime = "packages/runtime/src", tree = tree }, nil, Mock, Timers)
			local holder = { stage = stage }
			stage:stub("HttpService", "GetSecret", function()
				return holder
			end)
			-- and a handler on its clock, which fake timers can move: the run's timers must not keep it
			stage.game:GetService("RunService").Heartbeat:Connect(function()
				local _ = holder
			end)
			freed[stage] = true
		end
		-- Until the collector finishes a cycle: a long run leaves a larger heap to get through.
		for _ = 1, 2000 do
			if next(freed) == nil then
				break
			end
			for _ = 1, 2000 do
				local _garbage = table.create(64)
			end
		end
		expect(next(freed)).toBeNil()
	end)

	describe("events", function()
		test("fires engine events with stage:fire, and the place's SignalBehavior runs handlers at once", function()
			local stage = fixture()
			local lamp = stage:require(LAMP).build()
			local player = stage.Instance.new("Player")
			stage:set(player, "UserId", 42)
			stage:fire(lamp:FindFirstChildOfClass("ProximityPrompt"), "Triggered", player)
			expect(lamp:GetAttribute("On")).toBe(true)
			expect(lamp:GetAttribute("By")).toBe(42)
			expect(function()
				stage:fire(lamp, "Triggered")
			end).toThrow("Triggered is not an event of Part")
		end)

		test("an engine event's tables arrive as they are, a remote's and a bindable's as copies", function()
			local stage = fixture()
			local part = stage.Instance.new("Part")
			local remote = stage.Instance.new("RemoteEvent")
			local bindable = stage.Instance.new("BindableEvent")
			local got = {}
			part.Touched:Connect(function(value: any)
				got.touched = value
			end)
			remote.OnServerEvent:Connect(function(_, value: any)
				got.remote = value
			end)
			bindable.Event:Connect(function(value: any)
				got.bindable = value
			end)
			expect(stage:listeners(part.Touched)).toBe(1)
			expect(stage:listeners(part.Changed)).toBe(0)
			expect(function()
				return (part.Touched :: any):GetConnections()
			end).toThrow("GetConnections is not a valid member of RBXScriptSignal")
			expect(function()
				stage:listeners(part)
			end).toThrow("stage:listeners takes a signal of this stage, got Instance")
			local sent = { 1 }
			stage:fire(part, "Touched", sent)
			stage:fire(remote, "OnServerEvent", stage:join(1), sent)
			bindable:Fire(sent)
			expect(got.touched).toBe(sent)
			expect(got.remote).never.toBe(sent)
			expect(got.remote).toEqual(sent)
			expect(got.bindable).never.toBe(sent)
		end)

		test("stage:fire fires a signal the engine made, given the signal", function()
			local stage = fixture()
			local signal = stage.game:GetService("CollectionService"):GetInstanceAddedSignal("Lamp")
			local part = stage.Instance.new("Part")
			local got = {}
			signal:Connect(function(...)
				got = { ... }
			end)
			local options = {}
			stage:fire(signal, part, options)
			expect(got[1]).toBe(part)
			expect(got[2]).toBe(options)
		end)

		test("stage:set with a table sets every property before deferred work runs", function()
			local stage = fixture({ signals = "deferred" })
			local frame = stage.Instance.new("Frame")
			local seen = {}
			frame.Changed:Connect(function()
				table.insert(seen, { frame.AbsoluteSize, frame.AbsolutePosition })
			end)
			stage:set(frame, { AbsoluteSize = Vector2.new(10, 20), AbsolutePosition = Vector2.new(1, 2) })
			expect(seen).toEqual({
				{ Vector2.new(10, 20), Vector2.new(1, 2) },
				{ Vector2.new(10, 20), Vector2.new(1, 2) },
			})
		end)

		test("defers handlers to the next resumption point under Deferred", function()
			local stage = fixture({ signals = "deferred" })
			local part = stage.Instance.new("Part")
			local names = {}
			part.Changed:Connect(function(property: string)
				table.insert(names, property)
			end)
			part.Name = "Lamp"
			expect(names).toEqual({})
			stage:advance(0)
			expect(names).toEqual({ "Name" })
		end)

		test("a handler disconnected by an earlier one in the same firing does not run", function()
			local stage = fixture()
			local event = stage.Instance.new("BindableEvent")
			local ran = false
			local second
			event.Event:Connect(function()
				second:Disconnect()
			end)
			second = event.Event:Connect(function()
				ran = true
			end)
			event:Fire()
			expect(ran).toBe(false)
		end)

		test(
			"Wait on a stage thread resumes with the event's values; on the spec's thread it waits the clock out",
			function()
				local stage = fixture()
				local task = stage:require(GLOBALS).task
				local event = stage.Instance.new("BindableEvent")
				local got
				task.spawn(function()
					got = { event.Event:Wait() }
				end)
				event:Fire("coins", 5)
				expect(got).toEqual({ "coins", 5 } :: { any })
				expect(function()
					event.Event:Wait()
				end).toThrow(
					"BindableEvent.Event:Wait() waited 600 seconds on the spec's own thread and nothing came"
				)
				expect(function()
					stage.game:GetService("Workspace"):WaitForChild("Nope")
				end).toThrow(`WaitForChild("Nope") waited 600 seconds on the spec's own thread and nothing came`)
			end
		)

		test("a coroutine.wrap made in a stage thread is the stage's: its waits yield it", function()
			local stage = fixture()
			local heartbeat = stage.game:GetService("RunService").Heartbeat
			local order = {}
			stage.task.spawn(function()
				coroutine.wrap(function()
					heartbeat:Wait()
					table.insert(order, "heartbeat")
					stage.task.wait(1)
					table.insert(order, "waited")
				end)()
				table.insert(order, "after wrap")
			end)
			expect(order).toEqual({ "after wrap" })
			stage:advance(1 / 60)
			expect(order).toEqual({ "after wrap", "heartbeat" })
			stage:advance(1)
			expect(order).toEqual({ "after wrap", "heartbeat", "waited" })
			-- The spec's own coroutine.wrap is still the spec's: its wait moves the clock.
			local clock = stage:require(GLOBALS).os.clock
			local before = clock()
			coroutine.wrap(function()
				stage.task.wait(2)
			end)()
			expect(clock() - before).toBeCloseTo(2)
		end)

		test("code's typeof and tostring know instances, signals, connections and TweenInfo", function()
			local stage = fixture()
			local typeof = stage:require(GLOBALS).typeof
			local part = stage.Instance.new("Part")
			local connection = part.Changed:Connect(function() end)
			expect(typeof(part)).toBe("Instance")
			expect(typeof(part.Changed)).toBe("RBXScriptSignal")
			expect(typeof(connection)).toBe("RBXScriptConnection")
			expect(typeof(TweenInfo.new())).toBe("TweenInfo")
			expect(typeof(Vector3.one)).toBe("Vector3")
			expect(tostring(connection)).toBe("Connection")
			expect(tostring(part.Changed)).toBe("Signal Part.Changed")
			expect(tostring(Stage.cloud())).toBe("Cloud")
		end)

		test("an error in a stage thread is raised by the stage call that ran it", function()
			local stage = fixture()
			local event = stage.Instance.new("BindableEvent")
			event.Event:Connect(function()
				error("handler broke")
			end)
			expect(function()
				stage:fire(event, "Event")
			end).toThrow("handler broke")
		end)
	end)

	describe("stub, set and callback", function()
		test("an engine method with no stand-in errors and names stage:stub", function()
			local stage = fixture()
			local humanoid = stage.Instance.new("Humanoid")
			expect(function()
				humanoid:MoveTo(Vector3.zero)
			end).toThrow("Humanoid:MoveTo has no stand-in in unit specs: stage:stub it")
			local moveTo = stage:stub("Humanoid", "MoveTo")
			humanoid:MoveTo(Vector3.one)
			expect(moveTo).toHaveBeenCalledWith(humanoid, Vector3.one)
			local own = stage:stub(humanoid, "MoveTo", function()
				return "own"
			end)
			expect(humanoid:MoveTo(Vector3.zero)).toBe("own")
			expect(own).toHaveBeenCalledTimes(1)
			expect(function()
				stage:stub("Humanoid", "Health")
			end).toThrow("Health is not a method of Humanoid")
		end)

		test("a stub without an implementation spies on the built-in or Lune's own method", function()
			local stage = fixture()
			local folder = stage.Instance.new("Folder")
			stage.Instance.new("Part", folder).Name = "Inside"
			local find = stage:stub(folder, "FindFirstChild")
			expect(folder:FindFirstChild("Inside").Name).toBe("Inside")
			expect(find).toHaveBeenCalledWith(folder, "Inside")
			-- the mock alone: in a table constructor nothing else slips in
			expect(#{ stage:stub(folder, "GetChildren") }).toBe(1)
		end)

		test("inside a stub, the same method on the same instance is the built-in, not the stub", function()
			local stage = fixture()
			local folder = stage.Instance.new("Folder")
			stage.Instance.new("Part", folder).Name = "Inside"
			local other = stage.Instance.new("Folder")
			local find = stage:stub("Folder", "FindFirstChild", function(self: any, name: string): any
				if self == folder then
					return other:FindFirstChild(name) or self:FindFirstChild(name)
				end
				return nil
			end)
			expect(folder:FindFirstChild("Inside").Name).toBe("Inside")
			expect(find).toHaveBeenCalledTimes(2) -- folder's, then other's through the stub
			stage:stub(folder, "GetChildren", function()
				error("no children today")
			end)
			expect(function()
				folder:GetChildren()
			end).toThrow("no children today")
		end)

		test("a class's value is what each instance the engine gave none reads, until its own", function()
			local stage = fixture()
			stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(380, 40))
			local frame = stage.Instance.new("Frame")
			expect(frame.AbsoluteSize).toBe(Vector2.new(380, 40))
			stage:set(frame, "AbsoluteSize", Vector2.new(10, 10))
			expect(frame.AbsoluteSize).toBe(Vector2.new(10, 10))
			expect(stage.Instance.new("TextLabel").AbsoluteSize).toBe(Vector2.new(380, 40))
			expect(function()
				stage:set("Sword", "Damage", 5)
			end).toThrow("stage:set: Sword is not a Roblox class")
		end)

		test("members Lune has no value for have Roblox's defaults, and a class value reaches any member", function()
			local stage = fixture()
			local player = stage:join(1)
			local input = stage.game:GetService("UserInputService")
			expect(player.MembershipType).toBe(stage.Enum.MembershipType.None)
			expect(input.PreferredInput).toBe(stage.Enum.PreferredInput.KeyboardAndMouse)
			stage:set("Player", "MembershipType", stage.Enum.MembershipType.Premium)
			stage:set(input, "PreferredInput", stage.Enum.PreferredInput.Touch)
			expect(player.MembershipType).toBe(stage.Enum.MembershipType.Premium)
			expect(input.PreferredInput).toBe(stage.Enum.PreferredInput.Touch)
			-- a member newer than Lune's reflection: read, written, and heard through its class value
			expect(function()
				return player.Guild
			end).toThrow("Guild is not a valid member of Player")
			stage:set("Player", "Guild", "none")
			local heard = {}
			player:GetPropertyChangedSignal("Guild"):Connect(function()
				table.insert(heard, player.Guild)
			end)
			stage:set(player, "Guild", "red")
			expect(heard).toEqual({ "red" })
			expect(stage:join(2).Guild).toBe("none")
		end)

		test("sets engine-owned values Lune has no default for, firing their change signals", function()
			local stage = fixture({ signals = "immediate" })
			local humanoid = stage.Instance.new("Humanoid")
			expect(function()
				return humanoid.Health
			end).toThrow("Humanoid.Health has no value in unit specs until the engine sets one: stage:set it")
			local heard = 0
			humanoid:GetPropertyChangedSignal("Health"):Connect(function()
				heard += 1
			end)
			stage:set(humanoid, "Health", 50)
			expect(humanoid.Health).toBe(50)
			expect(heard).toBe(1)
			local label = stage.Instance.new("TextLabel")
			stage:set(label, "AbsoluteSize", Vector2.new(100, 20))
			expect(label.AbsoluteSize).toBe(Vector2.new(100, 20))
		end)

		test("keeps an engine value newer than Lune's database, set with stage:set", function()
			local stage = fixture()
			expect(function()
				return stage.game.ServerRegion
			end).toThrow("DataModel.ServerRegion has no value in unit specs until the engine sets one") -- read-only on Roblox
			local heard = {}
			stage.game:GetPropertyChangedSignal("ServerRegion"):Connect(function()
				table.insert(heard, stage.game.ServerRegion)
			end)
			stage:set(stage.game, "ServerRegion", "us-east")
			stage:set(stage.game, "ServerRegion", "eu-west")
			expect(heard).toEqual({ "us-east", "eu-west" })
		end)

		test("a property newer than Lune's database takes writes, and a class Lune lacks says what to do", function()
			local stage = fixture({ signals = "immediate" })
			local window = stage.Instance.new("TextChannelWindow") -- Lune knows Target, not ShowAvatars
			expect(function()
				return window.ShowAvatars
			end).toThrow(
				"TextChannelWindow.ShowAvatars is newer than Lune's reflection database: it has no value in unit specs until code writes one"
			)
			local heard = 0
			window:GetPropertyChangedSignal("ShowAvatars"):Connect(function()
				heard += 1
			end)
			window.ShowAvatars = true
			expect(window.ShowAvatars).toBe(true)
			expect(heard).toBe(1)
			stage:set("TextChannelWindow", "UseDefaultFont", true)
			expect(stage.Instance.new("TextChannelWindow").UseDefaultFont).toBe(true)
			expect(function()
				(window :: any).Nope = 1
			end).toThrow('Nope is not a valid member of TextChannelWindow "TextChannelWindow"')
			expect(function()
				stage.Instance.new("UIBlur") -- Roblox has it; Lune 0.10.5 cannot make one
			end).toThrow("UIBlur is newer than Lune's reflection database, so a stage cannot make one: stage:mock")
		end)

		test("stage calls refuse what is not one of the stage's instances or callbacks", function()
			local stage = fixture()
			expect(function()
				stage:fire({}, "Touched")
			end).toThrow("stage:fire takes an Instance of this stage, got table")
			expect(function()
				stage:callback(stage.Instance.new("RemoteFunction"), "Name")
			end).toThrow("Name is not a callback of RemoteFunction")
			expect(function()
				fixture({ sid = "client" } :: any)
			end).toThrow("stage(): unknown option sid")
		end)

		test("keeps the callbacks code assigns, for stage:callback", function()
			local stage = fixture()
			local remote = stage.Instance.new("RemoteFunction")
			remote.OnServerInvoke = function(_, value: number)
				return value * 2
			end
			local invoke = stage:callback(remote, "OnServerInvoke") :: any
			expect(invoke(nil, 21)).toBe(42)
			expect(function()
				return (remote :: any).OnServerInvoke
			end).toThrow("OnServerInvoke is a callback member of RemoteFunction")
		end)
	end)

	describe("advance", function()
		test("fake timers count, run and advance the stage's own timers", function()
			Timers.useFake()
			local tree = assert(sourcemap.tree("fixtures/backstage/default.project.json", "rojo"))
			local stage = Stage.new({ runtime = "packages/runtime/src", tree = tree }, nil, Mock, Timers)
			local Waits = stage:require("tests/runtime/Shared/Doubles/Waits.luau")
			Waits.start("shop")
			expect(Timers.pending()).toBe(2)
			Timers.advance(2)
			expect(Waits.log).toEqual({ "shop delay" })
			Timers.runAll()
			expect(Waits.log).toEqual({ "shop delay", "shop wait" })
			Timers.useReal()
		end)

		test("runs 60 Hz frames, then the delays due, and moves every clock", function()
			local stage = fixture()
			local Lamp = stage:require(LAMP)
			local lamp = Lamp.build()
			lamp:SetAttribute("On", true)
			expect(stage:stats().timers).toBe(1)
			stage:advance(1)
			expect(Lamp.frames).toBe(60)
			expect(lamp:GetAttribute("On")).toBe(true)
			stage:advance(9)
			expect(lamp:GetAttribute("On")).toBe(false)
			expect(stage:stats().timers).toBe(1) -- the off write scheduled its own delay
		end)

		test("task.wait on a stage thread sleeps on the stage's clock, and on the spec's thread advances it", function()
			local stage = fixture()
			local Clock = stage:require("fixtures/backstage/src/server/Clock.luau")
			local log = {}
			Clock.start(log)
			expect(stage:stats().threads).toBe(1)
			stage:advance(1.5)
			expect(#log).toBe(0)
			stage:advance(0.5)
			expect(log).toEqual({ { slept = 2, clock = 1002, unix = 0 } })
			expect(stage:stats().threads).toBe(0)
			expect(Clock.nap(3)).toBe(1005)
			expect(Clock.nap(0 / 0)).toBe(1005 + 1 / 60) -- NaN waits a frame, as 0 does
			expect(function()
				Clock.nap(math.huge)
			end).toThrow("task.wait(inf) on the spec's own thread waits past 600 seconds")
		end)

		test("os.clock moves with every read, and with the stage's clock", function()
			local stage = fixture()
			local clock = stage:require(GLOBALS).os.clock
			local first = clock()
			local second = clock()
			expect(second > first).toBe(true)
			expect(second - first).toBeCloseTo(0, 5)
			stage:advance(1)
			expect(clock()).toBe(first + 1)
		end)

		test("a thread cancelled or resumed early is not resumed again", function()
			local stage = fixture()
			local task = stage:require(GLOBALS).task
			local runs = 0
			task.cancel(task.defer(function()
				runs += 1
			end))
			local folder = stage.Instance.new("Folder")
			task.cancel(task.spawn(function()
				folder:WaitForChild("Late")
				runs += 1
			end))
			local delayed = task.delay(1, function()
				runs += 10
			end)
			task.spawn(delayed)
			stage.Instance.new("Part", folder).Name = "Late"
			stage:advance(2)
			expect(runs).toBe(10)
		end)

		test("stage.task runs a spec's code in stage threads, on the stage's clock", function()
			local stage = fixture()
			local log = {}
			-- A service's loop, as the engine would run it.
			stage.task.spawn(function()
				while true do
					stage.task.wait(10)
					table.insert(log, "tick")
				end
			end)
			stage.task.defer(table.insert, log, "deferred")
			stage.task.cancel(stage.task.delay(1, table.insert, log, "cancelled"))
			stage.task.delay(5, table.insert, log, "delayed")
			expect(stage:stats().threads).toBe(1)
			expect(log).toEqual({})
			expect(stage.task.wait(10)).toBe(10) -- on the spec's own thread it advances the clock
			expect(log).toEqual({ "deferred", "delayed", "tick" })
		end)

		test("the spec's own task, called in a stage thread, is the stage's: it waits and counts there", function()
			local tree = assert(sourcemap.tree("fixtures/backstage/default.project.json", "rojo"))
			local stage = Stage.new({ runtime = "packages/runtime/src", tree = tree }, nil, Mock, Timers)
			local log = {}
			stage.task.spawn(function()
				Timers.task.spawn(function()
					Timers.task.wait(10)
					table.insert(log, "waited")
				end)
				Timers.task.defer(table.insert, log, "deferred")
				Timers.task.cancel(Timers.task.delay(1, table.insert, log, "cancelled"))
				Timers.task.delay(5, table.insert, log, "delayed")
			end)
			expect(stage:stats()).toEqual(expect.objectContaining({ threads = 1, timers = 1 }))
			stage:advance(10)
			expect(log).toEqual({ "deferred", "delayed", "waited" })
			Timers.useFake() -- fake timers alike: a soak's waiting loop is the stage's to count
			stage.task.spawn(function()
				Timers.task.wait(10)
			end)
			expect(stage:stats().threads).toBe(1)
			Timers.useReal()
		end)

		test("stage.task.spawn raises its thread's error, as a stage call does", function()
			local stage = fixture()
			expect(function()
				stage.task.spawn(function()
					error("the loop broke")
				end)
			end).toThrow("the loop broke")
		end)

		test("refuses deferred work that defers itself forever", function()
			local stage = fixture()
			local task = stage:require(GLOBALS).task
			local function again()
				task.defer(again)
			end
			task.defer(again)
			expect(function()
				stage:advance(0)
			end).toThrow("does deferred work defer itself forever?")
		end)

		test("os.date and DateTime.now read the stage's clock", function()
			local stage = fixture()
			local globals = stage:require(GLOBALS)
			local hour = globals.os.date("!*t").hour
			local start = globals.DateTime.now().UnixTimestampMillis
			stage:advance(3600)
			expect(globals.os.date("!*t").hour).toBe((hour + 1) % 24)
			expect(globals.DateTime.now().UnixTimestampMillis - start).toBe(3600000)
			local moment = globals.DateTime.fromUniversalTime(2020, 1, 2, 15, 4, 5, 6)
			expect(moment:FormatUniversalTime("LLLL", "en-us")).toBe("Thursday, January 2, 2020 3:04 PM")
			expect(moment:FormatUniversalTime("Do MMM YY [at] HH:mm:ss.SSS a", "en-us")).toBe(
				"2o Jan 20 at 15:04:05.006 pm" -- Roblox has no ordinals: D, then the letter o
			)
			expect(moment:FormatUniversalTime("L l LT LTS LL LLL ll lll llll", "en")).toBe(
				"01/02/2020 1/2/2020 3:04 PM 3:04:05 PM January 2, 2020 January 2, 2020 3:04 PM Jan 2, 2020 Jan 2, 2020 3:04 PM Thu, Jan 2, 2020 3:04 PM"
			)
			expect(moment:FormatUniversalTime("YYYY M Mo MMMM D DDD DDDo DDDD d dd ddd H hh h m s S SS A", "en-us")).toBe(
				"2020 1 1o January 2 2 2o 002 4 Th Thu 15 03 3 4 5 0 00 PM"
			)
			expect(globals.DateTime.fromUniversalTime(2021, 3, 11, 0):FormatUniversalTime("Do Do h A", "en-us")).toBe(
				"11o 11o 12 AM"
			)
			expect(globals.DateTime.fromUniversalTime(2021, 3, 23):FormatUniversalTime("Do", "en-us")).toBe("23o")
			expect(moment:FormatLocalTime("YYYY", "en-us")).toBe(tostring(moment:ToLocalTime().Year))
			expect(function()
				moment:FormatUniversalTime("LL", "fr-fr")
			end).toThrow("DateTime: locale fr-fr has no stand-in in unit specs")
		end)

		test("a stage or cloud starts its clock at the moment `now` says", function()
			local globals = fixture():require(GLOBALS)
			local dated = fixture({ now = globals.DateTime.fromIsoDate("2026-02-03T04:05:06Z") })
			local seen = dated:require(GLOBALS)
			expect(seen.DateTime.now():ToIsoDate()).toBe("2026-02-03T04:05:06Z")
			expect(seen.os.time()).toBe(1770091506)
			expect(dated.game:GetService("Workspace"):GetServerTimeNow()).toBe(1770091506)
			local cloud = Stage.cloud({ now = 86400 })
			expect(fixture({ cloud = cloud }):require(GLOBALS).os.date("!*t", nil).day).toBe(2)
			expect(function()
				fixture({ cloud = cloud, now = 0 })
			end).toThrow("now is the cloud's")
			expect(function()
				Stage.cloud({ now = "today" })
			end).toThrow("now is a DateTime or a Unix time in seconds")
		end)
	end)

	describe("client side", function()
		test("has a LocalPlayer with its PlayerGui, and the StarterGui's screens cloned in on spawn", function()
			local stage = fixture({ side = "client", userId = 9 })
			local players = stage.game:GetService("Players")
			expect(players.LocalPlayer).toBe(stage.player)
			expect(stage.player.UserId).toBe(9)
			expect(stage.player:FindFirstChildOfClass("PlayerScripts")).never.toBeNil()
			local scripts = stage.Instance.new("StarterPlayerScripts")
			stage.Instance.new("LocalScript", scripts).Name = "Camera"
			scripts.Parent = stage.game:GetService("StarterPlayer")
			local other = stage:join(10)
			expect(other:FindFirstChildOfClass("PlayerScripts"):FindFirstChild("Camera")).never.toBeNil()
			local hud = stage.Instance.new("ScreenGui")
			hud.Name = "Hud"
			hud.Parent = stage.game:GetService("StarterGui")
			stage:spawn(stage.player)
			local gui = stage.player:FindFirstChildOfClass("PlayerGui")
			local copy = gui:FindFirstChild("Hud")
			expect(copy).never.toBeNil()
			expect(copy).never.toBe(hud)
			stage:spawn(stage.player)
			expect(#gui:GetChildren()).toBe(1) -- reset on spawn: replaced, not added
		end)

		test("renders frames, fires to the server only, and has no DataStores", function()
			local stage = fixture({ side = "client" })
			local run = stage.game:GetService("RunService")
			expect(run:IsClient()).toBe(true)
			local frames = 0
			run.PreRender:Connect(function()
				frames += 1
			end)
			stage:advance(0.5)
			expect(frames).toBe(30)
			local remote = stage.Instance.new("RemoteEvent")
			local fired = stage:stub(remote, "FireServer")
			remote:FireServer("buy", 3)
			expect(fired).toHaveBeenCalledWith(remote, "buy", 3)
			expect(function()
				remote:FireAllClients()
			end).toThrow("FireAllClients can only be called from the server")
			expect(function()
				stage.game:GetService("DataStoreService"):GetDataStore("Saves")
			end).toThrow("DataStoreService can't be used from the client")
		end)

		test("answers a client's startup calls as a desktop does", function()
			local stage = fixture({ side = "client", signals = "immediate" })
			local g = stage:require(GLOBALS)
			local service = function(name: string): any
				return stage.game:GetService(name)
			end
			local gui = service("GuiService")
			expect({ gui:GetGuiInset() }).toEqual({ Vector2.zero, Vector2.zero })
			expect(gui:IsTenFootInterface()).toBe(false)

			local actions = service("ContextActionService")
			local bind = stage:stub("ContextActionService", "BindActionAtPriority")
			local function handler() end
			actions:BindAction("Menu", handler, false, g.Enum.KeyCode.M)
			actions:BindActionAtPriority("Inventory", handler, true, 2000, g.Enum.KeyCode.I)
			expect(bind).toHaveBeenCalledWith(actions, "Inventory", handler, true, 2000, g.Enum.KeyCode.I)
			expect(actions:GetButton("Inventory")).toBeNil()
			actions:UnbindAction("Menu")
			actions:UnbindAllActions()

			local teleport = service("TeleportService")
			expect(teleport:GetLocalPlayerTeleportData()).toBeNil()
			expect(teleport:GetArrivingTeleportGui()).toBeNil()
			teleport:SetTeleportGui(stage.Instance.new("ScreenGui"))
			expect(teleport:GetTeleportSetting("Lobby")).toBeNil()
			teleport:SetTeleportSetting("Lobby", 3)
			expect(teleport:GetTeleportSetting("Lobby")).toBe(3)

			local sound = stage.Instance.new("Sound")
			sound.SoundId = "rbxassetid://9"
			sound.TimePosition = 4
			expect({ sound.IsPlaying, sound.IsPaused, sound.TimeLength }).toEqual({ false, true, 0 } :: { any })
			local heard = {}
			for _, event in { "Played", "Paused", "Resumed", "Stopped" } do
				sound[event]:Connect(function(id: string)
					table.insert(heard, `{event} {id} {sound.Playing}`)
				end)
			end
			sound:Play()
			expect({ sound.Playing, sound.IsPlaying, sound.IsPaused }).toEqual({ true, true, false })
			sound:Pause()
			sound:Resume()
			sound:Stop()
			expect({ sound.Playing, sound.IsPlaying, sound.IsPaused, sound.TimePosition }).toEqual({
				false,
				false,
				true,
				0,
			} :: { any })
			expect(heard).toEqual({
				"Played rbxassetid://9 true",
				"Paused rbxassetid://9 false",
				"Resumed rbxassetid://9 true",
				"Stopped rbxassetid://9 false",
			})
		end)

		test("refuses userId on the server and unknown options", function()
			expect(function()
				Playthrough.backstage({ userId = 1 } :: any)
			end).toThrow("userId is for side")
			expect(function()
				Playthrough.backstage({ sid = "client" } :: any)
			end).toThrow("unknown option sid")
		end)
	end)

	describe("MarketplaceService", function()
		test(
			"purchase calls ProcessReceipt with Roblox's receipt, and offers it again on rejoin until granted",
			function()
				local stage = fixture()
				local market = stage.game:GetService("MarketplaceService")
				local receipts: { any } = {}
				local answers: { any } = {
					"fail",
					Enum.ProductPurchaseDecision.NotProcessedYet,
					Enum.ProductPurchaseDecision.PurchaseGranted,
				}
				market.ProcessReceipt = function(receipt)
					table.insert(receipts, receipt)
					local answer = table.remove(answers, 1)
					if answer == "fail" then
						error("store down", 0)
					end
					return answer
				end
				local player = stage:join(7)
				expect(stage:purchase(player, 99)).toBe(Enum.ProductPurchaseDecision.NotProcessedYet)
				expect(receipts[1].PlayerId).toBe(7)
				expect(receipts[1].ProductId).toBe(99)
				expect(receipts[1].CurrencyType).toBe(Enum.CurrencyType.Robux)
				expect(stage:output()).toEqual({ { kind = "error", text = "store down" } })
				stage:leave(player)
				stage:join(7)
				stage:leave(stage.game:GetService("Players"):GetPlayerByUserId(7))
				stage:join(7)
				expect(#receipts).toBe(3)
				expect(receipts[3].PurchaseId).toBe(receipts[1].PurchaseId)
				stage:leave(stage.game:GetService("Players"):GetPlayerByUserId(7))
				stage:join(7)
				expect(#receipts).toBe(3)
			end
		)

		test("prompts do nothing for a stub to spy on, and their Finished events fire when the spec says", function()
			local stage = fixture()
			local market = stage.game:GetService("MarketplaceService")
			local prompt = stage:stub("MarketplaceService", "PromptProductPurchase")
			local finished: { any } = {}
			market.PromptProductPurchaseFinished:Connect(function(userId, productId, bought)
				table.insert(finished, { userId, productId, bought })
			end)
			local player = stage:join(7)
			market:PromptProductPurchase(player, 99)
			expect(prompt).toHaveBeenCalledWith(market, player, 99)
			stage:fire(market, "PromptProductPurchaseFinished", 7, 99, true)
			expect(finished).toEqual({ { 7, 99, true } :: { any } })
		end)
	end)

	describe("server side", function()
		test("keeps saves in its own DataStores, and close runs BindToClose after the players leave", function()
			local stage = fixture()
			local store = stage.game:GetService("DataStoreService"):GetDataStore("Saves")
			store:SetAsync("1", { coins = 5 })
			expect(store:GetAsync("1")).toEqual({ coins = 5 })
			expect(fixture().game:GetService("DataStoreService"):GetDataStore("Saves"):GetAsync("1")).toBeNil()
			local player = stage:join()
			local order = {}
			stage.game:GetService("Players").PlayerRemoving:Connect(function()
				table.insert(order, "left")
			end)
			stage.game:BindToClose(function()
				table.insert(order, "closed")
			end)
			stage:close()
			expect(order).toEqual({ "left", "closed" })
			expect(player.Parent).toBeNil()
		end)

		test("every player who leaves is freed, the first as the later ones", function()
			local stage = fixture()
			local players = stage.game:GetService("Players")
			players.PlayerAdded:Connect(function(player)
				stage:spawn(player)
			end)
			local held: { [number]: any } = setmetatable({}, { __mode = "v" }) :: any
			for userId = 1, 3 do
				held[userId] = stage:join(userId)
				stage:advance(0.1)
				stage:leave(held[userId])
			end
			stage:advance(1)
			-- Until the collector finishes a cycle, as for a stage nothing holds.
			for _ = 1, 2000 do
				if next(held) == nil then
					break
				end
				for _ = 1, 2000 do
					local _garbage = table.create(64)
				end
			end
			expect(next(held)).toBeNil()
		end)

		test("join fires PlayerAdded inside it under Immediate, and at the end of its step under Deferred", function()
			for _, signals in { "immediate", "deferred" } do
				local stage = fixture({ signals = signals })
				local log = {}
				stage.game:GetService("Players").PlayerAdded:Connect(function()
					table.insert(log, "added")
				end)
				stage.task.defer(table.insert, log, "deferred earlier")
				stage:join()
				expect(log).toEqual(
					if signals == "immediate" then { "added", "deferred earlier" } else { "deferred earlier", "added" }
				)
			end
		end)

		test("a player code takes out of Players, by Parent = nil or Destroy, fires PlayerRemoving", function()
			local stage = fixture()
			local players = stage.game:GetService("Players")
			local left = {}
			players.PlayerRemoving:Connect(function(player)
				table.insert(left, { player.UserId, player.Parent == nil } :: { any })
			end)
			local first, second = stage:join(1), stage:join(2)
			local character = stage:spawn(first)
			first.Parent = nil
			second:Destroy()
			stage:advance(0)
			expect(left).toEqual({ { 1, true } :: { any }, { 2, true } })
			expect(character.Parent).toBeNil()
			expect(players:GetPlayers()).toEqual({})
			stage:leave(first) -- already gone: nothing more
			stage:leave(stage:join(3))
			expect(#left).toBe(3)
		end)

		test("an EnumItem keeps its Enum: ProfileStore's version query takes a sort direction", function()
			local stage = fixture()
			local store = stage.game:GetService("DataStoreService"):GetDataStore("Saves")
			local first = store:SetAsync("1", { coins = 1 })
			stage:advance(1)
			local second = store:SetAsync("1", { coins = 2 })
			local Versions = stage:require("fixtures/backstage/src/server/Versions.luau")
			expect(Versions.newest("Saves", "1")).toEqual({ second, first })
			-- a spec calling the stage's code straight gives it the stage's own items
			expect(Versions.query("Saves", "1", stage.Enum.SortDirection.Ascending)).toEqual({ first, second })
			expect(function()
				Versions.query("Saves", "1", stage.Enum.KeyCode.E)
			end).toThrow("Invalid sort_direction (Enum.KeyCode.E)")
		end)

		test("datatypes take the stage's EnumItems and give theirs back", function()
			local G = fixture():require(GLOBALS)
			local bold = G.Font.new("rbxasset://fonts/families/GothamSSm.json", G.Enum.FontWeight.Bold)
			expect(bold.Weight).toBe(Enum.FontWeight.Bold)
			expect(G.Vector3.zero).toBe(Vector3.zero)
			local defaults = { [G.Enum.EasingStyle.Quad] = "tween", [G.Enum.RaycastFilterType.Exclude] = "ray" }
			expect(defaults[G.TweenInfo.new().EasingStyle]).toBe("tween")
			expect(defaults[G.RaycastParams.new().FilterType]).toBe("ray")
			expect(defaults[G.OverlapParams.new().FilterType]).toBe("ray")
		end)

		test("AddToFilter takes one of the stage's instances, or a list of them", function()
			local stage = fixture()
			local params = stage:require(GLOBALS).OverlapParams.new()
			local part, other = stage.Instance.new("Part"), stage.Instance.new("Part")
			params:AddToFilter(part)
			params:AddToFilter({ other })
			expect(params.FilterDescendantsInstances).toEqual({ part, other })
			expect(stage:require(GLOBALS).typeof(params)).toBe("OverlapParams")
		end)

		test("a stub's answer holds the stage's EnumItems, however deep", function()
			local stage = fixture()
			local G = stage:require(GLOBALS)
			local jump: any = { Action = Enum.PathWaypointAction.Jump }
			jump.next = jump
			stage:stub("HttpService", "JSONDecode", function()
				return { jump, { [Enum.KeyCode.E] = "use" } }
			end)
			local waypoints = stage.game:GetService("HttpService"):JSONDecode("[]")
			expect(waypoints[1].Action == G.Enum.PathWaypointAction.Jump).toBe(true)
			expect(waypoints[1].next).toBe(waypoints[1])
			expect(waypoints[2][G.Enum.KeyCode.E]).toBe("use")
		end)

		test("kicks a player out, and a stub spies on the kick", function()
			local stage = fixture()
			local player = stage:join()
			local kick = stage:stub(player, "Kick")
			player:Kick("bye")
			stage:advance(0)
			expect(kick).toHaveBeenCalledWith(player, "bye")
			expect(player.Parent).toBeNil()
		end)

		test("a tween paused resumes with the time left, and a cancelled one completes as Cancelled", function()
			local stage = fixture()
			local part = stage.Instance.new("Part")
			local tweens = stage.game:GetService("TweenService")
			local tween = tweens:Create(part, TweenInfo.new(1), { Transparency = 1 })
			tween:Play()
			stage:advance(0.5)
			tween:Pause()
			stage:advance(5)
			expect(part.Transparency).toBeCloseTo(0.75) -- Quad Out, half way
			tween:Play()
			stage:advance(0.5)
			expect(part.Transparency).toBe(1)
			local other = tweens:Create(part, TweenInfo.new(1), { Transparency = 0 })
			local states = {}
			other.Completed:Connect(function(state: any)
				table.insert(states, state)
			end)
			other:Play()
			other:Cancel()
			stage:advance(2)
			expect(states).toEqual({ Enum.PlaybackState.Cancelled })
			expect(part.Transparency).toBe(1)
		end)
	end)

	test("counts what is live: connections, waiting threads, timers and instances", function()
		local stage = fixture()
		local tweens = stage.game:GetService("TweenService") -- a service is made when first got
		local before = stage:stats()
		local folder = stage.Instance.new("Folder", stage.game:GetService("Workspace"))
		local connection = folder.ChildAdded:Connect(function() end)
		expect(stage:stats().connections).toBe(before.connections + 1)
		expect(stage:stats().instances).toBe(before.instances + 1)
		connection:Disconnect()
		expect(connection.Connected).toBe(false)
		expect(stage:stats().connections).toBe(before.connections)
		-- what code made and holds out of the game, a tween included, until it is destroyed
		local loose = stage.Instance.new("Folder")
		stage.Instance.new("Part", loose)
		local tween = tweens:Create(folder, TweenInfo.new(1), {})
		expect(stage:stats().detached).toBe(before.detached + 3)
		expect(stage:stats().instances).toBe(before.instances + 1)
		expect(stage:stats(before).made).toEqual({ Folder = 2, Part = 1, Tween = 1 })
		loose:Destroy()
		tween:Destroy()
		folder.Parent = nil -- out of the game, still held: detached now
		expect(stage:stats(before)).toEqual(expect.objectContaining({ instances = 0, detached = 1 }))
	end)

	test("counts the properties code wrote and the instances it made, by class, since a mark", function()
		local stage = fixture()
		local label = stage.Instance.new("TextLabel")
		local mark = stage:stats()
		label.Text = "Coins"
		label.Text = "Coins" -- the same value still costs a write
		label.Parent = stage.game:GetService("Workspace")
		local copy = label:Clone()
		stage.Instance.new("UICorner", copy)
		stage.Instance.fromExisting(label)
		stage:set(label, "Text", "set by the engine") -- not code's write
		local since = stage:stats(mark)
		expect(since.writes).toBe(4) -- three on the label, the corner's Parent
		expect(since.writesBy).toEqual({ ["TextLabel.Text"] = 2, ["TextLabel.Parent"] = 1, ["UICorner.Parent"] = 1 })
		expect(since.made).toEqual({ TextLabel = 2, UICorner = 1 })
		expect(since.instances).toBe(1)
		expect(since.connections).toBe(0)
		expect(stage:stats(stage:stats()).made).toEqual({})
		expect(stage:stats().made).toEqual({ TextLabel = 3, UICorner = 1 })
	end)

	describe("more of what code sees", function()
		test("an engine error is a string with no script position, as Roblox's engine raises it", function()
			local stage = fixture()
			local g = stage:require(GLOBALS)
			local part = stage.Instance.new("Part", stage.game:GetService("Workspace"))
			local function problem(run: () -> ...any): any
				local _, raised = pcall(run)
				return raised
			end
			expect(problem(function()
				(part :: any).Nope = 1
			end)).toBe('Nope is not a valid member of Part "Workspace.Part"')
			expect(problem(function()
				return (part :: any).Nope
			end)).toBe('Nope is not a valid member of Part "Workspace.Part"')
			expect(problem(function()
				(part :: any).Size = "big"
			end)).toBe("Failed to convert from 'string' into 'Vector3'")
			-- Lune's own errors arrive as its words, but as strings
			for _, run in
				{
					function()
						(part :: any).Position = "up"
					end,
					function()
						part:SetAttribute("no spaces", 1)
					end,
					function()
						part:FindFirstChild(nil :: any)
					end,
					function()
						return g.Vector3.new("up")
					end,
					function()
						return g.Enum.KeyCode.Nope
					end,
				}
			do
				expect(stage.typeof(problem(run))).toBe("string")
			end
		end)

		test("a ModuleScript made at run time runs once as itself, and stage:mock replaces one", function()
			local stage = fixture()
			local G = stage:require(GLOBALS)
			local made = stage.Instance.new("ModuleScript")
			made.Source = "return { me = script }"
			local first = G.require(made)
			expect(first.me).toBe(made)
			expect(G.require(made)).toBe(first)
			expect(function()
				G.require(stage.Instance.new("ModuleScript"))
			end).toThrow("no module file behind it")
			expect(function()
				G.require(stage.Instance.new("Folder"))
			end).toThrow("no module file behind it")
			local other = stage.Instance.new("ModuleScript")
			stage:mock(other, { mocked = true })
			expect(G.require(other).mocked).toBe(true)
			expect(function()
				stage:mock(stage.Instance.new("Folder"), 1)
			end).toThrow("stage:mock takes a path or a ModuleScript, got a Folder")
			expect(function()
				stage:mock(other)
			end).toThrow("stage:mock of a ModuleScript takes the value its requires get")
		end)

		test("stage:spy calls the module's own functions and records the calls", function()
			local stage = fixture()
			local G = stage:spy(GLOBALS)
			expect(G.typeof(1)).toBe("number")
			expect(G.typeof).toHaveBeenCalledWith(1)
		end)

		test("a module that returns a function spies, or mocks, as one mock function", function()
			local FORMAT = "fixtures/backstage/src/shared/Format.luau"
			local stage = fixture()
			local format = stage:spy(FORMAT)
			expect(stage:require(GLOBALS).require("./Format")(true)).toBe("on")
			expect(format).toHaveBeenCalledWith(true)
			expect(Playthrough.mocked(format).getMockName()).toBe("Format")
			local other = fixture()
			local mocked = other:mock(FORMAT)
			expect(other:require(GLOBALS).require("./Format")(true)).toBeNil()
			expect(mocked).toHaveBeenCalledTimes(1)
		end)

		test("Random, UserSettings, FloatCurveKey, Path2D's control points and Timestamp are there", function()
			local stage = fixture()
			local g = stage:require(GLOBALS)
			local random = g.Random.new(1)
			expect(g.typeof(random)).toBe("Random")
			expect(tostring(random)).toBe("Random")
			expect(function()
				random:Shuffle(5)
			end).toThrow("table expected, got number")
			expect(g.Random.new():NextNumber() < 1).toBe(true)

			local gameSettings = g.UserSettings():GetService("UserGameSettings")
			expect(g.UserSettings()).toBe(g.UserSettings())
			expect(g.UserSettings().GameSettings).toBe(gameSettings)
			expect(stage.UserSettings()).toBe(g.UserSettings()) -- the spec reaches the stage's own
			expect(gameSettings.SavedQualityLevel).toBe(g.Enum.SavedQualitySetting.Automatic)
			local changed = 0
			gameSettings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(function()
				changed += 1
			end)
			stage:set(gameSettings, "SavedQualityLevel", g.Enum.SavedQualitySetting.QualityLevel3)
			expect(changed).toBe(1)
			expect(function()
				g.UserSettings():GetService("Nope")
			end).toThrow("'Nope' is not a valid Service name")

			local key = g.FloatCurveKey.new(1, 2, g.Enum.KeyInterpolationMode.Linear)
			expect({ key.Time, key.Value, key.Interpolation }).toEqual({ 1, 2, g.Enum.KeyInterpolationMode.Linear })
			expect(g.typeof(key)).toBe("FloatCurveKey")

			local path = stage.Instance.new("Path2D")
			local point = g.Path2DControlPoint.new(g.UDim2.fromScale(0.5, 0.5))
			expect(g.typeof(point)).toBe("Path2DControlPoint")
			expect(point.LeftTangent).toBe(g.UDim2.new())
			expect(path:GetControlPoints()).toEqual({})
			path:SetControlPoints({ point })
			expect(path:GetControlPoints()).toEqual({ point })
			expect(path:GetControlPoint(1)).toBe(point)
			expect(function()
				path:GetControlPoint(2)
			end).toThrow("index 2 is out of range")

			local options: any = stage.Instance.new("TeleportOptions")
			expect(options.ReservedServerId).toBe("")
			options.ReservedServerId = "holding"
			options.ShouldReserveServer = true
			options:SetTeleportData({ from = "lobby" })
			expect(options.ReservedServerId).toBe("holding")
			expect(options.ShouldReserveServer).toBe(true)
			expect(options:GetTeleportData()).toEqual({ from = "lobby" })

			local input = stage.Instance.new("InputObject")
			expect({ input.KeyCode, input.UserInputType, input.Delta }).toEqual({
				g.Enum.KeyCode.Unknown,
				g.Enum.UserInputType.None,
				Vector3.zero,
			})
			stage:set("InputObject", "KeyCode", g.Enum.KeyCode.E)
			expect(stage.Instance.new("InputObject").KeyCode).toBe(g.Enum.KeyCode.E)
			expect(function()
				return (stage.Instance.new("Humanoid") :: any).FloorMaterial
			end).toThrow("Humanoid.FloorMaterial has no value in unit specs")

			local message = stage.Instance.new("TextChatMessage")
			expect(message.Timestamp.UnixTimestamp).toBe(0)
		end)

		test("a datatype given a stage instance gets the instance behind it", function()
			local stage = fixture()
			local g = stage:require(GLOBALS)
			local content = g.Content.fromObject(stage.Instance.new("Capture"))
			expect(content.SourceType).toBe(g.Enum.ContentSourceType.Object)
			expect(content.Object.ClassName).toBe("Capture")
		end)

		test("asset ids read Roblox's defaults, and an image keeps Image and ImageContent in step", function()
			local stage = fixture({ signals = "immediate" })
			local g = stage:require(GLOBALS)
			local new = stage.Instance.new
			for _, read in
				{
					{ new("ImageLabel").Image, "" },
					{ new("ImageButton").Image, "" },
					{ new("ImageButton").HoverImage, "" },
					{ new("ImageButton").PressedImage, "" },
					{ new("Sound").SoundId, "" },
					{ new("Decal").Texture, "" },
					{ new("Texture").Texture, "" },
					{ new("MeshPart").MeshId, "" },
					{ new("Animation").AnimationId, "" },
					{ new("VideoFrame").Video, "" },
					{ new("ParticleEmitter").Texture, "rbxasset://textures/particles/sparkles_main.dds" },
					{ new("ScrollingFrame").TopImage, "rbxasset://textures/ui/Scroll/scroll-top.png" },
					{ new("Sky").SkyboxBk, "rbxasset://textures/sky/sky512_bk.tex" },
				}
			do
				expect(read[1]).toBe(read[2])
			end
			local label = new("TextLabel")
			label.Text = "Play"
			expect(label.LocalizedText).toBe("Play")

			local image = new("ImageLabel")
			expect(image.ImageContent).toBe(g.Content.none)
			local heard = {}
			image:GetPropertyChangedSignal("ImageContent"):Connect(function()
				table.insert(heard, image.Image) -- already in step
			end)
			image.Image = "rbxassetid://1"
			expect(image.ImageContent).toBe(g.Content.fromUri("rbxassetid://1"))
			image.ImageContent = g.Content.fromUri("rbxassetid://2")
			expect(image.Image).toBe("rbxassetid://2")
			image.Image = "rbxassetid://2" -- no change: no event
			image.ImageContent = g.Content.none
			expect(image.Image).toBe("")
			expect(heard).toEqual({ "rbxassetid://1", "rbxassetid://2", "" })
			local part = new("MeshPart")
			stage:set(part, "MeshContent", g.Content.fromUri("rbxassetid://3"))
			expect(part.MeshId).toBe("rbxassetid://3")
		end)

		test("settings() is one GlobalSettings with its Network settings", function()
			local G = fixture():require(GLOBALS)
			expect(G.settings()).toBe(G.settings())
			expect(G.settings().Network.ClassName).toBe("NetworkSettings")
		end)

		test("on the spec's thread Wait and WaitForChild move the clock until what they wait for comes", function()
			local stage = fixture()
			local task = stage:require(GLOBALS).task
			local event = stage.Instance.new("BindableEvent")
			task.delay(2, function()
				event:Fire("late", 1)
			end)
			expect({ event.Event:Wait() }).toEqual({ "late", 1 } :: { any })
			local folder = stage.Instance.new("Folder")
			task.delay(1, function()
				stage.Instance.new("Part", folder).Name = "Late"
			end)
			expect(folder:WaitForChild("Late").Name).toBe("Late")
			expect(folder:WaitForChild("Never", 3)).toBeNil()
		end)

		test("a plugin stage gives code a plugin with toolbars, buttons, dock widgets and settings", function()
			expect(fixture():require(GLOBALS).plugin).toBeNil()
			local G = fixture({ plugin = true }):require(GLOBALS)
			local plugin = G.plugin
			local toolbar = plugin:CreateToolbar("Tools")
			expect(toolbar.ClassName).toBe("PluginToolbar")
			expect(toolbar.Parent).toBe(plugin)
			local button = toolbar:CreateButton("run", "Run the tests", "rbxassetid://1")
			expect(button.Parent).toBe(toolbar)
			expect(button.Icon).toBe("rbxassetid://1")
			expect(button.ClickableWhenViewportHidden).toBe(false)
			button:SetActive(true)
			local shown = plugin:CreateDockWidgetPluginGui("Panel", G.DockWidgetPluginGuiInfo.new(nil, true))
			expect(shown.ClassName).toBe("DockWidgetPluginGui")
			expect(shown.Enabled).toBe(true)
			expect(plugin:CreateDockWidgetPluginGuiAsync("Other", G.DockWidgetPluginGuiInfo.new()).Enabled).toBe(false)
			expect(plugin:GetSetting("theme")).toBeNil()
			plugin:SetSetting("theme", "dark")
			expect(plugin:GetSetting("theme")).toBe("dark")
		end)
	end)
end)
