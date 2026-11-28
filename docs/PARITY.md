# LivingWorld-New Vanilla & Cross-Play Parity Matrix

> **Target Versions (Exclusive):**
> - **Minecraft: Java Edition `26.3` ("Wilderness Bound")** — Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1` (`server.jar` SHA1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
> - **Minecraft: Bedrock Edition `26.66` (`1.26.66`)** — Protocol `2225` (RakNet v11, BDS `1.26.66.1`, `bedrock-protocol-docs` tag `v1.26.66`)
> - **Rejected Legacy Protocols:** Java `<= 776` (e.g. `775`, `776`) and Bedrock `<= 2193` (e.g. `1001`, `2193`) are explicitly rejected during login negotiation.

## Priority & Status Legend

- **Priority:**
  - **P0 (Blocker / Wire-Breaking):** Must work identically to vanilla `26.3` / `26.66` for clients to join, stay connected without disconnect/desync, and play core survival without corruption.
  - **P1 (Core Survival & Cross-Play):** Expected vanilla survival mechanics, Wilderness Bound `26.3` content, and full Java ↔ Bedrock cross-play parity.
  - **P2 (Polish & Extended Vanilla):** Secondary interactions, advanced redstone/AI edge cases, and non-blocking optimizations.
- **Status:** `Verified` (automated tests + spec match), `In Progress` (wired or partial, active parity work), `Tracked` (scoped gap or upstream limitation).

---

## Area 01 — Java Edition Protocol (`26.3` / Protocol `777`)

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Handshake, SLP & Login (`0x00`–`0x03`) | Protocol `777` only; zlib compression (`threshold=256`); LoginSuccess `0x02` + `16B` sessionId | Verified | `tests/test_crossplay.goose` TCP loopback login + `tests/test_core.goose` rejects `776` |
| **P0** | Configuration Registries & Tags | `32` synced registries (`10,023 B`), `15` tag registries (`773` tags, `58,758 B`) matching `generated/reports/` | Verified | Byte-exact match against `lw_java_26_3_sync.c` & headless Java `26.3` bot login |
| **P0** | Explosion Particle ID (`encode_explode`) | Particle ID `29` (`explosion_emitter`), not `22` (`dust_color_transition`) | In Progress | Packet unit test asserts VarInt `29` in `CB_PLAY_EXPLODE` payload |
| **P1** | Configuration `KnownPacks` & `KeepAlive` | Await `SB_CFG_KNOWN_PACKS` (`0x07`) before registry dump; reply `CB_CFG_KEEP_ALIVE` (`0x04`) not `CB_CFG_PING` | In Progress | Headless Java `26.3` bot completes Config phase with KnownPacks round-trip |
| **P1** | Play Packet IDs & Framing | All 64 constants in `src/protocol/java_packets/constants.goose` match `reports/packets.json` 1:1 (`SwingAnimation=123`, `Animate=2`) | Verified | `tests/test_crossplay.goose` wire assertions + `difftest.py` packet trace |
| **P2** | Locator Bar (`CB_PLAY_WAYPOINT`) & Tab List | `Waypoint` track/untrack packets; guarded when disabled | Verified | `tests/test_crossplay.goose` Locator Bar guard + live Java `26.3` client check |

---

## Area 02 — Bedrock Edition Protocol (`26.66` / Protocol `2225`)

| Priority | Feature / Requirement | Official 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | RakNet v11 & Login Negotiation | Unconnected Pong advertises `;1.26.66;` & protocol `2225`; Login rejects `<= 2193` | In Progress | `tests/test_crossplay.goose` UDP RakNet ping/login + negative `2193` test |
| **P0** | `StartGamePacket` (`0x0B`) | `LevelSettings` inserts `#11 EditorLevelMigrationVersion` (`i8=0`) between `IsExportedFromEditor` and `DayCycleStopTime`; `BaseGameVersion="1.26.66"` | In Progress | Wire byte-offset verification against `bedrock-protocol-docs` `v1.26.66` |
| **P0** | `LevelChunkPacket` (`0x3A`) & SubChunk v9 | Appends `#7 IsClientBiomeUpdate` (`bool=0`) after `SerializedChunkData`; SubChunk v9 heightmaps | In Progress | `tests/test_crossplay.goose` LevelChunk header/tail + SubChunk v9 assertions |
| **P0** | `AddActor` (`0x0D`) & `AddPlayer` (`0x0C`) | Inserts/appends `PassengerBlockData` optional absent (`u8=0`) after `ActorLinks` | In Progress | Packet decoder/encoder round-trip assertions in `tests/test_crossplay.goose` |
| **P0** | `SerializedSkin`, `PlayerList` (`0x3F`), `PlayerSkin` (`0x5D`) | `PlayFabID` removed from `SerializedSkin` and moved to `PlayerListAddEntry` immediately after `XUID` | In Progress | `encode_player_skin` / `decode_player_skin` & `PlayerList` wire tests |
| **P0** | `AnimatePacket` (`0x2C`) & `InventoryTransaction` (`0x1E`) | `Animate` appends `#4 Hand` (`u8=0`); `UseItemOnActor` & `ItemRelease` include `Hand` (`u8`) | In Progress | `tests/test_crossplay.goose` Animate & InventoryTransaction round-trips |
| **P1** | `ItemStackRequest` / `ItemStackResponse` & `PlayerAuthInput` | Embedded `ItemStackRequest` + `BlockActions` + `ItemInteractionData` parsing | Verified | `tests/test_crossplay.goose` cases 16, 19, 20 |
| **P2** | New `2225` Packets (`353..360`) | Graceful ignore/stub for optional clientbound/serverbound `2225` extension packets | Tracked | No disconnect or panic on unknown optional packet IDs |

---

## Area 03 — World Generation & Dimensions

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Overworld Native Worldgen (`SteelMC`) | `SteelMC 0.16.0+mc26.3` (`steel_bridge.dll`) generates `Y=-64..319`, `67` biomes incl. `dappled_forest` (index `8`), poplars, `abandoned_camp` | Verified | `tests/test_registries.goose` determinism check + chunk-hash parity vs Java `26.3` `server.jar` (`>= 20 seeds x 25 chunks`) |
| **P1** | Lazy Boot & Idle Unload | Zero worldgen at boot (`< 50 ms` startup, `~5.6 MB` RSS); `release_steel_if_idle` unloads after `3 s` | Verified | `tests/test_world.goose` + `--ticks 80` RSS benchmark |
| **P1** | Nether & End Dimensions | Vanilla-consistent Nether (`Y=0..127`) & End (`Y=0..255`) terrain and portal coordinate scaling (`8:1`) | In Progress | `tests/test_world.goose` dimension tests; upstream SteelMC limits logged in `docs/BLOCKERS.md` if applicable |
| **P2** | Structure Metadata & Explorer Maps | `abandoned_camp` placement & explorer map target lookup | Tracked | Structure locator unit tests & differential spot checks |

---

## Area 04 — Block Physics, Fluids, Lighting & Random Ticks

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Falling Blocks (`sand`, `gravel`, `anvil`) | Detach on unsupported tick, 20 Hz gravity arc, break into item drop when landing on non-solid blocks (e.g. `torch`), zero landing flicker | Verified | `tests/test_world.goose` + `difftest.py` `sand_falling_on_torch` scenario |
| **P1** | Water & Lava Fluids | Flow spread (water `7`, lava `3` Overworld / `7` Nether), source creation, lava + water → cobblestone / obsidian / stone | In Progress | `tests/test_world.goose` + `difftest.py` `lava_and_water_cobblestone` scenario |
| **P1** | Cross-Chunk Skylight & Blocklight | BFS light propagation across chunk borders, opacity attenuation (leaves `1`, water `1`, solid `15`), furnace/torch relight sync | In Progress | `tests/test_world.goose` BFS light tests + live Java/Bedrock visual check |
| **P2** | Random Ticks | Crop growth (`wheat` ages `0..7` on hydrated farmland), leaf decay with sapling/apple drops, grass/mycelium spread | In Progress | `tests/test_world.goose` + `difftest.py` `crop_growth_ticks` scenario |

---

## Area 05 — Redstone & Mechanisms

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P1** | Redstone Wire & Power Propagation | Signal strength `0..15`, directional connections (`north/east/south/west`), strong vs. weak power, Bedrock `2225` `redstone_wire` state sync | In Progress | `tests/test_world.goose` redstone propagation + `tests/test_registries.goose` `redstone_wire` LUT check |
| **P1** | Repeaters, Torches, Levers, Buttons & Plates | Tick-scheduled repeater delays (`2..8` game ticks), torch burnout/inversion, player/item pressure activation | In Progress | `tests/test_world.goose` scheduled tick assertions |
| **P1** | Pistons, Sticky Pistons & TNT | Push limit (`12` blocks), retraction of sticky targets, primed TNT fuse (`80` ticks) and explosion raycast | In Progress | `tests/test_world.goose` + `difftest.py` `piston_chain_and_redstone` scenario |
| **P2** | Comparators, Observers & Doors | Signal subtraction/comparison, block-state change pulse, double-door/trapdoor/fence-gate toggling | Tracked | Redstone unit tests in `tests/test_world.goose` |

---

## Area 06 — Containers, Crafting & Workstations

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Player Inventory & Chests | 46-slot Java / Bedrock inventory mapping, offhand (`window 119`), chest open/close/sync, drop contents on break | Verified | `tests/test_gameplay.goose`, `tests/test_crossplay.goose`, `difftest.py` `chest_open_and_sync` |
| **P0** | Furnaces & Smelting | Burn-time & cook-time (`200` ticks) simulation, `FURNACE` ↔ `FURNACE_LIT` cross-edition block state sync | Verified | `tests/test_gameplay.goose` + `difftest.py` `furnace_open_and_smelt` |
| **P1** | `2×2` & `3×3` Crafting + `26.3` Recipes | Vanilla shaped/shapeless recipes plus Wilderness Bound `26.3` blocks (`*_cushion`, `straw_bed`, `*_concrete_stairs`, `*_concrete_slab`, `decorated_pot`) | In Progress | `tests/test_gameplay.goose` recipe verification |
| **P1** | Enchanting Table & Anvil | Bookshelf level scaling (`0..30`), lapis cost, anvil repair/combine/rename XP cost | In Progress | `tests/test_gameplay.goose` + `difftest.py` `enchanting_table_and_anvil` |
| **P2** | Blast Furnace, Smoker, Brewing & Hoppers | `100`-tick specialized smelting, potion brewing recipes, hopper transfer cooldown (`8` ticks) | Tracked | Container unit tests in `tests/test_gameplay.goose` |

---

## Area 07 — Items, Enchantments, XP, Loot & Drops

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Canonical Item Registry (`1,658` items) | Exact 1:1 match with Java `26.3` `minecraft:item` (`0..1657`), max stack sizes, tool/armor attributes, block placement linkage | Verified | `tests/test_registries.goose` `test_item_registry_1658()` |
| **P0** | Item Drops & 20 Hz Physics | 360° SplitMix64 scatter, gravity/drag, merge/pickup radius, instant pickup cleanup (no ghost drops), `6000`-tick despawn | Verified | `tests/test_entity.goose` drop physics & pickup assertions |
| **P1** | Food Metadata (`40` foods) | Nutrition, saturation modifier, `always_edible` (`golden_apple`, `chorus_fruit`), eating ticks | Verified | `tests/test_registries.goose` + `tests/test_gameplay.goose` |
| **P1** | Enchantments & XP Curves | Vanilla XP-per-level thresholds (`0..15`, `16..30`, `31+`), Silk Touch, Fortune, Looting, Protection, Sharpness, Efficiency, Unbreaking | In Progress | `tests/test_gameplay.goose` XP & enchant math assertions |
| **P1** | Block & Mob Loot Tables | `1,089` block loot tables (Silk Touch, Fortune, Shears) and `24+` vanilla mob loot tables | Verified | `tests/test_registries.goose` `test_loot_tables_and_mobs()` |

---

## Area 08 — Player Lifecycle, Vitals, Movement & Combat

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Spawn, Respawn & Death | Safe spawn lookup, death drops, Java `CB_PLAY_RESPAWN` (VarInt gamemode) & Bedrock 3-way `Respawn` handshake | Verified | `tests/test_entity.goose` + `tests/test_crossplay.goose` |
| **P0** | Health, Armor, Fall Damage & Vitals | `20.0` HP, armor/toughness damage reduction, `0.5 s` invulnerability frames, fall distance `(d - 3.0)`, hunger/exhaustion/regen | Verified | `tests/test_gameplay.goose` + `tests/test_entity.goose` |
| **P1** | Combat & Knockback | Java attack cooldown + crits (`CB_PLAY_ANIMATE` action `4`), Bedrock spam-free hit registration, directional knockback, shield blocking | In Progress | `tests/test_entity.goose` + `tests/test_crossplay.goose` |
| **P1** | Player Persistence (`playerdata`) | Atomic JSON save/load by UUID (position, gamemode, inventory, health, food, XP, effects) | Verified | `tests/test_entity.goose` player persistence round-trip |
| **P2** | Status Effects & Swimming/Oxygen | Poison, Regeneration, Speed, Strength, Absorption, Fire Resistance, drowning oxygen ticks | In Progress | `tests/test_entity.goose` status effect tick & wire sync tests |

---

## Area 09 — Mobs, AI, Spawning & Pathfinding

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P1** | Mob Species & Metadata | `24+` passive/neutral/hostile mobs (`cow`, `pig`, `sheep`, `chicken`, `zombie`, `skeleton`, `creeper`, `enderman`, `husk`, `drowned`, `wither_skeleton`, `witch`, `phantom`, etc.) | Verified | `tests/test_entity.goose` + `tests/test_registries.goose` |
| **P1** | 3D A\* Pathfinding & Spatial Grid | Binary min-heap 3D A\* (`O(N log N)`), spatial hash grid (`O(N)`) entity collision pushing | Verified | `tests/test_entity.goose` pathfinding & spatial collision tests |
| **P1** | Natural Spawning & Despawning | Light-level & distance-ring spawning, hostile/passive mob caps, peaceful despawn | In Progress | `tests/test_entity.goose` mobspawn unit tests |
| **P2** | Mob Combat AI & Sound Queue | Skeleton bow projectiles, Creeper fuse/blast, Enderman aggro, ambient/hurt/death sound broadcasts | In Progress | `tests/test_entity.goose` + `tests/test_server.goose` |

---

## Area 10 — Persistence, Anvil Conversion & World Metadata

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | `LWR2` Region Persistence | CRC-32 verified chunk read/write, clean shutdown flush, corrupt-header rejection | Verified | `tests/test_world.goose` LWR2 round-trip & CRC check |
| **P1** | `DataVersion` & `version_history` | `level.json` & Anvil exports write `DataVersion: 5023` (Java `26.3`) and `version_history` metadata | In Progress | `tests/test_world.goose` level metadata serialization test |
| **P1** | Anvil `.mca` Conversion | Bidirectional `.mca` ↔ `LWR2` chunk conversion (`src/world/convert.goose`, `tools/worldconvert.goose`) | Verified | `tests/test_world.goose` Anvil round-trip tests |
| **P2** | Automatic Chunk Eviction | `world::evict_far_chunks` every `200` ticks (`10 s`) when players move or disconnect | Verified | `tests/test_world.goose` eviction assertions |

---

## Area 11 — Commands, Permissions (RBAC) & Admin Tools

| Priority | Feature / Requirement | Official 26.3 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Core Command Dispatcher | `/help`, `/list`, `/lwversion`, `/time`, `/weather`, `/gamemode`, `/give`, `/effect`, `/xp`, `/setblock`, `/fill`, `/summon`, `/op`, `/deop`, `/whitelist`, `/kick`, `/perm`, `/tp`, `/say`, `/me`, `/stop` | Verified | `tests/test_server.goose` command execution tests |
| **P1** | Weighted DAG RBAC & Access Lists | Hierarchical permission nodes, case-insensitive persistent `config/ops.txt` & `config/whitelist.txt` | Verified | `tests/test_core.goose` + `tests/test_gameplay.goose` |
| **P1** | Cross-Edition Autocomplete Trees | Java `CB_PLAY_COMMANDS` + Bedrock `AvailableCommands` (`0x4C`) synced with registered commands | Verified | `tests/test_crossplay.goose` `AvailableCommands` wire test |
| **P2** | Target Selectors (`@p`, `@a`, `@e`, `@s`) | Selector expansion and relative coordinates (`~`) across world/player commands | In Progress | `tests/test_server.goose` selector & relative-coord tests |

---

## Area 12 — Security, Anti-Cheat & Plugin Event Bus

| Priority | Feature / Requirement | Official 26.3 / 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Online-Mode & OIDC Crypto | Java AES-128-CFB8 + RSA-1024 PKCS#1 v1.5 + Mojang `hasJoined`; Bedrock P-384 ECDH/ES384 + OIDC `xname`/`xid` JWT (guest rejected) | Verified | `tests/test_core.goose` crypto & login payload test vectors |
| **P0** | Malformed Packet Bounds Safety | Zero panics/aborts on truncated VarInts, oversized strings, or deeply nested NBT in `src/protocol/` | Verified | `tests/test_crossplay.goose` bounds/codec tests |
| **P1** | Runtime Anti-Cheat Engine | Move speed setback (without false-positiving vanilla sprint-jump), combat reach/KillAura/autoclicker, block reach | Verified | `tests/test_crossplay.goose` case 12 + `tests/test_gameplay.goose` |
| **P1** | Cancellable Plugin Event Bus | `ServerStart`, `ServerStop`, `PlayerJoin`, `PlayerLeave`, `Chat`, `PlayerCommand`, `BlockBreak`, `BlockPlace`, `PlayerAttack`, `HostAction` | Verified | `tests/test_crossplay.goose` case 13 + `tests/test_server.goose` |

---

## Area 13 — Resource Packs, Skins & Audio/Particles

| Priority | Feature / Requirement | Official 26.3 / 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P1** | Java `26.3` Resource Pack Format | Default `pack_format` `97.1` (`min_format: [97, 1], max_format: [97, 1]`), replacing legacy `55` | In Progress | `src/protocol/resourcepack.goose` unit test + `tools/packconvert.goose` |
| **P1** | SkinBridge & Multi-Source Skins | Mojang + Ely.by + `skinSource="none"` fast-path; HD RGBA downscaler (`128×128`/`256×256` → `64×64`) | Verified | `tests/test_crossplay.goose` skinbridge & `skinSource` tests |
| **P1** | Cross-Edition Sound & Particle Relay | Java named sounds ↔ Bedrock `LevelSoundEvent` (`0x7B`) / `PlaySound` (`0x56`), block place/break/crack/destroy effects | Verified | `tests/test_crossplay.goose` cases 10 & 11 |
| **P2** | Live Resource Pack Serving (`g_packs`) | HTTP/chunked pack distribution during Java Configuration & Bedrock `ResourcePacksInfo`/`ResourcePackChunkData` | Tracked | End-to-end pack download test against Java `26.3` & Bedrock `26.66` |

---

## Area 14 — Cross-Play Translation & Unified Sync

| Priority | Feature / Requirement | Official 26.3 / 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Unified `LWVersion` Matrix | Java `26.3` (`777`) + Bedrock `26.66` (`2225`) exclusively; zero legacy `2193`/`26.52`/`26.50` identifiers | In Progress | `tests/test_core.goose` `test_version_resolution()` |
| **P0** | Block State LUT (`35,723` → `23,960`) | `lw_bedrock_26_66_data.c` (`lw_br2225_*` symbols), `BR_AIR = 18894`, `redstone_wire` directional states, waterlogged & light-blocker bitsets | In Progress | `tests/test_registries.goose` `test_bedrock_2225_assets_and_luts()` |
| **P0** | Bidirectional Event Relay | Block change, crack, destroy, chat, time, weather, sound, explosion, furnace lit state, PvP & player push | Verified | `tests/test_crossplay.goose` cross-edition relay suite |
| **P1** | Item & Biome Translation LUTs | `1,658` Java items ↔ Bedrock `2225` `ItemRegistry` round-trip; `67` Java biomes ↔ Bedrock biome IDs | In Progress | `tests/test_registries.goose` item & biome LUT assertions |

---

## Area 15 — Registries, Parity Docs & CLI Utilities

| Priority | Feature / Requirement | Official 26.3 / 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Java `26.3` Block Registry & Default States | `1,286` blocks, `35,723` states, `0` `k_bname_default_state` mismatches vs `blocks.json` (`"default": true`) | In Progress | `tests/test_registries.goose` `test_block_registry_35723()` |
| **P0** | Java `26.3` Items, Biomes & Entities | `1,658` items, `67` biomes (`dappled_forest` = `8`), `161` entity types | Verified | `tests/test_registries.goose` exhaustive biome/state/item checks |
| **P0** | Bedrock `26.66` (`2225`) Registry Verification | `23,960` states, `BR_AIR = 18894`, `redstone_wire` round-trip, item round-trip, baked `CustomBlocks`/`ItemRegistry` | In Progress | `tests/test_registries.goose` `test_bedrock_2225_assets_and_luts()` |
| **P1** | CLI Tools & Documentation Alignment | `README.md`, `AGENTS.md`, `docs/VERSION_MIGRATION.md`, `docs/PARITY.md`, `tools/regdump.goose`, `tools/worldview.goose` target `26.3`/`777` + `26.66`/`2225` exclusively | Verified | Zero stale `2193`/`26.52`/`26.50` refs + `goose format --check` |

---

## Area 16 — Performance, Differential Testing & Client Verification

| Priority | Feature / Requirement | Official 26.3 / 26.66 Target | Status | Verification Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **P0** | Pre-Commit Verification Gate & CI | `goose format --check`, `goose check` (server & tests), `goose run tests/run_tests.goose`, `goose build` pass on Ubuntu & Windows | Verified | GitHub Actions `.github/workflows/ci.yml` green on both OSes |
| **P0** | Zero-Heap 20 Hz Tick Determinism | No allocations in hot tick/packet loops; `< 50 ms` cold boot; `~5.6 MB` idle RSS; `<= 50 ms` per tick | Verified | `livingworld --no-tui --ticks 80` benchmark |
| **P1** | Differential Testing Harness (`difftest.py`) | Automated scripted bot comparison against official Java `26.3` `server.jar` across login, movement, physics, fluids, redstone, containers | In Progress | `python tools/difftest/difftest.py --scenario tools/difftest/scenarios/core_scenarios.json` |
| **P1** | Live Dual-Edition Client Smoke Test | Simultaneous Java `26.3` + Bedrock `26.66` client join, chunk render, block break/place, mob combat, inventory & chat sync | Tracked | Manual live client checklist prior to release tag |
