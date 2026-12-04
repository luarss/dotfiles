# Report output

The table and the progress bar adapt to where they are written. Rows are colored by outcome when stdout is a terminal, and a progress bar is drawn on stderr when stderr is a terminal. Neither changes what the tool decides or does. Under `$V run` both are off, because the helper captures stdout and stderr to files.

## Sub-features

- `output-color-always` wraps every line in ANSI codes with `--color always`: bold header, green for a dead worktree that will be (or was) removed, yellow for a dirty dead one skipped without `--force`, dim for live rows.
- `output-color-auto` colors by default only when stdout is a terminal and `NO_COLOR` is unset.
- `output-color-never` prints plain rows on a terminal with `--color never`.
- `output-progress` draws `<label> [####----] done/total` on stderr, redrawn in place and erased before the table. The labels are `Scanning repos` (`Fetching repos` without `--no-fetch`), `Classifying worktrees`, and `Removing worktrees` with `--remove`.
- `output-no-progress` hides the bar with `--no-progress`.

## How to get to it (user POV)

- `prune-worktrees <root>` in a terminal (colors and progress bar)
- `prune-worktrees <root> --color always | less -R`
- `prune-worktrees <root> --color never`, or `NO_COLOR=1 prune-worktrees <root>`
- `prune-worktrees <root> --no-progress`

## Driving it with verify.sh

Preconditions:

- Fresh fixture. `$V doctor $RUN` is clean.
- The terminal steps need `script` (macOS syntax below) and a direct call, so run `eval "$($V env $RUN)"` first and `mkdir -p "$EVIDENCE/manual"`.

- **Forced color.** Run `$V run $RUN color -- --no-fetch --all --color always`. In `stdout.txt` (`cat -v`), the header line starts with `^[[1m`, `feat-merged`, `feat-missing`, `feat-pr-merged`, and `feat-squashed` start with `^[[32m`, `feat-dirty-merged` starts with `^[[33m`, and every ACTIVE, NO_COMMITS, LOCKED, and UNKNOWN row starts with `^[[2m`. Every line ends with `^[[0m`. `stderr.txt` has no escape codes.
- **Force turns yellow green.** Run `$V run $RUN color-force -- --no-fetch --color always --force`. `feat-dirty-merged` now starts with `^[[32m`.
- **No color when captured.** Any other `run` in this map has no `^[[` in `stdout.txt`.
- **Terminal.** Run `script -q "$EVIDENCE/manual/tty.typescript" "$PRUNE_WORKTREES_BIN" "$ROOT" --no-fetch --all`. The typescript has `Scanning repos [------------------------------] 0/3` through `3/3`, then `Classifying worktrees [...] 0/13` through `13/13`, each redraw prefixed with `^M^[[K`, and then the table with the same color codes as the forced-color step.
- **Terminal, plain.** Run the same under `script` with `--color never --no-progress`, and again with `NO_COLOR=1` in the environment and `--no-progress`. Neither typescript has `^[[` codes or a `Scanning repos` line.

## Gotchas

- Use the default `--color auto` for anything a script parses. `--color always` puts escape codes at the start of the STATUS column.
- Red marks a row whose removal or branch deletion failed. The fixture has no state that triggers a failure, so red is not driven here.
- `script` prepends `^D^H^H` to the typescript on macOS. Ignore it.
