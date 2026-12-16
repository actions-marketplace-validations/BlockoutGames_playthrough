# Test levels

Playthrough tests a game at three levels, with one API, one command and one report.

| Level | Where it runs | What it is for | Cost |
| ----- | ------------- | -------------- | ---- |
| **Unit** | Lune, with Roblox stand-ins | pure modules: maths, inventories, state machines | milliseconds per file |
| **Integration** | one real Roblox server in Studio, no players | modules with real services: DataStores, physics, remotes, what the game's server scripts build | one Studio start per worker (about 10 s), then milliseconds per file |
| **End-to-end** | a Studio session with 0 to 8 players | what a player does and sees | one fresh test session per file, in a Studio each worker keeps open (10 to 20 s a file) |

Write each test at the lowest level that can show the behaviour. A unit spec that outgrows the
stand-ins moves to the integration folder unchanged: `describe`, `test`, hooks, fixtures,
`expect`, mocks, fake timers and snapshots behave the same at every level.

## The layout

```text
tests/
  unit/            Lune
    shop/Prices.spec.luau
  integration/     one server, no players
    saves/Saves.spec.luau
    world/Kiosk.spec.luau
  e2e/             player sessions
    checkout/Buy.e2e.luau
```

`playthrough init` makes the three folders with a passing example in each, and writes the
runtime to `DevPackages/Playthrough`. A spec
requires it by its path from the spec's folder: `require("../../../DevPackages/Playthrough")`
from `tests/unit/shop/`.

These are the defaults; each level's `specs` in `playthrough.toml` changes its folder:

```toml
[unit]
specs = "tests/unit"

[integration]
specs = "tests/integration"

[run]              # end-to-end
specs = "tests/e2e"
```

A file belongs to a level in one of two ways:

- **By name, anywhere.** `*.unit.luau`, `*.integration.luau` and `*.e2e.luau` (and `.lua`) are
  that level's wherever they are in the project. The name wins over the folder.
- **By folder.** `*.spec.luau` and `*.test.luau` (and Jest-Lua's `.lua`) belong to the level whose
  `specs` holds them. `specs` is a folder or a glob (`"src/**/*.spec.luau"`).

A level folder inside another level's takes its own files: with `[unit] specs = "tests"` and
`[integration] specs = "tests/integration"`, `tests/integration/Saves.spec.luau` is an integration
spec and the rest of `tests` is unit. A file that a glob and a folder both claim is an error that
names both levels: move the file, give it a level suffix, or narrow a `specs`.
Hidden folders, `node_modules`, Wally's `Packages`, `DevPackages` and `ServerPackages`, and
folders with their own `playthrough.toml` (another project) are not searched.

Two other kinds of file live in the level folders:

- **Helpers.** Any other `.luau` file (`tests/unit/shop/fixture.luau`) is never run as a spec:
  put a fixture beside the specs that use it and require it by its relative path.
- **Swap files.** `Features.swap.luau` in the integration or end-to-end folder stands in for
  the game file at the same path under `src/` in the Studio test place, for both Studio levels:
  `tests/integration/Config/Features.swap.luau` replaces `src/Config/Features.luau`, to turn a
  system on for the tests only. Unit runs never see it, and the replaced file is left out of
  coverage. (`src/` is the first `[coverage] include` folder that has the file; `[studio]
  swap` names a game file whose path does not mirror.)

### Why a folder per level

- **Each level runs in a different place.** Unit specs run in Lune, with at most a small
  [stage](backstage.md) for an engine; integration specs need a server; end-to-end specs need players. A folder says which,
  before anyone opens the file.
- **CI splits by level.** `playthrough test --unit` on every push and the Studio levels on a
  runner with Studio: one flag each, no globs to keep in step.
- **End-to-end journeys cross features.** "Buy a sword and equip it" is the shop's and the
  inventory's; it doesn't belong to either feature's folder.
- **Slow tests stay visible.** A folder of end-to-end specs is the cost of the suite at a glance.

### Other layouts

- **Feature first.** `tests/shop/Prices.unit.luau`, `tests/shop/Saves.integration.luau`,
  `tests/shop/Buy.e2e.luau`: the suffix gives the level, so each feature's tests sit together.
- **Beside the code.** `src/shop/Prices.unit.luau` next to `src/shop/Prices.luau`. Rojo builds
  the spec into the game too, which is harmless: an integration spec the game builds is required
  where the game put it.

Both need no settings: suffixed files are found anywhere.

## One command

```sh
playthrough test                  # every level that has specs: unit, then integration, then end-to-end
playthrough test --unit           # one level
playthrough test --integration --e2e
playthrough run                   # the end-to-end level, as before
```

Output names each level, the exit code fails if any level failed, and the HTML report has a
kind per level (Unit, Integration, End-to-end) in its header switch, dashboard and history. The
JUnit and JSON files hold every level, each file with its `kind`. A project with only unit specs
sees what it always did.

## The integration level

Each worker opens Studio once on a test place built from your project and starts a **Run**
session: the game's server scripts run, no player joins, and every integration file of that
worker runs on that server, one after another. The game's own modules are there, and saves
are Playthrough's in-memory DataStores (`session:dataStore(name)` in a spec; the game reaches
them as [Saves](../reference/api/remotes.md#saves) shows), cleared and given the spec's `dataStores` seeds before each
file and each retry.

```luau
return Playthrough.spec({
	dataStores = { PlayerData = { Player_7 = { coins = 40 } } },
}, function()
	test("the seeded save is there", function(session)
		expect(session:dataStore("PlayerData"):GetAsync("Player_7")).toEqual({ coins = 40 })
	end)
end)
```

Playthrough, Jest-Lua and TestEZ files run as at the unit level. A spec that asks for
`clients > 0` fails with a message to move it to the end-to-end specs.

`[integration]` has its own `retries`, `maxFailures`, `timeout` (per file), `order` and `seed`;
`--grep`, `--test`, `--last-failed`, `--only-changed`, `--shard`, `--update-snapshots` and
`--coverage` work as at the other levels. Studio's `path`, `workers` and `keepLogs` are shared
by both Studio levels, in `[studio]`.

A file that errors fails alone. A file past its `timeout` fails and the session goes on to the
next file (its threads are left behind on the server). If Studio itself dies, the results
already printed are kept, the file it was on fails, and a new session runs the rest.

### Shared server, or `isolate`

Files of one worker share a server, so what one leaves behind the next can see: parts it made,
values a module kept, a running thread. DataStores are reset between files; nothing else is. Keep
integration specs tidy (clean up in `afterAll`), or set:

```toml
[integration]
isolate = true   # one Studio session per file
```

Isolation costs a Studio start per file. With the demo's five files on one worker, a shared
session took 12 s and isolated sessions 54 s.
