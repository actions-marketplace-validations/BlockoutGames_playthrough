# Continuous integration

Unit specs (`playthrough test --unit`) run anywhere, GitHub's hosted runners included. End-to-end specs
(`playthrough run`) drive real Roblox Studio, so they need a machine where Studio is installed,
signed in, and able to open windows: a **self-hosted runner** you control. To run the unit specs
before each commit or push as well, see [Git hooks](git.md).

## The GitHub Action

`BlockoutGames/playthrough` is also an action: it installs the `playthrough` executable for the
runner's system from this repository's releases and runs the command you give it.

```yaml
# .github/workflows/test.yml
name: test

on: [push, pull_request]

jobs:
  unit:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write # for the coverage comment
    steps:
      - uses: actions/checkout@v4
      - uses: BlockoutGames/playthrough@v0
        with:
          args: test --unit --coverage --junit unit.xml
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: unit-report
          path: |
            .playthrough/
            !.playthrough/work/
```

| Input               | Default  | Meaning                                                      |
| ------------------- | -------- | ------------------------------------------------------------ |
| `args`              | `test`   | The command and its options, as on the command line.          |
| `version`           | (empty)  | A release tag such as `v0.2.0`, or `latest`. Empty: the release matching the action's ref (`@v0` gets the newest `v0.x.y`). |
| `working-directory` | `.`      | The project folder, where `playthrough.toml` is.              |
| `token`             | `github.token` | Downloads the release and comments on the pull request. |
| `coverage-comment`  | `true`   | On a pull request, post the coverage summary as one comment that each run updates. |
| `coverage-summary`  | `.playthrough/coverage/summary.md` | The summary it posts, relative to `working-directory`. |

The coverage comment needs `pull-requests: write`. A pull request from a fork gets a read-only
token, so there the step warns and the job goes on.

Projects that pin their tools with Rokit can instead `rokit add BlockoutGames/playthrough` and run
`playthrough` after `rokit install`; the results look the same.

## What a run shows on GitHub

Inside GitHub Actions, Playthrough adds two things by itself:

- **Annotations.** Each failed test is an error on its spec file and line, shown on the run's
  page and in the pull request's **Files changed**, with the failure message.
- **A job summary.** The totals and a table of failures, and with `--coverage` the coverage
  total and the files below 100%, on the job's summary page.

Upload `.playthrough/` as an artifact to keep the [HTML report](report.md) of each run, without
`.playthrough/work/` (the test places Playthrough built, which are large).
Download it and open `index.html`, or run `playthrough show-report <folder>`. JUnit (`--junit`) and
JSON (`--json`) files are still written for any other tool.

### The report as a live page

To publish main's latest report on GitHub Pages, set **Settings → Pages → Source** to
**GitHub Actions** and add two steps after Playthrough's, then a job that deploys them:

```yaml
      # in the job that runs Playthrough, after its step
      - if: ${{ !cancelled() && github.ref == 'refs/heads/main' }}
        run: rsync -a --exclude work/ .playthrough/ "$RUNNER_TEMP/site/"
      - if: ${{ !cancelled() && github.ref == 'refs/heads/main' }}
        uses: actions/upload-pages-artifact@v5
        with:
          path: ${{ runner.temp }}/site

  pages:
    if: ${{ !cancelled() && github.ref == 'refs/heads/main' }}
    needs: test
    runs-on: ubuntu-latest
    permissions:
      pages: write
      id-token: write
    environment:
      name: github-pages
      url: ${{ steps.deploy.outputs.page_url }}
    steps:
      - id: deploy
        uses: actions/deploy-pages@v5
```

The report is a single static page, so it needs nothing else. Playthrough's own report is at
[blockoutgames.github.io/playthrough](https://blockoutgames.github.io/playthrough/).

## The runner kit

[`packages/git/runner`](../../packages/git/runner/README.md) sets up a runner machine in one go, for GitHub
Actions or GitLab CI, on Windows or macOS. Install Roblox Studio and sign in with the CI account
first. Then get a token:

- **GitHub**: your repository's Settings > Actions > Runners > New self-hosted runner gives a
  registration token.
- **GitLab**: create the runner in your project's Settings > CI/CD > Runners > New project runner,
  with the tag `studio`. GitLab sets a runner's tags there, so `-Labels` does not apply. It gives
  an authentication token that starts with `glrt-`.

On Windows, signed in as the user the runner will run as, in a PowerShell window opened with
**Run as administrator**:

```powershell
.\setup.ps1 -Url https://github.com/you/your-game     # GitHub; asks for the token
.\setup.ps1 -Provider gitlab -Url https://gitlab.com  # GitLab; or your own GitLab's address
```

On macOS, signed in to the Mac's desktop as that user, from Terminal there (no sudo; it refuses
to run as root):

```bash
bash packages/git/runner/setup.sh --url https://github.com/you/your-game     # GitHub
bash packages/git/runner/setup.sh --provider gitlab --url https://gitlab.com  # GitLab
```

Each checks that Studio is installed, installs Rokit if it is missing, and downloads the runner
(GitHub's, or GitLab Runner with its SHA-256 checked) to `C:\actions-runner` or
`C:\gitlab-runner` on Windows, `~/actions-runner` or `~/gitlab-runner` on macOS. That folder is
open only to the runner's user (on Windows also SYSTEM and Administrators), so no other account
can change what the runner starts; the script stops if an existing folder is not locked that way,
or on macOS if another account could swap it through a folder above it. It registers the runner,
GitLab's with the shell executor and its `config.toml` in that folder. It never installs it as a
Windows service or a launch daemon, which run outside the desktop, where Studio cannot open.
Instead it starts the runner in the user's session at every logon: a scheduled task on Windows, a
LaunchAgent (`com.playthrough.runner`) under `caffeinate` on macOS, so the Mac stays awake.

On Windows it also turns off sleep and the screen saver's lock. On macOS it changes no power or
lock settings: it prints the `pmset` commands and Lock Screen settings to change yourself, and
when macOS first asks to allow Roblox Studio anything, allow it, since nobody will be there to
answer later. `-DryRun` (`--dry-run`) shows each step without changing anything; the kit's
[README](../../packages/git/runner/README.md) lists every option. Automatic sign-in stays a manual step,
because it stores the password: on Windows Microsoft's
[Autologon](https://learn.microsoft.com/sysinternals/downloads/autologon) does it safely, on
macOS System Settings > Users & Groups, with FileVault off.

Then make `playthrough doctor --runner` the first step of the e2e job: it fails the job early,
with the reason, when the runner has no desktop session or a tool is missing.

Setup also installs two **job hooks** in the runner folder, which the runner runs before and after
every job. They close any Studio a crashed or cancelled job left open, and only those: a Studio
whose command line opens a place in a `.playthrough/work` folder under that runner's folder. They
also delete `.playthrough/work` folders unused for a day in the job's workspace. They print
nothing when there is nothing to do, and never fail a job. On Windows, GitHub's runner needs an
execution policy that runs local scripts (`RemoteSigned`); setup checks it and leaves the hooks
out, with the command to fix it, if not.

To update or take down a runner:

```powershell
.\update.ps1 -Provider gitlab          # GitLab Runner: the latest release, SHA-256 checked
.\remove.ps1                           # unregister; asks for GitHub's removal token
.\remove.ps1 -Force                    # and delete the runner folder
```

On macOS, `bash update.sh` and `bash remove.sh` take the same options (`--provider`, `--force`,
`--dry-run`). GitHub's runner updates itself, so `update` only says so, unless `-Force` asks for a
fresh download. `remove` deletes the folder only with `-Force`, and only when it holds a runner
(`.runner`, or `config.toml`, next to the runner's program), so a mistyped path deletes nothing.
The kit's [README](../../packages/git/runner/README.md#remove) has every option.

## Setting up a runner machine

1. **A dedicated Windows or macOS machine or VM**, with a desktop session. Studio draws windows,
   so it cannot run as a background service with no desktop.
2. **Install Roblox Studio and sign in** with an account that can open your game's place files.
   Use a dedicated account for CI, not a person's own.
3. **Install the [GitHub Actions runner](https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners/adding-self-hosted-runners)**
   and give it a label, for example `studio`, or
   [GitLab Runner](https://docs.gitlab.com/runner/install/) with the shell executor and the tag
   `studio`.
4. **Run the runner in the signed-in user's session, not as a service.** On Windows, start it
   (`run.cmd`, or `gitlab-runner run`) from that user's login (a Startup shortcut or a scheduled
   task "at log on"), and turn on automatic sign-in so the session comes back after a reboot. A
   runner installed as a Windows service (`gitlab-runner install` makes one) runs in session 0,
   where Studio has no desktop and hangs.
5. **Install [Rokit](https://github.com/rojo-rbx/rokit)** for that user, so jobs can
   `rokit install` the project's tools.
6. **Leave the machine alone.** Turn off sleep and the screen saver's lock. On Windows, Studio
   runs on a hidden desktop of the runner's session ([Studio in the background](../reference/cli.md#studio-in-the-background)),
   so the session must still be signed in, but nobody using the machine disturbs a run. With
   `--headed`, and on macOS, nobody should use its mouse while jobs run: real input reaches the
   test windows.

## A workflow

[`packages/git/runner/github/playthrough.yml`](../../packages/git/runner/github/playthrough.yml) is a
complete workflow to copy into `.github/workflows/`. It has two jobs:

- **`unit`** runs `playthrough test --unit --coverage` on `ubuntu-latest`, with `pull-requests: write` for
  the coverage comment.
- **`e2e`** runs on `[self-hosted, studio]`: `rokit install`, `wally install` when the project has
  a `wally.toml`, `playthrough doctor --runner`, then `playthrough run --coverage`. It runs on
  pushes to the default branch, by hand, and on pull requests from a branch of the same
  repository. Never on a fork's.

Both upload `.playthrough/` without `.playthrough/work/`, and their JUnit file. `PLAYTHROUGH_VERSION`
at its top pins the release both use. A smaller workflow with only the e2e job:

```yaml
# .github/workflows/e2e.yml
name: e2e

on:
  push:
    branches: [main]
  workflow_dispatch:

concurrency: e2e-${{ github.ref }}

jobs:
  e2e:
    runs-on: [self-hosted, studio]
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@v4
      - name: Tools
        run: rokit install
      - name: Packages
        run: wally install
      - name: Runner check
        uses: BlockoutGames/playthrough@v0
        with:
          args: doctor --runner
      - name: End-to-end tests
        uses: BlockoutGames/playthrough@v0
        with:
          args: run --coverage --junit playthrough.xml --json playthrough.json
      - name: Results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: playthrough-results
          path: |
            playthrough.xml
            playthrough.json
            .playthrough/
            !.playthrough/work/
```

The JUnit file works with any test-report action that reads JUnit, if you want results shown on
the pull request.

## GitLab CI

[`packages/git/runner/gitlab/playthrough.gitlab-ci.yml`](../../packages/git/runner/gitlab/playthrough.gitlab-ci.yml)
has two jobs to include in your `.gitlab-ci.yml`. Pin a release tag in the URL:

<!-- x-release-please-start-version -->

```yaml
# .gitlab-ci.yml
include:
  - remote: https://raw.githubusercontent.com/BlockoutGames/playthrough/v0.4.0/packages/git/runner/gitlab/playthrough.gitlab-ci.yml
    inputs:
      e2e-args: --retries 1 # optional
```

<!-- x-release-please-end -->

Or copy the file into your project and include it with `local:` in place of `remote:`.

- **`playthrough:unit`** runs `playthrough test --unit --coverage` on any Linux runner, in an Ubuntu
  image: it installs Rokit, then `rokit install`.
- **`playthrough:e2e`** runs `playthrough doctor --runner`, then `playthrough run --coverage`, on
  the runner tagged `studio` (the runner kit with `-Provider gitlab`). Like the workflow above, it
  runs only on pushes to the default branch and on pipelines started by hand.

<!-- x-release-please-start-version -->

Both run the `playthrough` your `rokit.toml` pins (`rokit add BlockoutGames/playthrough@0.4.0`),
so they run the same version. The inputs `unit-args` and `e2e-args` add options to each command,
`e2e-tag` changes the runner's tag, and `stage` and `image` the job's stage and the unit job's
image. To change anything else, define the job again under the same name: GitLab merges your
keys over the template's.

<!-- x-release-please-end -->

What GitLab shows:

- **Test results** in the merge request and on the pipeline's **Tests** tab, from the JUnit file
  of each job.
- **Coverage in the diff**: in the merge request's **Changes**, each changed line is marked
  covered or not, from `.playthrough/coverage/cobertura.xml`.
- **The coverage total** of each job, read from the `All files` row Playthrough prints, in the
  merge request and in the project's coverage charts and badge.
- **The HTML report**: `.playthrough/` is kept as the job's artifact, without
  `.playthrough/work/`. Browse it from the job's page, or download it and open `index.html`.

A merge request from a fork runs its pipeline in the fork's project by default, where your
project's runner is not available. Keep it so, and don't run a fork's pipeline in your project
before you have read its changes: see [Keep forks off your runner](#keep-forks-off-your-runner).

## Other services

[`packages/git/runner`](../../packages/git/runner/README.md) has a file to copy for three more
services. Each runs the unit specs on the service's hosted machines and the end-to-end specs on a
self-hosted Windows machine with Studio, only on pushes to the main branch and by hand.

| Service | File | Copy it to | What it shows |
| ------- | ---- | ---------- | ------------- |
| Azure Pipelines | [`azure/azure-pipelines.yml`](../../packages/git/runner/azure/azure-pipelines.yml) | `azure-pipelines.yml` | JUnit in the run's **Tests** tab, Cobertura in its **Code Coverage** tab, `.playthrough/` as an artifact. |
| Bitbucket Pipelines | [`bitbucket/bitbucket-pipelines.yml`](../../packages/git/runner/bitbucket/bitbucket-pipelines.yml) | `bitbucket-pipelines.yml` | JUnit from `test-results/` on the pipeline, the report as an artifact. Bitbucket has no coverage view. |
| Forgejo, Gitea | [`forgejo/playthrough.yml`](../../packages/git/runner/forgejo/playthrough.yml) | `.forgejo/workflows/` or `.gitea/workflows/` | The artifacts and job summary, as on GitHub. |

The setup scripts install GitHub and GitLab runners only. For these services, install the
service's own agent on the Studio machine, by its own instructions, with one rule that does not
change: **run it in the signed-in user's desktop session, never as a service.**

- **Azure Pipelines**: a self-hosted agent in a pool named `Studio`, configured interactively
  (`config.cmd` without `--runAsService`; `--runAsAutoLogon` sets up the logon start for you).
- **Bitbucket**: a Windows runner with the label `studio`, its `start.ps1` started by a scheduled
  task at logon.
- **Forgejo and Gitea**: Forgejo Runner (or Gitea's `act_runner`) with the label `studio:host`,
  so jobs run on the machine itself rather than in a container, started at logon.

Then follow [Setting up a runner machine](#setting-up-a-runner-machine) for the rest: Rokit,
sleep, the screen saver and automatic sign-in.

Forgejo and Gitea read GitHub-style workflows, so their file is the GitHub one with a few
changes. The action is named by its full URL, `uses: https://github.com/BlockoutGames/playthrough@v0`.
It downloads Playthrough with `gh` from GitHub, so the runner needs `gh`, and a GitHub token in the
repository secret `PLAYTHROUGH_GITHUB_TOKEN` (a fine-grained token for public repositories, with
no permissions): the forge's own token is refused by GitHub. The coverage comment is off, since it
goes through GitHub's API, and artifacts use `upload-artifact@v3`, which older servers need.

## Several machines

With more than one runner, give each a part of the spec files with `--shard i/n`. Each shard
takes every nth file, so a folder's files spread over the machines. A shard with no files
passes.

```yaml
jobs:
  e2e:
    runs-on: [self-hosted, studio]
    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2, 3]
    steps:
      # checkout, tools and packages as above
      - uses: BlockoutGames/playthrough@v0
        with:
          args: run --shard ${{ matrix.shard }}/3 --retries 1 --junit playthrough-${{ matrix.shard }}.xml
```

Each shard writes its own reports. To see them as one, upload each shard's report and merge them
in a last job ([Merging reports](report.md#shards-merging-reports)). The coverage of every shard
adds up there too:

```yaml
      # last step of each shard
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: report-${{ matrix.shard }}
          path: |
            .playthrough/
            !.playthrough/work/

  report:
    needs: e2e
    if: always()
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v4
        with:
          pattern: report-*
          path: shards
      - uses: BlockoutGames/playthrough@v0
        with:
          args: merge-reports shards --report merged
      - uses: actions/upload-artifact@v4
        with:
          name: playthrough-report
          path: merged/
```

To use Codecov or Coveralls instead, upload each shard's `.playthrough/coverage/lcov.info`. They merge the
uploads of one commit.

## Keep forks off your runner

**Never run pull requests from forks on a self-hosted runner.** A pull request's specs are code,
and they would run on your machine with your Studio account. GitHub's own advice is to use
self-hosted runners only with private repositories, or with workflows forks cannot trigger. The
smaller workflow above runs only on pushes to `main` and by hand, never on `pull_request`. The
template's e2e job also runs for pull requests whose branch is in your repository, which only
people with write access can push, and never for a fork's:

```yaml
if: >-
  github.event_name == 'workflow_dispatch' ||
  (github.event_name == 'push' && github.ref == format('refs/heads/{0}', github.event.repository.default_branch)) ||
  (github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository)
```

Never use `pull_request_target` for the e2e job: it runs with your repository's secrets, and
checking out the pull request's code in it would run a fork's specs on your machine. For a public
repository, run the suite on `main` after merging, or have a maintainer start it by hand for a
pull request they have read. Azure Pipelines, Bitbucket, Forgejo and Gitea follow the same rule
in their files.

## How long a run takes

Studio launches once and stays open; each end-to-end spec file then takes about 10 to 20 seconds
for its test session to start and its players to join, plus the tests themselves. End-to-end
files run one at a time on a machine (when a multiplayer test ends, Studio ends the test running
in every other Studio too), so spread a long suite over machines with `--shard`. Integration
sessions do run side by side with `--workers`. Each Studio needs 1 to 2 GB of memory for itself
and its players.
