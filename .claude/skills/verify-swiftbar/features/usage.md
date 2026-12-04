# AI usage

The third title line shows today's combined Claude and Antigravity spend and tokens as `$<cost> · <tokens>` (for example `$78.57 · 134.7M`). The dropdown splits these into `Claude today · $x · y tok` and `Antigravity today · $x · y tok`, each followed by a gray `models:` line listing the de-duplicated model names without the `claude-`/`gemini-` prefix or date suffix.

## Sub-features

- `usage-total`: the title cost equals ccusage's daily total plus the Claude usage of each extra profile in `PRODWATCH_EXTRA_CLAUDE_DIRS` (default `~/.claude-alt-profile`), which is added to the Claude line.
- `usage-split`: the Claude and Antigravity costs add up to the total.
- `usage-models`: the model lists are de-duplicated and the prefixes are stripped.
- `usage-cache`: ccusage output is cached for 600s, and a response with an unpriced model (tokens but `cost == 0`, other than ccusage's `model_placeholder_*` entries) is never cached.
- `usage-detached`: a stale cache is refreshed by a detached process. The plugin waits for it at most `PRODWATCH_USAGE_WAIT` (20s), then renders whatever cache exists: the previous numbers, or `$0.00 · 0` on an empty cache.

## How to get to it (user POV)

- Menu bar title, third rotating line
- Dropdown, the `Claude today` and `Antigravity today` lines

## Driving it with verify.sh

Preconditions:

- A fresh run-id, so ccusage runs live.

- **Total.** Run `$V run $RUN baseline`, then `$V check $RUN baseline`. `cost_total` is `MATCH` or `DRIFT`.
- **Split.** The `Claude today` and `Antigravity today` costs in `stdout.txt` add up to the title cost, within $0.01 of rounding. They also equal `.daily[-1].agents[].totalCost` in `cache/ccusage-<date>.json`.
- **Extra profile.** `CLAUDE_CONFIG_DIR=~/.claude-alt-profile ccusage claude daily --json --since $(date +%Y%m%d) | jq '.daily[-1].totalCost'` plus the default profile's `ccusage daily --json` total equals the title cost (allowing for `DRIFT`). `check` does this sum for `cost_total`.
- **Cache.** Run `$V run $RUN warm` in the same run-id. `cache.diff` shows no ccusage change.
- **Detached refresh.** This needs ccusage to take longer than the rest of the plugin, which a real run can't force. When it happens on a cold sandbox, the title is `$0.00 · 0`, `run` prints `WARN a detached ccusage refresh is still running`, and a later label shows the cost with `ccusage-<date>.json` new in `cache.diff`. Otherwise report it as test-covered (`renders without waiting for a slow ccusage and caches its result later` in `tests/prodwatch.bats`).

## Gotchas

- ccusage no longer blocks the plugin for its whole scan: the plugin waits at most `PRODWATCH_USAGE_WAIT` and the refresh carries on in its own session, holding `ccusage.lock` in the cache dir. Don't use `duration-seconds.txt` as cache proof. On a busy machine the git scans dominate (a warm run took 44s and a cold one 20s on 2026-12-04 under heavy load).
- A `MISMATCH` on `cost_total` where the oracle is far lower means the oracle missed an extra profile. Pass the same `PRODWATCH_EXTRA_CLAUDE_DIRS` to `check` that the run used.
- `DRIFT` on cost is normal while any Claude session is active, including the one doing the verifying. ccusage counts your own tokens as you go.
- The live widget's numbers can lag a sandbox run by up to 10 minutes because of `PRODWATCH_CCUSAGE_TTL`.
