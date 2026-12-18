#!/bin/bash -eu
# Bootstrap script — symlinks dotfiles into $HOME and generates secret-bearing configs

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load tokens from .env if present (override path via DOTFILES_ENV, e.g. for tests)
ENV_FILE="${DOTFILES_ENV:-$DOTFILES/.env}"
if [ -f "$ENV_FILE" ]; then
  set -a
  . "$ENV_FILE"
  set +a
fi

symlink() {
  local src="$DOTFILES/$1"
  local dst="$HOME/$1"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    echo "SKIP  $dst (exists and is not a symlink)"
    return
  fi
  ln -sf "$src" "$dst"
  echo "LINK  $dst -> $src"
}

# On macOS: plain ~/.zshrc symlink, so edits to the repo file are live
# immediately (no bwrap, so no symlink-resolution risk).
#
# On Linux (e.g. the bwrap sandbox for remote/orchestrated sessions): a REAL
# ~/.zshrc containing a `source "$DOTFILES/.zshrc"` line, NOT a symlink.
# bwrap follows symlinks when precomputing its tmpfs bind-mount points, so a
# symlink whose target isn't already in that list fails with ENOENT — the
# same failure mode the old ZDOTDIR-based ~/.zshenv (see git history) was
# built to avoid. A real file with a source line sidesteps it: bwrap only
# needs to resolve the two concrete paths involved (~/.zshrc itself and
# $DOTFILES/.zshrc), not walk a symlink to a directory that may not be
# mounted yet.
setup_zsh_config() {
  if [ "$(uname)" = "Linux" ]; then
    local dst="$HOME/.zshrc"
    local marker="source \"$DOTFILES/.zshrc\""
    if [ -e "$dst" ] && [ ! -L "$dst" ] && ! grep -qF "$marker" "$dst" 2>/dev/null; then
      echo "SKIP  $dst (exists and is not a symlink)"
      return
    fi
    [ -L "$dst" ] && rm -f "$dst"
    printf '%s\n' "$marker" > "$dst"
    echo "GEN   $dst ($marker)"
  else
    symlink .zshrc
  fi
}


# Generate every profile's settings.json from settings.base.json + providers.json.
# Each provider entry supplies dir/aliases/token/baseUrl/models + freeform overrides;
# gen-settings.jq layers them onto the shared base. Adding a provider = one manifest entry.
# Optional $1 restricts generation to a single provider name (used on Linux, which
# only gets the default profile — no zsh wrapper exists there to reach the others).
generate_profiles() {
  local only="${1:-}"
  local manifest="$DOTFILES/providers.json"
  local base perms
  base="$(<"$DOTFILES/settings.base.json")"
  perms="{}"
  [ -f "$DOTFILES/file-permissions.json" ] && perms="$(<"$DOTFILES/file-permissions.json")"
  local user_tmp=""
  [ "$(uname -s)" = "Darwin" ] && user_tmp="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || true)"
  user_tmp="${user_tmp%/}"
  local name dir token_var token pentry
  while IFS=$'\x1f' read -r name dir token_var pentry; do
    token=""
    [ -n "$token_var" ] && token="${!token_var:-}"

    mkdir -p "$HOME/$dir"
    # CLAUDE.md is gone — `instructionFiles: "claude-md-or-agents-md"` loads
    # AGENTS.md directly when CLAUDE.md is absent.
    symlink "$dir/AGENTS.md"
    ln -sf "$DOTFILES/status-line.sh" "$DOTFILES/models.json" "$HOME/$dir/"
    echo "LINK  $HOME/$dir/status-line.sh -> $DOTFILES/status-line.sh"
    echo "LINK  $HOME/$dir/models.json -> $DOTFILES/models.json"
    jq -n --argjson base "$base" --argjson perms "$perms" --argjson p "$pentry" --arg token "$token" \
      --arg user_tmp "$user_tmp" -f "$DOTFILES/gen-settings.jq" > "$HOME/$dir/settings.json"
    echo "GEN   $HOME/$dir/settings.json ($name)"
  done < <(jq -r --arg only "$only" '
    . as $all | to_entries[]
    | if $only != "" then select(.key == $only) else . end
    | .key as $k | .value as $c
    | (if $c.extends then ($all[$c.extends] * ($c | del(.extends, .aliases, .dir))) + {dir: $c.dir, aliases: $c.aliases} else $c end) as $p
    | "\($k)\u001f\($p.dir)\u001f\($p.token // "")\u001f\($p | tojson)"
  ' "$manifest")
}

resolve_provider() {
  jq -c --arg n "$1" '.[$n] as $c
    | if $c.extends then (.[$c.extends] * ($c | del(.extends, .aliases, .dir))) + {dir: $c.dir, aliases: $c.aliases}
      else $c end' "$DOTFILES/providers.json"
}

link_shared_entries() {
  local dir entry
  while IFS=$'\x1f' read -r dir entry; do
    [ -n "$entry" ] || continue
    local src="$HOME/.claude/$entry" dst="$HOME/$dir/$entry"
    [ -e "$src" ] || { echo "SKIP  $dst (no $src)"; continue; }
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "SKIP  $dst (exists and is not a symlink)"
      continue
    fi
    ln -sfn "$src" "$dst"
    echo "LINK  $dst -> $src"
  done < <(jq -r 'to_entries[] | select(.value.share) | .value as $v | $v.share[] | "\($v.dir)\u001f\(.)"' "$DOTFILES/providers.json")
}

link_shared_entries_for() {
  local dir="$1" pentry="$2" entry
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    local src="$HOME/.claude/$entry" dst="$HOME/$dir/$entry"
    [ -e "$src" ] || { echo "SKIP  $dst (no $src)"; continue; }
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "SKIP  $dst (exists and is not a symlink)"
      continue
    fi
    ln -sfn "$src" "$dst"
    echo "LINK  $dst -> $src"
  done < <(jq -r '.share // [] | .[]' <<<"$pentry")
}

# Generate the zsh wrapper fragment (sourced by .zshrc) from the same manifest:
# a `cl <provider>` dispatcher plus the short aliases (claude / s-claude / d-claude / …).
generate_zsh_profiles() {
  local manifest="$DOTFILES/providers.json"
  local out="$HOME/.claude-profiles.zsh"
  {
    echo "# AUTO-GENERATED by install.sh from providers.json — do not edit by hand."
    # No leading underscore: Claude Code's shell snapshot filters out `_*` functions,
    # which would break the `claude` wrapper inside its Bash tool.
    echo 'claude_with_profile() {'
    echo '  if ! command -v claude &>/dev/null; then'
    echo '    echo "cl: claude not on PATH (is it installed? brew bundle may help)" >&2'
    echo '    return 1'
    echo '  fi'
    echo '  export CLAUDE_CONFIG_DIR="$1"; command claude "${@:2}"'
    echo '}'
    echo
    echo 'cl() {'
    echo '  local _p="${1:-default}"'
    jq -r '
      "  if [[ \"$_p\" == -l || \"$_p\" == --list ]]; then print -l \(keys | join(" ")); return 0; fi",
      "  local _dir",
      "  case \"$_p\" in",
      (to_entries[] | "    \(.key)) _dir=\"\(.value.dir)\" ;;"),
      "    *) print \"cl: unknown provider \u0027$_p\u0027 (try: cl --list)\" >&2; return 1 ;;",
      "  esac",
      "  claude_with_profile \"$HOME/$_dir\" \"${@:2}\"",
      "}",
      "",
      (to_entries[] | .value as $v | $v.aliases[] | "\(.)() { claude_with_profile \"$HOME/\($v.dir)\" \"$@\"; }")
    ' "$manifest"
  } > "$out"
  echo "GEN   $out"
}

install_skills() {
  local skills_src="$DOTFILES/skills"
  local skills_dst="$HOME/.claude/skills"
  mkdir -p "$skills_dst"
  for skill_dir in "$skills_src"/*/; do
    local name dst
    name="${skill_dir%/}"
    name="${name##*/}"
    dst="$skills_dst/$name"
    # Leave a real (manually installed) dir alone; repair stale/dangling symlinks.
    # -n so an existing symlink-to-dir is replaced, not followed into.
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "SKIP  $dst (exists and is not a symlink)"
      continue
    fi
    ln -sfn "$skill_dir" "$dst"
    echo "LINK  $dst -> $skill_dir"
  done
}

install_plugin_lock() {
  mkdir -p "$HOME/.claude/plugins"
  # Copy and expand ~ → $HOME so installPath values are valid absolute paths on
  # this machine. A symlink would let Claude Code write machine-specific paths
  # back into the committed file; a copy keeps the repo file as a pinned snapshot.
  sed "s|~|$HOME|g" "$DOTFILES/installed_plugins.json" \
    > "$HOME/.claude/plugins/installed_plugins.json"
  echo "COPY  $HOME/.claude/plugins/installed_plugins.json (paths expanded for $HOME)"
}

# Weekday-9am launchd agent that runs scripts/daily-session-log.sh — logs each
# Claude Code session under ~/work into the latest weekly note and opens a PR.
# Work-machine only (like the skill-scan guard), and only when a ~/work/notes git
# checkout exists; the script itself self-guards on the agy binary and the repo.
install_session_log_agent() {
  if ! is_work_machine; then
    echo "SKIP  daily-session-log agent (non-work machine)"
    return 0
  fi
  if [ ! -d "$HOME/work/notes/.git" ]; then
    echo "SKIP  daily-session-log agent (~/work/notes not a git checkout)"
    return 0
  fi
  local label="com.$(id -un).daily-session-log"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local script="$DOTFILES/scripts/daily-session-log.sh"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  # Five StartCalendarInterval entries (Weekday 1..5 = Mon..Fri) at 09:00.
  local weekdays=""
  local d
  for d in 1 2 3 4 5; do
    weekdays+="    <dict><key>Weekday</key><integer>$d</integer><key>Hour</key><integer>9</integer><key>Minute</key><integer>0</integer></dict>
"
  done

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$weekdays  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/daily-session-log.log</string>
  <key>StandardErrorPath</key><string>$logdir/daily-session-log.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  # Reload so schedule/env changes take effect (ignore unload error on first install).
  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (weekdays 09:00)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

# Wednesday-2pm launchd agent that cuts the weekly note over: runs the vault's
# own tools/new-week.sh --next 2, which ensures this cycle's note exists and
# creates next Wednesday's (note + deck + Index.md row, all idempotent).
# daily-session-log.sh targets the latest ISO-week note, so creating next
# week's file IS the cutover. --next 2 also self-heals a missed Wednesday: a
# late (post-wake) run still covers the upcoming Wednesday and the one after.
install_weekly_cutover_agent() {
  if ! is_work_machine; then
    echo "SKIP  weekly-cutover agent (non-work machine)"
    return 0
  fi
  local script="$HOME/work/notes/NUS-Enterprise/tools/new-week.sh"
  if [ ! -f "$script" ]; then
    echo "SKIP  weekly-cutover agent (no $script)"
    return 0
  fi
  local label="com.$(id -un).weekly-cutover"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
    <string>--next</string>
    <string>2</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
    <dict><key>Weekday</key><integer>3</integer><key>Hour</key><integer>14</integer><key>Minute</key><integer>0</integer></dict>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/weekly-cutover.log</string>
  <key>StandardErrorPath</key><string>$logdir/weekly-cutover.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (Wednesdays 14:00)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

# Quarterly launchd agent (1st of Jan/Apr/Jul/Oct, 09:12) that resurfaces the
# "refresh the AI landscape diagram" action in the vault TODO backlog, so the
# etp-vendor-architecture-2026.html landscape gets a quarterly review. Runs
# scripts/quarterly-landscape-reminder.sh — deterministic, offline, no connectors;
# the script self-guards on TODO.md and is idempotent per quarter.
install_quarterly_landscape_agent() {
  if ! is_work_machine; then
    echo "SKIP  quarterly-landscape agent (non-work machine)"
    return 0
  fi
  if [ ! -f "$HOME/work/notes/NUS-Enterprise/TODO.md" ]; then
    echo "SKIP  quarterly-landscape agent (no vault TODO.md)"
    return 0
  fi
  local label="com.$(id -un).quarterly-landscape"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local script="$DOTFILES/scripts/quarterly-landscape-reminder.sh"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  # One StartCalendarInterval entry per quarter start (Month 1/4/7/10, Day 1) at 09:12.
  local quarters=""
  local m
  for m in 1 4 7 10; do
    quarters+="    <dict><key>Month</key><integer>$m</integer><key>Day</key><integer>1</integer><key>Hour</key><integer>9</integer><key>Minute</key><integer>12</integer></dict>
"
  done

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$quarters  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/quarterly-landscape.log</string>
  <key>StandardErrorPath</key><string>$logdir/quarterly-landscape.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (quarter starts 09:12)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

# Weekday-8am launchd agent that sweeps checked-off ("- [x]") items out of
# the vault's reading-queue.md — checking an item is the reject signal, this
# is the cron that acts on it. Runs scripts/reading-queue-cleanup.sh —
# deterministic, offline, no connectors; the script self-guards on the queue
# file and is idempotent (no-op when nothing is checked).
install_reading_queue_cleanup_agent() {
  if ! is_work_machine; then
    echo "SKIP  reading-queue-cleanup agent (non-work machine)"
    return 0
  fi
  if [ ! -f "$HOME/work/notes/reading-queue.md" ]; then
    echo "SKIP  reading-queue-cleanup agent (no vault reading-queue.md)"
    return 0
  fi
  local label="com.$(id -un).reading-queue-cleanup"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local script="$DOTFILES/scripts/reading-queue-cleanup.sh"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  # Five StartCalendarInterval entries (Weekday 1..5 = Mon..Fri) at 08:00.
  local weekdays=""
  local d
  for d in 1 2 3 4 5; do
    weekdays+="    <dict><key>Weekday</key><integer>$d</integer><key>Hour</key><integer>8</integer><key>Minute</key><integer>0</integer></dict>
"
  done

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$weekdays  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/reading-queue-cleanup.log</string>
  <key>StandardErrorPath</key><string>$logdir/reading-queue-cleanup.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (weekdays 08:00)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

# Weekday-morning launchd agent that sweeps Claude Code session transcripts into
# a dated tarball inside the Google-Drive-mirrored archive dir. This is the batch
# reconciliation layer; the SessionEnd hook (.claude/hooks/archive-session.sh)
# is the real-time capture layer. Runs scripts/archive-session-logs.sh —
# deterministic, offline, append-only, idempotent.
#
# The archive dir is a REAL directory the user registers as a Google Drive
# "mirror" folder (Drive for Desktop does not sync symlinks, so it is created,
# not symlinked). install.sh creates it here; registering it in Drive settings
# is a one-time manual step. Writing to a mirror folder needs no Full Disk
# Access — mirror mode keeps files in a normal local path outside the TCC-
# protected ~/Library/CloudStorage mount.
install_session_archive_agent() {
  if ! is_work_machine; then
    echo "SKIP  session-archive agent (non-work machine)"
    return 0
  fi
  local archive_dir="${CLAUDE_ARCHIVE_DIR:-$HOME/work/archives/claude-sessions}"
  # Create the mirror dir so both the sweep and the SessionEnd hook have a
  # target. Registering it as a Drive mirror folder is a manual one-time step.
  mkdir -p "$archive_dir"
  echo "MKDIR $archive_dir (register as a Google Drive mirror folder)"

  local label="com.$(id -un).session-archive"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local script="$DOTFILES/scripts/archive-session-logs.sh"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  # Five StartCalendarInterval entries (Weekday 1..5 = Mon..Fri) at 09:05 —
  # just after the session-log agent (09:00) so both run each weekday morning.
  local weekdays=""
  local d
  for d in 1 2 3 4 5; do
    weekdays+="    <dict><key>Weekday</key><integer>$d</integer><key>Hour</key><integer>9</integer><key>Minute</key><integer>5</integer></dict>
"
  done

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$weekdays  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/session-archive.log</string>
  <key>StandardErrorPath</key><string>$logdir/session-archive.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (weekdays 09:05)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

install_notes_archive_agent() {
  if ! is_work_machine; then
    echo "SKIP  notes-archive agent (non-work machine)"
    return 0
  fi
  local archive_dir="${NOTES_ARCHIVE_DIR:-$HOME/work/archives/notes}"
  mkdir -p "$archive_dir"
  echo "MKDIR $archive_dir (register as a Google Drive mirror folder)"

  local label="com.$(id -un).notes-archive"
  local plist="$HOME/Library/LaunchAgents/$label.plist"
  local script="$DOTFILES/scripts/archive-notes.sh"
  local logdir="$HOME/.claude/logs"
  mkdir -p "$HOME/Library/LaunchAgents" "$logdir"

  local weekdays=""
  local d
  for d in 1 2 3 4 5; do
    weekdays+="    <dict><key>Weekday</key><integer>$d</integer><key>Hour</key><integer>9</integer><key>Minute</key><integer>10</integer></dict>
"
  done

  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$script</string>
  </array>
  <key>StartCalendarInterval</key>
  <array>
$weekdays  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$logdir/notes-archive.log</string>
  <key>StandardErrorPath</key><string>$logdir/notes-archive.log</string>
</dict>
</plist>
PLIST
  echo "GEN   $plist"

  launchctl unload "$plist" 2>/dev/null || true
  if launchctl load -w "$plist" 2>/dev/null; then
    echo "LOAD  $label (weekdays 09:10)"
  else
    echo "WARN  could not launchctl load $label — load it manually"
  fi
}

install_prodwatch_identity() {
  local identity_file="$HOME/.config/prodwatch/identity"
  if ! is_office_machine; then
    rm -f "$identity_file"
    return 0
  fi
  mkdir -p "$(dirname "$identity_file")"
  printf '%s\n' \
    "PRODWATCH_WORK_AUTHOR=$OFFICE_GITHUB_USER" \
    "PRODWATCH_PROJ_AUTHOR=$OFFICE_GITHUB_USER" \
    "PRODWATCH_GITHUB_USER=$OFFICE_GITHUB_USER" > "$identity_file"
  echo "GEN   $identity_file (tracking $OFFICE_GITHUB_USER)"
}

grok_is_installed() {
  [ -d "$HOME/.grok" ] || command -v grok >/dev/null 2>&1
}

install_grok_guard() {
  if ! is_office_machine && ! grok_is_installed; then
    echo "SKIP  grok identity guard (non-office machine without Grok)"
    return 0
  fi
  local hooks_dst="$HOME/.grok/hooks"
  mkdir -p "$hooks_dst"
  install -m 0755 "$DOTFILES/grok/hooks/identity-guard.sh" "$hooks_dst/identity-guard.sh"
  jq --arg users "$OFFICE_USERS" \
    '.hooks.PreToolUse[0].hooks[0].command = "GROK_GUARD_OFFICE_USERS='"'"'\($users)'"'"' " + .hooks.PreToolUse[0].hooks[0].command' \
    "$DOTFILES/grok/hooks/identity-guard.json" > "$hooks_dst/identity-guard.json"
  echo "COPY  $hooks_dst/identity-guard.sh, identity-guard.json"
}

install_hooks() {
  local hooks_src="$DOTFILES/.claude/hooks"
  local hooks_dst="$HOME/.claude/hooks"
  [ -d "$hooks_src" ] || return 0
  mkdir -p "$hooks_dst"
  local hooks=() hook
  for hook in "$hooks_src"/*.sh; do
    [ -e "$hook" ] || continue
    hooks+=("$hook")
  done
  [ "${#hooks[@]}" -eq 0 ] && return 0
  ln -sf "${hooks[@]}" "$hooks_dst/"
  for hook in "${hooks[@]}"; do
    echo "LINK  $hooks_dst/${hook##*/} -> $hook"
  done
}

install_rules() {
  local rules_src="$DOTFILES/rules"
  local rules_dst="$HOME/.claude/rules"
  [ -d "$rules_src" ] || return 0
  mkdir -p "$rules_dst"
  local rule dst
  for rule in "$rules_src"/*.md; do
    [ -e "$rule" ] || continue
    dst="$rules_dst/${rule##*/}"
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
      echo "SKIP  $dst (exists and is not a symlink)"
      continue
    fi
    ln -sf "$rule" "$dst"
    echo "LINK  $dst -> $rule"
  done
}

install_commands() {
  local commands_src="$DOTFILES/commands"
  [ -d "$commands_src" ] || return 0
  local cmds=() cmd
  for cmd in "$commands_src"/*.md; do
    [ -e "$cmd" ] || continue
    cmds+=("$cmd")
  done
  local profile
  for profile in "${_claude_profiles[@]}"; do
    local commands_dst="$HOME/$profile/commands"
    mkdir -p "$commands_dst"
    [ "${#cmds[@]}" -eq 0 ] && continue
    ln -sf "${cmds[@]}" "$commands_dst/"
    for cmd in "${cmds[@]}"; do
      echo "LINK  $commands_dst/${cmd##*/} -> $cmd"
    done
  done
}

install_ghostty_config() {
  local ghostty_dst="$HOME/.config/ghostty"
  mkdir -p "$ghostty_dst"
  ln -sf "$DOTFILES/ghostty/config" "$ghostty_dst/config"
  echo "LINK  $ghostty_dst/config -> $DOTFILES/ghostty/config"
}

ensure_default() {
  local domain="$1" key="$2" type="$3" value="$4" expected="$5"
  if [ "$(defaults read "$domain" "$key" 2>/dev/null)" = "$expected" ]; then
    return 1
  fi
  defaults write "$domain" "$key" "-$type" "$value"
  echo "SET   $domain $key -> $value"
}

install_finder_defaults() {
  if [ -n "${DOTFILES_SKIP_FINDER_DEFAULTS:-}" ]; then
    echo "SKIP  Finder defaults (DOTFILES_SKIP_FINDER_DEFAULTS)"
    return
  fi
  local changed=0
  ensure_default com.apple.finder FXPreferredViewStyle string Nlsv Nlsv && changed=1
  ensure_default com.apple.finder FXPreferredSearchViewStyle string Nlsv Nlsv && changed=1
  ensure_default com.apple.desktopservices DSDontWriteNetworkStores bool true 1 && changed=1
  ensure_default com.apple.desktopservices DSDontWriteUSBStores bool true 1 && changed=1
  if [ "$changed" = 1 ]; then
    killall Finder 2>/dev/null || true
    echo "RESTART Finder"
  else
    echo "OK    Finder defaults already list view"
  fi
}

SPOTLIGHT_VOLUME_CONFIG="/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist"

spotlight_indexes() {
  mdfind -onlyin "$1" -name . 2>/dev/null | grep -q .
}

add_spotlight_exclusion() {
  local dir="$1" plistbuddy=/usr/libexec/PlistBuddy
  sudo -n "$plistbuddy" -c "Print :Exclusions" "$SPOTLIGHT_VOLUME_CONFIG" >/dev/null 2>&1 \
    || sudo -n "$plistbuddy" -c "Add :Exclusions array" "$SPOTLIGHT_VOLUME_CONFIG" >/dev/null
  sudo -n "$plistbuddy" -c "Add :Exclusions: string $dir" "$SPOTLIGHT_VOLUME_CONFIG" >/dev/null
}

install_spotlight_exclusions() {
  if [ -n "${DOTFILES_SKIP_SPOTLIGHT_EXCLUSIONS:-}" ]; then
    echo "SKIP  Spotlight exclusions (DOTFILES_SKIP_SPOTLIGHT_EXCLUSIONS)"
    return
  fi
  local dir pending=()
  for dir in "$HOME/work" "$HOME/projects"; do
    [ -d "$dir" ] || continue
    if spotlight_indexes "$dir"; then
      pending+=("$dir")
    else
      echo "OK    Spotlight not indexing $dir"
    fi
  done
  [ ${#pending[@]} -eq 0 ] && return
  if [ -t 0 ]; then
    sudo -v || true
  fi
  if ! sudo -n true 2>/dev/null; then
    echo "WARN  Spotlight still indexing ${pending[*]} — add them in System Settings → Spotlight → Search Privacy, or re-run install.sh in a terminal"
    return
  fi
  for dir in "${pending[@]}"; do
    if add_spotlight_exclusion "$dir"; then
      echo "SET   Spotlight Search Privacy += $dir"
    else
      echo "WARN  Spotlight exclusion failed for $dir (terminal needs Full Disk Access)"
    fi
  done
  sudo -n killall mds 2>/dev/null || true
  echo "RESTART mds"
}

install_zsh_plugin() {
  local repo="$1"
  local name="${2:-$(basename "$repo" .git)}"
  local tag="$3"
  local expected_sha="$4"
  local zsh_custom="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"
  local plugin_dir="$zsh_custom/plugins/$name"
  [ -n "${DOTFILES_SKIP_ZSH_PLUGINS:-}" ] && { echo "SKIP  zsh plugin $repo (DOTFILES_SKIP_ZSH_PLUGINS set)"; return; }

  if [ -d "$plugin_dir/.git" ]; then
    echo "SKIP  $name (already installed)"
    return
  fi

  mkdir -p "$zsh_custom/plugins"
  git clone --depth=1 --branch "$tag" "https://github.com/$repo.git" "$plugin_dir" 2>/dev/null
  local actual
  actual=$(git -C "$plugin_dir" rev-parse HEAD)
  [ "$actual" = "$expected_sha" ] || { echo "ERR   SHA mismatch for $repo (got $actual, want $expected_sha)"; exit 1; }
  echo "INST  $name plugin ($tag)"
}

# Install pinned npm CLI tools (ccusage, …) from tools/package-lock.json.
# `npm ci` verifies each tarball against the lockfile's sha512 integrity pin,
# so this is the npm equivalent of the zsh plugin SHA pins. Binaries are
# symlinked into ~/.local/bin (already on PATH via .zshrc).
# To bump a tool: edit tools/package.json, run `npm install --package-lock-only`
# in tools/, commit both files, re-run ./install.sh.
install_node_tools() {
  local tools_dir="$DOTFILES/tools"

  [ -n "${DOTFILES_SKIP_NODE_TOOLS:-}" ] && { echo "SKIP  node tools (DOTFILES_SKIP_NODE_TOOLS set)"; return; }
  command -v npm >/dev/null || { echo "SKIP  node tools (npm not found)"; return; }

  # npm ci wipes node_modules every run; skip when already in sync with the lockfile
  if (cd "$tools_dir" && npm ls --omit=dev >/dev/null 2>&1); then
    echo "SKIP  node tools (in sync with lockfile)"
  else
    (cd "$tools_dir" && npm ci --no-audit --no-fund >/dev/null)
    echo "INST  node tools (npm ci, integrity verified)"
  fi

  mkdir -p "$HOME/.local/bin"
  local bin
  for bin in "$tools_dir/node_modules/.bin"/*; do
    [ -e "$bin" ] || continue
    ln -sf "$bin" "$HOME/.local/bin/$(basename "$bin")"
    echo "LINK  $HOME/.local/bin/$(basename "$bin") -> $bin"
  done
}

GCLOUD_PYTHON_ENV="$HOME/.local/share/gcloud-python"
GCLOUD_NUMPY_VERSION="2.5.5"

install_gcloud_python() {
  [ -n "${DOTFILES_SKIP_GCLOUD_PYTHON:-}" ] && { echo "SKIP  gcloud python (DOTFILES_SKIP_GCLOUD_PYTHON set)"; return; }
  command -v uv >/dev/null || { echo "SKIP  gcloud python (uv not found)"; return; }

  if "$GCLOUD_PYTHON_ENV/bin/python" -c "import numpy, sys; sys.exit(numpy.__version__ != '$GCLOUD_NUMPY_VERSION')" 2>/dev/null; then
    echo "SKIP  gcloud python (numpy $GCLOUD_NUMPY_VERSION present)"
    return
  fi
  uv venv -q --allow-existing --python 3.13 "$GCLOUD_PYTHON_ENV"
  uv pip install -q --python "$GCLOUD_PYTHON_ENV/bin/python" "numpy==$GCLOUD_NUMPY_VERSION"
  echo "INST  gcloud python $GCLOUD_PYTHON_ENV (numpy $GCLOUD_NUMPY_VERSION)"
}

FLI_REPO="https://github.com/luarss/fli"
FLI_COMMIT="d59d79291994aeb44861b7784e25bba333cf5aa6"

install_fli() {
  if is_work_machine || is_office_machine; then
    echo "SKIP  fli (work/office machine)"
    return
  fi
  [ -n "${DOTFILES_SKIP_FLI:-}" ] && { echo "SKIP  fli (DOTFILES_SKIP_FLI set)"; return; }
  command -v uv >/dev/null || { echo "SKIP  fli (uv not found)"; return; }

  uv tool install --force --quiet "flights @ git+$FLI_REPO@$FLI_COMMIT"
  echo "INST  fli ($FLI_COMMIT)"
}

install_bin() {
  mkdir -p "$HOME/.local/bin"
  local bins=() bin
  for bin in "$DOTFILES/bin"/*; do
    [ -x "$bin" ] || continue
    bins+=("$bin")
  done
  [ "${#bins[@]}" -eq 0 ] && return 0
  ln -sf "${bins[@]}" "$HOME/.local/bin/"
  for bin in "${bins[@]}"; do
    echo "LINK  $HOME/.local/bin/${bin##*/} -> $bin"
  done
}

# Antigravity CLI (`agy`, Google's agentic dev tool) settings: auto mode +
# terminal sandbox on, telemetry off, no extraneous AI nudges (tips
# banner/feedback surveys/notifications) — same policy as the Claude telemetry
# opt-outs elsewhere in this repo. Merged in-place with jq rather than
# symlinked, because the live file also carries state the app itself writes
# (trustedWorkspaces, gcp.project) that a straight overwrite would destroy.
# Homebrew-cask-only (see Brewfile), so Darwin-gated.
install_agy_settings() {
  local dst="$HOME/.gemini/antigravity-cli/settings.json"
  mkdir -p "${dst%/*}"
  local current="{}"
  [ -f "$dst" ] && current="$(<"$dst")"
  local perms="{}"
  [ -f "$DOTFILES/file-permissions.json" ] && perms="$(<"$DOTFILES/file-permissions.json")"
  local agy_perms
  agy_perms="$(jq -n --arg home "$HOME" --argjson perms "$perms" --arg target agy_cli -f "$DOTFILES/gen-permissions.jq")"
  jq -s '.[0] * .[1] * .[2]' <(printf '%s\n' "$current") <(printf '%s\n' "$agy_perms") "$DOTFILES/agy-settings.overrides.json" > "$dst.tmp" \
    && mv "$dst.tmp" "$dst"
  echo "SET   $dst <- agy-settings.overrides.json + file-permissions.json"
}

# Antigravity 2.0 (Desktop Electron app / IDE) settings:
# Merges compiled permissions (userSettings.globalPermissionGrants: deny/allow)
# from file-permissions.json into ~/.gemini/config/config.json, preserving
# existing user state (autoExecutionPolicy, themeMode, remoteControlHostname, etc.).
install_antigravity_desktop_settings() {
  local dst="$HOME/.gemini/config/config.json"
  mkdir -p "${dst%/*}"
  local current="{}"
  [ -f "$dst" ] && current="$(<"$dst")"
  local perms="{}"
  [ -f "$DOTFILES/file-permissions.json" ] && perms="$(<"$DOTFILES/file-permissions.json")"
  local desktop_grants
  desktop_grants="$(jq -n --arg home "$HOME" --argjson perms "$perms" --arg target antigravity_desktop -f "$DOTFILES/gen-permissions.jq")"
  jq -s '.[0] * .[1]' <(printf '%s\n' "$current") <(printf '%s\n' "$desktop_grants") > "$dst.tmp" \
    && mv "$dst.tmp" "$dst"
  echo "SET   $dst <- file-permissions.json (globalPermissionGrants)"
}

# When sourced (e.g. by tests that want a single function), stop here so only
# the function definitions above load and none of the install steps below run.
[ "${BASH_SOURCE[0]}" != "${0}" ] && return 0

# These are primarily macOS/zsh dotfiles. On Linux (e.g. the bwrap sandbox used
# by remote/orchestrated sessions) the multi-profile machinery still doesn't
# apply — there's no zsh wrapper there to reach a second or third profile — but
# ~/.zshrc (see setup_zsh_config) and the Claude Code side (default-profile
# settings.json, hooks, skills, commands) are both wanted, so that subset
# installs there too, straight into the real ~/.claude. reset-linux.sh is
# the matching undo for exactly this subset.
IS_DARWIN=0
[ "$(uname)" = "Darwin" ] && IS_DARWIN=1

# Work-machine detection — single source of truth for every work-vs-personal
# gate in this script (skill-scan guard, sonnet switch, launchd agents, and
# Brewfile package selection via `install.sh --is-work-machine`).
# Override via DOTFILES_WORK_HOSTNAME if your work hostname differs from the default.
WORK_HOSTNAME="${DOTFILES_WORK_HOSTNAME:-Shuis-MacBook-Air}"
is_work_machine() { [ "$(hostname -s)" = "$WORK_HOSTNAME" ]; }
OFFICE_USERS="${DOTFILES_OFFICE_USERS:-aisystems adminit}"
OFFICE_GITHUB_USER="NUSXGrok"
is_office_machine() {
  [ "$IS_DARWIN" = 1 ] && ! is_work_machine && [[ " $OFFICE_USERS " == *" $(id -un) "* ]]
}

real_user_home() {
  dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | awk '{print $2}'
}

if [ "${1:-}" = "--is-work-machine" ]; then
  is_work_machine
  exit $?
fi

if [ "${1:-}" = "--is-office-machine" ]; then
  is_office_machine
  exit $?
fi

setup_zsh_config
symlink .env.example

# Profiles + zsh wrappers — both driven by providers.json (single source of truth).
# Linux only ever gets the "default" profile (see comment above).
if [ "$IS_DARWIN" = 1 ]; then
  generate_profiles
  generate_zsh_profiles
  # Profile directories — used by install_commands to fan out shared commands
  _claude_profiles=()
  while IFS= read -r _dir; do _claude_profiles+=("$_dir"); done \
    < <(jq -r '.[].dir' "$DOTFILES/providers.json")
else
  generate_profiles default
  _claude_profiles=(".claude")
fi

# Install skills into ~/.claude/skills (append-only)
install_skills

# Install hooks into ~/.claude/hooks (per-file symlinks, idempotent)
install_hooks

install_rules

# Install shared slash commands into each profile's commands/ dir
install_commands

if [ "$IS_DARWIN" = 1 ]; then
  # Symlink plugin lock so installed SHAs are pinned across machines. Skipped on
  # Linux: the pinned versions/paths are macOS-cache-specific and installing
  # plugins there is a separate, heavier step than this settings/hooks parity fix.
  install_plugin_lock

  link_shared_entries

  # Install custom zsh plugins (requires Oh My Zsh to be installed first)
  install_zsh_plugin "zsh-users/zsh-autosuggestions" "" "v0.7.1" "e52ee8ca55bcc56a17c828767a3f98f22a68d4eb"
  install_zsh_plugin "zsh-users/zsh-syntax-highlighting" "" "0.8.0" "db085e4661f6aafd24e5acb5b2e17e4dd5dddf3e"

  # Install pinned npm CLI tools from tools/package-lock.json
  install_node_tools

  install_gcloud_python

  install_fli

  install_bin

  # Weekday-9am session-log launchd agent (self-skips without ~/work/notes)
  install_session_log_agent

  # Weekday-9:05am session-archive launchd agent (tars transcripts into the
  # Google-Drive-mirrored archive dir; pairs with the SessionEnd hook)
  install_session_archive_agent

  install_notes_archive_agent

  # Wednesday-2pm weekly-note cutover agent (self-skips without the vault tool)
  install_weekly_cutover_agent

  # Quarterly AI-landscape-refresh reminder agent (self-skips without the vault)
  install_quarterly_landscape_agent

  # Weekday-8am reading-queue cleanup agent (self-skips without the vault)
  install_reading_queue_cleanup_agent

  # Antigravity CLI (agy) settings: telemetry + tips/surveys off + file permissions
  install_agy_settings

  install_ghostty_config

  install_finder_defaults

  install_spotlight_exclusions

  # Antigravity 2.0 (Desktop Electron app / IDE) settings: global permission grants
  install_antigravity_desktop_settings

  install_grok_guard
fi

# Pre-warm Trivy's vulnerability DB for the work-laptop skill-scan guard
# (.claude/hooks/skill-scan-guard.sh) so scans run offline at hook time. Trivy
# needs no token — secret/misconfig scanning is already offline; this just caches
# the vuln DB locally. Work machine only, and only if trivy is installed.
if is_work_machine; then
  if command -v trivy >/dev/null 2>&1; then
    if trivy fs --download-db-only -q >/dev/null 2>&1; then
      echo "OK    trivy vuln DB pre-warmed (skill-scan)"
    else
      echo "WARN  trivy DB download failed — first skill-scan will fetch it"
    fi
  else
    echo "WARN  trivy not installed — run 'brew bundle' so the skill-scan guard can vet installs"
  fi
else
  echo "SKIP  trivy DB pre-warm (non-work machine)"
fi

# SwiftBar productivity widget (menu-bar: today's git activity + Claude & Antigravity usage).
# Work machine only — the plugin scans ~/work repos and ccusage, which only make
# sense here. macOS only (SwiftBar is a mac cask). Symlinks the plugin into
# ~/.config/swiftbar and points SwiftBar's plugin dir at it.
if [ "$IS_DARWIN" = 1 ] && { is_work_machine || is_office_machine; }; then
  mkdir -p "$HOME/.config/swiftbar"
  symlink .config/swiftbar/prodwatch.60s.sh
  install_prodwatch_identity
  # SwiftBar's bundle id is com.ameba.SwiftBar; store the plugin dir it watches.
  if [ "$HOME" = "$(real_user_home)" ]; then
    defaults write com.ameba.SwiftBar PluginDirectory "$HOME/.config/swiftbar"
    echo "SET   SwiftBar PluginDirectory -> $HOME/.config/swiftbar"
  else
    echo "SKIP  SwiftBar PluginDirectory (HOME is not the real user home)"
  fi
else
  echo "SKIP  SwiftBar widget (personal machine or non-macOS)"
fi

# Personal laptops use sonnet (lower subscription limits); work machine keeps the manifest model.
if [ "$IS_DARWIN" != 1 ]; then
  echo "SKIP  sonnet switch (non-macOS — keeping the manifest model)"
elif ! is_work_machine && ! is_office_machine; then
  while IFS= read -r _dir; do
    _settings="$HOME/$_dir/settings.json"
    [ -f "$_settings" ] || continue
    jq '.model = "sonnet" | .effortLevel = "high"' "$_settings" > "$_settings.tmp" && mv "$_settings.tmp" "$_settings"
    echo "SET   $_settings model -> sonnet, effortLevel -> high (personal)"
  done < <(jq -r 'to_entries[] | select(.key == "default" or .value.extends == "default") | .value.dir' "$DOTFILES/providers.json")
else
  IFS=$'\x1f' read -r manifest_model manifest_effort < <(jq -r '"\(.model)\u001f\(.effortLevel)"' "$HOME/.claude/settings.json")
  echo "SKIP  sonnet switch (work/office machine — keeping $manifest_model, effortLevel $manifest_effort)"
fi

echo "Done."
