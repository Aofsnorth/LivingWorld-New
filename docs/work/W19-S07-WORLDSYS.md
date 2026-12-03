# W19-S07 World Systems & FX Parity Report (`wp/w19-s07-worldsys-fx`)

- **Baseline HEAD**: `be4614cdf96b1e31347939e75b7985023fffec0f` (`main`)
- **Worktree / Branch**: `.cache/wt_w19/W19-S07` / `wp/w19-s07-worldsys-fx`
- **Oracle Targets**: Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`, Data Pack `121.0`, Resource Pack `97.1`) and Bedrock Edition `26.66` (Protocol `2225`).

## 1. Subagent Audit Matrix (W19-S07-A01..A10)

| Subagent | Domain | Owned Files Audited | Oracle Evidence | Status |
|---|---|---|---|---|
| **A01** | Lighting & Skylight | `src/world/light/{core,single,incremental,recompute_3x3}.goose`, `src/world/world/lighting.goose` | `WS3.md`, `S7_WORLD_SYSTEMS_FX.md` | **Fixed**: Extended `verify_border_integrity` in `light/core.goose` to check all 4 horizontal borders (`E/W/S/N`) + sky/block bounds `[0..15]`; added assertions in `test_area12_ws3_light.goose`. |
| **A02** | World Time & Weather | `src/world/weather.goose`, `src/world/weather_time.goose` | `WS1.md`, `W11-ISO-WEATHER-01.md` | **Verified**: `24000`-tick day cycle, `8` moon phases, dual-timer `VanillaWeatherCycle`, multiplicative `getThunderLevel`, sky darkening `[0..11]`, lightning roll `1/100000`. |
| **A03** | Sleep & Night Skip | `src/world/weather_sleep.goose`, `src/world/world/tick.goose` | `WS1.md` (`SleepStatus.java`) | **Verified**: Clear `[12542..23459]`, Rain `[12010..23991]`, Thunder always, `100`-tick deep sleep, `playersSleepingPercentage`, monotonic `next_morning_time`. |
| **A04** | Block & Support Rules | `src/world/world/{blocks,support,support_place,support_predicates}.goose` | `W8-B2-SUPPORT-01.md`, `W8-PARITY-BLOCKS-01.md` | **Verified**: 6-neighbor update order, sturdy top/bottom/center support predicates, directional wall/floor/ceiling placement. |
| **A05** | Chunks, Tickets & Scheduler | `src/world/world/{chunks,scheduler,tick,types}.goose`, `src/world/persistence/tickets.goose` | `WS2.md`, `WS4.md`, `WS7.md` | **Verified**: Ticket levels (`<=31` EntityTicking, `32` BlockTicking, `33` Border, `>=34` Inaccessible), Portal `300t`/Unknown `1t` TTL, `OrderedScheduledTick` min-heap priority + sub-tick ordering. |
| **A06** | World Persistence & Recovery | `src/world/persistence/{chunks,meta}.goose`, `src/world/persistence_upgrade.goose` | `WS4.md`, `WS5.md` | **Verified**: Atomic `write_file_atomic` temp-write + rename, LWR2 v6 zlib 32x32 regions, `level.json` `DataVersion=5023`, quarantine on corrupt region. |
| **A07** | NBT, SNBT & Conversion | `src/protocol/nbt/*.goose`, `src/world/{convert,convert_bedrock}.goose` | `WS5.md`, `WS6.md` | **Verified**: All 13 NBT tags across 4 formats (Java/Bedrock Disk & Network), `512`-depth cap, SNBT heterogeneous lists, Anvil `.mca` `5023`, Bedrock LevelDB keys & `StorageVersion=10`. |
| **A08** | Sounds, Triggers & Timing | `src/entity/sound/{blocks,mob,effects_map}.goose` | `FX1.md`, `W8-B2-SOUNDS-DIFFS-01.md` | **Verified**: `11` `SoundCategory` values (`UI=10`), `max(16, 16*volume)` attenuation, `floor(coord*8)` quantization, deterministic seed progression. |
| **A09** | Particles & Visual FX | `src/entity/sound/particles.goose` | `FX2.md`, `W10-PARTICLE-GEYSER-01.md` | **Verified**: `128` Java `26.3` particle IDs, `ParticlePayloadKind` descriptors, `32m` normal / `512m` long-distance culling. |
| **A10** | Animations, Poses & HUD/FX | `src/entity/sound/{poses.goose,sound.goose}` | `FX3.md`, `S7_WORLD_SYSTEMS_FX.md` | **Fixed**: Completed `pose_name` for all `18` Java `26.3` `Pose` enum values (`croaking`..`inhaling`); added assertions in `test_area13_fx3_anim_meta.goose`. |

## 2. Open Non-Owned Interface Change Requests (Tracked)
- `src/protocol/java_packets/`: `minecraft:initialize_border` (`44`), `minecraft:set_border_size` (`92`), `minecraft:set_title_text` (`116`) wiring (per `S7_WORLD_SYSTEMS_FX.md` & `WS7.md`).
- `src/gameplay/blocks.goose`: directional `light_face_occludes(state, dir)` bitmask for slabs/stairs/trapdoors (`WS3.md`).

## 3. Verification Gates
- `goose format --check src tests tools livingworld.goose` — **PASS**
- `goose check livingworld.goose` — **PASS**
- `goose check tests/run_tests.goose` — **PASS**
- `goose build -o .cache/tmp/w19_s07/livingworld.exe livingworld.goose` — **PASS**
- `python tools/cli/check_deps.py` — **PASS** (`0` violations, `0` cycles)
- `python tools/codegen/gen_indexes.py --check` — **PASS**
- `python -X utf8 tools/cli/wp_status.py --check-ownership` — **PASS** (`0` orphans/duplicates)
- Area 12 & Area 13 suites (`12/12` standalone `.goose` suites) — **PASS**
