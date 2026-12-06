# Third-Party Notices

LivingWorld itself is licensed under the **MIT License** (see [`LICENSE`](LICENSE), Copyright (c) 2026 Aofsnorth).

## Native C99 Shims (`src/native/`)

All C99 runtime shims currently bundled in `src/native/` (`lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`, `lw_ext_bridge.c`, `lw_net.c`, `lw_net_console_http.c`, `lw_net_transport.c`, `lw_png.c`, `lw_steel_bridge.c`) are self-contained, first-party portable C99 implementations with **no vendored third-party C libraries** in this repository.

## Optional Runtime / Toolchain Components

- **Goose Compiler (`v2026.5`):** Required to build and format `.goose` sources (external toolchain; see https://github.com/aardappel/goose).
- **Optional Dynamic Worldgen Library (`lw_steel_bridge.c`):** Supports dynamically loading an external SteelMC-compatible native worldgen DLL/SO at runtime when provided by the operator; no binary is vendored in this repository.
- **Optional Future Crypto Backend Hook (`lw_crypto_backend.h`):** Includes a compile-time backend interface flag (`LW_CRYPTO_BACKEND_MBEDTLS=1`) for an optional future Apache-2.0 mbedTLS adapter; mbedTLS is not currently vendored.

## Minecraft Trademark Disclaimer

Minecraft is a trademark of Mojang Synergies AB / Microsoft Corporation. LivingWorld is an independent open-source project and is not affiliated with, endorsed by, or sponsored by Mojang or Microsoft.
