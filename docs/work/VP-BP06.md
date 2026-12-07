# VP-BP06: Redstone Signal Propagation, Strong/Weak Power, QC & Dust Connection Audit

## Scope & Ownership Note
- **Owned paths:** `src/world/redstone.goose`, `src/world/redstone_dust*`, `docs/work/VP-BP06.md`.
- **Observed layout:** `src/world/redstone.goose` is a 19-line facade re-exporting `world.redstone.{types, power, components, pistons, propagate, ticks, interact}`. No `src/world/redstone_dust*` files exist; all dust, power, propagation, and QC logic resides in `src/world/redstone/*.goose` (outside BP06's owned paths).
- **Fixes applied:** None in code (strictly respected owned-path boundaries). All verified discrepancies below require follow-up fixes in `src/world/redstone/*.goose`.

---

## 1. Signal Propagation (`src/world/redstone/propagate.goose`, `src/world/redstone/power.goose`)
- **Step-up wire propagation bypasses `wire_can_propagate_up_dim`:**
  - `src/world/redstone/power.goose:105-112` defines `wire_can_propagate_up_dim` (checking `!is_opaque_conductor(above)` AND `has_sturdy_top_face(nb)`).
  - However, `propagate_collect_dim` Phase 2 (`src/world/redstone/propagate.goose:203-209`) only checks `!above_opaque` before propagating upward to `(nx, cy + 1, nz)`, unlike downward propagation (`propagate.goose:210`) which calls `wire_can_propagate_down_dim`. Similarly, `collect_wire_component_dim` (`propagate.goose:55-61`) does not check `has_sturdy_top_face(nb)` when discovering step-up wires.
  - **Fix needed:** Call `wire_can_propagate_up_dim(w, dim, cx, cy, cz, d)` in `propagate.goose:203-209` (and gate step-up discovery in `collect_wire_component_dim` on `has_sturdy_top_face(nb)`).
- **Transparent-block diode behavior (Parity OK):**
  - `wire_can_propagate_down_dim` (`power.goose:120-127`) and `calculate_wire_target_strength_dim` (`power.goose:136-176`) correctly allow upward signal onto transparent sturdy-top blocks (glass, glowstone, top slabs) while blocking downward signal off them.

## 2. Strong vs. Weak Power (`src/world/redstone/power.goose`, `src/world/redstone/components_diodes.goose`)
- **Conduction & emitter rules (Parity OK):**
  - `emitted_power_in_dir_dim` (`power.goose:33-102`) enforces Vanilla Java 26.3 strong/weak rules: redstone blocks, daylight detectors, and target blocks never emit strong power (`strong_only -> 0`); torches emit strong power only `DIR_UP`; levers/buttons only into `mounted_attach_dir(id)`; pressure plates only `DIR_DOWN`; repeaters, comparators, and observers emit strong power in `dir_opposite(facing)`.
  - `get_wire_external_power_dim` (`power.goose:253-270`) reads only strongly powered opaque neighbors (`get_strong_power_at_dim`), preventing wire-through-weakly-powered-block loops, while `get_power_into_component_dim` (`power.goose:231-247`) reads `get_opaque_received_power_dim` (weak + strong) for mechanisms.
  - `torch_should_be_unlit_dim` (`components_diodes.goose:98-119`) checks direct emission + `strong_only=true, include_wire=true` on the attached opaque block, matching Vanilla.
- **Opaque conductor classification note (`src/world/redstone/types.goose:317-324`):**
  - `RSK_OPAQUE_COND` relies on `blocks::is_redstone_solid(id)` with explicit exclusions (`glass`, `glowstone`, `ice`, `tnt`, `leaves`, `slab`, `stairs`, `fence`, `wall`, `piston`, `observer`, `redstone_block`, `bell`). Verify `minecraft:hopper` is excluded by `blocks::is_redstone_solid` (hoppers are non-conducting in Vanilla Java).

## 3. Quasi-Connectivity (QC) (`src/world/redstone/pistons.goose`, `src/world/redstone/devices_io.goose`, `src/world/redstone/propagate.goose`)
- **Power query parity (Parity OK):**
  - `is_piston_powered_dim` (`pistons.goose:214-226`) checks `(px, py, pz)` excluding `facing` and `(px, py + 1, pz)` excluding `DIR_DOWN`.
  - `is_qc_powered_dim` (`devices_io.goose:166-170`) checks `(x, y, z)` and `(x, y + 1, z)` for dispensers/droppers.
- **Missing QC wakeup reach in `collect_affected_around_dim` (`src/world/redstone/propagate.goose:77-94`):**
  - `collect_affected_around_dim` only queues direct 6-neighbors of `(cx, cy, cz)` and 6-neighbors of adjacent `is_opaque_conductor` blocks.
  - If a power source at `(x, y + 2, z)` (e.g., redstone block or wire) sits above a **non-opaque** block `(x, y + 1, z)` (such as air or glass) above a piston/dispenser/dropper at `(x, y, z)`, `(x, y, z)` is never added to `targets` in `propagate_collect_dim` (`propagate.goose:230-239`) and fails to trigger via QC.
  - **Fix needed:** In `collect_affected_around_dim` (`propagate.goose:77-94`), also push `(nx, ny - 1, nz)` when `(nx, ny - 1, nz)` is a piston, dispenser, or dropper (or check `(cx, cy - 2, cz)` for vertical QC updates).

## 4. Dust Connection Rules (`src/world/redstone/power_wire.goose`, `src/world/redstone/interact.goose`)
- **Missing connectable blocks in `wire_connects_to_neighbor` (`src/world/redstone/power_wire.goose:185-204`):**
  - Currently omits `minecraft:detector_rail`, `minecraft:sculk_sensor`, and `minecraft:calibrated_sculk_sensor`, which redstone dust connects to in Vanilla Java 26.3.
  - **Fix needed:** Add `detector_rail`, `sculk_sensor`, and `calibrated_sculk_sensor` to `wire_connects_to_neighbor` (`power_wire.goose:198-203`).
- **Missing right-click dot <-> cross toggle (`src/world/redstone/interact.goose:300-445`):**
  - `compute_wire_connections_dim` (`power_wire.goose:220-231`) preserves `is_wire_dot(cur_blk)` when isolated, and `wire_points_to` (`power_wire.goose:178-182`) restricts dot output to `DIR_DOWN`.
  - However, `interact_block_dim` (`interact.goose:300-445`) has no branch for `minecraft:redstone_wire`, so players cannot right-click an isolated wire to toggle between dot (`none` on all 4 sides) and cross (`side` on all 4 sides).
  - **Fix needed:** Add a `redstone_wire` toggle branch in `interact_block_dim` when all 4 horizontal neighbors have no external wire connections.

---

## Verification Needs (Not Run per Rules)
- `goose build` and redstone unit/integration tests were **not** executed (`RULES: Do NOT run goose build, goose run, or server.jar`).
- After applying the above fixes in `src/world/redstone/{propagate,power_wire,interact}.goose`, run the redstone test suite covering:
  1. Step-up wire over non-sturdy-top blocks vs. glass/top slabs.
  2. QC activation of pistons/dispensers/droppers with air at `(x, y + 1, z)` and source at `(x, y + 2, z)`.
  3. Dust connections to `detector_rail`, `sculk_sensor`, and `calibrated_sculk_sensor`.
  4. Right-click dot <-> cross toggle on isolated `redstone_wire`.
