# VP-NET02: Java 26.3 (Protocol 777) Transport, Framing, Codec & Decoders Audit

- **Agent**: NET02 (`sub_36`)
- **Date**: 2026-12-06
- **Scope**: `src/protocol/codec.goose`, `src/protocol/java_packets/decoders.goose`, `src/protocol/java/transport_io.goose`, `src/protocol/java/poll.goose`
- **Target parity**: Vanilla Java 26.3 (Protocol 777)
- **Code changes**: None applied in this pass (audit report only)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Executive Summary

Core VarInt/VarLong/ZigZag framing, zlib compression threshold checks, non-blocking TX buffering, and serverbound decoder bounds/finiteness checks are solid and memory-bounded across all 4 files (`codec.goose`, `decoders.goose`, `transport_io.goose`, `poll.goose`). No panic or unchecked out-of-bounds indexing issues were found. Several conservative/lenient divergences against Vanilla Java 26.3 are documented below.

## 2. Verified Findings by File

### 2.1 `src/protocol/codec.goose` (166 lines)
- **VarInt / VarLong bounds (`L52-67, L110-125`)**: `read_i32` is capped at 5 bytes and `read_i64` at 10 bytes, returning `false` on truncated or overlong continuation bytes. ZigZag32 (`L70-81`) and ZigZag64 (`L84-95`) use arithmetic sign-extension masks cleanly.
  - *Note*: Like Vanilla Netty `VarInt.read`, upper unused bits on the 5th VarInt byte (`b & 0x70`) and 10th VarLong byte (`b & 0x7E`) are truncated on shift, and non-canonical overlong encodings of small numbers (e.g. `0x80 0x00`) are accepted.
- **String decoding (`read_string`, `L132-139`)**: Bounds-checks `slen >= 0 && slen <= max_len` and `end <= data.len` safely against overflow.
  - *Parity note*: Enforces `max_len` as raw **byte** count without UTF-8 validity checking. Vanilla `Utf8String.read(buf, maxLength)` allows up to `max_len * 3` UTF-8 bytes (bounding decoded UTF-16 code units to `max_len`) and rejects invalid UTF-8 sequences. Multi-byte UTF-8 player chat/channel strings near `max_len` can be rejected earlier than Vanilla.
- **Packed block position (`pack_pos` / `unpack_pos`, `L142-158`)**: Exact Java 1.14+ layout (`X: 26b << 38 | Z: 26b << 12 | Y: 12b`) with exact two's-complement sign extension (`0x2000000` / `0x800`).

### 2.2 `src/protocol/java_packets/decoders.goose` (219 lines)
- **Movement & UseItemOn finiteness (`L44-81, L97-116`)**: All float/double decoders (`decode_move_pos`, `decode_move_pos_rot`, `decode_move_rot`, `decode_use_item_on_full`) verify `is_finite()` on every coordinate, rotation, and cursor offset before returning `true`.
- **`decode_container_click` (`L14-26`)**: Reads `win_id`, `state_id`, `slot`, `button`, and `mode`, ignoring the trailing Java 26.3 `changedSlots` `HashedStack` map and `carriedItem` payload, and does not range-check `mode` (`0..6`) inside the decoder (relies on handler validation).
- **`decode_set_creative_slot` (`L28-40`)**: Caps `count` at `MAX_CREATIVE_SLOT_COUNT = 99` (matching Java 26.3 DataComponent `max_stack_size` ceiling) and rejects `item_id <= 0` when `count > 0`. Ignores trailing DataComponent patches.
- **`decode_use_item_on_full` (`L97-116`)**: Guards `foff + 14 >= payload.len` (ensuring at least 1 byte remains for `sequence` VarInt) and checks `cx/cy/cz` finiteness; discards `cx`, `cz`, `inside`, and `worldBorderHit` flags (returning `cy` only).
- **`decode_config_custom_payload` (`L191-196`)**: Doc comment states `channel(32767)` (Vanilla limit), while code enforces `codec::read_string(payload, 0, 256)` — intentional DoS tightening, but comment and cap diverge.
- **`decode_known_packs` (`L140-156`)**: Caps `count` at `64` and each string at `256`, but does **not** verify `off == payload.len` (trailing bytes ignored), unlike `decode_handshake_intention` (`L178`) which requires exact length (`n1 + n2 + 2 + n4 == payload.len`).
- **`is_valid_java_username` (`L182-189`)**: Enforces `1..=16` printable non-whitespace ASCII (`0x21..=0x7E`), matching Vanilla `StringUtil.isValidPlayerName` (`ch > 32 && ch < 127`).

### 2.3 `src/protocol/java/poll.goose` (461 lines)
- **RX Packet Limit (`L28-31`)**:
  - `MAXIMUM_UNCOMPRESSED_LENGTH = 8388608` (8 MiB) matches Vanilla 26.3 `CompressionDecoder`.
  - `MAX_RX_PACKET_LEN = 32768` (`RX_BUF_CAP = 32768 + 5`, 32 KiB) is significantly smaller than Vanilla's `2,097,152` (2 MiB) frame cap. This provides strong memory/DoS isolation (`MAX_PACKETS_PER_TICK = 256`), but disconnects legitimate clients sending large packets (e.g. long signed books, large structure-block payloads, large custom plugin channels `> 32 KiB`).
- **Compression strictness (`L377-416`)**: Rejects compressed frames where `data_len < c.compression_threshold` (`L402-403`), matching Vanilla strict compression decoding, and uses bounded decompression `net::zlib_decompress_limit` checking exact length equality.
- **Disconnect cleanup (`L64-158`)**: Clears both `tx_buf` and `rx_buf`; scopes entity removal to the disconnecting player's dimension while keeping tab-list removal global.

### 2.4 `src/protocol/java/transport_io.goose` (660 lines)
- **Bounded TX buffer (`L18-20, L177-248`)**: `TX_BUF_MAX_BYTES = 131072` (128 KiB), `TX_COMPACT_THRESHOLD = 65536`, `TX_FLUSH_MAX_RETRIES = 16`. `tx_append` compacts and attempts inline non-blocking flush before appending when full. Note: large single packets or slow-reader bursts exceeding 128 KiB should be tested for partial-write / backpressure drop behavior (`tx_error` flag).
- **Compression framing (`L132-175, L250-292`)**: Compresses when `plen >= threshold` and falls back to `DataLength = 0` uncompressed if `zlib_compress` fails or emits 0 bytes. Shared-threshold pre-encoding across `broadcast_play*` avoids O(N) re-compression.

## 3. Prioritized Follow-Up Recommendations

1. **P1 — Align `decode_config_custom_payload` comment/cap & trailing-byte checks**: Clarify the 256-byte channel cap in the comment at `decoders.goose:191` and consider validating `off == payload.len` in `decode_known_packs` and `decode_config_resource_pack_response`.
2. **P1 — UTF-8 validation & code-unit sizing in `codec::read_string`**: Add optional UTF-8 validation and `max_chars * 3` byte ceiling where Vanilla protocol allows multi-byte strings (chat, signs, books, rename).
3. **P2 — Range-check `mode` (`0..6`) in `decode_container_click` & document `HashedStack` discard**: Validate click mode bounds early and track DataComponent patch decoding for creative slots.
4. **P2 — Evaluate `MAX_RX_PACKET_LEN` (`32 KiB`)**: Document the intentional 32 KiB cap or raise it selectively for Play-state book/custom-payload packets if Vanilla parity scenarios exceed 32 KiB.

## 4. Verification Status

- `goose build` / `goose run` skipped per rules. Recommended suites: `tests/test_area01_java_protocol.goose`, `tests/test_parser_fuzz.goose`, `tests/test_vanilla_parity.goose`.
