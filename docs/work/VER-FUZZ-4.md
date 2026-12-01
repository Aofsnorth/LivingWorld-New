# VER-FUZZ-4 — Differential Fuzz Fleet Shard D (Redstone, World Systems, Commands & Crossplay)

- **Squad / Port Range:** Squad 9 (`28300-28399`, Java `28300`, Bedrock `28301`)
- **Date (UTC):** `2026-11-30T23:47:21Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Master Seed:** `40001`
- **Execution Mode:** `livingworld-only` (`--connect-existing --reuse-session --shrink --actions-per-scenario 30 --step-delay 0.0`)

## Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Executed / Passed | `250 / 250` (`100.00%`) |
| Ticks per Scenario / Total Ticks | `5,000` / `1,250,000` |
| Total Actions Executed | `7,500` (`chat_commands`: 1,420, `container`: 1,394, `block_break_place`: 907, `movement`: 856, `sprint_sneak`: 923, `jump`: 447, `item_use`: 440, `hotbar_switch`: 450, `entity_interaction`: 663) |
| Crashes / Unhandled Exceptions | `0` |
| Elapsed Wall Time | `9.99s` |

## Findings & Scope

- Zero crashes or disconnects across 250 scenarios / 1.25M ticks including 1,420 command invocations and 907 block interactions.
- Under 200-action/scenario high-rate burst (`--step-delay 0.001`), the sustained-burst socket close reproduced at scenario 10 (`seed=2686403140`); tracked in `docs/work/VER-MIN.md`.
- **Scope Disclosure:** `livingworld-only` stability pass; full oracle differential verification for redstone/world-systems/crossplay requires per-tick oracle harness fixes (see `docs/work/VER-MIN.md`).
