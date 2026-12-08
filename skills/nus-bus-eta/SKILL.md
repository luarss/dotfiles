---
name: nus-bus-eta
description: Use when the user asks how long an NUS shuttle trip takes or when they would arrive between two campus stops, using one live lookup.
---

# NUS shuttle journey estimate

Run once per user request:

    python3 scripts/eta.py FROM TO --walk MINUTES

- Stop codes seen working: COM3, KR-MRT, UTOWN. Ask if the start or destination is unclear.
- `--walk` is the minutes needed to reach the start stop (default 0).

## Rules
- One lookup per request. No polling, loops, scheduled runs, bulk stop sweeps or saved history.
- This is an unofficial use of the uNivUS guest feed, and NUS permission has not been confirmed. Say so the first time in a conversation. If NUS has refused, do not run it.
- Needs `inetapps.nus.edu.sg` in the allowed network domains. If the connection is refused, say so; do not route around it.

## Answer
Lead with the bus that arrives first: board in X min, arrive in Y min (clock time from the printed feed time).
Say these are NUS ETAs matched by bus plate, not a tested forecast. Walking after getting off is not included.
If nothing matches, say no direct bus could be matched. Never invent a time.
