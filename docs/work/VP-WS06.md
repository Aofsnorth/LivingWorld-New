# VP-WS06: World Persistence, DataVersion 5023 & Chunk Ticket Audit

- **Agent**: WS06 (`sub_34`)
- **Date**: 2026-12-06
- **Owned paths**: `src/world/persistence.goose`, `src/world/persistence/chunks.goose`, `src/world/persistence/meta.goose`, `src/world/persistence/tickets.goose`, `src/world/persistence_upgrade.goose`, `docs/work/VP-WS06.md`
- **Target parity**: Vanilla Java 26.3 (`DataVersion 5023`)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Fixes Applied

### Non-mutating pre-validation & biome bitmask checks in `src/world/persistence/chunks.goose`
- **Bug**: `decode_chunk_v5_checked` (line 117) and `decode_chunk_v6_checked` (line 322) called `chunk::clear_blocks(c)` *before* validating block section byte lengths, v6 mode bytes, v6 palette indices, and biome section lengths — violating the module's own docstring invariant (`chunks.goose:6`) and leaving `c` wiped/partially mutated whenever decoding failed on a truncated or corrupt payload.
- **Bug**: Neither v5 nor v6 rejected reserved upper bits `(biome_mask >> 24) != 0`, unlike `sec_mask >> 24`.
- **Fix**: Added zero-allocation pre-validation passes in both `decode_chunk_v5_checked` and `decode_chunk_v6_checked` before `chunk::clear_blocks(c)` that verify all block section lengths, v6 mode values, v6 palette bounds (`pi < pal_len`), `(biome_mask >> 24) == 0`, and all biome section lengths while preserving the exact existing error strings.

## 2. Verified Findings & Remaining Parity Gaps

### 2.1 Chunk & Region Serialization (`src/world/persistence/chunks.goose`)
- **Good (crash-safety)**: `save_region_chunk` and `save_region_chunks_batch` use `write_file_atomic`, fail closed on transient `read_file` errors of existing region files, and quarantine corrupt region files to `<dim_dir>/region/quarantine/<ns>.r.<rx>.<rz>.lwr.bad`.
- **Architectural gap (non-Anvil format)**: Uses custom `LWR2` binary region format (`r.<rx>.<rz>.lwr`, 1024 slots, zlib v5/v6) rather than Vanilla Anvil `.mca` (4 KiB sector table + timestamp table + NBT compound containing `DataVersion: 5023`, `Status`, `sections`, `block_entities`, `block_ticks`, `fluid_ticks`, `Heightmaps`, `structures`).
- **Missing round-trip payload data**: v5/v6 store only 24 sections of blocks + 64 biome cells (`u8`, truncated via `& 0xFF` on decode). They do **not** persist block entities, entities, scheduled block/fluid ticks, saved light arrays (`light_dirty = true` always recomputes on load), or a per-chunk `DataVersion` field.
- **Minor decoder leniency**: `1..3` trailing partial bytes between the end of block sections and optional `biome_mask` are silently ignored because biome parsing is gated on `pos + 4 <= raw.len` (kept compatible in this minimal fix).

### 2.2 Level Metadata (`src/world/persistence/meta.goose`)
- **Non-Vanilla container**: Persists custom `level.json` instead of gzipped NBT `level.dat`. Stores `dataVersion: 5023`, `minecraftVersion: "26.3"`, `versionHistory`, `raining`, `thundering`, `dayTime`, and `seed` (omits `seed` when `0`, defaulting back to `0` on load).
- **Missing `level.dat` fields (`meta.goose:64-65`)**: Does not persist `gameTime`, `spawnX/Y/Z`, `difficulty`, `hardcore`, `gameRules`, `rainTime`, `thunderTime`, `clearWeatherTime`, `wanderingTrader`, `worldBorder`, or `dragonFight`.
- **Negative `dayTime` rejected (`meta.goose:249`)**: `dt_val >= 0` rejects negative `dayTime` (falling back to `6000`), dropping Vanilla's negative `DayTime` convention for frozen daylight cycles.
- **Unchecked legacy upgrade write (`meta.goose:266`)**: `load_level_meta` calls `let _ = save_level_meta(path, m);` ignoring write errors and without retaining a pre-upgrade backup.
- **Naive JSON scanning (`meta.goose:101, 193`)**: `meta_find_json_key_pos` matches literal `"\"<key>\":"` (breaks if whitespace precedes `:` or the same substring occurs inside a string value), and `extract_json_array` stops at the first `]` without respecting escaped quotes/strings.

### 2.3 Chunk Tickets (`src/world/persistence/tickets.goose`)
- **Good**: Ticket level bands match Vanilla Java (`<= 31` `EntityTicking`, `32` `BlockTicking`, `33` `Border`, `>= 34` `Inaccessible`), `Portal` TTL = `300`, `Unknown` TTL = `1`.
- **Simulation vs view distance coupling (`tickets.goose:74`)**: `player_ticket_level(sim_distance)` clamps `[2..32]` and returns `33 - clamped`, putting `Border` (`33`) at `sim_distance` and `EntityTicking` (`31`) at `sim_distance - 2`. Vanilla separates view/load tickets from simulation tickets (`EntityTicking` out to `simulation_distance`).
- **Missing Java 26.3 ticket kinds (`tickets.goose:25-33`)**: Defines `Start, Dragon, Player, Forced, Light, Portal, Unknown`; lacks `EnderPearl`, `PlayerSpawn`, `PlayerSimulation`, `PlayerLoading`, `PostTeleport`.
- **No disk persistence**: `FORCED` chunks (`chunks.dat`) and `ender_pearl` tickets are not saved across server restarts.
- **Level update semantics (`tickets.goose:82`)**: `ticket_add_dim` refreshes TTL on matching ticket and lowers level (`if level < t.level`), never raising an existing ticket's level.

### 2.4 DataVersion 5023 Upgrade Policy (`src/world/persistence_upgrade.goose`)
- **Good**: Fail-closed `DataVersion 5023` policy (`[1451..5022]` `UpgradeOneWay`, `< 1451` `RefuseTooOld`, `> 5023` `RefuseFuture`), overflow-safe `i64` parsing, UUID `[I; a,b,c,d]` BE round-trip, and legacy `UUIDMost`/`UUIDLeast` upgrade.
- **Direct validator lower-bound gap (`persistence_upgrade.goose:206+`)**: `validate_entity_persist` and `validate_block_entity_persist` check `data_version <= 5023` (and `y` in `[-2048, 2048]`) but do not reject `data_version < 1451` when called directly outside the `upgrade_*_one_way` entry points.
- **Upgrade parser inconsistency (`persistence_upgrade.goose:291, 396-416`)**: `find_json_key_pos` uses the same naive `"\"<key>\":"` scan, and `upgrade_level_meta_json` uses `extract_bool_field` without delimiter checks and silently falls back on corrupt `seed`/`dayTime`/`raining`/`thundering` (whereas `meta.goose::load_level_meta` fails closed).

## 3. Recommended Follow-Up & Verification

- Build and run persistence unit tests after integration:
  - Test that truncated v5/v6 chunk payloads, invalid v6 modes, out-of-bounds v6 palette indices, and `(biome_mask >> 24) != 0` return `false` **without clearing existing blocks/biomes** in `Chunk`.
- Track architectural parity items (Anvil `.mca` import/export, block-entity/entity/tick serialization, `level.dat` fields, `chunks.dat` forced-ticket persistence) in follow-up world-storage WPs.
