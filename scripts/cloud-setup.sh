#!/usr/bin/env bash
set -eu

REPO_URL="${DOTFILES_REPO_URL:-https://github.com/luarss/dotfiles}"
CLONE_DIR="${DOTFILES_CLONE_DIR:-$HOME/dotfiles}"

if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/../install.sh" ]; then
  DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
elif [ -f "$CLONE_DIR/install.sh" ]; then
  DOTFILES="$CLONE_DIR"
  git -C "$DOTFILES" pull --ff-only --quiet || echo "WARN  could not update $DOTFILES; using existing checkout" >&2
else
  git clone --depth 1 --quiet "$REPO_URL" "$CLONE_DIR"
  DOTFILES="$CLONE_DIR"
fi

if ! command -v jq >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    sudo_cmd=""
    [ "$(id -u)" -ne 0 ] && sudo_cmd="sudo"
    $sudo_cmd apt-get update -qq && $sudo_cmd apt-get install -y -qq jq
  else
    echo "ERROR jq is required by install.sh and no apt-get is available" >&2
    exit 1
  fi
fi

"$DOTFILES/install.sh"
