# LivingWorld-New Differential Fuzzing Report

- **Generated (UTC):** 2026-12-03T06:53:25Z
- **Mode:** `dry-run`
- **Protocol:** Java 26.3 (Protocol 777)
- **Seed:** `42`
- **Scenarios:** `5` / `5`
- **Ticks per Scenario:** `50` (Total ticks: `250`)
- **Total Actions Executed:** `80`
- **Shrink Enabled:** `True`
- **Elapsed:** `0.00s`

## Summary

| Metric | Value |
| --- | ---: |
| Scenarios Passed | 5 |
| Scenarios Failed / Divergent | 0 |
| Regressions Saved | 0 |
| Action Categories Covered | 9 / 9 |

## Action Coverage

| Category | Count |
| --- | ---: |
| `movement` | 5 |
| `sprint_sneak` | 10 |
| `jump` | 5 |
| `block_break_place` | 10 |
| `item_use` | 5 |
| `hotbar_switch` | 5 |
| `container` | 15 |
| `chat_commands` | 20 |
| `entity_interaction` | 5 |

## Dry-Run Shrinker Verification

- Original steps: `16` -> Minimized steps: `2` (evaluations: `53`, verified: `True`)

## Divergences & Regressions

No crashes, disconnects, or oracle divergences detected.
