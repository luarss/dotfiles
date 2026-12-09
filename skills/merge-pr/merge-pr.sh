#!/usr/bin/env bash
set -euo pipefail

die() { echo "ABORT: $*" >&2; exit 1; }
note() { echo "note=$*"; }

describe_target() {
  if [ -n "$1" ]; then
    echo "$1"
  else
    echo "current-branch"
  fi
}

validate_target() {
  local target="$1"
  if [[ "$target" == -* ]]; then
    die "invalid PR '$target'"
  fi
  if [[ "$target" == "#"* ]] && ! [[ "$target" =~ ^#[0-9]+$ ]]; then
    die "invalid PR '$target'"
  fi
}

parse_targets() {
  local joined="$*" target seen=" "
  local tokens=()
  targets=()
  if [ -z "${joined//[[:space:]]/}" ]; then
    targets=("")
    return
  fi
  joined="${joined//,/ }"
  joined="${joined//$'\n'/ }"
  read -r -a tokens <<<"$joined"
  [ "${#tokens[@]}" -gt 0 ] || die "no PR in arguments '$*'"
  for target in "${tokens[@]}"; do
    validate_target "$target"
    target="${target#\#}"
    [[ "$seen" != *" $target "* ]] || die "PR $target given more than once"
    seen="$seen$target "
    targets+=("$target")
  done
}

enter_main_worktree() {
  local main_worktree
  main_worktree=$(git worktree list --porcelain | awk 'NR == 1 {print substr($0, 10)}')
  cd "$main_worktree"
}

report_milestone() {
  local kind="$1" count="$2"
  if [ "$count" -gt 0 ] && [ $((count % 100)) -eq 0 ]; then
    echo "milestone=$kind:$count"
  fi
}

ignored_checks='^coderabbit$'

checks_state() {
  local buckets status=0
  buckets=$(gh pr checks "$number" --json name,bucket \
    -q ".[] | select(.name | ascii_downcase | test(\"$ignored_checks\") | not) | .bucket" 2>&1) || status=$?
  if [[ "$buckets" == *"no checks reported"* ]]; then
    checks=pass
  elif [ "$status" -ne 0 ]; then
    checks=fail
  elif grep -Eqx 'fail|cancel' <<<"$buckets"; then
    checks=fail
  elif grep -qx 'pending' <<<"$buckets"; then
    checks=pending
  else
    checks=pass
  fi
}

fetch_pr() {
  local target="$1"
  pr_json=$(gh pr view ${target:+"$target"} --json number,title,url,state,mergeable,headRefName,headRefOid,baseRefName) \
    || die "no pull request found for $(describe_target "$target")"
  {
    IFS= read -r -d '' number
    IFS= read -r -d '' title
    IFS= read -r -d '' url
    IFS= read -r -d '' state
    IFS= read -r -d '' mergeable
    IFS= read -r -d '' branch
    IFS= read -r -d '' head_oid
    IFS= read -r -d '' base
  } < <(
    jq -j '(.number, .title, .url, .state, .mergeable, .headRefName, .headRefOid, .baseRefName) | tostring + "\u0000"' <<<"$pr_json"
  )
}

wait_for_mergeable() {
  local retries="${MERGE_PR_UNKNOWN_RETRIES:-20}"
  local delay="${MERGE_PR_UNKNOWN_DELAY:-15}"
  local attempt=0
  while [ "$mergeable" = UNKNOWN ] && [ "$attempt" -lt "$retries" ]; do
    attempt=$((attempt + 1))
    echo "waiting: PR #$number mergeable=UNKNOWN, retry $attempt/$retries in ${delay}s" >&2
    if [ "$delay" != 0 ]; then sleep "$delay"; fi
    fetch_pr "$number"
  done
  [ "$state" = OPEN ] || die "PR #$number is $state"
  [ "$mergeable" = MERGEABLE ] || die "PR #$number mergeable=$mergeable"
}

wait_for_checks() {
  local retries="${MERGE_PR_CHECKS_RETRIES:-40}"
  local delay="${MERGE_PR_CHECKS_DELAY:-30}"
  local attempt=0
  checks_state
  while [ "$checks" = pending ] && [ "$attempt" -lt "$retries" ]; do
    attempt=$((attempt + 1))
    echo "waiting: PR #$number checks pending, retry $attempt/$retries in ${delay}s" >&2
    if [ "$delay" != 0 ]; then sleep "$delay"; fi
    checks_state
  done
  [ "$checks" = pass ] || die "PR #$number checks $checks (gh pr checks $number)"
}

locate_worktrees() {
  {
    IFS= read -r main_dir
    IFS= read -r main_branch
    IFS= read -r worktree
  } < <(
    git worktree list --porcelain | awk -v ref="branch refs/heads/$branch" '
      /^worktree /{
        path = substr($0, 10)
        stanza++
        if (stanza == 1) main = path
      }
      stanza == 1 && /^branch refs\/heads\//{
        main_branch = substr($0, 19)
      }
      $0 == ref && wt == "" {wt = path}
      END {print main; print main_branch; print wt}'
  )
}

verify_local_branch() {
  if [ -n "$worktree" ]; then
    [ -z "$(git -C "$worktree" status --porcelain)" ] || die "PR #$number: uncommitted changes in $worktree"
  fi
  local_oid=""
  if local_oid=$(git -C "$main_dir" rev-parse -q --verify "refs/heads/$branch"); then
    [ "$local_oid" = "$head_oid" ] || die "PR #$number: local $branch ($local_oid) differs from PR head ($head_oid)"
  fi
}

squash_merge() {
  gh pr merge "$number" --squash --match-head-commit "$head_oid" >/dev/null || die "PR #$number: gh pr merge failed"
  sha=$(gh pr view "$number" --json mergeCommit | jq -r .mergeCommit.oid)
}

report_merge() {
  echo "pr=$number"
  echo "url=$url"
  echo "title=$title"
  echo "branch=$branch"
  echo "sha=$sha"
}

delete_remote_branch() {
  if git -C "$main_dir" ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
    git -C "$main_dir" push -q origin --delete "$branch" || note "remote branch delete failed"
  fi
}

delete_local_branch() {
  local branch_in_worktree=0
  if [ "$worktree" = "$main_dir" ]; then
    branch_in_worktree=1
    note "$branch is checked out in $main_dir; switch it to $base by hand"
  elif [ -n "$worktree" ]; then
    if git -C "$main_dir" worktree remove "$worktree" 2>/dev/null; then
      echo "worktree_removed=$worktree"
    else
      branch_in_worktree=1
      note "worktree $worktree not removed (untracked files?); ask before --force"
    fi
  fi
  if [ "$branch_in_worktree" -eq 0 ] && [ -n "$local_oid" ]; then
    git -C "$main_dir" branch -q -D "$branch"
  fi
  git -C "$main_dir" worktree prune
}

pull_base() {
  if [ "$main_branch" = "$base" ]; then
    git -C "$main_dir" pull -q --ff-only || note "$main_dir pull --ff-only failed"
  else
    note "$main_dir not on $base; not pulled"
  fi
}

report_milestones() {
  local commit_count
  report_milestone pr "$number"
  if commit_count=$(git -C "$main_dir" rev-list --count "$sha" 2>/dev/null); then
    report_milestone commit "$commit_count"
  fi
}

report_wiki() {
  local wiki_dir="${main_dir%/*}/wiki"
  if [ -f "$main_dir/AGENTS.md" ] && [[ "$(<"$main_dir/AGENTS.md")" == *'../wiki'* ]]; then
    echo "wiki=$wiki_dir"
  fi
}

require_default_base() {
  local default_branch
  default_branch=$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name) \
    || die "PR #$number: could not read the default branch"
  if [ "$base" != "$default_branch" ] && [ "${MERGE_PR_ALLOW_BASE:-}" != "$base" ]; then
    die "PR #$number targets $base, not the default branch $default_branch (MERGE_PR_ALLOW_BASE=$base to override)"
  fi
}

merge_pr() {
  fetch_pr "$1"
  require_default_base
  wait_for_mergeable
  wait_for_checks
  locate_worktrees
  verify_local_branch
  squash_merge
  report_merge
  delete_remote_branch
  delete_local_branch
  pull_base
  report_milestones
  report_wiki
}

run_merge_pr() {
  set +e
  (
    set -e
    merge_pr "$1"
  )
  merge_status=$?
  set -e
}

report_unmerged() {
  local merged="$1" aborted="$2" not_attempted="$3"
  if [ -n "$merged" ]; then
    echo "merged=$merged"
  fi
  echo "aborted=$aborted"
  if [ -n "$not_attempted" ]; then
    echo "not_attempted=$not_attempted"
  fi
}

main() {
  local target merged="" aborted="" not_attempted=""
  parse_targets "$@"
  if [ -n "${targets[0]}" ]; then
    enter_main_worktree
  fi
  for target in "${targets[@]}"; do
    if [ -n "$aborted" ]; then
      not_attempted="${not_attempted:+$not_attempted }$target"
      continue
    fi
    run_merge_pr "$target"
    if [ "$merge_status" -eq 0 ]; then
      merged="${merged:+$merged }$target"
    else
      aborted=$(describe_target "$target")
    fi
  done
  if [ -n "$aborted" ]; then
    report_unmerged "$merged" "$aborted" "$not_attempted"
    exit 1
  fi
}

main "$@"
