# Command line

```text
playthrough test [filters...] [options]  Run every level: unit specs in Lune, then integration and end-to-end in Studio
playthrough run [filters...] [options]   Run the end-to-end specs in Roblox Studio
playthrough list                         Every spec file and test with its line, as JSON
playthrough inspect <module>             A module's functions, their types, and which are tested
playthrough generate <module>            Write tests for a module's untested functions into its spec
playthrough survey [--write]             What the game has, found by playing it; --write writes specs from it
playthrough mutate <modules...>          Put small bugs in modules and list those no unit spec catches
playthrough mcp                          Serve Playthrough's tools to AI agents (MCP over stdio)
playthrough show-report [folder]         Open the HTML report of the last runs in the browser
playthrough merge-reports <paths...>     Join the reports of several runs (CI shards) into one
playthrough serve [--port n]             Let the Studio plugin run the specs in an open Studio
playthrough init [--runtime|--agents]    Set up a project: config, example specs, runtime, AI agents
playthrough doctor                       Check that everything a run needs is here
playthrough config                       Show every setting and where it came from
playthrough hooks install|uninstall      Add git hooks that run the unit specs before commits and pushes
playthrough completions <shell>          Print shell completions: bash, zsh, fish, powershell
playthrough help                         Show the help
playthrough --version                    Print the version
```

Run every command from the folder that holds the project's `default.project.json` (or the
project named in `playthrough.toml`).

## `playthrough run`

Builds the test place, then runs each spec file in its own Roblox Studio session.

```bash
playthrough run                    # every spec file
playthrough run shop inventory     # files whose path contains "shop" or "inventory"
playthrough run --grep "buys"      # tests whose name contains "buys"
playthrough run --test "shop › buys a sword"   # one test, by its full name
playthrough run --last-failed      # only the tests that failed last time
playthrough test --integration --workers 4   # integration sessions in four Studio instances
playthrough run --shard 2/4        # the second quarter of the files, on the second of four machines
playthrough run --retries 1        # run a failed file once more; report tests that then pass as flaky
playthrough run --junit results.xml --json results.json
```

| Option             | Default                       | Meaning                                                     |
| ------------------ | ----------------------------- | ----------------------------------------------------------- |
| `--grep <text>`    |                               | Only tests whose name contains the text.                   |
| `--grep-invert <text>` |                           | Leave out tests whose name contains the text: `--grep-invert "@slow\|@perf"` skips tests named with either. `\|` separates alternatives in `--grep` too. |
| `--test <name>`    |                               | Only the test with this exact full name, describe blocks first (`"shop › buys a sword"`). |
| `--last-failed`    |                               | Only the tests that failed in the last run of the same kind, read from the report folder. A file that did not load runs whole. With no failures, nothing runs and the exit code is 0. |
| `--only-changed[=<ref>]` |                         | Only the spec files changed since `HEAD` (or since where the branch left `<ref>`), those with a `require` that names a changed module, and those that hold a changed file's path ([Git](../tools/git.md#only-what-changed)). |
| `--watch`          |                               | Run, then keep watching: each save runs again the spec files it touches (changed specs, and specs whose `require` names a changed module). Ctrl+C stops. `test` only. |
| `--workers <n>`    | `[studio] workers`, or 1     | Studio instances run side by side, 1 to 8.                  |
| `--timeout <s>`    | `[run] timeout`, or 300       | Seconds per spec file, Studio's start included.          |
| `--shard <i/n>`    |                               | Only every nth spec file, starting at the ith ([CI](../tools/ci.md#several-machines)). |
| `--retries <n>`    | `[run] retries`, or 0         | Run a failed spec file again, up to n times (0 to 5).       |
| `--junit <file>`   |                               | Also write a JUnit XML report.                              |
| `--json <file>`    |                               | Also write every result as JSON.                            |
| `--studio <path>`  | the newest installed Studio   | Use this Studio executable.                                 |
| `--config <file>`  | `playthrough.toml`            | Read this config file.                                      |
| `--trace`          |                               | Trace every spec: a failed test's commands and screens, in the [report](../tools/report.md) and `.playthrough/trace.html`. |
| `--report <folder>` | `report` in the config, or `.playthrough` | Where the [HTML report](../tools/report.md) is written. |
| `--coverage`, `--no-coverage` | `[coverage] enabled`, or off | Measure [coverage](../tools/coverage.md), or don't. |
| `--keep`           |                               | Keep the boot scripts and Studio logs in `.playthrough/work/`. |
| `--headed`         | `[studio] headed`, or off     | Show the windows of Studio and its players. Without it, Windows runs them out of sight ([Studio in the background](#studio-in-the-background)). |
| `--update-snapshots` |                             | Rewrite snapshots that do not match, and remove those of tests that are gone ([Snapshots](#snapshots)). |

### Studio in the background

On Windows, Studio runs on a desktop of its own, made for the run in your sign-in session (as
Sysinternals Desktops does): neither Studio nor the player windows it opens ever show, take
focus or get your mouse and keyboard, so you can keep working while tests run. The tests do not
need a visible screen: clicks and typing go through Roblox's virtual input, sizes and positions
come from the engine's layout, and screens are outlines of the GUI tree, not pixels. The
processes end with the run, even when it is stopped with Ctrl+C. One thing is still shared with
a Studio of your own: ending a multiplayer test ends the test in every Studio on the machine, so
a run and your own play test can still stop each other.

`--headed` (or `[studio] headed = true`, or `PLAYTHROUGH_STUDIO_HEADED=true`) shows the windows,
to watch a test or to see a Studio dialog that holds up a run. When the background desktop
cannot be made or Studio cannot start on it, the run says why and shows the windows instead.
macOS always shows them.

Each worker needs its own Studio window and memory (about 1 to 2 GB per session with its
players). End-to-end files run one worker at a time whatever `--workers` says: when a
multiplayer test ends, Studio ends the test running in every other Studio on the machine too, so
side-by-side sessions would stop each other. Spread end-to-end files over machines with
`--shard` instead. For the same reason, don't play-test in your own Studio during a run.

### Exit codes

| Code | Means                                                                        |
| ---- | ---------------------------------------------------------------------------- |
| `0`  | Every test passed (or was skipped), flaky tests included.                    |
| `1`  | A test failed, or a spec file did not run (it failed to load, timed out, or Studio quit without a result). |
| `2`  | The run could not start: no Studio, no project, a build error, a bad option. |

### Output

```text
  ✓ e2e/Shop.e2e.luau › the shop opens and closes (0.3s)
  ✗ e2e/Shop.e2e.luau › buying a sword takes the coins (5.1s)

  1) e2e/Shop.e2e.luau:24 › buying a sword takes the coins
     client 1: expect(getByTestId("coins")).toHaveText("Coins: 0"): got "Coins: 100" after 5s
     Steps: open the shop (0.4s) › buy (0.2s)
     Screen:
       - ScreenGui ShopGui
         ...
     Game errors during the test:
       [server] ServerScriptService.Shop:41: attempt to index nil with 'price'
```

A spec file that fails runs again with `--retries`, in a new Studio session. The last attempt
counts. A test that failed and then passed is **flaky**: it counts as passed, is marked `flaky`
in yellow, and is a warning annotation on GitHub, so a test that only sometimes works is seen
and fixed instead of retried forever.

Colour follows `NO_COLOR` and `FORCE_COLOR`.

Every run also writes the [HTML report](../tools/report.md) to `.playthrough/`, with each test's
error, screen, steps, trace and logs, the coverage, and the trend over recent runs. Open it with
`playthrough show-report`.

### Timings

Each Studio run's phases are in the `--json` results, in seconds, under the file's `timings`
(an integration session's go on its first file): `launch` (Studio starting and loading the
place), `wait` (a pause before the session starts), `start` (the session starting), `join` (the
players joining), `tests` and `teardown` (the session ending and Studio quitting). The place
build's seconds are `placeBuild` in the report's environment.

End-to-end files keep each worker's Studio open from one file to the next (`[studio] reuse`, on
by default): every file still gets its own fresh test session, with a new server and new
players, but Studio launches and quits once per worker. A file's `launch` is then Studio's start
for the worker's first file and Studio picking up the file for the rest, and `teardown` is the
session ending until its result reached the command line. A Studio that crashes or passes a
file's timeout is stopped and the next file opens a new one; a worker whose Studio cannot reach
the command line over localhost goes back to a Studio per file by itself.

### Traces

With `--trace` (or `trace = true` in a spec's options), every command a test sends a player is
recorded: what it was, as the test wrote it (`getByText("Buy").click()`), which client, when,
how long it took, whether it failed, and the player's screen right after it. A failed test keeps
its trace, a passing one does not, and the run writes `.playthrough/trace.html`: each failed
test's commands in order, the failed one open with its error.

```text
+0.00s ✓ client 1 · getByTestId("collect").click() (0.02s)
+0.02s ✓ client 1 · press("E") (0.02s)
+0.04s ✗ client 1 · expect(getByTestId("coins")).toHaveText("Coins: 5") (0.52s)
```

The trace is also in `--json` results, under each failed test's `trace`. Tracing costs a screen
outline per command, a few milliseconds each; a test keeps its first 300 commands.

## `playthrough test`

Runs every level that has specs, in turn: unit specs in Lune, then integration specs on a server
with no players, then end-to-end specs ([Test levels](../guide/levels.md)). `--unit`, `--integration` and
`--e2e` pick levels, and combine. Each level's output starts with its name, the exit code is 1
if any level failed, and the HTML report, JUnit and JSON files hold every level, each with its
kind. A level with no specs is skipped, unless it was asked for by name.

```bash
playthrough test                   # every level
playthrough test --unit            # the unit specs, no Studio needed
playthrough test --integration --e2e
playthrough test price --grep "level"
playthrough test --unit --junit unit.xml
```

Options: those of `run`, plus `--unit`, `--integration` and `--e2e`. `--retries` and `--timeout`
override the level's own setting (`[unit] retries`, `[integration] timeout`, `[run] timeout`);
`--workers` and `--studio` are for the Studio levels. Exit codes as for `run`.

The rest of this section is about the unit level. Unit specs are the `*.spec.luau` and
`*.test.luau` files (and Jest-Lua's `.lua`) under `[unit] specs` (default `tests/unit`), and
`*.unit.luau` files anywhere. They run in Lune, without Studio, through the same scheduler as
the other levels, so `only`, `skip`, `--grep` and timeouts behave the same; a test receives no
session.

A unit spec requires the code under test by relative path, as Roblox's require-by-string does
(`./`, `../`, `@self/` in an `init.luau`; `@lune/` for Lune's libraries), or by an alias from
the nearest `.luaurc` above the spec (`{ "aliases": { "src": "../src" } }` makes `@src/Shop` work). Requiring the runtime's
path (`../DevPackages/Playthrough`) gives the runtime built into the executable, because a
copy there may hold Roblox-only files.

Code written for Roblox requires by instance (`require(script.Parent.Module)`,
`game:GetService("ReplicatedStorage").Shared.Price`). `playthrough test` asks the builder for
the project's sourcemap and builds its instances with Lune's own Roblox library, so each file
gets a `script`, a `game` and a `workspace` with Roblox's members, and those requires load the
same files.

Every module also gets Roblox's datatypes: `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim`,
`UDim2`, `Enum`, `Instance.new` and the rest, which behave and print as Roblox's do; `typeof`
knows them. An instance made with `Instance.new` has its class's properties and attributes, and
can be parented to `workspace`, found, cloned and destroyed. What is not there is the engine
behind them: no signals (`Changed`, `ChildAdded`, `GetPropertyChangedSignal`), no physics, no
services' methods beyond `GetService`, and a part's `Position` and `CFrame` are not linked. Code
that needs those runs end to end. What a test parents to `workspace` stays there for the rest of
the run, so destroy it after the test.

In unit specs, `Playthrough.timers` (or Jest's `jest.useFakeTimers()`) puts the modules a spec
requires on a fake clock ([Fake timers](api/spec.md#fake-timers)).

### Snapshots

`expect(value).toMatchSnapshot()` keeps each spec's snapshots in `__snapshots__/<spec>.snap.luau`
beside it, for both commands ([Snapshots](api/expect.md#snapshots)). A new snapshot is written when the
run ends, and the run says so: `  2 snapshots written, 1 updated`. With `CI` set in the
environment, a missing snapshot fails the test instead. `--update-snapshots` rewrites the ones
that no longer match and removes those of tests that are gone; snapshots of skipped and failed
tests are kept.

Specs written for Jest-Lua or TestEZ run unchanged ([Jest-Lua](../migrating/jest.md), [TestEZ](../migrating/testez.md)).

## `playthrough list`

Prints every spec file and its tests as JSON, without running them: what editors build their
test trees from (the [VS Code extension](../tools/vscode.md) does).

```json
{ "version": 1, "files": [{ "file": "e2e/Shop.e2e.luau", "kind": "e2e",
  "tests": [{ "name": "the shop › opens and closes", "line": 10, "skip": false }] }] }
```

A file that fails to load has an `error` and no tests. Path filters work as for `run`. Each file
is loaded in Lune to collect its tests, as `playthrough test` does; for an end-to-end spec, a
`WaitForChild` of something the game builds as it runs gets an empty stand-in, since only test
bodies need the real game.

## `playthrough inspect`

```sh
playthrough inspect src/shared/Prices.luau [--json]
```

Reads a ModuleScript's source, without running it, and lists the functions it exports (plain
functions, methods and the `new` constructor) with their parameters, types, optional parameters
and lines, its type declarations, the spec files that require it, and the tests that cover each
function. `--json` prints it all for agents and editors. [Generating tests](../guide/generating-tests.md)
says what it reads and how it decides a function is tested.

## `playthrough generate`

```sh
playthrough generate src/shared/Prices.luau [--level unit|integration] [--member <name>] [--static] [--dry-run] [--json]
```

Writes tests for each function no spec tests yet by running it: each function is called with
arguments built from its parameter types and their edge cases, in a sandbox where Lune's `fs`,
`process`, `net` and `stdio` are mocks, and each call becomes a test that expects exactly what it
did (the value, the error, what it changed). It then searches, for up to 20 seconds, for calls
that reach code the others did not: arguments changed one way at a time and toward the numbers
and strings the source holds (and the modules it requires), strings its patterns match, the
lengths it compares, arguments made equal to one another, arguments of unknown shape learned from
what the code reads, and the functions of objects calls return, called in turn. While the specs
leave some of the module unrun, functions they test are searched too. Only the fewest calls that
keep every line reached and every mutant caught, beyond what the specs already reach and catch,
are written. At the unit level the module's unit specs run before
and after: it prints the lines, branches and mutants they cover and catch, then what is left, each
branch arm no test takes (its condition and the way it must go) and each mutant no test catches,
marked when it is likely equivalent. A module
that names the engine (`game`, `Instance`, ...) runs on a stage (`Playthrough.backstage()`) made by each
test. The spec is run
twice before it is written; what fails is left out. Calls that crashed or never finished are printed as findings. `--static`
writes tests from the source alone instead, with a TODO where the exact value is yours to write.
The spec goes in the level's folder at the module's path (`tests/unit/shared/Prices.spec.luau`).
An existing spec only gains tests: nothing it has is changed. `--member` keeps one function's
tests, `--dry-run` prints the file instead of writing it, and `--json` prints what it wrote or
would write, with each test's code, a VS Code snippet, the findings, what was left out, the
measure before and after (`before`, `after`), what is left (`left`) and the survivors. See
[Generating tests](../guide/generating-tests.md).

`--json` takes a file name for `run` and `test` (and `survey`, where `-` prints it), and no value for `inspect` and `generate`.

## `playthrough survey`

Plays the game once to see what it has: one Studio session (out of sight on Windows) with one
player and no spec. The server lists what the place holds once its scripts have run, the
player's client lists the ScreenGuis it has on join, and the game's scripts are read for the
DataStores they open.

```text
$ playthrough survey
Remotes (3): ReplicatedStorage.DemoRemotes.Collect (RemoteEvent), ReplicatedStorage.DemoRemotes.Collected (RemoteEvent), ReplicatedStorage.DemoRemotes.GetCoins (RemoteFunction)
ProximityPrompts (1): Workspace.Kiosk.Prompt "Open Kiosk"
ClickDetectors (1): Workspace.Button.Detector
ScreenGui DemoGui: 3 button(s) shown (Shop, Collect, Save), 22 hidden; 1 text box(es) (Your name)
DataStores (1): PlayerData
ModuleScripts (0)
Tools (0)
Spawns (1): Workspace.Spawn
```

| Found              | How                                                                                     |
| ------------------ | --------------------------------------------------------------------------------------- |
| Remotes            | RemoteEvents, UnreliableRemoteEvents and RemoteFunctions with their paths; a [Remo](https://github.com/littensy/remo) remote by its dotted name. A package's own remotes are left out. |
| World              | ProximityPrompts (action, object, hold time, distance), ClickDetectors, Tools, SpawnLocations. |
| Screen on join     | Each ScreenGui in the player's PlayerGui, with its buttons and text boxes: name, text, test id, and whether it shows. Roblox's own (Freecam) are left out. |
| DataStores         | Names given as a literal to `GetDataStore("...")` or `GetOrderedDataStore("...")` in the game's scripts. |
| ModuleScripts      | The game's own, from its Rojo build (not Roblox's PlayerModule, not Wally packages).     |

Everything goes to `.playthrough/survey.json`. `--json <file>` writes it elsewhere too, and
`--json -` prints only the JSON (the rest goes to stderr). `--cached` reuses the saved survey
instead of starting Studio. `--targets` makes the JSON what end-to-end specs can reach: a locator
per button and text box, each remote by the name a test gives it, the code that finds each prompt,
click detector and tool, and whole tests built from them. The [VS Code extension](../tools/vscode.md#completing-end-to-end-specs)
completes specs from `survey --cached --targets --json -`. Options: `--studio`, `--headed`,
`--keep`, `--config`.

### Specs from the survey

`--write` writes specs from the survey into each level's specs folder, under `generated/`, one
feature folder each; `--dry-run` says what it would write.

| File                                                   | Level       | Pass means                                                                 |
| ------------------------------------------------------ | ----------- | -------------------------------------------------------------------------- |
| `generated/smoke/Smoke.integration.luau`               | integration | Every server-side ModuleScript requires without an error; the server's output has no error from the game. |
| `generated/datastores/DataStores.integration.luau`     | integration | A value saved in each store is read back, updated and removed (the in-memory DataStores). |
| `generated/remotes/Remotes.e2e.luau`                   | end-to-end  | A player sends every remote nil, wrong types, huge numbers, NaN, long strings, deep tables and the other player: the game logs no error, no RemoteEvent changes the sender's leaderstats or attributes (`client:fuzzServer`), and RemoteFunctions answer instead of throwing. |
| `generated/join/Join.e2e.luau`                         | end-to-end  | The character spawns, the ScreenGuis seen on join appear, the client logs no error, and the first seconds stay within perf budgets. |
| `generated/interface/Interface.e2e.luau`               | end-to-end  | Shown text fits and shown buttons are on screen; each button shown on join passes `toBeAccessible` and takes a click; each text box takes typing. |
| `generated/world/Prompts.e2e.luau`                     | end-to-end  | The player walks to each ProximityPrompt and triggers it.                  |
| `generated/world/ClickDetectors.e2e.luau`              | end-to-end  | The player walks to each ClickDetector's part and clicks it where the camera shows it; the server's `MouseClick` fires for that player. |
| `generated/world/Tools.e2e.luau`                       | end-to-end  | Each Tool is equipped (one in StarterPack from the Backpack, any other given as a copy): the character holds it on the server and on the player's screen, with no error from the game. |

The remotes check is end-to-end because Roblox runs a remote's server handler only for a
message from a player, and an integration session has none. A spec with nothing to test (no
remotes, no prompts, no click detectors, no tools) is not written. Every generated spec passes
luau-lsp in `--!strict`.

Each file is plain Luau to read and edit, and says at its top what passing means. Its first line
holds a hash of what was written: `--write` replaces a file only while the hash still matches,
so a file you edited (or wrote yourself) is left alone and listed as `skipped`. Delete a file to
have it written again.

```bash
playthrough survey --write            # survey, then write the specs
playthrough survey --cached --dry-run # what the last survey would write
playthrough test generated            # run them
```

## `playthrough mutate`

Checks that the unit specs would notice a bug. For each module named (or each module in a folder
named), it makes copies with one small bug each, a mutant, runs the unit specs that `require` the
module against each copy, and lists the mutants no spec failed on.

```text
$ playthrough mutate src/shared/Prices.luau
src/shared/Prices.luau: 14 of 16 mutants caught (87%) by tests/unit/Prices.spec.luau
  line 12: < → <= survived    if amount < 10 then
  line 20: and → or survived    return member and amount > 0

Mutation score: 87% (14 of 16 caught)
```

A survivor is a change to the code that every test still passes: here no test buys exactly 10,
and none checks a non-member. Coverage says a line ran; a survivor says no test checks what it
does. Add the test that fails on the mutant, and it is caught next time.

| Mutation           | Becomes                                   |
| ------------------ | ----------------------------------------- |
| `<` `<=` `>` `>=`  | the same comparison with or without `=`   |
| `==` `~=`          | the other                                 |
| `+` `-` `*` `/`    | `-` `+` `/` `*`, and `+=` `-=` the same   |
| `and` `or`         | the other                                 |
| `true` `false`     | the other                                 |
| `not`              | dropped                                   |

A mutant that does not compile (a `<` inside a type) is left out. A mutant that loops forever is
stopped, and counts as caught. Some survivors change nothing a caller can see (`i < n` and
`i ~= n` in a loop that counts up by one): read each before writing a test for it.

Only unit specs run, and only those that require the module: their `require` names it, or, run
once before the mutants, they loaded it (a spec whose helper builds the path, `paths.Shop` or
`"src/" .. name`, or that loads it with `stage:require`). That first run is one pass over the
specs that do not name every module given. A spec that loads the module only through another
module counts too; one that tests it only end to end does not, and neither does a module with no
unit spec at all. The specs must pass
unmutated first. `--min-score <percent>` exits with 1 when fewer mutants are caught, for CI.
Options: `--min-score`, `--config`.

## `playthrough mcp`

An [MCP](https://modelcontextprotocol.io) server on stdin and stdout, so an AI agent can run
tests and read results through tools that answer in a few lines ([AI agents](../tools/ai.md#mcp-server)).
Logs go to stderr. Option: `--config`. Tools that run something start `playthrough` again as a
child process; `PLAYTHROUGH_MCP_CLI` names another command line for it.

## `playthrough show-report`

Opens the [HTML report](../tools/report.md) in the default browser: the report in `.playthrough/`,
or the folder you name (`playthrough show-report shards/merged`). The page needs no server.

## `playthrough merge-reports`

Joins the reports of several runs, such as the shards of a CI job, into one: their results side
by side and their coverage added up. Each path is a report folder, a folder holding report
folders, or a `data/*.json` file. The result goes to `.playthrough/`, or to `--report <folder>`.
Failed tests do not change its exit code, because each shard's own job reports them. Coverage
does: a shard run with `--shard` measures only part of the run and leaves the `[coverage]`
minimums alone, and `merge-reports` checks them on the merged coverage, exiting 1 when one is not
met. With `[coverage] combine = true`, the minimums apply to the coverage of every level given
added together (unit, integration and e2e): a `playthrough test` that runs every level the
project has checks them too, and a run of fewer levels does not. See [Merging reports](../tools/report.md#shards-merging-reports).

```bash
playthrough merge-reports shard-1 shard-2 shard-3 --report merged
```

## `playthrough serve`

Lets the [Studio plugin](../tools/plugin.md) run this project's end-to-end specs in the Studio you have
open. It listens on `localhost:34873` (`--port` to change it), reads the spec files and the
runtime from disk for each run, and prints each spec file's result as `playthrough run` does,
then the run's totals. A status line tells when the plugin connects, starts watching (with the
files each save changed) and stops watching.
The plugin's **Save as spec** writes a recording through it as a new spec in the e2e folder,
never over a file and never outside the project.
It runs until stopped with Ctrl+C. Options: `--config`, `--port`.

## `playthrough init`

Writes a `playthrough.toml` that sets nothing (every default fits the usual layout), an example spec in each level's folder
(`tests/unit`, `tests/integration`, `tests/e2e`), a minimal `default.project.json` when the
folder has no Rojo project, and the runtime at `runtime` (`DevPackages/Playthrough`) when nothing
is there, for specs' requires and editor types. It adds `.playthrough/` to `.gitignore`, and sets
up AI agents ([AI agents](../tools/ai.md#what-init-sets-up)): the skill in `.agents/skills/` and
`.claude/skills/`, the `playthrough` MCP server in `.mcp.json`, `.vscode/mcp.json` and (when
`.cursor/` exists) `.cursor/mcp.json`, a marked block in `AGENTS.md` and `CLAUDE.md` (a new
`AGENTS.md` when there is neither), and the extension in `.vscode/extensions.json`. Files that
exist are left alone, and each is named; JSON files gain only init's entry, and the runtime and
skill copies `init` wrote itself are brought up to date when they differ from the CLI's. A copy
of the project's own, or one someone edited, is never touched.

`--runtime` writes or refreshes only the runtime copy (editor types after a fresh clone).
`--agents` does only the agent setup, for a project set up before; `--no-agents` leaves it out.

## `playthrough doctor`

Checks the config, Roblox Studio, the builder (Rojo or Argon), the project, the spec folder and the runtime, and
says what is missing. Options: `--config`, `--studio`, `--runner`. Exits with `2` when something is.
It also reports the AI agent setup (the skill copies, missing, outdated or edited; the MCP configs;
the block in `AGENTS.md` and `CLAUDE.md`) as `warn` lines, with `playthrough init --agents` to fix
them; those do not count as problems.

`--runner` also checks the machine as a CI runner for Studio: that the process has a desktop
session (a runner installed as a Windows service runs in session 0, where Studio cannot open)
and that Rokit is installed ([Continuous integration](../tools/ci.md#the-runner-kit)).

## `playthrough config`

Prints every setting as this project resolves it, in `playthrough.toml`'s own form, each with
where its value came from: `default`, `playthrough.toml`, or the `PLAYTHROUGH_*` variable that set
it ([Configuration](configuration.md)).

## `playthrough hooks`

`playthrough hooks install` adds git hooks to the repository: `pre-commit` runs
`playthrough test --only-changed`, and `pre-push` runs `playthrough test`. A hook someone else
wrote is left alone, and `hooks uninstall` only removes Playthrough's own. Skip them once with
`PLAYTHROUGH_SKIP_HOOKS=1` or `git commit --no-verify` ([Git](../tools/git.md)).

## `playthrough completions`

Prints a script that completes the commands and each command's options in your shell:

| Shell      | Add this                                                                         |
| ---------- | -------------------------------------------------------------------------------- |
| bash       | `eval "$(playthrough completions bash)"` in `~/.bashrc`                          |
| zsh        | `eval "$(playthrough completions zsh)"` in `~/.zshrc`                            |
| fish       | `playthrough completions fish > ~/.config/fish/completions/playthrough.fish`     |
| PowerShell | `playthrough completions powershell \| Out-String \| Invoke-Expression` in `$PROFILE` |

## Environment

| Variable             | Meaning                                                  |
| -------------------- | -------------------------------------------------------- |
| `PLAYTHROUGH_STUDIO` | The Studio executable, when `--studio` and the config do not name one. |
| `PLAYTHROUGH_MCP_CLI` | The command line `playthrough mcp` runs tests with (default `playthrough`). |
| `PLAYTHROUGH_STOP_ON_EOF` | `1`: when the command's input closes, it stops the Studio sessions it started and exits 130. Editors set it to stop a run. |
| `NO_COLOR`           | No colour in the output.                                 |
| `FORCE_COLOR`        | Colour even when the output is not a terminal (CI logs). |
