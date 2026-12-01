# LivingWorld-New Version Migration Recon

> Audited: 2026-11-28 against official Mojang Java Edition `26.3` data generator reports (`server.jar` SHA1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`), official Mojang `bedrock-protocol-docs` tags `v1.26.51` (protocol `2193`) and `v1.26.66` (protocol `2225`), and BDS `1.26.66.1`.

## 1. Old vs. New Target Versions

| Edition | Old Target in Repo | New Stable Target | Delta |
| :--- | :--- | :--- | :--- |
| **Java Edition** | `26.3` (Protocol `777`) | **`26.3` "Wilderness Bound"** (Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`) | Already on `26.3` / `777`; fix 575 `k_bname_default_state` mismatches, explosion particle ID bug (`22 -> 29`), pack format (`55 -> 97.1`), `KnownPacks` config handshake, `DataVersion`/`version_history`, and Wilderness Bound gameplay parity |
| **Bedrock Edition** | `26.52` / `1.26.50` (Protocol `2193`) | **`26.66` / `1.26.66`** (Protocol `2225`) | Full protocol replacement `2193 -> 2225`, 6 wire-breaking packet updates, regenerated block runtime IDs & item registry (`lw_bedrock_26_66_data.c`), delete `lw_bedrock_26_50_data.c` and all `2193`/`26.52`/`26.50` identifiers |

**Non-goals**: Java `26.4` (pre-release only), Bedrock `26.70` Preview (protocol `2259`), Bedrock experimental Ice Caves features, multi-version compatibility.

## 2. Historical Old Version Identifier Inventory (2026-11-28)

At that checkpoint, 192 occurrences of old Bedrock/version identifiers (`2193`, `26.52`, `26.50`, `26_50`, `v26-B`, `lw_br2193`, `1.26.40`) existed across 26 files. This is historical inventory, not a current grep result:
- **Version Matrix & Build**: `src/core/version.goose` (`bedrock_protocol: 2193`, `bedrock_builds: "26.52"`, `label: "26 (B)"`, `v26-B`), `src/lw.build` (`native/data/lw_bedrock_26_50_data.c`).
- **Native C LUTs & FFI**: `src/native/data/lw_bedrock_26_50_data.c` (delete and replace with `lw_bedrock_26_66_data.c` + `lw_br2225_*` symbols), `src/protocol/blockconv.goose` (18 `extern fn` bindings).
- **Protocol Wire Strings & Handlers**:
  - `src/protocol/bedrock/raknet.goose:199` (`;1.26.50;`)
  - `src/protocol/bedrock/handshake.goose:30` (disconnect text)
  - `src/protocol/bedrock_packets/handshake.goose:65,79,202,225` (`"1.26.40"`, `"1.26.50"`)
  - `src/protocol/bedrock_packets/entities.goose:1124,1194` (`"1.26.50"`)
  - Comments in `src/protocol/bedrock_packets/*.goose`, `src/protocol/bedrock/*.goose`, `src/protocol/crossplay.goose`, `src/protocol/resourcepack.goose`, `src/core/auth/bedrock.goose`, `src/server/server.goose`.
- **Tests**: `tests/test_core.goose`, `tests/test_crossplay.goose`, `tests/test_registries.goose`. *(Keep `tests/test_core.goose:423-427` negative rejection test for legacy protocol `776`, and add negative rejection test for legacy Bedrock `2193`.)*
- **Docs & Tools**: `README.md`, `AGENTS.md`, `tools/regdump.goose`, `tools/worldview.goose`.
- **False positive excluded**: `src/native/lw_crypto.c:370` (`0x5b9cca4f7763e373ULL` SHA-512 constant).

## 3. Java Edition 26.3 Audit Findings

- **Registries (verified against official `generated/reports/`)**:
  - `minecraft:block`: `1,286` blocks, `35,723` states (0 block-name or property mismatches across `0..35722`).
  - **Gap**: `k_bname_default_state[1286]` in `src/native/data/lw_block_table_26_3.c` has **575 mismatches** vs `blocks.json` `"default": true` states (must be fixed by reproducible generator in `tools/`).
  - `minecraft:item`: `1,658` entries (exact match).
  - `worldgen/biome`: `67` entries (exact match, includes `minecraft:dappled_forest` at index `8`).
  - `minecraft:entity_type`: `161` entries (21 hardcoded in `src/protocol/java_packets/entities.goose`, all 21 match).
  - Synced Config Registries (`32` registries, `10,023 B`) and Synced Config Tags (`15` registries, `773` tags, `58,758 B`) in `src/native/data/lw_java_26_3_sync.c` match official `26.3` 1:1.
- **Protocol 777 Packet IDs**: All 64 defined constants in `src/protocol/java_packets/constants.goose` match `reports/packets.json` 1:1.
- **Concrete Bugs/Gaps**:
  1. **P0**: `src/protocol/java_packets/entities.goose:446` — `encode_explode` writes particle ID `22` (`dust_color_transition` in 26.3) instead of `29` (`explosion_emitter`).
  2. **P1**: `src/protocol/java/handshake.goose` — Configuration `KnownPacks` (`SB_CFG_KNOWN_PACKS = 7`) is not awaited before sending registry data; `SB_CFG_KEEP_ALIVE` replies with `CB_CFG_PING`.
  3. **P1**: `src/protocol/resourcepack.goose:56-60` — `pack_format` defaults to `55` instead of `97.1` (`min_format: [97, 1], max_format: [97, 1]`).
  4. **P1**: `src/world/persistence.goose` & `src/world/convert.goose` — missing `DataVersion: 5023` and `version_history` metadata.
  5. **Wilderness Bound 26.3 Gameplay**: `dappled_forest` + poplars, `abandoned_camp` + explorer maps, `*_cushion`, `straw_bed`, `*_concrete_stairs` / `*_concrete_slab`, data-driven `*_pottery_sherd` / `decorated_pot` exist in C tables but need Goose gameplay/recipe/interaction wiring.

## 4. Bedrock Edition 1.26.50–1.26.52 (2193) → 1.26.66 (2225) Protocol Diff

Verified via structural JSON diff of `Mojang/bedrock-protocol-docs` `v1.26.51` vs `v1.26.66` and all 16 `developer_notes/r26u6/*.md` files. All protocol changes occurred in `1.26.60` (protocol `2225`); `1.26.61`, `1.26.62`, `1.26.65`, and `1.26.66` had 0 packet changes.

- **Packet IDs**: **0 existing packet IDs changed**. 8 new packets added (`353..360`).
- **6 Mandatory Wire-Breaking Changes**:
  1. **`StartGamePacket` (`0x0B` → `LevelSettings`)** (`src/protocol/bedrock_packets/handshake.goose`): Insert `#11 Editor Level Migration Version` (`int8` = `0` `Legacy`) between `IsExportedFromEditor` (L171) and `DayCycleStopTime` (L172). Update `BaseGameVersion`/`GameVersion` to `"1.26.66"`.
  2. **`LevelChunkPacket` (`0x3A`)** (`src/protocol/bedrock_packets/chunks.goose:219`): Append `#7 Is Client Biome Update` (`bool` = `0`) immediately after `SerializedChunkData`.
  3. **`AddActorPacket` (`0x0D`)** (`src/protocol/bedrock_packets/entities.goose:744,828`): Append `#12 Passenger Block Data` optional absent (`u8` = `0`) after `ActorLinks` in `encode_add_actor_mob` and `encode_add_actor_falling_block`.
  4. **`AddPlayerPacket` (`0x0C`)** (`src/protocol/bedrock_packets/entities.goose:1331`): Insert `#14 Passenger Block Data` optional absent (`u8` = `0`) between `ActorLinks` and `DeviceId`.
  5. **`SerializedSkin` + `PlayerListPacket` (`0x3F`) + `PlayerSkinPacket` (`0x5D`)** (`src/protocol/bedrock_packets/entities.goose`): `PlayFabID` was **removed** from `SerializedSkin` and **moved** to `PlayerListAddEntry` right after `XUID`. Update `encode_player_list_add_skin`, `encode_player_skin`, and `decode_player_skin`.
  6. **`AnimatePacket` (`0x2C`)** (`src/protocol/bedrock_packets/entities.goose:1472`): Append `#4 Hand` (`uint8` = `0` `Mainhand`) after `SwingSource`.
- **Inventory Transactions (`0x1E`)**: `ItemUseOnActorInventoryTransaction` added `#4 Hand` (`uint8`) after `Slot`; `ItemReleaseInventoryTransaction` added `#5 Hand` (`uint8`) at end.
- **Block Runtime IDs (`us_1614728.md`)**: `minecraft:redstone_wire` added `redstone_north/east/south/west` (`none`/`side`/`up`) states, shifting FNV-sorted Bedrock block runtime IDs. Requires regenerating `lw_bedrock_26_66_data.c`.

## 5. Worldgen Audit Summary

- `src/native/steel_bridge.dll` (`SteelMC 0.16.0+mc26.3`) already targets **Java 26.3** for **Overworld** (including `dappled_forest`, `poplar*`, `red_shrub`, `shelf_mushroom`, `abandoned_camp`).
- **Gap**: `steel_bridge.dll` FFI only exposes Overworld; Nether and End currently use synthetic pure-Goose generators (`src/world/terrain.goose:425-538`).
- The old 20-seed/25-chunk proposal is superseded: acceptance requires at least 100 seeds × 100 chunks per dimension, all biomes and structure types, different generation orders, zero mismatches in block states, biomes, heightmaps, lighting, block entities, structure starts/references and initial entities. Historical Overworld results do not satisfy this gate. Investigate/expose Nether & End native worldgen from `D:\LivingWorld\native` if buildable; document limitations in `docs/BLOCKERS.md`.

## 6. Follow-up audit (2026-11-30)

- Mojang's live release manifest still lists Java 26.3 (snapshot 26.4-pre-2); local official JAR SHA1 matches. The latest Mojang Bedrock schema release is v1.26.66 (2026-11-18, protocol 2225). Exact opened URLs, revisions, and the read-only grep commands are in `BEDROCK_LOGIN_EVIDENCE.md`.
- Live non-generated target paths searched advertise 777/2225, with no old target literals found in that scoped search. Negative protocol-rejection tests and this migration history are intentionally retained. Generated data, save compatibility and complete registry/wire replacement still require verification; this is not a global zero-obsolete-support pass.
- Nine Bedrock source files cite gophertunnel v1.62.0 as 2225, although that revision actually declares 2193. Pinned v1.63.0 declares 2225/1.26.60. Audit each affected layout against the official stable schema and real runtime evidence instead of changing citations mechanically.
- `handshake_login.goose` pre-Cereal ResourcePackClientResponse fallback removed after official stable schema/changelog and gophertunnel v1.63.0 (`8c30047d86617a56e1f1871e3a1d47ec4f670d99`) audit. Canonical four variants, bounded lengths/counts, selector/name agreement, exact EOF, atomic output; negative vectors reject old bare status and u16 list count. Isolated combined snapshot session 69821 passes all five mandatory Goose gates and local smoke StartGame/PlayerSpawn. Not official BDS admission or full negotiation evidence.
- Official BDS startup evidence says NetherNet only. Existing RakNet tests are LivingWorld transport smoke, not official BDS gameplay verification. The six saved NetherNet Login failures have no StartGame/spawn; a legitimate authenticated control is required before further retries.

## 7. Wave 0 Re-Verification & F13 Old-Version Sweep (`2026-12-01`)

- Re-verified latest stable targets on `2026-12-01`: Java `26.3` (protocol `777`, data version `5023`, data pack `121.0`; `26.4` is Pre-Release 2) and Bedrock `26.66` (`1.26.66`, protocol `2225`, `Mojang/bedrock-protocol-docs` tag `v1.26.66`; `26.70` is Preview).
- Official intermediate changelogs saved in `docs/changes/{java-26.1,java-26.2,java-26.3,bedrock-26.50-26.52,bedrock-26.60,bedrock-26.61-26.66}.md`.
- **F13 Owned-Path Sweep (`0` remaining old-version hits)**:
  - `src/core/version.goose`: Verified clean (`label: "26.3/26.66"`, Java `777` / `26.3`, Bedrock `2225` / `26.66`).
  - `src/protocol/bedrock_packets/handshake_login.goose`: Verified `"1.26.66"` wire strings and replaced 2 stale `gophertunnel v1.62.0` citations.
  - `src/protocol/java_packets/chunks.goose` & `containers.goose`: Cleaned stale `Protocol 774+`/`1.21.x`/`1.20.2+` comments.
  - `README.md`: Updated `LWVersion` labels to `26.3/26.66`.
  - `src/protocol/bedrock/nethernet/{signaling,signaling_http}.goose`: Cleaned remaining `26.60+` / `1.26.60+` comments to `26.66` (`2225`) on `wp/s1-oracle-bedrock-closure` (`b72317f` base); `0` live old-version hits across Squad 1 owned paths (`run_ci.py` `old_version_grep` PASS).
  - Non-owned ICRs logged in `docs/work/F13.md` for coordinated sweep.
