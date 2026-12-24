#!/usr/bin/env bats

setup() {
  local base; base="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$base/bin/migrate-repo"

  ROOT="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$ROOT/home"
  WORK="$HOME/work"
  PROFILE="$HOME/.claude"
  STORES="$PROFILE/projects"
  mkdir -p "$WORK" "$STORES" "$PROFILE/sessions"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
}

teardown() { rm -rf "$ROOT"; }

encode() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }

make_repo() {
  git init -q -b main "$WORK/$1"
  git -C "$WORK/$1" commit -q --allow-empty -m init
}

make_store() {
  local store; store="$STORES/$(encode "$1")"
  mkdir -p "$store/memory"
  printf '{"type":"user","cwd":"%s","sessionId":"%s"}\n' "$1" "$2" > "$store/$2.jsonl"
  printf '%s\n' "${3:-note}" > "$store/memory/MEMORY.md"
}

make_fixture() {
  make_repo etp-foo
  git -C "$WORK/etp-foo" worktree add -q "$WORK/etp-foo-feature" -b feature
  git -C "$WORK/etp-foo" worktree add -q "$WORK/etp-foo/.claude/worktrees/agent-1" -b agent-1
  make_repo etp-foo-other

  make_store "$WORK/etp-foo" main-session "See ~/work/etp-foo and ~/work/etp-foo-feature and ~/work/etp-foo-gone."
  make_store "$WORK/etp-foo-feature" feature-session
  make_store "$WORK/etp-foo/.claude/worktrees/agent-1" agent-session
  make_store "$WORK/etp-foo/terraform" subfolder-session
  make_store "$WORK/etp-foo-gone" gone-session
  make_store "$WORK/etp-foo-other" other-session

  cat > "$PROFILE/.claude.json" <<EOF
{
  "projects": {
    "$WORK/etp-foo": {"allowedTools": ["Bash(ls:*)"], "hasTrustDialogAccepted": true},
    "$WORK/etp-foo-feature": {"allowedTools": []},
    "$WORK/etp-foo-other": {"allowedTools": []}
  },
  "githubRepoPaths": {"org/foo": ["$WORK/etp-foo", "$WORK/etp-foo-feature"]}
}
EOF
  chmod 600 "$PROFILE/.claude.json"
  {
    printf '{"display":"one","project":"%s"}\n' "$WORK/etp-foo"
    printf '{"display":"two","project":"%s"}\n' "$WORK/etp-foo-other"
  } > "$PROFILE/history.jsonl"

  mkdir -p "$WORK/wiki"
  printf 'Run it in %s. Not %s.\n' "$WORK/etp-foo" "$WORK/etp-foo-other" > "$WORK/wiki/page.md"
}

@test "dry run changes nothing" {
  make_fixture
  local before; before="$(cd "$HOME" && find . -not -path './work/*/.git/*' | sort)"
  run "$SCRIPT" --dry-run etp-foo foo
  [ "$status" -eq 0 ]
  [[ "$output" == *"DRY RUN"* ]]
  [[ "$output" == *"No changes made"* ]]
  [ "$before" = "$(cd "$HOME" && find . -not -path './work/*/.git/*' | sort)" ]
  grep -q "etp-foo\. Not" "$WORK/wiki/page.md"
}

@test "apply moves the repo and keeps every worktree connected" {
  make_fixture
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  [ ! -e "$WORK/etp-foo" ]
  [ ! -e "$WORK/etp-foo-feature" ]
  git -C "$WORK/foo" status >/dev/null
  git -C "$WORK/foo-feature" status >/dev/null
  git -C "$WORK/foo/.claude/worktrees/agent-1" status >/dev/null
  run git -C "$WORK/foo" worktree list --porcelain
  [[ "$output" != *"prunable"* ]]
  [[ "$output" == *"$WORK/foo-feature"* ]]
  [ -d "$WORK/etp-foo-other" ]
}

@test "apply moves session stores and memory for the repo, worktrees and subfolders only" {
  make_fixture
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  [ -f "$STORES/$(encode "$WORK/foo")/main-session.jsonl" ]
  [ -f "$STORES/$(encode "$WORK/foo")/memory/MEMORY.md" ]
  [ -f "$STORES/$(encode "$WORK/foo-feature")/feature-session.jsonl" ]
  [ -f "$STORES/$(encode "$WORK/foo/.claude/worktrees/agent-1")/agent-session.jsonl" ]
  [ -f "$STORES/$(encode "$WORK/foo/terraform")/subfolder-session.jsonl" ]
  [ ! -e "$STORES/$(encode "$WORK/etp-foo")" ]
  [ -f "$STORES/$(encode "$WORK/etp-foo-gone")/gone-session.jsonl" ]
  [ -f "$STORES/$(encode "$WORK/etp-foo-other")/other-session.jsonl" ]
}

@test "apply rewrites config keys, repo paths and prompt history" {
  make_fixture
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  run jq -r '.projects | keys | join(" ")' "$PROFILE/.claude.json"
  [ "$output" = "$WORK/etp-foo-other $WORK/foo $WORK/foo-feature" ]
  run jq -r '.projects["'"$WORK"'/foo"].allowedTools[0]' "$PROFILE/.claude.json"
  [ "$output" = "Bash(ls:*)" ]
  run jq -r '.githubRepoPaths["org/foo"] | join(" ")' "$PROFILE/.claude.json"
  [ "$output" = "$WORK/foo $WORK/foo-feature" ]
  [ "$(stat -f %Lp "$PROFILE/.claude.json" 2>/dev/null || stat -c %a "$PROFILE/.claude.json")" = "600" ]
  run jq -r '.project' "$PROFILE/history.jsonl"
  [ "$output" = "$WORK/foo"$'\n'"$WORK/etp-foo-other" ]
  ls "$HOME/.cache/migrate-repo"/*/.claude/.claude.json
}

@test "apply rewrites text references with a name boundary" {
  make_fixture
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  run cat "$WORK/wiki/page.md"
  [ "$output" = "Run it in $WORK/foo. Not $WORK/etp-foo-other." ]
  run cat "$STORES/$(encode "$WORK/foo")/memory/MEMORY.md"
  [ "$output" = "See ~/work/foo and ~/work/foo-feature and ~/work/etp-foo-gone." ]
}

@test "a second run completes a half-done move and removes identical duplicates" {
  make_fixture
  mv "$WORK/etp-foo" "$WORK/foo"
  git -C "$WORK/foo" worktree repair "$WORK/foo/.claude/worktrees/agent-1" >/dev/null 2>&1
  local old_store new_store
  old_store="$STORES/$(encode "$WORK/etp-foo")"
  new_store="$STORES/$(encode "$WORK/foo")"
  mkdir -p "$new_store"
  cp "$old_store/main-session.jsonl" "$new_store/"
  echo '{"cwd":"x"}' > "$new_store/newer-session.jsonl"

  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  [[ "$output" == *"duplicates removed 1"* ]]
  [ ! -e "$old_store" ]
  [ -f "$new_store/main-session.jsonl" ]
  [ -f "$new_store/newer-session.jsonl" ]
  [ -f "$new_store/memory/MEMORY.md" ]
  [ -d "$WORK/foo-feature" ]
}

@test "a session that continued in the new store keeps the longer transcript" {
  make_fixture
  local old_store new_store
  old_store="$STORES/$(encode "$WORK/etp-foo")"
  new_store="$STORES/$(encode "$WORK/foo")"
  mkdir -p "$new_store"
  cp "$old_store/main-session.jsonl" "$new_store/"
  echo '{"cwd":"later"}' >> "$new_store/main-session.jsonl"
  cp "$old_store/main-session.jsonl" "$new_store/behind-session.jsonl"
  cp "$old_store/main-session.jsonl" "$old_store/behind-session.jsonl"
  echo '{"cwd":"later"}' >> "$old_store/behind-session.jsonl"

  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  [ ! -e "$old_store" ]
  grep -q later "$new_store/main-session.jsonl"
  grep -q later "$new_store/behind-session.jsonl"
}

@test "a session that differs in both stores stays in the old store and the run fails" {
  make_fixture
  local old_store new_store
  old_store="$STORES/$(encode "$WORK/etp-foo")"
  new_store="$STORES/$(encode "$WORK/foo")"
  mkdir -p "$new_store"
  echo '{"cwd":"different"}' > "$new_store/main-session.jsonl"

  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 1 ]
  [[ "$output" == *"conflict"* ]]
  [ -f "$old_store/main-session.jsonl" ]
  grep -q different "$new_store/main-session.jsonl"
}

@test "apply stops before any change when a Claude session is live" {
  make_fixture
  printf '{"pid":%s,"cwd":"%s"}\n' "$$" "$WORK/etp-foo" > "$PROFILE/sessions/1.json"
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 1 ]
  [[ "$output" == *"close the BLOCKED Claude sessions"* ]]
  [ -d "$WORK/etp-foo" ]
}

@test "refuses when both folders exist" {
  make_repo etp-foo
  make_repo foo
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 1 ]
  [[ "$output" == *"both"* ]]
}

@test "a live session in a profile with no changes does not stop the run" {
  make_fixture
  mkdir -p "$HOME/.claude-other/projects" "$HOME/.claude-other/sessions"
  printf '{"pid":%s,"cwd":"%s"}\n' "$$" "$WORK/wiki" > "$HOME/.claude-other/sessions/1.json"
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 0 ]
  [[ "$output" == *"LIVE"*".claude-other"* ]]
  [ -d "$WORK/foo" ]
}

@test "a live session inside the repo stops the run from any profile" {
  make_fixture
  mkdir -p "$HOME/.claude-other/projects" "$HOME/.claude-other/sessions"
  printf '{"pid":%s,"cwd":"%s"}\n' "$$" "$WORK/etp-foo/src" > "$HOME/.claude-other/sessions/1.json"
  run "$SCRIPT" --apply etp-foo foo
  [ "$status" -eq 1 ]
  [ -d "$WORK/etp-foo" ]
}
