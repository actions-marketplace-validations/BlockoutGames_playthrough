# Changelog

Every notable change to Playthrough. From 0.2.0 on, release-please writes each entry from the
commit titles (`type(scope): subject`); versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.1](https://github.com/BlockoutGames/playthrough/compare/v0.2.0...v0.2.1) (2026-12-13)


### Documentation

* **action:** orange branding and a clearer marketplace description ([#23](https://github.com/BlockoutGames/playthrough/issues/23)) ([779421f](https://github.com/BlockoutGames/playthrough/commit/779421f28cc6547240b0be57a814c244c61976df))

## [0.2.0](https://github.com/BlockoutGames/playthrough/compare/v0.1.1...v0.2.0) (2026-12-13)


### Features

* **ci:** release by pull request with release-please ([#19](https://github.com/BlockoutGames/playthrough/issues/19)) ([7eafd46](https://github.com/BlockoutGames/playthrough/commit/7eafd4630f1de7e4e1751bdf7f76f076e1af1e3e))


### Miscellaneous

* **runtime:** drop the Wally package ([#18](https://github.com/BlockoutGames/playthrough/issues/18)) ([510f28b](https://github.com/BlockoutGames/playthrough/commit/510f28bdf38090e7467153a69cd0199a246dd48c))

## [0.1.1] - 2026-12-13

The first release on every channel. 0.1.0 reached only GitHub Releases (and so Rokit): its
release run stopped partway, and published releases here cannot change.

### Fixed

- The release builds every platform: `bundle --target` passed its value along with `assert`'s message.
- A release whose major tag (`v0`) the tag rules refuse warns instead of failing, so the container
  image, Wally, the Visual Studio Marketplace and Open VSX still publish.

## [0.1.0] - 2026-12-13

The first release.


### Added

- Tests generated from the code, as IntelliJ does for JUnit: `playthrough inspect <module>`
  lists a module's exported functions, methods and constructor with their parameters, types and
  lines, its types, and which spec tests cover each; `playthrough generate <module>` writes a
  test for each untested function into its spec (`tests/unit/<path>.spec.luau`), with arguments
  built from the types, edge cases per parameter type (0, negative, huge and NaN numbers, empty
  and long strings, empty tables, nil for optional parameters, both booleans, zero Roblox
  datatypes) and checks that run, with a TODO for each exact value. An existing spec only gains
  tests. `--json` on both for agents and editors; `--level`, `--member`, `--dry-run`.
- VS Code: **Go to Test or Create Test** (Ctrl+Shift+T) between a module and its specs, a
  CodeLens over each exported function ("N tests" or "Generate test"), and completion of whole
  tests for the untested functions of the module a spec requires.
- Types for end-to-end specs: a test's `session`, `session:client(n)` and locators have real
  types (`Playthrough.Session`, `ClientHandle`, `Locator`, `RecordedEvent`), so luau-lsp
  completes them and strict mode marks a misspelled method.
- End-to-end specs from the survey: `playthrough survey --targets` (with `--json`) gives a locator
  per button and text box, each remote, prompt and click target as code, and whole tests; VS Code
  completes e2e specs from it, and the MCP tool `e2e_targets` hands it to agents. `survey --write`
  also writes `ClickDetectors.e2e.luau` (each part clicked, the server sees the click) and
  `Tools.e2e.luau` (each tool equipped), and the generated specs pass `--!strict`.
- The plugin's recorder saves to disk: **Save as spec** has `playthrough serve` write the
  recording as a new spec in the e2e folder (`POST /api/save-spec`), never over a file and never
  outside the project.

- The `playthrough` command: `run`, `test`, `init`, `doctor`, `help` and `--version`. `run` builds the
  test place with Rojo, runs each spec file in its own Studio session (`--workers` side by side),
  and reports to the terminal, JUnit XML (`--junit`) and JSON (`--json`).
- The runtime: `Playthrough.spec`, `test` (with `skip`, `only` and the four hooks), `describe`
  blocks (with their own hooks, `describe.only` and `describe.skip`), `expect` with value
  matchers, locator matchers that retry, and `expect.poll`.
- `playthrough test`: unit specs (`*.spec.luau`) in Lune with the same API and the same
  scheduler as end-to-end specs; requires resolve as Roblox's require-by-string does.
- The integration level and one command for every level: `[integration]` specs (Playthrough,
  Jest-Lua or TestEZ) run on a real server with no players, all of a worker's files in one Studio
  session (`isolate = true` for one each), with the game's modules and seeded in-memory
  DataStores. `playthrough test` runs unit, integration and end-to-end specs in turn (`--unit`,
  `--integration`, `--e2e` pick), into one report whose third kind is "integration". Specs live
  in `tests/unit`, `tests/integration` and `tests/e2e` by default, or anywhere as `*.unit.luau`,
  `*.integration.luau` and `*.e2e.luau`. Studio settings moved to `[studio]` (`path`, `workers`,
  `keepLogs`). Each Studio run's phases (launch, wait, start, join, tests, teardown) are in the
  JSON results as `timings`.
- `[coverage] enabled` and `--no-coverage`; each level's last coverage stays on the report, marked
  with the run it came from, when a run doesn't measure it.
- Line coverage with `--coverage` on `run` and `test`: a Luau instrumenter that keeps line
  numbers, counters gathered from the server and every client, a terminal table, `lcov.info`,
  an HTML report and `coverageThreshold`; function coverage (calls per function) and branch
  coverage (each arm of an `if`, the implied `else` included), in the table and `lcov.info`.
- An HTML report from every `run` and `test` (`.playthrough/index.html`, `playthrough show-report`):
  one self-contained page with a dashboard, each test's error, screen, steps, trace and logs (in
  a pane beside the list on a wide screen), failures grouped by error, flaky tests, performance,
  the history of the last 30 runs (tests per run, time per run, the flakiest and the slowest
  tests) and the coverage with each file's source. `playthrough merge-reports` joins the reports of CI shards,
  coverage included.
- Coverage on the report's Coverage tab, in the same `index.html`: an overview with each total,
  its change and meter, the minimums met or missed, the trend, a comparison with any earlier run,
  the spread of files and the biggest gaps; a folder tree and a sortable, filterable table of
  every file, coloured by `[coverage] watermarks`; and each file's highlighted source with branch
  arms and keys to step through the lines not run, beside the table from 1200px wide. Coverage
  history is kept with the test history. `cobertura.xml`, `coverage-summary.json` and
  `summary.md` sit beside `lcov.info` in `.playthrough/coverage/`, and a run removes the pages
  the earlier separate coverage site left there.
- Branch coverage of `and`, `or` and if-expressions, beside `if` statements.
- The HTML report shows what changed since the last run (new failures, still failing, fixed),
  failures grouped by error, pass-rate, test and duration trends, flaky and slowest tests, each
  test's history with when it first failed and how unstable it is, expected and received diffs
  with the source around the failing line, retry attempts, a steps waterfall, filterable logs, a
  copyable command to run a test again and Open in editor; a file tree, grouping, sorting and
  keyboard shortcuts; a comparison with any kept run, an environment panel, JSON download, and
  light and dark themes. It stays quick with thousands of tests.
- The HTML report is a new app (Preact and Tailwind, built from `packages/report-app` into
  `packages/cli/src/report/bundle.luau`, so the CLI still needs no Node): a sidebar with the
  levels, a search over pages, tests and files (`Ctrl K`), a folder tree-table of the covered
  files, the open test or file in a panel that scrolls on its own to its last line, and a calmer
  look in light and dark. Old report links still open the same view. `lune run check` and CI fail
  when the committed bundle is older than the app's source.
- `playthrough list` (every spec file and test with its line, as JSON), `--test` (one test by
  its full name) and `--last-failed`.
- `playthrough completions bash|zsh|fish|powershell`.
- `--only-changed[=<ref>]` on `test` and `run`: the spec files git says changed, and those whose
  requires name a changed module. `playthrough hooks install` adds a pre-commit hook that runs it
  and a pre-push hook that runs every unit spec.
- `playthrough.toml` in sections, with many more settings: `[run]` and `[unit]` (ignore globs,
  retries, maxFailures, random order with a seed), `[coverage]` (include and exclude globs, line,
  function, branch and per-file minimums, which files to write, expression branches, history,
  watermarks), `[report]` (open on failure, title), `[terminal]`, `[ci]` (forbidOnly fails a CI
  run that has `.only`) and `[serve]`. Every setting can come from a `PLAYTHROUGH_*` variable;
  `playthrough config` shows each one and where it came from; `playthrough init` writes them all,
  commented out; the VS Code schema and the docs' table are generated from the same list. An old
  flat key says where it moved.
- The VS Code extension (`packages/vscode`): spec files and tests in the Testing view, runs of a
  file, a test or the failures, errors at their line, coverage in the editor, a schema for
  `playthrough.toml`, and snippets.
- `packages/git/runner/setup.sh`: the runner kit for macOS; `doctor --runner` checks a Mac's desktop session.
- The runner kit sets up GitLab CI runners too: `setup.ps1 -Provider gitlab` and
  `setup.sh --provider gitlab` install GitLab Runner (checked against GitLab's SHA-256 list),
  register it with a `glrt-` token passed only through the environment, and run it in the
  signed-in session (a scheduled task or LaunchAgent, never a service).
  `packages/git/runner/gitlab/playthrough.gitlab-ci.yml` adds `playthrough:unit` and
  `playthrough:e2e` jobs to include, with JUnit results, Cobertura coverage in merge request
  diffs and the coverage total.
- The runner kit gains `update` and `remove` scripts and job hooks that close a Studio a crashed
  job left open and clear old work folders, plus CI files for GitHub Actions, Azure Pipelines,
  Bitbucket and Forgejo or Gitea. Git hooks (`packages/git/hooks`, and ids for the pre-commit
  framework) run the unit specs before each commit and push.
- GitHub Actions: failures annotated on their spec line, a job summary with results and
  coverage, and a composite action (`BlockoutGames/playthrough@v0`) that installs and runs the
  executable and, on a pull request, keeps one comment with the coverage summary up to date.
- `--shard i/n` to split spec files across machines, and `--retries n` (or `retries` in
  `playthrough.toml`) to run a failed file again and report tests that then pass as flaky.
- A runner kit for CI: `packages/git/runner/setup.ps1` turns a Windows machine into a self-hosted Studio
  runner (Rokit, the GitHub runner in the user's session at log on, no sleep or lock), and
  `playthrough doctor --runner` checks a runner from inside a job.
- Studio runs in the background on Windows: Studio and its player windows start on a desktop of
  their own, so they never show or take focus, and end with the run. `--headed`, `[studio] headed`
  or `PLAYTHROUGH_STUDIO_HEADED` shows them; a machine where the desktop cannot be made shows them
  with a note.
- The Studio plugin and `playthrough serve`: a Playthrough panel that runs spec files in the
  open Studio against the game as it is, showing each test's result there and in the terminal.
  Releases attach `Playthrough.rbxm`.
- The plugin's locator picker and recorder: select a GUI element (in the Explorer, or by a click
  in a play session) for the three best locators that find it alone, as code to copy with the
  reason for each; and record a play session (buttons clicked, text typed, prompts triggered,
  parts clicked, texts checked) as a spec file to copy or save as a ModuleScript.
- Jest-Lua compatibility: `playthrough test` runs specs written for Jest-Lua unchanged (`*.spec.lua`,
  `*.test.lua(u)`, files that return nothing, `JestGlobals` by instance or as globals,
  `it.each`, `it.todo`, `xit`/`fit`), and gives every file a `script` and `game` from the
  project's sourcemap so `require(script.Parent.Module)` works in Lune. Mocks (`jest.fn`,
  `jest.spyOn`) and Jest's matchers and asymmetric matchers are in `expect` for every spec.
- TestEZ compatibility: `playthrough test` runs TestEZ specs unchanged (a `.spec` file that
  returns a function): `describe`, `it`, the FOCUS/SKIP/FIXME variants, `FOCUS()`, `SKIP()`,
  `fail()`, the four hooks with TestEZ's context, and `expect(x).to.equal(y)` with `never`, `ok`,
  `a`, `near`, `throw` and `expect.extend`, failing with TestEZ's messages. A require of `TestEZ`
  gets the adapter, and `[ci] forbidOnly` sees `FOCUS` (docs/testez.md).
- Seeded saves: a spec's `dataStores` option starts players from given saves in an in-memory
  DataStoreService (`ReplicatedStorage.Playthrough.DataStores` in the test build), and
  `session:dataStore(name)` reads what the game saved.
- Argon as well as Rojo builds the test place: `builder = "argon"` in `playthrough.toml`.
- An agent skill (`skills/playthrough/SKILL.md`) that `init` installs for Claude Code, Codex and
  other agents ([AI agents](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/ai.md)).
- No other install: `playthrough init` scaffolds `tests/unit`, `tests/integration` and
  `tests/e2e` with a passing example each, a minimal `default.project.json` in a folder with no
  Rojo project, and the runtime at `DevPackages/Playthrough` when no Wally install is there, so
  specs' requires and luau-lsp's strict types work without Wally. Runs use the copy built into the
  CLI; `init` updates the written copy when it differs and `doctor` says when it does. It never
  overwrites a file and says what it left. The Wally package keeps working as before.
- Fixed: the runtime built into the CLI kept its exported types (the bundler made them local), a
  project with no scripts yet builds (Rojo's sourcemap is `null`), and the runtime type-checks
  with luau-lsp outside a Rojo sourcemap.
- Network conditions: `network = "3G"` (or `{ latency, jitter, loss }`) in a spec runs it through
  Studio's network simulator; Studio's own settings are put back after, even after a timeout.
- Traces (`--trace`, or `trace = true` in a spec): each failed test's commands with the screen
  after each, in `.playthrough/trace.html` and the JSON results.
- `expect.soft`: a failure is recorded and the test goes on, then fails at its end with every
  one; in `playthrough test` and in Studio, locator assertions included.
- Interfaces in the world: `SurfaceGui` and `BillboardGui` elements take the usual locators,
  actions and assertions; clicks land where they show through the camera.
- The world: `client:moveTo`, `triggerPrompt` for `ProximityPrompt`s and `clickPart` for parts and
  `ClickDetector`s, with real input.
- Remote events: `session:remoteEvents` and `waitForRemoteEvent` for what clients sent,
  `client:remoteEvents` for what the server sent a player, and `client:fireServer` and
  `invokeServer` to play a modified client.
- Server-only sessions (`clients = 0`): a Studio Run session with no player windows.
- Sessions with 1 to 8 players, `addClients` for late joiners, `leave`, `waitFor`, `step`, and
  client functions that run on one player's client.
- Locators: `getByText`, `getByRole`, `getByTestId`, `getByName`, Roblox selectors, `nth`,
  `first`, `last` and `filter`.
- Actions through `VirtualInput`: `click`, `dblclick`, `rightClick`, `hover`, `fill`, `clear`,
  `type`, `press`, `focus`, `scrollIntoView` and `wheel`, each waiting until its element is
  visible, enabled, still and not covered.
- Failure reports with the spec line, the player's screen as text, and the game's errors.
- Roblox's chat window and bar are hidden during tests unless a spec sets `showChat`.
- Fixtures: `test.extend({ name = function(use, context) ... end })` makes a `test` whose tests
  receive values set up before each test (setup may wait) and torn down after it, even when it
  failed. Fixtures read each other, `extend` chains, and a failing fixture is named. In unit and
  end-to-end specs.
- Snapshots: `expect(value).toMatchSnapshot(hint?)` in Playthrough and Jest-Lua specs, kept
  beside each spec in `__snapshots__/<spec>.snap.luau` as readable text, with a line diff when a
  value changes. `--update-snapshots` on `test` and `run` rewrites them; in CI a missing snapshot
  fails.
- Screen snapshots: `expect(locator).toMatchScreenSnapshot(name?)` keeps the element's outline
  (sorted, GUIDs masked, no positions) in the spec's snapshot file, with the same diff,
  `--update-snapshots` and CI rules.
- Accessibility: `expect(locator).toBeAccessible(options?)` checks text contrast (WCAG ratios),
  text size (`TextScaled` included), cut-off text and touch targets, each issue with the
  element's path; thresholds are options.
- Perf budgets: `expect(fn).toFinishWithin(seconds)` at every level, and a spec's
  `budgets = { frameTime, memory, dataSent }` measured on every client through each test, a breach
  failing it with the value, the client and when.
- Ordered stores in the in-memory DataStoreService: `GetOrderedDataStore`, integer values,
  `GetSortedAsync` with Roblox's pages, seeded from `dataStores`.
- Remo's names (`"shop.buy"`) for `fireServer`, `invokeServer` and the remote event recordings.
- Fake timers in unit specs: `Playthrough.timers` (seconds) and Jest's `jest.useFakeTimers`,
  `advanceTimersByTime`, `runAllTimers`, `runOnlyPendingTimers`, `getTimerCount` and
  `setSystemTime` (milliseconds). `task.delay`, `task.wait`, `task.defer`, `os.clock` and
  `os.time` in the modules a spec requires follow the fake clock.
- Engine stand-ins in unit specs: `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim`, `UDim2`,
  `Enum`, `Instance.new` and the other datatypes from Lune's Roblox library, and `script`,
  `game` and `workspace` built as real instances from the sourcemap, so `Instance.new` trees with
  attributes can be parented into the game.

### Fixed

- `expect(fn).toThrow()` with no message, and `.never.toThrow()`, no longer error themselves
  when `fn` throws.

[0.1.1]: https://github.com/BlockoutGames/playthrough/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/BlockoutGames/playthrough/releases/tag/v0.1.0
