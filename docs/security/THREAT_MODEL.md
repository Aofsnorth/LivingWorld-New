# LivingWorld-New Threat Model (`D9`)

- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Targets:** Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`) & Bedrock Edition `26.66` / `1.26.66` (Protocol `2225`, NetherNet)
- **Last Verified:** `2026-12-04`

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
| Native Crypto & DTLS FFI Boundary | Peer ECDH/ECDSA public keys & SPKI DER, RSA-1024 ciphertexts, AES-GCM tags/AAD, DTLS 1.2 records, key/IV lengths | Explicit length/range checks, P-384 on-curve & non-zero scalar checks, `lw_ct_memeq` 16B GCM tag verify, `lw_os_csprng_fill` fail-closed OS entropy, `lw_secure_zero` | `src/native/lw_crypto_ct.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c` |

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
4. **Cryptographic assurance & remaining native crypto boundaries**. In-tree C99 cryptographic primitives are scoped across four modules plus `src/native/lw_crypto_ct.h`:
   - **`src/native/lw_crypto_ct.h`**: Provides `lw_secure_zero` (`SecureZeroMemory` on Windows; `volatile` `memset` + compiler memory barrier on POSIX), constant-time bitwise/comparison helpers (`lw_ct_mask_from_bit`, `lw_ct_is_zero_u32`, `lw_ct_is_nonzero_u32`, `lw_ct_eq_u32`, `lw_ct_select_u32`, `lw_ct_select_u8`, `lw_ct_cond_copy_u32`, `lw_ct_cond_swap_u32`, `lw_ct_memeq`), thread-safe one-time init (`lw_call_once`), and fail-closed OS CSPRNG (`lw_os_csprng_fill`).
   - **Module status**:
     - `src/native/lw_crypto.c` (MD5, SHA-1/MC signed-hex, SHA-256/Bedrock MAC, SHA-384, AES-128-CFB8, AES-256-CTR, Base64): Uses `lw_secure_zero` on digests, keys, round keys, and state; AES uses S-box table lookups (not constant-time).
     - `src/native/lw_dtls_crypto.c` (CSPRNG, CRC-32C, HMAC-SHA256, TLS 1.2 PRF, AES-128-GCM, DTLS 1.2 record framing): Uses `lw_os_csprng_fill`, `lw_call_once`, `lw_ct_memeq` for 16-byte GCM tag verification, and `lw_secure_zero`; AES uses T-table lookups (not constant-time).
     - `src/native/lw_dtls_x509.c` (DTLS P-384 ECDSA sign & X.509 v3 DER cert): Uses `lw_crypto_ct.h` constant-time BigInt/Jacobian point arithmetic (`dtls_p384_scalar_mul_g`) and `lw_secure_zero`.
     - `src/native/lw_crypto_asym.c` (P-384 ECDH, ES384 sign/verify, SPKI DER, RSA-1024): Uses `lw_crypto_ct.h` with P-384 on-curve/non-infinity point validation and scalar range (`1..n-1`) checks, constant-time double-and-always-add P-384 scalar multiplication (`p384_scalar_mul`), `lw_ct_memeq` comparisons, thread-safe `lw_once_t` / `lw_call_once` Montgomery initialization, `lw_os_csprng_fill`, and `lw_secure_zero` on private scalars, nonces, shared secrets, and BigInt/Jacobian intermediates (verified by `tests/c/test_lw_crypto_kat.c`); RSA-1024 and underlying BigInt/field branches are not fully constant-time.
   - **Verification & open gaps**: `tests/c/test_lw_crypto_kat.c` verifies 127 Known-Answer and negative-input assertions across `lw_crypto_ct.h`, `lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, and `lw_dtls_x509.c` (compiled with MinGW GCC `-std=c99 -Wall -Wextra -Isrc/native` and executed: `127 passed, 0 failed`). No formal side-channel timing analysis (`dudect`/assembly inspection), sanitizer-backed C fuzzing, or independent external cryptographic audit has been performed yet; the project remains experimental. [C99 Crypto KAT Suite](../../tests/c/test_lw_crypto_kat.c) · [Cryptography tests](../../tests/test_core.goose) · [Wave 19 review](../work/W19-S10-PERF-SEC-ARCH-REVIEW.md)
