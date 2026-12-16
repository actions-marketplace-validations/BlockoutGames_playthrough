<p align="center">
  <img src="images/icon.png" width="128" alt="Playthrough logo">
</p>

<h1 align="center">Playthrough</h1>

<p align="center">
  <em>Unit, integration and end-to-end tests for Roblox games, run from VS Code.</em>
</p>

<p align="center">
  <a href="https://marketplace.visualstudio.com/items?itemName=blockoutgames.playthrough"><img src="https://img.shields.io/badge/VS%20Marketplace-Playthrough-2f81f7?style=flat-square" alt="Playthrough on the Visual Studio Marketplace"></a>
  <img src="https://img.shields.io/badge/license-MIT-3fb950?style=flat-square" alt="MIT license">
  <img src="https://img.shields.io/badge/Roblox-Luau-e2231a?style=flat-square" alt="Roblox and Luau">
  <img src="https://img.shields.io/badge/VS%20Code-1.90%2B-007acc?style=flat-square" alt="VS Code 1.90 or later">
</p>

<p align="center">
  <img src="images/hero.png" width="900" alt="A spec file with a failed test marked at its line, beside the Testing view">
</p>

[Playthrough](https://github.com/BlockoutGames/playthrough) is one testing framework for every
level of a Roblox game. Unit specs run in Lune in a fraction of a second. Integration specs run
inside a Studio server. End-to-end specs play your game with real players, real clicks and a real
server. This extension runs them all from the Testing view.

## Features

- **No terminal needed**: the extension finds the `playthrough` command, or installs its own
  verified copy in one click. A walkthrough goes from setup to your first passing test.
- **Every spec in the Testing view**: Unit, Integration and End-to-end, down to each test.
- **Run from anywhere**: the tree, the ▶ in the gutter, or a command; or continuously, again on
  each save.
- **Failures at their line**: the message sits on the failing line and opens in a peek.
- **Tests from your code**: Go to Test between a module and its tests, a CodeLens per function,
  and whole tests offered as you type `test`.
- **End-to-end specs from your game**: its real buttons, remotes and prompts completed as you
  type, from the last `playthrough survey`.
- **Coverage in the editor**: covered and missed lines, functions and branches.
- **Every CLI command in the Command Palette**: set up, check, survey, find untested logic
  (mutate), inspect a module, git hooks, merged reports and the MCP server for Copilot.
- **A status bar menu**: the CLI's version, or what is missing, and the common commands a click
  away.
- **One-click Studio plugin link**: start `playthrough serve` from the status bar. It listens on
  this computer only (localhost), for the Studio plugin.
- **`playthrough.toml` checking**: completion and errors for every setting.
- **Snippets** for specs, tests, hooks, expectations, mocks and Backstage stages.

## Table of contents

- [Getting started](#getting-started)
- [What the extension downloads](#what-the-extension-downloads)
- [A closer look](#a-closer-look)
- [Commands](#commands)
- [Settings](#settings)
- [Troubleshooting](#troubleshooting)
- [Learn more](#learn-more)

## Getting started

1. Open your game's folder. In a Rojo project without Playthrough yet, the extension offers to
   set it up once; say **Set up**, or run **Playthrough: Set Up Project (init)**.
2. If the `playthrough` command is not installed, the extension asks: **Install** downloads its
   own copy (see [What the extension downloads](#what-the-extension-downloads)); **Use Rokit**
   shows how to pin it in the project instead:

   ```bash
   rokit add BlockoutGames/playthrough
   ```

3. Open the **Testing** view (the flask in the Activity Bar) and press **Run Tests**.

**Help: Welcome** has the **Get Started with Playthrough** walkthrough, which takes the same steps.
Integration and end-to-end specs also need Roblox Studio, installed and signed in.

## What the extension downloads

Only when you choose **Install** (or run **Playthrough: Install or Update the Command-Line
Tool**), and only when no `playthrough` is set in `playthrough.command` or found on `PATH`:

- **Which file**: `playthrough-<version>-<platform>.zip`, the CLI for your system (Windows, macOS
  or Linux, x86-64 or ARM), where `<version>` is the extension's own version.
- **From where**: this project's GitHub release,
  `https://github.com/BlockoutGames/playthrough/releases/download/v<version>/`.
- **How it is checked**: its SHA-256 must equal the checksum the release workflow wrote into the
  extension when it built it (`release/checksums.json`). A download that does not match is
  refused and never run. A build of the extension without checksums installs nothing.
- **Where it is kept**: in the extension's storage folder, as `cli/<version>/playthrough` (or
  `playthrough.exe`). After unzipping, the extension runs `playthrough --version` to check it,
  and removes older copies. When the extension updates, the next use installs the matching
  version.

The extension sends nothing anywhere: no telemetry. The only program it runs is `playthrough`
(and, to end a stuck run on Windows, `taskkill`).

## A closer look

<details>
<summary><b>The Testing view</b></summary>
<br>

Spec files are grouped under your project, then **Unit**, **Integration** and **End-to-end**, each with its
`describe` blocks and tests. The tree refreshes when you save a spec or `playthrough.toml`.

<img src="images/test-explorer.png" width="900" alt="The Testing view listing spec files, describe blocks and tests">
</details>

<details>
<summary><b>Failures at the line that failed</b></summary>
<br>

Click a failure's message to open it in a peek and step through the rest. Each run's full output
is in the **Test Results** panel.

<img src="images/failure-peek.png" width="900" alt="A failed expectation shown inline, with its message open in a peek">
</details>

<details>
<summary><b>Tests from your code</b></summary>
<br>

As IntelliJ does for JUnit. In a module, **Go to Test or Create Test** (in the editor's
right-click menu) opens its spec, or offers to generate one. In a spec, it goes back to the module. Each exported function has a CodeLens: **N tests**
lists them, **Generate test** writes its tests, with arguments built from its types, edge cases
and a TODO for each exact value. In a spec, type `test` to insert a whole test for a function of
the module that has none, its arguments as tab stops. What generation leaves, each branch no test
takes and each code change no test catches, shows on its line with a quick fix that adds a test
for it to the spec.
</details>

<details>
<summary><b>End-to-end specs from your game</b></summary>
<br>

After `playthrough survey`, end-to-end specs complete with what the game has. After a client
handle (`player:`), you get a locator for each button and text box, `fireServer` or
`invokeServer` for each remote, and `triggerPrompt` or `clickPart` for each prompt and click
target. Inside `getByTestId("`, `getByText("`, `getByName("` or `fireServer("`, you get the
game's test ids, texts, names and remotes. Type `test` for whole tests: click a button, type in
a box, fire a remote, walk to a prompt and trigger it. With no survey yet, it offers to run one.
</details>

<details>
<summary><b>Coverage</b></summary>
<br>

Choose **Run with Coverage**. Lines are marked covered or missed in the gutter, and the **Test
Coverage** view lists each file.

<img src="images/coverage.png" width="900" alt="The Test Coverage view beside a file with covered and uncovered lines highlighted">
</details>

<details>
<summary><b>Commands</b></summary>
<br>

<img src="images/commands.png" width="900" alt="The command palette filtered to the Playthrough commands">
</details>

<details>
<summary><b><code>playthrough.toml</code> completion</b></summary>
<br>

Needs the [Even Better TOML](https://marketplace.visualstudio.com/items?itemName=tamasfe.even-better-toml)
extension. Every setting is completed and described, and unknown keys or bad values are marked.

<img src="images/toml-schema.png" width="900" alt="Completion in playthrough.toml suggesting a setting with its description">
</details>

<details>
<summary><b>Snippets</b></summary>
<br>

In a `.luau` file, type `spec`, `unitspec`, `test`, `describe`, `beforeEach`, `expect`, `click`,
`mock`, `spy`, `when`, `strict`, `stubGlobal`, `backstage` or `advance` and press Tab.
</details>

## Commands

Every command is under **Playthrough:** in the Command Palette. The most used are also in the
status bar's menu and the Testing view's **...** menu.

| Command | What it does |
| ------- | ------------ |
| **Run All Tests** | Runs every level, results in the Testing view. |
| **Run Unit / Integration / End-to-End Tests** | Runs one level. |
| **Run Tests Matching…** | Runs the tests whose name contains a text (`--grep`). |
| **Run Changed Tests** | Runs the specs changed since the last commit, or that require a changed module (`--only-changed`). |
| **Run Tests With Coverage** | Runs everything and shows coverage in the editor. |
| **Run Current File** | Runs the spec file open in the editor. |
| **Run Test at Cursor** | Runs the test or `describe` block above the cursor. |
| **Rerun Failed Tests** | Runs only the tests that failed last time. |
| **Go to Test or Create Test** | Between a module and its specs. |
| **Generate Tests for This Module** | Writes tests for the module's untested functions. |
| **Find Untested Logic in This File / Folder** | Runs `playthrough mutate`: each small bug no test catches shows in Problems, with a quick fix to generate tests. |
| **Inspect This Module** | Its functions, their types and which are tested. |
| **Survey the Game** / **Survey and Write Specs** | Plays the game to list what it has; the second writes specs from it. |
| **Show Report** | Opens the HTML report in your browser. |
| **Merge Reports…** | Joins the reports of several runs into one. |
| **Set Up Project (init)** | Adds `playthrough.toml`, a spec per level and the runtime. |
| **Add the Runtime Only** / **Add AI Agent Setup** | `init --runtime` / `init --agents`. |
| **Check Setup (doctor)** | Checks everything a run needs. |
| **Show Resolved Settings** | Every setting as the project resolves it, and where it came from. |
| **Install Git Hooks** / **Remove Git Hooks** | Unit specs before each commit, all of them before a push. |
| **Set Up the MCP Server for Copilot** | Adds the `playthrough` server to `.vscode/mcp.json` and `.mcp.json`, keeping every other server. |
| **Start / Stop / Toggle Serve** | Runs `playthrough serve` on localhost for the Studio plugin. |
| **Install or Update the Command-Line Tool** | Installs the extension's verified copy of the CLI. |
| **Show Version** | The CLI's version and how it is run. |

Runs of tests show in the Testing view. Longer commands (setup, doctor, survey, mutate, merge)
run in a terminal you can stop; quick ones answer in a message, the **Playthrough** output or a
read-only document.

## Settings

| Setting               | Default         | Description                                                        |
| --------------------- | --------------- | ------------------------------------------------------------------ |
| `playthrough.command` | `""`            | The command that runs the CLI. Empty: `playthrough` on `PATH`, else the extension's copy. Quote a word that contains a space. |
| `playthrough.env`     | `{}`            | Environment variables for every run, such as `PLAYTHROUGH_STUDIO`. |

## Troubleshooting

<details>
<summary><b>"Could not find playthrough"</b></summary>
<br>

The command isn't on your `PATH` and the extension has no copy of its own. Run **Playthrough:
Install or Update the Command-Line Tool**, run `rokit install` in the project, or set
`playthrough.command` to the executable's full path. A bare name is looked up on `PATH` only,
never in the project folder.
</details>

<details>
<summary><b>"Playthrough could not list the tests"</b></summary>
<br>

The error is shown on that item in the Testing view. Run **Playthrough: Check Setup (doctor)** to
find what's missing.
</details>

<details>
<summary><b>Integration or end-to-end tests fail before they start</b></summary>
<br>

Playthrough could not start Roblox Studio. Install it and sign in, or set `PLAYTHROUGH_STUDIO` in
`playthrough.env` to its path.
</details>

<details>
<summary><b>A spec file is missing from the tree</b></summary>
<br>

A file is listed when its level's `specs` setting takes it in, or when its name ends in
`.unit.luau`, `.integration.luau` or `.e2e.luau`. Run `playthrough list` to see what Playthrough
finds.
</details>

## Requirements

- The `playthrough` command, 0.1.0 or later; the extension can install it.
- A trusted workspace, since running specs runs the project's code. The extension starts in a
  folder with `playthrough.toml` or a Rojo `*.project.json`.
- Roblox Studio, for integration and end-to-end specs.

## Learn more

[The extension](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/vscode.md) ·
[Getting started](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/guide/getting-started.md) ·
[Writing tests](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/guide/writing-tests.md) ·
[Coverage](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/coverage.md) ·
[Configuration](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/reference/configuration.md)

**License:** MIT
