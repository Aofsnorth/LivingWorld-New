# LivingWorld (Goose Edition) — Engineering & Agent Guidelines

**LivingWorld-New** is a complete, from-scratch rewrite of [LivingWorld](https://github.com/Aofsnorth/LivingWorld) in the [Goose](https://aardappel.github.io/goose/) systems programming language — a memory-safe systems language with no heap allocator, no garbage collector, and no lifetime annotations, compiling directly to C and native machine code.

LivingWorld runs **Minecraft: Java Edition** (`26.1`–`26.3`, Protocols `775`–`777`) and **Minecraft: Bedrock Edition** (`26.32` / `1.26.50`–`26.52`, Protocols `1001` / `2193`) players in the same server-authoritative world and entity simulation without a JVM or external proxy.

---

## 0. Mandatory Professional Engineering, Git Commit & Documentation Standards

Every human contributor and AI coding agent operating in this repository MUST enforce strict, production-grade software engineering discipline:

1. **Strict Conventional Commits 1.0.0 (Zero Vague Commits)**:
   - Every git commit message MUST follow `<type>(<scope>): <imperative summary>` (subject line `<= 72` characters).
   - Allowed `<type>` values: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`.
   - Allowed `<scope>` examples: `core`, `net`, `gameplay`, `world`, `entity`, `java`, `bedrock`, `protocol`, `skinbridge`, `plugin`, `server`, `tests`, `ci`, `docs`.
   - **STRICTLY FORBIDDEN**: Vague, single-word, or placeholder commit messages (`Add`, `Idk`, `update`, `fix bug`, `wip`, `test`).
   - Write the subject in the **imperative mood** (e.g., `feat(world): implement flat 24-section chunk storage and BFS lighting`).
2. **Atomic Commits, Push-Per-Change & Clean Worktree Discipline**:
   - **Git Author Attribution**: Every commit MUST be authored by `Aofsnorth <aidanpitra@gmail.com>`.
   - **Atomic Commits**: Each commit MUST represent a single, cohesive logical unit that passes `goose format --check`, `goose check`, `goose run tests/run_tests.goose`, and `goose build`.
   - **Mandatory Push**: Every committed change MUST be pushed to `origin main` immediately after verification.
   - **Clean Worktree**: Never commit compiled binaries (`livingworld`, `livingworld.exe`, `*.o`, `*.obj`, `*.c` generated output), local `worlds/` saves, secrets, or temporary scratch files.
3. **Edition-Agnostic Core Isolation (Hard Architectural Boundary)**:
   - Domain packages (`src/gameplay/*`, `src/world/*`, `src/entity/*`, `src/plugin/*`) MUST remain 100% edition-agnostic and MUST NEVER import `src/protocol/java.goose`, `src/protocol/bedrock.goose`, or `src/protocol/skinbridge.goose`.
   - Edition-specific wire formats, packet IDs, RakNet framing, and palette conversions belong exclusively under `src/protocol/`.
4. **Pre-Commit Verification Gate (Mandatory Before Every Commit)**:
   Run all four gates with zero errors before committing:
   ```bash
   goose format --check src tests livingworld.goose
   goose check livingworld.goose
   goose run tests/run_tests.goose
   goose build -o livingworld.exe livingworld.goose   # or -o livingworld on Linux/macOS
   ```
5. **Documentation Synchronization**:
   - Keep `README.md`, `AGENTS.md`, `config/config.yml`, and module header comments synchronized whenever protocols, CLI flags, configuration keys, or gameplay systems change.

---

## 1. Core Mandate #1: Goose Data-Oriented Performance & Memory Discipline

Goose has **no heap allocator (`malloc`/`free`) and no garbage collector**. Every dynamic value lives inline on compiler-managed data stacks. Every architectural decision MUST exploit Goose's memory model:

1. **Flat Inline Data Layouts**:
   - Prefer fixed-capacity inline arrays (`u8[..64]`, `u16[4096]`) inside structs so collections of players, mobs, chunks, and items are contiguous, cache-friendly blocks with zero pointer chasing.
   - Use `root struct` when a subsystem owns multiple growable arrays (`T[>..]` or `T[>..<]`) or `slot_pool<T>` / `slice_pool` for stable-index entity storage.
2. **Zero-Allocation Hot Paths**:
   - The 20 Hz world tick loop, chunk storage, BFS lighting, A* pathfinding, spatial hash grid, and packet codecs are hot paths.
   - Reuse scratch buffers (`clear()` on `u8[>..<]`) and pass slices (`const u8[:]`) rather than copying byte arrays.
3. **Minimal, Audited C FFI Boundary (`native/lw_net.c`)**:
   - Goose's `os` stdlib provides files, directories, stdin/stdout, args, env, monotonic clocks, sleep, and CSPRNG entropy.
   - Only OS primitives absent from Goose stdlib (non-blocking TCP/UDP BSD/Winsock sockets, POSIX/Win32 `SIGINT` handling, and RFC 1950/1951 deflate/CRC32 helpers) belong in `native/lw_net.c`.
   - Every `extern fn` in `src/core/net.goose` MUST validate lengths and never expose raw pointers to gameplay code.
4. **Algorithmic Efficiency**:
   - A* pathfinding (`src/entity/pathfind.goose`) uses a binary min-heap (`O(N log N)`).
   - Entity collision pushing (`src/entity/spatial.goose`) uses a spatial hash grid (`O(N)`).
   - Bounds checks are eliminated on inner loops where invariants are statically provable.

---

## 2. Mandatory Continuous Full-Project Bug & Performance Audit (Every Turn)

In **every** development turn, contributors and AI agents MUST proactively audit the codebase for:
- Buffer bounds & VarInt/NBT malformed-packet safety (never panic/abort on untrusted client bytes).
- Cross-edition desyncs between Java Edition (`protocol/java.goose`) and Bedrock Edition (`protocol/bedrock.goose`).
- Unbounded data-stack growth in long-running loops (ensure per-tick/per-packet scratch buffers live in inner scopes or `clear()`ed grow-shrink arrays so stack watermarks reset every tick).
- Determinism in terrain generation, combat formulas, XP curves, and RBAC permission evaluation.

---

## 3. Repository Layout & Test Organization

```text
LivingWorld-New/
├── livingworld.goose          # Root CLI executable entrypoint
├── livingworld.build          # Goose build sidecar (output binary name)
├── AGENTS.md                  # Engineering, architecture & Goose guidelines
├── README.md                  # User & developer documentation
├── config/
│   ├── config.yml             # Server configuration (with LW_* env overrides)
│   └── ops.txt                # Operator allowlist
├── native/
│   └── lw_net.c               # Minimal C99 cross-platform TCP/UDP/signal/zlib shim
├── src/
│   ├── lw.goose               # Package root entry & module aggregator
│   ├── lw.build               # Package native C sidecar (links lw_net.c + ws2_32/pthread)
│   ├── core/                  # Version registry, logging, access lists, net FFI, and SOLID core subsystems:
│   │   ├── auth/              # Crypto FFI/UUID/Mojang, Bedrock identity types, JWT/chain parser (auth.goose facade)
│   │   └── config/            # Config structs, YAML/primitive parser, env overrides & ops loader (config.goose facade)
│   ├── gameplay/              # Blocks, items, enchanting, combat, XP, loot, and SOLID gameplay subsystems:
│   │   ├── anticheat/         # Types/config, movement/combat inspectors, scoring engine (anticheat.goose facade)
│   │   ├── command/           # Parser, cmd_admin, cmd_world, cmd_player, dispatch router (command.goose facade)
│   │   ├── container/         # Chest types/ops, furnace recipes/tick, LWC1/LWC2 codec (container.goose facade)
│   │   ├── crafting/          # Helpers/normalization, shapeless & shaped matcher (crafting.goose facade)
│   │   ├── drops/             # Drop/XP orb store & lifecycle, physics/merging/pickup (drops.goose facade)
│   │   └── permission/        # RBAC types, inheritance engine, JSON storage (permission.goose facade)
│   ├── world/                 # Chunks, terrain gen, BFS light, weather, hunger, randomticks, redstone/TNT, support cascade, LWR2 persistence, 20Hz loop
│   ├── dimension/             # Overworld, Nether & End generators, 8x coordinate scaling, 4x5 Obsidian portal validator
│   ├── worldconvert/          # Anvil .mca region reader/encoder
│   ├── entity/                # Spatial grid, sounds, and SOLID entity subsystems:
│   │   ├── combat_sim/        # Projectiles, explosions, types (combat_sim.goose facade)
│   │   ├── mob/               # Types, registry, lifecycle, physics, movement, targeting, AI brain (mob.goose facade)
│   │   ├── pathfind/          # Nav profiles/types, walkability/heap/LOS grid, 3D A* solver (pathfind.goose facade)
│   │   └── player/            # Types, UUID, inventory, status effects, vitals (player.goose facade)
│   ├── protocol/              # VarInt, NBT, blockconv, crossplay bridge, skinbridge, resourcepack, and SOLID edition stacks:
│   │   ├── java/              # Java TCP types, transport, chunks, handshake, play_world, play_actions, router, poll (java.goose facade)
│   │   ├── java_packets/      # Java 775-777 constants, play state, entities, chunks, containers, decoders (java_packets.goose facade)
│   │   ├── bedrock/           # Bedrock UDP/RakNet types, raknet, session, handshake, play, poll (bedrock.goose facade)
│   │   └── bedrock_packets/   # Bedrock 1001/2193 constants, raknet, handshake, chunks, entities (bedrock_packets.goose facade)
│   ├── plugin/                # Event-driven cancellable plugin hook bus
│   └── server/                # Composition root, cross-edition wiring, interactive TUI & lifecycle
└── tests/
    ├── run_tests.goose        # Master test runner (executes all 6 suites)
    ├── test_core.goose        # Version, config, CRC-32, SHA-256, crypto, loopback sockets
    ├── test_gameplay.goose    # Blocks, items, crafting, containers/LWC1, enchanting, combat, XP, RBAC, loot, drops, anticheat
    ├── test_world.goose       # Chunk, terrain, Nether/End & portals, BFS light, weather, hunger, redstone/TNT, LWR2 & Anvil
    ├── test_entity.goose      # Player lifecycle, status effects, A* pathfinding, spatial grid, mob AI
    ├── test_crossplay.goose   # VarInt/NBT, blockconv, skinbridge, Java TCP, Bedrock UDP, cross-edition relay
    └── test_server.goose      # End-to-end server boot, tick loop, commands (/give, /effect, ...), projectiles & explosions
```

- **All tests MUST live under `tests/`** and be invoked via `goose run tests/run_tests.goose`.
- Never place test entrypoints inside `src/`.

---

## 4. Architecture & Lifecycle Reference

1. **CLI Entrypoint (`livingworld.goose`)**:
   - Supports `--version` (prints script-friendly tab-separated LWVersion matrix and exits before binding sockets), `--config <path>`, `--no-tui`, `--debug-chunks`, and `--ticks <n>` (deterministic headless benchmark/smoke mode).
2. **Composition Root (`src/server/server.goose`)**:
   - Loads `config/config.yml` + `LW_*` env overrides, initializes `world::World`, attaches persistence (`level.json` + LWR2 binary regions), resolves world seed, initializes `permission::Engine`, `player::Manager`, `mob::Store`, `drops::Store`, `plugin::Bus`, `java::Server` (TCP `25565`), and `bedrock::Server` (UDP `19132`).
   - Runs a deterministic 20 Hz (50 ms) tick loop polling non-blocking Java TCP and Bedrock UDP sockets, advancing world/mob/drop/weather/hunger simulation, and flushing state cleanly on `SIGINT`/`SIGTERM` or `/stop`.
