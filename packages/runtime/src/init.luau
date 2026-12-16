--!strict
-- Playthrough: end-to-end tests for Roblox games. A spec file runs in a real Studio session (a
-- server and 1 to 8 clients); tests run on the server and drive each client's screen with real
-- input through locators, like Playwright.
--
--   local Playthrough = require("../DevPackages/Playthrough")
--   local test, expect = Playthrough.test, Playthrough.expect
--
--   return Playthrough.spec({ clients = 1 }, function()
--       test("the shop opens", function(session)
--           local player = session:client(1)
--           player:getByRole("button", { name = "Shop" }):click()
--           expect(player:getByText("Coins")).toBeVisible()
--       end)
--   end)
--
-- Run them with the `playthrough` command (see the README).

local Expect = require("@self/Shared/Assertions/Expect")
local Mock = require("@self/Shared/Doubles/Mock")
local Property = require("@self/Shared/Property")
local Protocol = require("@self/Shared/Protocol")
local Spec = require("@self/Shared/Spec/Spec")
local Timers = require("@self/Shared/Doubles/Timers")

local Playthrough = {}

Playthrough.version = "0.2.1" -- x-release-please-version

export type Options = Spec.Options
export type ClientFunction = Spec.ClientFunction
export type Expectation = Expect.Expectation

-- The types a spec touches. Read from the server modules inside typeof, which is never run: those
-- modules need Roblox's services, and unit specs load this module in Lune.
export type Session = typeof(require("@self/Server/Session").new(nil :: any, {}, nil :: any))
export type ClientHandle = typeof(require("@self/Server/ClientHandle").new(nil :: any, nil :: any, 1))
export type Locator = typeof(require("@self/Shared/Locator").new(nil :: any, {}))
export type RecordedEvent = typeof(require("@self/Server/Session").new(nil :: any, {}, nil :: any):remoteEvents()[1])

-- Declares a spec file: its options (clients, timeouts) and a body that registers tests.
Playthrough.spec = Spec.define

-- test(name, fn), test(name, { timeout = 60 }, fn), test.skip, test.only, test.beforeAll,
-- test.afterAll, test.beforeEach, test.afterEach. Each test receives the session.
-- test.extend({ name = function(use, context) ... end }) makes a test whose tests also receive
-- those fixtures, set up before each test and torn down after it.
Playthrough.test = Spec.test :: Spec.TestFunctionOf<Session>

-- expect(value) for plain values; expect(locator) for elements, retried until they pass;
-- expect.poll(read) to retry a server-side read.
Playthrough.expect = Expect.expect

-- describe(name, body) groups tests; its hooks apply to the tests inside. describe.skip and
-- describe.only work as test.skip and test.only do. Also reachable as test.describe.
Playthrough.describe = Spec.test.describe

-- Code a test runs on one client with client:call(fn, ...). Declare it at the spec module's
-- top level so every side knows its name.
Playthrough.clientFunction = Spec.clientFunction

-- Mock functions: jest.fn(implementation?) and jest.spyOn(table, key), with Jest-Lua's methods.
Playthrough.jest = {
	fn = Mock.fn,
	spyOn = Mock.spyOn,
	isMockFunction = Mock.isMock,
	clearAllMocks = Mock.clearAllMocks,
	resetAllMocks = Mock.resetAllMocks,
	restoreAllMocks = Mock.restoreAllMocks,
}

-- Mocking (docs/guide/mocking.md). A table: a copy whose functions are mocks returning nil (mock)
-- or calling the real ones (spy), other fields kept. A path (unit specs only): every later
-- require of that file, or of "@lune/<name>", by the modules this spec file loads gets that copy
-- of the real module, or `value` when given. Made in a test, it lasts until the test ends.
local function moduleMocks(call: string): any
	-- selene: allow(global_usage) -- the unit runner puts the loader's mocks in the run's shared _G
	local found = (_G :: any)[Protocol.MOCK_GLOBAL]
	if found == nil then
		error(`Playthrough.{call} is for unit specs; at the integration and e2e levels the game's modules are real`, 3)
	end
	return found
end

local function nameOf(path: string): string
	return (string.gsub(string.match(path, "([^/]+)$") or path, "%.luau?$", ""))
end

local function double(call: string, spy: boolean, target: any, ...: any): any
	if type(target) ~= "string" then
		return Mock.of(target, spy)
	end
	local modules = moduleMocks(`{call}(path)`)
	local value = if select("#", ...) > 0 then ... else Mock.of(modules.require(target), spy, nameOf(target))
	Mock.afterTest(modules.mock(target, value))
	return value
end

function Playthrough.mock(target: string | { [any]: any } | (...any) -> ...any, ...: any): any
	return double("mock", false, target, ...)
end

function Playthrough.spy(target: string | { [any]: any } | (...any) -> ...any): any
	return double("spy", true, target)
end

-- Unit specs: the modules this spec file loads from now on see the global `name` (print, warn...)
-- as `value`. Made in a test, it lasts until the test ends. Returns `value`.
function Playthrough.stubGlobal<T>(name: string, value: T): T
	Mock.afterTest(moduleMocks("stubGlobal").global(name, value))
	return value
end

-- when(mockFn, ...args).returns(...) / .returnsOnce(...) / .errors(problem) / .calls(fn).
Playthrough.when = Mock.when
-- strict(mock or table of mocks): calls no stub matches error; stubs a test never used fail it.
Playthrough.strict = Mock.strict
-- The mock object behind a mock function, for its jest methods and its .mock.calls.
Playthrough.mocked = Mock.lookup

-- Property-based tests: check(gens, fn, { runs?, seed? }) runs fn on generated inputs and shrinks a
-- failing one to the smallest that still fails. gen: integer, number, boolean, string, oneOf,
-- array, record.
Playthrough.check = Property.check
Playthrough.gen = Property.gen

-- Fake timers for unit specs: task.delay, task.wait, task.defer, os.clock and os.time in the
-- modules a spec requires follow a clock the spec moves. In seconds; reset after each test.
Playthrough.timers = {
	useFake = Timers.useFake,
	useReal = Timers.useReal,
	advance = Timers.advance,
	runAll = Timers.runAll,
	runOnlyPending = Timers.runOnlyPending,
	pending = Timers.pending,
	setSystemTime = Timers.setSystemTime,
}

-- A file's source for a unit spec that loads it with its own stand-ins (luau.load with its own
-- environment); with --coverage it is the instrumented copy. Give the chunk this `_G` so its
-- counts land in the run's coverage. Unit specs only.
function Playthrough.source(path: string): string
	-- selene: allow(global_usage) -- the unit loader puts the reader in the run's shared _G
	local read = (_G :: any)[Protocol.SOURCE_GLOBAL]
	assert(read, "Playthrough.source works in unit specs only")
	return read(path)
end

-- Backstage, a small Roblox engine for unit specs: a stage is one side of the game (a server, or
-- a client with its LocalPlayer) with its own DataModel from the project's sourcemap, module cache
-- and clock. stage:require loads project code in it; stage:mock, stage:stub, stage:fire,
-- stage:set, stage:callback, stage:join/leave/spawn and stage:advance drive it
-- (docs/guide/backstage.md). Unit specs only: at the integration and e2e levels the engine is real.
local function stages(): any
	-- selene: allow(global_usage) -- the unit runner puts the factories in the run's shared _G
	local factories = (_G :: any)[Protocol.BACKSTAGE_GLOBAL]
	if factories == nil then
		error("backstage() is for unit specs; at the integration and e2e levels the engine is real", 3)
	end
	return factories
end

function Playthrough.backstage(options: {
	side: ("server" | "client")?,
	userId: number?,
	signals: ("immediate" | "deferred")?,
	cloud: any,
	server: any,
	frameRate: number?,
	now: any,
}?): any
	return stages().backstage(options, Mock, Timers)
end

-- What several stages share as servers of one game do: the clock, DataStores, MessagingService
-- and MemoryStoreService. Pass it as backstage({ cloud = cloud }). `frameRate`: its stages' frames
-- a second, 60 by default; fewer make long simulations cheaper and coarsen timings to the frame.
-- `now`: the moment its clock starts at, a DateTime or a Unix time in seconds (the real time by default).
function Playthrough.cloud(options: { frameRate: number?, now: any }?): any
	return stages().cloud(options)
end

-- Jest-Lua's globals on Playthrough's runner. An integration test place puts a JestGlobals module
-- returning this where Jest-Lua's would be, so Jest-Lua specs run unchanged.
function Playthrough.jestGlobals()
	return require("@self/Shared/Spec/Jest")
end

-- The session's in-memory DataStoreService, seeded from the spec's dataStores option. The test
-- build exposes it to the game as ReplicatedStorage.Playthrough.DataStores. Server only.
function Playthrough.dataStores()
	return require("@self/Server/DataStores").shared()
end

-- Entry points of the harness scripts the runner adds to the test build.
function Playthrough.runServer(folder: Instance)
	require("@self/Server/Harness").run(folder)
end

function Playthrough.runClient(folder: Instance)
	require("@self/Client/Harness").start(folder)
end

return Playthrough
