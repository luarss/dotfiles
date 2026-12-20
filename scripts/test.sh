#!/usr/bin/env bash
set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
job_count="${TEST_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"

if [ $# -gt 0 ]; then
  test_files=("$@")
else
  test_files=("$repo_root"/tests/*.bats)
fi

results_dir="$(mktemp -d)"
trap 'rm -rf "$results_dir"' EXIT

run_one_file() {
  local test_file="$1" results_dir="$2"
  local name
  name="$(basename "$test_file" .bats)"
  bats "$test_file" > "$results_dir/$name.out" 2>&1
  echo $? > "$results_dir/$name.status"
}
export -f run_one_file

printf '%s\0' "${test_files[@]}" \
  | xargs -0 -P "$job_count" -I{} bash -c 'run_one_file "$1" "$2"' _ {} "$results_dir"

failed_files=()
test_count=0
for test_file in "${test_files[@]}"; do
  name="$(basename "$test_file" .bats)"
  echo "# $name"
  cat "$results_dir/$name.out"
  test_count=$((test_count + $(grep -cE '^(ok|not ok) ' "$results_dir/$name.out")))
  [ "$(cat "$results_dir/$name.status" 2>/dev/null)" = 0 ] || failed_files+=("$name")
done

echo
if [ ${#failed_files[@]} -gt 0 ]; then
  echo "FAIL: ${#failed_files[@]} of ${#test_files[@]} files failed: ${failed_files[*]}"
  exit 1
fi
echo "PASS: $test_count tests in ${#test_files[@]} files"
