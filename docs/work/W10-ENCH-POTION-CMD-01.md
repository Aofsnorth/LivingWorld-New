---
wp_id: W10-ENCH-POTION-CMD-01
branch: wp/w10-ench-potion-cmd-01
wave: 10
status: done
owned_paths:
  - src/command/cmd_player_inv.goose
  - docs/work/W10-ENCH-POTION-CMD-01.md
resolves_icrs:
  - ICR-W8-B2-COV-DEC-02-03 (command-side /enchant canonical chat feedback)
  - ICR-W8-B2-COV-DEC-02-04 (command-side /give potion_contents parsing, validation, and canonical chat feedback)
---

# W10-ENCH-POTION-CMD-01: `/enchant` & `/give` Canonical Registry Feedback

## Summary of Changes

All edits are confined to `src/command/cmd_player_inv.goose`:

1. **`/enchant` canonical `minecraft:<enchantment>` feedback (`ICR-W8-B2-COV-DEC-02-03`)**
   - Updated `/enchant` success chat output from:
     `Applied enchantment <ench> <lvl> to <applied> entity(ies)`
     to:
     `Applied enchantment minecraft:<ench> <lvl> to <applied> entity(ies)`
   - Because `ench` is normalized via `strip_minecraft_prefix(lower_copy96(args.tokens[2]))` and validated via `enchant_max_level(ench) > 0`, both bare (`protection`) and namespaced (`minecraft:protection`) inputs emit canonical `minecraft:<enchantment>` resource locations recognized by `tools/difftest/runtime_coverage.py:_extract_chat_registry_observations` across all 43 MC 26.3 enchantments without breaking `tests/test_area11_commands.goose`.

2. **`/give` `potion_contents` parsing, validation, and canonical feedback (`ICR-W8-B2-COV-DEC-02-04`)**
   - Expanded `item_tok` in `/give` from `u8[..96]` to `u8[..192]` via `copy_tok192` so long component specs (such as `lingering_potion[potion_contents={potion:"minecraft:long_turtle_master"}]`) never truncate inside `/give`.
   - Added `lower_copy192`, `canonical_minecraft_id`, `match_at`, and `extract_potion_contents_id` to parse `potion_contents={potion:"..."}` (supporting double-quoted, single-quoted, unquoted, namespaced `minecraft:potion_contents`, and shorthand `potion_contents="..."` forms).
   - Validated extracted potion IDs with `item::is_valid_potion_type` (covering all 46 MC 26.3 `minecraft:potion` registry IDs); invalid potion IDs now fail cleanly with `"Unknown potion type"`.
   - Included canonical `minecraft:<potion>` in `/give` chat feedback (`Gave <cnt>x <item_tok> (minecraft:<potion>) to ...`) whenever `potion_contents` is present, leaving non-potion `/give` output unchanged.

## Verification

Executed inside `D:\LivingWorld-New\.cache\wt_w10\W10-ENCH-POTION-CMD-01`:

- `goose format --check src tests tools livingworld.goose` — **PASS**
- `goose check livingworld.goose` — **PASS** (0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 warnings)
- `goose run tests/test_area11_commands.goose` — **PASS** (`[PASS] test_area11_commands`)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2189 internal import edges`, `0` violations, `0` cycles)

## Remaining Out-of-Scope ICRs

The following follow-up items touch unowned files and remain tracked for dedicated WPs:

- **ICR-W10-ENCH-POTION-CMD-01-01 (`src/gameplay/item/types.goose`, `src/gameplay/item.goose`)**: Store structured `enchantments` and `potion_id` component fields on `item::ItemStack` so `/enchant` and `/give ...[potion_contents=...]` persist full component state on inventory items.
- **ICR-W10-ENCH-POTION-CMD-01-02 (`src/protocol/java_packets/inventory.goose`)**: Serialize `minecraft:enchantments` and `minecraft:potion_contents` in `CB_PLAY_CONTAINER_SET_SLOT` `DataComponentPatch` so wire-level slot packets carry the components in addition to chat feedback.
- **ICR-W10-ENCH-POTION-CMD-01-03 (`src/command/parser_types.goose`)**: `ArgList.tokens` is currently typed `u8[..96][..32]`. All 46 MC 26.3 potion specs (up to 93 bytes for `minecraft:lingering_potion[minecraft:potion_contents={potion:"minecraft:long_turtle_master"}]`) fit within 96 bytes, but multi-component `/give` tokens exceeding 96 bytes would truncate in the tokenizer before reaching `/give` unless `ArgList.tokens` is widened to `u8[..192][..32]`.
