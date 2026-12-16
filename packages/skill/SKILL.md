---
name: playthrough
description: Run, write and fix Playthrough tests for a Roblox game (unit specs in Lune, integration and end-to-end specs in Roblox Studio) with the fewest tokens - through the playthrough MCP tools, generated tests and narrowed runs. Use for any test work in a project with playthrough.toml - a failing run, a feature that needs a test, coverage or test quality.
---

# Playthrough

Three levels, each a folder set in `playthrough.toml`: **unit** (`tests/unit`, Lune, seconds,
code that never needs the engine or uses a fake one), **integration** (`tests/integration`, one
Studio server, no players, minutes), **e2e** (`tests/e2e` or `*.e2e.luau`, Studio with real
players, minutes). Specs require the runtime by relative path, `require("../../DevPackages/Playthrough")`
from `tests/unit/`; if it is missing, `playthrough init --runtime`.

The `playthrough` MCP server answers in a few lines what a command prints in hundreds. Use its
tools whenever they are connected; the CLI equivalents are in brackets.

## Procedure

1. **Know the state before running anything.** `last_results` (what failed last time) or
   `list_tests` with `files` (exact test names). Nothing runs.
2. **Run as little as answers the question.** `run_tests` with `level` (`unit` first; Studio
   levels only when the change needs them), `files`, `grep` or `test`, or `onlyChanged` for the
   specs a change touches. It lists each failure with its source lines, so it is often enough.
   After a fix: `rerun_failed`. While editing, `playthrough test --unit --watch` reruns on save.
3. **Read one failure, not the log.** `get_failure` with `file` (and `test`) gives the error, the
   spec lines, the player's screen as text, the game's errors and which other tests failed the
   same way (fix the cause once). `read_log` with `grep` only if
   that is not enough. Fix the game when the game is wrong; fix the test only when the test is.
4. **Find what to test from coverage, not by reading source.** `run_tests` with
   `coverage = true`, then `coverage_gaps` (`file` to narrow): functions never called, line
   ranges never run, branches taken one way only. Open only those lines.
5. **Generate, then write only what is left.** Unit, per module:
   1. `generate_tests` (`playthrough generate <module>`) runs the module's untested functions
      and writes what each call did as a test. It answers with what the unit specs cover before
      and after, and what is `left`: each branch no test reaches (the condition, the way it must
      go, the closest call tried) and each `survivor`, a code change no test catches.
   2. Write a test for each `left` arm and survivor, and nothing else, in the same spec. Read the
      module's lines it names, not the whole file.
   3. `run_tests` with that spec in `files`.
   4. `generate_tests` again: `left` and `survivors` should be empty (a survivor that changes
      nothing a caller can see may stay).
   E2E: `e2e_targets` gives the game's real locators, remotes and prompts as code (`withTests`
   for whole tests). A game with no tests: `survey_game`, `generate_survey_specs`, `run_tests`.
6. **Judge the tests, not the line count.** Coverage says a line ran. `playthrough mutate <module>`
   lists small bugs (`<` for `<=`, `and` for `or`) no unit spec catches, for modules
   `generate_tests` did not measure: add a test for each survivor that matters.
7. Setup problems (exit code 2): `doctor`.

## Never

- Read a whole log, report or results file; use `get_failure`, `read_log` with `grep`.
- Run the whole suite to check one fix, or run it again and again; narrow it.
- Start two Studio runs at once on one machine.
- Hand-write a spec's boilerplate or guess locators; generate them.
- Add `task.wait(seconds)`, loosen an assertion or raise a timeout to make a failure pass.

## Writing specs

```luau
--!strict
local Playthrough = require("../../DevPackages/Playthrough")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec({ clients = 1 }, function() -- no options for a unit spec
	test("a player with coins buys a sword", function(session)
		local player = session:client(1)
		player.player:SetAttribute("Coins", 100) -- arrange on the server
		player:getByRole("button", { name = "Buy Sword" }):click() -- act through the screen
		expect(player:getByText("Sword owned")).toBeVisible() -- retries until true
		expect(player.player:GetAttribute("Coins")).toBe(0)
	end)
end)
```

- **E2E:** locate as a player sees (`getByRole`, `getByText`, `getByTestId` for a `TestId`
  attribute). Actions and locator assertions wait on their own. Tests in a file share a session:
  each sets up what it needs. Saves: `dataStores = { PlayerData = { ["Player_-1"] = {...} } }`
  in the spec's options. Remotes against exploiters: `client:fuzzServer("Buy", { args = {...} })`.
- **Unit, Roblox code:** `local stage = Playthrough.backstage()` runs the game's own modules in
  Lune on Backstage, a small engine: `stage:require(path)`, `stage:join(userId)`,
  `stage:fire(instance, event, ...)`, `stage:advance(seconds)`, `stage:dataStores()`.
  https://github.com/BlockoutGames/playthrough/blob/main/docs/guide/backstage.md
- **Collaborators:** `Playthrough.mock("src/X.luau")` (or `"@lune/process"`) before requiring the
  code under test, `Playthrough.when(fn, args).returns(value)`, `toHaveBeenCalledWith`.
  https://github.com/BlockoutGames/playthrough/blob/main/docs/guide/mocking.md
- Existing Jest-Lua or TestEZ specs run unchanged; write new ones in the project's style.

API: https://github.com/BlockoutGames/playthrough/blob/main/docs/reference/api/index.md

## Without the MCP server

`playthrough test` (all levels; `--unit`, `--integration`, `--e2e`), `playthrough run` (e2e)
take filters (`shop` for paths containing it), `--grep`, `--last-failed`, `--only-changed`,
`--coverage`, `--json <file>`. Exit 0 passed, 1 a test failed, 2 the run could not start
(`playthrough doctor`). A failure prints its screen; `--trace` writes `.playthrough/trace.html`,
`--keep` keeps Studio's logs in `.playthrough/work/`.
