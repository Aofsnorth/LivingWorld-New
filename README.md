<div align="center">

# ⬢ LivingWorld *(Goose Edition)*

**Experimental Zero-Heap, Memory-Safe Native Cross-Play Minecraft Server in [Goose](https://aardappel.github.io/goose/)**

Java Edition `26.3` (Protocol `777`) · Bedrock Edition `26.66` (Protocol `2225`) · Native Cross-Play · Zero JVM · Zero GC

[![CI](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml/badge.svg)](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml)
[![Status: Early WIP](https://img.shields.io/badge/status-early%20WIP%20(experimental)-ef4444?style=flat-square)](#-project-status--known-issues)
[![Developed By: AI](https://img.shields.io/badge/developed%20by-AI%20Assisted%20%2F%20AI%20Built-8b5cf6?style=flat-square)](#-ai-development-disclosure)
[![Language: Goose](https://img.shields.io/badge/language-Goose%20v2026.4-f59e0b?style=flat-square)](https://aardappel.github.io/goose/)
[![Java Edition](https://img.shields.io/badge/Java%20Edition-26.3%20(777)-22c55e?style=flat-square)](#-protocol-compatibility)
[![Bedrock Edition](https://img.shields.io/badge/Bedrock%20Edition-26.66%20(2225)-38bdf8?style=flat-square)](#-protocol-compatibility)
[![License](https://img.shields.io/badge/license-MIT-64748b?style=flat-square)](./LICENSE)

[AI Disclosure](#-ai-development-disclosure) · [Status & Known Issues](#-project-status--known-issues) · [RAM & Footprint](#-memory--footprint-ram-usage) · [Overview](#-overview) · [Architecture](#-architecture) · [Quick Start](#-quick-start) · [Configuration](#-configuration) · [Contributing](#-contributing--engineering-standards)

</div>

---

> ### 🤖 AI Development Disclosure
>
> **This project is developed and written by AI** (under human direction, architecture review, and live client testing by [@Aofsnorth](https://github.com/Aofsnorth)).
>
> Nearly all Goose source code, C99 FFI shims, protocol encoders/decoders, test suites, and documentation in this repository are authored by AI coding agents as an experiment in rewriting a full cross-play Minecraft server from Go into the [Goose](https://aardappel.github.io/goose/) systems programming language. Expect rough edges, evolving APIs, and active bug fixing — do **not** deploy this in production.

---

## 🚧 Project Status & Known Issues

Strict vanilla parity remains a work in progress. See [oracle evidence and phase checklist](docs/PROGRESS.md), [open blockers](docs/BLOCKERS.md), and [benchmark results](bench/RESULTS.md). Registry references, passing unit tests and historical parity percentages are not proof of full per-tick equivalence.

**LivingWorld (Goose Edition) is currently in active Work-in-Progress (WIP)** — core Java + Bedrock cross-play, gameplay simulation, security, and Go→Goose 1:1 parity subsystems are wired and tested, while full survival parity and edge-case polish are ongoing.

| Subsystem | Current Status | Notes |
| :--- | :--- | :--- |
| **Core Architecture & Build** | 🟢 Working | Strictly acyclic 7-layer architecture, 7/7 passing test suites, ~2.5 MB native C99 FFI binary |
| **Java Edition (`26.3`)** | 🟢 Playable | Join, rate-limited terrain streaming (Overworld + Nether/End generators), movement, Java 1.9+ tool attack cooldown & combat, temple chests & loot, container quick-move, pressure plates, doors/trapdoors/fence gates/bells, big dripleaf & functional blocks, boats & minecarts, footstep sounds, smooth weather, respawn, drops, vitals/effects, Locator Bar (`Waypoint`), chat, commands, clean disconnect, and block/crack sync |
| **Bedrock Edition (`26.66`)** | 🟡 Playable / Active WIP | RakNet v11 + NetherNet LAN, SubChunk streaming, `AvailableCommands` (`0x4C`) autocomplete, Java-style shared combat (Bedrock visual HUD quarantined), boats & minecarts, pressure plates, doors/trapdoors/fence gates/bells, big dripleaf & functional blocks, footstep sounds, smooth weather, 20 TPS drop & falling-block physics, respawn, TNT/explosions, `LevelSoundEvent`, and clean disconnect; edge-case visual/chunk tuning ongoing |
| **Cross-Play Sync** | 🟢 Playable | `35,723`-state block mapping, batched block/crack/destroy/chat/sound/effect/explosion sync, Java attack cooldown with Bedrock HUD disabled pending independent rendering, mob & vehicle sync, PvP & player push, Ely.by + Mojang + SkinBridge HD downscaler |
| **Security, Perf & Plugins** | 🟢 Working | Work-only MSPT tracking, budgeted 20 Hz tick loop & chunk/lighting pacing, runtime Anti-Cheat, `/whitelist` & persistent `/op`, cancellable Plugin Event Bus |
| **Lighting Engine & Resource Packs** | 🟡 Active WIP | Unified Resource Pack System (`src/protocol/resourcepack.goose`) serves Java (HTTP URL + SHA-1 push) and Bedrock (built-in pure-Goose STORED ZIP / `.zip`/`.mcpack` + Protocol `2225` Cereal handshake for external packs; historical HUD UUID quarantined); cross-chunk skylight/blocklight edge cases are still being refined |

### Known Active Gaps
- **Damage feedback**: Focused Java nonlethal cactus, magma and lava packet contracts pass against vanilla 26.3; strict packet/state comparison, motion, fire metadata, sound RNG, death and other sources remain open.
- **Bedrock oracle**: Official BDS 1.26.66.1 reports NetherNet-only transport. Six saved connected NetherNet attempts negotiate NetworkSettings but fail Login; current LivingWorld RakNet tests are not proof of BDS gameplay parity. Independent protocol-2225 client source corroborates the framing but not authentication acceptance; see `docs/BEDROCK_LOGIN_EVIDENCE.md`.
- **World Lighting**: Cross-chunk skylight/blocklight edge cases still need further tuning.
- **Resource Pack Conversion**: Unified Java + Bedrock pack serving is live; broader Java↔Bedrock asset conversion edge cases in `tools/packconvert.goose` remain WIP.
- **Survival Parity**: Advanced vanilla interactions, some container/UI edge cases, and dimension portal transitions are still undergoing live client testing.

---

## 📊 Memory & Footprint (RAM Usage)

Measured on Windows x64 (`livingworld.exe` built with `goose build -o livingworld.exe livingworld.goose`, `--no-tui`):

| Metric | Measured / Estimated Value | Notes |
| :--- | :--- | :--- |
| **Native Binary Size** | **2.53 MB** | Single standalone executable (`livingworld.exe`), zero JVM, zero runtime dependencies |
| **Idle / Ticking Working Set (RSS)** | **~5.6 MB** *(Peak: 5.60 MB)* | Measured across 80 ticks at 20 Hz with 0 online players |
| **Private Commit (Virtual)** | **~19.1 MB** | Reserved Goose inline data-stack & OS pages (untouched physical RAM stays ~5.6 MB) |
| **Per Loaded Chunk** | **~300 KB / chunk** | 24 inline sections (`16×16×384`, `u16` states + skylight/blocklight/biomes) |
| **1 Player (`viewDistance: 6`)** | **~55–65 MB** | ~169 loaded chunks (`13×13`) + base runtime |
| **1 Player (`viewDistance: 8`)** | **~90–105 MB** | ~289 loaded chunks (`17×17`) + base runtime |
| **1 Player (`viewDistance: 10`)** | **~135–155 MB** | ~441 loaded chunks (`21×21`) + base runtime |

**Built-in Memory & Tick-Loop Optimization**:
- **Lazy Worldgen**: Chunks and the SteelMC terrain bridge are not loaded at boot, keeping idle RAM at **~5.6 MB** and cold startup under **50 ms**.
- **Idle SteelMC Unload**: `terrain::release_steel_if_idle` unloads the SteelMC generator after 3 seconds of idle time.
- **Automatic Chunk Eviction**: `world::evict_far_chunks` runs every 200 ticks (10 seconds) to evict out-of-range chunks when players move or disconnect.
- **Budgeted 20 Hz Tick Loop**: Work-only MSPT measurement (excluding inter-tick sleep), rate-limited Java chunk generation (`8 ms` / max 2 newly generated chunks per batch with TCP backpressure), budgeted 3×3 lighting (`2` chunks / `64` edits per tick), batched block-change broadcasts, and zero-work fast-paths for empty subsystems or editions with 0 active viewers.

---

## 📖 Overview

**LivingWorld (Goose Edition)** is a from-scratch rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) (originally written in Go) into the [Goose](https://aardappel.github.io/goose/) systems programming language. It is **not** a Paper, Spigot, or Nukkit fork, requires **no JVM**, and aims to run **Minecraft: Java Edition** and **Minecraft: Bedrock Edition** players together in one server-authoritative world without Geyser, Floodgate, or an external translation proxy.

Every 20 Hz tick — movement validation, block updates, combat math, hunger/exhaustion, weather transitions, redstone updates, random ticks, and mob AI — is simulated once in an **edition-agnostic domain core** and projected outward to both protocol adapters.

### ⚡ Why Goose?

[Goose](https://aardappel.github.io/goose/) is a memory-safe systems language with **no heap allocator (`malloc`/`free`)**, **no garbage collector**, and **no lifetime annotations**. It compiles to C and native machine code, placing dynamic values inline on compiler-managed data stacks:

| Characteristic | Traditional JVM Server | LivingWorld *(Goose Edition)* |
| :--- | :--- | :--- |
| **Runtime** | JVM + JIT + Garbage Collector | Single native executable |
| **Memory Model** | Heap-allocated objects with GC pauses | Zero-heap, inline data-oriented layouts |
| **Cross-Play** | Requires external Geyser / Floodgate proxy | Native Java TCP + Bedrock UDP/RakNet built in |
| **Cold Startup** | Several seconds | Near-instantaneous (`< 50 ms`) |
| **Tick Determinism** | Subject to GC stop-the-world spikes | Pause-free 20 Hz (`50 ms`) loop |

---

## 🌐 Protocol Compatibility

LivingWorld uses a unified `LWVersion` capability matrix (`--version` / `/lwversion`) for protocol negotiation across both editions:

| Edition | `LWVersion` | Target Releases | Protocol | Default Port | Transport |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Minecraft: Java Edition** | `26.3/26.66` *(Current)* | `26.3` | `777` | `25565` | TCP |
| **Minecraft: Bedrock Edition** | `26.3/26.66` *(Current)* | `26.66` | `2225` | `19132` | LivingWorld RakNet / NetherNet; official BDS NetherNet only |

---

## 🏗️ Architecture

The codebase is organized around four foundational software engineering principles and the official [Goose package specification](https://github.com/aardappel/goose/blob/master/docs/packages.md):

1. **Information Hiding (Parnas, 1972)** — Each module encapsulates a single design decision likely to change (wire formats, chunk storage, C99 FFI shims, baked protocol LUTs, mob AI).
2. **Acyclic Dependencies Principle (Martin, Clean Architecture)** — Top-level packages under `src/` form a **strictly acyclic directed graph (DAG)** with zero upward or circular package dependencies.
3. **Hexagonal Architecture / Ports & Adapters (Cockburn, 2005)** — All core domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) are 100% protocol-agnostic; `protocol/java` and `protocol/bedrock` act strictly as replaceable outer adapters.
4. **Self-Contained Goose Package Layout** — `src/` is a self-contained Goose package (`src/lw.goose`, `src/lw.build`, `src/native/`) with zero parent-directory (`../`) escapes, separating hand-written C99 runtime shims (`src/native/`) from baked/generated protocol data tables (`src/native/data/`).

### Acyclic Layer Dependency Graph

```text
Layer 6  server/    ──▶ [protocol, command, entity, world, gameplay, plugin, core]
                             │
Layer 5  protocol/  ──▶ [command, entity, world, gameplay, core]   (Java TCP + Bedrock UDP Adapters)
                             │
Layer 4  command/   ──▶ [entity, world, gameplay, core]            (Command Parser & RBAC Dispatcher)
                             │
Layer 3  entity/    ──▶ [world, gameplay, core]                    (Players, Mobs, Drops, A* Pathfind, Spatial)
                             │
Layer 2  world/     ──▶ [gameplay, core]                           (Chunks, Terrain, Light, Persistence, Dimensions)
                             │
Layer 1  gameplay/  ──▶ [core]                                     (Blocks, Items, Crafting, Containers, Combat, RBAC)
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
├── config/
│   ├── config.yml                 # Server YAML configuration (with LW_* env overrides)
│   ├── ops.txt                    # Operator allowlist (persisted via /op & /deop)
│   └── whitelist.txt              # Player whitelist (managed via /whitelist)
├── src/                           # Self-contained Goose package (`lw`)
│   ├── lw.goose                   # Package root entry & version metadata
│   ├── lw.build                   # Package native C99 build manifest
│   ├── native/                    # Hand-written C99 FFI shims
│   │   ├── lw_net.c               # Cross-platform TCP/UDP, signals, TUI, CRC-32, SHA-256
│   │   ├── lw_crypto.c            # Online-mode AES-128-CFB8, SHA-1, RSA, P-384 primitives
│   │   ├── lw_steel_bridge.c      # SteelMC dynamic worldgen loader & SWG1 decoder
│   │   └── data/                  # Baked/generated static protocol & registry LUTs
│   │       ├── lw_block_table_26_3.c    # 35,723 canonical Java 26.3 block states & items
│   │       ├── lw_bedrock_26_66_data.c  # Bedrock 2225 runtime IDs, CustomBlocks & ItemRegistry
│   │       └── lw_java_26_3_sync.c      # Pre-encoded 26.3 Configuration registry & tag blobs
│   ├── core/                      # Layer 0: version, logging, access, net FFI, auth/, config/
│   ├── plugin/                    # Layer 0: event-driven cancellable plugin bus
│   ├── gameplay/                  # Layer 1: blocks, item, crafting/, container/, enchant, combat,
│   │                              #          experience, loot, permission/, anticheat/
│   ├── world/                     # Layer 2: chunk, terrain (Overworld/Nether/End), light, smooth weather,
│   │                              #          hunger, persistence, dimension, convert (Anvil .mca), randomticks,
│   │                              #          redstone (incl. pressure plates), interact/ (dripleaf, functional), crack, world
│   ├── entity/                    # Layer 3: player/ (incl. persistence), boat, vehicle/minecart, mob/, mobspawn,
│   │                              #          drops/, pathfind/ (A*), spatial (hash grid), sound/ (footsteps/blocks/mobs), combat_sim/
│   ├── command/                   # Layer 4: parser, cmd_admin, cmd_world, cmd_player, dispatch
│   ├── protocol/                  # Layer 5: codec, nbt, blockconv, crossplay, skinbridge, resourcepack,
│   │                              #          java/ (incl. play_actions_quickmove), java_packets/, java_registries,
│   │                              #          bedrock/, bedrock_packets/
│   └── server/                    # Layer 6: composition root (server.goose) & interactive TUI (tui.goose)
├── packs/                         # Optional external packs (empty by default here)
│   └── (user-supplied packs only; cooldown experiment quarantined)
├── tools/                         # Standalone CLI utilities
│   ├── versioncheck.goose         # Prints & validates the LWVersion compatibility matrix
│   ├── worldstat.goose            # Inspects level.json world metadata
│   ├── worldview.goose            # Inspects Bedrock subchunk & runtime ID mapping across vanilla blocks
│   ├── worldconvert.goose         # Converts between Anvil .mca and LWR2 region formats
│   ├── packconvert.goose          # Converts Java <-> Bedrock resource packs
│   └── regdump.goose              # Dumps canonical block/item/protocol registry mappings
└── tests/                         # Unified test suite (7 suites)
    ├── run_tests.goose            # Master test runner (executes all 7 suites)
    ├── test_core.goose            # Version, config, CRC-32, SHA-256, crypto, loopback sockets
    ├── test_gameplay.goose        # Blocks, items, crafting, containers, enchanting, combat, XP, RBAC, loot, anticheat
    ├── test_registries.goose      # Canonical 26.3 / Bedrock 2225 LUTs & SteelMC native bridge
    ├── test_world.goose           # Chunks, terrain, dimensions, BFS light, weather, hunger, redstone, LWR2 & Anvil
    ├── test_entity.goose          # Player lifecycle & persistence, drops, A* pathfinding, spatial grid, mob AI
    ├── test_crossplay.goose       # VarInt/NBT, blockconv, skinbridge, Java TCP, Bedrock UDP, cross-edition relay
    └── test_server.goose          # End-to-end server boot, tick loop, commands, projectiles & explosions
```

---

## ✨ Implemented Modules

- **Configurable Mechanics Mode (`mechanics.mode: java | bedrock`)**: Defaults to `java` — enabling Java attack cooldown across both editions without sending any Bedrock overlay packets. Setting `mechanics.mode: bedrock` switches to Bedrock-oriented combat, damage, and regeneration rules without attack cooldown; strict oracle parity remains unverified.
- **World Format (`LWR2 v6` Paletted) & Worldgen (`src/world/`)**: Flat 24-section inline chunks (`16×16×384`, `Y = -64..319`), CRC-32 verified **`LWR2 v6` paletted** region persistence + Anvil `.mca` conversion, SteelMC native Rust bridge (`worldgen=steelmc-native`; historical sample agreement is not strict 26.3 parity), plus procedural **Nether** and **End** generators, budgeted 3×3 cross-chunk BFS skylight/blocklight, smooth weather transitions, redstone/pressure plates/pistons/TNT, interactive blocks (`src/world/interact/dripleaf.goose`, `src/world/interact/functional.goose`), and gravity/fluid flow. The required multi-dimension oracle campaign remains open.
- **Unified Resource Pack System (`src/protocol/resourcepack.goose`, `packs/`)**:
  - **Java Edition (`26.3`, Protocol `777`)**: Pushes validated HTTP/HTTPS resource pack URLs with 40-char hex SHA-1 digest, `mandatory` enforcement, and optional prompt text during Configuration via `CB_CFG_RESOURCE_PACK_PUSH` (`0x09`).
  - **Bedrock Edition (`26.66`, Protocol `2225`)**: Loads unpacked folder packs (auto-packaged on the fly with a built-in pure-Goose **STORED ZIP** packager) or pre-packaged `.zip` / `.mcpack` archives and streams them in 128 KiB chunks with SHA-256 verification over the Protocol `2225` Cereal handshake (`ResourcePacksInfo` → `ResourcePackDataInfo` → `ResourcePackChunkData` → `ResourcePackStack`).
- **Networking & Cross-Play (`src/protocol/`)**: Java Edition `26.3` TCP (`777`) Handshake/SLP/Login/Configuration/Play, container quick-move (`src/protocol/java/play_actions_quickmove.goose`) & Locator Bar (`CB_PLAY_WAYPOINT`), Bedrock Edition `26.66` UDP/RakNet v11 + NetherNet (`2225`) with SubChunk streaming, `AvailableCommands` (`0x4C`) autocomplete, `LevelSoundEvent` (`0x7B`) / `PlaySound` (`0x56`), canonical `35,723`-state block conversion, batched cross-edition block/crack/destroy/effect/sound/explosion sync, clean player respawn & disconnect cleanup, online-mode C99 crypto, Ely.by + Mojang offline skins (`skinSource`), and SkinBridge HD RGBA downscaler (128×128/256×256 → 64×64).
- **Entities & AI (`src/entity/`)**: Edition-agnostic player state, respawn & atomic JSON persistence, boats (`src/entity/boat.goose`) & minecarts (`src/entity/vehicle/minecart.goose`), 20 Hz cross-edition player-vs-player push, status effect wire sync, smooth Bedrock/Java item drops with 360° SplitMix64 random scatter & instant pickup cleanup (no ghost drops), XP orbs, 18 passive/hostile mob species with AI & footstep/block/mob sound queues (`src/entity/sound/`), binary min-heap 3D A\* pathfinding (`O(N log N)`), spatial hash grid collision pushing (`O(N)`), and projectile/TNT explosion simulation.
- **Gameplay, Commands & Security (`src/gameplay/`, `src/command/`, `src/plugin/`)**: Crafting (`2×2`/`3×3`), persistent chests with deterministic temple/structure chest loot tables & smelting furnaces, enchanting, combat/XP/loot tables, weighted DAG RBAC permissions, persistent `/op`, `/deop` & `/whitelist` enforcement, `/tick` rate/freeze/step/sprint controls, runtime Anti-Cheat engine (move speed setback, combat reach/KillAura/autoclicker, block reach), built-in Java/Bedrock/console commands, and a cancellable Plugin Event Bus (`ServerStart`/`ServerStop`/`PlayerJoin`/`PlayerLeave`/`Chat`/`PlayerCommand`/`BlockBreak`/`BlockPlace`/`PlayerAttack` + `HostAction`).
- **Interactive Terminal UI (`src/server/tui.goose`)**: Built-in full-screen TUI with scrollable log viewport and inline command prompt (`Up`/`Down`, `PgUp`/`PgDn`, `Enter`, `Ctrl+C`). Pass `--no-tui` for plain stdout/stderr logging.

---

## 🚀 Quick Start

### Prerequisites
- **[Goose](https://aardappel.github.io/goose/)** `v2026.4` or newer (`goose version`)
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

### 2. Run the Test Suite

```bash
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
- **Bedrock Edition (`26.66`)**: Servers → Add Server → `127.0.0.1` · Port `19132`

### 5. Utility CLI Tools

```bash
goose run tools/versioncheck.goose    # Print supported LWVersion protocol matrix
goose run tools/worldstat.goose       # Inspect saved level.json world metadata
goose run tools/worldview.goose       # Inspect Bedrock subchunk & runtime ID mapping
goose run tools/worldconvert.goose    # Convert between Anvil .mca and LWR2 regions
goose run tools/packconvert.goose     # Convert Java <-> Bedrock resource packs
goose run tools/regdump.goose         # Dump canonical block/item registry mappings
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
| `--bench-metrics` | `false` | Emit per-tick work duration, online count and monotonic timestamp; keep normal sub-tick network polling in bounded runs |

### Built-In Server Commands

`/help` · `/list` · `/lwversion` · `/time <set|add>` · `/weather <clear|rain|thunder>` · `/gamemode <mode> [player]` · `/give <player> <item> [count]` · `/effect <player> <effect|clear> [seconds] [amplifier]` · `/xp <add|set>` · `/setblock <x> <y> <z> <block>` · `/fill <x1> <y1> <z1> <x2> <y2> <z2> <block>` · `/summon <mob> [x] [y] [z]` · `/op <player>` · `/deop <player>` · `/whitelist <on|off|add|remove|list>` · `/kick <player> [reason]` · `/perm` · `/tp` · `/say <msg>` · `/me <action>` · `/stop`

---

## 🛠️ Configuration

Server settings are loaded from [`config/config.yml`](./config/config.yml) and can be overridden at runtime with environment variables:

| Environment Variable | YAML Path | Default | Description |
| :--- | :--- | :--- | :--- |
| `LW_DEFAULT_GAMEMODE` | `defaultGamemode` | `0` | Default gamemode on first join (`0`=Survival, `1`=Creative, `2`=Adventure, `3`=Spectator) |
| `LW_DIFFICULTY` | `world.difficulty` | `normal` | World difficulty (`peaceful`, `easy`, `normal`, `hard`) |
| `LW_ONLINE_MODE` | `java.onlineMode` | `false` | Enable Mojang session authentication & encryption for Java clients |
| `LW_SKIN_MODE` | `java.skinSource` | `auto` | Skin lookup provider (`auto`, `mojang`, `ely`, `off`) |
| — | `mechanics.mode` | `java` | Combat/gameplay mechanics profile: `java` (attack cooldown; Bedrock overlay disabled) or `bedrock` (Bedrock-oriented combat/damage/regen without cooldown; parity unverified) |

---

### Resource packs for both editions

Place a Java ZIP, Bedrock .mcpack, or unpacked pack in the top level of packs/. LivingWorld discovers the source edition from its manifest at startup, serves the native pack, and converts supported PNG texture paths for the other edition. The source archive stays intact. Edition-specific UI, fonts, animations, models, shaders, sounds, scripts and subpack overlays need edition-native assets. Conversion logs report files without an automatic mapping.

Use `resourcePacks.entries` to include a pack at another path or override automatic discovery for that path. The editions values are both, java, bedrock and disabled. For Bedrock, subpack is the exact manifest `folder_name`. Relative paths start at the server's working directory.

~~~yaml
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
~~~

Java downloads use TCP 25567 by default. If clients connect through a public hostname or reverse proxy, set `resourcePacks.javaBaseUrl` to the HTTP or HTTPS origin they can reach and route `/resourcepacks/` to the download listener. Bedrock downloads use its existing game connection. Restart LivingWorld after changing packs.

### Bedrock-only Java attack indicator

Run `python tools/codegen/gen_bedrock_cooldown_pack.py --download` from the repository root. This generates the candidate at `.cache/bedrock-cooldown-v2/livingworld_bedrock_cooldown.mcpack` from the SHA-1-verified official Java 26.3 client, with the original 16×4 background/progress sprites and 16×16 ready sprite. The client JAR and generated archive stay out of Git. The generator does not install the candidate by default. Generate this archive before running the standalone HUD tests.

Versions 1.0.4 and 1.0.5 are quarantined. The first displayed controller glyphs; the second shared the native tip channel and cannot prove isolation. The reserved UUID is rejected even if renamed or explicitly configured, and the server sends no synthetic cooldown HUD messages. The generator reproduces historical evidence only; no install option exists. Keep active packs empty unless adding an unrelated validated pack. No independent gameplay HUD channel or retail 26.66 pixel parity has been established.

### Plugin migration

LivingWorld has a native event bus. Existing Paper/Bukkit, Nukkit, PocketMine-MP, Dragonfly and proxy plugins require their host APIs and loaders. To inventory a source server's plugins, run `python -B tools/cli/plugin_migration.py <plugin-directory>`. The report identifies the runtime required by each package without executing it.

## 🧪 Verification Gate & CI

Every pull request and push to `main` is verified on both **Ubuntu** and **Windows** via [GitHub Actions](./.github/workflows/ci.yml):

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld livingworld.goose
```

---

## 🤝 Contributing & Engineering Standards

All human contributors and AI coding agents must follow [`AGENTS.md`](./AGENTS.md):

1. **Strict Acyclic Layering & Protocol Isolation**: Never introduce upward/cyclic imports across `src/` layers, and never import `src/protocol/*` from domain layers.
2. **Self-Contained Package Layout**: Keep all Goose modules and native C99 shims/data inside `src/` with package-relative paths in `src/lw.build`.
3. **Conventional Commits 1.0.0**: Every commit must follow `<type>(<scope>): <imperative summary>`.
4. **Pre-Commit Verification Gate**: Always pass `goose format --check`, `goose check`, `goose run tests/run_tests.goose`, and `goose build` before committing.

---

## 📄 License

Licensed under the [MIT License](./LICENSE).
