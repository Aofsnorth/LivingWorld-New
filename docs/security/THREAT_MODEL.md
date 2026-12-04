# LivingWorld-New Threat Model (`D9`)

- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Targets:** Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` / `1.26.66` (Protocol `2225`, NetherNet)
- **Last Verified:** `2026-12-03`

## 1. Protected Assets

1. **Authoritative World & Player State** (`worlds/`, LWR2 region files, `level.meta`, `playerdata/*.dat`, container & entity persistence).
2. **Server Availability & Tick Budget** (`50 ms` per-tick budget, bounded RSS, zero-heap Goose data stack).
3. **Authentication & Operator Privileges** (`config/ops.txt`, `config/config.yml`, Mojang/Xbox session verification, online-mode keys).
4. **Host Filesystem & Native FFI Boundary** (`steel_bridge.dll` worldgen FFI, resource-pack HTTP/archive serving).

## 2. Trust Boundaries

| Boundary | Untrusted Input | Authoritative Guard | Source Module |
| --- | --- | --- | --- |
| Java TCP Socket (`25565`) | VarInt frame lengths, compressed/uncompressed packets, chat/commands | Per-tick packet cap (`MAX_PACKETS_PER_TICK = 256`), zlib cap (`MAX_DECOMPRESS_BYTES = 16 MiB`), bounds-checked VarInt/string decoders | `src/protocol/java/poll.goose`, `src/core/net.goose`, `src/protocol/codec/` |
| Bedrock NetherNet / UDP (`19132`) | SCTP/WebRTC/RakNet frames, compressed batch payloads, item stack requests | `MAX_DECOMPRESS_BYTES = 16 MiB`, subchunk palette validation, anticheat reach/speed checks | `src/protocol/bedrock/`, `src/protocol/bedrock/nethernet/sctp.goose` |
| NBT & Resource Pack Deserialization | Nested compounds/lists, oversized strings, ZIP/DEFLATE members | `MAX_NESTING_DEPTH = 512`, `MAX_STRING_LEN = 65535`, `NBT_MAX_STRING_LEN = 32767`, `unpack_pack_member(..., MAX_DECOMPRESS_BYTES)` | `src/protocol/nbt/dom.goose`, `src/protocol/nbt/decode.goose`, `src/protocol/resourcepack_archive.goose` |
| Persistence / Disk Load | Corrupted LWR2 region indexes, mismatched save versions, truncated chunk sections | Header version validation (`v5`/`v6`), bitmask checks, `corrupt LWR2 region index (quarantined)`, `write_file_atomic`, `DataVersion 5023` enforcement | `src/world/persistence/chunks.goose`, `src/world/persistence/meta.goose` |
| Gameplay & Movement Actions | Speed/fly/reach exploits, packet floods, malformed inventory clicks | Edition-agnostic anticheat (`MAX_PACKETS_PER_SEC = 200`, `check_player_move_dt`, `check_player_block_reach`, `check_player_attack`) | `src/gameplay/anticheat/` |
| Command & Operator Interface | Slash commands, selectors, console input | Operator permission gating (`ops.txt` / config `ops`), explicit argument parsing | `src/command/` |

## 3. Threat Actors & Attack Surfaces

- **Unauthenticated Network Flooder**: Sends oversized VarInt frames, zip-bomb compressed packets, or connection floods during Handshake/Login.
  - *Mitigation*: `MAX_DECOMPRESS_BYTES` (16 MiB) hard cap in `src/core/net.goose`; `MAX_PACKETS_PER_TICK = 256` in `src/protocol/java/poll.goose`; `MAX_PACKETS_PER_SEC = 200` in `src/gameplay/anticheat/types.goose`.
- **Authenticated Malicious Client**: Sends deeply nested NBT, out-of-range block/entity interactions, teleport/speed exploits, or illegal container slot clicks.
  - *Mitigation*: `MAX_NESTING_DEPTH = 512` and `MAX_STRING_LEN = 65535` in `src/protocol/nbt/`; server-authoritative reach (`within_block_interact_reach` & `anticheat::check_player_block_reach`), movement (`check_player_move_dt`), and combat (`check_player_attack`) validation.
- **Corrupted/Tampered World Save**: Modified `level.meta` or truncated LWR2 region file causing out-of-bounds reads or silent data corruption.
  - *Mitigation*: Strict chunk format version (`v5`/`v6`) and section bitmask checks, automatic quarantine of corrupt LWR2 region indexes, atomic rename writes (`write_file_atomic`), and explicit rejection of unsupported save data versions.

## 4. Residual Risks & Follow-Up

1. **Offline-mode exposure**. The checked-in configuration binds both listeners to `0.0.0.0`, with `java.onlineMode: false` and `bedrock.authDisabled: true`. Set both bind addresses to `127.0.0.1` for same-machine evaluation. Keep offline-mode listeners on trusted test networks. [Checked-in configuration](../../config/config.yml)
2. **External FFI (`steel_bridge.dll`)**: Prebuilt native worldgen bridge runs in-process; binary integrity and provenance must be pinned before public release (`docs/security/DEPENDENCY_AUDIT.md`).
3. **Malformed-Packet Fuzzing Expansion**: Dedicated negative-input fuzzing for malformed Java/Bedrock wire frames and truncated NBT payloads is tracked alongside `tools/difftest/fuzzer.py` (`docs/testing/TEST_STRATEGY.md`).
4. **Cryptographic assurance**. The Java and NetherNet implementations include in-tree C cryptographic primitives. The repository records test vectors and internal memory-safety and parser reviews. Independent review of the cryptographic implementation is undocumented. The project remains experimental. [Cryptography tests](../../tests/test_core.goose) · [Wave 19 review](../work/W19-S10-PERF-SEC-ARCH-REVIEW.md)
