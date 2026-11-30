# LivingWorld-New Version Migration Recon

> Audited: 2026-11-28 against official Mojang Java Edition `26.3` data generator reports (`server.jar` SHA1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`), official Mojang `bedrock-protocol-docs` tags `v1.26.51` (protocol `2193`) and `v1.26.66` (protocol `2225`), and BDS `1.26.66.1`.

## 1. Old vs. New Target Versions

| Edition | Old Target in Repo | New Stable Target | Delta |
| :--- | :--- | :--- | :--- |
| **Java Edition** | `26.3` (Protocol `777`) | **`26.3` "Wilderness Bound"** (Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`) | Already on `26.3` / `777`; fix 575 `k_bname_default_state` mismatches, explosion particle ID bug (`22 -> 29`), pack format (`55 -> 97.1`), `KnownPacks` config handshake, `DataVersion`/`version_history`, and Wilderness Bound gameplay parity |
| **Bedrock Edition** | `26.52` / `1.26.50` (Protocol `2193`) | **`26.66` / `1.26.66`** (Protocol `2225`) | Full protocol replacement `2193 -> 2225`, 6 wire-breaking packet updates, regenerated block runtime IDs & item registry (`lw_bedrock_26_66_data.c`), delete `lw_bedrock_26_50_data.c` and all `2193`/`26.52`/`26.50` identifiers |

**Non-goals**: Java `26.4` (pre-release only), Bedrock `26.70` Preview (protocol `2259`), Bedrock experimental Ice Caves features, multi-version compatibility.

## 2. Old Version Identifier Inventory (To Be Replaced/Deleted)

Across the repo, 192 occurrences of old Bedrock/version identifiers (`2193`, `26.52`, `26.50`, `26_50`, `v26-B`, `lw_br2193`, `1.26.40`) exist across 26 files:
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
- Phase 1 will verify Overworld chunk-hash parity against the official Java `26.3` `server.jar` (`>= 20 seeds x 25 chunks`) and investigate/expose Nether & End native worldgen from `D:\LivingWorld\native` if buildable, or log any upstream SteelMC limitation in `docs/BLOCKERS.md`.

## 6. F13 Old-Version Sweep Status (`2026-12-01`, branch `wp/f13`)

- **Exclusive Targets Verified**: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`) and Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`).
- **Owned-Path Sweep (`0` remaining old-version hits)**:
  - `src/core/version.goose`: Verified clean (`label: "26.3/26.66"`, Java `777` / `26.3`, Bedrock `2225` / `26.66`).
  - `src/protocol/bedrock_packets/handshake_login.goose`: Verified `"1.26.66"` wire strings (no `"1.26.40"` present on `wp/f13`); replaced 2 stale `gophertunnel v1.62.0` citations with `Protocol 2225 / Mojang bedrock-protocol-docs v1.26.66`.
  - `src/protocol/java_packets/chunks.goose`: Replaced 5 stale `Protocol 774+`, `1.21.5+`, and `1.20.2+` comments with `Java 26.3 / Protocol 777`.
  - `src/protocol/java_packets/containers.goose`: Replaced stale `Java 1.21.2+` comment with `Java 26.3 (Protocol 777)`.
  - `README.md`: Replaced stale `26 (B)` `LWVersion` table labels with `26.3/26.66`.
- **Non-Owned Hits Logged as ICRs in `docs/work/F13.md`**:
  - `packs/livingworld_java_cooldown/` (tracked on `wp/f13` with `min_engine_version: [1, 21, 0]`; coupled to non-owned `src/server/server.goose` & `tests/test_area13_sounds_hud.goose`).
  - Legacy pre-Cereal `u16le` fallback in `handshake_login.goose:164,196-215` (coupled to positive assertion in non-owned `tests/test_area13_sounds_hud.goose:314-321`).
  - 24 stale `gophertunnel v1.62.0` comments across 7 non-owned Bedrock protocol files, 7 stale `26.60+`/`Protocol 880+` comments, and 8 stale Java `1.20+`/`1.21.5+`/`774+` comments.
  - Intentional negative rejection tests (`tests/test_core.goose`, `tests/test_area01_java_protocol.goose`, `tests/test_area02_bedrock_protocol.goose`, `tests/test_area13_sounds_hud.goose`, `tests/test_area14_crossplay.goose`, `tests/test_entity.goose`) and historical migration docs are preserved.

