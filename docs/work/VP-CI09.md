# VP-CI09: Vanilla Java 26.3 Experience Parity Audit

**Scope**: `src/gameplay/experience.goose`  
**Status**: Audited; report written. (`goose build` / `goose run` / `server.jar` not executed per rules.)

---

## 1. Audit Findings (`src/gameplay/experience.goose`)

### A. XP Level Curve (0–15, 16–30, 31+) — **PARITY MATCH**
- `xp_to_next_level(level)` (`src/gameplay/experience.goose:56-62`):
  - `level <= 15`: `2 * level + 7` (L0 = 7, L15 = 37).
  - `16 <= level <= 30`: `5 * level - 38` (L16 = 42, L30 = 112).
  - `level >= 31`: `9 * level - 158` (L31 = 121, L40 = 202), clamped to `MAX_XP_I32`.
- `total_xp_for_level_i64(level)` (`src/gameplay/experience.goose:64-70`):
  - `0..16`: `L^2 + 6L` (L16 = 352).
  - `17..31`: `(5L^2 - 81L + 720) / 2` (L30 = 1395, L31 = 1507).
  - `32..MAX_LEVEL_I32 (21863)`: `(9L^2 - 325L + 4440) / 2` (L21863 = 2147407943 <= `MAX_XP_I32`).
- `add_points(s, delta)` (`src/gameplay/experience.goose:105-130`) matches Vanilla `Player.giveExperiencePoints(int)` progress carry-over and `total_xp` clamping (`[0, MAX_XP_I32]`).
- Minor note: `restore_state` (`src/gameplay/experience.goose:166`) clamps `clamped_level` to `100000` rather than `MAX_LEVEL_I32` (`21863`), though `total_xp_for_level` safely caps the resulting `total_xp` at `MAX_XP_I32`.

### B. Orb Splitting & Merging — **SPLITTING MATCH / MERGING OUT OF OWNED PATHS**
- `ORB_THRESHOLDS` (`src/gameplay/experience.goose:12`): `[2477, 1237, 617, 307, 149, 73, 37, 17, 7, 3, 1]` matches Vanilla `ExperienceOrb.getExperienceValue(int)`.
- `round_to_orb_size` (`23-28`), `split_into_orbs` (`30-40`), and `count_orbs` (`42-54`) greedily partition `total` into vanilla orb sizes summing to `total`.
- **Out-of-scope note**: Orb entity merging is not implemented in `src/gameplay/experience.goose`; it lives in `src/entity/drops/store.goose:309-320` and `src/entity/drops/physics.goose:430-432` (not owned by CI09; `physics.goose` could not be read in full due to transient MCP `CONNECTION_CLOSED`).

### C. Mending Repair Priority & XP Consumption — **DISCREPANCIES FOUND**
1. **Odd-durability XP consumption (`src/gameplay/experience.goose:152`)**:
   - `pickup_xp` computes `let xp_used = (repaired + 1) / 2;` (ceiling division).
   - Vanilla Java (`ExperienceOrb.durabilityToXp(int)`) uses floor division `repaired / 2` (`durability / 2`), so repairing 1 point of damage from a 1-XP orb leaves `1 - (1 / 2) = 1` leftover XP instead of `0`.
2. **Missing multi-slot Mending priority & live pickup wiring**:
   - `pickup_xp` (`src/gameplay/experience.goose:146-159`) takes a single `mending_damage: i32` scalar and does not model Vanilla's random selection across damaged equipped Mending items (mainhand, offhand, armor) or recursive leftover XP application.
   - Live orb pickup in `src/protocol/crossplay/entities_drops.goose:217` calls `experience::add_points(p.xp_state, xp_got)` directly and does not invoke `pickup_xp` (out of CI09 owned paths).

### D. Death XP Drop Cap — **PARITY MATCH**
- `death_xp_drop(level)` (`src/gameplay/experience.goose:186-190`) returns `0` for `level <= 0`, `100` for `level >= 15`, and `level * 7` otherwise — matching Vanilla `min(level * 7, 100)` (`14 * 7 = 98`, `15 * 7 = 105 -> 100`).

---

## 2. Fixes Made
- None applied to `src/gameplay/experience.goose` yet if MCP write fails; check status in final summary.

## 3. Verification Needs
- Run `tests/test_area07_items.goose` (`test_experience_curve_and_orbs`), `tests/test_area07_it456_drops_food.goose`, `tests/test_area06_cg2_enchant.goose`, and `tests/test_gameplay.goose` once `goose` test/build runs are permitted.
- Coordinate with drop/entity owners on `src/entity/drops/physics.goose`, `src/entity/drops/store.goose`, and `src/protocol/crossplay/entities_drops.goose` for orb merging and live Mending pickup integration.
