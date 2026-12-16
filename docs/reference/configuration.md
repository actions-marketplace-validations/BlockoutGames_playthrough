# Configuration

Playthrough reads its settings from three places, each above the one before:

1. **`playthrough.toml`** in the project folder. Every setting is optional, and a project that keeps
   every default needs no file at all. An unknown setting is an error, so a typo never goes
   unnoticed.
2. **The environment.** Every setting has a variable: `PLAYTHROUGH_RUN_WORKERS=4`,
   `PLAYTHROUGH_TERMINAL_REPORTER=dots`, `PLAYTHROUGH_COVERAGE_INCLUDE=src,lib`. Handy in CI, where
   one job can change a setting without editing the file.
3. **Command-line flags**, such as `--workers 2` or `--report out`, for one run.

`playthrough config` prints every setting as the project resolves it, and where each one came
from. `playthrough init` writes a `playthrough.toml` that sets nothing: add only what the project
changes. The VS Code extension checks the file as you type and
completes setting names.

## An example

```toml
project = "default.project.json"
builder = "rojo"

[run]                      # end-to-end specs in Studio
specs = "e2e"
workers = 2
retries = 1
maxFailures = 10           # stop early on a broken build
order = "random"           # catch specs that depend on each other

[unit]                     # unit specs in Lune
specs = "tests"
ignore = ["tests/fixtures/**"]

[coverage]
include = ["src"]
exclude = ["src/**/Generated/**"]
lines = 80                 # the run fails below 80% of lines
branches = 60
perFile = 50               # and when any one file is below 50%

[report]
open = "on-failure"        # open the report when a run fails (never in CI)

[terminal]
reporter = "dots"
slow = 2                   # mark tests slower than 2 seconds
```

Globs in `ignore` and `exclude` are relative to the project: `*` matches within a folder, `**`
any number of folders, and a pattern with no `/` matches a file name anywhere.

## Every setting

<!-- settings:start -->

### Top level

The project.

| Setting | Default | What it does |
| --- | --- | --- |
| `project` | `"default.project.json"` | The Rojo project the test place is built from. Environment: `PLAYTHROUGH_PROJECT`. |
| `builder` | `"rojo"` | What builds the place from `project`. Both read the same project files. One of: rojo, argon. Environment: `PLAYTHROUGH_BUILDER`. |
| `runtime` | `"DevPackages/Playthrough"` | Where specs require Playthrough from, as a path in the project: the copy `playthrough init` writes, or a copy of the project's own. Environment: `PLAYTHROUGH_RUNTIME`. |

### `[run]`

End-to-end specs (*.e2e.luau): Studio sessions with players, one per file; `playthrough run`, or the e2e level of `playthrough test`.

| Setting | Default | What it does |
| --- | --- | --- |
| `specs` | `"tests/e2e"` | A folder, or a glob: its *.spec.luau and *.test.luau files are end-to-end specs. *.e2e.luau files are, wherever they are. Environment: `PLAYTHROUGH_RUN_SPECS`. |
| `ignore` | `[]` | Spec files to leave out, as globs relative to the project: ["tests/e2e/slow/**"]. Environment: `PLAYTHROUGH_RUN_IGNORE`. |
| `timeout` | `300` | Seconds per spec file, Studio's start included. Environment: `PLAYTHROUGH_RUN_TIMEOUT`. |
| `retries` | `0` | Times a failed spec file runs again; a test that then passes is flaky. Environment: `PLAYTHROUGH_RUN_RETRIES`. |
| `maxFailures` | `0` | Stop starting spec files after this many failed tests. 0: never stop. Environment: `PLAYTHROUGH_RUN_MAX_FAILURES`. |
| `order` | `"path"` | The order spec files run in. random shuffles them with `seed`, to catch specs that depend on each other. One of: path, random. Environment: `PLAYTHROUGH_RUN_ORDER`. |
| `seed` | `0` | The shuffle's seed with order = random. 0: a new one each run, printed so a run can be repeated. Environment: `PLAYTHROUGH_RUN_SEED`. |
| `trace` | `"off"` | Keep each failed test's commands and screens in trace.html (--trace is on-failure). One of: off, on-failure. Environment: `PLAYTHROUGH_RUN_TRACE`. |

### `[unit]`

Unit specs (*.spec.luau, Jest-Lua's and TestEZ's too) in Lune: the unit level of `playthrough test`.

| Setting | Default | What it does |
| --- | --- | --- |
| `specs` | `"tests/unit"` | A folder, or a glob: its *.spec.luau, *.test.luau (and Jest-Lua's .lua) files are unit specs. *.unit.luau files are, wherever they are. Environment: `PLAYTHROUGH_UNIT_SPECS`. |
| `ignore` | `[]` | Spec files to leave out, as globs relative to the project: ["tests/fixtures/**"]. Environment: `PLAYTHROUGH_UNIT_IGNORE`. |
| `retries` | `0` | Times a failed spec file runs again; a test that then passes is flaky. Environment: `PLAYTHROUGH_UNIT_RETRIES`. |
| `maxFailures` | `0` | Stop after this many failed tests. 0: never stop. Environment: `PLAYTHROUGH_UNIT_MAX_FAILURES`. |
| `order` | `"path"` | The order spec files run in: path, or random with `seed`. One of: path, random. Environment: `PLAYTHROUGH_UNIT_ORDER`. |
| `seed` | `0` | The shuffle's seed with order = random. 0: a new one each run, printed. Environment: `PLAYTHROUGH_UNIT_SEED`. |

### `[integration]`

Integration specs (*.spec.luau, Jest-Lua's and TestEZ's too) on one Studio server with no players, every file of a worker in one session: the integration level of `playthrough test`.

| Setting | Default | What it does |
| --- | --- | --- |
| `specs` | `"tests/integration"` | A folder, or a glob: its *.spec.luau, *.test.luau (and Jest-Lua's .lua) files are integration specs. *.integration.luau files are, wherever they are. Environment: `PLAYTHROUGH_INTEGRATION_SPECS`. |
| `ignore` | `[]` | Spec files to leave out, as globs relative to the project: ["tests/integration/slow/**"]. Environment: `PLAYTHROUGH_INTEGRATION_IGNORE`. |
| `timeout` | `300` | Seconds per spec file inside the session; a file past it fails and the session goes on with the next. Environment: `PLAYTHROUGH_INTEGRATION_TIMEOUT`. |
| `retries` | `0` | Times a failed spec file runs again, in the same session; a test that then passes is flaky. Environment: `PLAYTHROUGH_INTEGRATION_RETRIES`. |
| `maxFailures` | `0` | Stop starting spec files after this many failed tests. 0: never stop. Environment: `PLAYTHROUGH_INTEGRATION_MAX_FAILURES`. |
| `order` | `"path"` | The order spec files run in: path, or random with `seed`, to catch files that depend on what an earlier one left on the server. One of: path, random. Environment: `PLAYTHROUGH_INTEGRATION_ORDER`. |
| `seed` | `0` | The shuffle's seed with order = random. 0: a new one each run, printed. Environment: `PLAYTHROUGH_INTEGRATION_SEED`. |
| `isolate` | `false` | A fresh Studio session for each spec file: nothing carries from file to file, at the cost of a Studio start per file. Environment: `PLAYTHROUGH_INTEGRATION_ISOLATE`. |

### `[studio]`

Roblox Studio, for the integration and end-to-end levels.

| Setting | Default | What it does |
| --- | --- | --- |
| `path` | not set | The RobloxStudioBeta executable. Default: found where Roblox installs it. Environment: `PLAYTHROUGH_STUDIO_PATH`. |
| `workers` | `1` | Studio instances run side by side for integration sessions. End-to-end files run one at a time on a machine: Studio ends every Studio's multiplayer test when one ends. Environment: `PLAYTHROUGH_STUDIO_WORKERS`. |
| `reuse` | `true` | Keep each worker's Studio open from one end-to-end spec file to the next (each file still gets a fresh test session). false: launch Studio for every file. Environment: `PLAYTHROUGH_STUDIO_REUSE`. |
| `keepLogs` | `false` | Keep the Studio logs in .playthrough/work/ (as --keep). Environment: `PLAYTHROUGH_STUDIO_KEEP_LOGS`. |
| `headed` | `false` | Show the windows of Studio and its test players (as --headed). false: on Windows they run on a desktop of their own, out of sight and never taking focus; macOS always shows them. Environment: `PLAYTHROUGH_STUDIO_HEADED`. |
| `swap` | `[]` | Game files the integration and end-to-end test place builds from a test file instead, as "game file=test file": ["src/shared/Config/Features.luau=tests/studio/Features.luau"] turns systems on for the Studio levels only. A swapped file is left out of their coverage. A `.swap.luau` file in the integration or end-to-end folder does the same with no setting: `tests/integration/Config/Features.swap.luau` stands in for `src/Config/Features.luau`. Environment: `PLAYTHROUGH_STUDIO_SWAP`. |

### `[coverage]`

What --coverage measures and what it must reach.

| Setting | Default | What it does |
| --- | --- | --- |
| `enabled` | `false` | Measure coverage on every run, as if --coverage were given; --no-coverage skips it once. Environment: `PLAYTHROUGH_COVERAGE_ENABLED`. |
| `include` | `["src"]` | Folders and files measured. Environment: `PLAYTHROUGH_COVERAGE_INCLUDE`. |
| `exclude` | `[]` | Files left out of the measure, as globs: ["src/**/Generated/**"]. Environment: `PLAYTHROUGH_COVERAGE_EXCLUDE`. |
| `lines` | `0` | The run fails below this percentage of lines run. Environment: `PLAYTHROUGH_COVERAGE_LINES`. |
| `functions` | `0` | The run fails below this percentage of functions called. Environment: `PLAYTHROUGH_COVERAGE_FUNCTIONS`. |
| `branches` | `0` | The run fails below this percentage of branch arms taken. Environment: `PLAYTHROUGH_COVERAGE_BRANCHES`. |
| `perFile` | `0` | The run fails when any one file's lines are below this percentage. Environment: `PLAYTHROUGH_COVERAGE_PER_FILE`. |
| `combine` | `false` | Hold the minimums to every level's coverage added together: a `playthrough test` that runs every level the project has checks them on the levels together, as `playthrough merge-reports` does on the reports it merges; a run of fewer levels does not. Environment: `PLAYTHROUGH_COVERAGE_COMBINE`. |
| `expressions` | `true` | Count the arms of and, or and if-expressions as branches, beside if statements. Environment: `PLAYTHROUGH_COVERAGE_EXPRESSIONS`. |
| `formats` | `["html", "lcov", "cobertura", "istanbul", "markdown"]` | What is written: html, each file with its source on the report's Coverage page (without it the page shows the totals only); lcov.info, cobertura.xml, coverage-summary.json and summary.md in the coverage folder. Environment: `PLAYTHROUGH_COVERAGE_FORMATS`. |
| `folder` | not set | Where lcov.info and the other coverage files go. Default: coverage/ inside the report folder. Environment: `PLAYTHROUGH_COVERAGE_FOLDER`. |
| `history` | `30` | Runs whose coverage the report keeps for the Coverage page's trend and comparisons, of the [report] history runs. Environment: `PLAYTHROUGH_COVERAGE_HISTORY`. |
| `watermarks` | `[50, 80]` | Percentages where the Coverage page's colors change: below the first is poor, from the second on is good. Environment: `PLAYTHROUGH_COVERAGE_WATERMARKS`. |

### `[report]`

The report folder and what is written to it.

| Setting | Default | What it does |
| --- | --- | --- |
| `folder` | `".playthrough"` | Where the report, the coverage files, the data and work files go. Environment: `PLAYTHROUGH_REPORT_FOLDER`. |
| `history` | `30` | Runs kept for the report's trends, flaky tests and comparisons. Environment: `PLAYTHROUGH_REPORT_HISTORY`. |
| `open` | `"never"` | Open the report in the browser when a run ends. Never inside CI. One of: never, on-failure, always. Environment: `PLAYTHROUGH_REPORT_OPEN`. |
| `title` | not set | The name the report shows. Default: the project folder's name. Environment: `PLAYTHROUGH_REPORT_TITLE`. |
| `junit` | not set | Always write a JUnit XML report here, as --junit does. Environment: `PLAYTHROUGH_REPORT_JUNIT`. |
| `json` | not set | Always write the raw results as JSON here, as --json does. Environment: `PLAYTHROUGH_REPORT_JSON`. |

### `[terminal]`

What a run prints.

| Setting | Default | What it does |
| --- | --- | --- |
| `reporter` | `"list"` | list: a line per test. dots: a character per test. summary: failures and totals. quiet: totals only. One of: list, dots, summary, quiet. Environment: `PLAYTHROUGH_TERMINAL_REPORTER`. |
| `color` | `"auto"` | auto follows NO_COLOR, FORCE_COLOR and CI. One of: auto, always, never. Environment: `PLAYTHROUGH_TERMINAL_COLOR`. |
| `slow` | `5` | Seconds after which a test is marked slow. 0: never. Environment: `PLAYTHROUGH_TERMINAL_SLOW`. |
| `logs` | `"on-failure"` | When to print the logs a test captured. One of: never, on-failure, always. Environment: `PLAYTHROUGH_TERMINAL_LOGS`. |

### `[ci]`

Inside CI (the CI environment variable is set).

| Setting | Default | What it does |
| --- | --- | --- |
| `annotations` | `true` | Mark failures on their spec line (GitHub Actions). Environment: `PLAYTHROUGH_CI_ANNOTATIONS`. |
| `summary` | `true` | Write results and coverage to the job's summary (GitHub Actions). Environment: `PLAYTHROUGH_CI_SUMMARY`. |
| `forbidOnly` | `true` | Fail the run when a spec file uses .only, so a focused test is never merged by mistake. Environment: `PLAYTHROUGH_CI_FORBID_ONLY`. |

### `[serve]`

`playthrough serve`, for the Studio plugin.

| Setting | Default | What it does |
| --- | --- | --- |
| `port` | `34873` | The port it listens on, on localhost. Environment: `PLAYTHROUGH_SERVE_PORT`. |
<!-- settings:end -->

## More on some settings

### `builder`

What builds the place from `project`: `"rojo"` ([Rojo](https://rojo.space)) or `"argon"`
([Argon](https://argon.wiki)). Both read the same project files, and Playthrough uses each the same
way: `build` for the place, `sourcemap` for `--coverage`. Install Argon with Rokit
(`rokit add argon-rbx/argon`): an Argon installed on its own checks for updates when it starts,
and installs them when no one is there to answer.

### `[run] specs`

Spec files are `*.e2e.luau` anywhere under this folder. In the test place, the folder is mounted
under `ReplicatedStorage.Playthrough.Root` at the same relative path, so a spec's string requires
work the same in Roblox as on disk.

### `[unit] specs`

Unit spec files are `*.spec.luau` anywhere under this folder, run by `playthrough test`, and
Jest-Lua's `*.spec.lua`, `*.test.luau` and `*.test.lua`. A Jest-Lua project with specs in
`__tests__` folders beside the code sets `specs = "src"` under `[unit]`.

### `runtime`

The path specs require Playthrough from, relative to the project. When the folder holds a runtime of
the project's own, it is mounted beside the specs. Otherwise, the copy of the runtime built into
the `playthrough` executable is mounted there, in place of the one `playthrough init` wrote. Keep the
spec folder and the runtime apart: neither may sit inside the other.

### `[coverage]`

What `--coverage` measures, the minimums below which it fails the run (lines, functions, branches
and each file), which files it writes, and where: by default `coverage/` inside the report folder,
where the HTML report's Coverage tab opens it. See [Coverage](../tools/coverage.md).

### `[run] order` and `seed`

`order = "random"` shuffles the spec files, so a spec that only passes after another one shows up.
Each run prints its seed; set `seed` (or `PLAYTHROUGH_RUN_SEED`) to that number to run the same
order again.

### `[ci] forbidOnly`

Inside CI (the `CI` variable is set, as every CI service does), a spec file that uses `.only`
(`test.only`, `describe.only`, `it.only`) fails the run before anything starts, so a test focused
while debugging never hides the rest of the suite on the main branch.

### `[report] folder`

The folder for the [HTML report](../tools/report.md), its history and the coverage files (default
`.playthrough`, which also holds Playthrough's working files in `work/`). Keep it between runs for
the trend to grow. `--report <folder>` overrides it for one run.

## Spec options

Each spec file sets its own options in `Playthrough.spec(options, body)`: `clients`, `timeout`,
`actionTimeout`, `failOnErrors` and `showChat`. They are listed in the
[API reference](api/spec.md#spec-options).

## What the runner adds to the test place

Only in `.playthrough/work/test.rbxl`, never in your project:

| Instance                                      | Is                                                    |
| --------------------------------------------- | ----------------------------------------------------- |
| `ReplicatedStorage.Playthrough.Root`          | The spec folder and the runtime, at their project paths. |
| `ReplicatedStorage.Playthrough.Channel`       | The `RemoteEvent` the server and clients talk through. |
| `ServerScriptService.PlaythroughServer`       | Starts the server harness.                            |
| `StarterPlayer.StarterPlayerScripts.PlaythroughClient` | Starts the client harness.                   |

The harness does nothing unless Studio started the session for Playthrough, so a test place
opened by hand plays normally.
