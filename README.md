<div align="center">

# ⬢ LivingWorld *(Goose Edition)*

**Experimental Native Cross-Play Minecraft Server in [Goose](https://aardappel.github.io/goose/)**

Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) · Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`) · Native Cross-Play · Zero JVM · Zero GC

[![CI](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml/badge.svg)](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml)
[![Status: Active WIP](https://img.shields.io/badge/status-active%20WIP%20(experimental)-f59e0b?style=flat-square)](#-project-status--known-issues)
[![Developed By: AI](https://img.shields.io/badge/developed%20by-AI%20Assisted%20%2F%20AI%20Built-8b5cf6?style=flat-square)](#-ai-development-disclosure)
[![Language: Goose](https://img.shields.io/badge/language-Goose%20v2026.5-f59e0b?style=flat-square)](https://aardappel.github.io/goose/)
[![Java Edition](https://img.shields.io/badge/Java%20Edition-26.3%20(777)-22c55e?style=flat-square)](#-protocol-compatibility)
[![Bedrock Edition](https://img.shields.io/badge/Bedrock%20Edition-26.66%20(2225)-38bdf8?style=flat-square)](#-protocol-compatibility)
[![License](https://img.shields.io/badge/license-MIT-64748b?style=flat-square)](./LICENSE)

[AI Disclosure](#-ai-development-disclosure) · [Status & Known Issues](#-project-status--known-issues) · [Recent Parity Waves](#-recent-parity-waves-wave-74103) · [Wave 0–12 Highlights](#-wave-012-verified-highlights) · [RAM & Footprint](#-memory--footprint-ram-usage) · [Architecture](#-architecture) · [Quick Start](#-quick-start) · [CI & Verification](#-verification-gate--ci)

</div>

---

> ### 🤖 AI Development Disclosure
>
> **This project is developed and written by AI** (under human direction, architecture review, and live client testing by [@Aofsnorth](https://github.com/Aofsnorth)).
>
> Nearly all Goose source code, C99 FFI shims, protocol encoders/decoders, test suites, and documentation in this repository are authored by AI coding agents as an experiment in rewriting a full cross-play Minecraft server from Go into the [Goose](https://aardappel.github.io/goose/) systems programming language. Expect rough edges, evolving APIs, and active bug fixing — do **not** deploy this in production.

---

## 🚧 Project Status & Known Issues

Strict vanilla parity remains a work in progress (`0 / 46,955` strict `T4` parity certified; **`80` coding-agent subagents completed across VP Waves 1–8** — `VP-PF07`/`PF08`/`PF09`, `VP-QA09` P0s, `PLAN-AUDIT-ADD-AGENTS` Hard Veto blockers, and Wave 6–8 protocol/perf/parity fixes landed; `goose build -o livingworld.exe` `0` warnings, `check_deps` `439` files / `0` violations, `check_governance` `0` violations, `wp_status` `453/453`, `run_ci --only-static-checks` PASS, `run_ci --only-py-tests` PASS). See [oracle evidence and phase checklist](docs/PROGRESS.md), [parity matrix](docs/PARITY.md), [open blockers](docs/BLOCKERS.md), [performance log](docs/PERF_LOG.md), and [Wave-2 QA addendum](docs/work/VP-QA10-W2-ADDENDUM.md).

**Exclusive protocol targets (zero legacy compatibility):** Java Edition **`26.3`** (protocol `777`, data version `5023`, data pack `121.0`) and Bedrock Edition **`26.66`** (`1.26.66`, protocol `2225`).

| Subsystem | Current Status | Verified Notes |
| :--- | :--- | :--- |
| **Core Architecture & CI** | 🟢 Working | The 9-layer DAG enforces edition isolation (`436` `.goose` files, `2,336` edges, `450` mapped source files, `0` violations) on **Goose `v2026.5`** (`3079648`). **Wave 102** (`396e58d` / `23606da`, CI [`47576603186`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47576603186) **`7/7` PASS** across Ubuntu, Windows, and macOS — 3 consecutive `7/7` green waves since Wave 100 Centennial [`47569931390`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47569931390)); **Wave 103** (`faf3303`); crossplay hurt/fall flash fix (`b052a45`); **Wave 104A** (`a1bc6ed`, 25 protocol/codec/NBT files, `run_ci.py` **`78/78` PASS**, `goose build` `7,894,528` B); **Wave 104B** (`ae81270`, 49 world/server/test files across light, support, persistence, redstone, worldgen, terrain, and server ticks, `run_ci.py` **`78/78` PASS**, `goose build` `7,956,480` B); **Wave 104C** (`9054ebd`, 29 files `+1,066/-219` across Java play/packets, resourcepack, crossplay double chests, SNBT, redstone, and server boss/player ticks, `run_ci.py` **`78/78` PASS**, `goose build` `7,978,496` B); **Wave 104D** (`a16fb9b`, 12 files `+119/-33` across mob effect ticks/remap, teleport snapback, dim Y bounds, NBT clamp, and moss flammability, `run_ci.py` **`78/78` PASS**, `goose build` `7,979,520` B); **Wave 104E** (`7f5d31e`, 31 files `+3,347/-777` across crossplay sync/scoreboard/bossbar and Bedrock handshake/packs/play/inventory/combat/movement/NetherNet hardening, `run_ci.py` **`78/78` PASS**, `goose build` `8,067,072` B); **Wave 104F** (`de43225`, 54 files `+3,537/-1,024` across SCTP/NetherNet, player vitals, mob physics/motion, vehicles/drops/falling, crafting/enchant/experience, selectors/commands, and plugin compat security hardening, `run_ci.py` **`78/78` PASS** in `610.7s`, `goose build` `8,181,248` B in `94.6s`); **Wave 104G** (`ebf56a8`, 104 files `+4,799/-1,579` across DTLS Client Finished constant-time verification, subsystem parity/hardening, and all 78 redundant cast warning removals with `0` compiler warnings, `run_ci.py` **`78/78` PASS** in `574.7s`, `goose build` `8,322,048` B in `88.8s`); **Wave 104H** (`6188fc0`, 30 files `+497/-59`: skin URL `http://`→`https://` TLS upgrade, pre-init `ServerboundLoadingScreen` support, DTLS 48-bit sequence bounds, 11 OSS community health files, worldgen/anticheat/redstone/combat/durability/inventory/slime-chunk/spatial parity, C crypto KAT `157/157` + seq48 negative PASS, `run_ci.py` **PASS** in `577.0s`, `goose build` `8,325,632` B in `106.0s`, `0` compiler warnings); **Wave 104I** (`37be18d`, 20 files `+604/-88`: LWR2 batch save + zlib-1 + binary search, `BH-085` join/tick stall caps, `BH-017` legacy 64x32 skin mirror, parity fixes `BH-001/020/021/041/042/057/061/062/075/080/087`, `macos-latest` loopback drain fix, `run_tests.goose` + 61 standalone + 5 Python suites PASS, `goose build` `8,333,312` B in `97.5s`, `0` compiler warnings). [Current GitHub workflow runs](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml) |
| **Java Edition (`26.3`, `777`)** | 🟢 Playable | Join, rate-limited terrain streaming (Overworld + Nether/End), movement, tool attack cooldown and combat, containers and quick-move, redstone, fluids, boats, minecarts, weather, and the Locator Bar. Wave 15 live Java `26.3` run had **`45/60`** 0-diff scenarios ([Wave 15 comparison](docs/work/W15-P01.md)); Wave-2 pre-check `core_scenarios.json` improved **`5/10` → `7/10`** 0-diff (closing `OD-01` Creative snap-back; `59` remaining diffs are fluid carryover — [Wave-2 QA addendum](docs/work/VP-QA10-W2-ADDENDUM.md)). |
| **Bedrock Edition (`26.66`, `2225`)** | 🟢 Playable *(BDS auth open)* | NetherNet + RakNet v11; retail Bedrock `1.26.65` connects & spawns in-game (`fca6cb4`, `69be6f9`); `huge_mushroom_bits` mapped (`49d7972`); post-Wave-11 live verification (`4220a86`): `bedrock_stats.py` **`1,100/1,100` (`100.000%`)**, `nethernet_smoke.py` `4/4`, `bedrock_version_fixture.py` `5/5`, `bedrock_pack_lifecycle.py` `5/5`, `bedrock_hud_quarantine.py` `2/2` |
| **Cross-Play Sync** | 🟢 Playable | `35,723`-state block mapping, **`5/5`** simultaneous Java + Bedrock E2E steps PASS (`4220a86`: login, visibility, bidirectional block edits, chest/furnace sync, `/stop` persistence reload), `SkinBridge` 4.5s main-thread join stall eliminated (`996c66f`), Ely.by + Mojang + HD RGBA downscaler |
| **Performance & Memory** | 🟢 Working | Wave 19 exclusive-slot benchmark at `2d1e118` (`ebf8909`) measured **`0.0568 ms`** idle mean and **`0.7276 ms`** mean / **`0.9781 ms`** p99 with 20 bots (`0` ticks `> 50 ms`); Wave 15–16 verified `bots300` (`21.47 ms` mean), `chunkgen` (`1.43 ms` mean), and 1-hour soak PASS; Waves 5–8 landed `VP-PF07` P0/P1 leak fixes & `bench_mspt.py`/`bench_soak.py` hardening. Post-Wave-8 exclusive re-benchmark pending. [Performance log](docs/PERF_LOG.md) |
| **Resource Packs & Cooldown HUD** | 🟢 Working *(Opt-in HUD)* | Unified Java (HTTP + SHA-1) and Bedrock (pure-Goose STORED ZIP / `.mcpack` + Protocol `2225` handshake) serving; opt-in BossEvent cooldown HUD **v2.5.0** (`gen_bedrock_cooldown_pack.py --boss --download`, distinct UUID, Java-styled crosshair alpha; retail visual alignment verification still open) verified independently from quarantined `v1.0.4`/`v1.0.5` |

### Honest Limitations & Open Gaps

- **Overworld parity** remains partial. In a live comparison against vanilla Java `26.3`, SteelMC matched **`99.6833%`** of raw block states, **`100%`** of sampled 3D biomes, and **`15/125`** whole chunks. The built-in Pure-Goose Overworld generator still approximates terrain and structure placement. [Worldgen parity report](docs/WORLDGEN_PARITY_REPORT.md) · [Pure-Goose worldgen audit](docs/work/W19-S02-WORLDGEN.md)
- **Bedrock Oracle (BDS `1.26.66.1`)**: Official BDS `1.26.66.1` is NetherNet-only and rejects unauthenticated connections at **Xbox Live / PlayFab Login** (`docs/BEDROCK_LOGIN_EVIDENCE.md`, `docs/BLOCKERS.md`). LivingWorld's RakNet/NetherNet tests and retail `1.26.65` spawn do not prove authenticated BDS `1.26.66.1` gameplay parity.
- **20-bot mean MSPT** remains above the vanilla Java `26.3` target of `0.50 ms` (`0.7276 ms` at Wave 19 `2d1e118`, `RSK-04`; post-Wave-8 exclusive re-benchmark pending). [Performance log](docs/PERF_LOG.md)
- **Gameplay diffs and runtime coverage** remain open (`0 / 46,955` strict `T4` certified). The Wave 15 gameplay run found **`259`** diffs, led by random-tick variance; `80` subagents across VP Waves 1–8 closed `VP-PF07`/`PF08`/`QA09` P0s and protocol/perf/parity gaps, while full Goose `run_ci.py`, paired registry coverage, and strict raw packet/tick parity remain open. [Wave-2 QA addendum](docs/work/VP-QA10-W2-ADDENDUM.md) · [Progress and verification checkpoints](docs/PROGRESS.md)
- **Cryptographic assurance** remains open. Java online mode and Bedrock NetherNet use native C cryptography maintained in this repository. The repository documents test vectors, FFI memory-safety checks (`docs/work/VP-PF08.md`), and protocol parser checks. Independent 3rd-party review of the cryptography remains undocumented. [Cryptography tests](tests/test_core.goose) · [Wave 19 review](docs/work/W19-S10-PERF-SEC-ARCH-REVIEW.md) · [Threat model](docs/security/THREAT_MODEL.md)
- **Open ICRs & Manual Retail Smoke**: Remaining cross-layer ICRs (`ICR-VP-PL06`, `ICR-PL02`, `ICR-VP-PL10`, `HO-NET01-AUTH`, `HO-NET07-NET08` — tracked in `docs/work/VP-WAVE-2-ROSTER.md`) and manual retail Java `26.3` + Bedrock `26.66` visual walkthrough (`docs/MANUAL_SMOKE_TEST.md`) remain open.

---

## 🌊 Recent Parity Waves (Wave 74–103)

Recent verified commits on `main` (Goose **`v2026.5`** toolchain, cross-edition Java `26.3` / Bedrock `26.66`):

- **Wave 103 (`faf3303`, local gates PASS — CI running; `197` cumulative subagents archived, incl. `W104-001..050` 50/50 read-only audit)**: Dimension-isolated entity lookup (`mob::find_by_entity_id_dim`), Overworld sky-exposed rain extinguish helper (`player::is_player_extinguished_by_rain` checking biome & heightmap, never Nether/End or indoors), anticheat `check_{reach,player_attack,player_block_reach}_dim` (`anticheat/engine.goose`), `interact_functional_blocks_part3` forwarding `dim` to `interact_bed(w, dim, ...)` (power `5.0` explosion in Nether/End, safe in Overworld), `/execute in ... if|unless loaded|biome` honoring context dimension (`dispatch_exec_cond.goose`, `dispatch_execute.goose`), Bedrock per-peer break/open container dimension side-tables with stale-id fallback (`record_peer_break_dim`/`peer_break_dim`, `record_peer_open_dim`/`clear_peer_open_dim`/`peer_open_dim`/`close_peer_open_container`), cross-edition teleport/observer/weather/sleep dim sync (`send_bedrock_teleport_pkt`/`sync_player_teleport_dim`, `broadcast_wake_up_dim`, `sync_java_conn_teleport`/`broadcast_java_dim_transfer_observers`, `broadcast_weather_dim`/`broadcast_weather_levels_dim`), `EntityPersistData.dim` & `BlockEntityPersistData.dim` (`persistence_upgrade.goose`), `AsyncGenMeta.dim` + 5 `async_gen_*_dim` dedup helpers (`terrain/async_gen.goose`), monotonic `skip_night_sleep` via `weather::next_morning_time(w.daytime)` (`world/tick.goose`), plus `test_wave103_parity()` (7 sub-tests in `tests/test_vanilla_parity.goose`) and updated `tests/test_area12_world_systems.goose` (`+953 / -128` across 26 `.goose` files).
- **Wave 102 (`396e58d`, CI [`47576603186`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47576603186) `7/7` PASS on `23606da`; `147` cumulative subagents archived)**: **0 legacy anticheat calls across `src/protocol/`** (`9/9` Java AC `*_dim`, `9/9` Bedrock AC `*_dim`, Bedrock `play_movement` `check_player_move_dt_dim`); `can_place_block_at_dim` (`7/7` Java + `3/3` Bedrock), vehicle/minecart/boat/horse `*_dim`, `respawn_dim = pdim`, `try_interact_bedrock_block_with_mobs` + `spawn_primed_tnt_chain_dim`, `bedrock_proto::broadcast_weather_dim` Overworld-only guard; `java_dimension_sea_level` (`63`/`31`/`0`), `encode_set_default_spawn_dim`, `Player.last_death_dim` wired canonically in `entity/player/effects.goose` (`finalize_player_death`) + JSON persistence, Java `handshake`/`respawn` `respawn_target_dim` + cross-dim queue clear + `death_dim`, Bedrock `ChangeDimension 0x3D` cross-dim respawn, `PK_RESPAWN` guard, End portal exit → `respawn_target_dim`; `/spawnpoint` (`respawn_dim = sdim`), `4/4` `/tp` branches (`p.dim = tdim` + relative `~`), Bedrock `FillRegion`/`SetBlock` via `w.block_changes` (`emit_block_change_dim`) & cross-dim `Teleport` via `initiate_bedrock_dimension_change`; removed **3 stale Overworld gates in `src/world/redstone/`** (comparator & persistent dispenser/dropper active in Nether/End!), `crafter_pulse_eject_dim` + `DispenseResult.dim` + `hopper_redstone_lock_dim`, `ChunkTicket.dim` + `5` `*_dim` siblings; `brain.goose` `spatial::Body.dim`, Overworld-only `is_exposed_to_sky_dim` / water freeze / `get_sky_light_if_loaded_dim`, Nether `try_waterlog_block` evaporation, duplicate `minecraft:respawn_anchor` explosion fix (power `5.0` outside Nether), `is_chunk_loaded_dim` / `evict_far_chunks_dim{,_budgeted}` (deduplicated from `server/tick_players.goose` `evict_far_chunks_for_dim_budgeted`), `PoppedBlock.dim`, `CrackEntry.dim` + `update_stage_dim`/`continue_or_switch_dim`; `tick_overworld_sleep_skip` (zero-alloc fast path, Overworld-only, excludes spectators), Wandering Trader Overworld-only, Village Iron Golem per-dim, `snow_golem_biome_temp` Nether `2.0`, `m.dim == DIM_OVERWORLD` before `fire::is_raining_at`; plus `test_wave102_crossplay_dim()` (`27841`) and `test_wave102_parity()` (`27842`).
- **Wave 101 (`eb2d1c7`, CI [`47573257411`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47573257411) `7/7` PASS on `63e4330`; `140` cumulative subagents archived)**: Java 26.3 / Protocol 777 dimension wire codecs (`java_packets/{play_state,entities}.goose`: `minecraft:dimension_type` registry order `[0]=overworld, [1]=overworld_caves, [2]=the_end, [3]=the_nether`, `java_dimension_type_id`, `java_dimension_name`, `encode_login_play_dim` with all 3 `worldNames`, trailing `RespawnInfo.death_dim`, `encode_respawn_dim`) wired into `java/handshake.goose` & `java/respawn.goose`; `/execute` & selector dim parity (`dispatch_execute.goose`, `dispatch_exec_cond.goose` ×4 `*_dim` wire-ups, `selector.goose` `selector_effective_sort` / `selector_is_world_limited` / `player_matches_filter_dim` / `resolve_targets_at_dim`, `damage_types.goose` `mob_matches_filter_dim` / `resolve_mob_targets_at_dim`); `projectiles_spawn.goose` (`5` `*_dim`), `spawn_thrown_potion_dim` wired in `java/play_actions_combat.goose` & `bedrock/play_inventory.goose` (`0` legacy), removed Overworld-only TNT chain guard (`java/play_world_interact.goose` → `spawn_primed_tnt_chain_dim`), `server/tick_world.goose` `pending_explosions.len > 0` guard; trailing `PendingFallingSummon.dim` (Java + Bedrock), nested `/execute ... run fillbiome` `broadcast_fillbiome_chunks` + `res.dim`, `server/tick_players.goose` (`falling::spawn_dim`, `bedrock_proto::drain_pending_falling_summons` fix, `void_damage_y_for_dim(p.dim)`); `spatial_push.goose` `Body.dim` isolation, `minecart.goose` cross-dim rider dismount, `minecart_rails.goose` cross-dim mount/dismount/attack + `3` `*_dim`, `boat.goose` `5` `*_dim`; `entity/player/` (`VOID_DAMAGE_Y_NON_OVERWORLD`, `Player.respawn_dim` + JSON persistence, `void_damage_y_for_dim`, `"void"` cause, `chunks[cidx].dim == p.dim`, `block_intersects_any_player_dim`, `can_place_block_at_dim`, Overworld `start_sleep` guard + `respawn_target_dim`, `wake_up` cross-dim); `gameplay/` double chest cross-dim (`container/types.goose`), `loot_rng_seed_dim` (`structure_loot.goose`), `CrafterData.dim` / `CrafterEjectResult.dim` / `crafter_pulse_eject_dim` (`crafting/crafter.goose`), hopper↔crafter `.dim` (`container/hopper.goose`), and `anticheat/{types,checks,engine}.goose` (`6` `*_dim`, cross-dim reach block, portal speed exemption); plus `test_wave101_crossplay_dim()` (`27839`) and `test_wave101_parity()` (`27840`).
- **🎉 Wave 100 Centennial (`dbcd544`, CI [`47569931390`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47569931390) `7/7` PASS on `2ec29b8`; `133` cumulative subagents archived)**: **0 active spatial broadcast leaks across Java, Bedrock (`77/77`), & Crossplay (`61/61`)**! Java & Bedrock join/respawn weather + entity isolation (`java/handshake.goose`, `java/respawn.goose`, `bedrock/session_spawn.goose` `current_dim` sync, rain/thunder Overworld-only, global tab-list preserved) + Bedrock HUD raycast `crosshair_nearest_living_dist` dim guard (`bedrock/cooldown_hud.goose`); **100%** `transport_vitals` `*_by_idx_dim` (`12/12` `transport_vitals` / `19` total `*_by_idx_dim(` call sites, `0` legacy callers across `src/`); **100%** `mob::spawn_by_name_dim` (`9/9`) & `mob::spawn_by_id_dim` (`2/2`, `0` legacy callers across `src/`); `CommandResult.dim` across all spatial handlers (`+30/-50` dedup across `10` `src/command/` files) + `/spreadplayers`/`/forceload` `sender_dim` fix + end-to-end `res.dim` wiring in `server/tick_players.goose` (`SetBlock` fallback, `start_wither_summoned_dim`, `start_ender_dragon_dim`, last `mob::spawn_by_name_dim`), `java/play_actions_chat.goose`, and `bedrock/play_commands.goose`; `Projectile`/`ProjectileHit`/`PrimedTnt` trailing `.dim: i32 = 0` (`combat_sim/types.goose`) + `apply_splash_potion_dim` / `apply_splash_potion_by_id_dim` + tick-1 `Projectile.dim` latch (`combat_sim/projectiles.goose`) + `drain_mob_projectiles` `q.dim` stamping (`combat_sim/projectiles_spawn.goose`) + `process_mob_explosions_collect` `q.dim` post-compaction honor (`combat_sim/explosions_core.goose`); CI fixups (`tests/test_area08_mobs.goose:1322` `notify_piglin_*_dim` + `tests/test_crossplay.goose:296/312` `sleep_ms(1)` backoff); plus `test_wave100_crossplay_dim()` (`27837`) and `test_wave100_parity()` (`27838`).
- **Wave 99 (`0722069`, CI [`47567261061`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47567261061) `4/7` — `test_area08_mobs:1322` & `test_crossplay:300` macOS flake fixed in `dbcd544`; 126 cumulative subagents archived)**: **100%** spatial broadcast clean across Java & Bedrock (`77/77` Bedrock spatial clean, `0` active spatial Java leaks), `sync_pl9_domain_store_dim` (`crossplay/chat_pl9.goose`) + `bedrock_proto::world_dim_to_bedrock_dim` wire dimension mapping wired into `flush_cross_edition_events_dim` (`crossplay/sync.goose`, legacy wrapper retained via `flush_cross_edition_events_core`), full `server/tick_boss_raid.goose` Dragon/Wither/Raid per-dim bossbar (`last_{dragon,wither,raid}_dim` removal on dim-change/death) + target + explosion + patrol isolation + `server/tick_players.goose` `drain_pending_boss_summons` migrated to `start_wither_summoned_dim` / `start_ender_dragon_dim`, **0** legacy `enqueue_boss_summon(` callers left across `src/`, `mob::spawn_by_name_dim` (`mob/lifecycle.goose`) + `8/9` callers wired (`java/play_actions_chat.goose` ×3, `bedrock/play_commands.goose` ×3, `server/tick_boss_raid.goose` ×2; `tick_players.goose:92` deferred to Wave 100 pending `CommandResult.dim`) + Slime/MagmaCube `split_on_death`/breed/rider/targeting/wolf/shade/per-dim collision-grid `.dim` fixes + `Queued{Projectile,DoorBreak,Barter}.dim` (`mob/types.goose`), `5` new `*_by_idx_dim` vitals siblings (`java/transport_vitals.goose`) + observer/owner spatial isolation across `java/{poll,respawn,transport_damage,transport_melee}.goose`, plus `test_wave99_crossplay_dim()` (`27835`) and `test_wave99_parity()` (`27836`).
- **Wave 98 (`380fa12`, CI [`47564748504`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47564748504) `7/7` PASS on `a00dccb`; 119 cumulative subagents archived)**: **100%** `broadcast_play_nearby_dim` (`0` legacy callers in `src/`), **100%** `broadcast_explosion_dim` (`0` legacy callers in `src/`), `JavaContainerSlotRelay.dim` & `BedrockContainerSlotRelay.dim` end-to-end (`crossplay/sync.goose` wired to `broadcast_shared_chest_slot_dim(..., cs.dim, ...)`), `sync_relit_chunks_dim` (`crossplay/blocks.goose`; `server/tick_world.goose` 100% `*_dim`), `sync_player_vitals_by_idx_dim` (`java/transport_vitals.goose`, wired ×2 in `server/tick_players.goose` without borrow aliasing) + `3` deferred queue flushes (`flush_contact_metadata_dim`, `flush_player_air_metadata_dim`, `flush_player_melee_vitals_dim` in `java/transport_queue.goose`, wired in `server/server_loop.goose`), `SoundCmdEvent.dim` & `ParticleCmdEvent.dim` + `sender_dim` (`command/parser/types.goose`, `command/state/player_meta_store.goose`, cross-dim target & `viewer_mask` filtering), `13/13` boss/raid structs `.dim` (`dragon.goose`, `wither.goose`, `end_mobs.goose`, `pending_summon.goose`, `raid_core.goose`, `raid_rewards.goose`, incl. `EnderDragon`/`EndCrystal`/`Shulker` default `1`, `Wither`/`Raid` default `0`, `*_dim` spawns/ticks/guards, `RaidBossBar.dim` & `Patrol.dim`) + Ender Dragon `DIM_END` bossbar (`server/tick_boss_raid.goose`), plus `test_wave98_crossplay_dim()` (`27833`) and `test_wave98_parity()` (`27834`).
- **Wave 97 (`bb313fc`, CI [`47561874854`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47561874854) `7/7` PASS on `34d7e63`; 112 cumulative subagents archived)**: **100%** `SoundEmit.dim` (`dim: i32 = 0` + `make_emit_dim` in `entity/sound/mob.goose`, stamped in `mob/lifecycle.goose` & `mob/movement.goose`, `0` legacy `make_emit(` callers left across `src/`, `crossplay/entities.goose` `publish_mob_sounds` honors `ev.dim` even after mob death/removal), live server-loop `*_dim` wiring (`10` sites across `server/server_loop.goose`, `server/tick_players.goose`, and `server/tick_world.goose`: `flush_player_motion_dim`, `sync_new_drops_dim` ×2, `broadcast_weather_dim` ×2, `broadcast_weather_levels_dim`, `sync_new_falling_blocks_dim` ×2, `sync_falling_blocks_dim`, `sync_player_death_poof_dim`; `2` `sync_player_vitals` sites in `tick_players.goose` kept legacy pending Wave 98 `sync_player_vitals_by_idx_dim` due to `let p .= players.players[pi]` borrow aliasing), `broadcast_weather_dim` / `broadcast_weather_levels_dim` (Overworld-only) & `broadcast_sound_dim` (`crossplay/sync_world.goose`), `broadcast_play_nearby_dim` (`java/transport_io.goose`) + `3/3` `/particle` migrations (`java/play_actions_chat.goose`) + `broadcast_chunk_update_for_dim` (`java/chunks.goose`), `broadcast_shared_chest_slot_dim` (`crossplay/sync_containers.goose`) + chest-slot-only early-return guard bugfix in `flush_cross_edition_events` (`crossplay/sync.goose`), `send_boss_event_dim` (`bedrock/session.goose`) + `7` bossbar `*_dim` helpers (`broadcast_bossbar_{add,update_health,update_title,update_style,update_properties,sync,remove}_dim` in `crossplay/chat_bossbar.goose`), plus `test_wave97_crossplay_dim()` (`27831`) and `test_wave97_parity()` (`27832`).
- **Wave 96 (`39eb8a3`, CI [`47559332317`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47559332317) `7/7` PASS on `4e2b0dd`; 105 cumulative subagents archived)**: Crossplay spatial isolation & non-breaking `*_dim` siblings plus Bedrock portal `pmgr.players[pidx].dim` sync bugfix (`bedrock/play_dimension.goose:306` updates `pmgr.players[pidx].dim = target_world_dim` alongside `peer.current_dim`). Migrated `crossplay/players_combat.goose` (`12/12` spatial broadcasts to `*_dim`, `0` un-dimmed left), `crossplay/players.goose` (`23` dim-scoped spatial calls incl. `3` global+spatial Java tab-list splits, `11` global kept), `crossplay/entities_drops.goose` (`10/11` migrated: `sync_drops` `9/9` + non-coalescing `sync_new_drops_dim`), `crossplay/blocks.goose` (`4` Bedrock migrated + `broadcast_block_crack_dim`, `sync_new_falling_blocks_dim`, `sync_falling_blocks_dim`), `crossplay/entities_effects.goose` (`broadcast_mob_effect_dim`, `broadcast_mob_effect_crossplay_dim`, `broadcast_remove_mob_effect_crossplay_dim`), Java `broadcast_player_equipment` → `broadcast_play_except_dim` (`play_actions_slots.goose` + `6` callers in `play_actions_containers.goose`, leaving `5` `broadcast_play_except(` hits in `src/protocol/java/`), `play_actions_chat.goose:179` (`broadcast_fillbiome_chunks` → `broadcast_play_dim`), and Java transport `*_dim` siblings (`send_observers_then_owner_dim`, `send_observers_only_dim`, `sync_player_death_poof_dim`, `flush_player_motion_dim`, `send_absorption_metadata_dim`, `sync_player_vitals_dim`), plus `test_wave96_crossplay_dim()` and `test_wave96_parity()`.
- **Wave 95 (`c15aa69`, CI [`47556541850`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47556541850) `7/7` PASS on `753acd6`)**: **100%** `JavaEffectRelay.dim` producer stamping (`7/7` literals across `play_world_break`, `play_world_interact`, `play_world_move`, `transport_vitals`) + per-dim Java→Bedrock effect routing (`3` `broadcast_game_packet_dim` calls in `crossplay/sync.goose`, incl. 3-packet bell relay), **100%** `queue_bee_hive_anger_dim` caller migration (`0` legacy `queue_bee_hive_anger(` callers left across `src/`, only def at `mob/lifecycle.goose:374`) across Java/Bedrock break & interact paths, `mob::alert_pack_anger` cross-dim guard (`m.dim != src.dim` at `mob/lifecycle.goose:432`), spatial `broadcast_play_except_dim` & `broadcast_game_packet_except_dim` migrations (incl. `old_dim`/`new_dim` respawn splits in `java/respawn.goose` & `bedrock/play_movement.goose`, `java/handshake.goose` split, `java/play_actions*`, `java/play_world*`, `bedrock/play_inventory.goose`, `bedrock/play.goose`, `bedrock/session_spawn.goose`) plus spatial `broadcast_*_dim` in `java/{poll,transport_vitals}` and `bedrock/poll`, and `test_wave95_java_effect_relay_dim()` + `test_wave95_parity()`.
- **Wave 94 (`3a506d9`, CI [`47554350908`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47554350908) `7/7` PASS on `3f6b591`)**: **100%** `spawn_primed_tnt_default` caller migration (`0` callers left across all `src/`, only def at `explosions.goose:132`), anvil impact dim scoping (`broadcast_anvil_impact_sound_dim` in `sync_world.goose` + player/mob `.dim != imp.dim` AABB guards in `tick_world.goose`), `28` Java `broadcast_play` callers migrated to `broadcast_play_dim` (`0` left across `play_actions_combat`, `play_actions_vehicles`, `play_world_interact`, `play_world_items`, `play_world_move`, `play_world`), `27` Bedrock `broadcast_game_packet` callers migrated to `broadcast_game_packet_dim` (`0` left across `play_combat`, `play_combat_melee`, `play_movement_riding`; `1` global retained at `play.goose:157`), `broadcast_play_except_dim` (`java/transport_io.goose:376`) & `broadcast_game_packet_except_dim` (`bedrock/raknet.goose:637`), `JavaEffectRelay.dim: i32 = 0` (`java/types.goose`), `PendingBeeAnger.dim` + `queue_bee_hive_anger_dim` + `flush_pending_bee_anger` `.dim` scoping (`mob/lifecycle.goose`), plus `test_wave94_except_dim()`, `test_wave94_parity()`, and cross-dim anvil bystander assertions in `test_server.goose`.
- **Wave 93 (`eddf1bb`, CI [`47552013066`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47552013066) / [`47552046152`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47552046152) `7/7` PASS on `1ecb48c`)**: **100%** `BedrockEffectRelay.dim` producer stamping (`14/14` across `src/protocol/bedrock/`, `0` unstamped) + `flush_cross_edition_events_dim` per-dim Bedrock→Java effect routing (`CRACK`, `DESTROY`, `STEP`, `BELL`, `DOOR` via `broadcast_play_dim`, preserving `!j_active` counts; `sync.goose`), `29` Bedrock `broadcast_game_packet` callers migrated to `broadcast_game_packet_dim` (`0` left across `play_break`, `play_blocks`, `play_blocks_items`, `play_blocks_interact`, `play_movement`, `play_movement_world`), `0` `spawn_primed_tnt_default` left in `src/protocol/bedrock/` (`play_blocks.goose` → `spawn_primed_tnt_default_dim`), `0` `broadcast_play` left in `play_world_break.goose`, dripleaf `broadcast_named_sound_dim` in `tick_world.goose`, plus `test_wave93_bedrock_effect_relay_dim()` and `test_wave93_parity()`.
- **Wave 92 (`4c464d2`, CI [`47549902154`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47549902154) `7/7` PASS on `a3ef1f9`)**: **100%** Bedrock `emit_block_change` migrated (`28/28` → `0` external callers across `src/`; `play_break`, `play_blocks`, `play_blocks_interact`, `play_blocks_items`, `play_movement_world`, `play_commands` + removed `5` obsolete bucket `DIM_OVERWORLD` guards matching Java Wave 89), **100%** external block-entity callers (`jukebox`, `lectern`, `bookshelf`, `decorated_pot`, `shulker_box`) migrated to `*_dim` (`17/17` → `0` external callers across `src/`: Bedrock `6`, Java `6`, Redstone `5`), **`LWC7`** `10/10` `container::Store` multi-dim binary codec (`codec.goose`, `codec_v3.goose`: bounds-checked `dim: i32le` for final `5` collections, backward-compatible `LWC1`–`LWC6`, `save_file` emits `LWC7`), `BedrockEffectRelay.dim: i32 = 0` + `sess_batch_{push,flush}_broadcast_dim` auto-flushing on dim switch & `trigger_redstone_and_tnt_dim` (`bedrock/{types,session}.goose`), plus `test_wave92_parity()` and `test_wave92_batch_broadcast_dim()`.
- **Wave 91 (`1016fc1`, CI [`47548172815`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47548172815) `7/7` PASS on `190f5cc`)**: **100%** Java `broadcast_block_update` migrated (`0` callers left in `src/protocol/java/`; `play_world_move`, `play_world_place`), **100%** external chest/hopper/dispenser callers migrated to `*_dim` (`0` left across `src/`: Java `13`, Bedrock `17`, Redstone `11` + hopper `.dim` loop filter + `comparator_store_{hopper,dispenser}_signal_dim` + `BrewingStandData.dim`), `dim: i32 = 0` on final `5` positional container structs (`JukeboxData`, `LecternData`, `ChiseledBookshelfData`, `DecoratedPotData`, `ShulkerBoxData` — `13/13` complete), `15` non-breaking block-entity `*_dim` helpers (`block_entities.goose`), Bedrock `emit_block_change_dim` (`bedrock/session.goose`), plus `test_wave91_parity()` and `test_wave91_emit_block_change_dim()`.
- **Wave 90 (`a730e49`, CI [`47546487793`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47546487793) `7/7` PASS on `2125b82`)**: Symmetric Bedrock→Java multi-dim block relay (`BedrockBlockRelay.dim` stamped in `bedrock/session.goose` & pre-drained per-entry via `broadcast_play_dim` in `flush_cross_edition_events_dim`), `LWC6` container binary codec persisting `dim: i32le` for chests/hoppers/dispensers alongside `LWC5` furnaces/campfires (backward-compatible `LWC1`–`LWC5`), non-breaking `*_dim` helpers for chests (`types.goose`) and hoppers/dispensers plus `12` cross-dim transfer guards (`hopper.goose`), barrel open-state & sound `*_dim` broadcasts (`play_actions_containers`, `play_world_interact`, `play_actions`, `poll`; `13` `broadcast_block_update(` calls left in `src/`), `dim: i32 = 0` on `BrewingStandData`, `BeaconData`, `ExplosionResult`, `QueuedExplosion`, and `DripleafEvent` (removing the `w.block_changes` cursor workaround and wiring `broadcast_explosion_dim` / `broadcast_tnt_explosion_dim` in `tick_world.goose`), plus `test_wave90_parity()` and `test_wave90_bedrock_relay_dim()`.
- **Wave 89 (`7ef641b`, CI [`47544523241`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47544523241) `7/7` PASS on `56f788f`)**: Multi-dimension Java block broadcasts (`play_world_break`, `play_world_items`, `play_world_interact`, `play_actions_brewing`, `play_actions_chat`), `100%` `crossplay::broadcast_block_change` caller migration (`0` legacy callers in `src/`), `JavaBlockRelay.dim` + multi-dim Java→Bedrock block relay wiring (`sync.goose`, `transport_vitals.goose`, `play_world_interact.goose`), crossplay entity `*_dim` sync (`sync_mobs_dim`, `sync_new_primed_tnt_dim`, `sync_primed_tnt_dim`, `sync_new_minecarts_dim`, `sync_minecarts_dim`) wired in `server_loop.goose` & `tick_world.goose`, `dim: i32 = 0` on `ChestData`/`HopperData`/`DispenserData`, plus `test_wave89_parity()` and `test_wave89_multidim_relay_and_entity_sync()`.
- **macOS Loopback Flake Fix (`99b5fdb`)**: Added `sleep_ms(1)` backoff, `500`-try ceiling, and VarInt frame-readiness checks across `test_strict_protocol_admission_and_handshake_gates` (fixing the L579 race seen in CI `47540150810`) and 6 tight `tcp_accept` spin loops in `tests/test_area01_java_protocol.goose`.
- **Wave 88 (`8fa68d5`, CI [`47542228039`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47542228039) `7/7` PASS on `51bc08f`)**: Multi-dimension furnace & campfire callers (`0` legacy callers in `src/`), backward-compatible `LWC5` furnace/campfire `dim` persistence (`LWC4` defaults `dim = 0`), Java `broadcast_block_update_dim` & crossplay block sync wiring, `/locate biome` dimension fix, `boat::SyncEvent.dim` across all 8 emitters + Java/Bedrock cross-dim boat mount guards, `async_gen_cancel_dim` / `cancel_chunk_dim_async` (`0` legacy `cancel_chunk_async` callers in `src/`), and `test_wave88_parity()`.
- **Wave 87 (`a093eb7`, CI [`47540150810`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47540150810) 6/7 — `macos-latest` failed at `tests/test_area01_java_protocol.goose:579`)**: Multi-dimension boats, plugin host actions, randomticks (`LeafDrop`/`PlayerChunk.dim`), furnace/campfire `*_dim` store APIs, and `100%` drops caller migration (`70/70`, `0` legacy `drops::spawn*` callers left).
- **macOS Loopback Flake Fix (`b6f439f`)**: Adjusted loopback TCP timing in `test_area01_java_protocol.goose` and dropped redundant redstone cast (`0` compiler warnings).
- **Wave 86 (`c11a2a4`, CI [`47537067452`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47537067452) 6/7 — `macos-latest` failed at `test_area01_java_protocol.goose:400`)**: Multi-dimension chunk streaming, Bedrock cooldown HUD raycast & biome broadcast (+ 5 external protocol/crossplay callers).
- **Wave 85b (`74ea7d1`)**: Multi-dimension drops & XP spawning callers (`68/70` sites migrated across 20 files).
- **Wave 85a (`a8041b2`, CI [`47535033591`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47535033591) 7/7)**: Multi-dimension drops store & crossplay pickup isolation.
- **Wave 84 (`5ba2036`, CI [`47535033591`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47535033591) 7/7)**: Multi-dimension redstone propagation, ticks, interact & Java/Bedrock protocol callers.
- **Wave 83 (`fad1846`, CI [`47532955062`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47532955062) 7/7)**: Multi-dimension redstone power, diodes, components, pistons, devices & dripleaf.
- **Wave 82b (`e6ecba2`, CI [`47532955062`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47532955062) 7/7)**: Multi-dimension natural mob spawning.
- **Cross-Edition PvP Push & Knockback Fix (`c5423fb`, CI [`47529534208`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47529534208) 7/7)**: Eliminated Java/Bedrock "velcro" sticking and same-tick PvP knockback overwrites by stopping server `SetEntityMotion` push overrides on Java clients (preserving native additive `LocalPlayer.pushEntities()`), switching Bedrock push to 10 Hz additive horizontal separation at vanilla `0.6` block width with knockback/hurt/jump/moving-away grace guards, isolating dimensions, adding deterministic exact-overlap tiebreakers, and exempting overlapping melee hitboxes (`<= 0.65` block horizontal) from false-positive KillAura angle cancels.
- **Wave 82 (`cf61920`, CI [`47528351437`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47528351437) 7/7)**: Multi-dimension `entity` pathfinding, minecart rails/physics, item drops/XP physics, mob physics/movement/brain/golem/targeting, and server/protocol callers.
- **Wave 81 (`329fcda`, CI [`47524333432`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47524333432) 7/7)**: Multi-dimension `randomticks` growth, crops, helpers, tick dispatch, and Nether portal checks.
- **Wave 80 (`e696734`, CI [`47522262769`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47522262769) 7/7)**: Multi-dimension `get_block_or_air_dim`, player vitals, Java movement/dripleaf, `/clone`, and `/place`.
- **Wave 79 (`c5c7e3a`, CI [`47519039049`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47519039049) 7/7)**: Multi-dimension `crack_support`, Java & Bedrock protocol block operations, and Bedrock spectator break guard.
- **Wave 78 (`6a3728f`, CI [`47516769887`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47516769887) 7/7)**: Container/hopper `potion_id` preservation, multi-dimension block interaction (67 sites), and hopper/dispenser/bookshelf/pot break drops.
- **Wave 77 (`555c236`, CI [`47514667278`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47514667278) 7/7)**: `potion_id` preservation (22 sites), Bedrock workstation & beacon pyramid scan, `StartGame` dimension sync, and chest/jukebox/lectern break drops.
- **Wave 76 (`19bea24`, CI [`47513402880`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47513402880) 7/7)**: Per-player ender chest, Bedrock double-chest pair NBT/filter, campfire interact/break, and player dimension persistence.
- **Toolchain Upgrade (`3079648`, CI [`47508867993`](https://github.com/Aofsnorth/LivingWorld-New/actions/runs/47508867993) 7/7)**: Upgraded pinned Goose compiler from `v2026.4` to `v2026.5`.
- **Wave 74–75 (`a4604b7`, `f9cb176`)**: Multi-dimension explosions, buckets, `/setblock`, `/fill`, TNT, projectiles, broadcasts, LWC4 `potion_id`, campfire cook/tick, mob I-frame delta, and Bedrock double-chest/workstation support.

---

## 📈 Wave 0–12 Verified Highlights

Grounded in `staging/w8-batch1 @ e95f1fc`, Wave 11–12 reports ([W11 Reverify & Bench](docs/work/W11-REVERIFY-AND-BENCH-01.md), [W12 Bedrock Verify](docs/work/W12-BEDROCK-VERIFY-01.md), [W12 Cmd Tree](docs/work/W12-CMD-TREE-01.md), [W12 Crypto Split](docs/work/W12-LWCRYPTO-SPLIT-01.md)), and consolidated Wave 5–6 reports ([W5 Tab 1](docs/work/W5_TAB1_ORACLE.md), [W5 Tab 2](docs/work/W5_TAB2_FUZZ_VERIFY.md), [W5 Tab 3](docs/work/W5_TAB3_PERF_SOAK.md)):

- **Live Java `26.3` 60-Scenario Gameplay Suite (`W11-REVERIFY-AND-BENCH-01`, `f8af5ec`)**: Reduced total diffs from **`2,417` (W7) → `407` (W10) → `311` (W11, `-87.1%` vs W7)** and raised 0-diff PASS from **`12/60` → `17/60` → `46/60` (`76.7%`)** (`47/60` 0-block-diff; `food` `39→0`, `health` `40→2`). Suites at **100% 0-diff PASS**: `5_redstone` (`18/18`), `bp2_fluids` (`6/6`), `bp7_support` (`5/5`), `biomes_weather_world` (`3/3`), `bp12_14_interact` (`3/3`), `s5_mobs_ai_vehicles_paired` (`1/1`), `combat_mobs` (`1/1`).
- **Paired Runtime Coverage & `CB_PLAY_COMMANDS` (`W11-PARTICLE-SCEN-01`, `W11-COV-VERIFY-01`, `W12-CMD-TREE-01`)**: Closed paired live Java `26.3` coverage to **100%** for `particle` (**`128/128`**, `d6a55ed`), `potion` (**`46/46`**), `biome` (**`67/67`**), `damage_type` (**`51/51`**), and `structure` (**`52/52`**) (`46,955 / 46,955` static scenario coverage). Expanded `CB_PLAY_COMMANDS` & Bedrock `AvailableCommands` from `52 → 64` specs (`6da0716`, `61/94` canonical Java commands).
- **Exclusive-Slot Side-by-Side Benchmark vs. Java `26.3` (`f8af5ec`, see [performance log](docs/PERF_LOG.md))**: `idle` **`0.0523 ms`** mean / **`9.04 MiB`** RSS vs Java `0.4 ms` / `1,031.46 MiB` (**7.65× faster, 114× lower RAM**); `bots20` **`0.7230 ms`** mean / **`1.0754 ms` p99** / **`16.64 MiB`** RSS vs Java `0.5 ms` / `1.2 ms` p99 / `1,018.58 MiB` (**faster p99, 61× lower RAM**); `bots100` **`11.32 ms`** mean / **`13.25 ms` p95** / **`33.62 MiB`** RSS (`0` ticks `>50 ms`).
- **Native C99 Hygiene, BCE & Entity Memory (`4c0d050`, `9e59594`, `W5_TAB3_PERF_SOAK.md`)**: Split `lw_net.c` (`2,296 → 1,339` LOC) + `lw_net_transport.c` (`979` LOC) and `lw_crypto.c` (`1,640 → 626` LOC) + `lw_crypto_asym.c` (`1,038` LOC) so all `6/6` hand-written C99 shims are `< 1,400` LOC; `367 → 0` kept BCE across owned `src/world/` kernels; `MobEntity` `941 → 336 B` (-64.3%) and `Villager` `818 → 578 B` (-29.3%); `0` stale version/protocol comments (`1e75cdc`); `393/393` ownership mapped.
- **Bedrock `26.66` & Cross-Edition Live Verification (`4220a86`, `996c66f`, `69be6f9`, `fca6cb4`)**: Re-verified post-Wave-11 with `0` server regressions: **`1,100 / 1,100`** (`100.000%`, Wilson 95% CI `[99.652%, 100.000%]`) `bedrock_stats.py` trials PASS, **`4/4`** `nethernet_smoke.py`, **`5/5`** `crossplay_e2e_fixture.py`, **`5/5`** `bedrock_version_fixture.py`, **`5/5`** `bedrock_pack_lifecycle.py`, **`2/2`** `bedrock_hud_quarantine.py`; retail Bedrock `1.26.65` connects & spawns in-game.
- **Worldgen & Stability Sweeps (`W5_TAB2_FUZZ_VERIFY.md`, `W6_TAB2_ORACLE_FUZZ_VERIFY.md`)**: **`30,000`-chunk** multi-dimension worldgen sweep (`100` seeds × `100` chunks × `3` dims: `0` crashes, `100%` bedrock/biome invariants, `100%` FNV-1a determinism); **`1,000 / 1,000`** LivingWorld stability fuzz scenarios (`5,000,000` ticks, `0` crashes); `60s` `--bots 4` `bench_soak.py` smoke PASS (`0` ticks > 50 ms, `+0.012 MiB` RSS drift).

---

## 📊 Memory & Footprint (RAM Usage)

The Windows x64 executable was measured from a fresh clone at `58cd51a` using Goose `v2026.4`, MSVC `19.44.35229`, and `goose build -o livingworld.exe livingworld.goose`. The superflat RSS figures come from the historical Wave 11 benchmark at `f8af5ec`. [Performance log](docs/PERF_LOG.md)

| Metric | Measured Value | Notes |
| :--- | :--- | :--- |
| **Server executable on disk** | **7.04 MiB** (`7,383,040 B`) | `livingworld.exe` includes the Java and Bedrock registry tables, networking, and built-in Pure-Goose worldgen. |
| **Optional SteelMC library on disk** | **38.72 MiB** (`40,600,064 B`) | Size of the separate Windows x64 `steel_bridge.dll` used in the [worldgen parity report](docs/WORLDGEN_PARITY_REPORT.md). |
| **Idle Superflat Working Set (RSS)** | **9.04 MiB** *(Peak: 9.23 MiB)* | Exclusive-slot `bench_mspt.py` (`idle`, mean MSPT `0.0523 ms`, vs Vanilla Java `26.3` `1,031.46 MiB` — **114× lower RAM**) |
| **Active Load RSS (`20` Java Bots)** | **16.64 MiB** *(Peak: 16.91 MiB)* | Exclusive-slot `bench_mspt.py` (`bots20`, superflat, `view_distance=4`, mean MSPT `0.7230 ms` / p99 `1.0754 ms`, `0` ticks `>50 ms`, vs Java `1,018.58 MiB` — **61× lower RAM**) |
| **Active Load RSS (`100` Java Bots)** | **33.62 MiB** *(Peak: 33.79 MiB)* | Exclusive-slot `bench_mspt.py` (`bots100`, superflat, `view_distance=4`, mean MSPT `11.32 ms` / p95 `13.25 ms`, `0` ticks `>50 ms`) |
| **Overworld chunk-generation peak RSS** | **186.82 MiB** | Historical `chunkgen` run at `e0b2bc8` with two sprinting bots and a view distance of `4`. [Performance log](docs/PERF_LOG.md) |
| **Pooled chunk memory model** | **38.95 KiB** *(typical Overworld chunk)* | Historical Wave 14 model estimate with section pooling. [Performance log](docs/PERF_LOG.md) |
| **Packed Entity Layouts** | **`MobEntity` 336 B · `Villager` 578 B** | Reduced from `941 B` / `818 B` in Wave 5 (`+577 B` pooled `MobPath` only while actively pathing) |

The four-bot exclusive soak on `e0b2bc8` ran for **`3,600.219 s`** and recorded **`72,002` ticks** with `0` ticks above `50 ms`. [Performance log](docs/PERF_LOG.md)

**Built-in Memory & Tick-Loop Optimization**

- **Lazy Worldgen and SteelMC Cache Cleanup**. Chunks generate on demand. The server can load the SteelMC library at startup to identify the backend, and it releases the synchronous generation context and cache after an idle period.
- **Automatic Chunk Eviction**: `world::evict_far_chunks` runs every 200 ticks (10 seconds) to evict out-of-range chunks when players move or disconnect.
- **Budgeted 20 Hz Tick Loop**: Work-only MSPT measurement (excluding inter-tick sleep), rate-limited Java chunk generation (`8 ms` / max 2 newly generated chunks per batch with TCP backpressure), budgeted 3×3 lighting (`2` chunks / `64` edits per tick), coalesced multi-player TX, and zero-work fast-paths for empty subsystems or editions with 0 active viewers.

---

## 📖 Overview

**LivingWorld (Goose Edition)** is a from-scratch rewrite of the original Go server. It runs **Minecraft: Java Edition** and **Minecraft: Bedrock Edition** players together in one server-authoritative world, with native protocol adapters and no JVM requirement. [Original LivingWorld repository](https://github.com/Aofsnorth/LivingWorld) · [Goose language](https://aardappel.github.io/goose/)

Every 20 Hz tick — movement validation, block updates, combat math, hunger/exhaustion, weather transitions, redstone updates, random ticks, and mob AI — is simulated once in an **edition-agnostic domain core** and projected outward to both protocol adapters.

### ⚡ Why Goose?

Goose compiles to C and native machine code and places dynamic values on compiler-managed data stacks. The server also uses native C shims and supports an optional Rust worldgen bridge. [Goose language](https://aardappel.github.io/goose/) · [Native FFI review](docs/work/W19-S10-PERF-SEC-ARCH-REVIEW.md)

| Characteristic | Traditional JVM Server | LivingWorld *(Goose Edition)* |
| :--- | :--- | :--- |
| **Runtime** | JVM + JIT + Garbage Collector | Single native executable |
| **Memory Model** | Heap-allocated objects with GC pauses | Compiler-managed data stacks in Goose, with separate allocations in native C and Rust |
| **Cross-Play** | Requires external Geyser / Floodgate proxy | Native Java TCP + Bedrock NetherNet / RakNet built in |
| **Cold Startup** | Several seconds | Near-instantaneous (`< 50 ms`) |
| **Tick Loop** | Subject to GC stop-the-world spikes | Targets 20 Hz (`50 ms` per tick) |

---

## 🌐 Protocol Compatibility

LivingWorld uses a unified `LWVersion` capability matrix (`--version` / `/lwversion`) targeting exclusive modern releases with zero legacy protocol compatibility:

| Edition | `LWVersion` | Target Release | Protocol | Data / Pack | Default Port | Transport |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Minecraft: Java Edition** | `26.3/26.66` | `26.3` | `777` | Data Version `5023` · Data Pack `121.0` | `25565` | TCP |
| **Minecraft: Bedrock Edition** | `26.3/26.66` | `26.66` (`1.26.66`) | `2225` | Retail `1.26.65` connects & spawns in-game | `19132` | NetherNet + RakNet v11 (official BDS `1.26.66.1` is NetherNet-only) |

---

## 🏗️ Architecture

The codebase is organized around four foundational software engineering principles and the official [Goose package specification](https://github.com/aardappel/goose/blob/master/docs/packages.md):

1. **Information Hiding (Parnas, 1972)** — Each module encapsulates a single design decision likely to change (wire formats, chunk storage, C99 FFI shims, baked protocol LUTs, mob AI).
2. **Acyclic Dependencies Principle (Martin, Clean Architecture)** — Top-level packages under `src/` form a **strictly acyclic directed graph (DAG)** enforced by `tools/cli/check_deps.py` (`436` `.goose` files, `2,336` edges, `0` cycles or upward violations, bijective `src/lw.build` C source manifest, and `0` empty directories).
3. **Hexagonal Architecture / Ports & Adapters (Cockburn, 2005)** — Core domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) never import `src/protocol/*`; `protocol/java` and `protocol/bedrock` act strictly as replaceable outer adapters.
4. **Self-Contained Goose Package Layout** — `src/` is a self-contained Goose package (`src/lw.goose`, `src/lw.build`, `src/native/`) with zero parent-directory (`../`) escapes, separating hand-written C99 runtime shims (`src/native/`) from baked/generated protocol data tables (`src/native/data/`).

### Acyclic Layer Dependency Graph

```text
Layer 6  server/    ──▶ [protocol, command, entity, world, gameplay, plugin, core]
                             │
Layer 5  protocol/  ──▶ [command, entity, world, gameplay, core]   (Java TCP + Bedrock NetherNet/RakNet Adapters)
                             │
Layer 4  command/   ──▶ [entity, world, gameplay, core]            (Command Parser & RBAC Dispatcher)
                             │
Layer 3  entity/    ──▶ [world, gameplay, core]                    (Players, Mobs, Villagers, Drops, A* Pathfind, Spatial)
                             │
Layer 2  world/     ──▶ [gameplay, core]                           (Chunks, Terrain, Light, Redstone, Persistence, Dimensions)
                             │
Layer 1  gameplay/  ──▶ [core]                                     (Blocks, Items, Crafting, Containers, Combat, RBAC, Anti-Cheat)
                             │
Layer 0  core/ · plugin/ ──▶ []                                    (Zero Internal Dependencies + Native C99 FFI)
```

### Repository Layout

```text
LivingWorld-New/
├── livingworld.goose              # Root CLI executable entrypoint
├── livingworld.build              # Goose build sidecar (output binary name)
├── AGENTS.md                      # LivingWorld-New Engineering Constitution V2 (core rules & standards router)
├── README.md                      # Project documentation
├── LICENSE                        # MIT License
├── .github/workflows/ci.yml       # 7-job GitHub Actions CI (Ubuntu / Windows / macOS)
├── config/
│   ├── config.yml                 # Server YAML configuration (with LW_* env overrides)
│   └── ops.txt                    # Operator allowlist (persisted via /op & /deop)
├── docs/                          # Architecture, standards, ADRs, security, parity & work reports
│   ├── ARCHITECTURE.md            # Layering rules, invariants & design notes
│   ├── PROGRESS.md                # Phase checklist & verified commit checkpoints
│   ├── PARITY.md                  # 46,955-entry Java 26.3 registry parity matrix
│   ├── BLOCKERS.md                # Active blockers & external oracle constraints
│   ├── standards/                 # Engineering Constitution V2 modular standards (01..08 + MIGRATION_MAP.md)
│   ├── adr/                       # Architecture Decision Records (DAG, extensions, cross-edition)
│   ├── security/                  # Threat models, trust boundaries & security checklists
│   └── work/                      # Per-WP & Wave 5 consolidated reports (W5_TAB1..3)
├── src/                           # Self-contained Goose package (`lw`) + high-hazard scoped `src/*/AGENTS.md`
│   ├── lw.goose                   # Package root entry & version metadata
│   ├── lw.build                   # Package native C99 build manifest
│   ├── native/                    # Hand-written C99 FFI shims
│   │   ├── lw_net.c               # DEFLATE/zlib compression codec
│   │   ├── lw_png.c               # RGBA8888 PNG encoder/decoder
│   │   ├── lw_net_transport.c     # Cross-platform TCP/UDP, signals, CRC-32, SHA-256
│   │   ├── lw_net_console_http.c  # WinHTTP/POSIX HTTPS client & interactive console TUI helpers
│   │   ├── lw_crypto.c            # Symmetric hashes (MD5/SHA-1/256/384), AES-128-CFB8/256-CTR, Base64
│   │   ├── lw_crypto_asym.c       # CSPRNG, BigInt/Montgomery, NIST P-384 ES384/ECDH, RSA-1024
│   │   ├── lw_dtls_crypto.c       # DTLS 1.2 / WebRTC symmetric & handshake crypto primitives
│   │   ├── lw_dtls_x509.c         # Ephemeral X.509/ECDSA P-256 certificate & DER/ASN.1 builder
│   │   ├── lw_steel_bridge.c      # SteelMC dynamic worldgen loader & SWG1 decoder
│   │   └── data/                  # Baked/generated static protocol & registry LUTs
│   │       ├── lw_block_table_26_3.c    # 35,723 canonical Java 26.3 block states & items
│   │       ├── lw_bedrock_26_66_data.c  # Bedrock 2225 runtime IDs (incl. huge_mushroom_bits) & registries
│   │       └── lw_java_26_3_sync.c      # Pre-encoded 26.3 Configuration registry & tag blobs
│   ├── core/                      # Layer 0: version, logging, access, net FFI, auth/, config/
│   ├── plugin/                    # Layer 0: event-driven cancellable plugin bus
│   ├── gameplay/                  # Layer 1: blocks, item, crafting/, container/, enchant, combat,
│   │                              #          experience, loot, permission/, anticheat/
│   ├── world/                     # Layer 2: chunk, terrain (Overworld/Nether/End), light/, weather,
│   │                              #          hunger, persistence/, dimension, convert, randomticks,
│   │                              #          redstone/, interact/, crack, world
│   ├── entity/                    # Layer 3: player/, boat, vehicle/minecart, mob/, villager/, boss/,
│   │                              #          mobspawn, drops/, pathfind/ (A*), spatial, sound/, combat_sim/
│   ├── command/                   # Layer 4: command.goose facade + data/, parser/, selector/, state/, handlers/, engine/
│   ├── protocol/                  # Layer 5: codec, nbt, blockconv, crossplay/, skinbridge, resourcepack,
│   │                              #          java/, java_packets/, java_registries, bedrock/ (incl. nethernet/), bedrock_packets/
│   └── server/                    # Layer 6: composition root (server.goose) & interactive TUI (tui.goose)
├── tests/                         # Master test runner + area & parity Goose test suites
│   ├── run_tests.goose            # Master runner (core, gameplay, registries, world, entity, crossplay, server)
│   ├── test_area13_sounds_hud.goose # Standalone sounds & Bedrock HUD parity suite (run in CI)
│   ├── test_fluid_parity.goose    # Standalone fluid physics parity suite (run in CI)
│   ├── test_door_parity.goose     # Standalone door/redstone parity suite (run in CI)
│   └── test_*.goose               # Additional domain & area unit/parity test suites
└── tools/                         # Structured engineering & verification tooling (see tools/README.md)
    ├── cli/                       # Goose CLI tools (versioncheck, worldstat, worldview, worldconvert,
    │                              # packconvert, regdump) + Python CI/DAG/governance runners (run_ci.py,
    │                              # check_deps.py, check_governance.py)
    ├── codegen/                   # Registry, index & Bedrock cooldown pack generators
    ├── bench/                     # MSPT, soak, BCE profiler, chunk memory & net codec benchmarks
    ├── oracle/                    # Vanilla Java 26.3 & BDS 1.26.66.1 oracle helpers
    └── difftest/                  # Live differential harness, fuzzer, Bedrock stats & crossplay E2E fixtures
```

---

## ✨ Implemented Modules

- **Configurable Mechanics Mode (`mechanics.mode: java | bedrock`)**: Defaults to `java` — enabling Java attack cooldown across both editions without sending synthetic tip-channel overlay packets. Setting `mechanics.mode: bedrock` switches to Bedrock-oriented combat, damage, and regeneration rules without attack cooldown; strict oracle parity remains unverified.
- **World Format and Worldgen**. The Overworld stores blocks in 24 vertical sections (`16×16×384`, `Y = -64..319`). The server uses CRC-32-verified **`LWR2 v6`** paletted region storage, supports Anvil `.mca` conversion, and includes Pure-Goose generators for the **Overworld**, **Nether**, and **End**. A compatible SteelMC bridge can generate the **Overworld**. The world layer also handles hot chunk, light, and redstone kernels, weather, pistons, interactive blocks, and gravity and fluid flow. [Worldgen setup](#world-generation-and-steelmc)
- **Unified Resource Pack System (`src/protocol/resourcepack.goose`)**:
  - **Java Edition (`26.3`, Protocol `777`)**: Pushes validated HTTP/HTTPS resource pack URLs with 40-char hex SHA-1 digest, `mandatory` enforcement, and optional prompt text during Configuration via `CB_CFG_RESOURCE_PACK_PUSH` (`0x09`).
  - **Bedrock Edition (`26.66`, Protocol `2225`)**: Loads unpacked folder packs (auto-packaged on the fly with a built-in pure-Goose **STORED ZIP** packager) or pre-packaged `.zip` / `.mcpack` archives and streams them in 128 KiB chunks with SHA-256 verification over the Protocol `2225` handshake (`ResourcePacksInfo` → `ResourcePackDataInfo` → `ResourcePackChunkData` → `ResourcePackStack` with wildcard `"*"` `BaseGameVersion`).
- **Networking & Cross-Play (`src/protocol/`)**: Java Edition `26.3` TCP (`777`) Handshake/SLP/Login/Configuration/Play, container quick-move & Locator Bar (`CB_PLAY_WAYPOINT`), Bedrock Edition `26.66` NetherNet (HTTP/SDP + STUN/DTLS/SCTP) + RakNet v11 (`2225`) with SubChunk streaming, `AvailableCommands` (`0x4C`), `LevelSoundEvent` (`0x7B`) / `PlaySound` (`0x56`), canonical `35,723`-state block conversion (including `huge_mushroom_bits`), batched cross-edition sync, online-mode C99 crypto, Ely.by + Mojang skins, and non-blocking `SkinBridge` HD RGBA downscaler.
- **Entities & AI (`src/entity/`)**: Edition-agnostic player state, respawn & atomic JSON persistence, boats & minecarts, 20 Hz cross-edition player-vs-player push, status effect wire sync, smooth item drops with instant pickup cleanup, XP orbs, packed `MobEntity` (336 B) & `Villager` (578 B) storage with pooled 3D A\\* pathfinding (`O(N log N)`), spatial hash grid collision pushing (`O(N)`), and projectile/TNT explosion simulation.
- **Gameplay, Commands & Security (`src/gameplay/`, `src/command/`, `src/plugin/`)**: Crafting (`2×2`/`3×3`), persistent chests/furnaces/workstations, enchanting, combat/XP/loot tables, weighted DAG RBAC permissions, persistent `/op`, `/deop` & `/whitelist` enforcement, `/tick` controls, runtime Anti-Cheat engine, built-in Java/Bedrock/console commands, and a cancellable Plugin Event Bus.
- **Interactive Terminal UI (`src/server/tui.goose`)**: Built-in full-screen TUI with scrollable log viewport and inline command prompt (`Up`/`Down`, `PgUp`/`PgDn`, `Enter`, `Ctrl+C`). Pass `--no-tui` for plain stdout/stderr logging.

---

## 🚀 Quick Start

### Prerequisites
- **[Goose](https://aardappel.github.io/goose/)** `v2026.5` or newer (`goose version`)
- **Python 3.10+** (for `tools/cli/run_ci.py`, `check_deps.py`, and codegen/difftest harnesses)
- A C99 compiler for `goose build`:
  - **Windows**: MSVC Build Tools (`cl.exe` / Visual Studio)
  - **Linux / macOS**: `gcc` or `clang`

### 1. Clone & Verify Toolchain

```bash
git clone https://github.com/Aofsnorth/LivingWorld-New.git
cd LivingWorld-New
goose version
goose toolchain
```

### 2. Run Unified Local CI or Test Suite

```bash
# Full local verification gate (format, typecheck, DAG, Goose tests, build, index check, Python tests, old-version grep)
python -X utf8 tools/cli/run_ci.py

# Or run the master Goose test suite directly
goose run tests/run_tests.goose
```

### 3. Build & Run Native Binary

The checked-in configuration listens on all IPv4 interfaces with authentication disabled for both editions. For same-machine testing, set `java.bind` and `bedrock.bind` to `127.0.0.1` in `config/config.yml` before starting the server. [Configuration](config/config.yml) · [Threat model](docs/security/THREAT_MODEL.md)

**Windows (PowerShell):**
```powershell
goose build -o livingworld.exe livingworld.goose
.\livingworld.exe --version
.\livingworld.exe --config config/config.yml
```

**Linux / macOS:**
```bash
goose build -o livingworld livingworld.goose
./livingworld --version
./livingworld --config config/config.yml
```

### 4. Connect Clients

- **Java Edition (`26.3`)**: Multiplayer → Direct Connection → `localhost:25565`
- **Bedrock Edition (`26.66`, retail `1.26.65`+)**: Servers → Add Server → `127.0.0.1` · Port `19132`

### 5. Utility CLI Tools

```bash
goose run tools/cli/versioncheck.goose    # Print supported LWVersion protocol matrix
goose run tools/cli/worldstat.goose       # Inspect saved level.json world metadata
goose run tools/cli/worldview.goose       # Inspect Bedrock subchunk & runtime ID mapping
goose run tools/cli/worldconvert.goose    # Convert chunk (0,0) between Anvil .mca and LWR2
goose run tools/cli/packconvert.goose     # Convert Java <-> Bedrock resource packs
goose run tools/cli/regdump.goose         # Dump canonical block/item registry mappings
```

### World Generation and SteelMC

A fresh clone builds with the Pure-Goose generator included. With the stock `world.type: overworld` config and no SteelMC library available, the startup log reports `worldgen=pure-goose-fallback` and the server generates chunks as players join and explore. The Nether and End always use Pure Goose.

To use SteelMC, keep `world.type: overworld` and supply a compatible bridge built for your platform and CPU architecture. The server build includes the loader and expects the bridge as a separate file. A bridge package is currently unavailable from this project's release page. [GitHub Releases](https://github.com/Aofsnorth/LivingWorld-New/releases)

On Windows, run this from the checkout root after building. Replace the example path with the path to your DLL.

```powershell
Remove-Item Env:LW_WORLDGEN -ErrorAction SilentlyContinue
$env:LW_STEEL_BRIDGE_PATH = 'C:\path\to\steel_bridge.dll'
.\livingworld.exe --config config/config.yml --no-tui
```

On Linux or macOS, leave `LW_WORLDGEN` unset and set `LW_STEEL_BRIDGE_PATH` to the absolute path of your compatible `libsteel_bridge.so` or `libsteel_bridge.dylib` before launching `./livingworld`.

The startup log reports `worldgen=steelmc-native` when the bridge loads. The server can still use Pure Goose for a chunk if native generation fails. When switching from an existing Pure-Goose world, choose a new `world.directory` if you want a world generated entirely with the new backend. Existing saved chunks keep their terrain and may form visible borders with newly generated chunks.

---

## ⚙️ CLI Flags & Commands

### CLI Flags

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--version` | `false` | Print tab-separated `LWVersion` matrix and exit without binding sockets |
| `--config <path>` | `config/config.yml` | Path to server YAML configuration file |
| `--no-tui` | `false` | Disable full-screen TUI and run plain console logging |
| `--debug-chunks` | `false` | Enable verbose chunk streaming diagnostics |
| `--ticks <n>` | `0` *(infinite)* | Run `n` deterministic 20 Hz ticks and shut down cleanly (CI / benchmark mode) |
| `--trace-damage` | `false` | Emit Java damage-related packet enqueue ticks and raw payload hex for local differential testing |
| `--bench-metrics` | `false` | Emit per-tick work duration (`LW_BENCH work_ns`), online count and monotonic timestamp |

### Built-In Server Commands

`/help` · `/list` · `/lwversion` · `/time <set|add>` · `/weather <clear|rain|thunder>` · `/gamemode <mode> [player]` · `/give <player> <item> [count]` · `/effect <player> <effect|clear> [seconds] [amplifier]` · `/xp <add|set>` · `/setblock <x> <y> <z> <block>` · `/fill <x1> <y1> <z1> <x2> <y2> <z2> <block>` · `/summon <mob> [x] [y] [z]` · `/op <player>` · `/deop <player>` · `/whitelist <on|off|add|remove|list>` · `/kick <player> [reason]` · `/perm` · `/tp` · `/say <msg>` · `/me <action>` · `/tick` · `/stop`

---

## 🛠️ Configuration

Server settings are loaded from [`config/config.yml`](./config/config.yml) and can be overridden at runtime with environment variables:

| Environment Variable | YAML Path | Default | Description |
| :--- | :--- | :--- | :--- |
| `LW_DEFAULT_GAMEMODE` | `defaultGamemode` | `0` | Default gamemode on first join (`0`=Survival, `1`=Creative, `2`=Adventure, `3`=Spectator) |
| `LW_DIFFICULTY` | `world.difficulty` | `peaceful` in the checked-in config | The auto-generated config uses `normal`. Supported values are `peaceful`, `easy`, `normal`, and `hard`. |
| `LW_ONLINE_MODE` | `java.onlineMode` | `false` | Enable Mojang session authentication & encryption for Java clients |
| `LW_SKIN_MODE` | `java.skinSource` | `auto` | Skin lookup provider (`auto`, `mojang`, `ely`, `off`, `none`) |
| `LW_MECHANICS_MODE` | `mechanics.mode` | `bedrock` in Bedrock-only mode, `java` otherwise | Gameplay rules follow the effective listener mode when the setting is omitted. |
| `LW_SPAWN_MODE` | `world.spawnMode` | `bedrock` in Bedrock-only mode, `java` otherwise | Selects the mob spawning rules. |

### Resource Packs for Both Editions

Place a Java ZIP, Bedrock `.mcpack`, or unpacked pack in the top level of `packs/`. LivingWorld discovers the source edition from its manifest at startup, serves the native pack, and converts supported PNG texture paths for the other edition. The source archive stays intact. Edition-specific UI, fonts, animations, models, shaders, sounds, scripts, and subpack overlays need edition-native assets.

Converted archives are reused from `.cache/resourcepacks/` when both the source and cached archive match their saved SHA-256 digests.

```yaml
resourcePacks:
  directory: "packs"
  autoDiscover: true
  javaHttpPort: 25567
  entries:
    - path: "packs/optional-cooldown.mcpack"
      editions: bedrock
      subpack: Crosshair
    - path: "packs/java-only.zip"
      editions: java
      required: true
```

Java downloads use TCP `25567` by default (`resourcePacks.javaBaseUrl` overrides the public origin when behind a reverse proxy). Bedrock downloads use its existing game connection. Restart LivingWorld after changing packs.

### Bedrock-Only Java Attack Indicator (BossEvent v2.3.0 vs. Quarantined v1.0.4/v1.0.5)

- **Opt-In BossEvent Cooldown HUD Candidate (`v2.3.0`, commit `49d7972`)**: Generate locally with `python tools/codegen/gen_bedrock_cooldown_pack.py --boss --download` to produce `.cache/bedrock-cooldown-boss/livingworld_bedrock_boss_cooldown.mcpack` (UUID `8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51`, sourced from the SHA-1-verified official Java `26.3` client sprites). Verified in `tools/difftest/bedrock_cooldown_fixture.py --boss` (zero Java pack offers, fresh + cached boss markers). Both the Java client JAR and generated archives stay out of Git and are never auto-installed.
- **Quarantined Legacy Packs (`v1.0.4` & `v1.0.5`)**: Running `python tools/codegen/gen_bedrock_cooldown_pack.py --download` reproduces the historical `v1.0.5` archive at `.cache/bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack` solely for standalone quarantine tests (`test_area13_sounds_hud.goose`, `bedrock_hud_quarantine.py`). `v1.0.4` displayed controller glyphs and `v1.0.5` shared the native tip channel without proving isolation; its reserved UUID is unconditionally rejected even if renamed or explicitly configured, and the server sends no synthetic tip-channel cooldown messages.

### Plugin Migration

LivingWorld has a native event bus (`src/plugin/`). Existing Paper/Bukkit, Nukkit, PocketMine-MP, Dragonfly, and proxy plugins require their host APIs and loaders. To inventory a source server's plugins without executing them, run:

```bash
python -B tools/cli/plugin_migration.py <plugin-directory>
```

---

## 🧪 Verification Gate & CI

### Local Unified CI (`tools/cli/run_ci.py`)

Run the full pre-merge verification gate in one command (builds into a temporary scratch path by default so worktrees stay clean):

```bash
python -X utf8 tools/cli/run_ci.py
```

The local verification gate covers the following checks. [Local CI runner](tools/cli/run_ci.py)

1. `goose format --check src tests tools livingworld.goose`
2. `goose check livingworld.goose` & `goose check tests/run_tests.goose`
3. `python tools/cli/check_deps.py` (9-layer DAG & protocol isolation enforcement)
4. `goose run tests/run_tests.goose`
5. `goose build -o <temp>/livingworld livingworld.goose`
6. Standalone Goose area and parity suites registered in the runner
7. `python tools/codegen/gen_indexes.py --check`
8. `python -X utf8 tools/cli/wp_status.py --check-ownership`
9. Python `unittest` suites across `tools/{cli,codegen,difftest,oracle}`
10. Source line caps and legacy protocol or version strings

### GitHub Actions Workflow

Every push to `main` and pull request runs 7 hardened jobs in [`.github/workflows/ci.yml`](./.github/workflows/ci.yml) (40-char SHA-pinned actions, least-privilege permissions, SHA-256 verified Goose `v2026.5` downloads):

| # | Job | Runner | What It Verifies |
| ---: | :--- | :--- | :--- |
| 1 | `Workflow hygiene & security check` | Ubuntu | Action SHA pinning, `persist-credentials: false`, timeouts, zero tracked `.bin`/`.pem`/`.key`/`.exe`/`.dll` |
| 2 | `Code quality & architecture guardrails` | Ubuntu | `goose format --check`, `src/` `<= 2000`-line module cap, clean `tools/` layout, `py_compile`, `check_deps.py` + unit tests |
| 3 | `Static typecheck (server, tests & CLI tools)` | Ubuntu | `goose check` on `livingworld.goose`, `tests/run_tests.goose`, `test_fluid_parity.goose`, `test_door_parity.goose`, and all `tools/cli/*.goose` |
| 4 | `Protocol & parity scenarios validation` | Ubuntu | JSON schema validation across `tools/difftest/scenarios/*.json`, `docs/PARITY.md`, `tools/README.md` |
| 5–7 | `Build & Test` (3-OS matrix) | Ubuntu · Windows · macOS | Toolchain check, `gen_bedrock_cooldown_pack.py --download`, `run_tests.goose`, standalone parity tests (`test_area13_sounds_hud`, `test_fluid_parity`, `test_door_parity`), native `goose build`, and `./livingworld --version` smoke test |

---

## 🤝 Contributing & Engineering Standards

All human contributors and AI coding agents must follow **LivingWorld-New Engineering Constitution V2** ([`AGENTS.md`](./AGENTS.md)) and its modular governance hierarchy:
- **Modular Standards ([`docs/standards/`](./docs/standards/))**: On-demand engineering standards `01..08` (`01-governance-and-agent-contract.md` through `08-docs-review-dod-and-references.md`) plus `MIGRATION_MAP.md`.
- **Architecture & Security Records**: [`docs/adr/`](./docs/adr/) (Architecture Decision Records) and [`docs/security/`](./docs/security/) (threat models and trust boundaries).
- **Scoped High-Hazard Rules**: Directory-scoped `src/*/AGENTS.md` files governing high-hazard subsystems ([`src/native/AGENTS.md`](./src/native/AGENTS.md), [`src/protocol/AGENTS.md`](./src/protocol/AGENTS.md), [`src/plugin/AGENTS.md`](./src/plugin/AGENTS.md), [`src/command/AGENTS.md`](./src/command/AGENTS.md), and [`src/server/AGENTS.md`](./src/server/AGENTS.md)).

Core requirements:

1. **Strict Acyclic Layering & Protocol Isolation**: Never introduce upward/cyclic imports across `src/` layers, and never import `src/protocol/*` from domain layers.
2. **Self-Contained Package Layout**: Keep all Goose modules and native C99 shims/data inside `src/` with package-relative paths in `src/lw.build`.
3. **Conventional Commits 1.0.0**: Every commit must follow `<type>(<scope>): <imperative summary>`.
4. **Pre-Commit Verification Gate**: Pass [`tools/cli/run_ci.py`](./tools/cli/run_ci.py), `tools/cli/check_governance.py`, and all applicable checks in [`AGENTS.md`](./AGENTS.md) before committing. Keep binaries, `.cache/`, and Mojang assets out of Git.

---

## 📄 License

Licensed under the [MIT License](./LICENSE).
