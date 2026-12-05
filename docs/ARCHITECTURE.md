# LivingWorld-New Architecture & Research Reference

> **Status**: ACTIVE (Synced — 2026-12-04) — Verified against `docs/research/r1..r7*.md`, `docs/adr/ADR-0006-modular-subsystem-decomposition-and-quality-gates.md`, and `tools/cli/check_deps.py` (`402` `.goose` files, `2,190` edges, `0` cycles)  
> **Date**: 2026-12-04  
> **Exclusive Targets**: Minecraft: Java Edition `26.3` ("Wilderness Bound", Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`) and Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`). No multi-version compatibility layers.  
> **Implementation Language**: [Goose](https://aardappel.github.io/goose/) (compiles to C/native; zero heap allocator, zero garbage collector, compiler-managed data stacks).

---

## 1. Architectural Vision & Design Principles

LivingWorld-New is a **single-simulation, dual-edition** Minecraft dedicated server built on four foundational principles derived from game engine engineering, data-oriented design, multiplayer networking theory, and modern Minecraft server research:

1. **One Authoritative Simulation, Isolated Wire Adapters**: All world state, block/fluid/redstone physics, combat, containers, mobs, pathfinding, and command execution live in edition-agnostic domain layers (`core` → `gameplay` → `world` → `entity` → `command`). Java (`777`) and Bedrock (`2225`) wire codecs, packet framing, palette LUTs, and presentation adapters are strictly confined to `src/protocol/`.
2. **Data-Oriented Memory Without Heap Allocation or GC**: Following Nystrom (*Data Locality*), Fabian (*Data-Oriented Design*), and Acton (CppCon 2014), hot-path simulation data is laid out contiguously in fixed-capacity inline arrays (`T[k]`, `T[..k]`), `root struct` subsystems, and `slot_pool<T>`/`slice_pool<T>` arenas on Goose's compiler-managed data stacks — eliminating pointer chasing, allocator overhead, and JVM GC pause jitter.
3. **Deterministic Fixed-Timestep 20 Hz Simulation**: Following Fiedler (*Fix Your Timestep!*) and Gambetta (*Fast-Paced Multiplayer*), the server consumes wall-clock time in discrete 50 ms ticks (20 TPS) with bounded catch-up, server-authoritative state reconciliation, and decoupled sub-tick network polling.
4. **Vanilla-Preserving Performance**: Following CaffeineMC Lithium and PaperMC Starlight, optimizations target algorithmic complexity, redundant lookups, and memory layout without altering observable vanilla `26.3` / `26.66` game mechanics.

---

## 2. Layered Acyclic Dependency Graph (Hard DAG)

LivingWorld-New enforces a strict, compile-checked directed acyclic graph across `src/` (see [`docs/standards/02-architecture-and-code-design.md`](standards/02-architecture-and-code-design.md) §8 and [`docs/adr/ADR-0001-layered-acyclic-dag.md`](adr/ADR-0001-layered-acyclic-dag.md)). Every layer may import only from layers strictly below it, and no upward or cross-layer cycles are permitted.

```
                         ┌───────────────────────────┐
                         │        src/server/        │  Runtime loop (20 Hz), CLI, TUI
                         │  server.goose, tui.goose  │
                         └─────────────┬─────────────┘
                                       │
                         ┌─────────────▼─────────────┐
                         │       src/protocol/       │  EDITION BOUNDARY (ONLY HERE)
                         │  java/*, java_packets/*   │  Java 26.3 (Protocol 777)
                         │  bedrock/*, bedrock_pkts  │  Bedrock 26.66 (Protocol 2225)
                         │  crossplay/*, blockconv   │  Cross-edition relay & LUTs
                         │  codec, nbt, resourcepack │  SkinBridge, HTTP/Cereal packs
                         └─────────────┬─────────────┘
                                       │
                         ┌─────────────▼─────────────┐
                         │       src/command/        │  Parser, selectors (@p/@a/@r/@s/@e),
                         │  registry, dispatch,      │  gamerules, advancements,
                         │  gamerule, advancement    │  recipe_book, admin/player/world cmds
                         └─────────────┬─────────────┘
                                       │
                         ┌─────────────▼─────────────┐
                         │        src/entity/        │  Players, mobs/AI/brain, bosses,
                         │  player/*, mob/*, boss/*  │  villagers, raids, piglins, drops,
                         │  pathfind/*, spatial      │  3D A* pathfinding, spatial hash,
                         │  combat_sim/*, vehicle/*  │  projectiles, explosions, sounds
                         └─────────────┬─────────────┘
                                       │
                         ┌─────────────▼─────────────┐
                         │        src/world/         │  20 Hz world tick, chunks, biomes,
                         │  world/*, chunk, terrain  │  SteelMC Overworld + Nether/End gen,
                         │  light/*, fluid, redstone │  BFS lighting, fluids, random ticks,
                         │  randomticks, interact/*  │  redstone/pistons, LWR2 v6 / Anvil
                         └─────────────┬─────────────┘
                                       │
                         ┌─────────────▼─────────────┐
                         │       src/gameplay/       │  Canonical block/item tables,
                         │  blocks, item, combat     │  mechanics.mode (java|bedrock),
                         │  container/*, crafting/*  │  containers, workstations, crafting,
                         │  enchant/*, loot, perm    │  enchanting, XP, RBAC, anticheat
                         └─────────────┬─────────────┘
                                       │
          ┌────────────────────────────┴────────────────────────────┐
          ▼                                                         ▼
┌───────────────────────────┐                             ┌───────────────────┐
│         src/core/         │                             │    src/plugin/    │
│  version, config/*, net   │                             │   plugin.goose    │
│  auth/*, access, logging  │                             │  (event bus, no   │
└─────────────┬─────────────┘                             │ internal imports) │
              │ (extern fn FFI boundary)                  └───────────────────┘
┌─────────────▼─────────────┐
│        src/native/        │  OS/crypto/SteelMC C shims & generated static LUTs
│  lw_net.c, lw_crypto.c    │  lw_dtls_crypto.c, lw_steel_bridge.c, steel_bridge.dll
│  src/native/data/*.c      │  GENERATED ONLY via tools/codegen/gen_registries.py
└───────────────────────────┘
```

### 2.1 Allowed Import Matrix

| Layer | Allowed Internal Imports | Primary Responsibilities |
| :--- | :--- | :--- |
| `src/core/*` | None | Version matrix (`26.3`/`777`, `26.66`/`2225`), YAML/env config (`config/*`), logging, access lists, OS socket shim (`net.goose`), auth & crypto (`auth/*`). |
| `src/plugin/*` | None (`std` + intra-layer `plugin.*` only) | Zero-cross-layer-import leaf layer (`"plugin": frozenset()`); universal extension core, event bus, and telemetry imported by `command` (e.g., `src/command/ext_commands.goose` importing `plugin.{types,lifecycle,telemetry}`), `protocol`, and `server`. |
| `src/gameplay/*` | `core` | Canonical 35,723-state block/item tables (`blocks.goose`, `item.goose`), configurable `mechanics.mode` (`java` vs `bedrock`), combat/XP/enchant/loot, containers & workstations (`container/*`), crafting/crafter (`crafting/*`), RBAC (`permission/*`), anticheat (`anticheat/*`). |
| `src/world/*` | `core`, `gameplay` | Authoritative world state & 20 Hz tick (`world/*`), paletted chunks (`chunk.goose`), terrain generators (`terrain/*`, `dimension.goose`), cross-chunk BFS lighting (`light/*`), fluids (`fluid.goose`), random ticks (`randomticks/*`), redstone/pistons (`redstone/*`), interactive blocks (`interact/*`), weather, LWR2 v6 + DataVersion `5023` persistence (`persistence/*`, `convert.goose`). |
| `src/entity/*` | `core`, `gameplay`, `world` | Players (`player/*`), mobs & AI (`mob/*`, `mobspawn.goose`, `villager/*`, `raid.goose`, `piglin.goose`, `boss/*`), 3D A* pathfinding (`pathfind/*`), spatial hash grid (`spatial.goose`), item drops (`drops/*`), falling blocks, projectiles & explosions (`combat_sim/*`), boats/minecarts, sounds/particles (`sound/*`). |
| `src/command/*` | `core`, `plugin`, `gameplay`, `world`, `entity` | Public facade (`command.goose`) over strictly acyclic subpackages: `data/` (advancements, recipe book), `parser/` (tokenizer, Brigadier types), `selector/` (`@p/@a/@r/@s/@e`), `state/` (registry, gamerules, scoreboard, bossbar, teams), `handlers/` (admin/world/player/entity/parity), `ext_commands.goose` (`plugin.{types,lifecycle,telemetry}`), and `engine/` (dispatch, execute, datapack). |
| `src/protocol/*` | `core`, `plugin`, `gameplay`, `world`, `entity`, `command` | Wire codecs (`codec.goose`, `nbt.goose`), Java `26.3`/`777` (`java/*`, `java_packets/*`, `java_registries.goose`), Bedrock `26.66`/`2225` (`bedrock/*`, `bedrock_packets/*`, `bedrock/nethernet/*`), Java↔Bedrock LUTs (`blockconv.goose`), crossplay relay (`crossplay/*`), SkinBridge, Unified Resource Pack System (`resourcepack*.goose`). |
| `src/server/*` | All layers above | Top-level runtime loop (`server.goose`, `server_loop.goose`), opt-in `--bench-metrics` phase telemetry, interactive TUI (`tui.goose`). |

### 2.2 Native C & Generated Data Isolation (`src/native/`)

- **C FFI Shim Boundary**: `src/native/` contains only thin C shims declared bijectively via package-relative paths in `src/lw.build` (no `../` path escapes, verified by `tools/cli/check_deps.py`): `lw_net.c` (DEFLATE/zlib), `lw_png.c` (RGBA8888 PNG), `lw_net_transport.c` (TCP/UDP/signals/CRC-32/SHA-256), `lw_net_console_http.c` (WinHTTP/POSIX HTTPS & console TUI), `lw_crypto.c` / `lw_crypto_asym.c` (AES/RSA/ECDH/P-384), `lw_dtls_crypto.c` / `lw_dtls_x509.c` (DTLS 1.2 & ephemeral X.509/ECDSA P-256), and `lw_steel_bridge.c` (`steel_bridge.dll` SteelMC Overworld generator bridge). All buffer lengths are validated in `src/core/net.goose`; raw C pointers are never exposed to `gameplay`, `world`, `entity`, or `command`.
- **Generated Static LUTs (`src/native/data/`)**: `lw_block_table_26_3.c` (~3.4 MB), `lw_bedrock_26_66_data.c` (~1.1 MB), and `lw_java_26_3_sync.c` (~244 KB) are generated exclusively by `tools/codegen/gen_registries.py` from official Java `26.3` and Bedrock `1.26.66` data exports. They are linked as read-only static C tables (`const`) so Goose code accesses canonical block properties, default states, and Java↔Bedrock runtime IDs in $O(1)$ with zero startup parsing and zero heap allocations.

---

## 3. Edition Isolation & Cross-Edition Architecture

LivingWorld-New rejects the proxy-translation architecture (e.g., GeyserMC sitting in front of a Java server) in favor of **native dual-edition adapters over a single authoritative simulation**:

```
Java 26.3 Client (TCP, Proto 777) ──► src/protocol/java/* ─────────┐
                                      (VarInt, NBT, 35,723 states) │
                                                                   ▼
                                                      ┌─────────────────────────┐
                                                      │  Shared Authoritative   │
                                                      │  Simulation & State     │
                                                      │  (core..command)        │
                                                      │  Canonical Java 26.3    │
                                                      │  block/item state space │
                                                      └────────────┬────────────┘
                                                                   │
Bedrock 26.66 Client (UDP/NetherNet,  ◄── src/protocol/bedrock/* ──┘
Proto 2225)                               (blockconv LUTs, Cereal packs,
                                           crossplay/* fan-out)
```

### Key Edition Isolation Rules
1. **Canonical Internal State Space**: World chunks store canonical Java `26.3` `u16` block state IDs (35,723 states). Bedrock `26.66` runtime IDs are translated at the wire boundary via `src/protocol/blockconv.goose` backed by generated LUTs (`k_br2225_rid_to_java` prioritizing canonical `"default": true` Java states so `Java -> Bedrock 2225 -> Java` round-trips cleanly, plus `k_br2225_java_waterlogged` and `k_br2225_rid_blocks_light` bitsets).
2. **Zero Protocol Leakage**: Domain layers (`core`, `gameplay`, `world`, `entity`, `command`, `plugin`) MUST NEVER import `src/protocol/*`. When a domain system emits an event (e.g., damage, sound, container update, drowning air change, instant-health command outcome), it updates authoritative domain state and dirty/event flags; `src/protocol/java/*`, `src/protocol/bedrock/*`, and `src/protocol/crossplay/*` observe those outcomes and serialize edition-specific packets.
3. **Configurable Mechanics Without Forking Simulation**: Gameplay differences between editions (e.g., Java 1.9+ tool attack cooldown vs. Bedrock combat/damage/regen rules) are governed by `mechanics.mode` (`java` | `bedrock`) inside `src/gameplay/`, never by branching on client connection type inside `world` or `entity`.
4. **Transport & Pack Isolation**: Java resource packs are served via bounded read-only HTTP with SHA-1 verification (`resourcepack_http.goose`); Bedrock `26.66` (`2225`) packs use STORED ZIP/Cereal negotiation (`resourcepack.goose`). Per `docs/DECISIONS.md` (2026-11-30), Protocol `2225` DDUI (`0x14D`) is modal-only and `SetHud` (`0x134`) is visibility-only, so Bedrock cooldown HUD transport remains fail-closed and quarantined in `src/protocol/bedrock/cooldown_hud.goose` without affecting the shared combat simulation.

---

## 4. Data-Oriented Memory Model for Goose

Goose provides a unique systems-programming memory model documented in the [Goose Tutorial](https://aardappel.github.io/goose/docs/tutorial.html), [Language Reference](https://aardappel.github.io/goose/docs/reference.html), and [Root Structs Design](https://aardappel.github.io/goose/docs/design/root_structs.html): **no `malloc`/`free`, no garbage collector, no reference counting, and no destructors**. Every program runs on the native call stack, static read-only data, and $N$ compiler-assigned **data stacks** (each a large virtual address-space reservation with a bump pointer, freed in a single pointer store at scope exit).

### 4.1 Mapping Goose Storage Primitives to LivingWorld-New

| Goose Primitive | Size Class | Memory Behavior | LivingWorld-New Usage |
| :--- | :--- | :--- | :--- |
| `T[k]` (e.g., `u16[4096]`) | Fixed | Inline, packed, zero metadata, zero indirection | 16×16×16 chunk section block/light arrays, fixed 256-entry LUTs, hotbar/inventory slot arrays. |
| `T[..k]` (e.g., `u8[..64]`) | Fixed | Inline capacity $k$ + minimal length prefix (`u8` for $k \le 255$) | Player usernames, UUIDs, command tokens, small per-entity lists embedded inside structs without separate stacks. |
| `T[]` / `T[varint]` | Variable | Built in place, frozen after construction | Immutable parsed config strings, static advancement/recipe definitions. |
| `T[>..]` | Resizable (grow-only) | Dedicated data stack; elements **never move**, so `T&` stays valid across `push` | Chunk tables, mob/player registries, append-only arenas, packet output builders (`u8[>..]`). |
| `T[>..<]` | Resizable (grow-shrink) | Dedicated data stack; interior refs restricted to locals | Per-tick scratch buffers, BFS queues (lighting, fluids, redstone), A* open sets (`heap_push`/`heap_pop`), `dictionary<K,V>` backing slots. |
| `root struct` | Storage root | Bundles multiple independently growing `T[>..]` / `T[>..<]` fields under one owning lifetime | Subsystem stores (`World`, `MobStore`, `PlayerStore`, `ContainerStore`, `JavaServer`, `BedrockServer`) declared in top-level runtime scope and passed as `Store&`. |
| `slot_pool<T>` / `slice_pool<T>` | Stdlib `root struct` | Grow-only `items: T[>..]` + LIFO freelist (`free_slots: i64[>..<]`) or coalescing span tree | Non-nested entity lifecycles (mobs, item drops, projectiles, falling blocks, dynamic per-chunk entity lists) with stable indices and zero heap fragmentation. |
| `uN in a` / `uN upto a` + `checkfree fn` | Index/bound types | Validates bounds once at insertion; compiler rejects `checkfree fn` if any bounds check survives BCE | Hot 20 Hz kernels: chunk section iteration, BFS light propagation, spatial hash queries, palette bit-packing, VarInt/packet codecs. |
| `simd fn` | Multi-versioned codegen | Emits baseline + AVX2/AVX-512 (under clang) | Byte-stream codecs, chunk palette unpacking, light nibble propagation, checksum/compression helpers. |
| `thread_fn` + `qput`/`qget` | Share-nothing workers | Separate data stacks & global copies; flat contiguous values cross via `memcpy` | Future off-tick async chunk I/O, LWR2/Anvil compression, and procedural terrain generation without locks or data races. |

### 4.2 Designing Around Goose §18 Limitations

Per [Goose Tutorial §18 (Limitations)](https://aardappel.github.io/goose/docs/tutorial.html) and [Root Structs v1](https://aardappel.github.io/goose/docs/design/root_structs.html), LivingWorld-New explicitly adopts the following idioms:

1. **No nested `root struct` ownership or arrays of `root struct`s**: Subsystem stores are declared as top-level locals in `src/server/server.goose` (or globals) and passed downward by reference (`World&`, `MobStore&`, `ContainerStore&`), or grouped in a borrowed context struct of references (`struct TickCtx { world: World&, mobs: MobStore&, ... }`).
2. **No growable data live across recursive calls**: Recursive algorithms (e.g., NBT parsing, redstone/command descent) keep their working stacks (`T[>..<]`) outside the recursive cycle and use balanced `let mark = scratch.len; ... scratch.resize(mark);` discipline, or are written iteratively with explicit `T[>..<]` stacks.
3. **No escaping closures, function pointers, or vtables**: Dynamic dispatch uses closed-world ADTs (`enum` + `match` / case functions) and compile-time monomorphized higher-order blocks. External Bukkit/Nukkit/PMMP plugin runtimes cannot be dynamically loaded into Goose's closed-world binary (see `docs/DECISIONS.md`, 2026-11-30); extensibility uses the typed internal event bus (`src/plugin/plugin.goose`) or out-of-process RPC/WASM boundaries.
4. **Stale pool slot safety**: `slot_pool<T>::free(i)` recycles slot indices without deallocating memory (preventing memory corruption, but risking ABA logic bugs). Entity handles pair a pool slot index with a monotonically increasing `u32` generation counter to catch stale references deterministically.
5. **Bounded Data-Stack High-Water Marks**: Per-tick and per-packet scratch buffers (`u8[>..<]`) are `clear()`ed at the end of every tick/packet rather than allocated in unbounded loops; after bulk operations (e.g., world reload or Anvil conversion), `os::trim_memory()` returns unused committed pages to the OS without invalidating live data.

---

## 5. Research Synthesis & Architectural Decisions

Every major subsystem design in LivingWorld-New is grounded in primary literature and production Minecraft server engineering.

### 5.1 Game Engine & Data-Oriented Design
- **Cache-Line Locality & Hot/Cold Splitting (Nystrom, Fabian, Acton)**: Modern CPUs stall hundreds of cycles on L2/RAM cache misses; Acton's CppCon 2014 analysis shows ~10:1 time spent waiting on L2 vs. actual ALU work when traversing pointer-heavy OOP graphs, and Nystrom's *Data Locality* benchmarks demonstrate up to 50× speedups from contiguous packed arrays over scattered heap objects. LivingWorld-New stores chunk sections as flat `u16[4096]` / nibble arrays, packs hot entity position/velocity/flags contiguously, and avoids boolean/flag bloat inside hot loops (hoisting loop-invariant reads and skipping inert canonical states — e.g., the 2026-11-30 random-tick optimization in `docs/PERF_LOG.md` that cut random-tick mean time by `-15.94%`).
- **Subsystem Lifecycle & Layered Runtime (Gregory)**: Following Gregory's *Game Engine Architecture* (Chapters 6, 8, 16–17), engine support systems (`core`: config, logging, sockets, crypto) initialize deterministically before world/gameplay/protocol subsystems, with explicit tick phases and in-engine profiling (`--bench-metrics` phase partition).

### 5.2 Multiplayer Networking, Timestep & Interest Management
- **Fixed-Timestep 20 Hz Loop & Spiral-of-Death Protection (Fiedler)**: Fiedler's *Fix Your Timestep!* establishes the accumulator pattern (`dt = 50 ms`) with clamped frame-time accumulation so transient OS/GC/load spikes cannot trigger an unbounded catch-up spiral. LivingWorld-New's `server_loop.goose` runs a 20 Hz fixed-step simulation with adaptive sub-tick network polling (excluded from simulation work MSPT) and a wall-time budget for overload deferral.
- **Authoritative Server, Client-Side Prediction & Entity Interpolation (Gambetta, Fiedler, Valve)**: Gambetta (Parts I–III), Fiedler (*What Every Programmer Needs To Know About Game Networking*), and Valve's Steamworks networking architecture establish that the server must never trust client-claimed health, inventory, or unconstrained teleportation. Clients predict local movement; the server validates against `src/gameplay/anticheat/` (dt-scaled) and reconciles on mismatch, while broadcasting delta/quantized entity transforms for smooth client-side interpolation (including smooth Bedrock entity interpolation).
- **Spatial Interest Management (Boulanger, Kienzle, Verbrugge — NetGames 2006)**: Pure pairwise aura-nimbus checks scale at $O(M \cdot N)$, whereas tile/grid-based spatial partitioning bounds subscription checks to $O(1)$ per entity move (constant neighborhood of cells) and scales linearly with world object density. LivingWorld-New's `src/entity/spatial.goose` uses a uniform spatial hash grid aligned with chunk coordinates for entity proximity queries, observer sound/damage fan-out, and view-distance culling, with a clear roadmap to per-chunk observer sets and delta-encoded entity tracking.

### 5.3 Production Minecraft Server & Mod Optimizations
- **Paper / Folia (Regionized Multithreading)**: Folia groups nearby loaded chunks into independent regions ticked in parallel on a thread pool, eliminating the global main thread at the cost of breaking synchronous cross-region state access. Because Goose enforces share-nothing `thread_fn` workers with flat-value `memcpy` queues, LivingWorld-New stays **single-threaded deterministic for the 20 Hz tick** (currently `~0.315–0.405 ms` mean/p95 work MSPT on 2-bot movement — >100× headroom below the 50 ms budget) while reserving `thread_fn` workers for embarrassingly parallel off-tick workloads (chunk persistence, compression, terrain gen) and future independent-dimension ticking (Overworld / Nether / End).
- **CaffeineMC Lithium**: Demonstrates that vanilla-preserving micro-optimizations — eliminating redundant chunk lookups, caching immutable block properties/default state IDs, short-circuiting inactive AI/hopper/fluid checks — yield massive MSPT wins without breaking vanilla parity. LivingWorld-New already applies this philosophy (`blocks::default_state_id(id)` O(1) lookup replacing string compares, direct sampled-state random ticks, `pending_players` fast-path gate).
- **PaperMC Starlight**: Proves that pushing light levels directly to neighbors via a flat FIFO queue with a `currentLevel >= lightValue - 1` short-circuit and direction-origin skipping cuts block reads by 6×–44× and light reads by 7× vs. vanilla pre-1.20 pull-based recalculation, and that initializing skylight top-down using an opacity-0 bitset + heightmap avoids propagating through empty air sections. LivingWorld-New's `src/world/light/` (`incremental.goose`, `recompute_3x3.goose`) directly targets this push-based BFS model with `T[>..<]` scratch queues.
- **RelativityMC C2ME**: Demonstrates concurrent chunk generation, I/O, and loading decoupled from the main tick thread with strict thread-local RNG hygiene. This directly motivates moving LWR2/Anvil disk I/O and SteelMC/Nether/End chunk generation onto Goose `thread_fn` workers.
- **Minestom & Valence**: Minestom's lightweight in-memory chunk instances and Valence's Bevy ECS + data-extracted Rust codegen validate LivingWorld-New's **offline codegen pipeline** (`tools/codegen/gen_registries.py` → `src/native/data/*.c`), strict single-version targeting (no legacy multi-version bloat), and spatial BVH/grid acceleration.
- **Pumpkin**: Rust multi-threaded server targeting both Java `26.3` and Bedrock `26.60+`, reinforcing the viability of a native, GC-free cross-edition server with unified core mechanics and strict security/bounds validation on untrusted packets.
- **Dragonfly & CloudburstMC**: Dragonfly (Go) and CloudburstMC (Java `Protocol` + `Cloudburst` server) are the reference implementations for Bedrock Edition networking, NetherNet transport migration, `1.26.60+` (`2225`) protocol framing, and write-path allocation reduction (`CloudburstMC/Protocol` PR #357).
- **Cuberite**: Demonstrates that a native C++ Minecraft server achieves drastically lower RAM/CPU footprints than JVM servers (running even on embedded hardware) while illustrating the long-term maintenance cost of supporting many historical protocol versions — validating LivingWorld-New's **strict single-target version replacement policy**.

---

## 6. Authoritative Source Registry (Opened & Verified 2026-12-01)

Every source below was opened and read directly via `google:browse` on `2026-12-01`. *(Note: Valve Developer Community's wiki page `developer.valvesoftware.com/wiki/Source_Multiplayer_Networking` blocked automated browsing on 2026-12-01 and is therefore not cited as an opened source; Valve's official Steamworks Networking documentation, which was opened and references it, is cited below.)*

| # | Author / Project | Title & Scope | Exact URL | Date Opened | Concrete Architectural Decision Supported in LivingWorld-New |
| :-: | :--- | :--- | :--- | :--- | :--- |
| 1 | Robert Nystrom | *Game Programming Patterns: Data Locality* | https://gameprogrammingpatterns.com/data-locality.html | 2026-12-01 | Contiguous inline arrays (`u16[4096]`), packed active-entity iteration, hot/cold struct splitting, and avoiding virtual/pointer-chasing indirection in 20 Hz tick loops. |
| 2 | Jason Gregory | *Game Engine Architecture* (3rd/4th Ed. TOC & Subsystem Architecture) | https://www.gameenginebook.com/toc.html | 2026-12-01 | Strict layered startup/shutdown (`core` → `gameplay` → `world` → `entity` → `command` → `protocol` → `server`), custom memory pools, and built-in tick-phase profiling (`--bench-metrics`). |
| 3 | Richard Fabian | *Data-Oriented Design* (Online Book) | https://www.dataorienteddesign.com/dodbook/ | 2026-12-01 | Relational/SoA thinking for entity/component stores, existential processing (storing active subsets together instead of branching on booleans), and measure-analyze-implement-confirm optimization discipline. |
| 4 | Mike Acton | *Data-Oriented Design and C++* (CppCon 2014 Slides) | https://neil3d.github.io/assets/img/ecs/DOD-Cpp.pdf | 2026-12-01 | Solving the 90% L2 cache-miss problem by organizing data by access frequency, hoisting loop-invariant reads, avoiding low-entropy bool flags, and precomputing static LUTs offline (`tools/codegen/gen_registries.py`). |
| 5 | Gabriel Gambetta | *Fast-Paced Multiplayer (Part I): Client-Server Game Architecture* | https://www.gabrielgambetta.com/client-server-game-architecture.html | 2026-12-01 | Strictly server-authoritative simulation (`src/gameplay/`, `src/world/`, `src/entity/`): clients send intents/inputs, never authoritative health, inventory, or unchecked positions. |
| 6 | Gabriel Gambetta | *Fast-Paced Multiplayer (Part II): Client-Side Prediction & Server Reconciliation* | https://www.gabrielgambetta.com/client-side-prediction-server-reconciliation.html | 2026-12-01 | Server-authoritative movement validation (`src/gameplay/anticheat/`) and correction packets when client-predicted state diverges from server physics/collision. |
| 7 | Gabriel Gambetta | *Fast-Paced Multiplayer (Part III): Entity Interpolation* | https://www.gabrielgambetta.com/entity-interpolation.html | 2026-12-01 | Decoupled fixed server timestep (20 Hz) queuing client inputs and broadcasting quantized entity motion updates for smooth client-side interpolation across Java & Bedrock. |
| 8 | Glenn Fiedler | *Fix Your Timestep!* (Gaffer On Games) | https://gafferongames.com/post/fix_your_timestep/ | 2026-12-01 | Fixed 50 ms (`dt = 0.05 s`) simulation accumulator in `src/server/server_loop.goose` with bounded catch-up to prevent spiral-of-death under transient load spikes. |
| 9 | Glenn Fiedler | *What Every Programmer Needs To Know About Game Networking* | https://gafferongames.com/post/what_every_programmer_needs_to_know_about_game_networking/ | 2026-12-01 | Client-server topology (avoiding P2P lockstep's worst-lag bottleneck), late-join support, and authoritative server reconciliation over unreliable/lossy networks. |
| 10 | Valve Corporation | *Steam Networking (Steamworks Documentation)* | https://partner.steamgames.com/doc/features/multiplayer/networking | 2026-12-01 | Separation of connection/transport framing (`lw_net.c`, TCP for Java, UDP/NetherNet for Bedrock) from game-state messaging and DoS/malformed-packet hardening at the transport edge. |
| 11 | Boulanger, Kienzle, Verbrugge | *Comparing Interest Management Algorithms for Massively Multiplayer Games* (NetGames 2006) | https://www.comp.nus.edu.sg/~cs4344/0607s1/netgames06/s01Conf96_a32.pdf | 2026-12-01 | Tile/grid-based spatial partitioning (`src/entity/spatial.goose`) over $O(MN)$ pairwise checks so entity/observer broadcast CPU scales linearly with local density rather than total world population. |
| 12 | PaperMC / Folia | *Folia — Regionised Multithreading* | https://github.com/papermc/folia | 2026-12-01 | Explicit non-sharing thread-ownership boundaries: confirms why LivingWorld-New keeps single-threaded deterministic 20 Hz world ticking now and restricts future parallelism to disjoint dimensions or flat-message `thread_fn` workers. |
| 13 | CaffeineMC / Lithium | *Lithium — Vanilla-Preserving Optimization Mod* | https://github.com/CaffeineMC/lithium | 2026-12-01 | Strict vanilla-parity optimization rule: optimize lookups, caches, and early-out gates (`default_state_id`, direct chunk state reads) without altering vanilla mechanics or dropping required packets. |
| 14 | PaperMC / Starlight | *Starlight — Technical Details* | https://github.com/PaperMC/Starlight/blob/fabric/TECHNICAL_DETAILS.md | 2026-12-01 | Push-based BFS light propagation in `src/world/light/` with `currentLevel >= lightValue - 1` short-circuiting, skipping origin direction, and top-down skylight heightmap/opacity-0 bitset initialization. |
| 15 | RelativityMC / C2ME | *C2ME — Concurrent Chunk Management Engine* | https://github.com/RelativityMC/C2ME-neoforge | 2026-12-01 | Roadmap decision to offload chunk generation and LWR2/Anvil disk I/O to asynchronous worker threads while preserving deterministic per-chunk RNG hygiene. |
| 16 | Minestom | *Minestom — Lightweight Multithreaded Minecraft Server* | https://github.com/Minestom/Minestom | 2026-12-01 | Clean-room non-Mojang codebase architecture, code-generated registries, and zero legacy NMS baggage. |
| 17 | Valence | *Valence — Rust/Bevy ECS Minecraft Server Framework* | https://github.com/valence-rs/valence | 2026-12-01 | Single-version targeting (`26.3` / `26.66`, no multi-version bloat), offline data extraction into generated static code (`tools/codegen/gen_registries.py`), and fast spatial entity acceleration. |
| 18 | Pumpkin-MC | *Pumpkin — Rust Java & Bedrock Minecraft Server* | https://github.com/pumpkin-mc/pumpkin | 2026-12-01 | Native GC-free cross-edition server design targeting latest Java + Bedrock simultaneously with strict packet bounds/exploit hardening and modular crate/subsystem boundaries. |
| 19 | Dragonfly (`df-mc`) | *Dragonfly — Go Bedrock Edition Server* | https://github.com/df-mc/dragonfly | 2026-12-01 | Bedrock Edition server architecture patterns (block runtime ID mapping, async session I/O, clean separation of world state from Bedrock protocol encoding). |
| 20 | CloudburstMC | *CloudburstMC/Protocol & Cloudburst Server* | https://github.com/CloudburstMC/Protocol ; https://github.com/CloudburstMC/Cloudburst | 2026-12-01 | Bedrock Protocol `2225` (`1.26.60+`) NetherNet transport alignment, zero/low-allocation write-path packet encoding, and code-generated block/protocol registries. |
| 21 | Cuberite | *Cuberite — Lightweight C++ Minecraft Server* | https://github.com/cuberite/cuberite | 2026-12-01 | Native compiled server footprint advantages and cautionary evidence against carrying multi-version protocol layers (reinforcing LivingWorld-New's clean single-target replacement policy). |
| 22 | Wouter van Oortmerssen / Goose | *The Goose Programming Language (Overview & Benchmarks)* | https://aardappel.github.io/goose/ | 2026-12-01 | Zero-malloc/zero-GC data-stack memory model, inline packed structs, narrow relative links, and whole-program C compilation. |
| 23 | Goose Docs | *Goose, by example (Tutorial incl. §18 Limitations)* | https://aardappel.github.io/goose/docs/tutorial.html | 2026-12-01 | Array family selection (`T[k]`, `T[..k]`, `T[>..]`, `T[>..<]`), non-recursive scratch discipline, no escaping closures/vtables, and explicit `copy()` semantics. |
| 24 | Goose Docs | *Root Structs: State with Independent Storage* | https://aardappel.github.io/goose/docs/design/root_structs.html | 2026-12-01 | Structuring multi-array subsystems as `root struct` owners passed by reference, adopting `slot_pool<T>`/`slice_pool<T>` over deprecated `reusable`, and honoring v1 non-nesting/worker rules. |
| 25 | Goose Docs | *The Goose Language Reference (§15 Index Types, `checkfree fn`, §22 Threads)* | https://aardappel.github.io/goose/docs/reference.html | 2026-12-01 | Adopting `uN in a` index types + `checkfree fn` + `simd fn` for zero-bounds-check 20 Hz hot kernels and share-nothing `thread_fn` + typed queues for async I/O workers. |
| 26 | Goose Docs | *The Goose Standard Library* | https://aardappel.github.io/goose/docs/stdlib.html | 2026-12-01 | Zero-copy `binary::Reader` / `subreader` for packet/file parsing, `dictionary<K,V>` with slice keys, `heap_push`/`heap_pop` for A* pathfinding, and `os::trim_memory()` after bulk loads. |

---

## 7. Concrete Refactoring & Optimization Roadmap

Grounded in `docs/PERF_LOG.md` (where 2-bot movement currently achieves `mean 0.315 ms`, `p50 0.297 ms`, `p95 0.422 ms` work MSPT, with input + random ticks accounting for ~70.5% of baseline work) and `docs/DECISIONS.md`, the following prioritized roadmap guides Phase 4+ engineering without breaking the Hard DAG or vanilla parity:

### Priority 1 — Zero-Allocation Hot Paths & `checkfree fn` Kernels (Short-Term, High ROI)
- **Audit & Eliminate Per-Tick Bounds Checks (`--bce-lines` + `checkfree fn`)**: Run `goose check --bce-lines` on `src/world/light/incremental.goose`, `src/world/randomticks/tick.goose`, `src/entity/pathfind/astar.goose`, `src/entity/spatial.goose`, and `src/protocol/codec.goose`. Hoist slice length `assert`s outside inner loops and mark pure inner kernels `checkfree fn` (and `simd fn` for byte-stream/nibble loops under clang).
- **Reusable Scratch Buffers Across Packet & Tick Phases**: Standardize a single `root struct ScratchPools` owned in `server_loop.goose` (passed by reference to tick phases and protocol encoders) containing `u8[>..<]` packet builders, BFS coordinate queues, and entity-query result buffers, `clear()`ed at phase boundaries to keep data-stack footprints flat.
- **Complete `slot_pool<T>` + Generation-Handle Migration**: Ensure all dynamic entity collections (mobs, drops, projectiles, falling blocks) use `slot_pool<T>` with explicit `u32` generation tags instead of raw grow-only arrays with tombstones, eliminating sparse-scan overhead and ABA stale-reference bugs.

### Priority 2 — Spatial Interest Management & Broadcast Batching (Medium-Term, Player-Count Scaling)
- **Chunk-Scoped Observer Sets (NetGames 2006 / Minestom / Valence)**: Replace $O(P)$ all-player scans during block changes, entity motion, and sound/damage fan-out with per-chunk observer bitsets/lists maintained by `src/entity/spatial.goose`. This directly addresses the observer-distance & all-play recipient tracking items noted in `docs/DECISIONS.md` (2026-11-29).
- **Pre-Encoded Broadcast Packet Coalescing**: For high-fanout events (entity movement, block updates, shared chunk data), encode once per edition (`java` / `bedrock`) into a reusable `u8[>..]` scratch buffer and bulk-append to each subscribed peer's outbound buffer, extending the bulk-append optimization started in `docs/PERF_LOG.md` (2026-11-30).
- **Hot/Cold Split on `Mob` and `Player` Structs**: Separate 20 Hz hot fields (position, velocity, AABB, flags, chunk cell, health/air) from cold fields (advancements, recipe book, persistence metadata, villager offers) so entity ticks touch fewer 64-byte cache lines per entity.

### Priority 3 — Starlight-Class Lighting & Sub-Chunk Optimization (Medium-Term, World Scaling)
- **Opacity-0 Bitset & Heightmap Skylight Fast-Path**: Add a per-section 4096-bit (`u64[64]`) opacity-0 bitset maintained on block mutations so `src/world/light/` initializes skylight top-down without reading block states for air/transparent columns, and short-circuits empty sections (per Starlight `TECHNICAL_DETAILS.md`).
- **Per-Section Non-Air & Random-Tickable Counters**: Maintain `non_air_count: u16` and `random_tick_count: u16` per 16×16×16 chunk section so empty or inert sections are skipped in $O(1)$ during random-tick passes and chunk serialization.

### Priority 4 — Off-Tick Share-Nothing Workers (Long-Term, Multi-Core Scaling)
- **Async Persistence & Compression (`thread_fn`)**: Offload LWR2 v6 / Anvil `.mca` region serialization, zlib/deflate compression, and disk writes (`os::write_file_atomic`) to Goose `thread_fn` workers communicating via flat-value `qput`/`qget` queues — keeping disk I/O latency completely off the 50 ms tick loop.
- **Async Chunk Generation Pipeline (C2ME Model)**: Dispatch ungenerated chunk coordinates `(dim, cx, cz, seed)` to a `thread_fn` worker pool that returns flat `ChunkPayload` structs (`u16[4096]` sections + biome arrays) via `qput`, with the main tick thread committing finished chunks into `World` deterministically.
- **Per-Dimension Parallelism (Future)**: Because Overworld, Nether, and End share no block state except discrete portal transfers, each dimension can eventually run in its own `thread_fn` worker communicating cross-dimension entity transfers as flat messages — achieving Folia-like multi-core scaling while remaining 100% faithful to Goose's share-nothing concurrency model.

### Priority 5 — Module Hygiene & Verification Gates
- **Submodule Splitting**: Keep large files (`src/protocol/bedrock/play_blocks.goose`, `src/protocol/java/play_actions.goose`, `src/protocol/java/transport.goose`, `src/world/interact/functional.goose`) under cohesive submodule boundaries as features grow, enforcing [`docs/standards/02-architecture-and-code-design.md`](standards/02-architecture-and-code-design.md) (§8 DAG rules and §12 file geometry).
- **Symbol-Attributed Profiling & Strict Benchmark Gate**: Add symbol-preserving release-with-debug-info profiling builds to complement `--bench-metrics` phase telemetry, enabling function-level attribution before any speculative optimization and closing the 5% regression gate tracked in `docs/PERF_LOG.md`.
