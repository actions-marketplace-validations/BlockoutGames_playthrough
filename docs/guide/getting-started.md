# Getting started

This guide takes a project from nothing to passing tests at all three levels: unit, integration
and end-to-end. It takes about ten minutes, most of it Studio starting. You install one command.

## What you need

- **Roblox Studio**, installed and signed in, on Windows or macOS. Playthrough starts it for you.
- A folder for the project: your **[Rojo](https://rojo.space)** or **[Argon](https://argon.wiki)**
  project (a `default.project.json` that builds your game; for Argon, set `builder = "argon"`),
  or an empty folder.

## 1. Install

If you use [Rokit](https://github.com/rojo-rbx/rokit):

```bash
rokit add BlockoutGames/playthrough  # the playthrough command
rokit add rojo-rbx/rojo              # if the project does not have Rojo yet
```

New to Rokit, or would rather download the program? **[Install](installation.md)** walks through
both ways, step by step. `playthrough --version` prints a version once it is installed.

The `playthrough` command carries its own copy of the runtime, the library your specs require.

## 2. Set up the project

```bash
playthrough init
```

```text
wrote playthrough.toml
wrote default.project.json
  (an empty game: map your game's folders into it, see https://rojo.space/docs)
wrote DevPackages/Playthrough (the runtime, playthrough 0.2.1)
wrote tests/unit/Example.spec.luau
wrote tests/integration/Example.spec.luau
wrote tests/e2e/Example.spec.luau
wrote .agents/skills/playthrough/SKILL.md (the agent skill, playthrough 0.2.1)
wrote .claude/skills/playthrough/SKILL.md (the agent skill, playthrough 0.2.1)
wrote .mcp.json (the playthrough MCP server)
wrote .vscode/mcp.json (the playthrough MCP server)
wrote AGENTS.md (tells agents to use Playthrough)
wrote .vscode/extensions.json (the Playthrough extension)
next: playthrough doctor, then playthrough test
```

What it writes:

- `playthrough.toml`, which sets nothing: every default fits this layout.
- One example spec per level, each passing in a fresh project: `tests/unit`, `tests/integration`
  and `tests/e2e` ([Test levels](levels.md) says what goes where).
- `DevPackages/Playthrough`: the runtime, so `require("../../DevPackages/Playthrough")` in a
  spec finds it on disk and your editor (luau-lsp) has its types in strict mode. Runs always use
  the copy built into the command, so this one is only for the editor. After updating
  Playthrough, run `playthrough init` again to update it; `playthrough doctor` says when it is
  out of date. Commit it, or ignore it and have each teammate run `playthrough init` once.
- `default.project.json`, only in a folder with no Rojo project: an empty game to start from.
- `.playthrough/` in `.gitignore` (the report, and the folder Playthrough builds in).
- What AI agents need to test the game cheaply ([AI agents](../tools/ai.md)): the Playthrough
  skill for Claude Code, Codex, Gemini CLI, Copilot and Cursor; the `playthrough` MCP server in
  `.mcp.json`, `.vscode/mcp.json` (and `.cursor/mcp.json` when the project has `.cursor/`); a
  short block in `AGENTS.md` or `CLAUDE.md` telling agents to use them; and the
  [VS Code extension](../tools/vscode.md) in `.vscode/extensions.json`'s recommendations.
  `--no-agents` leaves all of it out; `playthrough init --agents` adds only it, to a project
  set up before.

`init` never overwrites a file of yours, only its own copies of the runtime and the skill: it
adds its entry to JSON files that exist, keeping the rest, and replaces only its own block in
`AGENTS.md`. Run it again at any time, and it says what it left as it was.

Then check that everything a run needs is there:

```bash
playthrough doctor
```

```text
  ok    config (playthrough.toml)
  ok    Roblox Studio at C:/Users/you/AppData/Local/Roblox/Versions/version-…/RobloxStudioBeta.exe
  ok    rojo Rojo 7.7.1
  ok    project default.project.json
  ok    1 unit spec file(s)
  ok    1 integration spec file(s)
  ok    1 e2e spec file(s)
  ok    runtime built into playthrough (editor types from DevPackages/Playthrough)
  ok    agent skill .agents/skills/playthrough/SKILL.md
  ok    agent skill .claude/skills/playthrough/SKILL.md
  ok    MCP server in .mcp.json
  ok    MCP server in .vscode/mcp.json
  ok    agent instructions in AGENTS.md

ready to run
```

## 3. Run the examples

```bash
playthrough test
```

The unit spec runs in Lune in a fraction of a second. Then Studio starts, out of sight on
Windows, and the integration spec runs on a server with no players, then the end-to-end spec with
one player:

```text
Unit specs

  ✓ tests/unit/Example.spec.luau › adds up a basket (0.0s)

  1 passed (0.2s)

Integration specs

Building the integration place from default.project.json...
Running 1 integration spec file in 1 Studio session, 1 at a time (runtime: built-in)

  ✓ tests/integration/Example.spec.luau › the seeded save is there (0.0s)

  1 passed (15.9s)

End-to-end specs

Building the test place from default.project.json...
Running 1 spec file with 1 Studio instance (runtime: built-in)

  ✓ tests/e2e/Example.spec.luau › the game loads for a player (0.0s)

  1 passed (24.6s)
```

`playthrough test --unit` runs only the unit level: no Studio, for every save of a file.

## 4. Give your interface something to find

Tests find elements the way a player does, by text and role, so a button labelled **Shop** is
found with `getByRole("button", { name = "Shop" })` and nothing else. When text changes often or
repeats, give the element a `TestId` attribute in the code that builds it:

```luau
shopButton:SetAttribute("TestId", "open-shop")
```

## 5. Write an end-to-end test

Replace `tests/e2e/Example.spec.luau` with a test of your own game. This one opens a shop:

```luau
--!strict
local Playthrough = require("../../DevPackages/Playthrough")
local test, expect = Playthrough.test, Playthrough.expect

return Playthrough.spec({ clients = 1 }, function()
	test("the shop opens and closes", function(session)
		local player = session:client(1)
		local shop = player:getByTestId("shop")

		expect(shop).toBeHidden()
		player:getByRole("button", { name = "Shop" }):click()
		expect(shop).toBeVisible()

		shop:getByRole("button", { name = "Close" }):click()
		expect(shop).toBeHidden()
	end)
end)
```

A few things to notice:

- The file is in `tests/e2e`, so it is an end-to-end spec. A name ending in `.e2e.luau` makes
  one anywhere in the project.
- `require` takes a path from the spec's folder, as Roblox's require does: two folders up to the
  project, then `DevPackages/Playthrough`.
- The spec returns `Playthrough.spec(options, body)`. `clients = 1` asks for one player.
- `session:client(1)` is that player. Everything you call on it happens on their screen.
- There are no waits. `click` waits for the button to be clickable, and `expect(...).toBeVisible()`
  keeps checking until it is true, up to five seconds by default.

## 6. Run it

```bash
playthrough test --e2e
```

Studio opens, starts a test session with one player, runs the test and closes. On Windows all of
it happens out of sight, on a desktop of its own; add `--headed` to watch. On macOS the windows
show: **leave them alone while it runs**, as your mouse on a test window is the same pointer the
test moves.

```text
Building the test place from default.project.json...
Running 1 spec file with 1 Studio instance (runtime: built-in)

  ✓ tests/e2e/Example.spec.luau › the shop opens and closes (0.3s)

  1 passed (21.4s)
```

Most of that time is Studio starting. A spec file with ten tests takes barely longer than one
with a single test, so group related tests in one file.

## When a test fails

Break the test on purpose, say by expecting the wrong text, and run it again:

```text
  1) tests/e2e/Example.spec.luau:12 › the shop opens and closes
     client 1: expect(getByTestId("shop")).toHaveText("Shop!"): got "Shop" after 5s
     Screen:
       - ScreenGui ShopGui
         - TextButton "Shop" #ShopButton [TestId=open-shop]
         - Frame #Shop [TestId=shop]
           - TextLabel "Shop" #Title
```

You get the line in your spec, what was expected and what was there, and the player's screen as
text at that moment: every visible element with its text, name and test id.

## Faster levels

Not every test needs a player. A module's logic can be a **unit** spec in `tests/unit`, run in
Lune in milliseconds; a service that needs the real engine but no player (a DataStore wrapper,
what the server builds) can be an **integration** spec in `tests/integration`, where every file
shares one Studio server. The same API works at every level, and one command runs them all:

```bash
playthrough test           # unit, then integration, then end-to-end
```

[Test levels](levels.md) says which to pick and how to lay the folders out.

## Next

- [Writing tests](writing-tests.md): more players, server state, keyboard, patterns that stay
  reliable.
- [API reference](../reference/api/index.md): everything a spec can call.
- [A fast feedback loop](../recipes/fast-loop.md): rerun only what your edit touches.
- [Lock down your remotes](../recipes/exploits.md): find the remotes a modified client can abuse.
- [Continuous integration](../tools/ci.md): run the suite on every push.
