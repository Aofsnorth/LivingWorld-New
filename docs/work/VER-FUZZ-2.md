# VER-FUZZ-2 — Differential Fuzz Fleet Shard B (Containers, Crafting, Inventory & Items)

- **Squad / Port Range:** Squad 9 (`28100-28199`, Java `28100`, Bedrock `28101`)
- **Date (UTC):** `2026-11-30T23:47:21Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Master Seed:** `20001`
- **Execution Mode:** `livingworld-only` (`--connect-existing --reuse-session --shrink --actions-per-scenario 30 --step-delay 0.0`)

## Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Executed / Passed | `250 / 250` (`100.00%`) |
| Ticks per Scenario / Total Ticks | `5,000` / `1,250,000` |
| Total Actions Executed | `7,500` (`container`: 1,325, `item_use`: 488, `hotbar_switch`: 437, `block_break_place`: 910, `movement`: 889, `sprint_sneak`: 906, `jump`: 464, `chat_commands`: 1,405, `entity_interaction`: 676) |
| Crashes / Unhandled Exceptions | `0` |
| Elapsed Wall Time | `9.84s` |

## Findings & Scope

- Zero crashes or disconnects at 30 actions/scenario across 1.25M ticks (including 2,250 container/inventory/item/hotbar actions).
- Under 200-action/scenario high-rate burst (`--step-delay 0.001`), the same sustained-burst TCP socket close observed in Shard A reproduced at scenario 10 (`seed=2868968184`); tracked via `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` and `docs/work/VER-MIN.md`.
- **Scope Disclosure:** `livingworld-only` stability pass; does not assert vanilla Java 26.3 oracle equality for container/crafting state.
