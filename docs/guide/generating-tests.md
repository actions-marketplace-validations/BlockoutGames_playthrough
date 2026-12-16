# Generating tests

Playthrough writes unit tests for a module by running it, the way EvoSuite does for Java and
Pynguin for Python. It reads the module's source to find the functions it exports, their types
and which of them specs already test, calls each untested one in a sandbox, and writes a test per
call that expects exactly what the call did: the value it returned, the error it raised, what it
changed. Every test it writes passes, so it pins down how the module behaves today; you review
the expectations, and one that looks wrong is a bug in the module.

```sh
playthrough inspect src/shared/Prices.luau     # what it exports, and what is tested
playthrough generate src/shared/Prices.luau    # write tests for what is not
playthrough test --unit tests/unit/shared/Prices.spec.luau
```

`--static` writes the older skeleton instead: tests read from the source alone, with a TODO for
each exact value ([below](#static-tests)). The same module, specs and settings always give the
same file.

## What `inspect` reads

```text
$ playthrough inspect packages/runtime/src/Shared/Protocol.luau
packages/runtime/src/Shared/Protocol.luau (Protocol)
  Protocol.mark(name: string)  line 31, untested
  Protocol.encodeCoverage(coverage: Coverage): EncodedCoverage  line 119, 1 test
  Protocol.mergeCoverage(into: Coverage, encoded: EncodedCoverage)  line 132, 1 test
  Protocol.isRobloxMessage(message: string): boolean  line 145, untested
types: Ready, Log, Reply, Command, LogEntry, StepTiming, TestStatus, TraceEntry, TestResult, FileResult, Hits, Coverage, EncodedCoverage
specs: tests/cli/coverage/coverage.spec.luau, tests/cli/report/retries.spec.luau, tests/runtime/Shared/Trace.spec.luau
```

The exports are the functions of the table the module returns (`return M`, `return { ... }`, or
either in `table.freeze(...)`):

| Written as                                     | Read as                                     |
| ---------------------------------------------- | ------------------------------------------- |
| `function M.add(a: number, b: number?): number` | a function, `b` optional, returns `number` |
| `M.add = function(a: number) ... end`          | a function                                  |
| `M.add = add` (a local function)               | a function                                  |
| `return { add = add, sub = function() end }`   | two functions                               |
| `function M:buy(name: string)`                 | a method                                    |
| `function M.label(self: M, text: string)`      | a method (its first parameter is `self`)    |
| `function M.new(...)`                          | the constructor; methods are called on what it returns |

A parameter is optional when its type ends in `?` or includes `nil`, or it is `...`. Names that
start with `_` are private and left out. `export type` and `type` declarations are listed with
their text, and the generator uses them to build arguments: a parameter of type `Range` gets
`{ low = 1, high = 1 }` when the module declares `type Range = { low: number, high: number }`.

**Which members are tested** is a heuristic, since nothing runs: a spec file whose `require`
names the module (`require("../src/Prices")` or `require(script.Parent.Prices)`) tests a
member in each `test` or `it` that calls `Alias.member(` or `Alias:member(` (Alias being the
local the require is assigned to), calls `:member(` on anything when the member is a method, or
has the member's name as a whole word in its title or in the title of a `describe` around it.

`--json` prints all of it, with each member's parameters, return type, line and the tests
(file, line, name) that cover it.

## What `generate` writes

The spec goes in the level's folder at the module's path, without `src` folders and a leading
`packages` folder: `src/shared/Prices.luau` gets `tests/unit/shared/Prices.spec.luau`
(`--level integration`: `tests/integration/...`). When the level's `specs` is a glob, or that
folder is inside another level's, the file gets the level's suffix instead
(`Prices.unit.luau`), which puts it in that level wherever it is.

Each untested function is called with arguments built from its parameter types
([the table below](#arguments)): once with an example of each, then once per edge case of each
parameter. A method is called on an object from the module's `new`. The first call becomes a
test; an edge case becomes one when it does something else (another value, error or change).
Each test is named after the call and what it did:

```luau
test("price(2) returns 20", function()
	expect(Prices.price(2)).toBe(20)
end)

test('price(-1) errors with "level must be 0 or more"', function()
	expect(function()
		Prices.price(-1)
	end).toThrow("level must be 0 or more")
end)

test('add({ "sword" }, "shield") changes items', function()
	local items = { "sword" }
	Inventory.add(items, "shield")
	expect(items).toEqual({ "sword", "shield" })
end)
```

| The call                          | The test expects                                                    |
| --------------------------------- | ------------------------------------------------------------------- |
| returned a value                  | that value: `toBe` for a number, string or boolean, `toEqual` for a table or a Roblox datatype, `toBeNil`, `toBeNan`; a function inside a table as `expect.any("function")` |
| returned several values           | each of them (up to five)                                           |
| raised an error                   | `toThrow` with its message, without the `file:line:` Luau puts in front |
| changed an argument in place      | the argument afterwards                                             |
| changed the object it was called on | the object afterwards                                            |
| called a function of a mock it was given | the call, with `toHaveBeenCalledWith` (one argument a line when they are wide) |
| called Lune's `fs`, `process`, `net` or `stdio` | the call, with `toHaveBeenCalledWith`; the spec mocks that library (`Playthrough.mock("@lune/fs")`), so the test never touches the machine |
| returned nothing and changed nothing | that it runs without an error                                    |

Two calls that would get the same name (`valid returns false`) are told apart by the first branch
one took and the other did not, read from the source: `valid returns false when profile.score < 0`,
or `unless ...` for an `else`.

### How it looks for more

The first calls only use the arguments above. From those it searches for calls that run code no
kept call ran (it counts lines and branches as `--coverage` does), for up to 20 seconds:

- **Changed arguments.** Each number, string and table of a kept call is changed one way at a
  time: a number to `0`, one more or less, its negation, its double, and the numbers the module's
  source holds and the ones either side, those it compares against first (with those it reads
  from a module it requires by path: `Config.capacity` brings the `64` of `capacity = 64` there,
  and `Config.items[id]` the keys of `items`, by path or, in a Rojo project, by instance:
  `require(ReplicatedStorage.Shared.Config)`); a string to `""`, the short strings the source holds
  (punctuation first), a string each of the module's own `string.match`, `find`, `gsub`
  and `gmatch` patterns matches and one beside it that it does not
  (`"1111-11"` and `"1111-1"` for `"^(%d%d%d%d)%-%d%d$"`), and itself followed by one of them or by a character text formats turn on
  (a space, a newline, a digit, a quote, ..., an `é`, a byte that is not UTF-8); a table loses
  its last element, repeats its first, becomes a map of its first under `text`, drops a field or
  changes one (the fields take turns, down to tables three levels deep), and an empty one
  becomes a list or a map keyed by the source's words and table field names
  (`{ tests = {} }`). A list or a string also takes each length the source compares with `#`
  (`#guests >= SEATS`, with `local SEATS = 5`) and one either side; a long list of one value is
  written as `table.create(50, 1)`.
  Before those, each argument, or field of a table argument, is made equal to another of its
  type, so a check such as `trade.from == userId` takes both ways.
  The members take turns too, so one with many changes leaves room for the rest; what a round
  has no room for runs in the next, so the search ends when nothing is left to try. A call at a
  number the source holds that takes another branch than the call it came from is kept too, so
  a test fails when a comparison moves (`>=` to `>`).
- **Arguments it learns.** An argument with no type, or one it could only build as `{}`, is first
  passed as a recording value that notes what the code does with it: the fields it reads, whether
  it adds to them (a number), joins them to text (a string), calls them or loops over them (20
  fields at most, so a loop that reads one per step learns a few). The
  next call passes a value of that shape: `total(order)` that reads `order.price * order.count`
  gets `{ count = 1, price = 1 }`. The call it builds is changed as a kept one is, so a field it
  learned is tried equal to each other argument, and a field it could not type (built as `true`)
  is tried as text and as a number (`type(message.id) == "string"`).
- **Objects.** When a call returns a table of functions (an object built by a closure, or one
  with a metatable), each of its functions is called, and called again after another of them;
  the second call is kept when it gives something else, which shows what the first one changed:

  ```luau
  test('after add(1), counter().get() returns "1 so far"', function()
  	local counter = Search.counter()
  	counter.add(1)
  	expect(counter.get()).toBe("1 so far")
  end)
  ```

- **Values one function makes and another takes.** When a function returns a table of a type
  another function's parameter has (`Timer.start(...): State`, `Timer.tick(state: State, ...)`),
  the second is called with what the first returned, and the test checks what it changed. Each
  function that returns the type is followed so, the one that returned it included (`add(cart)`
  after `cart = add(...)`: state a call returns anew):

  ```luau
  test("tick(state, 1) returns true", function()
  	local state = Timer.start(1)
  	expect(Timer.tick(state, 1)).toBe(true)
  	expect(state).toEqual({ done = true, left = 0 })
  end)
  ```

- **Functions it finds as it runs.** A function the source does not show (one added to the
  module at run time) is called too.

Types the module takes from another one it requires (by string, or by instance in a Rojo
project) are read from that module: `attempts.failed(result: Protocol.FileResult)` gets a whole
`FileResult`.

A table too long for one line is spread one field a line, as StyLua writes it; a value too big
to write (or one that holds itself) is checked by its length or its type. Long strings are
written as `string.rep(...)`.

What is not written:

- A call that crashed with a Luau error (`attempt to index nil`, `invalid argument`, ...) or
  never finished (a loop that ran too long, even one that caught the error that stopped it, or a
  wait past 2 seconds) is a **finding**: maybe a
  bug, maybe an argument the generator could not build. `generate` lists them; `--json` has them
  in `findings`.
- A call whose result holds this machine's folders (it would pass only here), and a test that
  fails when the spec is run as written (a value that changes from run to run, such as a clock)
  are **left out**, with why (`dropped` in `--json`).

Of the calls that ran, only the fewest that keep every line the others reach and every **mutant**
they catch are written. A mutant is the module with one operator changed (`<` for `<=`, `-` for
`+`, `and` for `or`, ...); a call catches it when, run against it, it does other than it did, so
its test would fail.

### What is left for you

At the unit level, the module's unit specs (those that require it) run before the tests are
written and again after, with them, and `generate` prints what they cover and what is left:

```text
lines 0% -> 91% (11/12), branches 0% -> 83% (5/6), mutation 0% -> 75% (3/4)
left 1 (no test reaches these: write a test for each):
  line 13 Grade.label: make `name == string.rep("ab", 3)` true; closest call: Grade.label("", 1)
survivors 1 (no test fails when the code changes so: check what it does):
  line 7: < -> <= in `elseif score < 0 then`
```

- **left**: each arm of a branch the tests reach but never take, with the condition that decides
  it and the way it must go (an `else` is its last condition made false; `a and b` is `a` made
  true or false), and the call the search made that came closest; and each function defined but
  never called.
- **survivors**: each mutant on a line the tests run that no test catches, with the change and
  the line's code. Mutation counts up to 60 mutants, picked evenly through the file. One that
  likely does just what the code did is marked `(likely equivalent: ...)`, so no test is chased
  for it: `x * 1` made `x / 1`, `x + 0` made `x - 0`, `>` made `>=` in
  `if value > best then best = value`, and `<` made `<=` in `table.sort`'s order function.

These are where a test written by hand is worth the most, and the only tests left to write: write
one for each in the same spec, run it, and generate again to see the lists empty. While the specs
leave some of the module unrun, functions that have tests are searched too, and a call is kept
only for a line or branch the specs miss or a mutant they let through; a module the specs cover
whole gets no new tests, only the measure, so the second run is the check.
`--json` has them as `before`, `after`, `left` and `survivors`.

The calls that become tests are run again in the order the spec runs them, so each expects what
it does after the tests before it (a module that keeps state between calls). The spec is run as
written before it is saved, twice; a test that fails either time is left out, so what is written
passes. While exploring, Lune's `fs`, `process`, `net` and `stdio` are mocks:
nothing the module does reaches the disk, other programs or the network.

### Modules that need the engine

A module whose code names `game`, `workspace`, `script`, `Instance`, `Enum`, `DateTime` or
`plugin` runs on a [stage](backstage.md): each test makes a fresh `Playthrough.backstage()` and
requires the module in it, so its services, instances and clock are the stage's.

```luau
local stage: any, Lamp: any
test.beforeEach(function()
	stage = Playthrough.backstage()
	stage:stub("StudioTestService", "GetTestArgs", function() end)
	Lamp = stage:require("src/server/Lamp.luau")
end)

test("build() returns a Part", function()
	local result = Lamp.build()
	expect(result.ClassName).toBe("Part")
	expect(result:GetFullName()).toBe("Workspace.Lamp")
end)

test('later({ "text" }) changes log', function()
	local log = { "text" }
	Lamp.later(log)
	stage:advance(3)
	expect(log).toEqual({ "text", "done" })
end)
```

- A parameter that holds a Player (typed `Player`, named `player` or `plr`, or used as one in the
  function: `.UserId`, `.Character`, `:Kick`) gets a player who joined the stage
  (`local player = stage:join(1)`), spawned (`stage:spawn(player)`) when the module reads a
  `.Character`; one typed `Model` or named `character` gets a spawned character, and one typed as
  another class the engine makes gets `Instance.new` of it.
- An engine method the stage has no stand-in for is stubbed to return nothing, in the setup, and
  the calls run again.
- An Instance a call returns is expected by its class and full name; one inside a table as
  `expect.any("Instance")`.
- What the stage printed or warned during a call is expected with `stage:output()`.
- Waits, delays and threads a call started are run first (`stage:advance`, 30 seconds at most),
  so the test checks what they changed.

An existing spec is left alone for such a module: generate its tests into a new spec.

A module that reads the clock or waits (`os.time`, `os.clock`, `task.delay`, `task.wait`, ...)
gets [fake timers](../reference/api/spec.md) in each test, with `os.time` counting from 0; the
delays a call started are run with `Playthrough.timers.advance` before the test checks what they
changed. The calls that become tests are run again with the clock moved on, and a value that
changes then reads the time: it is checked by its type (`expect.any("number")`), so the test
passes whenever it runs.

```luau
test.beforeEach(function()
	Playthrough.timers.useFake()
	Playthrough.timers.setSystemTime(0)
end)

test('later({ "text" }) changes log', function()
	local log = { "text" }
	Cooldown.later(log)
	Playthrough.timers.advance(2)
	expect(log).toEqual({ "text", "done" })
end)
```

### Arguments

| Parameter type         | Argument                  | Edge cases                                       |
| ---------------------- | ------------------------- | ------------------------------------------------ |
| `number`               | `1`                       | `0`, `-1`, `math.huge`, `0 / 0` (NaN)            |
| `string`               | `"text"`                  | `""`, `string.rep("a", 10000)`                   |
| `boolean`              | `true`                    | `false`                                          |
| `{ T }`, `{ [number]: V }` | `{ <a T> }`, `{ <a V> }`  | `{}`                                             |
| `{ [string]: V }`      | `{ text = <a V> }`, under the key a string argument gets | `{}`                                             |
| `{ [K]: V }`, other K  | `{}`                      |                                                  |
| `any`, no type         | `{}`, learned as it runs  | `1`, `"text"`                                    |
| a record or its alias  | its required fields       |                                                  |
| a record with functions (an interface) | a mock, made above the call: `Playthrough.mock({ send = function() end, ... })`, each function returning an example of its result | |
| `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim`, `UDim2` | a value | the zero or identity value          |
| `Instance`             | `Instance.new("Folder")`  |                                                  |
| a literal or a union   | its first member          | those of its first member                        |
| a function type        | a function that returns a value of its result type |                         |
| optional (`T?`)        | as `T`                    | and `nil`                                        |
| anything else          | `{}` (`{} :: any`, with a TODO, in `--static`) |                                   |

## Static tests

`playthrough generate --static` reads the source and runs nothing. For each untested function
there is one test named after what it does, and one per edge case of each parameter, with the
arguments above and a TODO for the exact value:

```luau
test("isRobloxMessage returns a boolean for a string", function()
	local result = Protocol.isRobloxMessage("text")
	-- TODO: expect(result).toEqual(<the exact value>)
	expect(typeof(result)).toBe("boolean")
end)
```

What a test checks follows the return type: `typeof(result)` for a type whose `typeof` is
known, `result == nil or typeof(result) == ...` for an optional one, `toBeDefined()` for any
other value, and `never.toThrow()` for a function that returns nothing. A method gets an
instance from the module's `new`, with arguments built the same way.

Generated tests pass `lune run check`'s formatting (StyLua), lint (Selene) and strict types. A
test can still fail: one that calls a function needing setup (a `begin` before a `match`), an
engine service Lune does not have, or a real object where the TODO asks for one. That failure
is the point: it shows what the TODO must say.

## An existing spec

If the spec is already there, `generate` adds only tests for members no spec tests, and only
names the file does not have. They go before the spec function's closing `end)`; the file's
require of the module is used, and one is added after `local Playthrough = require(...)` if
there is none. Nothing the file has is changed or removed. A file it cannot add to safely (a
TestEZ or Jest-Lua spec, or one without `local test, expect` from Playthrough) is left alone
with a message saying why. Run it again and it adds nothing.

## Options

| Option                | Does                                                                   |
| --------------------- | ---------------------------------------------------------------------- |
| `--level unit`        | The unit folder (the default); `integration` for the integration one.  |
| `--member <name>`     | Only that function's tests.                                            |
| `--static`            | Read the source only, run nothing: tests with a TODO for each exact value. |
| `--dry-run`           | Print the file it would write; write nothing.                          |
| `--json`              | Print `{ file, exists, written, alias, specs, tests: [{ name, member, kind, code, snippet }], text, problem, findings, dropped, before, after, left, survivors }`. `text` is the whole file; `snippet` is the test as a VS Code snippet (with `--static`, each argument a tab stop); `findings` and `dropped` are the calls not written, and why; `before` and `after` are `{ lines, linesTotal, branches, branchesTotal, killed, mutants }`; `left` is `{ line, member, condition, way, closest }` per branch arm no test takes (`{ line, member }` per function never called); `survivors` is `{ line, change, code, likely }` per mutant no test catches (`likely`, when set, says why it is likely equivalent). |

## In VS Code

The [extension](../tools/vscode.md#generating-tests) does the same from the editor: **Go to Test or Create Test**
goes between a module and its specs and offers to create one, a CodeLens over each function
shows its tests or generates them, and typing `test` in a spec offers a whole test for each
function of the module it requires that has none. What is left shows on its line of the module,
with a quick fix that adds a test for it to the spec.

## End-to-end specs

Unit tests come from a module's code; end-to-end tests come from the game itself.
[`playthrough survey`](../reference/cli.md#playthrough-survey) plays it once and saves what it has: remotes,
ProximityPrompts, ClickDetectors, Tools, and the buttons and text boxes a player sees on join.
From that:

- `playthrough survey --write` writes whole specs into `generated/` folders: remotes against bad
  arguments, a clean join, the interface, each prompt triggered after a walk, each ClickDetector's
  part clicked (the server's `MouseClick` must fire for that player), and each Tool equipped (the
  character holds it on the server and on the player's screen). A file you edit is never
  written over ([Specs from the survey](../reference/cli.md#specs-from-the-survey)).
- In VS Code, end-to-end specs complete with the game's elements: after `player:` a locator for
  each button and text box (`getByTestId("open-shop")`, or by text or name where there is no test
  id), `fireServer` or `invokeServer` for each remote, `triggerPrompt(...)` and `clickPart(...)`;
  inside `getByTestId("` the game's test ids, inside `fireServer("` its remotes; and typing `test`
  offers whole tests ([Completing end-to-end specs](../tools/vscode.md#completing-end-to-end-specs)).
- `playthrough survey --cached --targets --json -` prints the same as JSON, and the MCP tool
  `e2e_targets` hands it to agents ([AI agents](../tools/ai.md#mcp-server)).
- The Studio plugin's recorder writes a spec from what you do in a play session, and **Save as
  spec** puts it in your e2e folder through `playthrough serve` ([Recorder](../tools/plugin.md#recorder)).

```text
$ playthrough survey --cached --targets --json - | jq '.locators[0], .tests[0].code'
{ "code": "getByTestId(\"open-shop\")", "role": "button", "label": "Shop", "gui": "DemoGui", ... }
"test(\"clicking Shop opens what it should\", function(session)\n\tlocal player = session:client(1)\n..."
```

Every locator, remote and test comes from the last survey: survey again after the game changes.

## Limits

- A module that returns a metatable call or a value built at run time has no members to read
  (one that returns a function is called as itself).
- Generic types (`<T>`) and `typeof(...)` are not followed; their arguments get a TODO.
- The editor follows requires by path from a spec back to its module, not
  `require(script.Parent.X)`.
