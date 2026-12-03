---
wp: W8-B2-SUPPORT-01
branch: wp/w8-b2-support-01
icr: ICR-2 (W8-PARITY-BLOCKS-01)
status: completed
owned_paths:
  - src/world/world/support.goose
  - docs/work/W8-B2-SUPPORT-01.md
---

# W8-B2-SUPPORT-01 — Directional `updateShape` Support Evaluation & Missing Survival Predicates

## Summary

Implemented `ICR-2` from `docs/work/W8-PARITY-BLOCKS-01.md` (`~156` placed-grid diffs in `blocks_items.json`) in `src/world/world/support.goose`:
1. Added Vanilla `BlockBehaviour.updateShape` directional filtering (`sup_depends_on_changed_dir`) so neighbor mutations only re-evaluate `can_survive_dim` when the block's actual supporting/attachment face changed — preventing unrelated neighbor edits from spuriously popping wall/floor banners, torches, ladders, lanterns, buttons, levers, signs, pressure plates, rails, carpets, redstone components, and snow.
2. Added missing non-solid survival predicates in `can_survive_dim` for `fire` / `soul_fire`, `nether_portal`, `frogspawn`, `glow_lichen`, `sculk_vein`, and amethyst buds/clusters (`small_amethyst_bud`, `medium_amethyst_bud`, `large_amethyst_bud`, `amethyst_cluster`), alongside existing `carpet`, `rail`, and `redstone_wire` rules.

## Changes Made

- **`src/world/world/support.goose`**
  - Added survival predicates in `can_survive_dim` for:
    - `minecraft:fire` (sturdy top support below) & `minecraft:soul_fire` (`soul_sand` / `soul_soil` below)
    - `minecraft:nether_portal` (`obsidian` or `nether_portal` on both vertical and axis-aligned horizontal neighbors)
    - `minecraft:frogspawn` (`blocks::WATER` source below and air above)
    - `minecraft:glow_lichen` & `minecraft:sculk_vein` (at least one active `<dir>=true` face backed by a sturdy solid block)
    - `minecraft:small_amethyst_bud` / `medium_amethyst_bud` / `large_amethyst_bud` / `amethyst_cluster` (6-way `facing` opposite face sturdy check)
  - Added `sup_depends_on_changed_dir(state, changed_dir)` and applied it in both `find_unsupported_neighbors_dim` and `break_unsupported_neighbors_dim` using `changed_from_nb = neighbor_dir_opposite(off.dir)`.

## Verification

Run inside `D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-SUPPORT-01` (`wp/w8-b2-support-01`):
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS (0 warnings)
- `goose check tests/run_tests.goose` — PASS (0 warnings)
- `goose run tests/run_tests.goose` — PASS (`ALL TESTS PASSED`)
- `goose run tests/test_bp7_support.goose` — PASS (`[PASS] test_bp7_support`)
- `goose build -o livingworld.exe livingworld.goose` — PASS (binary not committed)
- `python -X utf8 tools/cli/check_deps.py` — PASS (`scanned 383 .goose files`, `0 violations`, `0 cycles`)
