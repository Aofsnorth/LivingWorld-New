# VP-NET07: Bedrock 26.66 (Protocol 2225) Packet Codecs Audit

- **Agent**: NET07 (`sub_31`)
- **Date**: 2026-12-06
- **Owned paths**: `src/protocol/bedrock_packets.goose`, `src/protocol/bedrock_packets/**`, `docs/work/VP-NET07.md`
- **Target parity**: Bedrock 26.66 / Protocol 2225 (`BDS 1.26.66.1`, wire version `"1.26.66"`)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Fixes Applied

### `src/protocol/bedrock_packets/entities_motion.goose` — `encode_move_actor_absolute_rot`
- **Bug**: Encoded `pitch`, `yaw`, and `head_yaw` directly via `((((angle * 256.0) / 360.0) as i32) & 0xFF) as u8` with **no `is_finite()` guard** (NaN/Inf causes undefined float-to-`i32` cast behavior) and **truncation toward zero** instead of `floor` on negative angles (e.g. `-0.1°` encoded as `0` instead of `255`).
- **Fix**: Added `br_deg_to_angle_byte(deg: f32) -> u8` (matching `java_packets::deg_to_angle` with `is_finite()` guard returning `0` and `[0.0, 360.0)` modulo normalization returning `255` on `-epsilon`) and routed `pitch`, `yaw`, and `head_yaw` through it.

## 2. Verified Packet & Bounds Audit Summary

- **Constants & Packet IDs (`constants.goose`)**: `BEDROCK_PROTOCOL_VERSION = 2225`, `BEDROCK_WIRE_GAME_VERSION = "1.26.66"`. Core packet IDs verified (`PK_START_GAME=0x0B`, `PK_ADD_ACTOR=0x0D`, `PK_MOVE_ACTOR_ABS=0x12`, `PK_MOVE_PLAYER=0x13`, `PK_SET_ACTOR_DATA=0x27`, `PK_SET_ACTOR_MOTION=0x28`, `PK_MOVE_ACTOR_DELTA=0x6F`, `PK_PLAYER_AUTH_INPUT=0x90`, `PK_ITEM_STACK_REQUEST=0x93`, `PK_ITEM_STACK_RESPONSE=0x94`, `PK_ITEM_REGISTRY=0xA2`, `PK_SYNC_ACTOR_PROPERTY=0xA5`, `PK_SUB_CHUNK=0xAE`, `PK_SUB_CHUNK_REQUEST=0xAF`, plus `312, 313, 337, 353..360`).
- **StartGame & Abilities (`handshake.goose`)**:
  - `StartGame` uses `write_zigzag64` (UniqueID), `write_i64` (RuntimeID VarUInt64), `write_zigzag32` (GameMode), LE floats, `write_i64le` seed, `EditorLevelMigrationVersion`, `PlayerMovementSettings`, custom blocks, `ServerAuthoritativeInventory = 1`, empty NLE NBT `PropertyData`, and 4 trailing empty strings.
  - **Minor gaps**: `encode_start_game_with_weather_dim:115` hardcodes `Generator = 1` (Overworld), `Difficulty = 2`, `PLAYER_PERM_OPERATOR`, `Time = 1000`, and converts `SpawnBlockPos` with `x as i32` (truncation instead of `floor` for negative coordinates; no `is_finite` check on `x/y/z`). `encode_update_abilities:244` tests `gamemode == 3` (internal spectator enum; callers must not pre-map `3 -> 6` Bedrock wire spectator before calling it).
- **PlayerAuthInput (`entities_motion.goose:250-557`)**:
  - Full `is_finite` validation on move/head/input/delta vectors **and** tail vectors (`analog_move`, `camera`, `raw_move` at lines 516-537).
  - Bounded collection reads (`cnt <= 80`, `lcnt <= 16`, `acnt <= 64`, block actions `bacnt <= 64` stored up to `16`, Cereal v1.26.66 `PlayerBlockActionData` layout).
  - Compact unit-test fallback requires exact length `20 + n1 + n2 == payload.len`.
- **ItemStackRequest / Response (`entities_stack_req.goose`)**:
  - Strong caps (`STACK_REQ_MAX_REQUESTS=16`, `ACTIONS=24`, `INGRED=32`, `RESULTS=16`, `FILTERS=32`, `USERDATA=65536`).
  - Minor note: `decode_item_stack_requests:438-451` stops early on a malformed second request (`break`) and still returns `true` (`out.len > 0`) for earlier valid requests in the same batch rather than rejecting the whole packet.
  - `encode_item_stack_response_ok` & `_err` match Protocol 2225 Cereal optional `ContainerInfo`, `FullContainerName`, optional `stack_net_id`, optional `FilteredCustomName`, and clamped `i16` durability correction (`[-32768, 32767]`).
- **Entity Metadata & AddActor (`entities.goose`)**:
  - Protocol 2225 `EntityMetadata` emits `key(VarUInt32) + type(VarUInt32 cereal) + legacyType(u8) + value` in strictly ascending key order (`0, 2, 38` mobs; `0, 7, 38, 42, 53, 54` players). `AddActor` includes optional `PassengerBlockData` (`0`).
- **SubChunk Palette Encoder (`subchunk_enc.goose`)**:
  - Adaptive `0/1/2/3/4/5/6/8/16`-bpb runtime `PalettedStorage` (`(bpb << 1) | 1`), ZigZag32 palette length & RIDs, O(1) generation-stamped hash table (`8192` slots, load factor `<= 0.5`).
  - **Minor hazard (`subchunk_enc.goose:108`)**: In `subchunk_enc_write_paletted_layer`, if `pal_len == 0` were ever passed, it reads `g_sc_palette[0]` (stale entry from prior call). Recommend guarding `if pal_len == 0` to emit air RID.
- **UpdateBlock waterlogging gap (`chunks_block_actors.goose:170-179`)**:
  - `encode_update_block` only writes storage **layer 0** (`codec::write_u32(g_ba_body, 0)`). Updating a waterlogged block (e.g. placing/draining water in stairs/slabs/signs) does not emit a companion **layer 1** `UpdateBlock` for the Bedrock client's liquid layer.

## 3. Recommended Verification (Pending Build)

- Run Bedrock protocol tests (`tests/test_area02_bedrock_protocol.goose`, `tests/test_crossplay.goose`, `tests/test_bedrock_session_coalesce.goose`).
- Verify `encode_move_actor_absolute_rot` with negative angles (`-0.1`, `-90.0`, `-180.0`), `360.0`, `720.0`, `NaN`, and `±Inf`.
