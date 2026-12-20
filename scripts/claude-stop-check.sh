#!/usr/bin/env bash
set -u

[ "${CLAUDE_CODE_REMOTE:-}" = "true" ] || exit 0
command -v bats >/dev/null 2>&1 || exit 0

repo_root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel)}"
tries_file="${TMPDIR:-/tmp}/claude-stop-check.tries"
max_tries=3

tries=$(cat "$tries_file" 2>/dev/null || echo 0)
if [ "$tries" -ge "$max_tries" ]; then
  rm -f "$tries_file"
  echo "bats still failing after $max_tries attempts; stopping so a human can look." >&2
  exit 0
fi

if "$repo_root/scripts/test.sh" >&2; then
  rm -f "$tries_file"
  exit 0
fi

echo $((tries + 1)) > "$tries_file"
echo "bats tests failed (attempt $((tries + 1)) of $max_tries). Fix them before finishing." >&2
echo "stop-check: tests failing"
exit 2
