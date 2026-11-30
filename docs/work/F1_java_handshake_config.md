# Work Package F1 — Java 26.3 Handshake, Status, Login & Configuration Parity (`S8-1`)

- **Branch**: `wp/s8-f1-java-config` (worktree `.cache/worktrees/s8-f1-java-config`)
- **Target**: Minecraft: Java Edition `26.3` ("Wilderness Bound", Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`)
- **Oracle**: Official `.cache/mc-26.3/server.jar` (OpenJDK 25.0.4.1, port `27010`) vs LivingWorld candidate (port `27000`), verified against `.cache/mc-26.3/generated/reports/packets.json`

---

## 1. Wire-Level Oracle Difftest Evidence (Before -> After)

Difftest harness (run in scratch `.cache/tmp/S8_F1_JAVA_CFG/oracle_handshake_config_diff.py --assert`, whitelisting only UUIDs, timestamps, keep-alive IDs, player names, and server brand):

| Scenario | Vanilla 26.3 Oracle | LivingWorld (Before) | LivingWorld (After) | Status |
|---|---|---|---|---|
| `status_777` (SLP + Ping/Pong) | `pid=0`, `protocol=777`, `pong=true` | `pid=0`, `protocol=777`, `pong=true` | `pid=0`, `protocol=777`, `pong=true` | **PASS (0 diffs)** |
| `status_769` (SLP mismatch proto) | `pid=0`, `protocol=777`, `pong=true` | `pid=0`, `protocol=777`, `pong=true` | `pid=0`, `protocol=777`, `pong=true` | **PASS (0 diffs)** |
| `wrong_proto_776` (Login intent) | Immediate `login_disconnect` (`0x00`): `{"translate":"multiplayer.disconnect.incompatible","with":["26.3"]}` | Waited for Login Start; sent `{"text":"Unsupported Java protocol version"}` | Immediate `login_disconnect` (`0x00`): `{"translate":"multiplayer.disconnect.incompatible","with":["26.3"]}` | **PASS (0 diffs)** |
| `wrong_proto_778` (Login intent) | Immediate `login_disconnect` (`0x00`): `{"translate":"multiplayer.disconnect.incompatible","with":["26.3"]}` | Waited for Login Start; sent `{"text":"Unsupported Java protocol version"}` | Immediate `login_disconnect` (`0x00`): `{"translate":"multiplayer.disconnect.incompatible","with":["26.3"]}` | **PASS (0 diffs)** |
| `transfer_next_state_3` (Transfer intent) | Immediate `login_disconnect` (`0x00`, 58B): `{"translate":"multiplayer.disconnect.transfers_disabled"}` | Hung open (`TIMEOUT`) | Immediate `login_disconnect` (`0x00`, 58B): `{"translate":"multiplayer.disconnect.transfers_disabled"}` | **PASS (0 diffs)** |
| `invalid_next_state_99` | Immediate socket close (`EOF`) | Hung open (`TIMEOUT`) | Immediate socket close (`EOF`) | **PASS (0 diffs)** |
| `login` sequence (`OracleBot`) | `login_compression(3, thresh=256)` -> `login_finished(2, trailing=16B)` | Matched | Matched | **PASS (0 diffs)** |
| `cfg_before_kp` (post `login_acknowledged`) | `custom_payload(1, minecraft:brand)` -> `update_enabled_features(13, ["minecraft:vanilla"])` (19B) -> `select_known_packs(15, ["minecraft:core:26.3"])` (21B) | Only `select_known_packs(15)` (missing Brand & FeatureFlags) | `custom_payload(1, minecraft:brand)` -> `update_enabled_features(13, ["minecraft:vanilla"])` (19B) -> `select_known_packs(15, ["minecraft:core:26.3"])` (21B) | **PASS (0 diffs)** |
| `cfg_after_kp` (32 `registry_data`) | 32 `registry_data(7)` packets | All 32 SHA-256 byte-identical | All 32 SHA-256 byte-identical | **PASS (0 diffs)** |
| `cfg_after_kp` (`update_tags`) | `update_tags(14)`: 15 sections, 773 tags (non-deterministic JVM HashMap section order) | 15 sections, 773 tags (deterministic alphabetical section order, 0 tag/ID diffs) | 15 sections, 773 tags (0 tag/ID diffs; hash `3dafc430f7d0bbd5`) | **PASS (0 diffs)** |
| `cfg_after_kp` (`finish_configuration`) | `finish_configuration(3)` empty -> Play `login(50)` | Matched | Matched | **PASS (0 diffs)** |

---

## 2. Summary of Code Changes (Owned Paths Only)

1. **`src/protocol/java_packets/constants.goose`**:
   - Added named Protocol 777 Handshake, Status, Login, and missing Configuration packet ID constants (`SB_HS_INTENTION`, `HS_INTENT_STATUS`, `HS_INTENT_LOGIN`, `HS_INTENT_TRANSFER`, `SB_STATUS_REQUEST`, `SB_STATUS_PING`, `CB_STATUS_RESPONSE`, `CB_STATUS_PONG`, `CB_LOGIN_DISCONNECT`, `CB_LOGIN_HELLO`, `CB_LOGIN_FINISHED`, `CB_LOGIN_COMPRESSION`, `SB_LOGIN_HELLO`, `SB_LOGIN_KEY`, `SB_LOGIN_ACK`, `CB_CFG_COOKIE_REQUEST`, `CB_CFG_CUSTOM_PAYLOAD`, `CB_CFG_UPDATE_ENABLED_FEATURES`, `SB_CFG_CUSTOM_PAYLOAD`).
2. **`src/protocol/java_packets/decoders.goose`**:
   - Added `decode_handshake_intention`, `is_valid_java_username`, `decode_config_custom_payload`, `encode_login_disconnect`, `encode_config_brand`, and `encode_config_feature_flags` with strict bounds and trailing-byte validation.
3. **`src/protocol/java/types.goose`**:
   - Added `login_finished_sent: bool` to `JavaConn` to enforce Login -> LoginSuccess -> LoginAck state sequencing.
4. **`src/protocol/java/handshake.goose`**:
   - Replaced raw packet ID magic numbers with `java_packets::*` constants.
   - Enforced strict protocol admission immediately on Handshake (`proto != 777` -> `multiplayer.disconnect.incompatible` with `version::current().java_builds`; `intent == 3` -> `multiplayer.disconnect.transfers_disabled`; invalid `intent`/`pid`/payload -> immediate close).
   - Validated Status ping length (exact 8 bytes) and closed unknown Status/Login packet IDs.
   - Validated Login Start username (`1..=16` printable non-whitespace ASCII) and payload length (with or without trailing 16-byte offline UUID), gated `SB_LOGIN_ACK` behind `login_finished_sent`, and updated whitelist disconnect to `multiplayer.disconnect.not_whitelisted`.
   - Emitted exact Vanilla 26.3 Configuration intro upon `SB_LOGIN_ACK`: `CB_CFG_CUSTOM_PAYLOAD` (`minecraft:brand`) -> `CB_CFG_UPDATE_ENABLED_FEATURES` (`["minecraft:vanilla"]`) -> `CB_CFG_KNOWN_PACKS` (`["minecraft:core:26.3"]`).
   - Handled `SB_CFG_CUSTOM_PAYLOAD` cleanly and rejected premature `SB_CFG_FINISH` (before `cfg_registries_sent`) with `CB_CFG_DISCONNECT` + close.
5. **`src/protocol/java/poll.goose`**:
   - Hardened framing loop to disconnect immediately on malformed >5-byte VarInt length, `plen <= 0`, or `plen > 32768`, and stop draining remaining buffered bytes once a connection transitions to `Closed`.
6. **`tests/test_area01_java_protocol.goose`**:
   - Expanded `test_java_26_3_packet_ids()` to assert all Handshake, Status, Login, and Configuration Protocol 777 IDs.
   - Strengthened `test_config_known_packs_handshake_and_keep_alive()` to assert the exact 3-packet Configuration intro (Brand + FeatureFlags + KnownPacks) and exact 34-packet post-KnownPacks dump (32 `RegistryData` + 1 `UpdateTags` with 15 sections + 1 `FinishConfiguration`).
   - Added `test_strict_protocol_admission_and_handshake_gates()` covering Status SLP/Ping, wrong protocol `776` immediate Handshake disconnect, transfer intent `3` disconnect, invalid intent `99` close, premature `SB_CFG_FINISH` disconnect, and username bounds validation (using isolated port `27005`).

---

## 3. Mandatory 5-Gate Verification Results

All 5 gates executed in `.cache/worktrees/s8-f1-java-config` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_F1_JAVA_CFG\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS (exit 0)**
2. `goose check livingworld.goose` — **PASS (exit 0)**
3. `goose check tests/run_tests.goose` — **PASS (exit 0)**
4. `goose run tests/run_tests.goose` — **PASS (exit 0, ALL TESTS PASSED including `test_area01_java_protocol`, `test_crossplay`, `test_server`)**
5. `goose build -o livingworld.exe livingworld.goose` — **PASS (exit 0, binary removed before commit)**

---

## 4. Interface Change Requests & Open Blockers

- **Interface Change Requests**: None required. All changes fit cleanly inside owned paths (`src/protocol/java/*`, `src/protocol/java_packets/constants.goose`, `src/protocol/java_packets/decoders.goose`, `tests/test_area01_java_protocol.goose`).
- **Open Blockers**: None.
  - *Note on `SelectKnownPacks` fallback*: When a client replies with `0` known packs (non-vanilla/custom client lacking `minecraft:core:26.3`), full inline NBT registry payloads are not stored in `src/native/data/lw_java_26_3_sync.c` (outside owned paths). All vanilla 26.3 clients advertise `minecraft:core:26.3`, for which all 32 `registry_data` packets match Vanilla 26.3 SHA-256 byte-for-byte.
