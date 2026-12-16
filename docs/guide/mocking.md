# Mocking

Playthrough's mocks are Jest-Lua's (`jest.fn`, `jest.spyOn`, the call matchers) with what Mockito
adds: whole modules and tables mocked at once, stubs by argument, strict mocks, call order and
"nothing else was called". Every mock a test makes or changes goes back as it was when the test
ends, so tests cannot leak stubs into each other.

| Call | Does |
| ---- | ---- |
| `Playthrough.mock(table)` | A copy of the table where every function is a mock that returns nil; other fields are kept, so code sees the same shape. Works on frozen tables, such as Lune's libraries. |
| `Playthrough.spy(table)` | The same, but each mock calls the real function until you stub it. |
| `Playthrough.mock(path)`, `Playthrough.spy(path)` | Unit specs: every later require of that file, or of `"@lune/<name>"`, by the modules this spec file loads gets a mocked (or spied) copy of the real module. Returns the copy. A module that returns a function gets one mock function (`spy`: calling the real one; `mock`: returning nil); so does `mock(fn)` or `spy(fn)`. |
| `Playthrough.mock(path, value)` | Unit specs: those requires get `value` instead. |
| `Playthrough.stubGlobal(name, value)` | Unit specs: the modules this spec file loads from then on see the global `name` (`print`, `warn`...) as `value`, as Vitest's `vi.stubGlobal` does; so do the modules a stage loads (`stage:require`) from then on. Returns `value`. |
| `Playthrough.when(fn, ...).returns(...)` | What a mock function does when called with these arguments. Also `.returnsOnce(...)`, `.errors(problem)` and `.calls(fn)`; each returns the stubbing, so `.returnsOnce(1).returnsOnce(2)` chains. |
| `Playthrough.strict(mock or table)` | Makes the mock, or every mock function in the table, strict ([below](#strict-mocks)). Returns what it was given. |
| `Playthrough.mocked(fn)` | The mock object behind a mock function: its `mock.calls` and Jest's methods (`mockReturnValue`, `mockClear`...). |

## Testing code that talks to the OS

A Lune script that runs a program:

```luau
-- src/hostname.luau
local process = require("@lune/process")

return function(): string
	local result = process.exec("hostname")
	return if result.ok then (string.gsub(result.stdout, "%s+$", "")) else "unknown"
end
```

Lune's libraries are frozen, so `jest.spyOn(process, "exec")` cannot patch them. Mock the
library by its name instead, before requiring the code under test:

```luau
local Playthrough = require("../DevPackages/Playthrough")
local test, expect, when = Playthrough.test, Playthrough.expect, Playthrough.when

local process = Playthrough.mock("@lune/process")
local hostname = require("../src/hostname")

return Playthrough.spec(function()
	test("reads the machine's name", function()
		when(process.exec, "hostname").returns({ ok = true, stdout = "box\n" })
		expect(hostname()).toBe("box")
		expect(process.exec).toHaveBeenCalledWith("hostname")
	end)

	test("says unknown when the program fails", function()
		when(process.exec, "hostname").returns({ ok = false, stdout = "" })
		expect(hostname()).toBe("unknown")
	end)
end)
```

`process.env`, `process.os` and the other fields are the real ones; only the functions are
mocks. `Playthrough.spy("@lune/fs")` keeps the real file system and lets you stub one call:
`when(fs.readFile, "missing.txt").errors("not found")`.

A module mock reaches only the modules required after it, and only in that spec file: the first
`mock(path)` in a file gives it modules of its own, and each later `mock(path)` makes the modules
required after it load again. Mock first, then require. Made inside a test, a module mock lasts
until the test ends.

`mock(path)` and `spy(path)` load the real module once to learn its shape. At the integration
and end-to-end levels the game's modules are real, so a path there errors; `mock(table)`,
`spy(table)`, `when` and `strict` work at every level.

To check what a script prints, stub `print` the same way, before requiring it:

```luau
local printed = Playthrough.stubGlobal("print", (Playthrough.jest.fn()))
local report = require("../src/report")
report.run()
expect(printed).toHaveBeenCalledWith("3 files checked")
```

## On a stage

`stage:mock(path)`, `stage:mock(path, value)` and `stage:spy(path)` take the same forms for the
modules of one [stage](backstage.md):

```luau
local stage = Playthrough.backstage({ side = "client" })
local sounds = stage:mock("src/client/Controllers/SoundController.luau")
local Effects = stage:require("src/client/Controllers/EffectsController.luau")

Effects.explode(Vector3.zero)
expect(sounds.play).toHaveBeenCalledWith("Explosion", expect.anything())
expect(sounds).toHaveNoOtherCalls()
```

## Stubbing by arguments

`when(fn, ...)` matches a call by its arguments: equal values (tables compared deeply), the same
count, and [asymmetric matchers](../reference/api/expect.md#asymmetric-matchers) for many values.

```luau
when(fs.readFile, "config.json").returns('{ "level": 3 }')
when(fs.readFile, expect.stringMatching("%.png$")).errors("binary file")
when(store.next).returnsOnce(1).returnsOnce(2)
```

The latest matching stub wins, once-stubs first in the order they were made. A call no stub
matches falls back to the mock's own implementation: `nil` for a mock, the real function for a
spy, or whatever `mockImplementation` set.

## Strict mocks

```luau
local fs = Playthrough.strict(Playthrough.mock("@lune/fs"))
when(fs.readFile, "a.txt").returns("hi")
fs.readFile("b.txt") -- error: fs.readFile("b.txt") matches no stub of a strict mock; its stubs: fs.readFile("a.txt")
```

A strict mock refuses every call no stub matches, and a stub a test made on it but never used
fails that test: `strict stubs never used: fs.readFile("a.txt")`.

## Checking the calls

Beside Jest's `toHaveBeenCalledWith` and the rest:

- `expect(a).toHaveBeenCalledBefore(b)`: `a`'s first call came before `b`'s.
- `expect(mock).toHaveNoOtherCalls()`: every call of the mock, or of each mock in a table, was
  matched by a call matcher that passed (`toHaveBeenCalledWith` checks the calls it matched,
  `toHaveBeenCalledTimes` and `toHaveBeenCalled` all of them). Mockito's `verifyNoMoreInteractions`.

Each call's arguments are in `Playthrough.mocked(fn).mock.calls` (`mock.calls` on a `jest.fn()`),
in order, to check by hand: Mockito's argument captor.

## After each test

Every mock made in a test is reset when the test ends, a `spyOn` puts the original back, and a
mock made before the test gets back the stubs, implementation and strictness it had. Calls
recorded stay, as in Jest; `mockClear` clears them. Specs that call `jest.restoreAllMocks()`
themselves keep working.
