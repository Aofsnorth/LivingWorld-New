# VER-FUZZ-3 — Differential Fuzz Fleet Shard C (Combat, Mobs, Effects, Damage & Respawn)

- **Squad / Port Range:** Squad 9 (`28200-28299`, Java `28200`, Bedrock `28201`)
- **Date (UTC):** `2026-11-30T23:47:21Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Master Seed:** `30001`
- **Execution Mode:** `livingworld-only` (`--connect-existing --reuse-session --shrink --actions-per-scenario 30 --step-delay 0.0`) + paired Java 26.3 oracle effect/damage check (`player_effect_feedback.json`)

## Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Executed / Passed | `250 / 250` (`100.00%`) |
| Ticks per Scenario / Total Ticks | `5,000` / `1,250,000` |
| Total Actions Executed | `7,500` (`entity_interaction`: 676, `chat_commands`: 1,390, `container`: 1,358, `movement`: 870, `sprint_sneak`: 921, `jump`: 456, `block_break_place`: 910, `item_use`: 472, `hotbar_switch`: 447) |
| Crashes / Unhandled Exceptions | `0` |
| Elapsed Wall Time | `9.88s` |

## Paired Oracle Combat/Effect Spot-Check (`player_effect_feedback.json`)

- Executed `difftest.py --mode both --use-oracle` against official Java 26.3 (`33680f5f...`) and current `livingworld.exe` (`c520eb68...`):
  - `oracle_contract_failures`: `0`
  - `expect_failures`: `0` (victim health transitions `20.0 -> 14.0 -> 18.0` match oracle on both owner and observer)
  - Strict raw wire diffs: `4` (`damage.owner`, `damage.observer`, `instant_health.owner`, `instant_health.observer` — runtime EIDs, sound seeds, system_chat echoes, periodic set_time cadence).
- **Scope Disclosure:** Focused effect/damage contracts pass, but strict raw wire parity remains open (4 diffs).
