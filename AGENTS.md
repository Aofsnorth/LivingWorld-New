# LivingWorld-New — Agent Guidelines

Cross-edition Minecraft server written in [Goose](https://aardappel.github.io/goose/) (compiles to C/native; no heap allocator, no GC). Targets **Java Edition `26.3` (Protocol `777`)** and **Bedrock Edition `26.66` (Protocol `2225`)** exclusively.

## 1. Verification Commands (Run Before Every Commit)

Run all five checks with zero errors before committing:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld.exe livingworld.goose   # -o livingworld on Linux/macOS
```

- Entrypoints: `livingworld.goose` (CLI), `src/lw.goose` (package root), `tests/run_tests.goose` (test runner).
- Keep all tests under `tests/`; never place test entrypoints inside `src/`.

## 2. Architecture Boundaries (Hard Rules)

Maintain a strict acyclic dependency graph (DAG) across `src/`:

- `core`, `plugin` → no internal imports
- `gameplay` → `core`
- `world` → `core`, `gameplay`
- `entity` → `core`, `gameplay`, `world`
- `command` → `core`, `gameplay`, `world`, `entity`
- `protocol` → `core`, `gameplay`, `world`, `entity`, `command`
- `server` → all layers above

- **Edition isolation**: Domain layers (`core`, `gameplay`, `world`, `entity`, `command`, `plugin`) MUST NEVER import `src/protocol/*`. Wire formats, packet IDs, RakNet framing, and palette conversions belong exclusively in `src/protocol/`.
- **Native C boundary (`src/native/`)**: Keep OS primitives absent from Goose stdlib (sockets, signals, crypto/deflate/CRC32, SteelMC loader) in `src/native/`, and generated static LUTs in `src/native/data/` (never hand-edit generated LUT files). Declare C sources with package-relative paths in `src/lw.build` (no `../` escapes). Validate all buffer lengths in `src/core/net.goose`; never expose raw pointers to gameplay code.

## 3. Goose Memory & Performance Rules

Goose has **no `malloc`/`free` and no garbage collector**; dynamic data lives on compiler-managed data stacks.

- Prefer fixed-capacity inline arrays (`u8[..64]`, `u16[4096]`) inside structs for contiguous, cache-friendly storage.
- Use `root struct` for subsystems owning multiple growable arrays (`T[>..]`, `T[>..<]`) and `slot_pool<T>` / `slice_pool` for stable-index entity storage.
- Keep hot paths (20 Hz tick loop, chunk/lighting, A* pathfinding, spatial grid, packet codecs) allocation-free by reusing `clear()`ed scratch buffers (`u8[>..<]`) and passing `const u8[:]` slices.
- Never allow unbounded data-stack growth in loops: keep per-tick/per-packet buffers in inner scopes or `clear()` them each tick.

## 4. Scoped Safety Checks

- **When editing `src/protocol/`**: Validate all buffer bounds, VarInt lengths, and NBT nesting so malformed client packets never panic/abort; keep Java (`777`) and Bedrock (`2225`) chunk/block/entity sync consistent.
- **When editing `src/world/` or `src/gameplay/`**: Preserve determinism in terrain generation, combat formulas, XP curves, and RBAC permission checks.

## 5. Git, Commit & Local-File Discipline

- **Conventional Commits 1.0.0**: Use `<type>(<scope>): <imperative summary>` (`<= 72` chars). Allowed types: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`. Never use vague messages (`wip`, `update`, `fix bug`).
- **Atomic commits**: One cohesive logical change per commit, verified against Section 1 and GitHub Actions CI (`ubuntu-latest` and `windows-latest`).
- **Never commit**: Compiled binaries (`livingworld`, `livingworld.exe`, `*.o`, `*.obj`, generated `*.c`), `worlds/` saves, secrets/tokens, or local user overrides in `config/config.yml`.
- **Keep docs in sync**: Update `README.md` only when protocols, CLI flags, config keys, or public behavior change.
