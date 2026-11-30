# Dotfiles

Personal macOS/zsh dotfiles, bootstrapped with `install.sh`.

## Install

```bash
# Set token env vars referenced by providers.json (see .env.example)
export DEEPSEEK_AUTH_TOKEN="..."    # s-claude / cl deepseek
export XIAOMI_AUTH_TOKEN="..."      # d-claude / cl mimo

./install.sh
```

Symlinks dotfiles into `$HOME` and generates each Claude profile's `settings.json`
and the zsh wrappers from `providers.json`.

## Contents

- `.zshrc` — Oh My Zsh config; sources the generated Claude profile wrappers
- `providers.json` — single source of truth for Claude profiles
- `file-permissions.json` — single source of truth for allowed/denied files across Claude Code, Antigravity CLI, and Antigravity 2.0 Desktop
- `gen-permissions.jq` — multi-target permissions generator
- `settings.base.json` — shared `settings.json` content for every profile
- `gen-settings.jq` — layers base + permissions + provider into each profile's `settings.json`
- `install.sh` — bootstrap script
- `.config/swiftbar/prodwatch.60s.sh` — SwiftBar menu-bar widget (today's git
  activity across `~/work` and `~/projects` + Claude & Antigravity usage; Claude
  includes the `a-claude` profile, override with `PRODWATCH_EXTRA_CLAUDE_DIRS`); symlinked on the
  work laptop only
- `bin/prune-disk` — disk cleanup playbook (docker + colima fstrim,
  package caches, stale `node_modules`, manual-review report); dry run by
  default, `--run` asks before each step, `-y` skips the prompts
- `office-mac/` — setup scripts for the shared office Macs, run by hand (not
  wired into `install.sh`): `init.sh` disables AC sleep and starts the Twingate
  connector (tokens from GCP Secret Manager; needs docker + authenticated
  gcloud), `caffeinate.sh` keeps the machine and display awake for 7 days

## Claude Profiles

Profiles are driven by `providers.json`. Select one (each sets `CLAUDE_CONFIG_DIR`):

```zsh
claude       # ~/.claude (default)
s-claude     # ~/.claude-second-profile
d-claude     # ~/.claude-third-profile
cl mimo      # any provider by manifest key
cl --list    # list providers
```

To add a provider: add an entry to `providers.json`, add its token to `.env`,
then run `./install.sh`. See [AGENTS.md](AGENTS.md) for details.
