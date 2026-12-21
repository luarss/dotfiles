# AGENTS.md

Personal macOS/zsh dotfiles, installed by `install.sh`. Run the tests with `scripts/test.sh`, which runs one `bats` per test file in parallel without GNU parallel (`bats tests/` also works, serially; CI runs `bats -j "$(nproc)" --no-parallelize-within-files tests/` on Ubuntu). Re-run `./install.sh` after editing anything it copies rather than symlinks.

## Test speed

On macOS every exec is slow, and the first exec of a newly written executable costs ~170ms. So `tests/setup_suite.bash` puts the real git ahead of the `/usr/bin/git` xcrun shim, and test stubs must be written with `write_stub` from `tests/stub.bash`: it symlinks the stub to one dispatcher that already ran, and keeps the body in a file that `bash` reads. Keep each test file small enough that it does not become the parallel run's tail.

## Sources of truth

- `providers.json` defines every Claude profile. `install.sh` generates each profile's `settings.json` from `settings.base.json` + `file-permissions.json` + the provider entry via `gen-settings.jq`, plus the `~/.claude-profiles.zsh` aliases and `cl <provider>` dispatcher. Never edit a generated `settings.json`; adding a provider needs only a `providers.json` entry, its token in `.env` (mirrored empty in `.env.example`), and `./install.sh`.
- `file-permissions.json` defines file and command boundaries for Claude Code, the Antigravity CLI, and Antigravity Desktop at once (compiled by `gen-permissions.jq`).
- `install.sh`'s detection functions are the only definition of machine class; the Brewfile asks them through `install.sh --is-work-machine` / `--is-office-machine` instead of hardcoding a hostname. `DOTFILES_WORK_HOSTNAME` overrides don't reach `brew bundle`, which strips custom env vars.
- Profile instruction files are `AGENTS.md`, not `CLAUDE.md` (`instructionFiles: "claude-md-or-agents-md"`).
- `.claude/settings.json` in this repo is project settings for working on the repo (a Stop hook that runs `bats` in cloud sessions only), not a profile's settings.

## Machine classes

| Class | Detected by | Gets |
|---|---|---|
| work | `hostname -s` == `$DOTFILES_WORK_HOSTNAME` (default `Shuis-MacBook-Air`) | Everything: skill-scan guard + trivy, session/notes launchd agents, SwiftBar, `mysql@8.4`, manifest model |
| office | macOS, not the work host, `id -un` in `$DOTFILES_OFFICE_USERS` (default `aisystems adminit`) | Manifest model, SwiftBar tracking `NUSXGrok`, `mysql@8.4`, Grok guard. No session/notes agents or skill-scan, because they assume a personal vault and Drive mirror |
| personal | anything else | sonnet + `effortLevel: high` |

On Linux (the bwrap sandbox used by remote sessions) `install.sh` installs only `~/.zshrc` and the default profile. There `~/.zshrc` is a real file that sources the repo, not a symlink, because bwrap resolves symlinks when precomputing bind mounts and fails with ENOENT on an unmounted target. `scripts/reset-linux.sh` cleans up what older installers left.

Cloud routines and claude.ai/code sessions pick this config up through `scripts/cloud-setup.sh` in the cloud environment's setup script: with the dotfiles repo attached to the routine, `bash <dotfiles>/scripts/cloud-setup.sh`, otherwise it clones to `~/dotfiles`. It installs `jq` if missing and runs `install.sh`. Linux keeps the `providers.json` model rather than the personal-machine sonnet pin. `.env` tokens and plugins aren't installed there. Setup steps are in `docs/linux-and-cloud-setup.md`.

The alt profile (`a-claude`) is a second Anthropic subscription that `extends: "default"`, with an empty `PostToolUse` so its memories never mix into the main Obsidian vault. Its `projects/`, history and sessions stay separate on purpose.

## Security decisions

- `deny.claude_commands` are Claude-only `Bash(...)` denies for commands that destroy uncommitted work or merge PRs, because Antigravity's `command(...)` grants don't take these glob patterns. `merge-pr.sh` still merges, since Bash rules match only the command Claude types.
- Antigravity's sandbox rejects relative paths and globs, so `gen-permissions.jq` expands `~`, collapses trailing `/**` to the directory, and drops the rest. `agy_files` / `agy_write_files` feed only Antigravity, because Claude's `Read`/`Edit` rules treat `/path` as project-relative.
- All `PreToolUse` hooks exit 2 to deny. `no-claude-trailer.sh` runs on every Bash call with no `if` filter: the earlier `Bash(git commit *)` filter missed `/usr/bin/git commit`, `git -c k=v commit` and `env git commit`. `db-guard.sh` only sees inline SQL, not `psql -f` files.
- `skill-scan-guard.sh` is wired only into the default profile and self-gates to the work laptop. It fails closed when trivy can't run, and skips the `nus-etp` org plus `SKILL_SCAN_ALLOWLIST` globs.
- The Grok identity guard restricts by the receiving Mac's username, because Grok hook events carry no sender. Grok hooks fail open, so the script turns every error into an explicit deny. It's copied, not symlinked, so repo edits need a reinstall, and it lives in `grok/` rather than `.grok/` so Grok doesn't load it as a project hook here.
- The sandbox is on with unsandboxed retries left to the auto-mode classifier, because strict mode would break `install.sh`, `git push` over SSH and cross-repo scripts.

## Background jobs (work machine only)

- `scripts/daily-session-log.sh` summarizes Claude sessions under `~/work` with the `agy` CLI, so session transcripts go to Gemini. It pushes straight to the notes base branch with no PR, working in a throwaway detached worktree so the real `~/work/notes` checkout is never touched. Test with `SESSION_LOG_DRY_RUN=1`.
- Session transcripts and the notes vault are archived to Google Drive through mirror folders under `~/work/archives`: real local directories, not symlinks and not the `~/Library/CloudStorage` mount. That avoids granting Full Disk Access to a shared interpreter, and Drive doesn't sync symlinks. The `SessionEnd` hook always exits 0 so it can't disrupt a session, and the weekly sweep is append-only so a locally pruned session is never lost.

## Dependency pinning

Pin every external dependency to an immutable reference:

- GitHub Actions: full commit SHA with the tag in a comment. Resolve with `gh api repos/<owner>/<repo>/git/ref/tags/<tag> --jq .object.sha`.
- Zsh plugins: clone a tag and assert its SHA in `install_zsh_plugin`.
- npm tools: exact versions in `tools/package.json` with the committed lockfile; never alias to `npx <pkg>`. Bump with `npm install --package-lock-only`.
- Homebrew has no lock; use `brew bundle install --no-upgrade` and prefer vendor-owned taps.
- Claude plugins: `installed_plugins.json` is a pinned snapshot copied (not symlinked) with `~` expanded. After Claude Code upgrades a plugin, run `scripts/normalize-plugins.sh` and commit.
