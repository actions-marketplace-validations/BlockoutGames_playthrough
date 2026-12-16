<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/header.png">
  <img src="docs/assets/header-light.png" width="520" alt="Playthrough">
</picture>

**End-to-end tests for Roblox games.**<br>
Real players, real clicks, a real server, in Roblox Studio. Written like Playwright, run from one
command.

<br>

[![CI](https://github.com/BlockoutGames/playthrough/actions/workflows/ci.yml/badge.svg)](https://github.com/BlockoutGames/playthrough/actions/workflows/ci.yml)
[![Rokit](https://img.shields.io/badge/rokit-BlockoutGames%2Fplaythrough-ff6a00)](https://github.com/rojo-rbx/rokit)
[![Luau](https://img.shields.io/badge/Luau-strict-00a2ff?logo=lua&logoColor=white)](https://luau.org)
[![License: MIT](https://img.shields.io/badge/license-MIT-2ea44f)](LICENSE.md)

</div>

<br>

Unit tests tell you a function returns the right number. They cannot tell you that the shop
button opens the shop, that a coin collected by one player shows up on everyone's screen, or that
the "Buy" button is hidden behind the chat window on a small screen. Playthrough can.

A Playthrough spec starts a real Studio test session with a server and up to eight players. The
test runs on the server, where it can read the game's real state, and drives each player's
screen with real mouse and keyboard input. It finds elements the way a player does, by their text
and role, waits for them to be ready, and checks what the player would see.

```luau
local Playthrough = require("../DevPackages/Playthrough")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec({ clients = 2 }, function()
	test("a coin collected by one player counts for everyone", function(session)
		local alice, bob = session:client(1), session:client(2)

		alice:getByRole("button", { name = "Collect" }):click()

		expect(alice:getByTestId("coins")).toHaveText("Coins: 1")
		expect(bob:getByTestId("total")).toHaveText("Total: 1")
		expect(alice.player:GetAttribute("Coins")).toBe(1) -- the server agrees
	end)
end)
```

```text
$ playthrough run
Running 2 spec files with 2 Studio instances

  ✓ e2e/Multiplayer.e2e.luau › a coin collected by one player counts for everyone (0.2s)
  ✓ e2e/Shop.e2e.luau › the shop › opens and closes (0.3s)
  ✓ e2e/Shop.e2e.luau › the shop › an item below the fold is scrolled to and bought (0.1s)

  3 passed (24.3s)
```

<br>

## ✨ What it does

|                                       |                                                                                                                                                         |
| ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 🎮 **Real sessions**                   | Each spec file runs in its own Studio multiplayer test: a server and 1 to 8 clients, the same as pressing **Start** in the Test tab. Players can join late and leave. |
| 🖱️ **Real input**                      | Clicks, typing, key presses, holds and the mouse wheel go through Roblox's `VirtualInput`, so they reach the game exactly as hardware input does.             |
| 🔎 **Locators like a player**          | `getByText`, `getByRole`, `getByTestId`, `getByName` and Roblox's own selectors, chained and filtered. A locator is a recipe, re-resolved every time it is used. |
| ⏳ **No sleeps**                       | Every action waits until its element is visible, enabled, still and not covered, scrolls it into view, then acts. Every assertion retries until it passes.   |
| 🧠 **Server-side tests**               | Tests run on the server, so they read and change the real game state: attributes, services, DataStores in Studio. Code can also run on one client.          |
| 🧾 **Failures you can read**           | The failing line, what was expected and found, the player's screen as text at that moment, and the errors the game logged during the test.                   |
| 🧪 **Three levels, one command**       | `playthrough test` runs unit specs in Lune (milliseconds, no Studio), integration specs on one real server with no players, then end-to-end specs, with the same `spec`, `describe`, `test` and `expect`, into one report. |
| 📊 **Coverage**                        | `--coverage` on either command measures which lines ran, on the server and every client, and writes lcov and an HTML report. Thresholds fail the run. |
| 📈 **HTML report**                     | Every run writes one self-contained page: each test's error, screen, trace and logs, the coverage of each file, and the trend, flaky tests and slow tests over recent runs. `playthrough show-report` opens it. |
| 🧭 **VS Code extension**               | Spec files and tests in VS Code's Testing view: run a file, a test or the failures, see each error at its line and the coverage in the editor. |
| 🧩 **Studio plugin**                   | `playthrough serve` and the Playthrough panel run specs in the Studio you have open, against the game as it is, and show each result there. |
| 🃏 **Jest-Lua suites**                 | Existing Jest-Lua specs run unchanged under `playthrough test`, at the unit and integration levels, `require(script.Parent...)` included. |
| 🧷 **TestEZ suites**                   | Existing TestEZ specs run unchanged under `playthrough test`: `describe`, `it`, FOCUS/SKIP, hooks and `expect(x).to.equal(y)`. |
| ⚡ **Parallel**                        | Studio stays open between end-to-end files; `--workers 4` runs integration sessions in four Studio instances, and `--shard` splits a suite over machines. |
| 🤖 **Built for CI**                    | JUnit and JSON reports, exit codes, a GitHub Action, and a guide to running Studio on a self-hosted runner.                                              |

<br>

## 🚀 Quick start

Needs **Roblox Studio**, installed and signed in (Windows or macOS). Install the `playthrough`
command with **[Rokit](https://github.com/rojo-rbx/rokit)**:

```bash
rokit add BlockoutGames/playthrough   # the playthrough command
rokit add rojo-rbx/rojo               # builds the test place, if the project has no Rojo yet
```

or download it for Windows, macOS or Linux from the
**[latest release](https://github.com/BlockoutGames/playthrough/releases/latest)**.
**[Install](docs/guide/installation.md)** walks through both, step by step.

Then, from your project's folder (an empty one works too):

```bash
playthrough init      # playthrough.toml, a spec per level, the runtime, and the skill and MCP server for AI agents
playthrough doctor    # checks Studio, Rojo, the config and the runtime
playthrough test      # unit specs in Lune, then integration and end-to-end specs in Studio
```

`init` writes the runtime into `DevPackages/Playthrough`, where specs require it and your
editor finds its types. Running `init` again after an update refreshes that copy.

On Windows, Studio and its player windows run out of sight on a desktop of their own, so you can
keep working; `--headed` shows them. On macOS they open on screen: leave them alone until the run
finishes, as a real mouse on a test window moves the same pointer the test uses.

→ **[Getting started](docs/guide/getting-started.md)** walks through a first test in ten minutes.

<br>

## 🏗️ GitHub Action

The action installs `playthrough` from this repository's releases and runs it. Failures are
annotated on their spec line, the job gets a summary, and on a pull request one comment keeps the
coverage up to date. Unit specs run on any hosted runner; end-to-end specs need Studio on a
self-hosted runner.

```yaml
- uses: actions/checkout@v4
- uses: BlockoutGames/playthrough@v0
  with:
    args: test --unit --coverage
```

| Input               | Default                            | Meaning                                                                  |
| ------------------- | ---------------------------------- | ------------------------------------------------------------------------ |
| `args`              | `test`                             | The command and its options, as on the command line.                     |
| `version`           | (empty)                            | A release tag such as `v0.2.0`, or `latest`. Empty: the release matching the action's ref (`@v0` gets the newest `v0.x.y`). |
| `working-directory` | `.`                                | The project folder, where `playthrough.toml` is.                         |
| `token`             | `github.token`                     | Downloads the release and comments on the pull request.                  |
| `coverage-comment`  | `true`                             | On a pull request, post the coverage summary as one comment that each run updates (needs `pull-requests: write`). |
| `coverage-summary`  | `.playthrough/coverage/summary.md` | The summary it posts, relative to `working-directory`.                   |

→ **[Continuous integration](docs/tools/ci.md)** has a full workflow and the self-hosted Studio runner.

<br>

## 🗺️ How it fits together

```text
playthrough run
  │  rojo build ───────────► your game, plus the specs and the runtime under ReplicatedStorage
  │
  └─ for each spec file ──► Roblox Studio (--task RunScript)
                              └─ StudioTestService:ExecuteMultiplayerTestAsync(clients)
                                   ├─ server: runs the tests ◄──────┐ commands, replies
                                   └─ clients 1..8: find, wait, act ┘ and snapshots
                              ◄─ the result, read from Studio's log
```

Your game's files are never changed: everything Playthrough builds goes in `.playthrough/`.
→ [How it works](docs/how-it-works.md)

<br>

## 📚 Documentation

|     | Read                                               | To                                                       |
| --- | -------------------------------------------------- | -------------------------------------------------------- |
| 🌱  | [Getting started](docs/guide/getting-started.md)   | Install, write a first test, run it                      |
| 🪜  | [Test levels](docs/guide/levels.md)                | Unit, integration or end-to-end, and the folders         |
| ✍️  | [Writing tests](docs/guide/writing-tests.md)       | Sessions, locators, actions, assertions, patterns        |
| ⚡  | [A fast feedback loop](docs/recipes/fast-loop.md)  | Rerun only what a change touches                         |
| 🛡️  | [Lock down your remotes](docs/recipes/exploits.md) | Find remotes a modified client can abuse                 |
| 🧹  | [Hunt down leaks](docs/recipes/leaks.md)           | Find what a menu or a round leaves behind                |
| 💾  | [Test saves](docs/recipes/saves.md)                | Returning players, saving on leave, old saves            |
| 🎲  | [Generated inputs](docs/recipes/properties.md)     | Property-based tests that shrink to the smallest failure |
| 📖  | [API reference](docs/reference/api/index.md)       | Every function, option and matcher                       |
| ⌨️  | [Command line](docs/reference/cli.md)              | Every command, option and exit code                      |
| ⚙️  | [Configuration](docs/reference/configuration.md)   | `playthrough.toml` and spec options                      |
| 📈  | [HTML report](docs/tools/report.md)                | Each run's results, coverage and trends in one page      |
| 🧩  | [Studio plugin](docs/tools/plugin.md)              | Run specs from a panel in the Studio you have open       |
| 🖥️  | [VS Code extension](docs/tools/vscode.md)          | Run specs from VS Code's Testing view                    |
| 🏗️  | [Continuous integration](docs/tools/ci.md)         | GitHub Actions and a self-hosted Studio runner           |
| 🤖  | [AI agents](docs/tools/ai.md)                      | The agent skill, and what helps an agent test            |
| ❓  | [Questions](docs/faq.md)                           | What it tests, where it runs, what it needs              |
| 🔧  | [How it works](docs/how-it-works.md)               | The build, the session, the protocol, the limits         |
| 🩺  | [Troubleshooting](docs/troubleshooting.md)         | When a test will not start, click or pass                |
| 🧭  | [Roadmap](docs/roadmap.md)                         | Where Playthrough is going next                          |

<br>

## 🤝 Contributing

Playthrough is free and open source, and built in the open. Bug reports, ideas and pull requests
are welcome: read **[CONTRIBUTING.md](CONTRIBUTING.md)** first, and our
**[Code of Conduct](CODE_OF_CONDUCT.md)**. Security problems go through
**[SECURITY.md](SECURITY.md)**, never a public issue.

```bash
rokit install       # the pinned tools
lune run check      # format, lint, strict types, unit specs
lune run selftest   # the end-to-end self-test against fixtures/demo (needs Studio)
```

<br>

## 📄 License

[MIT](LICENSE.md) © Blockout Games. Not affiliated with or endorsed by Roblox Corporation.
