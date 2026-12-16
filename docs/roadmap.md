# Roadmap

Playthrough's aim is one free, open toolkit that covers every kind of test a Roblox game needs,
from a pure function to eight players in a live session, with the tooling around it: coverage,
a Studio plugin, and CI that runs Studio for you. This page says what is built, what comes next,
and how each piece fits.

Items marked **research** depend on an engine behaviour we have not proven yet. They are listed
so the design leaves room for them, not as promises.

## Today

- End-to-end specs in real Studio sessions: 1 to 8 players, late joiners, leaving.
- Server-only end-to-end sessions (`clients = 0`), one Studio session per file.
- Locators, auto-waiting actions through `VirtualInput`, retrying assertions.
- Tests on the server with the game's real state; client functions.
- The CLI: build, run in parallel, terminal, JUnit and JSON reports, `init` and `doctor`.
- `describe` blocks with their own hooks, `only` and `skip`.
- `playthrough test`: unit specs in Lune, integration specs on a server with no players, then
  end-to-end specs, with the same API at every level and one report ([Test levels](guide/levels.md)).
- A self-test game, and unit specs that test Playthrough with its own `playthrough test`.
- Line coverage on both commands: terminal table, lcov, HTML report, threshold.
- Network conditions: a spec on 3G, 4G, Wi-Fi or a latency of its own.
- Traces: a failed test's commands with the screen after each, as an HTML page.
- The HTML report: every run's results, traces, logs and coverage in one page, with the trend,
  flaky tests and slow tests over recent runs, and CI shards merged ([HTML report](tools/report.md)).
- The world: walking, `ProximityPrompt`s, clicking parts, `SurfaceGui`s and `BillboardGui`s.
- Remote events: what clients sent and what the server sent back; firing remotes as a modified client.
- CI: a GitHub Action, failures annotated on their line, a job summary, `--shard` and `--retries`
  with flaky tests reported.
- Rojo or Argon; an agent skill for Claude Code, Codex and other agents.
- `playthrough test --watch`: each save reruns the specs it touches.
- Exploit testing: `client:fuzzServer` fires a remote with hostile arguments.
- Leak checks: `session:expectNoLeaks` finds instances an action leaves behind.
- Property-based tests: `Playthrough.check` and `Playthrough.gen`, with shrinking.
- Mutation testing: `playthrough mutate` lists the bugs no unit spec catches.

## 0.1.0: one framework for every level

Install Playthrough and nothing else, and test a game at three levels with one API, one
command and one report. Specs already written for another framework keep working.

| Level | Where it runs | What it is for | Speed |
| ----- | ------------- | -------------- | ----- |
| **Unit** | Lune, with Roblox stand-ins | pure modules: maths, inventories, state machines | milliseconds per file |
| **Integration** | one real Roblox server in Studio, no players; every integration file shares the session | modules with real services: DataStores, physics, remotes, the game's own scripts | one Studio start per worker, not per file |
| **End-to-end** | Studio sessions with 1 to 8 players | what a player does and sees | one session per file |

- **Integration level.** Shipped: `[integration]` specs on one server per Studio worker, the
  game's real modules and seeded in-memory DataStores, with retries, timeouts, `maxFailures`,
  filters, order, snapshots and coverage ([Test levels](guide/levels.md)).
- **One command.** Shipped: `playthrough test` runs every level that has specs; `--unit`,
  `--integration` and `--e2e` pick levels. `playthrough run` stays, as the end-to-end level.
- **One layout.** Shipped: `tests/unit`, `tests/integration` and `tests/e2e` by default, and
  `*.unit.luau`, `*.integration.luau` and `*.e2e.luau` anywhere.
- **One API.** `describe`, `test`, hooks, fixtures, `expect`, mocks, fake timers and snapshots
  behave the same at every level, so a unit spec that outgrows the stand-ins moves to the
  integration folder unchanged.
- **No other install.** Shipped: `playthrough init` scaffolds `tests/unit`, `tests/integration`
  and `tests/e2e` with a passing example each, and writes the runtime to `DevPackages/Playthrough`
  so specs reach it by the same require in Lune, Studio and luau-lsp (strict types included)
  ([Getting started](guide/getting-started.md)).
- **Other frameworks.**
  - **Jest-Lua** specs run unchanged at the unit and integration levels (shipped).
  - **TestEZ** specs (`return function() describe … it … expect(x).to.equal(y) end`) run
    unchanged at both levels (shipped).
  - **Any other tool** declared in `playthrough.toml` with the JUnit XML (and lcov) it writes is
    run by `playthrough test`, and its results and coverage join the one report and the exit code.
  - Playthrough writes JUnit, JSON, lcov, Cobertura and Istanbul for tools that read results.

## 0.1.0: what each part adds

Playthrough ships as four things and a command: the **runtime** (what specs
require: built into the CLI, which `init` copies into the project), the **CLI** (a Rokit tool), the **Studio plugin** and the **VS Code extension**. This is
the plan for the first release, by part. Each item gets a doc section and a spec.

### Runtime

| Feature | What it gives a spec |
| ------- | -------------------- |
| **Fixtures** | `test.extend` makes a `test` whose tests receive values set up and torn down for them (a shop with stock, a player with coins), shared across files. |
| **Matrices** | A spec's `matrix` runs it once per combination (`network = { "wifi", "3g" }`, `clients = { 1, 2 }`), each named for its values. |
| **Perf budgets** | Shipped: `expect(fn).toFinishWithin(seconds)`, and a spec's `budgets` (frame time, memory, data sent) checked on every client through each test. |
| **Accessibility checks** | Shipped: `expect(locator).toBeAccessible()`: text contrast, text size, truncated text and small touch targets, each issue with the element's path. |
| **Screen snapshots** | Shipped: `expect(locator).toMatchScreenSnapshot()`: the element's outline (what the trace shows) kept beside the spec and compared on every run. |
| **Snapshots** | `expect(value).toMatchSnapshot()` for any value, in Playthrough and Jest-Lua specs; `--update-snapshots` rewrites them. |
| **Fake timers** | `jest.useFakeTimers()`, `advanceTimersByTime`, `runAllTimers`: `task.delay` and `task.wait` without waiting. |
| **Engine stand-ins** | Unit specs get `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim2`, `Instance.new` trees with attributes and signals, and `task`, so more of a game's modules run in Lune. |
| **Remo names** | Shipped: remote recording and firing by Remo's names (`"shop.buy"`) as well as instance paths. |
| **Ordered DataStores** | Shipped: `GetOrderedDataStore` in the in-memory stores, with sorted pages, for leaderboards. |

### CLI (Rokit: `BlockoutGames/playthrough`)

| Feature | What it does |
| ------- | ------------ |
| **`--last-failed`** | Runs only the tests that failed last time. |
| **`--only-changed`** | Runs the spec files that changed since a git ref, and the specs that require changed modules. |
| **`--update-snapshots`** | Rewrites snapshots instead of comparing them. |
| **Branch coverage** | Branches of `and`/`or` and if-expressions, as well as `if` statements. |
| **Pull request coverage** | `coverage/summary.md` on every coverage run, with the changed files first; the Action posts it as one comment it keeps up to date. |
| **Shell completions** | `playthrough completions bash`, `zsh`, `fish` or `powershell`. |
| **`playthrough list`** | Every spec file and test, with its line, as JSON: what editors build their test trees from. |
| **macOS runner** | `packages/git/runner/setup.sh`: the runner kit for a Mac. |

### Studio plugin

| Feature | What it does |
| ------- | ------------ |
| **Test explorer** | Shipped: each test as a row, run one test, jump to its line, rerun failures. |
| **Watch** | Shipped: a changed file reruns the specs. |
| **Coverage** | Shipped: each script's coverage, and its uncovered lines a click away. |
| **Locator picker** | Shipped: pick an element in the Explorer or by a click in a play session and get the three best locators for it, ready to paste. |
| **Recorder** | Shipped: play the game and get spec code for what you clicked, typed and triggered, with text checks. |
| **Creator Store** | Publish the plugin so it installs with a click. |

### VS Code extension

| Feature | What it does |
| ------- | ------------ |
| **Test explorer** | Spec files and tests in VS Code's Testing view; run a file, a test or everything, unit or end-to-end. |
| **Failures inline** | A failed test's error on its line, with the run's output. |
| **Coverage** | The last coverage run in VS Code's coverage view and gutters. |
| **Commands** | Run the file, the test at the cursor, the failures; show the report; `init`, `doctor`, `serve`. |
| **Config help** | A schema for `playthrough.toml` (completion and checks through Even Better TOML), and snippets for specs. |

## Later

- **Devices**: run a spec as a phone, a tablet or a console. `VirtualInput` sends mouse, keys,
  text and pointer gestures (wheel, pan, pinch) but no touch or gamepad events, so this waits on
  the engine (research: Studio's device emulator from a script, for screen sizes alone).
- **Pixel screenshots and visual comparison** (research: capturing and reading pixels in a test
  session; screen snapshots compare outlines today).
- **Open Cloud runs** (research): server-only specs on Roblox's own servers with the Luau
  Execution API, so integration tests run on hosted runners with no Studio at all.
- **TopbarPlus** (research: whether `VirtualInput` may click inside the top-bar area).
- **Visual traces**: pictures of the screen in traces (they ship today as text outlines).
- **Backstage on its own**: the fake engine is already named **Backstage**
  (`Playthrough.backstage()`) and lives in [`packages/backstage`](../packages/backstage), which
  needs nothing from the rest of Playthrough. What's left, once its API has settled, is moving it
  to its own repository, with its own releases and docs, maintained apart from Playthrough, so
  other test runners, tools and games can use it. Playthrough then depends on it, as any other
  project would.

## How to help

Each of these will be an issue with the design written out before the code. Comment there, or
start a discussion with what your game needs tested that Playthrough cannot test yet.
