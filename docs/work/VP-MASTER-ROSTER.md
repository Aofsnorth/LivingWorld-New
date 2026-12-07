# LivingWorld-New 100-Subagent Vanilla Parity Master Roster (`VP-WAVE-1`)

- **Orchestrator**: Prime Orchestrator (Main Chat `de9310e0-8f4b-4f9a-a384-e4444ec7c72b`)
- **Baseline HEAD**: `3fee7e9` (`docs(readme): sync wave 104i status`, CI Run `47643074682` GREEN)
- **Targets**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`, DP `121.0`, RP `97.1`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`)
- **Total Assigned Subagents**: `100` (10 Squads × 10 Agents, Ports `20000–29999`)
- **Resource Policy**: No concurrent `goose build` / `goose run` / `server.jar` in worker lanes; exclusive build/test/oracle/benchmark locks held by Prime Orchestrator.

## Squad 1 — Foundation, Oracle & Infrastructure (`20000–20999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 0 | F01 | VP-F01 | 20000 | `src/core/version.goose`, `tools/codegen/`, `docs/work/VP-F01.md` |
| 1 | F02 | VP-F02 | 20100 | `tools/oracle/run_java_oracle.py`, `tools/oracle/java_pool.py`, `docs/work/VP-F02.md` |
| 2 | F03 | VP-F03 | 20200 | `tools/oracle/bds_pool.py`, `tools/difftest/bedrock_oracle_probe.py`, `docs/work/VP-F03.md` |
| 3 | F04 | VP-F04 | 20300 | `tools/difftest/difftest_core.py`, `docs/work/VP-F04.md` |
| 4 | F05 | VP-F05 | 20400 | `tools/difftest/difftest.py`, `tools/difftest/damage_feedback.py`, `docs/work/VP-F05.md` |
| 5 | F06 | VP-F06 | 20500 | `tools/difftest/java_bot.py`, `tools/difftest/tick_lockstep.py`, `docs/work/VP-F06.md` |
| 6 | F07 | VP-F07 | 20600 | `tools/difftest/coverage_report.py`, `tools/difftest/runtime_coverage.py`, `docs/work/VP-F07.md` |
| 7 | F08 | VP-F08 | 20700 | `tools/difftest/fuzzer.py`, `docs/work/VP-F08.md` |
| 8 | F09 | VP-F09 | 20800 | `tools/difftest/gen_registry_scenarios.py`, `docs/work/VP-F09.md` |
| 9 | F10 | VP-F10 | 20900 | `tools/cli/check_deps.py`, `tools/cli/check_governance.py`, `tools/cli/wp_status.py`, `docs/work/VP-F10.md` |

## Squad 2 — World Generation (`21000–21999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 10 | WG01 | VP-WG01 | 21000 | `src/core/java_rng.goose`, `docs/work/VP-WG01.md` |
| 11 | WG02 | VP-WG02 | 21100 | `src/world/worldgen/noise*`, `src/world/worldgen/density*`, `docs/work/VP-WG02.md` |
| 12 | WG03 | VP-WG03 | 21200 | `src/world/worldgen/biome*`, `docs/work/VP-WG03.md` |
| 13 | WG04 | VP-WG04 | 21300 | `src/world/worldgen/surface*`, `src/world/worldgen/carver*`, `src/world/worldgen/cave*`, `docs/work/VP-WG04.md` |
| 14 | WG05 | VP-WG05 | 21400 | `src/world/worldgen/structure*`, `src/world/worldgen/jigsaw*`, `docs/work/VP-WG05.md` |
| 15 | WG06 | VP-WG06 | 21500 | `src/world/worldgen/nether*`, `docs/work/VP-WG06.md` |
| 16 | WG07 | VP-WG07 | 21600 | `src/world/worldgen/end*`, `docs/work/VP-WG07.md` |
| 17 | WG08 | VP-WG08 | 21700 | `src/world/chunk.goose`, `src/world/chunk_sections.goose`, `docs/work/VP-WG08.md` |
| 18 | WG09 | VP-WG09 | 21800 | `src/world/terrain*`, `src/world/dimension.goose`, `docs/work/VP-WG09.md` |
| 19 | WG10 | VP-WG10 | 21900 | `src/native/lw_steel_bridge.c`, `tools/difftest/worldgen_diff.py`, `docs/work/VP-WG10.md` |

## Squad 3 — Block Physics & Redstone (`22000–22999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 20 | BP01 | VP-BP01 | 22000 | `src/world/crack.goose`, `src/world/crack_support.goose`, `docs/work/VP-BP01.md` |
| 21 | BP02 | VP-BP02 | 22100 | `src/gameplay/blocks.goose`, `docs/work/VP-BP02.md` |
| 22 | BP03 | VP-BP03 | 22200 | `src/world/fluid.goose`, `src/world/fluid_flow.goose`, `src/world/fluid_state.goose`, `docs/work/VP-BP03.md` |
| 23 | BP04 | VP-BP04 | 22300 | `src/world/fire.goose`, `src/world/fire_flammability.goose`, `src/world/fire_tick.goose`, `docs/work/VP-BP04.md` |
| 24 | BP05 | VP-BP05 | 22400 | `src/entity/falling.goose`, `docs/work/VP-BP05.md` |
| 25 | BP06 | VP-BP06 | 22500 | `src/world/redstone.goose`, `src/world/redstone_dust*`, `docs/work/VP-BP06.md` |
| 26 | BP07 | VP-BP07 | 22600 | `src/world/redstone_components*`, `src/world/redstone_sensor*`, `docs/work/VP-BP07.md` |
| 27 | BP08 | VP-BP08 | 22700 | `src/world/redstone_piston*`, `src/world/piston*`, `docs/work/VP-BP08.md` |
| 28 | BP09 | VP-BP09 | 22800 | `src/world/randomticks/**`, `docs/work/VP-BP09.md` |
| 29 | BP10 | VP-BP10 | 22900 | `src/world/interact/**`, `docs/work/VP-BP10.md` |

## Squad 4 — Containers, Items & Crafting (`23000–23999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 30 | CI01 | VP-CI01 | 23000 | `src/gameplay/container/types.goose`, `src/protocol/java/play_actions_quickmove.goose`, `docs/work/VP-CI01.md` |
| 31 | CI02 | VP-CI02 | 23100 | `src/gameplay/item*`, `docs/work/VP-CI02.md` |
| 32 | CI03 | VP-CI03 | 23200 | `src/gameplay/crafting/**`, `docs/work/VP-CI03.md` |
| 33 | CI04 | VP-CI04 | 23300 | `src/gameplay/container/furnace.goose`, `docs/work/VP-CI04.md` |
| 34 | CI05 | VP-CI05 | 23400 | `src/gameplay/enchant*`, `docs/work/VP-CI05.md` |
| 35 | CI06 | VP-CI06 | 23500 | `src/gameplay/container/workstation_anvil.goose`, `src/gameplay/container/workstations.goose`, `docs/work/VP-CI06.md` |
| 36 | CI07 | VP-CI07 | 23600 | `src/gameplay/container/workstation_brewing.goose`, `src/gameplay/container/block_entities.goose`, `docs/work/VP-CI07.md` |
| 37 | CI08 | VP-CI08 | 23700 | `src/entity/drops/**`, `docs/work/VP-CI08.md` |
| 38 | CI09 | VP-CI09 | 23800 | `src/gameplay/experience*`, `docs/work/VP-CI09.md` |
| 39 | CI10 | VP-CI10 | 23900 | `src/gameplay/loot*`, `src/gameplay/container/structure_loot.goose`, `docs/work/VP-CI10.md` |

## Squad 5 — Mobs, AI & Pathfinding (`24000–24999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 40 | MB01 | VP-MB01 | 24000 | `src/entity/mob/lifecycle.goose`, `src/entity/mob/vanilla_registry.goose`, `docs/work/VP-MB01.md` |
| 41 | MB02 | VP-MB02 | 24100 | `src/entity/mob/passive_taming.goose`, `docs/work/VP-MB02.md` |
| 42 | MB03 | VP-MB03 | 24200 | `src/entity/mob/hostile_a.goose`, `src/entity/mob/hostile_b.goose`, `docs/work/VP-MB03.md` |
| 43 | MB04 | VP-MB04 | 24300 | `src/entity/piglin*`, `src/entity/boss/end_mobs.goose`, `docs/work/VP-MB04.md` |
| 44 | MB05 | VP-MB05 | 24400 | `src/entity/villager*`, `docs/work/VP-MB05.md` |
| 45 | MB06 | VP-MB06 | 24500 | `src/entity/raid*`, `docs/work/VP-MB06.md` |
| 46 | MB07 | VP-MB07 | 24600 | `src/entity/boss/dragon.goose`, `src/entity/boss/wither.goose`, `docs/work/VP-MB07.md` |
| 47 | MB08 | VP-MB08 | 24700 | `src/entity/mobspawn*`, `docs/work/VP-MB08.md` |
| 48 | MB09 | VP-MB09 | 24800 | `src/entity/pathfind/**`, `src/entity/mob/brain.goose`, `src/entity/mob/brain_goals.goose`, `docs/work/VP-MB09.md` |
| 49 | MB10 | VP-MB10 | 24900 | `src/entity/boat.goose`, `src/entity/vehicle/**`, `docs/work/VP-MB10.md` |

## Squad 6 — Player, Combat & Commands (`25000–25999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 50 | PL01 | VP-PL01 | 25000 | `src/entity/player/movement*`, `src/entity/player/physics*`, `docs/work/VP-PL01.md` |
| 51 | PL02 | VP-PL02 | 25100 | `src/entity/player/collision*`, `src/gameplay/anticheat/**`, `docs/work/VP-PL02.md` |
| 52 | PL03 | VP-PL03 | 25200 | `src/gameplay/combat/damage.goose`, `src/entity/combat_sim/explosions*.goose`, `docs/work/VP-PL03.md` |
| 53 | PL04 | VP-PL04 | 25300 | `src/gameplay/combat/weapons.goose`, `src/entity/combat_sim/projectiles*.goose`, `docs/work/VP-PL04.md` |
| 54 | PL05 | VP-PL05 | 25400 | `src/world/hunger.goose`, `src/entity/player/vitals*`, `docs/work/VP-PL05.md` |
| 55 | PL06 | VP-PL06 | 25500 | `src/protocol/java/respawn.goose`, `src/entity/player/lifecycle*`, `docs/work/VP-PL06.md` |
| 56 | PL07 | VP-PL07 | 25600 | `src/command/engine/dispatch*.goose`, `src/command/handlers/damage.goose`, `docs/work/VP-PL07.md` |
| 57 | PL08 | VP-PL08 | 25700 | `src/command/handlers/admin*.goose`, `src/gameplay/permission/**`, `docs/work/VP-PL08.md` |
| 58 | PL09 | VP-PL09 | 25800 | `src/command/handlers/player_meta*.goose`, `src/command/data/advancement*.goose`, `docs/work/VP-PL09.md` |
| 59 | PL10 | VP-PL10 | 25900 | `src/entity/player/types.goose`, `src/protocol/java_packets/entity_meta.goose`, `docs/work/VP-PL10.md` |

## Squad 7 — World Systems & Feedback (`26000–26999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 60 | WS01 | VP-WS01 | 26000 | `src/world/weather*`, `docs/work/VP-WS01.md` |
| 61 | WS02 | VP-WS02 | 26100 | `src/world/sleep*`, `src/world/bed*`, `docs/work/VP-WS02.md` |
| 62 | WS03 | VP-WS03 | 26200 | `src/world/portal*`, `docs/work/VP-WS03.md` |
| 63 | WS04 | VP-WS04 | 26300 | `src/world/light*`, `docs/work/VP-WS04.md` |
| 64 | WS05 | VP-WS05 | 26400 | `src/world/chunk_access.goose`, `src/world/chunk_compact.goose`, `docs/work/VP-WS05.md` |
| 65 | WS06 | VP-WS06 | 26500 | `src/world/persistence*`, `src/protocol/nbt.goose`, `docs/work/VP-WS06.md` |
| 66 | WS07 | VP-WS07 | 26600 | `src/world/border*`, `src/world/scoreboard*`, `docs/work/VP-WS07.md` |
| 67 | FX08 | VP-FX08 | 26700 | `src/entity/sound/**`, `docs/work/VP-FX08.md` |
| 68 | FX09 | VP-FX09 | 26800 | `src/protocol/java_packets/particles*`, `src/protocol/java_packets/animations*`, `docs/work/VP-FX09.md` |
| 69 | FX10 | VP-FX10 | 26900 | `src/gameplay/container/codec*.goose`, `src/world/convert*.goose`, `docs/work/VP-FX10.md` |

## Squad 8 — Java, Bedrock & Crossplay Protocols (`27000–27999`)
| # | Agent | WP ID | Port | Owned Paths |
|---:|---|---|---:|---|
| 70 | NET01 | VP-NET01 | 27000 | `src/protocol/java/handshake*`, `src/protocol/java/login*`, `docs/work/VP-NET01.md` |
| 71 | NET02 | VP-NET02 | 27100 | `src/protocol/java_packets/codec*`, `src/protocol/java/framing*`, `docs/work/VP-NET02.md` |
| 72 | NET03 | VP-NET03 | 27200 | `src/protocol/java/chunks.goose`, `src/protocol/java/registries*`, `docs/work/VP-NET03.md` |
| 73 | NET04 | VP-NET04 | 27300 | `src/protocol/crossplay/entities.goose`, `src/protocol/java/play_entities*`, `docs/work/VP-NET04.md` |
| 74 | NET05 | VP-NET05 | 27400 | `src/protocol/bedrock/nethernet/sctp*.goose`, `src/protocol/bedrock/nethernet/dtls*.goose`, `docs/work/VP-NET05.md` |
| 75 | NET06 | VP-NET06 | 27500 | `src/protocol/bedrock/handshake*.goose`, `src/protocol/bedrock/nethernet/signaling*.goose`, `docs/work/VP-NET06.md` |
| 76 | NET07 | VP-NET07 | 27600 | `src/protocol/bedrock_packets/**`, `docs/work/VP-NET07.md` |
| 77 | NET08 | VP-NET08 | 27700 | `src/protocol/blockconv.goose`, `src/protocol/crossplay/blocks*`, `docs/work/VP-NET08.md` |
| 78 | NET09 | VP-NET09 | 27800 | `src/protocol/skinbridge.goose`, `src/protocol/bedrock/cooldown_hud.goose`, `docs/work/VP-NET09.md` |
| 79 | NET10 | VP-NET10 | 27900 | `src/core/auth/**`, `docs/work/VP-NET10.md` |

## Squad 9 — Independent QA, Fuzzing & Coverage (`28000–28999`)
| # | Agent | WP ID | Port | Owned Paths (Audit/Scenarios/Reports) |
|---:|---|---|---:|---|
| 80 | QA01 | VP-QA01 | 28000 | `docs/work/VP-QA01.md` (Audit block & block_state runtime coverage) |
| 81 | QA02 | VP-QA02 | 28100 | `docs/work/VP-QA02.md` (Audit item, entity, effect, recipe runtime coverage) |
| 82 | QA03 | VP-QA03 | 28200 | `docs/work/VP-QA03.md` (Audit 60 gameplay diff scenarios & open diffs) |
| 83 | QA04 | VP-QA04 | 28300 | `docs/work/VP-QA04.md` (Audit raw packet, sound, observer feedback parity) |
| 84 | QA05 | VP-QA05 | 28400 | `docs/work/VP-QA05.md` (Audit 1000-scenario deterministic fuzzer plan & gaps) |
| 85 | QA06 | VP-QA06 | 28500 | `docs/work/VP-QA06.md` (Audit fuzz failure minimizer & reproduction artifacts) |
| 86 | QA07 | VP-QA07 | 28600 | `docs/work/VP-QA07.md` (Audit Bedrock E2E & statistical parity fixtures) |
| 87 | QA08 | VP-QA08 | 28700 | `docs/work/VP-QA08.md` (Audit persistence, NBT, crash-recovery verification) |
| 88 | QA09 | VP-QA09 | 28800 | `docs/work/VP-QA09.md` (Audit negative controls & comparator integrity) |
| 89 | QA10 | VP-QA10 | 28900 | `docs/work/VP-QA10.md` (Independent final parity rubric & honest gap audit) |

## Squad 10 — Performance, Security & Integration (`29000–29999`)
| # | Agent | WP ID | Port | Owned Paths (Audit/Reports) |
|---:|---|---|---:|---|
| 90 | PF01 | VP-PF01 | 29000 | `docs/work/VP-PF01.md` (Audit bench/RESULTS.md & A/B/B/A baseline) |
| 91 | PF02 | VP-PF02 | 29100 | `docs/work/VP-PF02.md` (Audit 20 Hz tick hot paths & bots20 <0.50ms) |
| 92 | PF03 | VP-PF03 | 29200 | `docs/work/VP-PF03.md` (Audit memory layout, stack usage, allocations) |
| 93 | PF04 | VP-PF04 | 29300 | `docs/work/VP-PF04.md` (Audit chunkgen throughput & SteelMC bridge overhead) |
| 94 | PF05 | VP-PF05 | 29400 | `docs/work/VP-PF05.md` (Audit network throughput, zlib/deflate, packet batching) |
| 95 | PF06 | VP-PF06 | 29500 | `docs/work/VP-PF06.md` (Audit spatial indexing & collision hot paths) |
| 96 | PF07 | VP-PF07 | 29600 | `docs/work/VP-PF07.md` (Audit 1h soak stability & memory drift evidence) |
| 97 | PF08 | VP-PF08 | 29700 | `docs/work/VP-PF08.md` (Audit native C, FFI & crypto security boundaries) |
| 98 | PF09 | VP-PF09 | 29800 | `docs/work/VP-PF09.md` (Audit cross-platform CI Linux/Win/macOS reliability) |
| 99 | PF10 | VP-PF10 | 29900 | `docs/work/VP-PF10.md` (Audit docs sync, ownership, release readiness) |
