#!/usr/bin/env bats

load merge-pr-fixture

@test "merges, deletes branches and worktree, fast-forwards main" {
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sha=$(git -C "$REMOTE" rev-parse main)"* ]]
  [[ "$output" == *"wiki=$ROOT/wiki"* ]]
  [ ! -d "$WORKTREE" ]
  ! git -C "$MAIN" rev-parse -q --verify refs/heads/feat
  ! git -C "$REMOTE" rev-parse -q --verify refs/heads/feat
  [ "$(git -C "$MAIN" rev-parse HEAD)" = "$(git -C "$REMOTE" rev-parse main)" ]
}

@test "aborts before merging when the worktree is dirty" {
  echo dirty > "$WORKTREE/file"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uncommitted changes"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts before merging when local branch has unpushed commits" {
  git -C "$WORKTREE" commit -q --allow-empty -m unpushed
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"differs from PR head"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts when the PR does not target the default branch" {
  export STUB_DEFAULT_BRANCH=develop
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"targets main, not the default branch develop"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "merges a non-default base when MERGE_PR_ALLOW_BASE names it" {
  export STUB_DEFAULT_BRANCH=develop
  export MERGE_PR_ALLOW_BASE=main
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_MERGED")" = 7 ]
}

@test "aborts when checks fail" {
  export STUB_CHECKS_STATUS=1
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks fail"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "retries while checks are pending, then merges" {
  export STUB_PENDING_CHECKS=2
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks pending, retry 2/40"* ]]
  [[ "$output" != *"checks pending, retry 3/40"* ]]
  [ -e "$STUB_MERGED" ]
}

@test "aborts when checks stay pending past the retry limit" {
  export STUB_PENDING_CHECKS=100
  export MERGE_PR_CHECKS_RETRIES=2
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks pending"* ]]
  [ "$(cat "$STUB_CHECKS")" -eq 3 ]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts when checks fail after being pending" {
  export STUB_PENDING_CHECKS=1
  export STUB_CHECKS_STATUS=1
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checks fail"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts when the PR is not mergeable" {
  export STUB_MERGEABLE=CONFLICTING
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"mergeable=CONFLICTING"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "retries while mergeable is UNKNOWN, then merges" {
  export STUB_UNKNOWN_VIEWS=3
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"retry 3/20"* ]]
  [[ "$output" != *"retry 4/20"* ]]
  [ -e "$STUB_MERGED" ]
}

@test "aborts when mergeable stays UNKNOWN past the retry limit" {
  export STUB_UNKNOWN_VIEWS=100
  export MERGE_PR_UNKNOWN_RETRIES=2
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"mergeable=UNKNOWN"* ]]
  [ "$(cat "$STUB_VIEWS")" -eq 3 ]
  [ ! -e "$STUB_MERGED" ]
}

@test "aborts before merging when the worktree has untracked files" {
  echo junk > "$WORKTREE/untracked"
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uncommitted changes"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "reports no milestone for an ordinary PR" {
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"milestone="* ]]
}

@test "reports a milestone for every 100th PR number" {
  export STUB_NUMBER=1000
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"milestone=pr:1000"* ]]
}

@test "reports a milestone when the merge is the 100th commit on base" {
  {
    printf 'commit refs/heads/main\nmark :1\ncommitter test <test@example.com> 1700000001 +0000\ndata 6\nfiller\nfrom refs/heads/main^0\n'
    local i
    for ((i = 2; i <= 98; i++)); do
      printf 'commit refs/heads/main\nmark :%d\ncommitter test <test@example.com> %d +0000\ndata 6\nfiller\nfrom :%d\n' "$i" "$((1700000000 + i))" "$((i - 1))"
    done
  } | git -C "$MAIN" fast-import --quiet
  local new_feat
  new_feat="$(git -C "$MAIN" commit-tree feat^{tree} -p main -m feat)"
  git -C "$MAIN" update-ref refs/heads/feat "$new_feat"
  git -C "$MAIN" push -qf origin main feat
  export STUB_HEAD_OID="$new_feat"
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"milestone=commit:100"* ]]
}
