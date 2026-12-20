load stub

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
  write_stub "$TEMPLATE/bin/gh" <<'STUB'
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
    if [ "$checks" -le "$STUB_PENDING_CHECKS" ]; then
      echo pending
    elif [ "$STUB_CHECKS_STATUS" -ne 0 ]; then
      echo fail
    else
      echo pass
    fi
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
      echo "{\"number\":$number,\"title\":\"$branch\",\"url\":\"https://x/pull/$number\",\"state\":\"OPEN\",\"mergeable\":\"$mergeable\",\"headRefName\":\"$branch\",\"headRefOid\":\"$head_oid\",\"baseRefName\":\"main\"}"
    fi
    ;;
esac
STUB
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
  export STUB_DEFAULT_BRANCH=main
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
  export MERGE_PR_CHECKS_DELAY=0

  export PATH="$TEMPLATE/bin:$PATH"
  cd "$MAIN"
}

teardown() { rm -rf "$ROOT"; }

reset_fixture() {
  teardown
  setup
}
