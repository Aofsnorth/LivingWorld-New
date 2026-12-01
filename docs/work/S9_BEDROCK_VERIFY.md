# S9-BEDROCK-VERIFY — Bedrock 26.66 (2225) Stats & Oracle/CLI Test Closure

- **Squad / Port Range:** Squad 9 (`28800-28899`)
- **Date (UTC):** `2026-12-01T01:49:10Z`
- **Candidate Binary:** `livingworld.exe` (`ae2416e`, `5,400,576` B, SHA-256 `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384`)

## Verified Results
- **`tools/difftest/bedrock_stats.py` (ports `28800/28801`):** **`1,100 / 1,100` (`100.000%`)**, Wilson 95% CI `[99.652%, 100.000%]` in `20.53s` (Suite 1 MOTD `250/250`, Suite 2 RakNet Play `120/120`, Suite 3 NetherNet HTTP/SDP `150/150`, Suite 4 STUN/DTLS/SCTP `180/180`, Suite 5 Schema/Registry `400/400`).
- **`tools/oracle` unit tests:** **`22 / 22` PASS** (`22.96s`).
- **`tools/cli` unit tests:** **`6 / 6` PASS** (`0.10s`).
- **`tools/cli/check_deps.py`:** **PASS** (`256` `.goose` files, `1,368` internal import edges, `0` violations, `0` cycles).
- **BDS Scope Disclosure:** Updated `docs/BEDROCK_STATS_REPORT.md` to explicitly separate LivingWorld-local protocol `2225` / schema equivalence from the blocked official BDS `1.26.66.1` authenticated NetherNet gameplay oracle (`docs/BLOCKERS.md`).
