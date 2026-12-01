# LivingWorld-New — Agent Rules & Repository Architecture

This rulebook governs all contributions to **LivingWorld-New**, a cross-edition Minecraft server written in [Goose](https://aardappel.github.io/goose/) (compiles to C/native; zero heap allocator, zero GC).

- **Exclusive Targets**: **Minecraft: Java Edition `26.3` ("Wilderness Bound", Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`)** and **Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)**. Official BDS 1.26.66.1 reports NetherNet-only transport; LivingWorld's RakNet v11 path is not BDS parity. No multi-version compatibility layers.
- Keep this file concise (`< 13.5 KB`) so it is never truncated in agent context.

---

## 1. Pre-Commit Verification Gate (Mandatory)

Run all five commands with **zero errors and zero warnings** before every commit:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld.exe livingworld.goose   # -o livingworld on Linux/macOS
```

- Entrypoints: `livingworld.goose` (CLI), `src/lw.goose` (package root), `tests/run_tests.goose` (master test runner).
- Keep all test entrypoints under `tests/`; never place test entrypoints inside `src/`.

---

## 2. Repository Architecture & Acyclic Dependency Graph (Hard DAG)

Maintain a strict acyclic dependency graph across `src/`:

- `src/core/*`, `src/plugin/*` → no internal imports
- `src/gameplay/*` → `core`
- `src/world/*` → `core`, `gameplay`
- `src/entity/*` → `core`, `gameplay`, `world`
- `src/command/*` → `core`, `gameplay`, `world`, `entity`
- `src/protocol/*` → `core`, `plugin`, `gameplay`, `world`, `entity`, `command`
- `src/server/*` → all layers above

### Module Map
- **`src/core/`**: Version matrix (`version.goose`), YAML/env config (`config/*`), logging (`logging.goose`), access lists (`access.goose`), sockets (`net.goose`), auth & crypto (`auth/*`).
- **`src/gameplay/`**: Canonical block/item tables (`blocks.goose`, `item.goose`), configurable `mechanics.mode` (`java` 1.9+ tool attack cooldown vs `bedrock` combat/damage/regen rules; strict oracle parity unverified) & XP/enchanting/loot (`combat.goose`, `experience.goose`, `enchant.goose`, `loot.goose`), containers, structure/temple chest loot & workstations (`container/*`: chests, furnaces, hoppers, enchanting, anvil, grindstone, smithing, brewing, beacon), crafting & crafter (`crafting/*`), RBAC permissions (`permission/*`), anti-cheat (`anticheat/*`).
- **`src/world/`**: World state & 20 Hz tick (`world.goose`), chunks, biomes, SteelMC native Overworld (`worldgen=steelmc-native`, strict oracle parity unverified) & upgraded Nether (5 biomes, huge fungi, ancient debris, fortresses) / End (10 obsidian pillars, exit fountain, outer islands, chorus plants, End Cities) generators (`chunk.goose`, `terrain.goose`, `dimension.goose`), cross-chunk BFS light (`light.goose`), fluids (`fluid.goose`), random ticks (`randomticks.goose`), block cracking (`crack.goose`), redstone, pressure plates & pistons (`redstone.goose`), interactive blocks (`interact/dripleaf.goose`, `interact/functional.goose`: big dripleaf, doors/trapdoors/fence gates/bells & functional blocks), smooth weather (`weather.goose`), LWR2 v6 paletted + DataVersion `5023` persistence & Anvil conversion (`persistence.goose`, `convert.goose`).
- **`src/entity/`**: Players (`player/*`), vehicles (`boat.goose`, `vehicle/minecart.goose`), mobs & AI (`mob/*`, `mobspawn.goose`, `villager.goose`, `raid.goose`, `piglin.goose`, `boss.goose`), 3D A* pathfinding (`pathfind/*`), spatial hash grid (`spatial.goose`), item drops (`drops/*`), falling blocks (`falling.goose`), projectiles & explosions (`combat_sim/*`), footstep/block/mob sounds, particles & maps (`sound.goose`, `sound/*`).
- **`src/command/`**: Command registry, parser, target selectors (`@p/@a/@r/@s/@e`), gamerules, advancements, recipe book, player/world/admin dispatch (`command/*`).
- **`src/protocol/`**: Wire codecs (`codec.goose`, `nbt.goose`), Java `26.3`/`777` (`java/*` incl. `play_actions_quickmove.goose`, `java_packets/*`, `java_registries.goose`), Bedrock `26.66`/`2225` (`bedrock/*`, `bedrock_packets/*`), Java↔Bedrock LUTs (`blockconv.goose`), cross-edition relay (`crossplay.goose`), SkinBridge (`skinbridge.goose`), Unified Resource Pack System (`resourcepack.goose`: Java HTTP URL + SHA-1 push & Bedrock STORED ZIP/`.zip`/`.mcpack` Protocol `2225` Cereal serving for external packs; historical HUD UUID quarantined).
- **`src/server/`**: Server runtime loop (`server.goose`), TUI (`tui.goose`).
- **`src/native/`**: OS/crypto/SteelMC C shims (`lw_net.c`, `lw_crypto.c`, `lw_steel_bridge.c`) and generated static LUTs (`src/native/data/`). **Never hand-edit generated LUTs** — regenerate via `tools/gen_registries.py`.
- **`packs/`**: Optional external resource packs. Keep empty for the current user configuration; historical v1.0.4/v1.0.5 HUD packs must not be installed.

### Hard Boundary Rules
- **Edition isolation**: Domain layers (`core`, `gameplay`, `world`, `entity`, `command`, `plugin`) MUST NEVER import `src/protocol/*`. Wire formats, packet IDs, RakNet framing, and palette conversions belong exclusively in `src/protocol/`.
- **Native C boundary**: Declare C sources with package-relative paths in `src/lw.build` (no `../` escapes). Validate all buffer lengths in `src/core/net.goose`; never expose raw pointers to gameplay code.

---

## 3. Goose Memory Model & Verified Compiler Idioms

Goose has **no `malloc`/`free`, no GC, and no destructors**. All data lives on the call stack, static data, or compiler-managed **data stacks**.

### Data-Stack & Hot-Path Rules
- Prefer fixed-capacity inline arrays (`u8[..64]`, `u16[4096]`) inside structs for contiguous, cache-friendly storage.
- Use `root struct` for subsystems owning multiple growable arrays (`T[>..]`, `T[>..<]`) and `slot_pool<T>` / `slice_pool` for stable-index entity storage.
- Keep 20 Hz hot paths (tick loop, chunk/lighting, A* pathfinding, spatial grid, packet codecs) allocation-free by reusing `clear()`ed scratch buffers (`u8[>..<]`) and passing `const u8[:]` slices.
- Never allow unbounded data-stack growth in loops: keep per-tick/per-packet buffers in inner scopes or `clear()` them each tick.

### Verified Goose Compiler Idioms (Anti-Hallucination)
- **Zero integer suffixes or `usize`/`isize`**: `1u64`, `0xFFu32`, `usize`, and `isize` do not exist. Slice `.len` and indexing use `i64` or `u64`.
- **References & copying**: Fixed-size values copy on `=` and `for x in xs`. Use `for &x in xs` to mutate in place without copying; use `.=` to bind/rebind a reference.
- **Arithmetic**: No implicit cross-width promotion. Signed overflow aborts in `--debug` builds; `%` is Euclidean (`-7 % 3 == 2`). Narrowing requires `as` (checked) or `as!` (unchecked). Prefer `min(a, b)` / `max(a, b)` from `std`.
- **Slice caret (`^k`)**: Valid only in slice bounds (`s[..^1]`). Single-element end indexing uses `s[s.len - 1]`.
- **`print` spacing**: `print(a, b)` concatenates without spaces; pass explicit `" "` separators.

---

## 4. Code Hygiene, File Geometry & Zero-Hardcoding Rules

- **Zero magic numbers / hardcoded IDs**: Never hardcode raw block state IDs, item IDs, protocol numbers, or packet IDs in logic. Always reference named constants (`blocks::*`, `item::*`, `version::current()`, `java_packets::*`, `bedrock_packets::*`, `blockconv::*`).
- **Single source of truth**: Generated registry tables (`src/native/data/lw_block_table_26_3.c`, `lw_java_26_3_sync.c`, `lw_bedrock_26_66_data.c`) must come from `tools/gen_registries.py` against official Java `26.3` / Bedrock `1.26.66` data.
- **File & function geometry**:
  - Keep files focused by responsibility; split large modules into cohesive submodules under `<subsystem>/` (e.g., `src/protocol/java/*`, `src/gameplay/container/*`) rather than monolithic files.
  - Keep functions cohesive and scannable; extract pure helpers when a function grows overly long or deeply nested.
  - Keep lines readable (`<= 120` chars where practical) and always pass `goose format --check`.
- **Bounds & determinism safety**:
  - In `src/protocol/`: validate every VarInt length, buffer offset, string cap, and NBT nesting depth so malformed client packets never panic or abort; keep Java (`777`) and Bedrock (`2225`) sync consistent.
  - In `src/world/` and `src/gameplay/`: preserve determinism in terrain generation, combat formulas, XP curves, loot tables, and RBAC permission checks.

---

## 5. Git, Commit & Local-File Discipline

- **Conventional Commits 1.0.0**: `<type>(<scope>): <imperative summary>` (`<= 72` chars). Allowed types: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`. Never use vague messages (`wip`, `update`, `fix bug`).
- **Atomic commits**: One cohesive logical change per commit, verified against Section 1 and GitHub Actions CI (`ubuntu-latest` and `windows-latest`). No force-push. Never weaken or delete tests.
- **Never commit**: Compiled binaries (`livingworld`, `livingworld.exe`, `*.o`, `*.obj`, generated `*.c`), `worlds/` saves, `.cache/`, Mojang jars/assets, secrets/tokens, or local overrides in `config/config.yml`.
- **Keep docs in sync**: Update `docs/PARITY.md`, `docs/DECISIONS.md`, `docs/BLOCKERS.md`, and `README.md` whenever protocols, parity status, architectural decisions, CLI flags, or config keys change.
