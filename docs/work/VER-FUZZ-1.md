# VER-FUZZ-1 — Differential Fuzz Fleet Shard A (Movement, Block Break/Place & Physics)

- **Squad / Port Range:** Squad 9 (`28000-28099`, Java `28000`, Bedrock `28001`)
- **Date (UTC):** `2026-11-30T23:47:21Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Oracle Reference:** `.cache/mc-26.3/server.jar` (Java 26.3 / Protocol 777, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Master Seed:** `10001`
- **Execution Mode:** `livingworld-only` (`--connect-existing --reuse-session --shrink --actions-per-scenario 30 --step-delay 0.0`)

## Quantitative Results

| Metric | Value |
| --- | ---: |
| Scenarios Executed / Passed | `250 / 250` (`100.00%`) |
| Ticks per Scenario / Total Ticks | `5,000` / `1,250,000` |
| Total Actions Executed | `7,500` (`movement`: 869, `sprint_sneak`: 901, `jump`: 451, `block_break_place`: 924, `item_use`: 468, `hotbar_switch`: 459, `container`: 1,357, `chat_commands`: 1,429, `entity_interaction`: 642) |
| Crashes / Unhandled Exceptions | `0` |
| Elapsed Wall Time | `10.01s` |

## Findings & Interface Change Requests (ICRs)

1. **Sustained 200-Action Burst Disconnect (Minimized by VER-MIN):** During the initial 200-action/scenario high-rate burst run (`--step-delay 0.001`), LivingWorld closed the TCP socket unexpectedly on scenario 9 (`seed=1025837456`). Delta-debugging minimized it from `200 -> 1` step (`sprint` + 25 ticks) in 8 evaluations; saved as `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json`.
2. **ICR-FUZZ-01 (`tools/difftest/fuzzer.py` — outside Squad 9 owned paths):** `fuzzer.py:860` launches `[args.lw_bin]` without passing `--config` or `--no-tui`, ignoring `--lw-port` when auto-launching `livingworld.exe`. Workaround used: isolated `config.yml` per shard + `--connect-existing`.
3. **Scope Disclosure:** `livingworld-only` mode verifies crash/disconnect stability across 1.25M ticks, not oracle byte-equality. Oracle differential fuzzing is tracked under `VER-MIN` (`docs/work/VER-MIN.md`).
