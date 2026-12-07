# VP-NET08: Java 26.3 <-> Bedrock 26.66 Block Conversion & Crossplay Audit

- **Agent**: NET08 (`sub_33`)
- **Date**: 2026-12-06
- **Owned paths**: `src/protocol/blockconv.goose`, `src/protocol/crossplay/blocks.goose`, `docs/work/VP-NET08.md`
- **Target parity**: Java 26.3 (Protocol 777) <-> Bedrock 26.66 (Protocol 2225, `k_br2225_rid_to_java`, 23,960 RIDs)
- **Code changes**: None required (verified bidirectional LUT symmetry; no divergent gameplay rules found)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Executive Summary

Both `src/protocol/blockconv.goose` and `src/protocol/crossplay/blocks.goose` preserve Java 26.3 canonical block states as the single source of truth with zero divergent gameplay rules between Java and Bedrock clients. Direct inspection of `src/native/data/lw_bedrock_26_66_data.c` (`k_br2225_rid_to_java`, length `23960`) confirmed that entries forwarded by `canonical_to_bedrock_renamed` without explicit reverse clauses in `bedrock_to_canonical_renamed` (`copper_wall_torch`, `attached_pumpkin_stem`, `attached_melon_stem`, `cave_vines_plant[berries=true]`) already round-trip accurately via the C LUT, while stem/tip plant collapses are inherent to Bedrock's combined block schema.

## 2. Verified Bijection & Mapping Audit (`src/protocol/blockconv.goose`)

- **Bounds-safe canonical fallback (`java_to_canonical:152-155`)**: Clamps out-of-range states (`< 0` or `>= blocks::state_count()`) to `blocks::AIR`. C helper `lw_br2225_bedrock_rid_to_java` bounds-checks `bedrock_rid >= LW_BR2225_RID_COUNT` returning `0` (air).
- **`copper_wall_torch` (`8682..8685`, `blockconv.goose:230-233`)**: Forward maps N/S/W/E to `[9849, 9848, 9847, 9846]`. Although omitted from `bedrock_to_canonical_renamed`, `k_br2225_rid_to_java` explicitly provides the exact inverse: `9849 -> 8682`, `9848 -> 8683`, `9847 -> 8684`, `9846 -> 8685` (and `9845 -> 8681` standing `copper_torch`).
- **Stems & vine plants (`blockconv.goose:234-249`)**:
  - Exact inverse via C LUT: `attached_pumpkin_stem` (`18239 -> 10068`), `attached_melon_stem` (`12486 -> 10072`), `cave_vines_plant[berries=true]` (`16330 -> 33658`).
  - Intentionally many-to-one with tip/head blocks (Bedrock merges plant body & tip into one block): `kelp_plant` (`18445 -> 13538 -> 18419`), `weeping_vines_plant` (`24360 -> 14032 -> 24334`), `twisting_vines_plant` (`24387 -> 14745 -> 24361`), `cave_vines_plant[berries=false]` (`33659 -> 12015 -> 33607`), `big_dripleaf_stem` (`33745..33752 -> [16425, 16409, 16417, 16433] -> [33714, 33721, 33729, 33737]`).
- **Doors right-hinge offset (`blockconv.goose:109, 358-360, 385-387`)**: Symmetric pair — forward adds `rid + 16` for `is_java_door_right_hinge(canonical)` and reverse calls `c_bedrock_rid_to_java(runtime_id - 16) + 4` for `is_bedrock_door_right_hinge(runtime_id)`.
- **Vines (`blockconv.goose:343-351, 365-376`)**: Bitmask remapping between Java `east/north/south/up/west` and Bedrock `south(1)/west(2)/north(4)/east(8)` is symmetric for horizontal faces; `bits == 0` maps back to `JAVA_VINE_MIN + 29` (ceiling `up=true` only).
- **Light gray glazed terracotta (`blockconv.goose:352-354, 377-382`)**: Correctly handles Bedrock `silver_glazed_terracotta` naming and clamps invalid low facing values (`< NORTH`) to `JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN`.
- **Inherently lossy Bedrock protocol mappings (cannot be bijective from layer-0 RID alone)**:
  - **Waterlogging (`waterlogged` property)**: Bedrock stores liquid in SubChunk storage **layer 1** rather than in layer-0 RIDs. `bedrock_to_canonical_renamed` always returns `waterlogged=false` (e.g. slabs, signs, leaves, hanging signs, small dripleaf, light blocks). `bedrock_is_waterlogged(canonical)` exposes `lw_br2225_java_is_waterlogged` for layer-1 encoding.
  - **`shulker_box` (`16845..16850`, 6 facings -> `7059` `undyed_shulker_box`)**: Bedrock stores shulker facing in block actor NBT; reverse maps `7059 -> 16849` (`facing=up`).
  - **Cauldrons (`21768..21788`)**: Bedrock fill levels `0..6` collapse to Java levels `1..3` (and `lava_cauldron` single state).
  - **Wall heads/skulls & beetroots**: Reverse drops `powered=true` (returns `powered=false`); `beetroot` growth `0..7` collapses into Java `age 0..3`.
  - **Items (`java_item_to_bedrock:398-426`)**: All 16 `*_bed` -> `421` (`white_bed` on reverse) and 16 `*_banner` -> `577` (`white_banner` on reverse); color resides in Bedrock aux/damage metadata. Visual fallbacks for Java-only items (`furnace_minecart`, `knowledge_book`, `debug_stick`, `spectral_arrow`, `tipped_arrow`) are lossy by design.

## 3. Crossplay Block Sync Audit (`src/protocol/crossplay/blocks.goose`)

- **Single source of truth**: Every sync function operates on canonical Java 26.3 block state IDs — zero divergent gameplay rules.
- **Cross-file gap — single-block waterlogging updates (`blocks.goose:44, 60, 396` -> `src/protocol/bedrock_packets/chunks_block_actors.goose:170-179`, outside owned paths)**: `bedrock_packets::encode_update_block` only emits storage **layer 0** (`codec::write_u32(g_ba_body, 0)`). When a block's `waterlogged` property flips via `broadcast_block_change` / `broadcast_block_change_dim`, Bedrock clients do not receive a companion layer-1 `UpdateBlock` (water or air RID). Track with `VP-NET07` / `bedrock_packets`.
- **Relit chunks (`sync_relit_chunks` / `sync_relit_chunks_dim:63-81`)**: Sent to Java only; intentional because Bedrock computes lighting client-side from palette opacity.
- **Furnace/Smoker/Blast Furnace `lit` sync (`blocks.goose:21-22, 334-397`)**: Mutates canonical `world::set_block_dim` preserving facing `N/S/W/E` across Furnace (`6883..6890`), Smoker (`24111..24118`), and Blast Furnace (`24119..24126`). Minor maintainability note: `SMOKER_LIT` (`24111`) and `BLAST_FURNACE_LIT` (`24119`) are duplicated as local constants instead of imported from `gameplay.blocks`.
- **Legacy non-`_dim` wrappers**: `sync_new_falling_blocks`, `sync_falling_blocks`, and `sync_furnace_block_states` broadcast Java packets globally while Bedrock filters by `dim`; prefer `_dim` variants for multi-dimension correctness.

## 4. Recommended Verification (Pending Build)

- Run `tests/test_crossplay.goose`, `tests/test_area14_crossplay.goose`, and `tests/test_area02_bedrock_protocol.goose` once builds are enabled.
- Consider adding a layer-1 waterlogging `UpdateBlock` packet in `bedrock_packets::encode_update_block` when updating waterloggable blocks (outside `VP-NET08` owned paths).
