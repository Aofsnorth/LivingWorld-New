# LivingWorld (Goose Edition)

<p align="center">
  <strong>Zero-Heap, Memory-Safe Native Cross-Play Minecraft Server in Goose</strong><br>
  Java Edition 26.1–26.3 (Protocols 775–777) · Bedrock Edition 26.32 / 1.26.50–26.52 (Protocols 1001 / 2193) · Native Cross-Play · Zero JVM · Zero GC
</p>

---

## Overview

**LivingWorld-New** is a complete rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) in the [Goose](https://aardappel.github.io/goose/) systems programming language.

Unlike JVM-based servers or garbage-collected runtimes, Goose compiles to plain C and native machine code with **no heap allocator (`malloc`), no garbage collector, and no lifetime annotations**. Every chunk section, player record, mob entity, drop item, and packet buffer lives inline on compiler-managed data stacks for predictable, pause-free 20 Hz simulation.

Both **Minecraft: Java Edition** and **Minecraft: Bedrock Edition** clients connect natively to the same server-authoritative core without Geyser, Floodgate, or any external translation proxy.

---

## Protocol Compatibility

| Edition | Supported Versions | Protocol Version | Default Port | Transport |
| :--- | :--- | :--- | :--- | :--- |
| **Minecraft: Java Edition** | `26.1`, `26.2`, `26.3` | `775`, `776`, `777` | `25565` | TCP |
| **Minecraft: Bedrock Edition** | `26.32`, `1.26.50`, `26.52` | `1001`, `2193` | `19132` | UDP / RakNet |

---

## Key Engineering Highlights

- **Zero-Heap, Zero-GC Native Binary**: Written in Goose (`v2026.4+`) with a minimal C99 socket/zlib FFI shim (`native/lw_net.c`).
- **Edition-Agnostic Core**: `src/gameplay/`, `src/world/`, `src/entity/`, and `src/plugin/` are strictly isolated from Java and Bedrock wire protocols.
- **20 Hz Deterministic Simulation**:
  - Flat 24-section chunks (`16×16×384`), deterministic Overworld & Superflat terrain generation, BFS sky/block lighting, vanilla weather state machine, hunger/exhaustion/saturation loop, and atomic `level.json` + LWR2 binary region persistence.
  - Binary min-heap A\* pathfinding (`O(N log N)`), spatial hash grid entity collisions (`O(N)`), passive/hostile mob AI, and item drop merging/despawning.
- **Complete Survival, Combat, XP & RBAC**:
  - Vanilla armor + toughness reduction, Resistance effect, `1.5×` critical hits, sprint-knockback, 10-tick invulnerability frames, fall damage, vanilla 1.20+ XP curves & orb splitting, loot tables (Fortune/Silk Touch), anti-cheat checks, and weighted DAG RBAC permissions.
- **Cross-Edition Skin Bridge**: Normalizes `64×32`, `64×64`, `128×128`, and `256×256` RGBA skins to `64×64` with alpha sanitization and SHA-256 caching.
- **Event-Driven Plugin Bus**: Cancellable hooks for player join/leave, block break/place, chat, and server shutdown.

---

## Quick Start

### Prerequisites

- **[Goose](https://aardappel.github.io/goose/)** `v2026.4` or newer (`goose --version`)
- A C compiler (`cl.exe` via MSVC Build Tools on Windows, `gcc` or `clang` on Linux/macOS) for `goose build`

### Run the Test Suite

```bash
goose run tests/run_tests.goose
```

### Typecheck, Format-Check & Build Native Executable

```bash
goose format --check src tests livingworld.goose
goose check livingworld.goose
goose build -o livingworld livingworld.goose
```

On Windows:

```powershell
goose build -o livingworld.exe livingworld.goose
.\livingworld.exe --version
.\livingworld.exe --config config/config.yml
```

### CLI Flags

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--version` | `false` | Print the tab-separated LWVersion matrix and exit |
| `--config <path>` | `config/config.yml` | Path to server YAML configuration |
| `--no-tui` | `false` | Run plain console mode |
| `--debug-chunks` | `false` | Enable chunk streaming diagnostics |
| `--ticks <n>` | `0` (infinite) | Run `n` deterministic ticks and shut down cleanly |

---

## Contributing

All contributors and AI agents must follow [`AGENTS.md`](./AGENTS.md):
- Strict [Conventional Commits 1.0.0](https://www.conventionalcommits.org/)
- Atomic commits with zero formatting drift (`goose format --check`), zero type errors (`goose check`), 100% passing tests (`goose run tests/run_tests.goose`), and clean native builds (`goose build`).
