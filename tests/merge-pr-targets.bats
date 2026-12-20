#!/usr/bin/env bats

load merge-pr-fixture

@test "merges the current branch's PR when given no argument" {
  cd "$WORKTREE"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$(head -n 1 "$STUB_CALLS")" == "pr view --json "* ]]
  [[ "$output" == *"pr=7"* ]]
  [[ "$output" == *"worktree_removed=$WORKTREE"* ]]
  [[ "$output" != *"merged="* ]]
  [[ "$output" != *"aborted="* ]]
}

@test "passes a single number, branch or URL through to gh" {
  local target
  for target in 7 feat https://x/pull/7; do
    reset_fixture
    run bash "$SCRIPT" "$target"
    [ "$status" -eq 0 ]
    [[ "$(head -n 1 "$STUB_CALLS")" == "pr view $target --json "* ]]
    [[ "$output" == *"pr=7"* ]]
    [[ "$output" != *"aborted="* ]]
  done
}

@test "merges several PRs in the order given" {
  run bash "$SCRIPT" 314, 315
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_MERGED")" = "314"$'\n'"315" ]
  [[ "$output" == *"pr=314"*"branch=feat"*"sha="*"wiki=$ROOT/wiki"*"pr=315"*"branch=feat2"*"sha=$(git -C "$REMOTE" rev-parse main)"*"wiki=$ROOT/wiki"* ]]
  [[ "$output" != *"aborted="* ]]
  ! git -C "$REMOTE" rev-parse -q --verify refs/heads/feat
  ! git -C "$REMOTE" rev-parse -q --verify refs/heads/feat2
  ! git -C "$MAIN" rev-parse -q --verify refs/heads/feat2
  [ "$(git -C "$MAIN" rev-parse HEAD)" = "$(git -C "$REMOTE" rev-parse main)" ]
}

@test "parses comma, space and # separated PRs the same way" {
  local arguments
  for arguments in "314,315" "#314 315" "314 , #315" "314,,315,"; do
    reset_fixture
    run bash "$SCRIPT" $arguments
    [ "$status" -eq 0 ]
    [ "$(cat "$STUB_MERGED")" = "314"$'\n'"315" ]
  done
  reset_fixture
  run bash "$SCRIPT" "314, 315"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_MERGED")" = "314"$'\n'"315" ]
}

@test "merges several PRs when run from a worktree that the first merge removes" {
  cd "$WORKTREE"
  run bash "$SCRIPT" 314 315
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_MERGED")" = "314"$'\n'"315" ]
  [ ! -d "$WORKTREE" ]
}

@test "an abort on the first PR leaves the later ones unattempted" {
  export STUB_MERGEABLE_314=CONFLICTING
  run bash "$SCRIPT" 314, 315, 316
  [ "$status" -eq 1 ]
  [[ "$output" == *"ABORT: PR #314 mergeable=CONFLICTING"* ]]
  [[ "$output" == *"aborted=314"* ]]
  [[ "$output" == *"not_attempted=315 316"* ]]
  [[ "$output" != *"merged="* ]]
  [[ "$output" != *"pr="* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "an abort on the second PR still reports the first as merged" {
  export STUB_MERGEABLE_315=CONFLICTING
  run bash "$SCRIPT" 314, 315
  [ "$status" -eq 1 ]
  [[ "$output" == *"pr=314"*"sha=$(git -C "$REMOTE" rev-parse main)"*"ABORT: PR #315 mergeable=CONFLICTING"* ]]
  [[ "$output" == *"merged=314"* ]]
  [[ "$output" == *"aborted=315"* ]]
  [[ "$output" != *"not_attempted="* ]]
  [[ "$output" != *"pr=315"* ]]
  [ "$(cat "$STUB_MERGED")" = "314" ]
}

@test "aborts naming the target when gh finds no PR" {
  run bash "$SCRIPT" missing
  [ "$status" -eq 1 ]
  [[ "$output" == *"ABORT: no pull request found for missing"* ]]
  [[ "$output" == *"aborted=missing"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts naming the PR when the merge itself fails" {
  export STUB_MERGE_FAILS=315
  run bash "$SCRIPT" 314 315
  [ "$status" -eq 1 ]
  [[ "$output" == *"ABORT: PR #315: gh pr merge failed"* ]]
  [[ "$output" == *"merged=314"* ]]
  [[ "$output" == *"aborted=315"* ]]
}

@test "aborts on malformed arguments before touching any PR" {
  local arguments
  for arguments in "#abc" "314 #" "--admin" "," "314 315 314"; do
    run bash "$SCRIPT" $arguments
    [ "$status" -eq 1 ]
    [[ "$output" == "ABORT: "* ]]
    [ ! -e "$STUB_CALLS" ]
  done
}
