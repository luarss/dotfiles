# Classify worktrees

Running `prune-worktrees` without `--remove` prints a table of linked worktrees with a status and reason, then a summary on stderr. It changes nothing in the worktrees. By default only dead worktrees (MISSING, MERGED, SQUASHED, GONE, PUSHED) are listed, `--stale DAYS` adds live worktrees whose last commit is at least DAYS old (removable with `--remove-stale`, see `remove.md`), and `--all` adds every ACTIVE, NO_COMMITS, LOCKED, and UNKNOWN worktree.

## Sub-features

- `classify-dead` lists only dead worktrees by default.
- `classify-all` lists every linked worktree with `--all`.
- `classify-merged` reports a tip contained in `<remote>/HEAD` as MERGED.
- `classify-squashed` reports a squash-merged branch as SQUASHED.
- `classify-missing` reports a deleted worktree dir as MISSING.
- `classify-pushed` reports a detached worktree whose commit is on a `<remote>/*` branch as PUSHED (dead, no branch to delete).
- `classify-stale` adds `; stale: last commit N days ago` to live worktrees at least `--stale DAYS` old and lists them without `--all`, with `, not on remote` appended when no `<remote>/*` branch contains the tip (NO_COMMITS counts as on remote). Stale rows are only removed with `--remove --remove-stale`.
- `classify-active` reports the three ACTIVE reasons: upstream exists, local-only, and detached HEAD.
- `classify-no-commits` reports a never-pushed branch with no new commits as NO_COMMITS (not dead).
- `classify-pr-merged` reports a branch whose merged PR contains its tip as MERGED, even when the PR targeted a branch other than `<remote>/HEAD` (see `pull-requests.md`).
- `classify-locked` reports a locked worktree as LOCKED.
- `classify-unknown` reports a repo with no remote default branch as UNKNOWN.
- `classify-dirty` sets DIRTY=`yes` when there are uncommitted or untracked files.
- `classify-summary` prints `N repos, M linked worktrees, K dead: R to remove, B branches to delete, D skipped (dirty, use --force); S stale (no commits in DAYS+ days, review by hand) — dry run, pass --remove to delete` on stderr (the skipped part only when D > 0, the stale part only when S > 0).

## How to get to it (user POV)

- `prune-worktrees`, which scans the current directory. **Only ever driven from inside the sandbox root** (see `discovery.md`).
- `prune-worktrees <root>`
- `prune-worktrees <root> --all`
- `prune-worktrees <root> --stale 30`

## Driving it with verify.sh

Preconditions:

- Fresh fixture. `$V doctor $RUN` is clean.

- **Dead-only report.** Run `$V run $RUN dry-dead -- --no-fetch`. Exit `0`. stdout rows are exactly PUSHED `(<sha7>)` at `wt/detached-pushed`, MERGED `feat-dirty-merged` (DIRTY `yes`), MERGED `feat-merged`, MISSING `feat-missing`, MERGED `feat-pr-merged`, and SQUASHED `feat-squashed`. No ACTIVE, NO_COMMITS, LOCKED, or UNKNOWN rows. stderr ends with `3 repos, 14 linked worktrees, 6 dead: 5 to remove, 3 branches to delete, 1 skipped (dirty, use --force) — dry run, pass --remove to delete`.
- **Full report.** Run `$V run $RUN dry-all -- --no-fetch --all`. You get 14 rows, with these REASONs:
  - `feat-active`: `upstream exists, unmerged`
  - `(<sha7>)` at `wt/detached`: ACTIVE `detached HEAD with unmerged commits`
  - `(<sha7>)` at `wt/detached-pushed`: PUSHED `detached HEAD, commit is on origin/feat-active`
  - `feat-local`: `local-only branch with unmerged commits`
  - `feat-gone`: ACTIVE `upstream exists, unmerged` (no fetch yet)
  - `feat-empty`: NO_COMMITS `no commits beyond origin/main, never pushed`
  - `feat-locked`: LOCKED `worktree is locked`
  - `feat-noremote`: UNKNOWN `no remote default branch found`
  - `feat-squashed`: `changes squash-merged into origin/main`
  - `feat-missing`: `worktree directory no longer exists`
  - `feat-pr-merged`: MERGED `PR #101 merged into release`
  - `feat-pr-ahead`: ACTIVE `PR #102 merged into release, local commits after it`
- **Stale report.** Run `$V run $RUN dry-stale -- --no-fetch --stale 30`. The rows are the six dead ones plus ACTIVE `feat-local` with REASON `local-only branch with unmerged commits; stale: last commit 100 days ago, not on remote`. stderr ends with `6 dead: 5 to remove, 3 branches to delete, 1 skipped (dirty, use --force); 1 stale (no commits in 30+ days, review by hand) — dry run, pass --remove to delete`.
- **No side effects.** In all three evidence dirs, `state.diff` is empty.

## Gotchas

- **Known bug (symlinked root):** the PATH column is `os.path.relpath(<git's realpath>, <root as typed>)`. If the root goes through a symlink, rows show junk like `../../../../private/var/...`. Repro: build a fixture, then run `bin/prune-worktrees "$TMPDIR/verify-prune-worktrees/$RUN/root" --no-fetch --all` with the unresolved `$TMPDIR`. The helper sidesteps this by resolving the sandbox path. If you verify a fix, drive it with the unresolved path.
- MISSING detection relies on git's `prunable` flag or a missing dir. A worktree whose dir exists but is broken in some other way is not MISSING.
- `wt/missing` has DIRTY blank because the dirty check is skipped when the dir is gone.
- LOCKED is checked before merge state, so a locked merged worktree is never dead.
- Use `--no-fetch` in this recipe. With fetch, `feat-gone` becomes GONE and the dead count is 7 (see `fetch.md`).
- PUSHED only applies to detached worktrees. A detached commit already in `<remote>/HEAD` is MERGED first. A dirty PUSHED worktree is skipped without `--force`, like any dirty dead one.
- Stale age is the last commit's committer date, not file mtimes, so uncommitted edits don't make a worktree fresh. Dead and MISSING worktrees are never marked stale.
