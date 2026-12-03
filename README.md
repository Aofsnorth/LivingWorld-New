<div align="center">

# ⬢ LivingWorld *(Goose Edition)*

**Experimental Zero-Heap, Memory-Safe Native Cross-Play Minecraft Server in [Goose](https://aardappel.github.io/goose/)**

Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) · Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`) · Native Cross-Play · Zero JVM · Zero GC

[![CI](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml/badge.svg)](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml)
[![Status: Active WIP](https://img.shields.io/badge/status-active%20WIP%20(experimental)-f59e0b?style=flat-square)](#-project-status--known-issues)
[![Developed By: AI](https://img.shields.io/badge/developed%20by-AI%20Assisted%20%2F%20AI%20Built-8b5cf6?style=flat-square)](#-ai-development-disclosure)
[![Language: Goose](https://img.shields.io/badge/language-Goose%20v2026.4-f59e0b?style=flat-square)](https://aardappel.github.io/goose/)
[![Java Edition](https://img.shields.io/badge/Java%20Edition-26.3%20(777)-22c55e?style=flat-square)](#-protocol-compatibility)
[![Bedrock Edition](https://img.shields.io/badge/Bedrock%20Edition-26.66%20(2225)-38bdf8?style=flat-square)](#-protocol-compatibility)
[![License](https://img.shields.io/badge/license-MIT-64748b?style=flat-square)](./LICENSE)

[AI Disclosure](#-ai-development-disclosure) · [Status & Known Issues](#-project-status--known-issues) · [Wave 0–5 Highlights](#-wave-05-verified-highlights) · [RAM & Footprint](#-memory--footprint-ram-usage) · [Architecture](#-architecture) · [Quick Start](#-quick-start) · [CI & Verification](#-verification-gate--ci)

</div>

---

> ### 🤖 AI Development Disclosure
>
> **This project is developed and written by AI** (under human direction, architecture review, and live client testing by [@Aofsnorth](https://github.com/Aofsnorth)).
>
> Nearly all Goose source code, C99 FFI shims, protocol encoders/decoders, test suites, and documentation in this repository are authored by AI coding agents as an experiment in rewriting a full cross-play Minecraft server from Go into the [Goose](https://aardappel.github.io/goose/) systems programming language. Expect rough edges, evolving APIs, and active bug fixing — do **not** deploy this in production.

---

## 🚧 Project Status & Known Issues

Strict vanilla parity remains a work in progress (baseline `main @ 49d7972`, GitHub Actions **7/7 GREEN**). See [oracle evidence and phase checklist](docs/PROGRESS.md), [parity matrix](docs/PARITY.md), [open blockers](docs/BLOCKERS.md), and [benchmark results](bench/RESULTS.md). Registry references, passing unit tests, and paired runtime observations are not proof of full per-tick vanilla equivalence.

**Exclusive protocol targets (zero legacy compatibility):** Java Edition **`26.3`** (protocol `777`, data version `5023`, data pack `121.0`) and Bedrock Edition **`26.66`** (`1.26.66`, protocol `2225`).

| Subsystem | Current Status | Verified Notes (`main @ 49d7972`) |
| :--- | :--- | :--- |
| **Core Architecture & CI** | 🟢 Working | Strictly acyclic 7-layer DAG (`check_deps.py`: 257 `.goose` files, 1,394 edges, 0 cycles), 7/7 GitHub Actions jobs GREEN (Ubuntu / Windows / macOS), ~5.6 MiB (`5.84 MB`) native C99 FFI binary |
| **Java Edition (`26.3`, `777`)** | 🟢 Playable | Join, rate-limited terrain streaming (Overworld + Nether/End), movement, Java 1.9+ tool attack cooldown & combat (5/5 melee/fall/fatal-fall/absorption/respawn oracle fixtures PASS), containers & quick-move, redstone/pistons/devices, boats & minecarts, smooth weather, Locator Bar (`Waypoint`), chat, commands, clean disconnect, and block/crack sync |
| **Bedrock Edition (`26.66`, `2225`)** | 🟢 Playable *(BDS auth open)* | NetherNet + RakNet v11; retail Bedrock `1.26.65` connects & spawns in-game after fixing Rabbit `InitialConnection-58` (`ResourcePackStack` wildcard `"*"` `BaseGameVersion` & removing synthetic `d34cfa4b` pack in `69be6f9`) and matching BDS `1.26.66.1` `a=identity idp.domain=self` SDP (`fca6cb4`); `huge_mushroom_bits` mapped (`49d7972`); 1,100/1,100 stats trials PASS |
| **Cross-Play Sync** | 🟢 Playable | `35,723`-state block mapping, 5/5 simultaneous Java + Bedrock E2E steps PASS (login, visibility, bidirectional block edits, chest/furnace sync, `/stop` persistence reload), `SkinBridge` 4.5s main-thread join stall eliminated (`996c66f`), Ely.by + Mojang + HD RGBA downscaler |
| **Performance & Memory** | 🟢 Working | `367 → 0` kept bounds checks in owned `src/world/{chunk,light/*,redstone/*}` kernels, `MobEntity` `941 → 336 B`, `Villager` `818 → 578 B`, zero-alloc transport/poll scratch buffers, work-only MSPT tracking, budgeted 20 Hz tick loop |
| **Resource Packs & Cooldown HUD** | 🟢 Working *(Opt-in HUD)* | Unified Java (HTTP + SHA-1) and Bedrock (pure-Goose STORED ZIP / `.mcpack` + Protocol `2225` handshake) serving; opt-in BossEvent cooldown HUD **v2.3.0** (`gen_bedrock_cooldown_pack.py --boss --download`, distinct UUID, Java-styled crosshair alpha) verified independently from quarantined `v1.0.4`/`v1.0.5` |

### Honest Limitations & Open Gaps

- **Worldgen (`steel_bridge.dll`)**: The native SteelMC FFI bridge is **Overworld-only** and retains a **~0.28%** (`0.2771%` `cave_air`/`void_air`-normalized; `0.3167%` raw) block-state delta vs vanilla Java `26.3` across 125 live chunks (`100.0000%` 3D biome match). Nether and End run pure-Goose generators, and `abandoned_camp` has 100/100 seed locator parity without physical jigsaw placement in `generate_overworld_fallback`.
- **Bedrock Oracle (BDS `1.26.66.1`)**: Official BDS `1.26.66.1` is NetherNet-only and rejects unauthenticated connections at **Xbox Live / PlayFab Login** (`docs/BEDROCK_LOGIN_EVIDENCE.md`, `docs/BLOCKERS.md`). LivingWorld's RakNet/NetherNet tests and retail `1.26.65` spawn do not prove authenticated BDS `1.26.66.1` gameplay parity.
- **1-Hour Soak & Exclusive MSPT Baselines**: Wave 5 performance figures are deterministic proxies (BCE, struct sizes, codec allocs) and shared-load harness smokes (`bots100` dispatch smoke + 60s `--bots 4` soak). The full 1-hour (`3600s`) `bench_soak.py` run and exclusive-slot `bench_mspt.py` baseline are pending an exclusive bench slot on `main`.
- **Fuzzer & Random-Tick / RNG Diffs**: Live vanilla `26.3` oracle differential fuzzing and world-physics suites (`bp2_fluids`, `bp3_fire`, `bp4_bp5_crops`, `bp6_env_randomticks`) still exhibit superflat spawn-height (`y=-60` vs `y=64`), ambient `y=-61` grass/dirt, and RNG/timing diffs; large registry bursts can still hit socket closes (`WinError 10054/10061`). Paired runtime observations (`1,008 / 46,955`) are wire-level observations, not strict parity certifications.
- **Open Hygiene & Container ICRs**: `42` standalone `tests/test_*.goose` suites are not yet wired into `tests/run_tests.goose`, `13` domain sites still branch on `version::Edition.Java` instead of `mechanics.mode`, and 3 container/redstone block-state ICRs (`brewing_stand` bottle bits, `crafter` pulse, `barrel` open state) remain open.

---

## 📈 Wave 0–5 Verified Highlights

Grounded in `main @ 49d7972` and the consolidated Wave 5 reports ([Tab 1: Oracle](docs/work/W5_TAB1_ORACLE.md), [Tab 2: Fuzz & Verify](docs/work/W5_TAB2_FUZZ_VERIFY.md), [Tab 3: Perf & Soak](docs/work/W5_TAB3_PERF_SOAK.md)):

- **Live Paired Java `26.3` Runtime Coverage (`W5_TAB1_ORACLE.md`)**: Expanded paired runtime registry observations from **`152 → 1,008 / 46,955`** (`+856`, **6.63×**) across 28 provenance-bound captures (`46,955 / 46,955` static scenario coverage). **5/5** live combat, fall damage, fatal fall, absorption, and respawn fixtures **PASS** with `0` divergences, alongside `bp11_devices` (8/8), `bp1_falling_blocks` (5/5), `bp7_support` (5/5), `bp12_14_interact` (3/3), `containers_crafting` (3/3), `enchant_anvil_brewing` (3/3), `items_enchants_effects` (2/2), `particles` (4/4), and S5/S7 mob & world FX oracles.
- **Hot-Kernel BCE Elimination (`W5_TAB3_PERF_SOAK.md`)**: Reduced kept bounds checks from **`367 → 0`** (**-100%**, `884` elided) across owned `src/world/{chunk,light/*,redstone/*}` kernels (`livingworld.goose` whole-program kept checks `4,750 → 4,383`, global data stacks `147 → 146`).
- **Entity Memory & Net Codec Wins (`W5_TAB3_PERF_SOAK.md`)**: Shrunk packed **`MobEntity` `941 B → 336 B`** (-64.3%, 2.80× via pooled `MobPath` in `mob::Store`) and **`Villager` `818 B → 578 B`** (-29.3%, 1.42×); eliminated local `u8[>..]` transport/poll scratch buffers (`0` remaining), replaced `O(N)` `pop()` loops with `.resize()`, and coalesced multi-player TX.
- **Cross-Play & Retail Bedrock Fixes (`996c66f`, `69be6f9`, `fca6cb4`, `49d7972`)**: Eliminated the **`4.36s–4.53s`** synchronous `SkinBridge` main-thread join stall; fixed `UseItemOn` air echo, `/setblock` broadcast idempotency, and `0x00` packet literal; removed the synthetic `d34cfa4b` pack from `ResourcePackStack` and switched `BaseGameVersion` to `"*"` (fixing retail Bedrock `1.26.65` Rabbit `InitialConnection-58` so clients connect & spawn in-game); mapped `huge_mushroom_bits` for mushroom blocks & stems in `lw_bedrock_26_66_data.c`; restyled the opt-in BossEvent cooldown HUD pack to **v2.3.0**.
- **Bedrock Equivalence & Cross-Edition Live E2E (`W5_TAB2_FUZZ_VERIFY.md`)**: **`1,100 / 1,100`** (`100.000%`, Wilson 95% CI `[99.652%, 100.000%]`) Bedrock stats trials PASS across MOTD, RakNet Play, NetherNet HTTP/SDP, STUN/DTLS/SCTP, and Schema/Registry (6/6 Bedrock scripts PASS); **5/5** simultaneous Java `26.3` + Bedrock `1.26.66` cross-edition E2E steps PASS (`tools/difftest/crossplay_e2e_fixture.py`).
- **Worldgen & Stability Sweeps (`W5_TAB2_FUZZ_VERIFY.md`, `W5_TAB3_PERF_SOAK.md`)**: **`30,000`-chunk** multi-dimension worldgen sweep (100 seeds × 100 chunks × 3 dims: `0` crashes, `100%` bedrock/biome invariants, `100%` FNV-1a determinism; Java `26.3` `dappled_forest` & poplar trees verified); **`1,000 / 1,000`** LivingWorld stability fuzz scenarios (`5,000,000` ticks, `0` crashes); `bench_mspt.py` `bots100` client dispatch lag cut **`41.7 ms → 10.918 ms`** (3.82×); 60s `--bots 4` `bench_soak.py` smoke PASS (`0` ticks > 50 ms, `+0.012 MiB` RSS drift).

---

## 📊 Memory & Footprint (RAM Usage)

Measured on Windows x64 (`livingworld.exe` built with `goose build -o livingworld.exe livingworld.goose`, `--no-tui`):

| Metric | Measured Value | Notes |
| :--- | :--- | :--- |
| **Native Binary Size** | **~5.57 MiB** (`5.84 MB` / `5,843,456 B`) | Single standalone Windows x64 executable (`livingworld.exe`) including baked Java `26.3` + Bedrock `2225` LUTs, NetherNet DTLS/SCTP, and pure-Goose worldgen (zero JVM) |
| **Idle Superflat Working Set (RSS)** | **~8.3–9.1 MiB** *(Peak: 9.31 MiB)* | Measured in exclusive slot (`bench_mspt.py` 250 ticks & `bench_soak.py` 60s flat-RSS soak, 0 players, `--no-tui`) |
| **Active Load RSS (`20` Java Bots)** | **~15.93 MiB** *(Peak: 15.95 MiB)* | Exclusive-slot `bench_mspt.py` (`bots20`, superflat, `view_distance=4`, mean MSPT `3.05 ms`, 0 ticks > 50 ms) |
| **Overworld Live RSS (`steel_bridge.dll`)** | **~100–160 MiB** | Live Overworld with native `steel_bridge.dll` (`40.6 MB`) + `viewDistance=10` loaded chunks (the native context releases after 3s without chunk generation once no players are online) |
| **Per Loaded Chunk (`bench_chunk_mem.py`)** | **~102.7 KiB** *(Overworld typical)* | `2,767 B` chunk header + inline 24-section storage (`16×16×384`); projected RSS `16.0 / 106.3 / 1009.3 MiB` at `100 / 1k / 10k` chunks |
| **Packed Entity Layouts** | **`MobEntity` 336 B · `Villager` 578 B** | Reduced from `941 B` / `818 B` in Wave 5 (`+577 B` pooled `MobPath` only while actively pathing) |

**Built-in Memory & Tick-Loop Optimization**:
- **Lazy Worldgen & Idle SteelMC Release**: The server creates the native worldgen context on the first Overworld chunk request. SteelMC manages bounded cache epochs while players explore. The server releases the context after 3 seconds without chunk generation once no players are online.
- **Automatic Chunk Eviction**: `world::evict_far_chunks` runs every 200 ticks (10 seconds) to evict out-of-range chunks when players move or disconnect.
- **Budgeted 20 Hz Tick Loop**: Work-only MSPT measurement (excluding inter-tick sleep), rate-limited Java chunk generation (`8 ms` / max 2 newly generated chunks per batch with TCP backpressure), budgeted 3×3 lighting (`2` chunks / `64` edits per tick), coalesced multi-player TX, and zero-work fast-paths for empty subsystems or editions with 0 active viewers.

---

## 📖 Overview

**LivingWorld (Goose Edition)** is a from-scratch rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) (originally written in Go) into the [Goose](https://aardappel.github.io/goose/) systems programming language. It is **not** a Paper, Spigot, or Nukkit fork, requires **no JVM**, and runs **Minecraft: Java Edition** and **Minecraft: Bedrock Edition** players together in one server-authoritative world without Geyser, Floodgate, or an external translation proxy.

Every 20 Hz tick — movement validation, block updates, combat math, hunger/exhaustion, weather transitions, redstone updates, random ticks, and mob AI — is simulated once in an **edition-agnostic domain core** and projected outward to both protocol adapters.

### ⚡ Why Goose?

[Goose](https://aardappel.github.io/goose/) is a memory-safe systems language with **no heap allocator (`malloc`/`free`)**, **no garbage collector**, and **no lifetime annotations**. It compiles to C and native machine code, placing dynamic values inline on compiler-managed data stacks:

| Characteristic | Traditional JVM Server | LivingWorld *(Goose Edition)* |
| :--- | :--- | :--- |
| **Runtime** | JVM + JIT + Garbage Collector | Single native executable |
| **Memory Model** | Heap-allocated objects with GC pauses | Zero-heap, inline data-oriented layouts |
| **Cross-Play** | Requires external Geyser / Floodgate proxy | Native Java TCP + Bedrock NetherNet / RakNet built in |
| **Cold Startup** | Several seconds | Near-instantaneous (`< 50 ms`) |
| **Tick Determinism** | Subject to GC stop-the-world spikes | Pause-free 20 Hz (`50 ms`) loop |

---

## 🌐 Protocol Compatibility

LivingWorld uses a unified `LWVersion` capability matrix (`--version` / `/lwversion`) targeting exclusive modern releases with zero legacy protocol compatibility:

| Edition | `LWVersion` | Target Release | Protocol | Data / Pack | Default Port | Transport |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Minecraft: Java Edition** | `26.3/26.66` | `26.3` | `777` | Data Version `5023` · Data Pack `121.0` | `25565` | TCP |
| **Minecraft: Bedrock Edition** | `26.3/26.66` | `26.66` (`1.26.66`) | `2225` | Retail `1.26.65` connects & spawns in-game | `19132` | NetherNet + RakNet v11 (official BDS `1.26.66.1` is NetherNet-only) |

---

## 🏗️ Architecture

The codebase is organized around four foundational software engineering principles and the official [Goose package specification](https://github.com/aardappel/goose/blob/master/docs/packages.md):

1. **Information Hiding (Parnas, 1972)** — Each module encapsulates a single design decision likely to change (wire formats, chunk storage, C99 FFI shims, baked protocol LUTs, mob AI).
2. **Acyclic Dependencies Principle (Martin, Clean Architecture)** — Top-level packages under `src/` form a **strictly acyclic directed graph (DAG)** enforced by `tools/cli/check_deps.py` (`257` `.goose` files, `1,394` edges, `0` cycles or upward violations).
3. **Hexagonal Architecture / Ports & Adapters (Cockburn, 2005)** — Core domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) never import `src/protocol/*`; `protocol/java` and `protocol/bedrock` act strictly as replaceable outer adapters.
4. **Self-Contained Goose Package Layout** — `src/` is a self-contained Goose package (`src/lw.goose`, `src/lw.build`, `src/native/`) with zero parent-directory (`../`) escapes, separating hand-written C99 runtime shims (`src/native/`) from baked/generated protocol data tables (`src/native/data/`).

### Acyclic Layer Dependency Graph

```text
Layer 6  server/    ──▶ [protocol, command, entity, world, gameplay, plugin, core]
                             │
Layer 5  protocol/  ──▶ [command, entity, world, gameplay, core]   (Java TCP + Bedrock NetherNet/RakNet Adapters)
                             │
Layer 4  command/   ──▶ [entity, world, gameplay, core]            (Command Parser & RBAC Dispatcher)
                             │
Layer 3  entity/    ──▶ [world, gameplay, core]                    (Players, Mobs, Villagers, Drops, A* Pathfind, Spatial)
                             │
Layer 2  world/     ──▶ [gameplay, core]                           (Chunks, Terrain, Light, Redstone, Persistence, Dimensions)
                             │
Layer 1  gameplay/  ──▶ [core]                                     (Blocks, Items, Crafting, Containers, Combat, RBAC, Anti-Cheat)
                             │
Layer 0  core/ · plugin/ ──▶ []                                    (Zero Internal Dependencies + Audited C99 FFI)
```

### Repository Layout

```text
LivingWorld-New/
├── livingworld.goose              # Root CLI executable entrypoint
├── livingworld.build              # Goose build sidecar (output binary name)
├── AGENTS.md                      # Engineering standards, memory discipline & agent rules
├── README.md                      # Project documentation
├── LICENSE                        # MIT License
├── .github/workflows/ci.yml       # 7-job GitHub Actions CI (Ubuntu / Windows / macOS)
├── bench/
│   └── RESULTS.md                 # Recorded benchmark & footprint baselines
├── config/
│   ├── config.yml                 # Server YAML configuration (with LW_* env overrides)
│   └── ops.txt                    # Operator allowlist (persisted via /op & /deop)
├── docs/                          # Architecture, parity matrix, blockers, oracle & Wave 5 reports
│   ├── ARCHITECTURE.md            # Layering rules, invariants & design notes
│   ├── PROGRESS.md                # Phase checklist & verified commit checkpoints
│   ├── PARITY.md                  # 46,955-entry Java 26.3 registry parity matrix
│   ├── BLOCKERS.md                # Active blockers & external oracle constraints
│   └── work/                      # Per-WP & Wave 5 consolidated reports (W5_TAB1..3)
├── src/                           # Self-contained Goose package (`lw`)
│   ├── lw.goose                   # Package root entry & version metadata
│   ├── lw.build                   # Package native C99 build manifest
│   ├── native/                    # Hand-written C99 FFI shims
│   │   ├── lw_net.c               # Cross-platform TCP/UDP, signals, TUI, CRC-32, SHA-256
│   │   ├── lw_crypto.c            # Online-mode AES-128-CFB8, SHA-1, RSA, P-384 primitives
│   │   ├── lw_dtls_crypto.c       # DTLS / WebRTC crypto primitives for Bedrock NetherNet
│   │   ├── lw_steel_bridge.c      # SteelMC dynamic worldgen loader & SWG1 decoder
│   │   └── data/                  # Baked/generated static protocol & registry LUTs
│   │       ├── lw_block_table_26_3.c    # 35,723 canonical Java 26.3 block states & items
│   │       ├── lw_bedrock_26_66_data.c  # Bedrock 2225 runtime IDs (incl. huge_mushroom_bits) & registries
│   │       └── lw_java_26_3_sync.c      # Pre-encoded 26.3 Configuration registry & tag blobs
│   ├── core/                      # Layer 0: version, logging, access, net FFI, auth/, config/
│   ├── plugin/                    # Layer 0: event-driven cancellable plugin bus
│   ├── gameplay/                  # Layer 1: blocks, item, crafting/, container/, enchant, combat,
│   │                              #          experience, loot, permission/, anticheat/
│   ├── world/                     # Layer 2: chunk, terrain (Overworld/Nether/End), light/, weather,
│   │                              #          hunger, persistence/, dimension, convert, randomticks,
│   │                              #          redstone/, interact/, crack, world
│   ├── entity/                    # Layer 3: player/, boat, vehicle/minecart, mob/, villager/, boss/,
│   │                              #          mobspawn, drops/, pathfind/ (A*), spatial, sound/, combat_sim/
│   ├── command/                   # Layer 4: parser, cmd_admin, cmd_world*, cmd_player*, dispatch
│   ├── protocol/                  # Layer 5: codec, nbt, blockconv, crossplay/, skinbridge, resourcepack,
│   │                              #          java/, java_packets/, java_registries, bedrock/ (incl. nethernet/), bedrock_packets/
│   └── server/                    # Layer 6: composition root (server.goose) & interactive TUI (tui.goose)
├── tests/                         # Master test runner + area & parity Goose test suites
│   ├── run_tests.goose            # Master runner (core, gameplay, registries, world, entity, crossplay, server)
│   ├── test_area13_sounds_hud.goose # Standalone sounds & Bedrock HUD parity suite (run in CI)
│   ├── test_fluid_parity.goose    # Standalone fluid physics parity suite (run in CI)
│   ├── test_door_parity.goose     # Standalone door/redstone parity suite (run in CI)
│   └── test_*.goose               # Additional domain & area unit/parity test suites
└── tools/                         # Structured engineering & verification tooling (see tools/README.md)
    ├── cli/                       # Goose CLI tools (versioncheck, worldstat, worldview, worldconvert,
    │                              # packconvert, regdump) + Python CI/DAG/migration runners (run_ci.py, check_deps.py)
    ├── codegen/                   # Registry, index & Bedrock cooldown pack generators
    ├── bench/                     # MSPT, soak, BCE profiler, chunk memory & net codec benchmarks
    ├── oracle/                    # Vanilla Java 26.3 & BDS 1.26.66.1 oracle helpers
    └── difftest/                  # Live differential harness, fuzzer, Bedrock stats & crossplay E2E fixtures
```

---

## ✨ Implemented Modules

- **Configurable Mechanics Mode (`mechanics.mode: java | bedrock`)**: Defaults to `java` — enabling Java attack cooldown across both editions without sending synthetic tip-channel overlay packets. Setting `mechanics.mode: bedrock` switches to Bedrock-oriented combat, damage, and regeneration rules without attack cooldown; strict oracle parity remains unverified.
- **World Format (`LWR2 v6` Paletted) & Worldgen (`src/world/`)**: Flat 24-section inline chunks (`16×16×384`, `Y = -64..319`), CRC-32 verified **`LWR2 v6` paletted** region persistence + Anvil `.mca` conversion, SteelMC native Rust bridge (`worldgen=steelmc-native`, Overworld-only), plus pure-Goose **Nether** and **End** generators, BCE-free hot chunk/light/redstone kernels, smooth weather transitions, pistons/pressure plates/TNT, interactive blocks (`dripleaf`, `functional`), and gravity/fluid flow.
- **Unified Resource Pack System (`src/protocol/resourcepack.goose`)**:
  - **Java Edition (`26.3`, Protocol `777`)**: Pushes validated HTTP/HTTPS resource pack URLs with 40-char hex SHA-1 digest, `mandatory` enforcement, and optional prompt text during Configuration via `CB_CFG_RESOURCE_PACK_PUSH` (`0x09`).
  - **Bedrock Edition (`26.66`, Protocol `2225`)**: Loads unpacked folder packs (auto-packaged on the fly with a built-in pure-Goose **STORED ZIP** packager) or pre-packaged `.zip` / `.mcpack` archives and streams them in 128 KiB chunks with SHA-256 verification over the Protocol `2225` handshake (`ResourcePacksInfo` → `ResourcePackDataInfo` → `ResourcePackChunkData` → `ResourcePackStack` with wildcard `"*"` `BaseGameVersion`).
- **Networking & Cross-Play (`src/protocol/`)**: Java Edition `26.3` TCP (`777`) Handshake/SLP/Login/Configuration/Play, container quick-move & Locator Bar (`CB_PLAY_WAYPOINT`), Bedrock Edition `26.66` NetherNet (HTTP/SDP + STUN/DTLS/SCTP) + RakNet v11 (`2225`) with SubChunk streaming, `AvailableCommands` (`0x4C`), `LevelSoundEvent` (`0x7B`) / `PlaySound` (`0x56`), canonical `35,723`-state block conversion (including `huge_mushroom_bits`), batched cross-edition sync, online-mode C99 crypto, Ely.by + Mojang skins, and non-blocking `SkinBridge` HD RGBA downscaler.
- **Entities & AI (`src/entity/`)**: Edition-agnostic player state, respawn & atomic JSON persistence, boats & minecarts, 20 Hz cross-edition player-vs-player push, status effect wire sync, smooth item drops with instant pickup cleanup, XP orbs, packed `MobEntity` (336 B) & `Villager` (578 B) storage with pooled 3D A\\* pathfinding (`O(N log N)`), spatial hash grid collision pushing (`O(N)`), and projectile/TNT explosion simulation.
- **Gameplay, Commands & Security (`src/gameplay/`, `src/command/`, `src/plugin/`)**: Crafting (`2×2`/`3×3`), persistent chests/furnaces/workstations, enchanting, combat/XP/loot tables, weighted DAG RBAC permissions, persistent `/op`, `/deop` & `/whitelist` enforcement, `/tick` controls, runtime Anti-Cheat engine, built-in Java/Bedrock/console commands, and a cancellable Plugin Event Bus.
- **Interactive Terminal UI (`src/server/tui.goose`)**: Built-in full-screen TUI with scrollable log viewport and inline command prompt (`Up`/`Down`, `PgUp`/`PgDn`, `Enter`, `Ctrl+C`). Pass `--no-tui` for plain stdout/stderr logging.

---

## 🚀 Quick Start

### Prerequisites
- **[Goose](https://aardappel.github.io/goose/)** `v2026.4` or newer (`goose version`)
- **Python 3.10+** (for `tools/cli/run_ci.py`, `check_deps.py`, and codegen/difftest harnesses)
- A C99 compiler for `goose build`:
  - **Windows**: MSVC Build Tools (`cl.exe` / Visual Studio)
  - **Linux / macOS**: `gcc` or `clang`

### 1. Clone & Verify Toolchain

```bash
git clone https://github.com/Aofsnorth/LivingWorld-New.git
cd LivingWorld-New
goose version
goose toolchain
```

### 2. Run Unified Local CI or Test Suite

```bash
# Full local verification gate (format, typecheck, DAG, Goose tests, build, index check, Python tests, old-version grep)
python -X utf8 tools/cli/run_ci.py

# Or run the master Goose test suite directly
goose run tests/run_tests.goose
```

### 3. Build & Run Native Binary

**Windows (PowerShell):**
```powershell
goose build -o livingworld.exe livingworld.goose
.\livingworld.exe --version
.\livingworld.exe --config config/config.yml
```

**Linux / macOS:**
```bash
goose build -o livingworld livingworld.goose
./livingworld --version
./livingworld --config config/config.yml
```

### 4. Connect Clients
- **Java Edition (`26.3`)**: Multiplayer → Direct Connection → `localhost:25565`
- **Bedrock Edition (`26.66`, retail `1.26.65`+)**: Servers → Add Server → `127.0.0.1` · Port `19132`

### 5. Utility CLI Tools

```bash
goose run tools/cli/versioncheck.goose    # Print supported LWVersion protocol matrix
goose run tools/cli/worldstat.goose       # Inspect saved level.json world metadata
goose run tools/cli/worldview.goose       # Inspect Bedrock subchunk & runtime ID mapping
goose run tools/cli/worldconvert.goose    # Convert between Anvil .mca and LWR2 regions
goose run tools/cli/packconvert.goose     # Convert Java <-> Bedrock resource packs
goose run tools/cli/regdump.goose         # Dump canonical block/item registry mappings
```

---

## ⚙️ CLI Flags & Commands

### CLI Flags

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--version` | `false` | Print tab-separated `LWVersion` matrix and exit without binding sockets |
| `--config <path>` | `config/config.yml` | Path to server YAML configuration file |
| `--no-tui` | `false` | Disable full-screen TUI and run plain console logging |
| `--debug-chunks` | `false` | Enable verbose chunk streaming diagnostics |
| `--ticks <n>` | `0` *(infinite)* | Run `n` deterministic 20 Hz ticks and shut down cleanly (CI / benchmark mode) |
| `--trace-damage` | `false` | Emit Java damage-related packet enqueue ticks and raw payload hex for local differential testing |
| `--bench-metrics` | `false` | Emit per-tick work duration (`LW_BENCH work_ns`), online count and monotonic timestamp |

### Built-In Server Commands

`/help` · `/list` · `/lwversion` · `/time <set|add>` · `/weather <clear|rain|thunder>` · `/gamemode <mode> [player]` · `/give <player> <item> [count]` · `/effect <player> <effect|clear> [seconds] [amplifier]` · `/xp <add|set>` · `/setblock <x> <y> <z> <block>` · `/fill <x1> <y1> <z1> <x2> <y2> <z2> <block>` · `/summon <mob> [x] [y] [z]` · `/op <player>` · `/deop <player>` · `/whitelist <on|off|add|remove|list>` · `/kick <player> [reason]` · `/perm` · `/tp` · `/say <msg>` · `/me <action>` · `/tick` · `/stop`

---

## 🛠️ Configuration

Server settings are loaded from [`config/config.yml`](./config/config.yml) and can be overridden at runtime with environment variables:

| Environment Variable | YAML Path | Default | Description |
| :--- | :--- | :--- | :--- |
| `LW_DEFAULT_GAMEMODE` | `defaultGamemode` | `0` | Default gamemode on first join (`0`=Survival, `1`=Creative, `2`=Adventure, `3`=Spectator) |
| `LW_DIFFICULTY` | `world.difficulty` | `normal` | World difficulty (`peaceful`, `easy`, `normal`, `hard`) |
| `LW_ONLINE_MODE` | `java.onlineMode` | `false` | Enable Mojang session authentication & encryption for Java clients |
| `LW_SKIN_MODE` | `java.skinSource` | `auto` | Skin lookup provider (`auto`, `mojang`, `ely`, `off`, `none`) |
| — | `mechanics.mode` | `java` | Combat/gameplay mechanics profile: `java` (attack cooldown) or `bedrock` (Bedrock-oriented combat/damage/regen without cooldown; parity unverified) |

### Resource Packs for Both Editions

Place a Java ZIP, Bedrock `.mcpack`, or unpacked pack in the top level of `packs/`. LivingWorld discovers the source edition from its manifest at startup, serves the native pack, and converts supported PNG texture paths for the other edition. The source archive stays intact. Edition-specific UI, fonts, animations, models, shaders, sounds, scripts, and subpack overlays need edition-native assets.

```yaml
resourcePacks:
  directory: "packs"
  autoDiscover: true
  javaHttpPort: 25567
  entries:
    - path: "packs/optional-cooldown.mcpack"
      editions: bedrock
      subpack: Crosshair
    - path: "packs/java-only.zip"
      editions: java
      required: true
```

Java downloads use TCP `25567` by default (`resourcePacks.javaBaseUrl` overrides the public origin when behind a reverse proxy). Bedrock downloads use its existing game connection. Restart LivingWorld after changing packs.

### Bedrock Java-Style Attack Cooldown

- **Opt-In BossEvent Cooldown HUD (`v2.4.9`)** uses the server's Java combat timer for the HUD and defaults to the Crosshair layout. Axes use slot-bound models with separate first-person and third-person geometry. Generate the pack with `python tools/codegen/gen_bedrock_cooldown_pack.py --boss --download` and verify its transfer and HUD markers with `python tools/difftest/bedrock_cooldown_fixture.py --boss`. The pack is written to `.cache/bedrock-cooldown-boss/livingworld_bedrock_boss_cooldown.mcpack`. The Java client JAR and generated pack stay out of Git.
- **Quarantined Legacy Packs (`v1.0.4` & `v1.0.5`)**: Running `python tools/codegen/gen_bedrock_cooldown_pack.py --download` reproduces the historical `v1.0.5` archive at `.cache/bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack` solely for standalone quarantine tests (`test_area13_sounds_hud.goose`, `bedrock_hud_quarantine.py`). `v1.0.4` displayed controller glyphs and `v1.0.5` shared the native tip channel without proving isolation; its reserved UUID is unconditionally rejected even if renamed or explicitly configured, and the server sends no synthetic tip-channel cooldown messages.

### Plugin Migration

LivingWorld has a native event bus (`src/plugin/`). Existing Paper/Bukkit, Nukkit, PocketMine-MP, Dragonfly, and proxy plugins require their host APIs and loaders. To inventory a source server's plugins without executing them, run:

```bash
python -B tools/cli/plugin_migration.py <plugin-directory>
```

---

## 🧪 Verification Gate & CI

### Local Unified CI (`tools/cli/run_ci.py`)

Run the full pre-merge verification gate in one command (builds into a temporary scratch path by default so worktrees stay clean):

```bash
python -X utf8 tools/cli/run_ci.py
```

`run_ci.py` executes:
1. `goose format --check src tests tools livingworld.goose`
2. `goose check livingworld.goose` & `goose check tests/run_tests.goose`
3. `python tools/cli/check_deps.py` (7-layer DAG & protocol isolation enforcement)
4. `goose run tests/run_tests.goose`
5. `goose build -o <temp>/livingworld livingworld.goose`
6. `python tools/codegen/gen_indexes.py --check`
7. Python `unittest` suites across `tools/{cli,codegen,difftest,oracle}`
8. `old_version_grep` (ensures zero legacy protocol/version strings in `src/` and `livingworld.goose`)

### GitHub Actions Workflow (7/7 GREEN on `main @ 49d7972`)

Every push to `main` and pull request runs 7 hardened jobs in [`.github/workflows/ci.yml`](./.github/workflows/ci.yml) (40-char SHA-pinned actions, least-privilege permissions, SHA-256 verified Goose `v2026.4` downloads):

| # | Job | Runner | What It Verifies |
| ---: | :--- | :--- | :--- |
| 1 | `Workflow hygiene & security check` | Ubuntu | Action SHA pinning, `persist-credentials: false`, timeouts, zero tracked `.bin`/`.pem`/`.key`/`.exe`/`.dll` |
| 2 | `Code quality & architecture guardrails` | Ubuntu | `goose format --check`, `src/` `<= 2000`-line module cap, clean `tools/` layout, `py_compile`, `check_deps.py` + unit tests |
| 3 | `Static typecheck (server, tests & CLI tools)` | Ubuntu | `goose check` on `livingworld.goose`, `tests/run_tests.goose`, `test_fluid_parity.goose`, `test_door_parity.goose`, and all `tools/cli/*.goose` |
| 4 | `Protocol & parity scenarios validation` | Ubuntu | JSON schema validation across `tools/difftest/scenarios/*.json`, `docs/PARITY.md`, `tools/README.md` |
| 5–7 | `Build & Test` (3-OS matrix) | Ubuntu · Windows · macOS | Toolchain check, `gen_bedrock_cooldown_pack.py --download`, `run_tests.goose`, standalone parity tests (`test_area13_sounds_hud`, `test_fluid_parity`, `test_door_parity`), native `goose build`, and `./livingworld --version` smoke test |

---

## 🤝 Contributing & Engineering Standards

All human contributors and AI coding agents must follow [`AGENTS.md`](./AGENTS.md):

1. **Strict Acyclic Layering & Protocol Isolation**: Never introduce upward/cyclic imports across `src/` layers, and never import `src/protocol/*` from domain layers.
2. **Self-Contained Package Layout**: Keep all Goose modules and native C99 shims/data inside `src/` with package-relative paths in `src/lw.build`.
3. **Conventional Commits 1.0.0**: Every commit must follow `<type>(<scope>): <imperative summary>`.
4. **Pre-Commit Verification Gate**: Pass `python -X utf8 tools/cli/run_ci.py` (or the 5 Goose gates: `format --check`, `check livingworld.goose`, `check tests/run_tests.goose`, `run tests/run_tests.goose`, `build`) before committing, and never commit binaries, `.cache/`, or Mojang assets.

---

## 📄 License

Licensed under the [MIT License](./LICENSE).
