# Specs and tests

Declaring a spec and its tests: options, `test`, `describe`, fixtures, fake timers and property-based tests.

## `Playthrough`

| Member                                   | Does                                                                  |
| ---------------------------------------- | --------------------------------------------------------------------- |
| `Playthrough.spec(options?, body)`       | Declares a spec file. `body` registers tests; it runs on the server.  |
| `Playthrough.test`                       | Registers tests and hooks (below).                                    |
| `Playthrough.describe`                   | Groups tests ([below](#describe)). The same function as `test.describe`. |
| `Playthrough.expect`                     | Assertions (below).                                                   |
| `Playthrough.jest`                       | `fn`, `spyOn` and the other mock helpers ([Mocks](expect.md#mocks)); Jest-Lua specs get it as the global `jest`. |
| `Playthrough.mock(target, value?)`, `Playthrough.spy(target)` | A table, or (unit specs) a module path or `"@lune/<name>"`, with every function a mock that returns nil, or that calls the real one; with `value`, the module's requires get it ([Mocking](../../guide/mocking.md)). |
| `Playthrough.when(fn, ...)`              | Stubs a mock function for these arguments: `.returns(...)`, `.returnsOnce(...)`, `.errors(problem)`, `.calls(fn)` ([Mocking](../../guide/mocking.md#stubbing-by-arguments)). |
| `Playthrough.strict(mock)`               | Refuses calls no stub matches; fails a test that leaves a stub unused ([Mocking](../../guide/mocking.md#strict-mocks)). |
| `Playthrough.stubGlobal(name, value)`    | The modules a unit spec file loads from then on see the global `name` as `value` ([Mocking](../../guide/mocking.md)). Unit specs only. |
| `Playthrough.mocked(fn)`                 | The mock object behind a mock function, with `mock.calls` and Jest's methods. |
| `Playthrough.timers`                     | Fake timers for unit specs ([Fake timers](#fake-timers)).             |
| `Playthrough.source(path)`               | A file's text for a unit spec that loads it itself with its own stand-ins; with `--coverage` it is the instrumented copy, counted when the chunk's environment has the spec's `_G`. Unit specs only. |
| `Playthrough.backstage(options?)`        | A stage of Backstage, a small Roblox engine that runs your game's modules in a unit spec ([Unit specs with Backstage](../../guide/backstage.md#the-api)). Unit specs only. |
| `Playthrough.cloud()`                    | What several stages share: their clock, DataStores, MessagingService and MemoryStoreService ([Unit specs with Backstage](../../guide/backstage.md#the-api)). Unit specs only. |
| `Playthrough.dataStores()`               | The session's in-memory DataStoreService on the server ([Saves](remotes.md#saves)). |
| `Playthrough.clientFunction(name, fn)`   | Declares code a test can run on one client with `client:call`. Call it at the top level of the spec module; `name` is unique across the session. |
| `Playthrough.version`                    | The runtime's version, such as `"0.1.0"`.                             |

### Types

A test's `session` is typed, so luau-lsp completes `session:client(1):getByTestId("x"):click()`
and, in `--!strict`, marks a misspelled method (`Type 'Locator' does not have key 'clik'`). The
types are exported for your own helpers:

| Type                         | Is                                                                     |
| ---------------------------- | ---------------------------------------------------------------------- |
| `Playthrough.Session`        | What each test and hook receives ([Session](players.md#session)).                |
| `Playthrough.ClientHandle`   | A player, `session:client(n)` ([Client](players.md#client)).                     |
| `Playthrough.Locator`        | Elements on one player's screen ([Locator](locators.md#locator)).                 |
| `Playthrough.RecordedEvent`  | A remote event, as `remoteEvents` and `waitForRemoteEvent` return it.  |
| `Playthrough.Expectation`    | What `expect(value)` returns.                                          |
| `Playthrough.Options`        | A spec's options.                                                      |

```luau
local function openShop(player: Playthrough.ClientHandle): Playthrough.Locator
	player:getByTestId("open-shop"):click()
	return player:getByTestId("shop")
end
```

A test of `test.extend` receives its fixtures beside the session's members, so its argument is
untyped. `expect`'s matchers complete, but an unknown one is not an error: custom matchers
(`expect.extend`) are called by name.

### Spec options

| Option          | Default | Meaning                                                                       |
| --------------- | ------- | ----------------------------------------------------------------------------- |
| `clients`       | `1`     | Players in the session at the start, 0 to 8. `0` runs the server alone ([Server-only sessions](../../guide/writing-tests.md#server-only-sessions)). |
| `timeout`       | `30`    | Seconds each test (and each hook) may take.                                   |
| `actionTimeout` | `5`     | Seconds an action waits for its element, and a locator assertion retries.     |
| `failOnErrors`  | `false` | Fail a test when the game logs an error while it runs (Roblox's own are ignored). |
| `showChat`      | `false` | Keep Roblox's chat window and bar on screen. Hidden by default: they cover the top-left corner. |
| `network`       | none    | Simulated latency, jitter and loss: `"3G"`, or `{ latency, jitter, loss }` ([Network conditions](players.md#network-conditions)). |
| `trace`         | `false` | Keep each failed test's commands and the screen after each ([Traces](../cli.md#traces)). |
| `recordRemotes` | `true`  | Record remote events for `remoteEvents` and `waitForRemoteEvent` ([Remote events](remotes.md#remote-events)). |
| `dataStores`    | none    | Saves the players start from: `{ [store] = { [key] = value } }` ([Saves](remotes.md#saves)). |
| `budgets`       | none    | Perf budgets checked on every client through each test: `{ frameTime = ms, memory = MB, dataSent = KB/s }` ([Perf budgets](expect.md#perf-budgets)). |

## `test`

| Call                                   | Does                                                         |
| -------------------------------------- | ------------------------------------------------------------ |
| `test(name, fn)`                       | A test. `fn(session)` runs on the server.                    |
| `test(name, { timeout = 60 }, fn)`     | A test with its own timeout in seconds.                      |
| `test.only(name, fn)`                  | Runs only the `only` tests of this file.                     |
| `test.skip(name, fn)`                  | Reported as skipped, not run.                                |
| `test.each(rows)(name, fn)`            | A test per row. An array row is spread into `fn`'s arguments; any other row is passed whole. In the name, `%s` takes the next argument, `%#` the row's index and `$key` a field of a table row. |
| `test.beforeAll(fn)` / `test.afterAll(fn)` | Once, before the first test of its block and after the last. |
| `test.beforeEach(fn)` / `test.afterEach(fn)` | Around every test in its block. `afterEach` runs even when the test failed. |
| `test.extend(fixtures)`                | A `test` whose tests also receive these fixtures ([Fixtures](#fixtures)). |

A test's full name is its `describe` blocks' names and its own, joined by ` › `
(`"shop › buying › takes the coins"`); full names are unique within a file, and `--grep`
matches them.

## `describe`

```luau
describe("shop", function()
    test.beforeEach(function(session)
        session:client(1):getByTestId("open-shop"):click()
    end)

    test("lists the items", function(session) ... end)

    describe("buying", function()
        test("takes the coins", function(session) ... end)
    end)
end)
```

| Call                          | Does                                                                 |
| ----------------------------- | -------------------------------------------------------------------- |
| `describe(name, body)`        | A block. Hooks registered in `body` apply to the tests inside it, nested blocks included. |
| `describe.only(name, body)`   | Runs only this block (and other `only` blocks and tests) in the file. |
| `describe.skip(name, body)`   | Skips every test inside, `only` ones included.                       |

Order: `beforeAll` runs when the first selected test of its block is reached and `afterAll`
after its last; `beforeEach` hooks run outer to inner before each test, `afterEach` inner to
outer after it. A block with no selected test runs none of its hooks. When a `beforeAll` fails,
every test in its block fails with that error and the rest of the file still runs.

## Fixtures

`test.extend(fixtures)` returns a `test` whose tests receive values set up for them and torn
down after them. A fixture is a function `(use, context)`: it sets up a value, hands it to the
test with `use(value)`, and tears it down when `use` returns. That is after the test and its
`afterEach` hooks, even when the test failed.

```luau
local shopTest = Playthrough.test.extend({
	coins = function(use)
		use(500)
	end,
	shop = function(use, context)
		local shop = Shop.new({ coins = context.coins })
		use(shop)
		shop:Destroy()
	end,
})

shopTest("buys a sword", function(context)
	local shop = context.shop
	shop:buy("sword")
	expect(shop.coins).toBe(400)
end)
```

- Every fixture the test's `extend` chain declares is set up before each of its tests, before
  the `beforeEach` hooks, whether the test reads it or not. A plain `test` sets up none.
- A test receives one table: its fixtures and, in an end-to-end spec, the session's members
  beside them (`context:client(1)` is `session:client(1)`). Its `beforeEach` and `afterEach`
  hooks receive the same table.
- Setup may wait, as a session command does: each fixture runs on its own thread until it calls
  `use`, and the next starts after that.
- Order: the fixtures of `test.extend` first, then those a later `.extend` adds; within one
  `extend`, by name. A fixture reads the ones it needs from its own `context`. Teardown goes in
  reverse: a fixture comes down before the ones it read.
- `shopTest.extend({ ... })` adds more, and replaces a fixture of the same name. An extended
  test has `skip`, `only`, `describe` and the four hooks, as `test` does.
- A fixture that fails, or returns without calling `use`, fails the test with its name:
  `fixture "shop" failed: ...`. So do two fixtures that read each other.

A fixture that reads one set up after it starts that one there and then. Luau cannot wait inside a
table read, so that one must reach `use` without waiting. One that waits goes in an earlier
`extend`, so it is ready first:

```luau
local playerTest = Playthrough.test.extend({
	player = function(use, session)
		local player = session:client(1)
		player:getByTestId("tutorial-skip"):click()
		use(player)
	end,
})

local shopTest = playerTest.extend({
	shopOpen = function(use, context)
		context.player:getByRole("button", { name = "Shop" }):click()
		use(context.player)
		context.player:press("Escape")
	end,
})

shopTest("buys a sword", function(context)
	context.shopOpen:getByText("Sword"):click()
end)
```

## Fake timers

In a unit spec, `Playthrough.timers` takes over time for the modules the spec requires:
`task.delay`, `task.wait`, `task.defer`, `os.clock` and `os.time` follow a clock the test moves,
so code that waits runs at once. Times are seconds. Every test starts with real time.
While fake time is on, it moves each [stage](../../guide/backstage.md) the test made as well:
`advance` advances the stage's clock, `runAll` and `runOnlyPending` run its waits and delays,
and `pending` counts them (stages on one cloud share one clock, moved once).

| Call                            | Does                                                            |
| ------------------------------- | --------------------------------------------------------------- |
| `timers.useFake()`              | Starts fake time.                                               |
| `timers.useReal()`              | Back to real time; timers still pending are dropped.            |
| `timers.advance(seconds)`       | Moves the clock on, running each timer that falls due, in order. |
| `timers.runAll()`               | Runs timers until none are left, those they schedule included.  |
| `timers.runOnlyPending()`       | Runs the timers pending now, not the ones they schedule.        |
| `timers.pending()`              | How many timers are waiting.                                    |
| `timers.setSystemTime(seconds)` | What `os.time()` returns from now on.                           |

```luau
local timers = Playthrough.timers

test("the ability recharges after five seconds", function()
	timers.useFake()
	local cooldown = Cooldown.new(5)
	cooldown:use()
	timers.advance(4.9)
	expect(cooldown.ready).toBe(false)
	timers.advance(0.1)
	expect(cooldown.ready).toBe(true)
end)
```

`playthrough test` gives every module except the runtime's own a `task` and an `os` that check
the fake clock, so Playthrough's timeouts keep real time. A `task.wait` in the test itself waits
until the clock moves: start the code that waits with `task.spawn`, then advance. In Studio the
engine's own `task` is used, so fake timers are for unit specs. Jest-Lua specs have
`jest.useFakeTimers()` and the rest, in milliseconds ([Jest-Lua](../../migrating/jest.md)).

## Property-based tests

`Playthrough.check(gens, fn, options?)` calls `fn` with values from `gens`, 100 times by default,
from small values to larger ones. When a call fails, it tries smaller values until none fails,
and fails the test with the smallest input and the seed that repeats the run. Pure Luau, so it
works at every level.

```luau
local check, gen = Playthrough.check, Playthrough.gen

test("sorting keeps every item", function()
	check({ gen.array(gen.integer(-100, 100)) }, function(list)
		expect(#Inventory.sort(list)).toBe(#list)
	end)
end)
```

```text
property failed after 37 cases (repeat it with seed = 81231): smallest failing input: { -1, 0 }
expected 1 to be 2
```

| Generator                     | Makes                                              | Shrinks toward          |
| ----------------------------- | -------------------------------------------------- | ----------------------- |
| `gen.integer(min?, max?)`     | Whole numbers, -1000 to 1000 by default             | 0, or the nearest bound |
| `gen.number(min?, max?)`      | Numbers, -1000 to 1000 by default                   | 0, then whole numbers   |
| `gen.boolean()`               | `true` or `false`                                   | `false`                 |
| `gen.string(maxLength?)`      | Letters, digits, spaces and `_-!?`, up to 20 long   | shorter, then earlier letters |
| `gen.oneOf(...)`              | One of the values given                             | the first value         |
| `gen.array(gen, maxLength?)`  | Arrays up to 20 long                                | shorter, then smaller items |
| `gen.record({ key = gen })`   | Tables with a value for each key                    | each value              |

`options.runs` sets how many calls (default 100); `options.seed` repeats a failed run exactly.
Without a seed each run draws new inputs, so a property keeps looking for new failures.
