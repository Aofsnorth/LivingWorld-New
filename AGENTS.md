# LivingWorld (Goose Edition) — Engineering & Agent Guidelines

**LivingWorld-New** is an experimental, AI-authored, from-scratch rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) in the [Goose](https://aardappel.github.io/goose/) systems programming language — a memory-safe systems language with no heap allocator, no garbage collector, and no lifetime annotations, compiling directly to C and native machine code.

LivingWorld targets **Minecraft: Java Edition** (`26.1`–`26.3`, Protocols `775`–`777`) and **Minecraft: Bedrock Edition** (`26.32` / `1.26.50`–`26.52`, Protocols `1001` / `2193`) players in the same server-authoritative world and entity simulation without a JVM or external proxy.

---

## 0. Mandatory Professional Engineering, Git Commit & Documentation Standards

Every human contributor and AI coding agent operating in this repository MUST enforce strict, production-grade software engineering discipline:

1. **Strict Conventional Commits 1.0.0 (Zero Vague Commits)**:
   - Every git commit message MUST follow `<type>(<scope>): <imperative summary>` (subject line `<= 72` characters).
   - Allowed `<type>` values: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`.
   - Allowed `<scope>` examples: `core`, `net`, `gameplay`, `world`, `entity`, `command`, `java`, `bedrock`, `protocol`, `skinbridge`, `plugin`, `server`, `tests`, `tools`, `ci`, `docs`.
   - **STRICTLY FORBIDDEN**: Vague, single-word, or placeholder commit messages (`Add`, `Idk`, `update`, `fix bug`, `wip`, `test`).
   - Write the subject in the **imperative mood** (e.g., `feat(world): implement flat 24-section chunk storage and BFS lighting`).
2. **Atomic Commits & Clean Worktree Discipline**:
   - **Git Author Attribution**: Every commit MUST be authored by `Aofsnorth <aidanpitra@gmail.com>`.
   - **Atomic Commits**: Each commit MUST represent a single, cohesive logical unit that passes `goose format --check`, `goose check`, `goose run tests/run_tests.goose`, and `goose build`.
   - **Clean Worktree**: Never commit compiled binaries (`livingworld`, `livingworld.exe`, `*.o`, `*.obj`, `*.c` generated output), local `worlds/` saves, secrets, or temporary scratch files.
3. **Strict Acyclic Layering & Edition-Agnostic Core Isolation (Hard Architectural Boundary)**:
   - The `src/` Goose package MUST maintain a **strictly acyclic directed dependency graph (DAG)** across its 8 top-level layers (following Parnas's Information Hiding, Martin's Acyclic Dependencies Principle, and Cockburn's Hexagonal Architecture):
     - `core`, `plugin` → `[]` (zero internal dependencies)
     - `gameplay` → `[core]`
     - `world` → `[core, gameplay]`
     - `entity` → `[core, gameplay, world]`
     - `command` → `[core, gameplay, world, entity]`
     - `protocol` → `[core, gameplay, world, entity, command]`
     - `server` → `[core, gameplay, world, entity, command, plugin, protocol]`
   - Domain layers (`src/core/`, `src/gameplay/`, `src/world/`, `src/entity/`, `src/command/`, `src/plugin/`) MUST remain 100% edition-agnostic and MUST NEVER import `src/protocol/*`.
   - Edition-specific wire formats, packet IDs, RakNet framing, and palette conversions belong exclusively under `src/protocol/`.
   - All native C sources MUST remain self-contained inside `src/native/` (hand-written FFI shims in `src/native/`, baked/generated data tables in `src/native/data/`) with package-relative paths in `src/lw.build` (never `../` escapes).
4. **Pre-Commit Verification Gate (Mandatory Before Every Commit)**:
   Run all four gates with zero errors before committing:
   ```bash
   goose format --check src tests tools livingworld.goose
   goose check livingworld.goose
   goose check tests/run_tests.goose
   goose run tests/run_tests.goose
   goose build -o livingworld.exe livingworld.goose   # or -o livingworld on Linux/macOS
   ```
5. **Documentation Synchronization**:
   - Keep `README.md`, `AGENTS.md`, `config/config.yml`, and module header comments synchronized whenever protocols, CLI flags, configuration keys, folder layouts, or gameplay systems change.

---

## 1. Core Mandate #1: Goose Data-Oriented Performance & Memory Discipline

Goose has **no heap allocator (`malloc`/`free`) and no garbage collector**. Every dynamic value lives inline on compiler-managed data stacks. Every architectural decision MUST exploit Goose's memory model:

1. **Flat Inline Data Layouts**:
   - Prefer fixed-capacity inline arrays (`u8[..64]`, `u16[4096]`) inside structs so collections of players, mobs, chunks, and items are contiguous, cache-friendly blocks with zero pointer chasing.
   - Use `root struct` when a subsystem owns multiple growable arrays (`T[>..]` or `T[>..<]`) or `slot_pool<T>` / `slice_pool` for stable-index entity storage.
2. **Zero-Allocation Hot Paths**:
   - The 20 Hz world tick loop, chunk storage, BFS lighting, A* pathfinding, spatial hash grid, and packet codecs are hot paths.
   - Reuse scratch buffers (`clear()` on `u8[>..<]`) and pass slices (`const u8[:]`) rather than copying byte arrays.
3. **Minimal, Audited C FFI Boundary (`src/native/`)**:
   - Goose's `os` stdlib provides files, directories, stdin/stdout, args, env, monotonic clocks, sleep, and CSPRNG entropy.
   - Only OS primitives absent from Goose stdlib (non-blocking TCP/UDP BSD/Winsock sockets, POSIX/Win32 `SIGINT` handling, crypto/deflate/CRC32 helpers, and SteelMC dynamic loader bridge) belong in `src/native/`.
   - Baked/generated static registry & protocol LUTs belong in `src/native/data/`.
   - Every `extern fn` in `src/core/net.goose` MUST validate lengths and never expose raw pointers to gameplay code.
4. **Algorithmic Efficiency**:
   - A* pathfinding (`src/entity/pathfind/`) uses a binary min-heap (`O(N log N)`).
   - Entity collision pushing (`src/entity/spatial.goose`) uses a spatial hash grid (`O(N)`).
   - Bounds checks are eliminated on inner loops where invariants are statically provable.

---

## 2. Mandatory Continuous Full-Project Bug & Performance Audit (Every Turn)

In **every** development turn, contributors and AI agents MUST proactively audit the codebase for:
- Buffer bounds & VarInt/NBT malformed-packet safety (never panic/abort on untrusted client bytes).
- Cross-edition desyncs between Java Edition (`src/protocol/java/`) and Bedrock Edition (`src/protocol/bedrock/`), especially chunk/subchunk encoding and skylight/blocklight propagation.
- Unbounded data-stack growth in long-running loops (ensure per-tick/per-packet scratch buffers live in inner scopes or `clear()`ed grow-shrink arrays so stack watermarks reset every tick).
- Determinism in terrain generation, combat formulas, XP curves, and RBAC permission evaluation.

---

## 3. Repository Layout & Test Organization

```text
LivingWorld-New/
├── livingworld.goose              # Root CLI executable entrypoint
├── livingworld.build              # Goose build sidecar (output binary name)
├── AGENTS.md                      # Engineering, architecture & Goose guidelines
├── README.md                      # User & developer documentation
├── config/
│   ├── config.yml                 # Server configuration (with LW_* env overrides)
│   └── ops.txt                    # Operator allowlist
├── src/                           # Self-contained Goose package (`lw`)
│   ├── lw.goose                   # Package root entry & module aggregator
│   ├── lw.build                   # Package native C sidecar (package-relative paths)
│   ├── native/                    # Hand-written C99 FFI shims (net, crypto, SteelMC bridge)
│   │   ├── lw_net.c               # Cross-platform TCP/UDP, signals, TUI, CRC-32, SHA-256
│   │   ├── lw_crypto.c            # Online-mode AES-128-CFB8, SHA-1, RSA, P-384 primitives
│   │   ├── lw_steel_bridge.c      # SteelMC dynamic worldgen loader & SWG1 decoder
│   │   └── data/                  # Baked/generated static protocol & registry LUTs
│   │       ├── lw_block_table_26_3.c    # 35,723 canonical Java 26.3 block states & items
│   │       ├── lw_bedrock_26_50_data.c  # Bedrock 2193 runtime IDs, CustomBlocks & ItemRegistry
│   │       └── lw_java_26_3_sync.c      # Pre-encoded 26.3 Configuration registry & tag blobs
│   ├── core/                      # Layer 0: version, logging, access, net FFI, auth/, config/
│   ├── plugin/                    # Layer 0: event-driven cancellable plugin hook bus
│   ├── gameplay/                  # Layer 1: blocks, item, crafting/, container/, enchant, combat, experience, loot, permission/, anticheat/
│   ├── world/                     # Layer 2: chunk, terrain, light, weather, hunger, persistence, dimension, convert, randomticks, redstone, crack, world
│   ├── entity/                    # Layer 3: player/ (incl. persistence), mob/, mobspawn, drops/, pathfind/, spatial, sound, combat_sim/
│   ├── command/                   # Layer 4: parser, cmd_admin, cmd_world, cmd_player, dispatch (command.goose facade)
│   ├── protocol/                  # Layer 5: codec, nbt, blockconv, crossplay, skinbridge, resourcepack, java/, java_packets/, java_registries, bedrock/, bedrock_packets/
│   └── server/                    # Layer 6: composition root (server.goose) & interactive TUI (tui.goose)
├── tools/                         # Standalone CLI utilities (each a Goose root file)
│   ├── versioncheck.goose         # Prints & validates the LWVersion compatibility matrix
│   ├── worldstat.goose            # Inspects level.json metadata & world statistics
│   ├── worldconvert.goose         # Converts between Anvil .mca and LWR2 region formats
│   ├── packconvert.goose          # Converts Java <-> Bedrock resource packs
│   └── regdump.goose              # Dumps canonical block/item/protocol registry mappings
└── tests/                         # Unified test suite (7 suites via run_tests.goose)
    ├── run_tests.goose            # Master test runner (executes all 7 suites)
    ├── test_core.goose            # Version, config, CRC-32, SHA-256, crypto, loopback sockets
    ├── test_gameplay.goose        # Blocks, items, crafting, containers, enchanting, combat, XP, RBAC, loot, anticheat
    ├── test_registries.goose      # Canonical 26.3 / Bedrock 2193 LUTs & SteelMC native bridge
    ├── test_world.goose           # Chunk, terrain, Nether/End & portals, BFS light, weather, hunger, redstone, LWR2 & Anvil
    ├── test_entity.goose          # Player lifecycle & persistence, status effects, drops, A* pathfinding, spatial grid, mob AI
    ├── test_crossplay.goose       # VarInt/NBT, blockconv, skinbridge, Java TCP, Bedrock UDP, cross-edition relay
    └── test_server.goose          # End-to-end server boot, tick loop, commands, projectiles & explosions
```

- **All tests MUST live under `tests/`** and be invoked via `goose run tests/run_tests.goose`.
- Never place test entrypoints inside `src/`.

---

## 4. Architecture & Lifecycle Reference

1. **CLI Entrypoint (`livingworld.goose`)**:
   - Supports `--version` (prints script-friendly tab-separated LWVersion matrix and exits before binding sockets), `--config <path>`, `--no-tui`, `--debug-chunks`, and `--ticks <n>` (deterministic headless benchmark/smoke mode).
2. **Composition Root (`src/server/server.goose`)**:
   - Loads `config/config.yml` + `LW_*` env overrides, initializes `world::World`, attaches persistence (`level.json` + LWR2 binary regions), resolves world seed, initializes `permission::Engine`, `player::Manager`, `mob::Store`, `drops::Store`, `plugin::Bus`, `java_proto::Server` (TCP `25565`), and `bedrock_proto::Server` (UDP `19132`).
   - Runs a deterministic 20 Hz (50 ms) tick loop polling non-blocking Java TCP and Bedrock UDP sockets, advancing world/mob/drop/weather/hunger simulation, and flushing state cleanly on `SIGINT`/`SIGTERM` or `/stop`.
