# LivingWorld-New Dependency & Provenance Audit (`D9`)

- **Audit Date:** `2026-12-03`
- **Baseline Commit:** `2d33fde` (`staging/w8-batch1`)
- **Host Toolchain:** Windows 11 AMD64, Goose `v2026.5` (`C:\Dev\Goose\goose.exe`), Python `3.12.10`, OpenJDK `25.0.4.1 LTS` (oracle-only, never shipped)

## 1. Runtime Dependencies

| Component | Type | Location / Pin | Purpose | Risk & Audit Status |
| --- | --- | --- | --- | --- |
| Goose Standard Library (`std`) | Language stdlib | Bundled with Goose `v2026.5` | Core I/O, sockets, zlib/DEFLATE, threading, queues | **Low** — First-party compiler stdlib, zero external package registry |
| `steel_bridge.dll` | Native FFI (optional/Overworld worldgen) | Local runtime bridge (`src/native/`, not committed in git) | Offloaded Overworld `26.3` terrain generation | **Medium** — Prebuilt binary; Overworld-only with `~0.2771%` residual block-state delta (`docs/BLOCKERS.md`). Pin SHA-256 and build provenance before public distribution. |
| OS Networking & Crypto APIs | Host OS | Windows Winsock / POSIX sockets | TCP (Java `25565`) & UDP/NetherNet (Bedrock `19132`) | **Low** — Standard OS runtime |

## 2. Development, Test & Oracle Dependencies (Not Shipped in Runtime Binary)

| Component | Version / Pin | Scope | Provenance / Legal Constraint |
| --- | --- | --- | --- |
| Python 3 | `3.12.10` (stdlib-only for `tools/cli`, `tools/difftest`, `tools/bench`, `tools/codegen`) | CI, differential testing, fuzzing, benchmarks, codegen | Zero third-party PyPI packages required for core CI/difftest |
| Official Java `26.3` `server.jar` | `26.3` / Protocol `777` / Data `5023` (SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`) | External behavioral oracle only (stored in `.cache/` / `%TEMP%`, **never committed**) | Proprietary Mojang binary; strictly excluded from git per §11.5 |
| Official BDS `1.26.66.1` | `1.26.66.1` / Protocol `2225` | External Bedrock behavioral oracle only (**never committed**) | Proprietary Mojang binary; strictly excluded from git |
| `Mojang/bedrock-protocol-docs` | Tag `v1.26.66` | Official Bedrock protocol schema reference | Public Mojang protocol documentation |

## 3. Dependency Policy

- No new runtime or native FFI dependency may be introduced without documenting justification, license compatibility, SHA-256 provenance, and security review in this file.
- `tools/cli/check_deps.py` enforces the internal acyclic module DAG (`395` source files, `2,146` edges, `0` violations, `0` cycles on `2d33fde`).
