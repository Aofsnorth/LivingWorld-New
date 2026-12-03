# LivingWorld-New Security Policy (`D9`)

- **Scope:** LivingWorld-New server binary (`livingworld.goose`, `src/`), build/CI tooling (`tools/`), and generated registries.
- **Last Verified:** `2026-12-03` (`staging/w8-batch1 @ 2d33fde`)

## 1. Mandatory Security Controls

All production code merged into `staging/*` or `main` must uphold the following invariants without altering valid Vanilla Java `26.3` or Bedrock `26.66` client behavior:

1. **Bounded Network Decoding & Decompression**:
   - All DEFLATE/zlib decompression MUST go through `src/core/net.goose` (`MAX_DECOMPRESS_BYTES = 16777216`, 16 MiB cap; compression levels clamped to `[0..9]`).
   - Java socket polling enforces `MAX_PACKETS_PER_TICK = 256` (`src/protocol/java/poll.goose`).
   - Anticheat enforces `MAX_PACKETS_PER_SEC = 200` (`src/gameplay/anticheat/types.goose`).
2. **Bounded NBT & String Parsing**:
   - NBT decoding enforces `MAX_NESTING_DEPTH = 512` and `MAX_STRING_LEN = 65535` (`src/protocol/nbt/dom.goose`, `decode.goose`).
   - Crossplay chat/UI enforces `NBT_MAX_STRING_LEN = 32767` (`src/protocol/crossplay/chat_ui.goose`).
   - Resource pack archive extraction caps unpacked members at `net::MAX_DECOMPRESS_BYTES` (`src/protocol/resourcepack_archive.goose`).
3. **Goose Memory & Bounds Safety**:
   - No heap use-after-free or unchecked pointer arithmetic; bounds checks remain active unless explicitly justified on verified hot kernels (`checkfree fn` only with `--bce-lines` review and zero parity impact).
4. **Secrets, Credentials & Proprietary Assets Hygiene**:
   - Never commit private keys, Xbox Live / PlayFab tokens, session tokens, Mojang server JARs/BDS binaries, proprietary assets, or raw oracle traces.
   - Logging (`src/core/logging`) must never emit session tokens, auth secrets, or raw credentials.
5. **Authorization & Operator Boundaries**:
   - Privileged commands (`/op`, `/give`, `/setblock`, `/gamemode`, `/tick`, `/stop`, etc.) require verified operator status or server console authority.

## 2. Vulnerability Handling & Verification

- **Malformed Input Testing**: Negative/malformed packet and corrupt-save tests must be maintained separately from valid vanilla protocol conformance tests so security hardening never masks vanilla parity regressions.
- **Triage**: Any verified crash, panic, unbounded memory growth, decompression bypass, or privilege escalation is classified as **P0 Critical** and blocks release until fixed with a permanent regression test.
