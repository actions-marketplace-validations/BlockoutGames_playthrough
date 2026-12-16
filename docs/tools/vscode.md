# VS Code extension

The **Playthrough** extension for VS Code lists your spec files and tests in the **Testing**
view, runs them with the `playthrough` command, and shows each failure at its line and the
coverage in the editor. It runs the same commands you run in a terminal, so a run from VS Code
and a run from the command line give the same results.

## Installing

Install **Playthrough** from the VS Code Marketplace, or build it from a clone of this
repository:

```bash
cd packages/vscode
npm install
npx @vscode/vsce package
code --install-extension playthrough-*.vsix
```

It starts when the workspace has a `playthrough.toml` or a Rojo `*.project.json`, and only in a
trusted workspace, because running specs runs the project's code. In a Rojo project without
`playthrough.toml` it offers once to set Playthrough up (**Set up**, **Not now**, **Never for this
workspace**), and never asks again in that workspace. The **Get Started with Playthrough**
walkthrough (**Help: Welcome**) goes from installing the CLI to the first report.

## The command-line tool

The extension runs the `playthrough` command it finds first:

1. the `playthrough.command` setting, when set;
2. `playthrough` on `PATH`, where Rokit, Aftman and Foreman put it, so a project's `rokit.toml`
   pin is used and the editor runs the version CI runs;
3. its own copy.

With none of them, it asks: **Install** downloads its own copy, **Use Rokit** opens
[Install Playthrough](../guide/installation.md), **Settings** opens `playthrough.command`.
**Playthrough: Install or Update the Command-Line Tool** does the same at any time.

The copy is `playthrough-<version>-<platform>.zip` from the GitHub release whose version is the
extension's own. Its SHA-256 must equal the checksum the release workflow wrote into the
extension (`release/checksums.json`); one that differs is refused and never run, and a build of
the extension without checksums installs nothing. The program is unzipped into the extension's
storage as `cli/<version>/playthrough` (`playthrough.exe` on Windows), checked with
`playthrough --version`, and older copies are removed. After the extension updates, the next
command installs the matching version, with a progress notification.

The status bar's **Playthrough** item shows the CLI's version, **Install Playthrough** when there
is none, or a warning after **Check Setup** failed. Click it for a menu of the common commands.

## Commands for the CLI

Every CLI command has a command under **Playthrough:** in the Command Palette, so nothing needs a
terminal. Test runs show in the Testing view (**Run All Tests**, one per level, **Run Tests
Matching…** with `--grep`, **Run Changed Tests** with `--only-changed`, **Run Tests With
Coverage**). Longer commands run as tasks in a terminal you can stop: **Set Up Project (init)**,
**Add the Runtime Only**, **Add AI Agent Setup**, **Check Setup (doctor)**, **Survey the Game**,
**Survey and Write Specs**, **Find Untested Logic in This File** and **…in This Folder**
(`playthrough mutate`, also in the Explorer's folder menu) and **Merge Reports…**. Each mutant no
test catches shows in **Problems** at its line, with the quick fix **Generate tests for this
module**. Quick commands answer at once: **Inspect This Module** and **Show Resolved Settings**
open a read-only document, **Install Git Hooks** and **Remove Git Hooks** write to the
**Playthrough** output, **Show Version** shows a message.

**Set Up the MCP Server for Copilot** adds a `playthrough` server (`playthrough mcp`, over stdio)
to `.vscode/mcp.json` (under `servers`) and `.mcp.json` (under `mcpServers`), with the command the
extension runs. Other servers are kept; a file with comments is left as it is, for you to edit. It needs the files on disk, so it does not run in a virtual
workspace (a GitHub repository opened in the browser).

## The test explorer

Specs are under **Unit**, **Integration** and **End-to-end**, by level. Each file lists its
`describe` blocks and tests, as `playthrough list` finds them. A spec that fails to load shows
its error on the file. The list updates when you save a spec file or `playthrough.toml`. Each
test is tagged with its level, so `@playthrough:unit` in the Testing view's filter shows the
unit tests alone (`@playthrough:integration`, `@playthrough:e2e`).

| To                     | Do                                                                    |
| ---------------------- | --------------------------------------------------------------------- |
| Run a file, block or test | Press **▶** beside it, or in the gutter of the spec.               |
| Measure coverage       | Choose **Run with coverage**. The editor shows the lines that ran.   |
| Run the test you are in | **Playthrough: Run Test at Cursor** runs the nearest test above the cursor. |
| Rerun what failed      | **Playthrough: Rerun Failed Tests** (`--last-failed`). A level where nothing failed is left as it was. |
| Run again on each save | **Turn on Continuous Run** (the eye in the Testing view, or a test's right-click menu). Saving a spec or `playthrough.toml` lists the tests again, then reruns what you chose; saving any other Luau file reruns it at once. Turn it off the same way. |
| See the whole run      | **Playthrough: Show Report** opens the [HTML report](report.md).     |

Unit specs run with `playthrough test --unit`, integration specs with `playthrough test
--integration` and end-to-end specs with `playthrough run`. One test runs with `--test` and its
full name, so the rest of its file is skipped. The command's output is in the **Test Results**
panel, with a line for each test that passed only after a retry (flaky). A failed test shows its
message at the failing line. Cancelling a run stops the command and every Studio it started.
There is no **Debug** profile: Luau specs have no debugger to attach to.

## Generating tests

Like IntelliJ's for JUnit, from the module's code ([Generating tests](../guide/generating-tests.md)):

| To                                | Do                                                                    |
| --------------------------------- | --------------------------------------------------------------------- |
| Go from a module to its tests     | **Go to Test or Create Test** in the editor's right-click menu or the Command Palette. One spec opens; several are offered in a list, with **Generate tests** when some functions have none. |
| Create a module's first spec      | **Go to Test or Create Test**, then **Generate tests**, or **Playthrough: Generate Tests for This Module**. |
| Go from a spec to its module      | **Go to Test or Create Test** in the spec: the module it requires by path opens. |
| See which functions are tested    | The CodeLens over each exported function: **N tests** lists them; **Generate test** writes that function's tests and opens them. |
| Write one test in a spec          | Type `test`: each untested function of the module the spec requires is offered as a whole test, its arguments as tab stops. |
| Write only what generation left   | After a generate, each branch no test takes and each code change no test catches shows on its line of the module as information, saying the condition and the way it must go; a change that is likely equivalent shows as a hint, with why. Its quick fix (**Add a test for this to** the spec) adds a test to fill in, starting from the closest call tried. |

It all runs `playthrough inspect --json` and `playthrough generate --json`, so the editor, the
command line and agents write the same tests. Results are kept per file version, and dropped when
a spec is saved. CodeLenses show on saved files, since the CLI reads the file from disk.

It has no key of its own, since IntelliJ's Ctrl+Shift+T is VS Code's **Reopen Closed Editor**. To
give it that key in Luau files, add this to your `keybindings.json`:

```json
{
	"key": "ctrl+shift+t",
	"command": "playthrough.goToTest",
	"when": "editorTextFocus && (editorLangId == luau || editorLangId == lua)"
}
```

## Completing end-to-end specs

In an end-to-end spec (a `.e2e.luau` file, or a spec in `[run] specs`, `tests/e2e/` by default),
the editor completes what the game has, from the last [survey](../reference/cli.md#playthrough-survey):

| Where you type                              | You get                                                                 |
| ------------------------------------------- | ----------------------------------------------------------------------- |
| After a client handle: `player:`, `session:client(1):` | A locator for each button and text box (`getByTestId("open-shop")`, or by its text or name when it has no test id), `fireServer`/`invokeServer` for each remote, `triggerPrompt(...)` for each ProximityPrompt and `clickPart(...)` for each ClickDetector's part. Hidden elements are marked "hidden on join". |
| Inside `getByTestId("`, `getByText("`, `getByName("`, `getByRole("button", { name = "` | The game's test ids, button texts or names.          |
| Inside `getByRole("`                        | The roles locators know.                                                |
| Inside `fireServer("`, `waitForRemoteEvent("`, `remoteEvents("`, `invokeServer("` | Each remote's name: its Remo name, else its full path. |
| `test` at the start of a line               | A whole test per button, text box, remote, prompt and click target, with tab stops for its name and what it checks. |

A client handle is `session:client(n)` or a local assigned from it. It all comes from
`playthrough survey --cached --targets --json -`, read again when the survey file changes. With
no survey yet, the editor offers to run `playthrough survey`.

## Coverage

**Run with coverage** adds `--coverage`, then reads `lcov.info` from the coverage folder
(`.playthrough/coverage/`, or `[coverage] folder`). VS Code shows each line that ran or did not, each function's calls, and each
branch. A run of both unit and end-to-end specs adds their coverage up.

## Serve

**Playthrough: Start Serve** runs `playthrough serve` in its own terminal, for the
[Studio plugin](plugin.md). The status bar shows whether it is running; click it to start or
stop it.

## `playthrough.toml`

With the [Even Better TOML](https://marketplace.visualstudio.com/items?itemName=tamasfe.even-better-toml)
extension, `playthrough.toml` gets completion, a description of each key and a check of its
value. An unknown key is marked, as `playthrough` would refuse it.

## Snippets

In a `.luau` file, type a prefix and press Tab:

| Prefix       | Inserts                                          |
| ------------ | ------------------------------------------------ |
| `spec`       | An end-to-end spec file with one test.           |
| `unitspec`   | A unit spec file with one test.                  |
| `test`       | `test("…", function(session) … end)`             |
| `describe`   | `describe("…", function() … end)`                |
| `beforeEach` | `test.beforeEach(function(session) … end)`       |
| `expect`     | `expect(…).toBe(…)`, with a choice of matcher.   |
| `click`      | `session:client(1):getByRole("button", { name = "…" }):click()` |
| `fuzzServer`, `expectNoLeaks`, `check` | A remote fuzzed, a leak check, a property check. |
| `mock`, `spy` | `local fs = Playthrough.mock("@lune/fs")`: a module mocked, or spied on, for every later require ([Mocking](../guide/mocking.md)). |
| `when`       | `Playthrough.when(fn, …).returns(…)`, with a choice of `returns`, `returnsOnce`, `errors`, `calls`. |
| `strict`     | A strict mock of a module.                       |
| `stubGlobal` | `print` (or another global) stubbed with a `jest.fn()`. |
| `backstage`  | A [stage](../guide/backstage.md) and a module required in it. |
| `advance`    | `stage:advance(…)`.                              |

## Settings

| Setting               | Default         | Meaning                                                              |
| --------------------- | --------------- | -------------------------------------------------------------------- |
| `playthrough.command` | `""`            | The command that runs the CLI. Empty: `playthrough` on `PATH`, else the extension's copy. To run it from source: `lune run packages/cli/src/main.luau --`. |
| `playthrough.env`     | `{}`            | Environment variables for every command, such as `PLAYTHROUGH_STUDIO`. |

Whether Studio's windows show during runs is the project's choice: `[studio] headed` in
`playthrough.toml`, as for the CLI.

A bare command name is looked up on `PATH` only, never in the project folder, so a file in a
project you open cannot stand in for `playthrough`.

## Limits

- One project per window. In a multi-root workspace, the first folder with a `playthrough.toml`
  is used.
- Going from a spec to its module follows requires by path, not `require(script.Parent.X)`.
- A `describe` block has no line of its own in `playthrough list`, so it sits at its first
  test's line. **Run Test at Cursor** on a block's `describe` line runs the test above it.
