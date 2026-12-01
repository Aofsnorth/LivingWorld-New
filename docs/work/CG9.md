# CG9 — Java 26.3 Inventory Click & Transaction Semantics

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg7` (`.cache/worktrees/s4_cg7`)
- **Modified / Added Files**: `src/protocol/java/play_actions_quickmove.goose, src/protocol/java/play_actions_slots.goose, tests/test_area06_cg910_inv_clicks.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Fixed durability-aware stack merging in `merge_into_slot`, `apply_slot_click`, and `apply_drag_add` so mismatched durability stacks never merge.
- Added armor-slot validation (`can_place_in_armor_slot`) during `handle_quick_craft_drag` for slots 5..8.

## Oracle & Gate Verification
- **Oracle Difftest**: `cg910_inventory_clicks` matched Java 26.3 oracle with **0 diffs** (right-click split, place-1, left-click merge).
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg7`.
