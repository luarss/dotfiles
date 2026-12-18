# AGENTS.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

Personal dotfiles for macOS/zsh. Managed with a simple `install.sh` bootstrap script. **Primarily macOS** — the multi-profile Claude/zsh setup (second/third profiles, the `cl` dispatcher) targets the dev laptop and stays Darwin-only. On Linux (e.g. the bwrap sandbox used by remote/orchestrated sessions) `install.sh` installs a scoped subset instead: `~/.zshrc` (see N-Claude Profile System note below) and the default Claude Code profile (`settings.json`, hooks, rules, skills, commands) — everything else (other profiles, plugin lock) is skipped.

## Structure

- `.zshrc` — Main zsh config: Oh My Zsh with `robbyrussell` theme, plugins (`git`, `zsh-autosuggestions`, `zsh-syntax-highlighting`); sources the generated N-Claude profile wrappers
- `install.sh` — Bootstrap script that symlinks dotfiles and generates per-profile configs
- `providers.json` — **Single source of truth** for Claude profiles: one entry per provider (dir, aliases, token env var, base URL, model map, freeform settings `overrides`)
- `file-permissions.json` — **Single source of truth** for allowed/denied files and security boundaries across Claude Code, Antigravity CLI, and Antigravity 2.0 Desktop
- `gen-permissions.jq` — jq library and CLI filter compiling `file-permissions.json` into engine-specific formats
- `settings.base.json` — Shared `settings.json` content for every profile (hooks, status line, plugins, attribution)
- `gen-settings.jq` — jq program that layers `settings.base.json` + `file-permissions.json` + a provider's env/overrides into a final `settings.json`

- `.claude/`, `.claude-second-profile/`, `.claude-third-profile/`, `.claude-alt-profile/` — Per-profile dirs (`AGENTS.md`, hooks, etc.). Their `settings.json` is **generated**, not committed. Instruction files are `AGENTS.md` (no `CLAUDE.md` — `settings.base.json` sets `instructionFiles: "claude-md-or-agents-md"`, so Claude Code loads `AGENTS.md` directly).
- `rules/` — Global Claude Code rules, symlinked per file into `~/.claude/rules/` and shared with the alt profile. `pstack-models.md` is the per-role model config written by `/pstack:setup-pstack`
- `office-mac/` — Standalone setup scripts for the shared office Macs, run manually (not called by `install.sh`). `init.sh` sets `pmset -c sleep 0` and starts the `twingate-connector` docker container for the `nusx` network, pulling its access/refresh tokens from GCP Secret Manager (`nusx-enterprise` project) at run time — no tokens live in the repo. `caffeinate.sh` replaces any running `caffeinate` with a 7-day `caffeinate -dims`, so the Mac and its display stay awake while locked

## Machine Classes

`install.sh` sorts every Mac into one of three classes. The detection functions in `install.sh` are the only definition, and the Brewfile asks them through `install.sh --is-work-machine` / `--is-office-machine`:

| Class | Detected by | Gets |
|---|---|---|
| **work** | `hostname -s` == `$DOTFILES_WORK_HOSTNAME` (default `Shuis-MacBook-Air`) | Everything: skill-scan guard + trivy, session/notes launchd agents, SwiftBar, `mysql@8.4`, manifest model |
| **office** | macOS, not the work host, and `id -un` is in `$DOTFILES_OFFICE_USERS` (space-separated; default `aisystems adminit`, the shared office-Mac accounts) | Manifest model (no sonnet switch), SwiftBar (tracking `NUSXGrok` via a generated `~/.config/prodwatch/identity`, which sets `PRODWATCH_WORK_AUTHOR`/`PRODWATCH_PROJ_AUTHOR`/`PRODWATCH_GITHUB_USER`; other classes keep the `luarss` defaults), `mysql@8.4`, Grok identity guard. **No** session/notes agents or skill-scan (they assume a personal vault/Drive mirror) |
| **personal** | anything else | sonnet + `effortLevel: high` switch; none of the above (but see the Grok guard below) |

### Grok Identity Guard (office Macs + every Mac with Grok)

The office Macs and some non-office machines all sign in to the shared `NUSXGrok` Grok account, so a Grok session on any of them can drive the others, and a separate office-only account isn't available. Grok hook events carry no account, sender, or origin field, so the guard can't tell who sent a request; it restricts by the **receiving** Mac's username instead. It is installed on every office Mac and on any other Mac where Grok is present (`~/.grok` exists or `grok` is on `PATH`), whatever its class; Linux is skipped. `grok/hooks/identity-guard.{sh,json}` are **copied** (not symlinked, so editing the repo doesn't change the live guard until reinstall) into `~/.grok/hooks/` as a personal `PreToolUse` hook on every tool, and `install.sh` prefixes the hook command with `GROK_GUARD_OFFICE_USERS='<$OFFICE_USERS>'` so the office-account list keeps one source of truth. On every Mac, tool input that mentions `.grok` is denied (the bot can't edit its hooks or arm itself). Then:

- **Office username** (`id -un` in the list): runs unattended, so office bots can drive each other, but only in workspaces under `~/work` (`GROK_GUARD_ALLOWED_ROOT`).
- **Any other username**: denied unless the screen is unlocked (`ioreg` `CGSSessionScreenIsLocked`) and `~/.grok/armed` was touched within the last hour (`GROK_GUARD_ARMED_TTL_SECONDS`). A person at the Mac arms it with `touch ~/.grok/armed`, so office bots can't act there unattended.

Grok hooks **fail open** on timeout/crash/malformed output, so the script turns every error into an explicit deny (`ERR` trap) and keeps to fast commands. It lives in `grok/` rather than `.grok/` so Grok doesn't also load it as a project hook when this repo is open. Tests: `tests/grok-identity-guard.bats`.

## N-Claude Profile System

Everything is driven by `providers.json`. On install, `install.sh`:

1. Generates each profile's `~/<dir>/settings.json` from `settings.base.json` + the provider entry (injecting the auth token from its `token` env var).
2. Generates `~/.claude-profiles.zsh` — a `cl <provider>` dispatcher plus the short aliases — which `.zshrc` sources.

Selecting a provider (each sets `CLAUDE_CONFIG_DIR` to its dir):

```zsh
claude       # ~/.claude (default)               ┐ short aliases, from each
s-claude     # ~/.claude-second-profile          │ provider's `aliases` list
d-claude     # ~/.claude-third-profile           │
a-claude     # ~/.claude-alt-profile             ┘
cl mimo          # dispatcher: any provider by manifest key
cl --list        # list available providers
```

### Alternate Subscription Profile (`a-claude`)

`alt` in `providers.json` is a second Anthropic subscription. It sets `extends: "default"`, so `resolve_provider` in `install.sh` deep-merges the default entry under its own fields: same model, hooks, and permissions, with `token: null` (log in with `/login`; credentials and `.claude.json` stay per-dir) and an empty `PostToolUse`, so the Obsidian memory mirror never mixes its memories into the main vault folder. Its `share` list (`skills`, `rules`, `plugins`, `CLAUDE.md`, `keybindings.json`, `agents`, `output-styles`) is symlinked from `~/.claude` by `link_shared_entries`. `projects/` (auto-memory and transcripts), history, and sessions are not shared, so the main profile's memory stays out of it. The personal-machine sonnet switch also applies to every profile that extends `default`.

### Adding a New Provider

1. Add one entry to `providers.json` (`dir`, `aliases`, `token`, and for third-party providers `thirdParty: true` + `baseUrl` + `models`).
2. Add the `token` value to `.env` (and mirror the empty key in `.env.example`).
3. Run `./install.sh`.

No edits to `.zshrc`, `install.sh`, or any `settings.json` are needed — they all derive from the manifest. The `models` field accepts a string (applied to all tiers incl. `ANTHROPIC_MODEL`) or an object with `haiku`/`sonnet`/`opus`/`default` keys.

## Install

```bash
# Set the token env vars referenced by providers.json first (see .env.example)
export DEEPSEEK_AUTH_TOKEN="..."    # for s-claude / cl deepseek
export XIAOMI_AUTH_TOKEN="..."      # for d-claude / cl mimo

./install.sh
```

On macOS the script symlinks dotfiles into `$HOME` and generates every profile's `settings.json` and the zsh wrappers from `providers.json`. It symlinks each profile's `AGENTS.md`. On Linux it installs only the default profile's settings/hooks/rules/skills/commands, plus `~/.zshrc`.

`~/.zshrc` itself is installed differently per OS (`setup_zsh_config` in `install.sh`): on macOS it's a plain symlink (edits are live); on Linux it's a real file containing `source "$DOTFILES/.zshrc"`, deliberately **not** a symlink — bwrap (the sandbox this path targets) follows symlinks when precomputing its tmpfs bind-mount points, so a symlink to an unmounted target fails with ENOENT, while a real file only needs bwrap to resolve two concrete paths.

To clean up artifacts an older (pre-scoped) `install.sh` left on a Linux box, run `scripts/reset-linux.sh` there (dry run by default; `-f` to remove). It deletes only the repo-owned ZDOTDIR `~/.zshenv`, the generated `settings.json`/plugin lock/zsh wrappers, the `.claude-second-profile`/`.claude-third-profile` dirs, and repo symlinks — never your real `~/.claude` data or the current `~/.zshrc` source-file.

## Antigravity (CLI & 2.0 Desktop App)

Google's [Antigravity](https://antigravity.google) operates across two surfaces:
1. **Antigravity CLI (`agy`)**: Configuration at `~/.gemini/antigravity-cli/settings.json`.
2. **Antigravity 2.0 Desktop App / IDE**: Global configuration at `~/.gemini/config/config.json`.

`install_agy_settings` and `install_antigravity_desktop_settings` in `install.sh` (Darwin-only, called from `main`) merge security permissions derived from `file-permissions.json` and UI/telemetry overrides from `agy-settings.overrides.json` in-place using jq rather than symlinking wholesale, preserving state written by the applications themselves (`trustedWorkspaces`, `gcp.project`, `autoExecutionPolicy`, `remoteControlHostname`, `themeMode`).

The overrides enforce:
- Default CLI model Gemini 4 Neon (`model: "Gemini 4 Neon (Medium)"`; the setting takes the `/model` display label, not the `gemini-4-neon-medium` ID, which is silently ignored)
- Autonomous execution inside the terminal sandbox (`agentMode: "auto"`, `enableTerminalSandbox: true`)
- Disabling telemetry and crash reporting (`enableTelemetry: false`)
- Disabling extraneous AI nudges (`showFeedbackSurvey`, `showTips`, `notifications`)
- Strict gitignore boundaries (`allowAgentAccessGitignoreFiles: false`, etc.)
- Fine-grained deny/allow file boundaries synchronized with Claude Code.

## Daily Session Log (launchd, macOS)

`scripts/daily-session-log.sh` is a weekday-9am routine: a launchd agent runs it to log every Claude Code session under `~/work` into the latest weekly note (`~/work/notes/NUS-Enterprise/Weekly/<WEEK>.md`) and push it straight to the base branch (no PR).

- **Design:** the script keeps the deterministic parts in shell — which sessions, dedup, weekly-note resolution, git, push — and delegates only the per-session summary to a model.
- **How the summary is generated:** the script shells out to the local **`agy` agent CLI** in non-interactive print mode (`agy --print=… --output-format json`), one call per session. agy carries its own cached auth, so there's no per-job API key to manage under launchd. Model defaults to `gemini-3.6-flash` with reasoning effort `low` (override with `SESSION_LOG_MODEL` / `SESSION_LOG_EFFORT`); agy requires both a `--model` and an `--effort`. `--disable-slash-commands` stops any `/…` text in a transcript from being expanded. **Session transcripts are sent to agy's backing Gemini model** to be summarized.
- **Which sessions:** a watermark file (`~/.claude/.daily-session-log.watermark`) tracks the last successful run; each run summarizes only work sessions with activity since then (first run looks back 24h). Sessions are found by encoding `~/work` the way Claude Code names project dirs (`/`→`-`) and selecting `*.jsonl` newer than the watermark via a portable `find -newer` reference file. Same-day reruns are deduped by an invisible `<!-- auto-session-log <id> <date> -->` marker in the note.
- **Cost audit:** every agy call is logged as one JSONL line (`type:"call"` with session id, model, effort, input/output/total tokens, `est_cost_usd`, `logged`, and any `error`), plus a `type:"run"` summary line per run. Token counts come from agy's `usage` block (thinking tokens are folded into the output count, since Gemini bills them as output); cost is derived from configurable per-1M rates (`SESSION_LOG_PRICE_IN`/`SESSION_LOG_PRICE_OUT`, default `0.10`/`0.40`) and the rates are recorded in the run line so the log is self-describing. Written to `~/work/notes/logs/session-log-costs.jsonl` (override with `SESSION_LOG_COST_LOG`) — colocated with the notes but written directly, never through the git worktree, so it doesn't disturb the checkout. It's deliberately **not** gitignored: Obsidian's own sync/commit picks it up, so the audit trail is versioned without the script ever committing it.
- **Safety:** all git work happens in a throwaway detached `git worktree` at `origin/<base>`, so the real `~/work/notes` checkout is never touched. The commit is pushed **directly to the base branch** — no branch, no PR. If the push is rejected because `origin/<base>` advanced under the run (the merge-conflict case), it fetches, rebases the commit onto the new base, and retries (up to 5 times); a genuine textual conflict during rebase aborts and fails that run, and the next run retries from a clean base. Test without side effects via `SESSION_LOG_DRY_RUN=1` (does everything except push).
- **Install:** `install_session_log_agent` in `install.sh` generates `~/Library/LaunchAgents/com.<user>.daily-session-log.plist` and `launchctl load -w`s it — **work machine only** (`hostname -s` == `$WORK_HOSTNAME`, like the skill-scan guard), and only when a `~/work/notes` git checkout exists. Logs to `~/.claude/logs/daily-session-log.log`. The script self-guards on the `agy` binary being on `PATH` and re-checks the repo, so a missing dependency just fails that run with a clear message.

## Session Transcript Archive (Google Drive)

Durable backup of **raw** Claude Code session transcripts (`~/.claude/projects/**/*.jsonl`) to Google Drive, so nothing is lost when Claude Code prunes old sessions locally (time-based `cleanupPeriodDays`, or aggressive disk-pressure cleanup). This is distinct from the Daily Session Log above, which sends *summaries* to notes; this archives the full JSONL. **All profiles** are captured (default + third-party), since the hook lives in `settings.base.json`.

Three defense-in-depth layers:

- **Layer 1 — long local retention.** `settings.base.json` sets `cleanupPeriodDays: 365`, so Claude Code keeps transcripts ~a year locally instead of the 30-day default. The archive becomes the durable store; local is just a long-lived working copy. (Only affects time-based cleanup, not disk-pressure pruning — Layer 2 covers that.)
- **Layer 2 — real-time capture (`SessionEnd` hook).** `.claude/hooks/archive-session.sh` (wired in `settings.base.json` under `SessionEnd`) copies the just-finished transcript into the mirror dir the instant a session ends — immune to any later cleanup or a skipped cron run. It reads `transcript_path` from the hook's stdin JSON, copies atomically (temp file + rename) to `<archive>/live/<encoded-project>/<session>.jsonl`, and **always exits 0** so it can never disrupt session end. Self-gates on the archive dir existing, so personal/Linux machines (no mirror set up) no-op. `SessionEnd` is best-effort (may not fire on a crash), which is why Layer 3 exists.
- **Layer 3 — weekday reconciliation sweep.** `scripts/archive-session-logs.sh` tars everything modified since the reference into a dated `<archive>/sweeps/<YYYY-MM-DD>.tar.gz` (temp + rename; same-day reruns overwrite that day's snapshot). Catches whatever the hook missed (crashes, other machines, backfill). Hardened so the sweep itself can't drop a session: **append-only** (never deletes from the archive, so a locally-pruned session's last snapshot persists) and **lookback overlap** — the scan reference is the *older* of the success watermark (`~/.claude/.archive-session-logs.watermark`) and a `CLAUDE_ARCHIVE_LOOKBACK_DAYS` floor (default 7), so a corrupted watermark or a skipped run never leaves a permanent gap, while a long outage triggers a full catch-up from the old watermark. Env knobs: `CLAUDE_ARCHIVE_DIR`, `CLAUDE_ARCHIVE_PROJECTS_DIR`, `CLAUDE_ARCHIVE_LOOKBACK_DAYS`, `CLAUDE_ARCHIVE_DRY_RUN=1` (lists what would be archived, writes nothing).

**Why a Drive "mirror" folder, not the CloudStorage mount.** The archive dir (`~/work/archives/claude-sessions`, override `CLAUDE_ARCHIVE_DIR`) is a **real local directory** you register in Drive for Desktop as a *mirror* folder. Mirror mode keeps files on a normal local path — outside the TCC-protected `~/Library/CloudStorage/GoogleDrive-…` FileProvider mount — so a background daemon writes to it with **no Full Disk Access** grant (granting FDA to a shared interpreter like `/bin/sh` or `tar` would give every script full-disk read of Mail/Messages/etc. — avoided entirely here). It must be a real dir, **not a symlink**: Drive for Desktop does not sync symlinks (neither a symlinked folder nor symlinks placed inside a synced folder).

- **Install:** `install_session_archive_agent` in `install.sh` `mkdir -p`s the archive dir and generates `~/Library/LaunchAgents/com.<user>.session-archive.plist` (weekdays 09:05, just after the session-log agent) — **work machine only**. Logs to `~/.claude/logs/session-archive.log`. **One-time manual step:** in Google Drive → Preferences → *Google Drive* → *Add folder*, register `~/work/archives/claude-sessions` as a **mirror** folder so it syncs. Synced location: https://drive.google.com/drive/u/2/folders/1RRIsRT3jqbWc2tyEnzW5mVZcfdW8BpNR. Skills/hooks are symlinked/copied by the normal install path, so re-run `./install.sh` after editing the hook.

## Notes Vault Archive (Google Drive)

Durable backup of the `~/work/notes` Obsidian vault, including the git-ignored large binaries (`*.pptx`, `*.mp4`, reference PDFs/EMLs) that the vault's git remote no longer holds. Same Drive-mirror mechanism as the Session Transcript Archive, but incremental instead of tarballs.

- **Script:** `scripts/archive-notes.sh` runs `rsync -a --delete` from `~/work/notes` into `<archive>/current/`. Files that are overwritten or deleted in the vault are moved to `<archive>/versions/<YYYY-MM-DD>/` (`--backup --backup-dir`), so nothing is ever lost and unchanged files are never re-uploaded.
- **Excluded:** `.git/`, `.venv-pptx/`, `.scratch/`, the `.claude` symlink (Drive does not sync symlinks; `.agents/` is copied), `.trash/`, caches, `.DS_Store`, `.obsidian/workspace*`, `*.swp`.
- **Env knobs:** `NOTES_ARCHIVE_DIR` (default `~/work/archives/notes`), `NOTES_ARCHIVE_SOURCE_DIR` (default `~/work/notes`), `NOTES_ARCHIVE_DRY_RUN=1` (rsync `--dry-run`, writes nothing).
- **Install:** `install_notes_archive_agent` in `install.sh` creates the archive dir and generates `~/Library/LaunchAgents/com.<user>.notes-archive.plist` (weekdays 09:10) — **work machine only**. Logs to `~/.claude/logs/notes-archive.log`. **One-time manual step:** register `~/work/archives/notes` in Google Drive for Desktop as a **mirror** folder (real directory, not a symlink; see the mirror rationale above).
- **Tests:** `tests/notes-archive.bats`.

## Security

File access boundaries, protected patterns, and command deny lists are centralized in `file-permissions.json` — the **single source of truth** across Claude Code, Antigravity CLI, and Antigravity 2.0 Desktop.
- **Claude Code**: Compiled into `Read(...)` and `Bash(...)` under `permissions.deny` / `allow`, plus `ignorePatterns`.
- **Antigravity CLI**: Compiled into `read_file(...)` and `command(...)` under `permissions.deny` / `allow`, plus gitignore boundary flags (`allowAgentAccessGitignoreFiles: false`, etc.).
- **Antigravity 2.0 Desktop**: Compiled into `read_file(...)` and `command(...)` under `userSettings.globalPermissionGrants`.
- **Antigravity sandbox path normalization**: Antigravity's terminal sandbox (Seatbelt/nsjail) rejects relative paths (`non-absolute file path`) and wildcards (`globs not supported`) in file permission grants. `gen-permissions.jq` expands `~` → `$HOME`, collapses trailing `/*` / `/**` to parent directory paths (which Antigravity matches recursively), and omits remaining relative/glob patterns (in-repo `.env*` and gitignored secrets stay blocked via `allowAgentAccessGitignoreFiles: false`).
- **Antigravity-only rules**: `deny.agy_files` (e.g. `~/.ssh`, `~/.env`), `allow.agy_files` (→ `read_file(...)`), and `allow.agy_write_files` (→ `write_file(...)`) feed both Antigravity targets without affecting Claude Code, whose `Read`/`Edit` rules treat `/path` as project-relative.
- **Claude-only rules**: `deny.claude_commands` become `Bash(...)` deny rules in Claude Code only. They block commands that destroy uncommitted work or merge PRs (`git * --hard*`, `git clean`, `git restore`, `git stash drop`, `gh pr merge`), because Antigravity's `command(...)` grants don't take these glob patterns. `merge-pr.sh` is unaffected, since Bash rules match only the command Claude types.

The deny list blocks destructive `rm` commands and reads of `.env*`, SSH/AWS/GCP configs, credentials, secrets, key/pem files, database configs (`~/.my.cnf`), and shell/REPL history files (`.zsh_history`, `.bash_history`, `.mysql_history`, `.psql_history`, `fish_history`, etc., which can leak secrets typed on the command line). Edit `file-permissions.json` to change the policy across all tools at once.

`settings.base.json` registers `PreToolUse` hooks (all exit 2 to deny). Three run on the `Bash` matcher, and one (`db-rate-limit.sh`) also runs on an `mcp__.*mysql.*` matcher:

- `.claude/hooks/db-guard.sh` — blocks destructive SQL run through the `mysql`/`mariadb`/`psql` CLIs: `DROP TABLE/DATABASE/SCHEMA`, `TRUNCATE`, `DELETE` without `WHERE`, and `ALTER TABLE ... DROP`. It only inspects inline SQL in the command string; SQL loaded from a file (`psql -f`) is not checked.
- `.claude/hooks/db-rate-limit.sh` — sliding-window rate limiter for MySQL access: blocks once more than **20 qualifying calls happen within 60s** (edit `LIMIT`/`WINDOW` at the top of the script). It counts two call types: `mysql`/`mariadb` CLI invoked to run a statement (a client token followed by `-e`/`--execute` or a heredoc, mirroring `db-guard`'s detection) via the `Bash` matcher, and `mcp__*mysql*` MCP tool calls via the `mcp__.*mysql.*` matcher. Counts are kept per-machine in a timestamp log under `$TMPDIR/claude-mysql-ratelimit/`; entries older than the window are pruned on every call, so the limiter self-heals and needs no cleanup. The block message reports how long to wait before the oldest in-window call expires.
- `.claude/hooks/no-claude-trailer.sh` — blocks commits whose message carries a Claude attribution trailer (`Co-Authored-By: Claude …` or `noreply@anthropic.com`). `attribution.commit: ""` only stops Claude Code *injecting* a trailer; subagents can still type one themselves out of habit, which this catches. It runs on **every** Bash call with no `if` filter: an earlier version gated it on `Bash(git commit *)`-style `if` patterns, which missed `/usr/bin/git commit`, `git -c k=v commit`, `env git commit`, etc. and let a trailer through. The script short-circuits with a bash string test (no `jq`) when the command has no trailer text, so the per-call cost is one `bash` spawn. Mirrored in the default profile's `providers.json` overrides.

`.claude/hooks/skill-scan-guard.sh` is **not** in `settings.base.json` — it is wired **only into the default `.claude` profile** via `providers.json` overrides and runs **only on the work laptop**:

- It vets a Claude plugin/skill with **Trivy** (`trivy fs --scanners vuln,secret,misconfig --format json -q`, installed via the Brewfile — see Dependency Locking) **before** it is installed, blocking (exit 2) on any reported finding — vulnerabilities, secrets, or misconfigurations (unparseable output fails closed; the count is decided from the JSON, not the exit code). Trivy needs **no token**: secret/misconfig scanning is fully offline and the vuln DB is cached locally (`install.sh` pre-warms it on the work machine). Like the sonnet switch, it self-gates on `hostname -s` == `$DOTFILES_WORK_HOSTNAME` (default `Shuis-MacBook-Air`) and no-ops everywhere else, so personal machines never scan. Trivy reads files statically and never installs or runs the target, so vetting can't trigger a `postinstall`.
- It fires on `claude plugin install <target>` and `claude plugin marketplace add <target>`. A **local path / SKILL.md** is scanned in place; a **git URL** (`https://….git`, `git@…`, `github:o/r`) is shallow-cloned to a temp dir, scanned, then removed; a **bare marketplace name** has nothing local to fetch so it is allowed with a reminder to scan post-install. Skills cloned by hand (plain `git clone` into `~/.claude/skills`) are out of scope — the same kind of blind spot as `db-guard`'s `psql -f`.
- **Allowlist for trusted internal marketplaces**: targets matching a trusted-marketplace glob skip the scan entirely (globs match the raw target, so all three URL forms — `https://github.com/<org>/*`, `git@github.com:<org>/*`, `github:<org>/*` — are covered). The built-in list is hardcoded to the **nus-etp** org. `SKILL_SCAN_ALLOWLIST` (whitespace/newline-separated shell globs) appends ad-hoc entries without editing the hook.
- **Fail-closed**: if a scannable target is present but the scanner can't run (the `trivy` binary is missing, or it emits no parseable JSON), the install is blocked. No secret is involved — Trivy needs no token — so there is nothing to inject into `settings.json`; run `brew bundle` to install trivy. The scanner command is overridable via `SKILL_SCAN_CMD` (used by the test suite to stub the scan offline).

## Dependency Locking (Supply Chain Hygiene)

Pin every external dependency to an immutable reference. Never use mutable tags or branches in any automated install path.

**GitHub Actions** — pin to a full commit SHA, not a tag. Annotate with the tag for readability.
```yaml
- uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683  # v4.2.2
```
Resolve: `gh api repos/<owner>/<repo>/git/ref/tags/<tag> --jq .object.sha`
Pinned: `actions/checkout` v4.2.2 (`11bd719…`) in both `test.yml` and `check-plugin-updates.yml`

**Zsh plugins** (`install_zsh_plugin` in `install.sh`) — clone at a specific tag and assert the SHA:
```bash
git clone --depth=1 --branch <tag> "https://github.com/$repo.git" "$plugin_dir"
actual=$(git -C "$plugin_dir" rev-parse HEAD)
[ "$actual" = "<expected-sha>" ] || { echo "SHA mismatch for $repo"; exit 1; }
```
Pinned: `zsh-users/zsh-autosuggestions` v0.7.1, `zsh-users/zsh-syntax-highlighting` 0.8.0

**npm CLI tools** (`tools/`, installed by `install_node_tools` in `install.sh`) — exact versions in `tools/package.json`; the committed lockfile carries sha512 integrity pins verified by `npm ci`. Binaries are symlinked into `~/.local/bin` — never alias to `npx <pkg>`. To bump: edit `tools/package.json`, `npm install --package-lock-only`, commit, re-run `./install.sh`.
Pinned: `ccusage` 20.0.50

**Homebrew** — no true version lock exists; `brew bundle` doesn't generate one. Use `brew bundle install --no-upgrade` to prevent silent upgrades on fresh installs. Audit third-party taps (`hashicorp/tap`) before adding — prefer taps owned by the upstream vendor. `trivy` (the work-laptop skill-scan scanner) rides this same channel, with no per-invocation fetch.

The Brewfile gates `trivy` on `install.sh --is-work-machine`, and `mysql@8.4` and `swiftbar` on work **or** `--is-office-machine`, so `install.sh` stays the single source of truth instead of a second hardcoded hostname/account in the Brewfile. Note the `DOTFILES_WORK_HOSTNAME` override only reaches `install.sh` directly (and the test suite) — `brew bundle` evaluates the Brewfile in a sanitized environment that strips custom env vars, so the override has no effect through `brew bundle` itself.

**Claude plugins** — `installed_plugins.json` is committed to this repo with `installPath` values using `~` as a placeholder. `install.sh` **copies** (not symlinks) it to `~/.claude/plugins/installed_plugins.json`, expanding `~` → `$HOME` at copy time so paths are valid on the current machine. This keeps the repo file as a pinned snapshot: `gitCommitSha` values only change when the user deliberately updates them, and machine-specific absolute paths never leak into version control. It records the `gitCommitSha` for every installed plugin. To check for updates run `scripts/check-plugin-updates.sh` (also runs weekly via `.github/workflows/check-plugin-updates.yml`, which opens a GitHub issue when any plugin is behind). To update a plugin: let Claude Code upgrade it, then run `scripts/normalize-plugins.sh` to copy the updated file back into the repo with paths normalized to `~`, and commit.
