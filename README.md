<div align="center">

# ⬢ LivingWorld *(Goose Edition)*

**Zero-Heap, Memory-Safe Native Cross-Play Minecraft Server in [Goose](https://aardappel.github.io/goose/)**

Java Edition `26.1`–`26.3` (Protocols `775`–`777`) · Bedrock Edition `26.32` / `1.26.50`–`26.52` (Protocols `1001` / `2193`) · Native Cross-Play · Zero JVM · Zero GC

[![CI](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml/badge.svg)](https://github.com/Aofsnorth/LivingWorld-New/actions/workflows/ci.yml)
[![Language: Goose](https://img.shields.io/badge/language-Goose%20v2026.4-f59e0b?style=flat-square)](https://aardappel.github.io/goose/)
[![Java Edition](https://img.shields.io/badge/Java%20Edition-26.1%E2%80%9326.3%20(775%E2%80%93777)-22c55e?style=flat-square)](#-protocol-compatibility)
[![Bedrock Edition](https://img.shields.io/badge/Bedrock%20Edition-26.32%20%7C%2026.52%20(1001%2F2193)-38bdf8?style=flat-square)](#-protocol-compatibility)
[![Binary Size](https://img.shields.io/badge/native%20binary-~448%20KB-a855f7?style=flat-square)](#-why-goose)
[![License](https://img.shields.io/badge/license-MIT-64748b?style=flat-square)](./LICENSE)

[Overview](#-overview) · [Protocol Compatibility](#-protocol-compatibility) · [Features](#-feature-matrix) · [Terminal UI](#-interactive-terminal-ui) · [Architecture](#-architecture) · [Quick Start](#-quick-start) · [Configuration](#-configuration) · [Contributing](#-contributing--engineering-standards)

</div>

---

## 📖 Overview

**LivingWorld (Goose Edition)** is a complete, from-scratch rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) in the [Goose](https://aardappel.github.io/goose/) systems programming language. It is **not** a Paper, Spigot, or Nukkit fork, requires **no JVM**, and runs **Minecraft: Java Edition** and **Minecraft: Bedrock Edition** players together in the same server-authoritative world without Geyser, Floodgate, or any external translation proxy.

Every 20 Hz tick — movement validation, block breaking and placement, combat math, hunger/exhaustion, weather transitions, redstone updates, random ticks, and mob AI — is simulated once in an **edition-agnostic core** and synchronized natively to both protocol edges.

### ⚡ Why Goose?

Goose compiles directly to C and native machine code with **no heap allocator (`malloc`/`free`)**, **no garbage collector**, and **no lifetime annotations**. Every chunk section, player inventory, mob record, drop entity, and packet buffer lives inline on compiler-managed data stacks:

| Characteristic | Traditional JVM Server | LivingWorld *(Goose Edition)* |
| :--- | :--- | :--- |
| **Runtime** | JVM + JIT + Garbage Collector | Single native executable (`~448 KB`) |
| **Memory Model** | Heap-allocated objects with GC pauses | Zero-heap, inline data-oriented layouts |
| **Cross-Play** | Requires external Geyser / Floodgate proxy | Native Java TCP + Bedrock UDP/RakNet built in |
| **Cold Startup** | Several seconds | Instantaneous (`< 50 ms`) |
| **Tick Determinism** | Subject to GC stop-the-world spikes | Pause-free 20 Hz (`50 ms`) deterministic loop |

---

## 🌐 Protocol Compatibility

LivingWorld uses a unified `LWVersion` capability matrix (`--version` / `/lwversion`) for exact protocol negotiation across both editions:

| Edition | `LWVersion` | Supported Releases | Protocol | Default Port | Transport |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Minecraft: Java Edition** | `26 (B)` *(Current)* | `26.3` | `777` | `25565` | TCP |
| **Minecraft: Java Edition** | `26 (A)` | `26.1`, `26.2` | `775`, `776` | `25565` | TCP |
| **Minecraft: Bedrock Edition** | `26 (B)` *(Current)* | `1.26.50`, `26.52` | `2193` | `19132` | UDP / RakNet |
| **Minecraft: Bedrock Edition** | `26 (A)` | `26.32` | `1001` | `19132` | UDP / RakNet |

---

## ✨ Feature Matrix

### 🔌 Networking, Protocols & Cross-Play
- **Java Edition (`775`–`777`)**: Full Handshake, Server List Ping (SLP) + Ping/Pong, Login (`login_finished` with 26.3 `sessionId`), Configuration (32 vanilla 26.3 registries + 15 tag sections + `SelectKnownPacks`), and Play (`Login`, `LevelChunkWithLight` with indirect 4–8 bit palettes, per-column 26.3 biome palettes & block light, `SetTime` WorldClock, `SetDefaultSpawnPosition` RespawnData, `PlayerPosition`, `BlockUpdate`, `OpenScreen`, `ContainerSetContent`, `ContainerSetData`, `ContainerSetSlot`, `SystemChat`, `KeepAlive`, `PlayerInfoUpdate`, `SpawnEntity`, `Respawn`).
- **Bedrock Edition (`1001` / `2193`)**: Native UDP RakNet listener (`UnconnectedPing`/`Pong`, `OpenConnectionRequest`/`Reply` 1 & 2, framed datagrams, ACK/NACK, `RequestNetworkSettings`, `Login`, `PlayStatus`, `ResourcePacksInfo`, `StartGame`, multi-section `LevelChunk`, `MovePlayer`, `UpdateAttributes`, weather `LevelEvent`, `InventoryTransaction` break/place/attack, `Text`).
- **Real-Time Cross-Edition Sync**: Bidirectional block state conversion (`Canonical ↔ Java Global State ↔ Bedrock Runtime ID`), live chat & join/leave relay, player position/spawn sync, cross-edition block update & redstone/TNT broadcast, and live mob/drop sync.
- **Online-Mode Crypto & Skin Bridge**: Native C99 AES-128-CFB8 stream cipher, SHA-1 Mojang server hash, and RSA-OAEP/PKCS#1 v1.5 primitives (`native/lw_crypto.c`), plus cross-edition RGBA skin normalization (`64×32` / `64×64` / `128×128` / `256×256` → `64×64` with UV alpha sanitization & SHA-256 caching).

### 🌍 World Simulation & Generation
- **Flat 24-Section Chunks (`16×16×384`, `Y = -64..319`)**: Zero-heap inline block, biome, sky-light, block-light, and heightmap arrays.
- **Deterministic Terrain & Dimensions**: Multi-noise Overworld (8 biomes, caves, aquifers, ore distribution, oak trees, desert cacti, frozen ice) and Superflat, plus Nether & End procedural generators, 8× coordinate scaling, and 4×5 Obsidian Nether portal frame validation (`src/dimension/`).
- **Lighting, Weather, Redstone & World Ticks**: Column skylight pass + BFS blocklight propagation, vanilla Clear/Rain/Thunder state machine, scheduled gravity ticks (sand/gravel), support-block break cascades, random ticks (grass spread, crops, leaves, ice melt), and live redstone lamp propagation + TNT detonation across editions.
- **Persistence & World Conversion**: Atomic `level.json` metadata, CRC-32 verified RLE binary region files (`LWR2`), CRC-32 verified container storage (`LWC1` for chests & furnaces), per-player state persistence, and Anvil `.mca` region reader/converter (`src/worldconvert/`).

### ⚔️ Survival, Combat, Containers, Enchanting & AI
- **Vanilla Combat & Survival**: Armor + toughness damage reduction, Resistance/Regeneration/Poison status effect ticks, `1.5×` critical hits, sprint knockback, 10-tick invulnerability frames, fall damage, food eating & hunger/saturation/exhaustion loop, vanilla 1.20+ XP curves & orb splitting, and Fortune/Silk Touch loot tables.
- **Crafting, Containers & Smelting**: Authoritative `2×2` and `3×3` crafting engine (`src/gameplay/crafting.goose`), interactive Crafting Table / Chest / Furnace screens, 27-slot persistent chests, and 200-tick smelting furnaces with `ContainerSetData` progress sync & lit block state transitions (`src/gameplay/container.goose`).
- **Enchanting Engine**: Edition-agnostic Sharpness, Efficiency, Protection, Feather Falling, Unbreaking, Knockback, Fortune, and Silk Touch formulas + 0–15 bookshelf enchanting table level-cost rolling (`src/gameplay/enchant.goose`).
- **Optimized Mob AI**: 18 vanilla passive and hostile mob species, **Binary Min-Heap A\* Pathfinding** (`O(N log N)`) with terrain malus weights, **Spatial Hash Grid** entity collision pushing (`O(N)`), and natural mob spawning rules.
- **Item Drops & Mining**: Authoritative tool harvest tiers, hardness/crack stage tracking, drop merging, pickup radius, and 6000-tick despawn.

### 🛡️ Security, Administration & Extensibility
- **Weighted DAG RBAC Permissions**: Hierarchical group inheritance with cycle protection, exact/prefix/global wildcard matching, explicit negation overrides, and `config/ops.txt` operator allowlist.
- **Access Control & Anti-Cheat**: Whitelist/ban management (`src/core/access.goose`) and server-authoritative reach, movement speed, air-tick, and packet-rate validation (`src/gameplay/anticheat.goose`).
- **Event-Driven Plugin Bus**: Cancellable hooks for player join/leave, block break/place, chat, and server lifecycle (`src/plugin/plugin.goose`).

---

## 🖥️ Interactive Terminal UI

LivingWorld launches with a built-in full-screen interactive Terminal UI (`src/server/tui.goose`) featuring automatic UTF-8 Windows console initialization (`SetConsoleOutputCP(CP_UTF8)`), live status metrics, scrollable log history, and an inline command prompt:

```text
 ⬢ LivingWorld   v0.1.0-goose   Java 0.0.0.0:25565  Bedrock 0.0.0.0:19132
   Online: 2/20  ·  Uptime: 00:14:32  ·  Ticks: 17440  ·  World: overworld
───────────────────────────────────────────────────────────────────────────────
 [INFO] [server] World initialized (type=overworld, seed=424242, spawnY=68.0)
 [INFO] [java]   Java Edition TCP listening on 0.0.0.0:25565
 [INFO] [bedrock] Bedrock Edition UDP/RakNet listening on 0.0.0.0:19132
 [INFO] [java]   Player Aofsnorth joined (Java 777)
 [INFO] [chat]   <Aofsnorth> hello from 26.3!
───────────────────────────────────────────────────────────────────────────────
 ❯ /time set day█
```

| Key | Action |
| :--- | :--- |
| `Up` / `Down` | Scroll log viewport line-by-line |
| `PgUp` / `PgDn` | Scroll log viewport by page |
| `Enter` | Execute server command (`/help`, `/list`, `/time`, `/stop`, …) |
| `Ctrl+C` | Trigger clean world save & graceful shutdown |

Pass `--no-tui` to run in plain stdout/stderr console mode (ideal for Docker, systemd, or CI).

---

## 🏗️ Architecture

```text
┌─────────────────────────────┐         ┌──────────────────────────────┐
│  Minecraft: Java Edition    │         │  Minecraft: Bedrock Edition  │
│  TCP :25565 (Proto 775-777) │         │  UDP :19132 (RakNet 1001/2193)│
└──────────────┬──────────────┘         └──────────────┬───────────────┘
               │                                       │
               ▼                                       ▼
┌──────────────────────────────────────────────────────────────────────┐
│                   Protocol Layer  (src/protocol/)                    │
│  java.goose · java_packets · java_registries · bedrock · blockconv   │
│  codec (VarInt/ZigZag) · nbt · crossplay · skinbridge · resourcepack │
└──────────────────────────────────┬───────────────────────────────────┘
                                   │ Canonical Events & Block States
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│             Edition-Agnostic Core  (100% Protocol-Free)              │
│  src/gameplay/   blocks · item · combat · experience · loot · drops  │
│                  permission (DAG RBAC) · anticheat · command         │
│  src/world/      chunk · terrain · light · weather · hunger · crack  │
│                  mobspawn · randomticks · redstone · persistence     │
│  src/entity/     player · mob · pathfind (A*) · spatial · combat_sim │
│  src/dimension/  overworld · nether · end   |  src/plugin/  bus      │
└──────────────────────────────────┬───────────────────────────────────┘
                                   │ Safe Audited FFI (src/core/net.goose)
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│                  Minimal Native C99 Shim  (native/)                  │
│  lw_net.c (Winsock/BSD sockets, TUI, CRC-32, SHA-256)                │
│  lw_crypto.c (AES-128-CFB8, SHA-1, RSA) · lw_java_26_3_sync.c        │
└──────────────────────────────────────────────────────────────────────┘
```

### Repository Layout

```text
LivingWorld-New/
├── livingworld.goose           # Root CLI executable entrypoint
├── livingworld.build           # Goose build sidecar
├── AGENTS.md                   # Engineering standards, memory discipline & agent rules
├── config/
│   ├── config.yml              # Server YAML configuration
│   └── ops.txt                 # Operator allowlist
├── native/
│   ├── lw_net.c                # Cross-platform TCP/UDP, signals, TUI, CRC-32, SHA-256
│   ├── lw_crypto.c             # Online-mode AES-128-CFB8, SHA-1, RSA primitives
│   └── lw_java_26_3_sync.c     # Embedded vanilla 26.3 registry & tag blobs (32 + 15)
├── src/
│   ├── lw.goose / lw.build     # Package root aggregator & native C link manifest
│   ├── core/                   # version, config, logging, net, auth, access
│   ├── gameplay/               # blocks, item, crafting, container, enchant, combat, experience, permission, loot, drops, anticheat, command
│   ├── world/                  # chunk, terrain, light, weather, hunger, persistence, mobspawn, randomticks, redstone, crack, world
│   ├── entity/                 # player, player_persistence, mob, pathfind, spatial, combat_sim
│   ├── dimension/              # Overworld, Nether & End dimension definitions
│   ├── worldconvert/           # Anvil .mca chunk converter
│   ├── protocol/               # codec, nbt, blockconv, java, java_packets, java_registries, bedrock, bedrock_packets, crossplay, skinbridge, resourcepack
│   ├── plugin/                 # Event-driven cancellable plugin bus
│   └── server/                 # Composition root (server.goose) & interactive TUI (tui.goose)
├── tools/
│   ├── versioncheck.goose      # Prints & validates the LWVersion compatibility matrix
│   └── worldstat.goose         # Inspects LWR2 world directories & chunk statistics
└── tests/
    ├── run_tests.goose         # Master test runner (executes all 6 suites)
    ├── test_core.goose         # Version, config, CRC-32, SHA-256, crypto, loopback sockets
    ├── test_gameplay.goose     # Blocks, items, combat, XP, RBAC, loot, drops, anticheat
    ├── test_world.goose        # Chunks, terrain, BFS light, weather, hunger, LWR2, gravity
    ├── test_entity.goose       # Player lifecycle, A* pathfinding, spatial hash grid, mob AI
    ├── test_crossplay.goose    # VarInt/NBT, blockconv, skinbridge, Java TCP, Bedrock UDP
    └── test_server.goose       # End-to-end server boot, tick loop, commands & shutdown
```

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
- **Java Edition (`26.1`–`26.3`)**: Multiplayer → Direct Connection → `localhost:25565`
- **Bedrock Edition (`26.32` / `1.26.50`–`26.52`)**: Servers → Add Server → `127.0.0.1` · Port `19132`

### 5. Utility CLI Tools

```bash
# Inspect supported protocol matrix
goose run tools/versioncheck.goose

# Inspect saved LWR2 world statistics
goose run tools/worldstat.goose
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

### Built-In Server Commands

`/help` · `/list` · `/lwversion` · `/time <set|add>` · `/weather <clear|rain|thunder>` · `/gamemode <mode> [player]` · `/give <player> <item> [count]` · `/effect <player> <effect|clear> [seconds] [amplifier]` · `/xp <add|set>` · `/op <player>` · `/deop <player>` · `/perm` · `/tp` · `/say <msg>` · `/stop`

---

## 🛠️ Configuration

Server settings are loaded from [`config/config.yml`](./config/config.yml) and can be overridden at runtime with environment variables:

| Environment Variable | YAML Path | Default | Description |
| :--- | :--- | :--- | :--- |
| `LW_DEFAULT_GAMEMODE` | `defaultGamemode` | `0` | Default gamemode on first join (`0`=Survival, `1`=Creative, `2`=Adventure, `3`=Spectator) |
| `LW_DIFFICULTY` | `world.difficulty` | `normal` | World difficulty (`peaceful`, `easy`, `normal`, `hard`) |
| `LW_ONLINE_MODE` | `java.onlineMode` | `false` | Enable Mojang session authentication & encryption for Java clients |
| `LW_SKIN_MODE` | `java.skinSource` | `auto` | Skin lookup provider (`auto`, `mojang`, `ely`, `off`) |

---

## 🧪 Verification Gate & CI

Every pull request and push to `main` is verified on both **Ubuntu** and **Windows** via [GitHub Actions](./.github/workflows/ci.yml) using the four-step pre-commit gate:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld livingworld.goose
```

---

## 🤝 Contributing & Engineering Standards

All contributors and AI coding agents must follow [`AGENTS.md`](./AGENTS.md):

1. **Hard Core Isolation**: `src/gameplay/`, `src/world/`, `src/entity/`, and `src/plugin/` must never import `src/protocol/java.goose` or `src/protocol/bedrock.goose`.
2. **Conventional Commits 1.0.0**: Every commit must follow `<type>(<scope>): <imperative summary>` (`feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`).
3. **Zero-Warning & Zero-Drift Gate**: Always pass `goose format --check`, `goose check`, `goose run tests/run_tests.goose`, and `goose build` before committing.

---

## 📄 License

Licensed under the [MIT License](./LICENSE).
