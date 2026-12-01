# F2: Bedrock 26.66 (Protocol 2225) Play Packets Audit & Completion (`S8-5`)

- **Branch**: `wp/s8-f2-bedrock-play` (from `main` @ `836d04f`)
- **Worktree**: `.cache/worktrees/s8-f2-bedrock-play`
- **Reference Schemas**: Official `Mojang/bedrock-protocol-docs` tag `v1.26.66` (Protocol `2225`) cached locally in `.cache/bedrock-protocol-docs-1.26.66/json/` (1,014 JSON schemas).

## 1. Schema Audit Summary (Official `v1.26.66` / Protocol `2225`)

| Packet | ID | Official Schema | Audit Result | Action Taken |
| :--- | :--- | :--- | :--- | :--- |
| `StartGame` | `0x0B` (11) | `StartGamePacketPayload.json` + `LevelSettings.json` | Wire layout verified compliant across all 25 top-level fields and 51 `LevelSettings` fields. Stale `v1.62.0` comment in non-owned `handshake.goose`. | Added field-by-field schema difftest (`test_start_game_2225_schema_difftest`); logged ICR for `handshake.goose` comment. |
| `LevelChunk` | `0x3A` (58) | `LevelChunkPacketPayload.json` | Verified compliant (`#0..#7`, including `SubChunkLimit` optional and `#7 IsClientBiomeUpdate`). | Added exact-EOF schema difftest (`test_level_chunk_and_subchunk_2225_schema_difftest`). |
| `SubChunk` / `SubChunkRequest` | `0xAE` / `0xAF` | `SubChunkPacketPayload.json`, `SubChunkPacketData.json`, `SubChunkHeightmapData.json`, `SubChunkRequestPacketPayload.json` | Verified compliant (`SubChunkPos` 3x `i32le`, `SubChunkPosOffset` 3x `i8`, optional `RawPayload`, `HeightMap` + `RenderHeightMap` 16x16 `i8` rows, optional `BlobId`). | Added exact-EOF schema difftest for both `SubChunkRequest` and `SubChunkPacketData`. |
| `MovePlayer` | `0x13` (19) | `MovePlayerPacketPayload.json`, `MovePlayerTeleportData.json` | Verified compliant (`#0..#8` in both `Normal` and `Teleport` modes, including optional `MovePlayerTeleportData` before `Tick`). | Added exact-EOF schema difftest (`test_move_player_2225_schema_difftest`). |
| `PlayerAuthInput` | `0x90` (144) | `PlayerAuthInputPacketPayload.json`, `PlayerAuthInputData.json`, `PlayerBlockActionData.json` | **Gaps found**: `#3 Player Head Rotation` (`head_yaw`) ignored; `#11 ItemUseTransaction.Hand` skipped; `#14 VehicleRotation`, `#15 ClientPredictedVehicle`, `#16 AnalogMoveVector`, `#17 CameraOrientation`, `#18 RawMoveVector` unparsed. | Fixed `AuthInput` and `decode_player_auth_input` in `src/protocol/bedrock_packets/entities_motion.goose`; added full `#0..#18` schema difftest (`test_player_auth_input_2225_schema_difftest`). |
| `InventoryTransaction` | `0x1E` (30) | `InventoryTransactionPacketPayload.json`, `ItemUseInventoryTransaction.json`, `ItemUseOnActorInventoryTransaction.json`, `ItemReleaseInventoryTransaction.json` | **Gap found**: `tx_type == 2` (`ItemUseInventoryTransaction`) returned early after `#5 Slot`, omitting `#6 Hand`, `#7 Item`, `#8 FromPosition`, `#9 ClickPosition`, `#10 TargetBlockId`, `#11 ClientInteractPrediction`, `#12 ClientCooldownState`. | Fixed `InvTx` and `decode_inventory_transaction` in `src/protocol/bedrock_packets/entities_world.goose`; added schema difftest (`test_inventory_transaction_and_slot_2225_schema_difftest`). |
| `InventorySlot` | `0x32` (50) | `InventorySlotPacketPayload.json` | **Bug found**: `#0 Container Id` encoded with `codec::write_u32` (VarUInt32) instead of 1-byte `uint8`, corrupting any `window_id >= 128`. | Fixed `encode_inventory_slot_damaged` in `src/protocol/bedrock_packets/entities_items.goose` to write `body.push(window_id as u8)`; added `window_id = 128` difftest. |
| `BossEvent` | `0x4A` (74) | `BossEventPacket.json`, `BossEventPacketPayload.json`, `BossEventUpdateType.json`, `BossBarColor.json`, `BossBarOverlay.json` | **Missing**: No constants, encoder, decoder, or session broadcast helper existed. | Implemented `PK_BOSS_EVENT`, `BOSS_EVENT_*`, `BOSS_COLOR_*`, `BOSS_OVERLAY_*`, `BossEventData`, `encode_boss_event`, `decode_boss_event` in `src/protocol/bedrock_packets/entities_world.goose` and `send_boss_event` in `src/protocol/bedrock/session.goose`; added exact-EOF & roundtrip difftest (`test_boss_event_2225_schema_difftest`). |

## 2. Stale `v1.62.0` / Pre-2225 Provenance Cleanup (Owned Paths)

Removed all 18 stale `gophertunnel v1.62.0` (which actually targeted Protocol 2193 / 1.26.50) comments across owned files and replaced them with `v1.26.66` (`Protocol 2225`) schema references:
- `src/protocol/bedrock/session.goose` (2)
- `src/protocol/bedrock_packets/entities.goose` (1)
- `src/protocol/bedrock_packets/entities_items.goose` (6)
- `src/protocol/bedrock_packets/entities_motion.goose` (1)
- `src/protocol/bedrock_packets/entities_world.goose` (8)

Note on `decode_player_auth_input` compact unit-test fallback (`entities_motion.goose`): retained temporarily because non-owned `tests/test_crossplay.goose:473` still constructs a compact 20-byte+flags+tick fixture. Logged as an ICR below.

## 3. Difftest-First Evidence

1. Added 6 wire-level schema difftests to `tests/test_area02_bedrock_protocol.goose` before changing production code.
2. Ran `goose check tests/test_area02_bedrock_protocol.goose` -> failed as expected on missing `AuthInput.head_yaw`, `InvTx.target_block_id`, and `bedrock_packets::encode_boss_event`.
3. Implemented all fixes in owned files and re-ran `goose run tests/test_area02_bedrock_protocol.goose` -> `[PASS] test_area02_bedrock_protocol` with zero errors/warnings.

## 4. Mandatory 5-Gate Verification Status

All 5 gates executed in `.cache/worktrees/s8-f2-bedrock-play` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_F2_BR_PLAY\goose_home`:
1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, plus standalone `goose run tests/test_area02_bedrock_protocol.goose` — **PASS**)
5. `goose build -o livingworld.exe livingworld.goose` — **PASS** (binary deleted after verification; not committed)

## 5. Interface Change Requests (Outside Owned Paths)

1. **`src/protocol/bedrock_packets/constants.goose` (High Priority — Protocol 2225 Wire Bug)**:
   - Official `v1.26.66` `ContainerEnumName.json` defines `ShulkerBoxContainer = 30` and `BarrelContainer = 58`. `constants.goose` currently has stale pre-2225 values (`CONTAINER_BARREL = 53`, `CONTAINER_SHULKER_BOX = 54`).
   - Move `PK_BOSS_EVENT = 0x4A` from `entities_world.goose` to `constants.goose` once merged.
   - Replace stale `gophertunnel v1.62.0` comments at lines 135, 143, 176, 206.
2. **`src/protocol/bedrock_packets/handshake.goose` & `handshake_login.goose` (Low Priority — Provenance Hygiene)**:
   - Replace stale `gophertunnel v1.62.0` comments at `handshake.goose:60,475` and `handshake_login.goose:54,94`.
3. **`tests/test_crossplay.goose` (Medium Priority — Remove Legacy Test Fixture)**:
   - Migrate line 465-474 `PlayerAuthInput` fixture to full Protocol 2225 layout so the compact fallback in `decode_player_auth_input` can be deleted.

## 6. Open Blockers

- Live BDS 1.26.66.1 authenticated NetherNet oracle capture remains blocked on a licensed/authenticated Bedrock test account per `docs/BEDROCK_LOGIN_EVIDENCE.md`; all packet layouts above are verified against the official Mojang `v1.26.66` Cereal JSON schemas.
