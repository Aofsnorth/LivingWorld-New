# Wave 7 Tab 1 — ICRs & Parity (`W7-Tab1-ICRs-Parity`)

**Baseline:** `main @ da7fa18`  
**Targets:** Java `26.3` (protocol `777`, data version `5023`, data pack `121.0`) & Bedrock `26.66` (`1.26.66`, protocol `2225`)  
**Execution:** 10/10 disjoint WPs completed in 2 throttled batches of 5, isolated worktrees (`D:\LivingWorld-New\.cache\wt_w7\W7-ICR-01..10`), all 5 Goose gates + `tools/cli/check_deps.py` PASS (0 errors, 0 warnings), all 10 queued in `tools/cli/merge_queue.py`.

## Summary Table

| WP | Branch | Commit | Verification / Parity Result | Open ICRs (Unowned Paths) |
| --- | --- | --- | --- | --- |
| **W7-ICR-01** | `wp/w7-icr-01` | `d7327d4` | `ICR-W6-01B` brewing stand `SetContainerContent`/`SetContainerData` on open; `containers` matches Vanilla (`{"0": 46, "1": 41}`); scratch proof **1 -> 0 diffs** vs live Java 26.3 | `ICR-W7-01A`: strip `[...]` item components in `src/command/cmd_player_inv.goose` (lines 47, 61) |
| **W7-ICR-02** | `wp/w7-icr-02` | `8f243e7` | Fixed `test_area06_containers.goose` anvil pure-rename 39-cap test; wired into `run_ci.py` (**54/54 CI PASS**); wired `close_open_barrel_for_conn` on `SB_PLAY_CONTAINER_CLOSE` | `ICR-W7-02-A`: call `close_open_barrel_for_conn` + reset `open_window_id` on disconnect in `src/protocol/java/poll.goose` |
| **W7-ICR-03** | `wp/w7-icr-03` | `93f9271` | Reproduced 2 diffs in `respawn_lifecycle_fixture.py --compare`; `transport.goose` is an 8-line facade; located exact emission line | ICR in `docs/work/W7-ICR-03.md`: remove unconditional `rotate_head` at `src/protocol/java/respawn.goose:126` (**2 -> 0 diffs**) |
| **W7-ICR-04** | `wp/w7-icr-04` | `71910c6` | Fixed `slope_distance_bfs` water-below-lava hole in `src/world/fluid_flow.goose` (**0 lava diffs** in `bp2_fluids.json`); `bp11_devices.json` 7/8 PASS (0 redstone/device diffs) | `ICR-W7-ICR-04-01`: unconditional `send_use_item_on_resync` in `src/protocol/java/play_world_interact.goose` (closes `bp11_devices` to 8/8); `02` (`bp2_fluids.json` `mob_griefing false`); `03` (`fluid_state.goose` helper) |
| **W7-ICR-05** | `wp/w7-icr-05` | `5af1d24` | Fixed empty-hand `UseItemOn` block resync in `src/protocol/java/play_world.goose`; aligned-spawn live probes **0 diffs** across all 4 `W6-FUZZ-01` regressions + `use_item_on_out_of_reach` 0 diffs | `ICR-W7-05-A..D`: `play_world_interact.goose`, `play_actions_combat.goose` XP orbs, `difftest.py` `container_open` + `run_java_oracle.py` `spawnRadius`, `randomticks/tick.goose` |
| **W7-ICR-06** | `wp/w7-icr-06` | `d0540b4` | Closed `ICR-W6-HYGIENE-01-1`: domain `Edition.Java` branches **8 -> 0** across `src/{core,gameplay,world,entity,command,plugin}/` | None |
| **W7-ICR-07** | `wp/w7-icr-07` | `68ae872` | Migrated all 5 owned protocol files (`java/handshake`, `bedrock/{handshake,play_commands,session_spawn}`, `crossplay/players`) to pooled `Manager.skins[skin_slot]`; `types.goose` untouched | `ICR-01`: migrate `src/protocol/java_packets/entity_spawn.goose:32-38`; `ICR-02`: call `release_skin_slot` on disconnect in `java/{poll,transport_vitals}` & `bedrock/{poll,session}` before dropping legacy fields |
| **W7-ICR-08** | `wp/w7-icr-08` | `e7c4854` | Implemented `WP-WG-ABANDONED-CAMP-FALLBACK` pure-Goose single-chunk `abandoned_camp` in `src/world/terrain/structures_overworld.goose`; `tests/test_area03_worldgen.goose` **PASS 100%** | `ICR-1` (`src/world/terrain.goose` re-export), `ICR-2` (`src/world/terrain/overworld.goose:266` call), `ICR-3` (`gen_indexes.py --write` for `generated_module_index.json`) |
| **W7-ICR-09** | `wp/w7-icr-09` | `c6501f7` | Synced `snowy` dirt on snow random ticks/melt (`randomticks/{helpers,tick}.goose`) & cane/cactus column pop on fall/land (`falling.goose`); `bp4_bp5_crops` **50 -> 37 diffs**, `bp6_env_randomticks` `block[8,-61,20]` snowy diff closed | ICRs: `set_block_dim` `updateShape` in `src/world/world/blocks.goose`, pre-populated `ops.json` in `tools/oracle/run_java_oracle.py` |
| **W7-ICR-10** | `wp/w7-icr-10` | `8d1d952` | Closed `ICR-W6-COV-01-01`: updated `test_runtime_coverage.py:239` `level_particles` to 53-byte MC 26.3 layout + added paired & fail-closed unit tests for all 10 registry decoders (**44/44 Python unittest PASS**) | None |

## Gate Verification
- Every WP passed all 5 Goose gates (`goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build`) with 0 errors and 0 warnings, plus `python -X utf8 tools/cli/check_deps.py` (0 violations, 0 cycles).
- Full per-WP evidence, trace hashes, and exact ICR patches are recorded in `docs/work/W7-ICR-01.md` through `docs/work/W7-ICR-10.md` on their respective branches.
