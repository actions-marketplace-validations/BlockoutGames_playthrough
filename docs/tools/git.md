# Git hooks

Unit specs run in a few seconds, so git can run them for you: the ones that changed before each
commit, and all of them before each push. End-to-end specs need Studio and stay in
[CI](ci.md).

## The hooks

```bash
playthrough hooks install
```

writes Playthrough's two hooks into the repository's `.git/hooks/`:

- **`pre-commit`** runs `playthrough test --unit --only-changed`: the unit specs you changed, and those
  whose modules you changed.
- **`pre-push`** runs `playthrough test --unit`: every unit spec.

It never overwrites a hook it did not write. Each hook it writes has the line `# playthrough-hook`,
and the canonical copies are in [`packages/git/hooks/`](../../packages/git/hooks). They are POSIX
`sh`, so Git for Windows runs them too.

To skip them once:

```bash
PLAYTHROUGH_SKIP_HOOKS=1 git commit -m "wip"
PLAYTHROUGH_SKIP_HOOKS=1 git push
```

`git commit --no-verify` and `git push --no-verify` skip them too. When `playthrough` is not on
`PATH`, the hooks print a note and let the commit or push through: they never block someone who
has not run `rokit install` yet. A git client started from a desktop shortcut may have a shorter
`PATH` than your terminal; if the hooks never run there, that is why.

The hooks run from the repository's root. If the project (its `playthrough.toml` or
`default.project.json`) is in a subfolder, put `cd game || exit 1` (your folder) before the
`playthrough` line.

## Only what changed

```bash
playthrough test --unit --only-changed
playthrough test --unit --only-changed=origin/main
playthrough run --only-changed
```

`--only-changed` runs:

- the spec files that changed since `HEAD`: staged, unstaged and untracked;
- the spec files with a `require` that names a changed module, such as
  `require(Shared.Inventory)` or `require("../src/Shared/Inventory")` for
  `src/Shared/Inventory.luau` (an `init.luau` goes by its folder's name).

`--only-changed=<ref>` compares with a branch, tag or commit instead of `HEAD`. With
`origin/main` it runs what your branch changed, which suits a pull request.

With no changed spec, it prints that and exits 0. A spec that reaches a changed module only
through another module, without naming it, is not picked: the `pre-push` hook, which runs every
spec, catches those.

The hook runs what is in your working tree, so unstaged changes count too. To test exactly what
you commit, stage everything first, or use the pre-commit framework below, which sets unstaged
changes aside while its hooks run.

## The pre-commit framework

With [pre-commit](https://pre-commit.com) (3.2 or newer), add to `.pre-commit-config.yaml`:

<!-- x-release-please-start-version -->

```yaml
repos:
  - repo: https://github.com/BlockoutGames/playthrough
    rev: v0.4.0
    hooks:
      - id: playthrough-test-changed # before each commit, when a .lua or .luau file is staged
      - id: playthrough-test # before each push
```

<!-- x-release-please-end -->

Then `pre-commit install --hook-type pre-commit --hook-type pre-push`. Both hooks run the
`playthrough` on `PATH` (`language: system`), and fail if it is missing. `SKIP=playthrough-test
git push` skips one by its id.

## Lefthook

With [Lefthook](https://github.com/evilmartians/lefthook), in `lefthook.yml`:

```yaml
pre-commit:
  commands:
    playthrough:
      glob: "*.{lua,luau}"
      run: playthrough test --unit --only-changed

pre-push:
  commands:
    playthrough:
      run: playthrough test --unit
```

Then `lefthook install`. `LEFTHOOK=0 git commit` skips them.

## Husky

With [husky](https://typicode.github.io/husky/) (v9), for a project that already uses npm:

```bash
echo "playthrough test --unit --only-changed" > .husky/pre-commit
echo "playthrough test --unit" > .husky/pre-push
```

`HUSKY=0 git commit` skips them.
