# F2 — Bedrock 26.66 (Protocol 2225) Handshake, Login, NetworkSettings & ResourcePack Cereal Audit

**Subagent**: S8-3 (`Squad 8: Protocol & Crossplay`)  
**Branch**: `wp/s8-f2-bedrock-handshake` (from `main` `836d04f`)  
**Worktree**: `.cache/worktrees/s8-f2-bedrock-handshake`  
**Port Range**: `27200-27299` (base `27200`)  
**Schema Source**: Official Mojang `bedrock-protocol-docs` tag `v1.26.66` (`.cache/bedrock-protocol-docs-1.26.66/json/`, Protocol `2225`) & `gophertunnel v1.63.0` (`8c30047d86617a56e1f1871e3a1d47ec4f670d99`).

---

## 1. Schema Audit Findings (Protocol 2225 / `v1.26.66`)

Every owned handshake, login, network settings, disconnect, resource pack, and start-game codec/handler was verified field-by-field against `.cache/bedrock-protocol-docs-1.26.66/json/`:

| Packet / Handler | Official `v1.26.66` Schema | Audit Finding | Resolution |
| :--- | :--- | :--- | :--- |
| `RequestNetworkSettings` (`0xC1`) | `RequestNetworkSettingsPacketPayload.json`: required 4-byte BE `int32` (`min=2225, max=2225`) | `handle_request_network_settings` fell through on truncated (`< 4` B) bodies and accepted trailing bytes (`> 4` B), enabling compression on malformed frames. | Enforced `ok_p && body.len == 4 && cli_proto == 2225`; rejects malformed/outdated/preview clients with pre-compression `Disconnect` (`encode_disconnect_raw`) and `active = false`. |
| `NetworkSettings` (`0x8F`) | `NetworkSettingsPacketPayload.json` + `PacketCompressionAlgorithm.json`: 10-byte body (`u16le` threshold, `u16le` alg, `bool` throttle, `u8` throttle_thresh, `f32le` scalar), pre-compression raw batch | Wire layout already matched 10-byte schema & BDS `NetworkSettings` observation (`docs/BEDROCK_LOGIN_EVIDENCE.md`). | Added explicit wire-level schema assertion in `test_area02_bedrock_protocol.goose`. |
| `Login` (`0x01`) | `LoginPacketPayload.json` + `PlayStatus.json`: BE `int32` protocol `2225` + Connection Request string | `handle_login` did not reject truncated (`< 4` B) bodies or preview/future versions (`> 2225`, e.g. `2259`). | Enforced `ok_p && cli_proto == 2225`; emits `PlayStatus` (`LoginFailed_ClientOld=1` / `LoginFailed_ServerOld=2` when compressed) + `Disconnect` (`encode_disconnect` / `encode_disconnect_raw`) and deactivates peer. |
| `Disconnect` (`0x05`) | `DisconnectPacketPayload.json` + `DisconnectPacketMessages.json`: `Reason` (`ZigZag32`) + `Messages` Cereal `oneOf` (`VarUInt32` 0 = `DisconnectPacketMessages`, 1 = `null`) | Wire bytes matched; comments still referred to legacy `HideDisconnectionScreen`. | Updated comments and added exact-EOF wire schema assertion. |
| `ResourcePackClientResponse` (`0x08`) | `ResourcePackClientResponsePacketPayload.json` + 4 `Resource_Pack_Client_Response_-_*.json` variants | 1) Live **legacy pre-Cereal `u16le` count fallback** remained in `decode_resource_pack_downloading_ids`. 2) `decode_resource_pack_client_response` did not enforce exact `(selector, name)` pairing (accepted e.g. `(0, "resourcepackstackfinished")`), lacked exact EOF on variants `0`/`2`/`3`, and did not validate variant `1` list framing. | Removed legacy `u16le` fallback completely; enforced strict `(0,"cancel")`, `(1,"downloading" + Cereal list)`, `(2,"downloadingfinished")`, `(3,"resourcepackstackfinished")` pairing, exact EOF, and atomic decode (no `ids_out` mutation on failure). |
| `ResourcePackChunkRequest` (`0x54`) | `ResourcePackChunkRequestPacketPayload.json`: `Resource Name` (string) + `Chunk` (`i32le >= 0`) | Allowed trailing garbage bytes (`n1 + 4 > body.len`). | Enforced exact EOF (`n1 + 4 != body.len`). |
| `ResourcePacksInfo` (`0x06`) & `ResourcePackStack` (`0x07`) | `ResourcePacksInfoPacketPayload.json`, `PackInfoData.json`, `ResourcePackStackPacketPayload.json`, `Experiments.json` | Wire layout matched official 2225 schemas; comments misattributed `gophertunnel v1.62.0` (which is Protocol 2193 / 1.26.50). | Corrected provenance comments to `bedrock-protocol-docs v1.26.66 / gophertunnel v1.63.0`. |
| `StartGame` (`0x0B`) | `StartGamePacketPayload.json` + `LevelSettings.json` | `LevelSettings.PlayerPermissions` (ordinal 29, `int8` with `Compression, Enum-as-Value`) wrote raw `body.push(2)` (`0x02` = ZigZag `1` = `Member`) instead of `codec::write_zigzag32(body, 2)` (`0x04` = `Operator`). Also fixed `EditorLevelMigrationVersion` (ordinal 11) to `write_zigzag32(body, 0)` and corrected `v1.62.0` comments. | Fixed to `codec::write_zigzag32(body, 2)` and `codec::write_zigzag32(body, 0)`; added byte-level marker assertion in `test_area02_bedrock_protocol.goose`. |
| RakNet Peer Reset (`poll.goose`) | Session lifecycle | `disconnect_bedrock_peer` and `ID_OPEN_CONN_REQ_2` did not reset `rp_stack_sent` and `start_game_sent`, risking skipped handshake stages on reconnect from the same `host:port`. | Reset `logged_in`, `rp_stack_sent`, and `start_game_sent` to `false` in both paths. |
| Stale Provenance (`constants.goose`, `handshake.goose`, `handshake_login.goose`) | Exclusive target `26.66 / 2225` | 8 comments cited `gophertunnel v1.62.0` (Protocol `2193` / `1.26.50`). | Updated all 8 citations to `bedrock-protocol-docs v1.26.66 / gophertunnel v1.63.0`. Added `PLAY_STATUS_LOGIN_FAILED_CLIENT_OLD = 1` and `PLAY_STATUS_LOGIN_FAILED_SERVER_OLD = 2`. |

---

## 2. TDD Wire-Level Schema Difftest Evidence

4 new wire-level schema difftest scenarios were added to `tests/test_area02_bedrock_protocol.goose` **before** implementation changes:

1. `test_request_network_settings_and_network_settings_2225_schema` — verifies 10-byte pre-compression `NetworkSettings` layout and strict 4-byte BE `2225` enforcement on `RequestNetworkSettings` (rejecting truncated 2-byte, trailing 5-byte, `2193`, and `2259`).
2. `test_login_protocol_2225_strict_rejection` — verifies truncated (`< 4` B) and preview (`2259`) `Login` packets are rejected without spawning a player.
3. `test_resource_pack_cereal_2225_strict_and_negative_vectors` — verifies all 4 canonical Cereal `(selector, name)` pairs, rejects mismatched pairs, trailing bytes on variants `0`/`2`/`3`, legacy single-byte `[4]`, legacy `u16le` Downloading count (atomic non-mutation), trailing/overflow Downloading lists, and trailing bytes on `ResourcePackChunkRequest`.
4. `test_disconnect_and_start_game_cereal_2225_schema` — verifies `Disconnect` Cereal `oneOf` exact-EOF layout and `StartGame` `LevelSettings.PlayerPermissions = ZigZag32(2)` (`0x04`) preceding `ServerChunkTickRange(4)` + 10 bool flags + `"1.26.66"`.

- **Red Phase**: `goose run tests/test_area02_bedrock_protocol.goose` failed immediately at `tests/test_area02_bedrock_protocol.goose:762` (truncated 2-byte `RequestNetworkSettings` was accepted and enabled compression).
- **Green Phase**: After fixes, `goose run tests/test_area02_bedrock_protocol.goose` passed (`[PASS] test_area02_bedrock_protocol`).

---

## 3. 5-Gate Verification Status

Run in `.cache/worktrees/s8-f2-bedrock-handshake` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_F2_BR_HS\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (verified in Gate 4)
5. `goose build -o livingworld.exe livingworld.goose` — **PASS** (binary removed before commit)
- Additional standalone suite: `goose run tests/test_area02_bedrock_protocol.goose` — **PASS**

---

## 4. Interface Change Requests (Outside Owned Paths)

Per ownership isolation rules, the following files outside S8-3's owned paths were **not** modified and require follow-up by their respective owners:

1. **ICR-1 (`tests/test_area13_sounds_hud.goose:313-321`, owner: S8-6 / Squad 7)**:
   - Lines 313-321 currently assert that `decode_resource_pack_downloading_ids(dl_legacy, leg_ids)` succeeds with a legacy pre-Cereal `u16le` count.
   - **Requested Change**: Invert this test to assert `!bedrock_packets::decode_resource_pack_downloading_ids(dl_legacy, leg_ids) && leg_ids.len == 0` now that the legacy `u16le` fallback has been removed for strict Protocol 2225 Cereal compliance. (Note: `test_area13_sounds_hud.goose` is not invoked by `tests/run_tests.goose`, so Gate 4 is unaffected.)
2. **ICR-2 (Stale `gophertunnel v1.62.0` comments in non-owned Bedrock files, owner: S8-5)**:
   - `src/protocol/bedrock/session.goose` (lines 30, 65)
   - `src/protocol/bedrock_packets/entities.goose` (line 462)
   - `src/protocol/bedrock_packets/entities_items.goose` (lines 11, 97, 189, 211, 335, 529)
   - `src/protocol/bedrock_packets/entities_motion.goose` (line 121)
   - `src/protocol/bedrock_packets/entities_world.goose` (lines 57, 102, 130, 149, 223, 244, 254, 305)
   - **Requested Change**: Verify wire layouts against `v1.26.66` schemas and update provenance comments from `gophertunnel v1.62.0` (Protocol `2193`) to `bedrock-protocol-docs v1.26.66 / gophertunnel v1.63.0` (Protocol `2225`).
3. **ICR-3 (Simplified test Login / legacy `[4]` ResourcePackClientResponse in `tests/test_crossplay.goose:555-566` & `tests/test_server.goose:348-360`)**:
   - Both integration tests currently send a single-byte `[4]` `ResourcePackClientResponse` (which is silently ignored) and a simplified string `Login` body (`codec::write_string` instead of JWT). Updating them to send canonical Cereal `VarUInt32(3) + "resourcepackstackfinished"` will exercise the full `StartGame` handshake path end-to-end.

---

## 5. Open Blockers / Notes

- **Official BDS 1.26.66.1 live Login admission** remains NetherNet-only and requires a licensed authenticated test account (documented in `docs/BEDROCK_LOGIN_EVIDENCE.md`; out of scope for S8-3 RakNet/Cereal codec audit and tracked by S8-4 `wp/s8-f2-bedrock-nethernet`).
