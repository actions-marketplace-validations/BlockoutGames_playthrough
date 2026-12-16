# Install Playthrough

Playthrough is a program you run from a terminal: you type `playthrough test` and it runs your
game's tests. It installs the same way as Rojo, Lune, Wally and the other Roblox tools: with
**[Rokit](https://github.com/rojo-rbx/rokit)**, in about two minutes.

```bash
rokit add BlockoutGames/playthrough
```

Already use Rokit? That line is all you need: skip to [Set up your game](#set-up-your-game). New to
it? Follow **A** below. Prefer not to use a tool manager? **B** downloads the program instead.

Use VS Code and would rather not use a terminal? Install the
[Playthrough extension](../tools/vscode.md): when it finds no `playthrough`, it offers to install
its own copy, checked against the release's checksum, and its walkthrough sets up your game. A
project pinned with Rokit still runs its pinned version, in the editor and in CI.

## Before you start

- **A computer running Windows or macOS** with **[Roblox Studio](https://create.roblox.com/landing)**
  installed and signed in. Playthrough opens Studio by itself to run your tests. (Unit tests,
  which don't need Studio, also run on Linux.)
- **A terminal.** On Windows, open the Start menu and type **PowerShell**. On macOS, press
  <kbd>⌘</kbd> <kbd>Space</kbd> and type **Terminal**. Every command below is typed there,
  followed by <kbd>Enter</kbd>.

## A. Install with Rokit (the standard way)

[Rokit](https://github.com/rojo-rbx/rokit) is the standard installer for Roblox command-line
tools. It keeps track of which tools, and which versions, each project uses.

### 1. Install Rokit (once per computer)

Skip this if `rokit --version` already prints a version.

::: code-group

```powershell [Windows (PowerShell)]
Invoke-RestMethod https://raw.githubusercontent.com/rojo-rbx/rokit/main/scripts/install.ps1 | Invoke-Expression
```

```bash [macOS and Linux]
curl -sSf https://raw.githubusercontent.com/rojo-rbx/rokit/main/scripts/install.sh | bash
```

:::

Then **close the terminal and open a new one**, so it finds `rokit`.

### 2. Add Playthrough to your project

Go to your game's folder (an empty folder is fine for a new game) and add Playthrough and Rojo,
which Playthrough uses to build your game for Studio:

```bash
cd path/to/your/game
rokit init                        # only if the folder has no rokit.toml yet
rokit add BlockoutGames/playthrough
rokit add rojo-rbx/rojo           # skip if the project already uses Rojo or Argon
```

Rokit asks whether you trust each tool the first time: answer **y**.

This writes the tools into `rokit.toml`. Commit that file: a teammate who clones the project runs
`rokit install` and gets the same versions.

::: tip Just want to try it?
`rokit add --global BlockoutGames/playthrough` installs it for your whole computer, without a
project.
:::

### 3. Check it works

```bash
playthrough --version
```

It prints `playthrough` and a version number. You're done: go to [Set up your game](#set-up-your-game).

### Using Aftman or Foreman instead?

Playthrough's releases work with every Roblox tool manager, as Rojo's do.

<!-- x-release-please-start-version -->

::: code-group

```bash [Aftman]
aftman add BlockoutGames/playthrough
```

```toml [Foreman (foreman.toml)]
[tools]
playthrough = { source = "BlockoutGames/playthrough", version = "0.4.0" }
```

:::

<!-- x-release-please-end -->

With Foreman, run `foreman install` after adding the line.

## B. Download the program

### 1. Download

Open the **[latest release](https://github.com/BlockoutGames/playthrough/releases/latest)** and,
under **Assets**, download the file for your computer:

| Your computer | File to download |
| --- | --- |
| Windows (almost every PC) | `playthrough-…-windows-x86_64.zip` |
| Windows on ARM (Snapdragon laptops) | `playthrough-…-windows-aarch64.zip` |
| Mac with Apple silicon (M1, M2, M3, M4…) | `playthrough-…-macos-aarch64.zip` |
| Mac with an Intel processor | `playthrough-…-macos-x86_64.zip` |
| Linux (unit tests only) | `playthrough-…-linux-x86_64.zip`, or `…-linux-aarch64.zip` on ARM |

Not sure which Mac you have? Apple menu → **About This Mac**: "Chip: Apple M…" means Apple
silicon, "Processor: Intel" means Intel.

### 2. Install it

Paste the commands for your system. They unzip the download from your Downloads folder, put
`playthrough` in a folder of its own and tell your terminal where to find it.

::: code-group

```powershell [Windows (PowerShell)]
$zip = Get-ChildItem "$HOME\Downloads\playthrough-*-windows-*.zip" | Sort-Object LastWriteTime | Select-Object -Last 1
$dir = "$env:LOCALAPPDATA\Playthrough\bin"
Expand-Archive $zip.FullName $dir -Force
$path = [Environment]::GetEnvironmentVariable("Path", "User")
if (($path -split ";") -notcontains $dir) { [Environment]::SetEnvironmentVariable("Path", "$path;$dir", "User") }
```

```bash [macOS]
cd ~/Downloads
unzip -o "$(ls -t playthrough-*-macos-*.zip | head -1)" -d playthrough-download
sudo mkdir -p /usr/local/bin
sudo mv playthrough-download/playthrough /usr/local/bin/playthrough
sudo chmod +x /usr/local/bin/playthrough
sudo xattr -d com.apple.quarantine /usr/local/bin/playthrough 2>/dev/null; true
```

```bash [Linux]
cd ~/Downloads
unzip -o "$(ls -t playthrough-*-linux-*.zip | head -1)" -d playthrough-download
mkdir -p ~/.local/bin
mv playthrough-download/playthrough ~/.local/bin/playthrough
chmod +x ~/.local/bin/playthrough
```

:::

On macOS, `sudo` asks for your Mac's password (nothing shows as you type it). The `xattr` line
stops macOS from refusing to open a program downloaded from the internet that is not from the App
Store.

Then **close the terminal and open a new one**, so it finds `playthrough`.

### 3. Check it works

```bash
playthrough --version
```

It prints `playthrough` and a version number.

Playthrough builds your game for Studio with **[Rojo](https://rojo.space)**. If your project
doesn't use Rojo or Argon yet, install Rojo too: its
[installation guide](https://rojo.space/docs/v7/getting-started/installation/) has a download
for each system.

## Set up your game

In your game's folder (or an empty folder), run:

```bash
playthrough init     # adds playthrough.toml, an example test per level, and editor types
playthrough doctor   # checks that Studio, Rojo and your project are ready
playthrough test     # runs the example tests
```

`doctor` ends with `ready to run` when everything is in place, and says what is missing
otherwise. **[Getting started](getting-started.md)** walks through what `init` made and your
first real test.

## Add-ons

All optional, and all of them use the `playthrough` you just installed.

- **[VS Code extension](../tools/vscode.md)**: your tests in VS Code's Testing view, with results
  and coverage in the editor. Search **Playthrough** in the Extensions view, or download
  `playthrough-vscode-….vsix` from the [latest release](https://github.com/BlockoutGames/playthrough/releases/latest)
  and choose **⋯ → Install from VSIX…** in the Extensions view.
- **[Studio plugin](../tools/plugin.md)**: run tests in the Studio you already have open.
  `Playthrough.rbxm` is in the same release.
- **[AI agents](../tools/ai.md)**: `playthrough init` already set up Claude Code, Cursor, Copilot
  and others to run your tests.

## Updating

- **Rokit:** `rokit update BlockoutGames/playthrough`, then commit `rokit.toml`.
- **Downloaded:** download the new release and repeat step 2 of B.

Then run `playthrough init` once in each project: it refreshes the copy of Playthrough's library
that your editor reads, and leaves your files alone.

## Uninstalling

- **Rokit:** remove the `playthrough` line from the project's `rokit.toml`.
- **Downloaded:** delete `%LOCALAPPDATA%\Playthrough` on Windows, `/usr/local/bin/playthrough`
  on macOS or `~/.local/bin/playthrough` on Linux.

## Something went wrong?

| What you see | What to do |
| --- | --- |
| `playthrough` (or `rokit`) is not recognized / command not found | Close the terminal and open a new one. If it still fails, repeat step 2. |
| macOS: "cannot be opened because the developer cannot be verified" | Run the `xattr` line from step 2 again. |
| `playthrough doctor` says Studio is missing | Install Roblox Studio and sign in once. |
| `playthrough doctor` says Rojo is missing | `rokit add rojo-rbx/rojo`, or install Rojo from [rojo.space](https://rojo.space). |

More in [Troubleshooting](../troubleshooting.md), or ask on
[GitHub](https://github.com/BlockoutGames/playthrough/discussions).
