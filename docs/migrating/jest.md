# Jest-Lua

`playthrough test` runs specs written for [Jest-Lua](https://github.com/jsdotlua/jest-lua)
unchanged, in Lune, with no Studio. A project keeps its unit suite as it is and adds
end-to-end specs beside it, with one runner and one report for both.

## Setting it up

Point `unit` at the folder that holds the specs. Jest-Lua projects usually keep them in
`__tests__` folders beside the code:

```toml
# playthrough.toml
project = "default.project.json"

[unit]
specs = "src"
```

```bash
playthrough test
playthrough test --coverage
```

Spec files are `*.spec.lua`, `*.spec.luau`, `*.test.lua` and `*.test.luau`. Rojo (or Argon, with
`builder = "argon"`) must be installed: `playthrough test` asks it for the project's sourcemap.

## What a spec can use

A Jest-Lua spec requires `JestGlobals` and the code under test by instance, and returns nothing:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local describe, it, expect, jest = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.jest

local Price = require(script.Parent.Parent.Price)

describe("Price", function()
	it.each({ { 1, 2 }, { 2, 4 } })("doubles %d to %d", function(amount, doubled)
		expect(Price.double(amount)).toBe(doubled)
	end)

	it("formats with a callback", function()
		local symbol, symbolFn = jest.fn()
		symbol.mockReturnValue("$")
		expect(Price.format(5, symbolFn)).toBe("$5")
		expect(symbol).toHaveBeenCalledWith(5)
	end)
end)
```

- **Requires by instance.** Each file gets a `script`, a `game` and a `workspace` built from the
  sourcemap as Lune's own Roblox instances: names, `Parent`, children by name, attributes,
  `FindFirstChild`, `WaitForChild`, `GetChildren`, `GetDescendants`, `GetService`, `IsA`,
  `Clone`, `Destroy`. Requiring an instance loads the file it was built from.
- **Roblox's datatypes.** `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim`, `UDim2`, `Enum`,
  `Instance.new` and the rest are there, from Lune's Roblox library, and `typeof` knows them
  ([what is there](../reference/cli.md#playthrough-test)).
  A require of `JestGlobals` (by instance or by path) gets Playthrough's stand-in; the Wally
  package is never loaded.
- **Globals.** As with Jest-Lua's `injectGlobals`, `describe`, `it`, `test`, `expect`, `jest`,
  the four hooks, `xit`, `xtest`, `fit`, `xdescribe` and `fdescribe` are globals in every spec file.
- **Tests.** `it`/`test` with `.skip`, `.only`, `.todo` and `.each` (`%s`, `%d`, `%i`, `%f`, `%j`,
  `%o`, `%p`, `%#`, `$field`), and `describe` with `.skip`, `.only` and `.each`. The third
  argument of `it` is a timeout in milliseconds. Two tests of one name are numbered: `adds tax (2)`.
- **Matchers.** Jest's value matchers, `.never`, the mock matchers and the asymmetric matchers
  (`expect.any`, `expect.anything`, `expect.objectContaining` and the rest), and `expect.extend`;
  the full list is in the [API reference](../reference/api/expect.md#expect).
- **Mocks.** `jest.fn`, `jest.spyOn`, `jest.isMockFunction`, `jest.clearAllMocks`,
  `jest.resetAllMocks` and `jest.restoreAllMocks`.
- **Snapshots.** `expect(value).toMatchSnapshot(hint?)`, saved in Playthrough's own files beside
  the spec (`__snapshots__/Price.spec.snap.luau`), not Jest-Lua's `.snap` files: the first run
  writes them ([Snapshots](../reference/api/expect.md#snapshots)). Property matchers are not supported yet.
- **Fake timers.** `jest.useFakeTimers()`, `jest.useRealTimers()`, `jest.advanceTimersByTime(ms)`,
  `jest.runAllTimers()`, `jest.runOnlyPendingTimers()`, `jest.getTimerCount()` and
  `jest.setSystemTime(ms)`. The modules a spec requires see `task.delay`, `task.wait`,
  `task.defer`, `os.clock` and `os.time` follow the fake clock, and so does each stage the test
  made (`Playthrough.backstage`). Each test starts with real time.

```lua
it("recharges after its delay, without waiting", function()
	jest.useFakeTimers()
	local onReady = jest.fn()
	Cooldown.new(5):use(onReady)
	jest.advanceTimersByTime(5000)
	expect(onReady).toHaveBeenCalledTimes(1)
end)
```

## What is not there yet

Module mocks (`jest.mock`), `done` callbacks and `expect.assertions`. A spec that uses one fails
with its name. Code under test that needs the engine itself (signals such as `Changed`, physics,
a service's methods) needs Studio: test it end to end.

A Playthrough spec (`return Playthrough.spec(...)`) and a Jest-Lua spec can sit side by side;
both report the same way, with `--grep`, `--junit`, `--json` and `--coverage`.
