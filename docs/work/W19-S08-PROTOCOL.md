---
wp: W19-S08
wave: 19
branch: wp/w19-s08-protocol
base_head: be4614cdf96b1e31347939e75b7985023fffec0f
worktree: D:\LivingWorld-New\.cache\wt_w19\W19-S08
ports: 27000-27999
status: completed
---

# W19-S08 — Java 26.3 (777) & Bedrock 26.66 (2225) Wire & Crossplay Audit

- **Worktree / Branch:** `D:\LivingWorld-New\.cache\wt_w19\W19-S08` (`wp/w19-s08-protocol` from `be4614c`)
- **Targets:** Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Ownership:** Strictly within `docs/OWNERSHIP.md` Squad 8 paths (`src/protocol/**`, `tests/test_area01_*`, `tests/test_area02_*`, `tests/test_*crossplay*`, `tests/test_bedrock_*`, `docs/work/W19-S08*.md`). Non-owned files (`play_actions_quickmove`, `play_actions_slots`, `respawn`, `waypoints`, `nbt*`, `src/server/**`) untouched.

## 1. Slice-by-Slice Audit Summary (A01–A10)

| Slice | Scope | Evidence Audited | Disposition & Findings |
| :--- | :--- | :--- | :--- |
| **A01** | Java handshake, login, encryption, lifecycle (`java/handshake.goose`, `handlers.goose`, `poll.goose`, `codec.goose`) | `F1_java_handshake_config.md`, `S8_PROTOCOL_CROSSPLAY_ICRS.md` | **Verified Clean** — Protocol `777` enforcement (`776` rejected), zlib compression (`threshold=256`), `ConnState` lifecycle, `tx_head`/`rx_head` zero-shift cursors (`ICR-NET-03`), rapid-reconnect slot reuse. |
| **A02** | Java configuration, registries, tags, negotiation (`java_registries.goose`, `commands*.goose`, `advancements.goose`) | `F1_java_handshake_config.md`, `W10-ADV-WIRE-01.md`, `W12-CMD-TREE-01.md`, `W18-T01.md` | **Verified Clean** — `32` synced registries, `15` tag registries (`773` tags), `KnownPacks`/`KeepAlive`, `94/94` Brigadier commands (`JavaCmdNode.children=128`), `1,866/1,866` advancements. |
| **A03** | Java play movement & interaction (`java/play_world*.goose`, `play_actions*.goose`) | `F1_java_play.md`, `S8_PROTOCOL_CROSSPLAY_ICRS.md` | **Verified Clean** — `VecDelta` move parity (`a3875be`), reach/empty-hand `UseItemOn`, shared container slot relay (`JavaContainerSlotRelay`), non-owned files untouched. |
| **A04** | Java chunk, block, entity, sync packets (`java/chunks.goose`, `java_packets/{chunks,entities,entity_meta,entity_spawn,containers,play_state}.goose`) | `F1_java_play.md`, `W18-T02.md` | **Verified Clean** — `159` summonable vanilla `entity_type` IDs on `AddEntity`, `XT2 ICR-1` `encode_mob_metadata`, chunk/light/unload and container sync packets. |
| **A05** | Java packet ordering, tick timing, recipients, damage/motion (`java/transport*.goose`, `damage_trace.goose`, `damage_feedback.goose`) | `F1_java_play.md`, `docs/PARITY.md` | **Verified Clean** — Bundle delimiter/flush framing, observer-before-owner ordering, and damage/metadata/air-recovery trace contracts preserved. |
| **A06** | Bedrock NetherNet signaling, STUN, DTLS, SCTP (`bedrock/nethernet/**`) | `F2_bedrock_nethernet.md`, `S1_01..03`, `W13-BS01.md`, `W17-T05.md` | **Verified Clean** — P-384 ES384 JWT + `a=identity idp.domain=self` SDP, STUN `0x0101`, DTLS 1.2, RFC 4960/9260 SCTP retx/CC/SACK (`4/4` loss profiles). Note: out-of-scope `src/server/server_loop.goose` `BEDROCK_IDLE_POLL_PERIOD` remains tracked under `ICR-W17-T05-NETHERNET-POLL`. |
| **A07** | Bedrock auth, session state, RakNet, lifecycle (`bedrock/{handshake*,session*,raknet,poll,types}.goose`) | `F2_bedrock_handshake_cereal.md`, `W12-BEDROCK-VERIFY-01.md`, `W17-T05.md` | **Verified Clean** — Strict Protocol `2225` `RequestNetworkSettings` & `Login` admission, `NetworkSettings` pre-compression framing, `RequestChunkRadius` `#0+#1+EOF`, RakNet v11 MTU/window & TX coalescing. |
| **A08** | Bedrock serialization, SubChunk v9, palette, chunk streaming (`bedrock/chunk_queue.goose`, `bedrock_packets/subchunk_enc.goose`, `chunks.goose`, `constants.goose`) | `W13-BS07.md`, `W17-T05.md`, `W18-T06.md` | **Fixed & Wired** — Wired `chunk_queue::peer_chunk_q_enqueue` into `bedrock_proto::enqueue_peer_chunk` (`session.goose`) for deduplication + half-capacity compaction; removed last unused `ICR-BS07-04` constant `PLAYER_ACTION_DROP_ITEM` (`constants.goose`). Evaluated `subchunk_enc.goose`: `chunks.goose` already implements identical adaptive `0..16`-bpb `write_paletted_storage` + generation-stamped caches in live Bedrock, so `subchunk_enc.goose` stays as standalone benchmark/test module. `ICR-BS07-05` (`147` optional `v1.26.66` packets) remains P3 backlog. |
| **A09** | Cross-edition canonical state mapping (`crossplay/**`, `blockconv.goose`) | `XT1..XT4`, `S8_PROTOCOL_CROSSPLAY_ICRS.md` | **Verified Clean** — Canonical Java `26.3` <-> Bedrock `26.66` block/item/entity/state mapping, `Pl9DomainStore` + `WorldBorderState` sync, shared chest/furnace relays. |
| **A10** | Resource-pack delivery, skin bridge, cooldown HUD (`resourcepack*`, `skinbridge/**`, `bedrock/cooldown_hud.goose`) | `F2_unified_resourcepack.md`, `W8-B2-BEDROCK-SKIN-01.md`, `W17-T05.md` | **Verified Clean** — Chunked `ResourcePackDataInfo`/`ChunkData` + cancellation/reconnect isolation, `PlayerSkin` (`0x5D`) / `PlayerList` (`0x3F`) without `PlayFabID` in `SerializedSkin`, `BossEvent` (`0x4A`) pack-gated cooldown HUD & legacy `v1.0.4/v1.0.5` quarantine. |

## 2. Changes Made (Test-First)

1. `tests/test_bedrock_session_coalesce.goose`: Added `test_chunk_enqueue_dedup_and_compaction()` verifying duplicate `(cx, cz)` suppression and half-capacity `chunk_q_head` prefix compaction via `bedrock_proto::enqueue_peer_chunk`.
2. `src/protocol/bedrock/session.goose` & `src/protocol/bedrock.goose`: Imported `protocol.bedrock.chunk_queue` and wired `enqueue_peer_chunk` to `peer_chunk_q_enqueue` (eliminating duplicate chunk border enqueues and half-compaction drops).
3. `src/protocol/bedrock_packets/constants.goose`: Removed unused `PLAYER_ACTION_DROP_ITEM = 4` (final remaining `ICR-BS07-04` hygiene item; `v1.26.66` `PlayerActionType.json` omits `DropItem`).

## 3. Verification Results

- `goose format --check src tests tools livingworld.goose` — **PASS** (`rc=0`)
- `goose check livingworld.goose` — **PASS** (`rc=0`)
- `goose check tests/run_tests.goose` — **PASS** (`rc=0`)
- `goose run tests/run_tests.goose` (incl. `test_area01_java_protocol`, `test_crossplay`, `test_bedrock_chunk_queue`, `test_bedrock_session_coalesce`, `test_bedrock_dimension`, `test_bedrock_portal_loop`) — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area02_bedrock_protocol.goose` — **PASS**
- `goose run tests/test_area14_crossplay.goose` — **PASS**
- `goose run tests/test_bedrock_subchunk_enc.goose` — **PASS**
- `goose build -o .cache/tmp_w19_s08.exe livingworld.goose` — **PASS** (temporary binary removed pre-commit)
- `python tools/cli/check_deps.py` — **PASS** (`397` files, `2150+` edges, `0` violations, `0` cycles)
- `python tools/codegen/gen_indexes.py --check` — **PASS** (`461` `.goose` files)
- `python -X utf8 tools/cli/wp_status.py --check-ownership` — **PASS** (`407/407` mapped, `0` orphans, `0` duplicates, `0` stale)

## Follow-Up Security Fix (`ICR-W19-S10-JAVA-ZLIB`)
- `src/protocol/java/poll.goose`:
  - Added `MAXIMUM_UNCOMPRESSED_LENGTH: i32 = 8388608` (8 MiB) parity limit.
  - Rejected malformed `data_len` VarInts, negative/oversized `data_len > 8388608`, compressed frames below `compression_threshold` (`0 < data_len < c.compression_threshold`), zlib decompression errors (`zlib_decompress_limit` bounded by `data_len`), decompressed length mismatches (`g_rx_decomp.len != data_len`), and malformed packet IDs with immediate `disconnect_java_conn(...)` instead of silent skip.
- `tests/test_area01_java_protocol.goose`:
  - Added `test_java_compression_decoder_security_limits()` covering oversized `data_len > 8388608`, below-threshold `0 < data_len < 256`, decompressed length mismatch (`data_len = 300` vs 4-byte payload), and malformed zlib stream bytes.

