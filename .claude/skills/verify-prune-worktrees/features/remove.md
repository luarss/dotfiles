# Remove dead worktrees

With `--remove`, every dead worktree (MISSING, MERGED, SQUASHED, GONE) is cleaned up. MISSING ones go through `git worktree prune`, and the rest through `git worktree remove`. Dirty dead worktrees are skipped unless you pass `--force`. The local branch of a removed MERGED or SQUASHED worktree is force-deleted by default; `--keep-branches` keeps it. `--delete-branches` also deletes the branch of GONE and MISSING worktrees. The two flags are mutually exclusive. Live worktrees are never touched, except stale ones with `--remove-stale`.

## Sub-features

- `remove-clean` removes clean MERGED, SQUASHED, and GONE worktrees and reports `removed`.
- `remove-prune-missing` prunes MISSING entries and reports `pruned`.
- `remove-skip-dirty` leaves a dirty dead worktree and reports `skipped: dirty (use --force)`.
- `remove-force` removes a dirty dead worktree with `--force`.
- `remove-default-branches` deletes the branch of removed MERGED and SQUASHED worktrees and reports `branch deleted`, but keeps GONE and MISSING branches.
- `remove-keep-branches` keeps every local branch with `--keep-branches`.
- `remove-delete-branches` also deletes GONE and MISSING branches with `--delete-branches`.
- `remove-spares-live` leaves ACTIVE, NO_COMMITS, LOCKED, and UNKNOWN worktrees intact.
- `remove-stale` with `--remove-stale` (which sets `--stale 30` unless given) also removes stale ACTIVE and NO_COMMITS worktrees that are clean and whose tip is on a `<remote>/*` branch. Their local branch is always kept, whatever the branch flags. A stale dirty one reports `skipped: stale but dirty` even with `--force`. A clean one with local-only commits reports `skipped: stale with unpushed commits (use --force)`; `--force` removes it and keeps the branch. A detached one with local-only commits reports `skipped: stale detached HEAD with unpushed commits` and is never removed. Stale LOCKED and UNKNOWN worktrees are only listed.

## How to get to it (user POV)

- `prune-worktrees <root> --remove`
- `prune-worktrees <root> --remove --force`
- `prune-worktrees <root> --remove --keep-branches`
- `prune-worktrees <root> --remove --delete-branches` (combinable with `--force`)
- `prune-worktrees <root> --remove --remove-stale` (combinable with `--stale DAYS` and `--force`)

## Driving it with verify.sh

Preconditions:

- A fresh, unmutated fixture. This recipe mutates it, so cleanup after.

- **Remove without force.** Run `$V run $RUN remove -- --remove`. Exit `0`. REASONs:
  - `feat-merged`, `feat-squashed`, `feat-pr-merged`: `...; removed; branch deleted`
  - `feat-gone`: `...; removed`
  - `(<sha7>)` at `wt/detached-pushed`: `...; removed` (detached, so no branch to delete)
  - `feat-missing`: `...; pruned`
  - `feat-dirty-merged`: `...; skipped: dirty (use --force)`
  
  Stderr shows `3 repos, 14 linked worktrees, 7 dead: 6 removed, 3 branches deleted, 1 skipped (dirty, use --force)`, with no `dry run` suffix. In `state.diff`, the worktree entries and `wt/` dirs for gone, merged, squashed, missing, pr-merged, and detached-pushed disappear. `wt/dirty-merged` stays. The `feat-merged`, `feat-squashed`, and `feat-pr-merged` branch lines disappear; `feat-gone`, `feat-missing`, and `feat-dirty-merged` are still listed.
- **Force with branch deletion.** Run `$V run $RUN remove-force -- --remove --force --delete-branches`. You get one row: `feat-dirty-merged`, `...; removed; branch deleted`. In `state.diff`, the `wt/dirty-merged` worktree, its dir, and the `feat-dirty-merged` branch line disappear. Stderr shows `3 repos, 8 linked worktrees, 1 dead: 1 removed, 1 branches deleted`.
- **Keep branches.** On a new run-id, run `$V run $RUN keep -- --remove --keep-branches`. The rows match step 1, but no REASON has `branch deleted` (`feat-merged`, `feat-squashed`, and `feat-pr-merged` end in `; removed`). Stderr shows `7 dead: 6 removed, 0 branches deleted, 1 skipped (dirty, use --force)`. In `state.diff`, the same six worktrees and five `wt/` dirs disappear, and every `feat-*` branch line is still listed.
- **Delete every branch.** On a new run-id, run `$V run $RUN delete-all -- --remove --delete-branches`. `feat-gone` is `...; removed; branch deleted` and `feat-missing` is `...; pruned; branch deleted`. Stderr shows `7 dead: 6 removed, 5 branches deleted, 1 skipped (dirty, use --force)`. In `state.diff`, the `feat-gone` and `feat-missing` branch lines disappear along with the three merged ones.
- **Live worktrees intact.** In `remove-force/state-after.txt`, the worktrees for active, detached, empty, local, locked, noremote, and pr-ahead are still listed, and their dirs exist under `wt/`.

- **Stale removal.** On a new run-id, run `$V run $RUN dry-rs -- --no-fetch --remove-stale`. `feat-local` is listed with `...; stale: last commit 100 days ago, not on remote` and stderr ends with `6 dead + 1 stale: 5 to remove, 3 branches to delete, 1 skipped (dirty, use --force), 1 stale skipped (dirty or unpushed) — dry run, pass --remove to delete`; `state.diff` is empty. The fixture has no pushed stale worktree, so add two with `eval "$($V env $RUN)"`: in `$ROOT/app`, `git worktree add -b feat-stale-pushed $ROOT/wt/stale-pushed origin/main`, commit a file with `GIT_COMMITTER_DATE` 60 days back, `git push -u origin feat-stale-pushed`; repeat as `stale-pushed-dirty` and drop an untracked file in it. Then run `$V run $RUN remove-stale -- --no-fetch --remove --remove-stale`: `feat-stale-pushed` ends `; removed` (its worktree goes but the branch line stays in `state.diff`), `feat-stale-pushed-dirty` ends `; skipped: stale but dirty`, `feat-local` ends `; skipped: stale with unpushed commits (use --force)`, and stderr reads `6 dead + 3 stale: 6 removed, 3 branches deleted, 1 skipped (dirty, use --force), 2 stale skipped (dirty or unpushed)`. Then `$V run $RUN remove-stale-force -- --no-fetch --remove --remove-stale --force`: `feat-local` ends `; removed` with its branch kept, and `feat-stale-pushed-dirty` is still skipped.

## Gotchas

- Stale age is the last commit's committer date. That is why `--force` never removes a dirty stale worktree: its uncommitted edits may be recent.

- Branch deletion uses `git branch -D` (SQUASHED branches are not ancestors of the default branch, so `-d` would refuse). With `--delete-branches` this **deletes unmerged commits** on GONE and MISSING branches without warning. Check the report before combining it with `--remove`.
- Branches whose worktree was removed in an earlier run are not revisited. The tool only acts on branches that still have a worktree, so `feat-gone` and `feat-missing` stay as local branches after step 1 even when step 2 passes `--delete-branches`.
- `--force`, `--keep-branches`, and `--delete-branches` change nothing on disk without `--remove`: the rows are identical to a plain dry run and `state.diff` is empty. They do change the dry-run summary, which previews the real run. For example `--no-fetch --force --delete-branches` says `6 dead: 6 to remove, 5 branches to delete` where the plain dry run says `5 to remove, 3 branches to delete, 1 skipped (dirty, use --force)`.
- `--keep-branches` and `--delete-branches` together are rejected by argparse: exit `2`, `not allowed with argument`.
- A failed `git worktree remove` or `git branch -D` shows as `remove failed: ...` or `branch delete failed: ...` in REASON, and adds `N failed` to the summary. The fixture has no state that triggers this, so it is not driven here.
- MISSING removal runs a repo-wide `git worktree prune`, which also prunes other stale entries in that repo.
