# LivingWorld-New — VP-WAVE-2 Master Roster (100 Subagents · 12 Tabs · 4 Pro Accounts)

- **Repo**: `D:\LivingWorld-New` (baseline HEAD `3fee7e9` — `docs(readme): sync wave 104i status`)
- **Targets**:
  - **Java Edition `26.3`** (Protocol `777`, DataVersion `5023`, DP `121.0`, RP `97.1`, official `.cache/mc-26.3/versions/26.3/server-26.3.jar`)
  - **Bedrock Edition `26.66`** (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`)
- **Multi-Account Packing**: `25 subagents / Pro account` (STRICTLY PRO ONLY — Free accounts forbidden), pattern `[10, 10, 5]` × 4 accounts = **12 tabs, 100 subagents**.
- **Pre-Wave Verified Baseline (Prime Orchestrator)**:
  - Fixed duplicate `player::MAX_FROZEN_TICKS` in `src/entity/player/types.goose:96`.
  - Cleaned **ALL 76 redundant `as` cast warnings across 21 `.goose` files** (zero-warning baseline!). **Workers MUST NOT introduce any new redundant `as` casts.**
  - Regenerated `tools/codegen/generated_module_index.json` (`519 .goose files, sha256=0679fb955a48`, `--check` exit 0).
  - Updated `tests/test_bedrock_dimension.goose:233` (`oy == 40.0` matching `VP-WS03` Overworld Y clamp `[-63..318]`).
  - Created shared header `src/native/lw_outbuf.h` (32-byte 4-field `lw_outbuf` ABI for `PF08-01`). **READ-ONLY for workers — do not edit `lw_outbuf.h`.**
  - `goose check livingworld.goose && goose check tests/run_tests.goose` → **EXIT 0** (redundant cast warnings remain).
  - `goose build -o .cache/lw_prime_check.exe livingworld.goose` → **PASS** (`8,485,376` bytes).
  - Static gates (`check_deps.py`, `check_governance.py`, `wp_status.py --check-ownership`) → **ALL PASS**.
  - `py -X utf8 -u tools/cli/run_ci.py --only-py-tests` → **EXIT 0 (PASS)**.
  - Live Java `26.3` oracle `core_scenarios.json` (`.cache/vp_w2_core_pre.json`): improved from **`5/10` (54 diffs)** → **`7/10` 0-diff (59 diffs)**! `furnace_open_and_smelt` and `chest_open_and_sync` now **0 diff**. Remaining 3 scenarios (`anvil_combine` 25, `zombie_vs_player` 20, `crop_growth_ticks` 14) show `block[7,56..60,4]` fluid carryover (`90/92/93`) from `lava_and_water_cobblestone` scenario isolation.

## Mandatory Global Worker Rules
1. **NO CONCURRENT BUILDS/SERVERS/GIT PUSH**: NEVER run `goose build`, `goose run`, `goose test`, `server.jar`, `run_ci.py`, `git commit`, or `git push` in worker tabs/subagents! Build/test/oracle/benchmark/commit/push execution belongs **exclusively** to Prime Orchestrator after all 12 tabs finish.
6. **ZERO COMPILER WARNINGS**: Do NOT write redundant `as f64/i64/i32/f32/u64/u8` casts where Goose widens implicitly (all 76 pre-existing redundant casts were already cleaned by Prime Orchestrator).
2. **PYTHON COMMAND ON WINDOWS**: Always use `py -X utf8 -u` (never bare `python`). Keep `-c` single-line or run a `.py` file.
3. **STRICT DISJOINT OWNERSHIP**: Edit **ONLY** the files assigned to your subagent slot. If a file path in the roster does not match the exact filename on disk, verify with `glob` inside your subsystem first; do NOT edit files owned by another tab/subagent. Record cross-file needs as an ICR note in your report instead.
4. **HONEST REPORTING (5-TIER T0–T4 RUBRIC)**: Never fabricate runtime/oracle test numbers or claim 1:1 parity while external blockers (`RSK-01` BDS Xbox Live/PlayFab token, `RSK-02` upstream `steel_bridge.dll` 99.6833% Overworld, manual GUI sign-off, 3rd-party crypto review) remain.
5. **COMPLETION CALLBACK**: When a tab's assigned subagents finish, the tab lead MUST call `send_to_orchestrator` with `worker_name`, `status`, `summary`, edited file list, ICRs, and any blockers.

---

## Account 1 (25 Subagents: `[10, 10, 5]`)

### Tab 1 — `VP-W2-T01-Wave1Close` (`10` subagents)
Finish the remaining 9 missing `VP-WAVE-1` WPs → `100/100` + `VP-QA10` Wave 2 addendum.
| Slot | WP | Owned Paths | Key Scope |
|---|---|---|---|
| S01 | `VP-MB01` | `src/entity/mob/lifecycle.goose`, `src/entity/mob/vanilla_registry.goose`, `docs/work/VP-MB01.md` | Mob lifecycle/registry audit & fixes + clean redundant casts in `lifecycle.goose` |
| S02 | `VP-MB04` | `src/entity/piglin.goose`, `src/entity/boss/end_mobs.goose`, `docs/work/VP-MB04.md` | Piglin bartering/aggro & End mobs audit & fixes |
| S03 | `VP-PL08` | `src/command/handlers/admin*.goose`, `src/gameplay/permission/**`, `docs/work/VP-PL08.md` | Admin commands & permission levels audit & fixes |
| S04 | `VP-PL09` | `src/command/handlers/player_meta*.goose`, `src/command/data/advancement*.goose`, `src/command/state/advancement*.goose`, `docs/work/VP-PL09.md` | Scoreboard/advancement audit, fix `OD-05` advancement reward XP on `/give`, clean casts in `player_meta_score.goose` |
| S05 | `VP-FX09` | `src/protocol/java_packets/damage_feedback.goose`, `src/protocol/java_packets/entities.goose`, `docs/work/VP-FX09.md` | Particle/animation/damage feedback packet encoders audit & fixes |
| S06 | `VP-QA09` | `docs/work/VP-QA09.md` (read-only code audit) | Audit per `docs/work/VP-MASTER-ROSTER.md` |
| S07 | `VP-PF02` | `docs/work/VP-PF02.md` (read-only code audit) | Audit per `docs/work/VP-MASTER-ROSTER.md` |
| S08 | `VP-PF06` | `docs/work/VP-PF06.md` (read-only code audit) | Audit per `docs/work/VP-MASTER-ROSTER.md` |
| S09 | `VP-PF07` | `docs/work/VP-PF07.md` (read-only code audit) | Audit per `docs/work/VP-MASTER-ROSTER.md` |
| S10 | `VP-QA10R` | `docs/work/VP-QA10-W2-ADDENDUM.md` (read-only audit) | Compare `.cache/vp_w1_core.json` (5/10) vs `.cache/vp_w2_core_pre.json` (7/10), refresh P0/P1 & G1–G7 matrix |

### Tab 2 — `VP-W2-T02-SecCI` (`10` subagents)
Fix `PF08-01..12` native C/crypto security issues (`docs/work/VP-PF08.md`) & `VP-PF09` CI/release workflows (`docs/work/VP-PF09.md`).
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S11 | `PF08-01/09` | `src/native/lw_png.c` | `#include "lw_outbuf.h"`, remove duplicate 24B struct, `lw_outbuf raw = {NULL,0,0,0}`, strict PNG CRC/Adler validation |
| S12 | `PF08-01/02/11` | `src/native/lw_net.c` | `#include "lw_outbuf.h"`, remove inline `lw_outbuf` typedef, zero-init all `lw_outbuf ob = {0}` before early returns (`~279,837,986,996,1007,1043`), integer overflow guards |
| S13 | `PF08-03` | `src/native/lw_crypto_asym.c` | Constant-time RSA `bn_mod_exp` & `bn_mod_2n` (no secret-dependent branches/loops) |
| S14 | `PF08-04` | `src/native/lw_net_transport.c` | Add `data.len < 0` guard in `lw_sha256_hex` (`~1063-1083`) + NULL guards (`~285-290,408,697,1013`) |
| S15 | `PF08-05` | `src/native/lw_net_console_http.c` | WinHTTP redirect hardening, OOM checks, thread-safe `job_id` counter |
| S16 | `PF08-08/12` | `src/native/lw_dtls_crypto.c`, `src/native/lw_dtls_x509.c`, `src/protocol/bedrock/nethernet/dtls_crypto.goose` | `lw_random_bytes` error propagation, GCM AAD length cap, P-384 `pub96` on-curve check |
| S17 | `PF08-10` | `src/native/lw_crypto.c` | Strict base64url alphabet & padding checks |
| S18 | `PF08-07` | `src/core/auth/bedrock.goose` | Enforce JWT `nbf`/`exp` + reject empty root key pinning |
| S19 | `VP-PF09` CI | `.github/workflows/release.yml`, `.github/workflows/ci.yml` | Fix `tools/cli/packconvert.goose` & `tools/cli/worldstat.goose`; add `setup-python`, Mojang cache, `.exe` smoke, TinyCC exit codes (`134`,`138`,`0xC0000005`) |
| S20 | `VP-PF09` CLI | `tools/cli/run_ci.py`, `tools/codegen/gen_bedrock_cooldown_pack.py`, `tools/cli/build_tick_agent.py`, `tests/test_crypto_native.py` (if present) | Enable skipped `run_ci.py` checks per `docs/work/VP-PF09.md` |

### Tab 3 — `VP-W2-T03-PlanAudit` (`5` subagents)
Full completion audit of all other `plan/*.md` files + `docs/OWNERSHIP.md` repair.
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S21 | Plan Audit | `docs/work/PLAN-AUDIT-ADD-AGENTS.md` | Verify `plan/Add-Agents.md` (Constitution V2.1 10-item rubric, `MIGRATION_MAP.md`, `check_governance.py`, eval harness) |
| S22 | Plan Audit | `docs/work/PLAN-AUDIT-CRYPTO-CHANGER.md` | Verify `plan/Crypto-Changer.md` (`CRYPTO-01..06`, `mbedtls` gap, `lw_crypto_backend.h`, KATs, sanitizers) |
| S23 | Plan Audit | `docs/work/PLAN-AUDIT-MASTER-PROMPT.md` | Verify `plan/Master-Prompt.md` (M0–M10, `src/plugin/`, `tools/hosts/`, ABI v1 IPC vs native runtime adapters) |
| S24 | Plan Audit | `docs/work/PLAN-AUDIT-BUG-HUNTER.md` | Read-only audit & phased execution blueprint for `plan/Bug-Hunter.md` (to run strictly AFTER `Vanilla-Parity.md`) |
| S25 | Ownership Fix | `docs/OWNERSHIP.md` | Register `src/world/worldgen/{biome,end,surface}.goose` & `src/native/lw_outbuf.h`, fix 11 malformed 4-column rows, refresh counts |

---

## Account 2 (25 Subagents: `[10, 10, 5]`)

### Tab 4 — `VP-W2-T04-ProtoJava` (`10` subagents)
Java `26.3` protocol/packets/containers + atomic `ICR-VP-PL10-01..02` metadata shift.
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S26 | `HO-NET01-AUTH` | `src/protocol/java/handshake.goose`, `src/protocol/java/types.goose`, `src/protocol/java/poll.goose` | Online-mode RSA/AES-CFB8 + `verify_mojang_has_joined` wiring per `VP-NET01.md` |
| S27 | `VP-PF05` | `src/protocol/java/transport_io.goose` | `tx_append` (`~236`) set `c.tx_error = true` on overflow; align `RX_BUF_CAP` 32773 vs 32768 |
| S28 | Codec | `src/protocol/java/decoders.goose`, `src/protocol/java/codec.goose` | Strict UTF-8 & VarInt bounds per `VP-NET03.md` |
| S29 | Chunks | `src/protocol/java_packets/chunks.goose` | Dimension skylight mask parity |
| S30 | Respawn/WB | `src/protocol/java/play_state.goose`, `src/command/handlers/world.goose` | `immediate_respawn`, worldborder `warning_time * 20` per `ICR-VP-PL06` |
| S31 | `ICR-VP-PL10` | `src/protocol/java/constants.goose`, `src/protocol/java_packets/entity_meta.goose`, `tests/test_area08_mobs.goose` | **ATOMIC**: `AgeableMob.AGE_LOCKED = 17` → `META_INDEX_{HORSE_FLAGS,SHEEP_WOOL,TAMEABLE_FLAGS} = 18` + update `test_area08_mobs.goose:1488,1495,1501` |
| S32 | Containers | `src/protocol/java/play_actions_containers.goose` | Offhand shield & container parity |
| S33 | Slots | `src/protocol/java/play_actions_container_workstations.goose`, `src/protocol/java/play_actions_slots.goose` | Shulker nesting guard, `PICKUP_ALL`, `OD-04` |
| S34 | Place/Interact | `src/protocol/java/play_world_place.goose`, `src/protocol/java/play_world_interact.goose` | Spawn protection, `straw_bed` chat, `OD-04` |
| S35 | Enchant Cap | `src/protocol/java/play_actions_enchant.goose` | Raise `g_player_enchant_seeds[256]` `>= 300` (`VP-PF03`) |

### Tab 5 — `VP-W2-T05-ProtoBedrock` (`10` subagents)
Bedrock `26.66` protocol, NetherNet/DTLS/SCTP P0 stack frame elimination, layer-1 waterlogging, effects.
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S36 | `P1-04` | `src/protocol/bedrock/handshake.goose` | `pending_disconnect` flush before drop |
| S37 | `VP-PF03` P0 | `src/protocol/bedrock/types.goose` | Eliminate `3.03 MiB` stack frame in `ensure_peer_buffers()` (`~214-219`, `PeerRetx{}`) |
| S38 | `VP-PF03` P0 | `src/protocol/bedrock/nethernet/dtls.goose` | Eliminate `~534 KiB` stack frame in `dtls_reset_slot()` (`~151-158`, drop `dummy = SctpAssoc{}`) |
| S39 | `VP-PF05` | `src/protocol/bedrock/nethernet/sctp.goose`, `src/protocol/bedrock/nethernet/sctp_chunks.goose` | Random cookie generation & raise `SCTP_RETX_SLOTS` 128 → 256 |
| S40 | DTLS Handshake | `src/protocol/bedrock/nethernet/dtls_handshake.goose` | Verify zero casts + cert verify hardening |
| S41 | `VP-PF05` | `src/protocol/bedrock/session.goose`, `src/protocol/bedrock/poll.goose` | Fix `sess_batch_push_*` double-compression & ACK range merge |
| S42 | `HO-NET07-NET08` | `src/protocol/bedrock/chunks_block_actors.goose`, `src/protocol/bedrock/subchunk_enc.goose`, `src/protocol/bedrock_packets/handshake.goose` | Layer-1 waterlogging, `pal_len==0` guard, `StartGame` floor |
| S43 | Crossplay Blk | `src/protocol/crossplay/blocks.goose`, `src/protocol/crossplay/blockconv.goose` | Layer-1 waterlog emission (`VP-NET07.md`) |
| S44 | `P1-01` Effects | `src/server/sync_player_state.goose`, `src/protocol/bedrock_packets/entities_effects.goose` | Effect `MODIFY=2` refresh via **local side-table** (DO NOT touch `player/types.goose`!), Bedrock effect IDs `33..39` + Absorption |
| S45 | Bedrock Aux | `src/protocol/bedrock/cooldown_hud.goose`, `src/skinbridge/cache.goose`, `src/protocol/bedrock_packets/raknet.goose`, `src/protocol/bedrock_packets/entities_stack_req.goose` | Parity audit & fixes per `VP-NET06/09` |

### Tab 6 — `VP-W2-T06-PlayerRespawn` (`5` subagents)
Player state, respawn (`ICR-VP-PL06`), vitals & pose hitbox (`ICR-PL02`), movement casts.
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S46 | `ICR-VP-PL06` | `src/entity/player/types.goose`, `src/entity/player/effects.goose` | Add `respawn_forced`, `respawn_angle`, `time_since_rest`; audit duplicate inline skin arrays (`VP-PF03`) |
| S47 | `ICR-VP-PL06` | `src/server/tick_players.goose`, `src/protocol/java/transport_damage.goose` | `keepInventory` death item drops & XP drop parity |
| S48 | `ICR-PL02` | `src/entity/player/vitals.goose`, `src/entity/player/vitals_spawn.goose`, `src/entity/player/vitals_damage.goose` | Redundant casts, `sleep_ticks <= 100`, unified pose hitbox & eye height |
| S49 | Move/Respawn | `src/protocol/java/play_world_move.goose`, `src/protocol/bedrock/play_movement.goose` | Redundant casts + Bedrock `resolve_respawn_point` |
| S50 | `/spawnpoint` | `src/command/handlers/player_inv.goose` | `/spawnpoint` angle & forced flag parity |

---

## Account 3 (25 Subagents: `[10, 10, 5]`)

### Tab 7 — `VP-W2-T07-WorldRedstone` (`10` subagents)
Redstone (`VP-BP06/07`), time/weather (`VP-WS02`), doors, fire (`OD-07`), Mending (`VP-CI09`), workstations (`VP-CI06`).
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S51 | `VP-BP06` | `src/world/redstone/propagate.goose` | QC air-gap wakeup + remove hot-path local `u8[>..]` allocs |
| S52 | `VP-BP06` | `src/world/redstone/power_wire.goose` | Step-up wire guard |
| S53 | `VP-BP06` | `src/world/redstone/interact.goose` | Dot↔cross wire toggle parity |
| S54 | `VP-BP07` | `src/world/redstone/components.goose`, `src/world/redstone/ticks.goose` | `sculk_sensor` & `crafter` comparator parity |
| S55 | `VP-WS02` | `src/world/world/tick.goose` | Fix monotonic `w.daytime` wrap bug (`~115-120`) |
| S56 | `VP-WS02` | `src/world/weather.goose` | `rain_level > 0.2` parity |
| S57 | `VP-PF03` | `src/world/blocks/functional_doors.goose` (glob if moved) | Hot-path buffer hoist + door double-block parity |
| S58 | `OD-07` | `src/world/fire_tick.goose`, `src/world/fire.goose` (glob exact path) | Fire spread & extinguish parity |
| S59 | `VP-CI09` | `src/gameplay/experience.goose`, `src/protocol/java_packets/entities_drops.goose` | Odd-durability Mending `repaired / 2` parity |
| S60 | `VP-CI06` | `src/gameplay/workstations.goose` (glob exact path) | `stonecutter` recipe parity |

### Tab 8 — `VP-W2-T08-WorldgenPersist` (`10` subagents)
SteelMC native bridge (`VP-PF04`, `PF08-06`), 193.5 KiB stack frame hoist (`VP-PF03`), worldgen modules, persistence (`VP-WS06`).
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S61 | `VP-PF04`/`PF08-06` | `src/native/lw_steel_bridge.c` | Replace Win32 busy-wait spinlock with `SRWLOCK`, move `lw_steel_decode_swg1` to async worker, FNV-1a palette cache, opaque handle table, safe DLL load flags |
| S62 | `VP-PF03/04` P0 | `src/world/async_gen.goose`, `src/world/worldgen/overworld.goose` | Hoist `193.5 KiB` / `195.6 KiB` buffers off stack; poll before zeroing |
| S63 | Casts/WG | `src/world/worldgen/density.goose` | Redundant cast cleanup + audit |
| S64 | Casts/WG | `src/world/worldgen/carver.goose` | Redundant cast cleanup + audit |
| S65 | WG | `src/world/worldgen/surface.goose`, `src/world/worldgen/climate.goose` | Surface/climate parity audit & fixes |
| S66 | WG | `src/world/worldgen/end.goose`, `src/world/worldgen/nether_end.goose`, `src/world/worldgen/structures.goose` | End/Nether/structure parity audit & fixes |
| S67 | WG | `src/world/worldgen/pipeline.goose`, `src/world/worldgen/features.goose` | Pipeline/features audit & fixes |
| S68 | Persist | `src/world/persistence/chunks.goose`, `src/world/tickets.goose` | Redundant cast cleanup + chunk persistence parity |
| S69 | `VP-WS06` | `src/world/persistence/meta.goose`, `src/world/persistence_upgrade.goose`, `src/entity/player/persistence.goose` | DataVersion `5023` & upgrade integrity |
| S70 | Convert | `src/world/convert.goose`, `src/world/convert_bedrock.goose` | World converter parity audit |

### Tab 9 — `VP-W2-T09-MobsBossAI` (`5` subagents)
Boss/raid integration (`HO-MB07-SERVER`), cramming & `g_breed_mate_idx` (`ICR-PL02`, `VP-PF03`), mob spawn/despawn.
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S71 | `HO-MB07-SERVER` | `src/server/tick_boss_raid.goose` | Wire lines `~197,233` per `docs/work/VP-MB07.md` |
| S72 | `ICR-PL02`/`PF03` | `src/entity/mob/brain*.goose` | Entity cramming `24`/`6.0` HP + raise `g_breed_mate_idx[256]` `>= 300` |
| S73 | `VP-MB08` | `src/entity/mob/types.goose`, `src/entity/mob/physics.goose` | `SPAWN_CAT_*`, `>600` ticks, `64`m despawn, `Body.height` |
| S74 | Casts | `src/entity/mobspawn.goose` | Verify zero casts + spawn cap parity |
| S75 | Server Tick | `src/server/tick_world.goose`, `src/server/server_loop.goose` | `do_mob_spawning` gamerule + player cramming |

---

## Account 4 (25 Subagents: `[10, 10, 5]`)

### Tab 10 — `VP-W2-T10-DifftestBench` (`10` subagents)
Difftest harness (`VP-QA03/04/05`), fluid carryover isolation (`block[7,56..60,4]` in `vp_w2_core_pre.json`), fuzzer, Bedrock bot, coverage, benchmarks (`VP-PF01`).
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S76 | `VP-QA04` | `tools/difftest/difftest_core.py` | Wire shared core helpers cleanly |
| S77 | `VP-QA04` | `tools/difftest/damage_feedback.py`, `tools/difftest/test_damage_metadata.py` | Sound/SetHealth/multi-field metadata/`--damage-types` |
| S78 | `VP-QA03` | `tools/difftest/difftest.py` | Ensure clean world/region cleanup between scenarios so fluid flow (`lava_and_water_cobblestone` at `x=7,y=56..60,z=4`) never pollutes subsequent scenarios |
| S79 | `VP-QA05` | `tools/difftest/fuzzer.py` | Log capture, auto-restart, `isolate_state=True`, crash signature, mutations |
| S80 | `VP-QA05` | `tools/difftest/test_fuzzer.py` | Unit tests matching `fuzzer.py` improvements |
| S81 | `VP-QA04` | `tools/difftest/bedrock_bot.py` | Health/food/sound/animate packet handling |
| S82 | `VP-QA03` | `tools/difftest/coverage_report.py`, `tools/difftest/runtime_coverage.py` | Split strict 5-tier T0–T4 counts |
| S83 | Scenarios | `tools/difftest/scenarios/core_scenarios.json`, `tools/difftest/scenarios/player_damage_feedback.json` | Add cleanup/drain or disjoint bounds for `lava_and_water_cobblestone` vs `anvil_combine`/`zombie_vs_player`/`crop_growth_ticks` |
| S84 | `VP-PF01` | `tools/bench/bench_mspt.py` | A/B/B/A interleaving, dispersion stats, 0-bot `--run-oracle` |
| S85 | `VP-PF01` | `tools/bench/bench_soak.py`, `tools/bench/bench_bedrock_*.py`, `tools/bench/extension_overhead_bench.py` | Add warmup ticks & reporting consistency |

### Tab 11 — `VP-W2-T11-GooseTests` (`10` subagents)
Expand Goose unit & `VP-QA08` persistence/fault tests. **STRICTLY EXCLUDES `tests/test_area08_mobs.goose` (owned by Tab 4 `S31`).**
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S86 | `VP-QA08` | `tests/test_area12_ws4_java_save.goose` | Java save/load + truncated/corrupt fault tests |
| S87 | `VP-QA08` | `tests/test_area12_ws6_nbt_persistence.goose` | DataVersion `5023` + NBT persistence fault tests |
| S88 | Tests | `tests/test_entity.goose` | Cramming (`24`/`6.0` HP) & pose hitbox/eye-height tests |
| S89 | Tests | `tests/test_area12_ws1_time_weather.goose` | Monotonic `daytime` & `rain_level > 0.2` tests |
| S90 | Tests | `tests/test_area05_redstone.goose` | Step-up wire, QC air-gap, dot↔cross, sculk/crafter tests |
| S91 | Tests | `tests/test_area01_java_protocol.goose` | `tx_error`, VarInt/UTF-8 bounds, skylight mask tests |
| S92 | Tests | `tests/test_area02_bedrock_protocol.goose` | `pending_disconnect`, layer-1 waterlog, SCTP retx tests |
| S93 | Tests | `tests/test_area10_player.goose` | `keepInventory` drops/XP, `respawn_forced`/`angle`, `sleep_ticks <= 100` |
| S94 | Tests | `tests/test_area14_crossplay.goose` | Effect `MODIFY=2`, IDs `33..39`, Absorption, layer-1 |
| S95 | Tests | `tests/test_area07_items.goose` | Odd-durability Mending `repaired / 2`, `stonecutter`, shulker nesting |

### Tab 12 — `VP-W2-T12-WarnDocs` (`5` subagents)
Redundant cast cleanup, hot-path buffer hoisting, and docs sync (`bench/RESULTS.md` restoration).
| Slot | Task | Owned Paths | Key Scope |
|---|---|---|---|
| S96 | Casts #1 | `src/entity/mob/passive_taming.goose`, `src/entity/boss/dragon.goose`, `src/gameplay/enchant/table.goose`, `src/entity/vehicle/minecart_rails.goose`, `src/entity/combat_sim/explosions_core.goose` | Verify zero redundant `as` casts (baseline 76 already cleaned by Prime) + check any remaining |
| S97 | Casts #2 | `src/protocol/crossplay/entities.goose`, `src/gameplay/anticheat/checks.goose`, `src/command/engine/dispatch_execute.goose`, `src/gameplay/combat/damage.goose`, `src/entity/player/effects_registry.goose`, `src/world/light/incremental.goose` | Verify zero redundant casts + hoist scratch buffer in `src/protocol/crossplay/entities.goose` |
| S98 | Hot Allocs | `src/world/blocks/support_predicates.goose`, `src/world/blocks.goose`, `src/world/crack_support.goose` (glob exact paths) | Eliminate hot-path local `u8[>..]` allocations (`VP-PF03`) |
| S99 | Docs #1 | `docs/PROGRESS.md`, `docs/BLOCKERS.md`, `docs/RISK_REGISTER.md`, `docs/CODEBASE_HEALTH.md`, `docs/PARITY.md` | Sync honest status (`VP-WAVE-1` + `VP-WAVE-2` in-flight; keep post-wave verify markers honest) |
| S100 | Docs #2 | `README.md`, `docs/PERF_LOG.md`, `bench/RESULTS.md` | Sync README & restore `bench/RESULTS.md` referencing `VP-PF01`/`VP-PF10` baseline |
