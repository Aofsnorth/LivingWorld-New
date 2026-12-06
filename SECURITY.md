# Security Policy

## Supported Scope

LivingWorld targets **Java Edition `26.3`** (protocol `777`) and **Bedrock Edition `26.66`** (protocol `2225`) exclusively on the `main` branch.

High-priority security areas include:
- DTLS 1.2 / TLS / AES-GCM / ECDHE / X.509 cryptographic shims (`src/native/lw_crypto*.c`, `src/native/lw_dtls*.c`)
- Untrusted wire packet decoders (Java TCP, Bedrock RakNet / NetherNet / SCTP, VarInt, NBT, SNBT)
- Remote authentication & texture/skin URL validation (`src/core/auth/`)
- World persistence & zlib/compression bounds (`src/world/persistence/`, `src/native/lw_net.c`)
- RCON, HTTP console, permissions, and plugin compatibility sandboxing (`src/plugin/`)

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, use GitHub Private Vulnerability Reporting:
- https://github.com/Aofsnorth/LivingWorld-New/security/advisories/new

Please include:
1. A clear description of the vulnerability and affected file(s) / protocol path.
2. Minimal reproduction steps or packet/input payload (if safe to share).
3. Potential impact (e.g., DoS/crash, memory corruption, auth bypass, nonce reuse, SSRF).
4. Any suggested fix or mitigation, if you have one.

We aim to acknowledge reports promptly, coordinate a fix privately, and credit reporters in the changelog unless anonymity is requested.
