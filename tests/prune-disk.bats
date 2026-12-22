#!/usr/bin/env bats

load stub

setup() {
  local base; base="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  SCRIPT="$base/bin/prune-disk"

  ROOT="$(mktemp -d)"
  export HOME="$ROOT/home"
  export CALLS="$ROOT/calls.log"
  export PRUNE_DISK_WORK_DIRS="$HOME/work"
  mkdir -p "$HOME/work" "$ROOT/bin"
  touch "$CALLS"

  for tool in colima uv pnpm npm yarn go brew; do
    printf 'echo "%s $*" >> "$CALLS"\n' "$tool" | write_stub "$ROOT/bin/$tool"
  done
  stub_docker colima
  echo 'exit 1' | write_stub "$ROOT/bin/pgrep"
  export PATH="$ROOT/bin:$PATH"
}

teardown() { rm -rf "$ROOT"; }

stub_docker() {
  printf 'echo "docker $*" >> "$CALLS"\n[[ "$*" == "context show" ]] && echo %s || true\n' "$1" \
    | write_stub "$ROOT/bin/docker"
}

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

@test "prints measured sizes for existing directories only" {
  mkdir -p "$HOME/.npm" "$HOME/Downloads"
  head -c 2000000 /dev/zero > "$HOME/.npm/blob"
  run bash "$SCRIPT" --sizes caches report
  [ "$status" -eq 0 ]
  [[ "$output" =~ [0-9.]+M\ +$HOME/.npm ]]
  [[ "$output" == *"$HOME/Downloads"* ]]
  [[ "$output" != *"$HOME/.cache/uv"* ]]
}

@test "without --sizes lists directories without measuring them" {
  mkdir -p "$HOME/.npm"
  run bash "$SCRIPT" caches
  [ "$status" -eq 0 ]
  [[ "$output" == *"$HOME/.npm"* ]]
  [[ "$output" != *"Measuring sizes"* ]]
  [[ ! "$output" =~ [0-9.]+[KMG]\ +$HOME/.npm ]]
}

@test "skips fstrim when docker is not using colima" {
  stub_docker default
  run bash "$SCRIPT" --run -y docker
  [ "$status" -eq 0 ]
  ! grep -q "fstrim" "$CALLS"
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

@test "skips uv cache prune while another uv process runs" {
  echo 'exit 0' | write_stub "$ROOT/bin/pgrep"
  run bash "$SCRIPT" --run -y caches
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipping uv cache prune"* ]]
  ! grep -q "uv cache prune" "$CALLS"
  grep -q "pnpm store prune" "$CALLS"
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
  echo 'exit 1' | write_stub "$ROOT/bin/docker"
  run bash "$SCRIPT" --run -y docker
  [ "$status" -eq 0 ]
  [[ "$output" == *"docker not running, skipping"* ]]
}

@test "survives its own file being rewritten while it runs" {
  cp "$SCRIPT" "$ROOT/prune-disk"
  : > "$ROOT/out"
  {
    until grep -q 'y/N' "$ROOT/out"; do :; done
    { sed -n 1,2p "$SCRIPT"; echo "# shifted offsets padding padding padding padding"; sed -n '3,$p' "$SCRIPT"; } > "$ROOT/new"
    cat "$ROOT/new" > "$ROOT/prune-disk"
    echo n
  } | bash "$ROOT/prune-disk" --run caches > "$ROOT/out" 2>&1
  [[ "$(cat "$ROOT/out")" != *"syntax error"* ]]
}

@test "rejects unknown arguments" {
  run bash "$SCRIPT" bogus
  [ "$status" -eq 2 ]
}
