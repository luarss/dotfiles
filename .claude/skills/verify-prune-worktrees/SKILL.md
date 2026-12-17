---
name: verify-prune-worktrees
description: Drive the real `bin/prune-worktrees` CLI (dotfiles repo) against a disposable git fixture to prove how it classifies worktrees (MERGED/SQUASHED/GONE/MISSING/PUSHED/ACTIVE/NO_COMMITS/LOCKED/UNKNOWN), flags stale ones, removes dead and (with `--remove-stale`) stale ones, fetches, and finds repos. Use this after changing bin/prune-worktrees or when asked to confirm its behavior. Never point it at ~/work.
---

# Verify prune-worktrees

`bin/prune-worktrees` is a Python 3 CLI with no dependencies. It walks a root dir (default: the current directory), finds git repos, and classifies every linked worktree against `<remote>/HEAD`, then asks `gh` whether a merged PR covers any branch still unmerged there. It is a dry run unless you pass `--remove`. `install.sh` (`install_bin`) symlinks it to `~/.local/bin/prune-worktrees`.

**Isolation rule:** the default root is the current directory (often the user's real `~/work` or a repo under it), and `--remove` destroys real worktrees and their merged branches there (and `--delete-branches` unmerged ones too). Verification always runs against a sandbox fixture built by the helper. The helper refuses to run unless the root carries its fixture marker. Never run `prune-worktrees` with no root argument, and never pass `--remove` with `~/work` as the root. Each run-id has its own sandbox, so parallel runs never collide.

## Helper

All steps go through one executable script:

```bash
V=/Users/shuisong/work/dotfiles/.claude/skills/verify-prune-worktrees/scripts/verify.sh
RUN=pw-$(date +%Y%m%d-%H%M%S)
$V fixture  $RUN                      # build sandbox
$V doctor   $RUN                      # read-only health check
$V run      $RUN <label> -- <flags>   # run the CLI on the sandbox root, capture evidence
$V paths    $RUN                      # print sandbox/root/evidence paths
$V env      $RUN                      # print the sandbox exports for a direct invocation
$V cleanup  $RUN                      # delete the sandbox, keep evidence
```

The helper exports `GIT_CONFIG_GLOBAL=<sandbox>/gitconfig` and `GIT_CONFIG_NOSYSTEM=1`. That gives a fixed identity, `init.defaultBranch=main`, and no gpg signing, and it keeps the user's global hooks and config out of the run. It also exports `PRUNE_WORKTREES_GH=<sandbox>/bin/gh`, a stub that answers `gh pr list --head <branch>` from `<sandbox>/gh-prs/<branch>.json` and logs every call, so no run ever reaches GitHub. Set `PRUNE_WORKTREES_BIN=~/.local/bin/prune-worktrees` to exercise the installed symlink instead of the repo file.

A few recipes cannot go through `run`, because it always passes the sandbox root and never has a terminal: a subdirectory root, a broken `gh`, and the progress bar. For those, `eval "$($V env $RUN)"` exports the same isolation (`GIT_CONFIG_GLOBAL`, `GIT_CONFIG_NOSYSTEM`, `GIT_TERMINAL_PROMPT`, `PRUNE_WORKTREES_GH`) plus `PRUNE_WORKTREES_BIN`, `SANDBOX`, `ROOT`, and `EVIDENCE`, and then you call `"$PRUNE_WORKTREES_BIN"` yourself on a path under `$ROOT`. It refuses without the fixture marker. Never call the binary directly without it.

## Launch

There is no server. "Launch" means building the fixture:

```bash
$V fixture $RUN
```

You are ready when it prints `fixture ready: <root>` and exits 0. The sandbox lives at `$(cd $TMPDIR && pwd -P)/verify-prune-worktrees/$RUN`, with the path resolved through symlinks (see the path gotcha in `features/classify.md`). Layout:

| Path under `root/` | Repo | Expected status |
|---|---|---|
| `wt/merged` | app, `feat-merged` pushed, then `--no-ff` merged into main | MERGED |
| `wt/dirty-merged` | app, merged, plus an untracked file | MERGED, dirty |
| `wt/squashed` | app, 2 commits squash-merged into main | SQUASHED |
| `wt/gone` | app, pushed, then branch deleted in the bare remote | ACTIVE with `--no-fetch`, GONE after fetch |
| `wt/missing` | app, directory `rm -rf`'d | MISSING |
| `wt/active` | app, pushed, unmerged | ACTIVE "upstream exists" |
| `wt/local` | app, never pushed, unmerged, last commit 100 days ago | ACTIVE "local-only", stale with `--stale 30` |
| `wt/detached` | app, detached at an unmerged commit | ACTIVE "detached HEAD" |
| `wt/detached-pushed` | app, detached at the tip of `feat-active` (on `origin/feat-active`) | PUSHED |
| `wt/empty` | app, `feat-empty` at an old main commit, never pushed | NO_COMMITS |
| `wt/pr-merged` | app, pushed, merged into `release` (not main), stub PR #101 at its tip | MERGED "PR #101 merged into release" |
| `wt/pr-ahead` | app, like pr-merged (PR #102), plus one local commit after the PR head | ACTIVE "local commits after it" |
| `wt/locked` | app, `git worktree lock` | LOCKED |
| `wt/noremote` | `noremote/` repo with no remote | UNKNOWN |
| `wt/shadowed` | `nested/lib/inner/shadowed`, a repo nested inside the `nested/lib` repo | not listed |
| `wt/skipped` | `node_modules/skipped` | not listed |

The bare remote is at `<sandbox>/remotes/app.git`, outside the scanned root, so `fetch --prune` only touches the local filesystem.

## Doctor

```bash
$V doctor $RUN
```

This is read-only and exits non-zero on any `FAIL`. It checks for python3 >= 3.9 (the script uses `str.removeprefix`), git, that the binary is executable and `--help` parses, that the fixture marker exists, that the root is not `~/work`, that the sandbox gitconfig exists, that app's `origin` is a local directory, that `origin/HEAD` resolves, and that the `gh` stub is in place. It also prints where `~/.local/bin/prune-worktrees` points and the evidence dir. Run it first, and again whenever output looks wrong.

## Drive

```bash
$V run $RUN <label> -- <prune-worktrees flags>
```

This runs `prune-worktrees <sandbox-root> <flags>`. Labels must be unique per run. Most fixture states can only be removed once, so for an independent scenario, build a new run-id instead of reusing a mutated fixture. Feature recipes are in [`features/README.md`](features/README.md).

## Evidence

Each `run` writes the following to `~/.cache/verify-prune-worktrees/<run-id>/<label>/` (override with `VERIFY_PRUNE_EVIDENCE_DIR`):

- `command.txt`: the exact argv
- `stdout.txt`: the table (STATUS, DIRTY, BRANCH, PATH, REASON), uncolored unless you pass `--color always`
- `stderr.txt`: warnings plus the summary line (`N repos, M linked worktrees, K dead: R to remove, … — dry run`). No progress bar: `run` is not a terminal (see `features/output.md`)
- `exit-code.txt`
- `gh-calls.txt`: every call the CLI made to the `gh` stub
- `state-before.txt` / `state-after.txt`: `git worktree list --porcelain` and `git branch -a -vv` for every fixture repo, the remote's branches, and `ls wt/`
- `state.diff`: what the run actually changed on disk

Proof standards:

- Go through the real CLI entry point with real flags. Never import the module and call `classify()` directly.
- A claim needs both the table row (what the user sees) and the state diff (the side effect). Example: "removed" in REASON must match a worktree, a `wt/` dir, and (with `--delete-branches`) a branch disappearing in `state.diff`.
- A dry run must show an **empty** `state.diff`. Don't take "dry run" on faith. Note that dry runs still `git fetch --prune` (which updates remote-tracking refs) and write dangling objects through `commit-tree` (the squash probe). Both are expected.

## Cleanup

```bash
$V cleanup $RUN
```

This deletes only `<sandbox base>/<run-id>` and refuses if the fixture marker is missing. Evidence under `~/.cache/verify-prune-worktrees/<run-id>/` is kept, and cleanup prints its path. Run cleanup after failed attempts too. To clear a run-id before rebuilding, run cleanup then fixture again. `fixture` refuses to overwrite an existing sandbox.
