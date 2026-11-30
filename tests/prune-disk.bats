#!/usr/bin/env bats

setup() {
  local base; base="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$base/bin/prune-disk"

  ROOT="$(mktemp -d)"
  export HOME="$ROOT/home"
  export CALLS="$ROOT/calls.log"
  export PRUNE_DISK_WORK_DIRS="$HOME/work"
  mkdir -p "$HOME/work" "$ROOT/bin"
  touch "$CALLS"

  for tool in docker colima uv pnpm npm yarn go brew; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$CALLS"\n' "$tool" > "$ROOT/bin/$tool"
    chmod +x "$ROOT/bin/$tool"
  done
  export PATH="$ROOT/bin:$PATH"
}

teardown() { rm -rf "$ROOT"; }

make_node_modules() {
  local project="$HOME/work/$1"
  mkdir -p "$project/node_modules/pkg"
  echo x > "$project/node_modules/pkg/index.js"
  perl -e '$t = time - $ARGV[0] * 86400; utime $t, $t, $ARGV[1]' "$2" "$project/node_modules"
}

@test "dry run does not execute any cleanup command" {
  run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"would run: docker builder prune -af"* ]]
  [[ "$output" == *"would run: uv cache prune"* ]]
  ! grep -qE "prune|clean" "$CALLS"
}

@test "--run -y executes docker and cache cleanup" {
  run bash "$SCRIPT" --run -y docker caches
  [ "$status" -eq 0 ]
  grep -q "docker builder prune -af" "$CALLS"
  grep -q "docker image prune -af" "$CALLS"
  grep -q "docker volume prune -af" "$CALLS"
  grep -q "colima ssh -- sudo fstrim -av" "$CALLS"
  grep -q "uv cache prune" "$CALLS"
  grep -q "pnpm store prune" "$CALLS"
  grep -q "brew cleanup -s" "$CALLS"
}

@test "--run asks before each step and skips on no" {
  run bash "$SCRIPT" --run docker caches <<< $'n\nn\n'
  [ "$status" -eq 0 ]
  ! grep -qE "prune|clean" "$CALLS"
}

@test "declining volume prune keeps volumes but still prunes images" {
  run bash "$SCRIPT" --run docker <<< $'y\nn\n'
  [ "$status" -eq 0 ]
  grep -q "docker image prune -af" "$CALLS"
  ! grep -q "docker volume prune" "$CALLS"
}

@test "removes only node_modules older than the stale threshold" {
  make_node_modules old-project 60
  make_node_modules fresh-project 1
  run bash "$SCRIPT" --run -y node-modules
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/work/old-project/node_modules" ]
  [ -d "$HOME/work/fresh-project/node_modules" ]
}

@test "skips docker when it is not running" {
  printf '#!/usr/bin/env bash\nexit 1\n' > "$ROOT/bin/docker"
  run bash "$SCRIPT" --run -y docker
  [ "$status" -eq 0 ]
  [[ "$output" == *"docker not running, skipping"* ]]
}

@test "rejects unknown arguments" {
  run bash "$SCRIPT" bogus
  [ "$status" -eq 2 ]
}
