---
name: merge-pr
description: Squash-merge one or more PRs, delete their branches and worktrees, fast-forward main, record each merge in the wiki.
argument-hint: "[PR numbers, or one branch or URL]"
disable-model-invocation: true
---

1. Run `~/.claude/skills/merge-pr/merge-pr.sh $ARGUMENTS` from the repo with Bash `run_in_background: true` (it can wait over 20 minutes per PR on checks, past the 600 s foreground limit) and act on the completion notification; never start a second run meanwhile. Several PRs (`314, 315`) merge in the order given. Each merged PR prints its own block from `pr=` to the next `pr=`; `note=` lines are things it skipped. On `ABORT:` it stops and prints `merged=`, `aborted=` and `not_attempted=`: do steps 2-3 for every `pr=` block, report the abort and the PRs not attempted, and do not retry them.
2. Per merged PR whose block has `wiki=<dir>`: `git -C <dir> pull --ff-only`; `grep -rn "#<pr>" <dir>/wiki/`. If found, amend in place to note `merged \`<short-sha>\``; else append to `wiki/log.md` as `## [YYYY-MM-DD] <action> | <title> (<repo> [#<pr>](<url>))` with facts from the PR only. Commit `log: <repo> #<pr> merged (<short-sha>)` and push. If a hook refuses the push, leave the commit unpushed, do not work around it, and give the user the `git -C <dir> push` command to run.
3. If a block has `milestone=<pr|commit>:<n>` (every 100th PR number or commit on base, 1000ths included), write one original haiku (5-7-5, concrete imagery from this PR's title and change, no clichés; grander for a 1000th) celebrating it. Put it in the wiki entry from step 2 as a blockquote under the line, if one was written.
4. Reply in one line per PR: sha, worktree removed, wiki commit, notes; or the abort; or not attempted. If the session cwd was a removed worktree, say `cd` to main. Then, for a milestone, name it (e.g. `🎉 PR #500`) and give the haiku on its own three lines.
