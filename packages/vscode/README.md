<p align="center">
  <img src="images/icon.png" width="128" alt="Playthrough logo">
</p>

<h1 align="center">Playthrough</h1>

<p align="center">
  <em>Unit, integration and end-to-end tests for Roblox games, run from VS Code.</em>
</p>

<p align="center">
  <a href="https://marketplace.visualstudio.com/items?itemName=blockoutgames.playthrough"><img src="https://img.shields.io/visual-studio-marketplace/v/blockoutgames.playthrough?style=flat-square&label=marketplace&color=2f81f7" alt="Visual Studio Marketplace version"></a>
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

- **Every spec in the Testing view**: Unit, Integration and End-to-end, down to each test.
- **Run from anywhere**: the tree, the ▶ in the gutter, or a command; or continuously, again on
  each save.
- **Failures at their line**: the message sits on the failing line and opens in a peek.
- **Tests from your code**: Go to Test between a module and its tests, a CodeLens per function,
  and whole tests offered as you type `test`.
- **End-to-end specs from your game**: its real buttons, remotes and prompts completed as you
  type, from the last `playthrough survey`.
- **Coverage in the editor**: covered and missed lines, functions and branches.
- **One-click Studio plugin link**: start `playthrough serve` from the status bar. It listens on
  this computer only (localhost), for the Studio plugin.
- **`playthrough.toml` checking**: completion and errors for every setting.
- **Snippets** for specs, tests, hooks, expectations, mocks and Backstage stages.

## Table of contents

- [Getting started](#getting-started)
- [A closer look](#a-closer-look)
- [Commands](#commands)
- [Settings](#settings)
- [Troubleshooting](#troubleshooting)
- [Learn more](#learn-more)

## Getting started

1. Install the `playthrough` command with [Rokit](https://github.com/rojo-rbx/rokit):

   ```bash
   rokit add BlockoutGames/playthrough
   ```

2. Open a folder with a `playthrough.toml`, or run **Playthrough: Set Up Project (init)** to add one.
3. Open the **Testing** view (the flask in the Activity Bar) and press **Run Tests**.

Integration and end-to-end specs also need Roblox Studio, installed and signed in.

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

| Command                         | What it does                                        |
| ------------------------------- | --------------------------------------------------- |
| **Run Current File**            | Runs the spec file open in the editor.              |
| **Run Test at Cursor**          | Runs the test or `describe` block above the cursor. |
| **Rerun Failed Tests**          | Runs only the tests that failed last time.          |
| **Go to Test or Create Test**   | Between a module and its specs.                     |
| **Generate Tests for This Module** | Writes tests for the module's untested functions. |
| **Show Report**                 | Opens the HTML report in your browser.              |
| **Set Up Project (init)**       | Adds `playthrough.toml` and an example spec.        |
| **Check Setup (doctor)**        | Checks everything a run needs.                      |
| **Start / Stop / Toggle Serve** | Runs `playthrough serve` on localhost for the Studio plugin. |

Every command is under **Playthrough:** in the Command Palette.

## Settings

| Setting               | Default         | Description                                                        |
| --------------------- | --------------- | ------------------------------------------------------------------ |
| `playthrough.command` | `"playthrough"` | The command that runs the CLI. Quote a word that contains a space. |
| `playthrough.env`     | `{}`            | Environment variables for every run, such as `PLAYTHROUGH_STUDIO`. |

## Troubleshooting

<details>
<summary><b>"Could not find playthrough"</b></summary>
<br>

The command isn't on your `PATH`. Run `rokit install` in the project, or set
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

- The `playthrough` command, 0.1.0 or later.
- A trusted workspace with a `playthrough.toml`, since running specs runs the project's code.
- Roblox Studio, for integration and end-to-end specs.

## Learn more

[The extension](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/vscode.md) ·
[Getting started](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/guide/getting-started.md) ·
[Writing tests](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/guide/writing-tests.md) ·
[Coverage](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/coverage.md) ·
[Configuration](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/reference/configuration.md)

**License:** MIT
