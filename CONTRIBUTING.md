# Contributing to Playthrough

Thank you for helping. Playthrough is free and open source, and every bug report, idea, doc fix
and pull request makes it better for everyone who tests Roblox games.

## Before you start

- **Found a bug?** Search the [issues](https://github.com/BlockoutGames/playthrough/issues)
  first, then open one with the bug form. A spec that shows the problem is the best report there is.
- **Have an idea?** Open a feature request, or start a
  [discussion](https://github.com/BlockoutGames/playthrough/discussions) for something bigger,
  before you write the code. It saves both of us a pull request that has to change direction.
- **Found a security problem?** Do not open an issue. Follow [SECURITY.md](SECURITY.md).

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Setting up

You need [Rokit](https://github.com/rojo-rbx/rokit). For the end-to-end self-test you also need
Roblox Studio, installed and signed in, on Windows or macOS.

```bash
git clone https://github.com/BlockoutGames/playthrough.git
cd playthrough
rokit install        # Lune, Rojo, StyLua, Selene, luau-lsp and actionlint, pinned in rokit.toml
lune run check       # format, lint, strict types, unit specs: what CI runs
lune run selftest    # builds the executable and runs fixtures/demo in Studio
lune run plugincheck # runs three specs through the Studio plugin's modules and playthrough serve
lune run genbench    # scores playthrough generate: pass rate, coverage, mutation score vs the specs
```

`lune run bundle` builds `build/playthrough(.exe)` on its own, and
`lune run packages/cli/src/main.luau -- <command>` runs the command from source (with no built-in
runtime, so a project needs the copy a built `playthrough init` writes).

The HTML report's app is TypeScript in `packages/report-app`, committed built as
`packages/cli/src/report/bundle.luau`, so only someone changing it needs Node (24, or 22.18 and
later). `npm run dev` there serves it with sample reports (`npm run samples` takes fresh ones
from your last runs), `npm test` checks its types and logic, and `npm run build` rebuilds the
bundle; `lune run check` fails while the bundle is older than the app's source.

## Where things are

```text
packages/runtime/  The runtime: spec, describe, test, expect, locators, the harnesses
packages/cli/      The playthrough command (a Lune program, bundled into one executable)
packages/backstage/ Backstage, the small Roblox engine unit specs run on; needs nothing else here
packages/plugin/   The Studio plugin: a panel that runs specs through `playthrough serve`
packages/report-app/ The HTML report's app (TypeScript, Preact, Tailwind), built into the CLI
packages/skill/    The agent skill, built into the executable for `init` (docs/tools/ai.md)
tests/             Unit specs for both, run by the CLI's own `test` command (lune run test)
fixtures/demo/     A small game and its specs: the end-to-end self-test
fixtures/jest/     A project written for Jest-Lua, run unchanged by `playthrough test`
fixtures/testez/   A project written for TestEZ, run unchanged by `playthrough test`
docs/              The documentation the README links to
website/           The docs site (VitePress) built from docs/: `npm run dev` there serves it
.lune/             check, test, bundle, selftest, plugincheck, and corpus (the instrumenter against
                   real code)
```

Each part is described in [How it works](docs/how-it-works.md).

## Making a change

1. Branch from `main`: `fix/…`, `feat/…`, `docs/…`, `chore/…`, `refactor/…`, `test/…` or `ci/…`.
2. Keep the change to one thing. Unrelated fixes go in their own pull request.
3. Add or change a unit spec in `tests/` for any logic you touch. Anything a player can see
   belongs in a spec in `fixtures/demo/e2e/` too.
4. Update the docs in the same pull request when behaviour changes, and add a line under
   **Unreleased** in [CHANGELOG.md](CHANGELOG.md).
5. Run `lune run check`. If you changed the runtime or the CLI, run `lune run selftest` too and say
   in the pull request that it passed (CI cannot run Studio for pull requests from forks).

## Code style

- Every file starts with `--!strict`, and the type checker passes with no errors.
- StyLua formats and Selene lints; `lune run check` runs both.
- Names are whole words. Comments say why, not what: a header on each module says what it owns
  and how to call it.
- The runtime's pure modules (`Values`, `Spec`, `Expect`) never touch `game`, so Lune can test
  them. Keep it that way.
- No new dependency without an issue that agrees on it first.

## Commit messages

[Conventional Commits](https://www.conventionalcommits.org), in the imperative, at most 72
characters in the subject:

```text
fix(input): wait for the top bar inset before the first click
feat(locator): add getByPlaceholder
docs: explain failOnErrors
```

`feat` and `fix` appear in the changelog; a breaking change says `BREAKING CHANGE:` in the body.

## Sign your commits (DCO)

Playthrough is MIT and always will be. To keep every line of it clearly contributable, each
commit carries a sign-off that you agree to the
[Developer Certificate of Origin](https://developercertificate.org): you wrote it, or have the
right to submit it under the project's license. Add it with `-s`:

```bash
git commit -s -m "fix(input): wait for the top bar inset before the first click"
```

That adds `Signed-off-by: Your Name <you@example.com>` with your Git name and email, which must
match the commit's author. A pull request check lists any commit without it. To sign the commits
you already made: `git rebase --signoff main`, then push with `--force-with-lease`.

## Pull requests

Fill in the template. A maintainer reviews every pull request; expect questions, not silence. We
squash-merge, so the pull request title becomes the commit on `main`.

## Releases

Releases come from a pull request. On every push to `main`, release-please keeps one open pull
request, "chore(main): release X.Y.Z", which bumps every version (`version.txt`,
`Playthrough.version`, the extension's `package.json`) and writes `CHANGELOG.md` from the commit
titles: `feat` is a minor version before 1.0.0, `fix` a patch, `!` a breaking change. Merging it
releases: the executables for Windows, macOS and Linux, the Studio plugin and the VS Code extension
go on a GitHub Release (which is what Rokit installs), the container image is pushed, and the
extension is published to the Visual Studio Marketplace and Open VSX. Don't change version
numbers by hand. Versions follow [Semantic Versioning](https://semver.org);
before 1.0.0, a minor version may change the API.
