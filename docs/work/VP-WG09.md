# VP-WG09 — Terrain, Dimension & Superflat Parity Audit

- **Work Package**: `VP-WG09` (Agent `WG09`)
- **Owned Paths**: `src/world/terrain*`, `src/world/dimension.goose`, `docs/work/VP-WG09.md`
- **Build/Run Constraint**: Static code audit + surgical fixes only (no `goose build`, `goose run`, or `server.jar`).

---

## 1. Superflat Generation Audit & Root-Cause Trace for `Y=64` in Difftest

### Verified Correct in Owned Terrain Paths
- **`src/world/terrain/biomes.goose:10-11`**: `SUPERFLAT_GROUND_Y = -61` and `SUPERFLAT_SPAWN_Y = -60` match Vanilla Java `26.3` Classic Flat (`minecraft:flat`).
- **`src/world/terrain/overworld.goose:244-263` (`generate_superflat`)**: Generates exact Vanilla Classic Flat layers:
  - `Y = -64` (`chunk::MIN_Y`): `blocks::BEDROCK` (`overworld.goose:252`)
  - `Y = -63` (`chunk::MIN_Y + 1`): `blocks::DIRT` (`overworld.goose:253`)
  - `Y = -62` (`chunk::MIN_Y + 2`): `blocks::DIRT` (`overworld.goose:254`)
  - `Y = -61` (`SUPERFLAT_GROUND_Y`): `blocks::GRASS_BLOCK` (`overworld.goose:255`)
  - Biome `BIOME_PLAINS` (`overworld.goose:258`) and heightmap recomputation (`overworld.goose:259`).
- **`src/world/dimension.goose:43-49, 139-141`**: `DimensionSpec` vertical/scale specs match Vanilla `26.3` (Overworld `-64..319` scale `1.0`, Nether `0..127` scale `8.0`, End `0..255` scale `1.0`, End spawn platform `(100.5, 49.0, 0.5)`).

### Verified Discrepancies Found

#### A. Owned Paths (Fixed in this WP)
1. **`src/world/dimension.goose:79-81` (`portal_transition`)**: Overworld portal return clamped `if ty < 64.0 { ty = 64.0; }`, contradicting Overworld's `[-64..319]` range (`dimension.goose:45`). Returning from Nether to Superflat (`Y=-60`) or underground Overworld (`Y < 64`) forced `ty = 64.0` (124 blocks in mid-air on Superflat) and lacked an upper Overworld bound (`max_y - 1 = 318.0`).
2. **`src/world/terrain/overworld.goose:244-247, 451-454` (`generate_superflat`, `generate_overworld`)**: Unlike `generate_nether` (`dimensions.goose:20`, `c.dim = -1`) and `generate_end` (`c.dim = 1`), neither function explicitly set `c.dim = 0`, risking stale `dim` metadata if a recycled `Chunk` struct from another dimension is passed in.

#### B. Outside Owned Paths (Why Difftest Can Observe LivingWorld at `Y=64`)
1. **`tools/difftest/difftest.py:238, 494-509`**: `Java263Bot` initializes `self.pos = [0.0, 64.0, 0.0]` and catches `except Exception: pass` when unpacking `PlayerPosition` (`0x49` / `73`); any unpack failure or pre-sync snapshot reports `Y=64.0`.
2. **`config/config.yml:22`, `src/core/config/types.goose:29, 32`, `src/world/world/types.goose:89, 115`**: Default `world_type` is `"overworld"` and default `spawn_y` is `64.0`. `w.is_superflat = cfg.world_type == "superflat"` (`world/types.goose:115`) requires the exact lowercase string `"superflat"` (does not match `"flat"` / `"minecraft:flat"`). When difftest connects to a pre-launched server using `config/config.yml` (`world.type: overworld`) rather than `_prepare_lw_workdir()`, LivingWorld runs Overworld and spawns at `Y >= 64`.
3. **`src/world/world/types.goose:89` vs `src/server/server.goose:129-131`**: `server.goose:130` updates `rt.cfg.world.spawn_y = terrain::SUPERFLAT_SPAWN_Y`, leaving `w.spawn_y = 64.0` until `world::find_safe_spawn(w)` (`world/blocks.goose:694-699`) runs.
4. **`src/protocol/java/handshake.goose:487-493`**: When `w.persistence_on` is `true`, `player_persistence::load_player_by_uuid` runs *after* `find_safe_spawn(w)` and can overwrite a fresh Superflat `sy = -60.0` with a persisted Overworld `Y ≈ 64` from an earlier run in the same `worlds/playerdata` directory.

---

## 2. Fixes Made

- **`src/world/dimension.goose:6, 76-85`**: Replaced hardcoded Overworld `if ty < 64.0 { ty = 64.0; }` clamp in `portal_transition` with spec-derived Overworld bounds `[to_spec.min_y + 1 .. to_spec.min_y + to_spec.height - 2]` (`[-63.0..318.0]`), preserving Nether `[34.0..120.0]` and End `(100.5, 49.0, 0.5)` behavior.
- **`src/world/terrain/overworld.goose:245, 452`**: Explicitly set `c.dim = 0;` at the start of `generate_superflat` and `generate_overworld` for parity with `generate_nether` and `generate_end`.

---

## 3. Verification Needs (Deferred to Build/Test Gate)

Because `goose build`, `goose run`, and `server.jar` are prohibited in this WP, the integration gate must run:
1. `goose test tests/test_world.goose tests/test_area03_worldgen.goose tests/test_area12_ws2_portals.goose` to verify `portal_transition` (Nether/Overworld/End) and `generate_superflat` (`Y=-64..-61`, `c.dim == 0`).
2. Add a regression assertion in `tests/test_area03_worldgen.goose` or `tests/test_area12_ws2_portals.goose` confirming `dimension::portal_transition(Nether, Overworld, 0.0, -60.0, 0.0)` returns `ty == -60.0` (not `64.0`) and clamps `ty < -63.0` to `-63.0` / `ty > 318.0` to `318.0`.
3. Coordinate with non-owned WP owners on `src/world/world/types.goose:115` (accept `"flat"`/`"minecraft:flat"` alias + initialize `w.spawn_y = terrain::SUPERFLAT_SPAWN_Y` when `is_superflat`) and `tools/difftest/difftest.py` (ensure `--lw-bin` / fresh `work_dir` is used and log any `0x49` unpack exceptions instead of silently keeping default `self.pos = [0.0, 64.0, 0.0]`).
