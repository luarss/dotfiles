#!/usr/bin/env bats

setup_file() {
  local base; base="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export SCRIPT="$base/skills/merge-pr/merge-pr.sh"

  export TEMPLATE; TEMPLATE="$(mktemp -d)"
  export GIT_CONFIG_GLOBAL="$TEMPLATE/gitconfig"
  cat > "$GIT_CONFIG_GLOBAL" <<'EOF'
[user]
	email = test@example.com
	name = test
[init]
	defaultBranch = main
[gc]
	auto = 0
[maintenance]
	auto = false
EOF

  local remote="$TEMPLATE/remote.git"
  local main="$TEMPLATE/repo"
  local wt="$TEMPLATE/repo-feat"
  git init -q --bare "$remote"
  git clone -q "$remote" "$main" 2>/dev/null
  git -C "$main" remote set-url origin ../remote.git
  echo "see ../wiki" > "$main/AGENTS.md"
  git -C "$main" add -A && git -C "$main" commit -qm init && git -C "$main" push -q origin main
  git -C "$main" worktree add -q -b feat "$wt"
  echo change > "$wt/file"
  git -C "$wt" add -A && git -C "$wt" commit -qm feat && git -C "$wt" push -q origin feat

  git -C "$main" checkout -q -b feat2
  echo second > "$main/file2"
  git -C "$main" add -A && git -C "$main" commit -qm feat2 && git -C "$main" push -q origin feat2
  git -C "$main" checkout -q main

  export TEMPLATE_HEAD_OID; TEMPLATE_HEAD_OID="$(git -C "$wt" rev-parse HEAD)"
  export TEMPLATE_SECOND_HEAD_OID; TEMPLATE_SECOND_HEAD_OID="$(git -C "$main" rev-parse feat2)"

  mkdir -p "$TEMPLATE/bin"
  cat > "$TEMPLATE/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_CALLS"
number="$STUB_NUMBER"
[[ "${3:-}" =~ ^[0-9]+$ ]] && number="$3"
branch=feat
head_oid="$STUB_HEAD_OID"
if [ "$number" = "$STUB_SECOND_NUMBER" ]; then
  branch=feat2
  head_oid="$STUB_SECOND_HEAD_OID"
fi
case "$1 $2" in
  "pr checks")
    checks=0
    [ -f "$STUB_CHECKS" ] && read -r checks < "$STUB_CHECKS"
    checks=$((checks + 1))
    echo "$checks" > "$STUB_CHECKS"
    bucket=pass
    [ "$STUB_CHECKS_STATUS" -ne 0 ] && bucket=fail
    [ "$checks" -le "$STUB_PENDING_CHECKS" ] && bucket=pending
    query="${*: -1}"
    printf '[{"name":"test","bucket":"%s"},{"name":"CodeRabbit","bucket":"%s"}]' "$bucket" "$STUB_CODERABBIT_BUCKET" \
      | jq -r "$query"
    ;;
  "repo view")
    echo "$STUB_DEFAULT_BRANCH"
    ;;
  "pr merge")
    [ "$number" = "$STUB_MERGE_FAILS" ] && exit 1
    echo "$number" >> "$STUB_MERGED"
    new_sha="$(git -C "$STUB_REMOTE" commit-tree "$branch^{tree}" -p main -m "$branch (#$number)")"
    git -C "$STUB_REMOTE" update-ref refs/heads/main "$new_sha"
    ;;
  "pr view")
    if [[ "$*" == *mergeCommit* ]]; then
      echo "{\"mergeCommit\":{\"oid\":\"$(git -C "$STUB_REMOTE" rev-parse main)\"}}"
    else
      if [ "${3:-}" = "$STUB_MISSING_TARGET" ]; then
        echo "no pull requests found for branch \"$3\"" >&2
        exit 1
      fi
      mergeable_override="STUB_MERGEABLE_$number"
      mergeable="${!mergeable_override:-$STUB_MERGEABLE}"
      views=0
      [ -f "$STUB_VIEWS" ] && read -r views < "$STUB_VIEWS"
      views=$((views + 1))
      echo "$views" > "$STUB_VIEWS"
      [ "$views" -le "$STUB_UNKNOWN_VIEWS" ] && mergeable=UNKNOWN
      echo "{\"number\":$number,\"title\":\"$branch\",\"url\":\"https://x/pull/$number\",\"state\":\"OPEN\",\"mergeable\":\"$mergeable\",\"headRefName\":\"$branch\",\"headRefOid\":\"$head_oid\",\"baseRefName\":\"$STUB_BASE\"}"
    fi
    ;;
esac
STUB
  chmod +x "$TEMPLATE/bin/gh"
}

teardown_file() { rm -rf "$TEMPLATE"; }

setup() {
  ROOT="$(cd "$(mktemp -d)" && pwd -P)"
  REMOTE="$ROOT/remote.git"
  MAIN="$ROOT/repo"
  WORKTREE="$ROOT/repo-feat"
  cp -R "$TEMPLATE/remote.git" "$TEMPLATE/repo" "$TEMPLATE/repo-feat" "$ROOT/"
  printf 'gitdir: %s/.git/worktrees/repo-feat\n' "$MAIN" > "$WORKTREE/.git"
  printf '%s/.git\n' "$WORKTREE" > "$MAIN/.git/worktrees/repo-feat/gitdir"

  export STUB_REMOTE="$REMOTE"
  export STUB_HEAD_OID="$TEMPLATE_HEAD_OID"
  export STUB_MERGED="$ROOT/merged"
  export STUB_CHECKS_STATUS=0
  export STUB_MERGEABLE=MERGEABLE
  export STUB_NUMBER=7
  export STUB_SECOND_NUMBER=315
  export STUB_SECOND_HEAD_OID="$TEMPLATE_SECOND_HEAD_OID"
  export STUB_MISSING_TARGET=missing
  export STUB_MERGE_FAILS=none
  export STUB_CALLS="$ROOT/calls"
  export STUB_VIEWS="$ROOT/views"
  export STUB_UNKNOWN_VIEWS=0
  export MERGE_PR_UNKNOWN_DELAY=0
  export STUB_CHECKS="$ROOT/checks"
  export STUB_PENDING_CHECKS=0
  export STUB_CODERABBIT_BUCKET=pass
  export STUB_DEFAULT_BRANCH=main
  export STUB_BASE=main
  export MERGE_PR_CHECKS_DELAY=0

  export PATH="$TEMPLATE/bin:$PATH"
  cd "$MAIN"
}

teardown() { rm -rf "$ROOT"; }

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

@test "ignores a failing or pending CodeRabbit check" {
  export STUB_CODERABBIT_BUCKET=fail
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -e "$STUB_MERGED" ]
}

@test "aborts when the PR does not target the default branch" {
  export STUB_BASE=release
  run bash "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"targets release, not the default branch main"* ]]
  [ ! -e "$STUB_MERGED" ]
}

@test "merges into a non-default base when MERGE_PR_ALLOW_BASE names it" {
  export STUB_BASE=release
  export MERGE_PR_ALLOW_BASE=release
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [ -e "$STUB_MERGED" ]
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

reset_fixture() {
  teardown
  setup
}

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
