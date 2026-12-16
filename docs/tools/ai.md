# AI agents

Playthrough suits coding agents (Claude Code, Codex, Gemini CLI, Copilot, Cursor): an agent can
change the game, run the real game with real players from a terminal, and read why a test
failed, including what was on each player's screen, without anyone opening Studio.

## What `init` sets up

`playthrough init` sets a project up for agents along with the rest, so every agent that opens
it uses Playthrough's tools from the start and spends its tokens on the game, not on reading
logs. For a project set up before, `playthrough init --agents` does only this part;
`playthrough init --no-agents` leaves it out.

```text
wrote .agents/skills/playthrough/SKILL.md (the agent skill, playthrough 0.2.1)
wrote .claude/skills/playthrough/SKILL.md (the agent skill, playthrough 0.2.1)
added the playthrough MCP server to .mcp.json
added the playthrough MCP server to .vscode/mcp.json
wrote .cursor/mcp.json (the playthrough MCP server)
added the Playthrough block to CLAUDE.md
added the Playthrough extension to .vscode/extensions.json
```

| What                                   | Where                                          | Read by                                   |
| -------------------------------------- | ---------------------------------------------- | ----------------------------------------- |
| The skill                              | `.agents/skills/playthrough/SKILL.md`          | Codex, Gemini CLI, GitHub Copilot, Cursor |
|                                        | `.claude/skills/playthrough/SKILL.md`          | Claude Code                               |
| The `playthrough` MCP server           | `.mcp.json` (`mcpServers`)                     | Claude Code, Copilot                      |
|                                        | `.vscode/mcp.json` (`servers`)                 | VS Code's agents                          |
|                                        | `.cursor/mcp.json`, when `.cursor/` exists     | Cursor                                    |
| A block telling agents to use them     | `AGENTS.md` and `CLAUDE.md`, those that exist (else a new `AGENTS.md`) | every agent          |
| The Playthrough extension              | `.vscode/extensions.json` (`recommendations`)  | VS Code, Cursor                           |

Each step leaves what is there alone and says so, so `init` is safe to run again:

- **The skill** ([`packages/skill/SKILL.md`](../../packages/skill/SKILL.md), in the
  [Agent Skills](https://agentskills.io) format) is a short procedure: MCP tools first, the
  smallest run that answers the question, one failure instead of a log, coverage gaps instead
  of reading source, generated tests before hand-written ones, `playthrough mutate` to judge
  them. The copy `init` writes ends with a line naming the version and a hash of its text: when
  Playthrough's skill changes, `init` updates the copy; once someone edits it, `init` leaves it
  alone and says so (delete it to get the current one).
- **MCP configs** gain one `playthrough` entry (`playthrough mcp`), written into the file's own
  text, so other servers, comments and formatting stay as they were. A file that is not JSON
  (comments are fine), or keeps its servers somewhere unexpected, is left alone with a message.
  Claude Code asks once before it starts a server from a project's `.mcp.json`.
- **The instructions block** sits between `<!-- playthrough:start -->` and
  `<!-- playthrough:end -->`. `init` replaces what is between them and never adds a second one;
  the rest of the file is yours.

`playthrough doctor` reports each of these, with `playthrough init --agents` for anything
missing or outdated. They are `warn` lines: a run does not need them.

## MCP server

`playthrough mcp` serves Playthrough's tools over the [Model Context Protocol](https://modelcontextprotocol.io)
(stdio). An agent pays for every character it reads, so each tool answers in plain text with as
little as answers the usual question: counts, then only what failed, each with its message,
`file:line` and the source lines around it. A failure with the same message as one already
listed is named, not repeated, and long lists stop with how many more there are and where to
find them. It never gets a whole run's output. `lune run mcpsize`, in Playthrough's repository,
measures every answer on a real project and fails when one grows past its budget.

`init` writes the configs above. For another client, the server is the command `playthrough`
with the argument `mcp`:

```json
{ "mcpServers": { "playthrough": { "type": "stdio", "command": "playthrough", "args": ["mcp"] } } }
```

The server runs in the folder the client starts it in, which must be the project's (the folder
with `playthrough.toml` or `default.project.json`). It speaks the current protocol (2026-07-28,
per-request `_meta`) and the earlier ones that start with `initialize` (2025-11-25 back to
2024-11-05).

| Tool                    | Returns                                                                       |
| ----------------------- | ----------------------------------------------------------------------------- |
| `list_tests`            | Each spec file and its tests with their lines (`files`, `grep`, `level` narrow it). Over 50 tests: the files and their counts. Nothing runs. |
| `run_tests`             | Runs `playthrough test` (level, files, grep, test, lastFailed, onlyChanged, coverage, headed): one line of counts, then each failure (at most 10) with its message and the 3 source lines around it. The log's path when the run failed. |
| `rerun_failed`          | `run_tests` with `--last-failed`.                                              |
| `last_results`          | The last run of each level, as `run_tests` reports it, without running.       |
| `get_failure`           | One failure in full: the error (without the runner's frames), the spec lines around it, the player's screen, the game's errors, steps, earlier attempts, the trace page, and the other tests that failed with the same message. |
| `flaky_tests`           | Tests whose status changed over the runs in the report's history.             |
| `coverage_gaps`         | Coverage totals, then the files missing most, a line each: functions never called, line ranges never run, lines whose branches went one way only. |
| `inspect_module`        | A module's exported functions with their types and lines, and which are tested ([`playthrough inspect`](../reference/cli.md#playthrough-inspect)). |
| `generate_tests`        | Writes tests for a module's untested functions, and for what its specs leave unrun ([`playthrough generate`](../reference/cli.md#playthrough-generate)), then says what the module's unit specs cover before and after (lines, branches, mutants caught) and what is left: each branch arm no test takes (its condition, the way it must go, the closest call tried), each function never called, each mutant no test catches, each call that crashed or hung; at most 10 of each, then the log with the rest. |
| `get_config`            | The resolved `playthrough.toml`, a line per section; `*` marks what the file set, `(VAR)` what the environment set. |
| `doctor`                | Ready or not, and each problem and warning with its fix.                      |
| `survey_game`           | What the game has ([`playthrough survey`](../reference/cli.md#playthrough-survey)), in a few lines; reuses the last survey unless `refresh`. |
| `generate_survey_specs` | Writes the specs from the survey (`dryRun` to see the list), never over an edited file. |
| `e2e_targets`           | The survey's elements as e2e spec code: a locator per button and text box under its parent's path (hidden ones marked), the call per remote, prompt and click target; `withTests` adds a whole test each. |
| `read_log`              | Lines of a file in the project: those matching `grep`, or the last `tail` (30), at most 100. |

Part of a `run_tests` answer for a unit run with six failures (the whole answer is 1,204
characters; the JSON it replaced took 1,321 without any source lines):

```text
6 failed, 16 passed, 1 did not run (exit 1, 0.4s)

tests/unit/Broken.spec.luau
  did not run: the spec failed to load: syntax error: tests/unit/Broken.spec.luau:3: Expected identifier when parsing expression, got <eof>

tests/unit/Shop.spec.luau
  18 prices › a shield costs twelve: expected 15 to be 12
    17| test("a shield costs twelve", function()
    18> 	expect(Shop.price("shield")).toBe(12)
    19| end)
  40 stock › swords are in stock: tests/unit/Shop.spec.luau:8: the inventory is not set up: call Inventory.load first
    39| test("swords are in stock", function()
    40> 	expect(stock("sword")).toBe(5)
    41| end)
  43 stock › shields are in stock: same error as line 40
  46 stock › potions are in stock: same error as line 40
log: .playthrough/mcp/run_tests.log
```

A `generate_tests` answer for a module no spec tested (408 characters): an agent writes one
test, for `left`, and a check for the survivor, then calls it again to see both gone.

```text
would write tests/unit/Grade.spec.luau: 5 tests for of, label
lines 0% -> 91% (11/12), branches 0% -> 83% (5/6), mutation 0% -> 75% (3/4)
left 1 (no test reaches these: write a test for each):
  line 13 Grade.label: make `name == string.rep("ab", 3)` true; closest call: Grade.label("", 1)
survivors 1 (no test fails when the code changes so: check what it does):
  line 7: < -> <= in `elseif score < 0 then`
```

No tool runs a shell command or reads or writes outside the project: test filters and paths are
checked, and the only programs started are `playthrough` itself (to run the project's specs or
the survey) and, through it, Studio. A run starts Studio as `playthrough test` does: out of sight
on Windows, one run at a time.

### A game with no tests yet

`survey_game`, then `generate_survey_specs`, then `run_tests`: smoke, remote, DataStore, join,
interface, prompt, click detector and tool specs from what the game has, each saying what passing means. Edit them
freely; regenerating leaves edited files alone ([Specs from the survey](../reference/cli.md#specs-from-the-survey)).

## What helps an agent

- **Failures are text.** Each failure has the spec line, the steps, the game's errors and every
  player's screen as an outline of elements with their text, role and test id, so an agent
  can see what a player saw.
- **`--json <file>`** writes every result, with the same details, for an agent that would rather
  parse than read.
- **Exit codes** say what kind of problem it is: `1` a test failed, `2` the run could not start
  (`playthrough doctor` says why).
- **`--grep` and file filters** rerun one test in seconds instead of the whole suite.
- **`--coverage`** names the lines no test runs, a list an agent can work through.

## Running agents on your machine

On Windows a run keeps Studio out of sight ([Studio in the background](../reference/cli.md#studio-in-the-background)),
so an agent can run tests on the machine you are using. On macOS a run opens Studio windows that
real input disturbs, so give an agent a machine (or a [self-hosted runner](ci.md)) where that is
fine. Either way, one run at a time.
