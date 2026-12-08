---
name: bus-compare
description: Use when the user asks which is faster between two bus options (public bus vs NUS shuttle, or two routes), or says "fastest way of the two" / "run my saved query". Runs the sg-bus-eta and nus-bus-eta lookups once each and compares raw times.
---

# Compare bus options (raw times)

Run each lookup once, using the sg-bus-eta and nus-bus-eta skills' scripts. No polling or retries beyond what those skills allow.

## Answer format
- One small table: option, route, board in, ride, arrive in, arrive at (clock).
- Then one line: which is faster by total time (arrive in), and by how many minutes.
- Note only what affects fairness: different destinations, lookup times differing, `rough` vs `live`, NUS shuttle ETAs being plate-matched and unofficial. Keep it to a line. Do not add commentary beyond raw times unless asked.
- If a lookup fails, say which and why. Never invent a time.

## Saved query: "fastest way of the two"
1. Public bus: `Opp Haw Par Villa Stn` (16011) -> `Opp Heng Mui Keng Terr` (16061)
   `python3 sg-bus-eta/scripts/eta.py 16011 16061`
2. NUS shuttle: Opp Kent Ridge (MRT) -> TCOMS
   `python3 nus-bus-eta/scripts/eta.py <opp kent ridge code> TCOMS`
   The code for "Opp Kent Ridge" is NOT confirmed (`KR-MRT` is Kent Ridge MRT itself; `OPP-KR-MRT` returned an unexpected reply). Ask the user for the exact NUS stop code if `KR-MRT` is not what they mean, then update this file.

Compare the best (earliest arrival) from each, using the answer format above.
