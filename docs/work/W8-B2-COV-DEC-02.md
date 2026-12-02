---
wp: W8-B2-COV-DEC-02
branch: wp/w8-b2-cov-dec-02
worktree: D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-COV-DEC-02
ports: 29300-29399
owned_paths:
  - src/command/cmd_world.goose
  - src/command/cmd_player_meta.goose
  - src/protocol/java_packets/advancements.goose
  - docs/work/W8-B2-COV-DEC-02.md
target: Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
status: completed
---

# WP W8-B2-COV-DEC-02 — Recipe Advancements, `/summon falling_block`, & World Coverage Commands

## 1. Summary of Changes
1. **Recipe Advancements (`ICR-W8-ADV-04`)**:
   - `src/command/cmd_player_meta.goose`: Added `normalize_recipe_advancement_id` accepting valid `minecraft:recipes/<path>` (and `recipes/<path>`) IDs, plus a bounded domain-layer pending queue (`RecipeAdvEvent`, `g_recipe_adv_queue`, `has_pending_recipe_advancements`, `take_pending_recipe_advancements`). Updated `/advancement <grant|revoke>` to accept valid recipe advancement IDs, enqueue pending events per target, set `CommandActionKind.AdvancementChange` + `res.extra_text = canon_id`, and emit canonical `minecraft:recipes/*` chat output.
   - `src/protocol/java_packets/advancements.goose`: Added `encode_update_advancements_recipe(out, adv_id, granted, now_ms)` emitting minimal MC 26.3 `CB_PLAY_UPDATE_ADVANCEMENTS` entries (`shouldReset=0`, `has_parent=0`, `has_display=0`, `[["done"]]`, `sendsTelemetryEvent=0`, trailing `PositionedAdvancement` `x=0.0f, y=0.0f`, progress `"done"` on grant or `removed` on revoke, `showAdvancements=0`), matching `tools/difftest/runtime_coverage.py:_decode_update_advancements`.
2. **`/summon minecraft:falling_block` (`ICR-W8-ADV-02`)**:
   - `src/command/cmd_world.goose`: Recognized `falling_block` and `minecraft:falling_block` in `/summon` before `mob::resolve_species_from_name`, parsing optional `[x y z]` coordinates and returning `CommandActionKind.SummonMob` with `target_name="falling_block"`, `extra_text="minecraft:falling_block"`, and `block_id = blocks::SAND` (`arg_i32 = blocks::SAND`).
3. **World Registry Coverage Commands (`/fillbiome`, `/locate`, `/loot`)**:
   - `src/command/cmd_world.goose`: Implemented `/fillbiome <x1> <y1> <z1> <x2> <y2> <z2> <biome>` (validating via `blocks::biome_id_by_name` round-trip, writing 4x4x4 cells via `chunk::set_biome_3d`, and emitting canonical `minecraft:<biome>` in chat), `/locate <structure|biome|poi> <id>` (searching loaded chunks for biomes and emitting canonical `minecraft:<id>` in chat), and `/loot <give|spawn|insert|replace> ... loot <loot_table>` (validating targets and emitting canonical `minecraft:<loot_table>` in chat).

## 2. Verification Results
| Check | Command | Result |
|---|---|---|
| Format check | `goose format --check src tests tools livingworld.goose` | PASS (0 warnings) |
| Static check (main) | `goose check livingworld.goose` | PASS (0 warnings) |
| Static check (tests) | `goose check tests/run_tests.goose` | PASS (0 warnings) |
| Area 11 commands | `goose run tests/test_area11_commands.goose` | PASS (`[PASS] test_area11_commands`) |
| Master test suite | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`) |
| Native build | `goose build -o livingworld.exe livingworld.goose` | PASS (binary removed before commit) |
| DAG / boundary check | `python -X utf8 tools/cli/check_deps.py` | PASS (383 files, 2184 edges, 0 violations, 0 cycles) |

## 3. Interface Change Requests (ICRs — Unowned Files)
1. **`ICR-W8-B2-COV-DEC-02-01` (Wire delivery for recipe advancements)**:
   - **Files**: `src/protocol/crossplay/sync_player_state.goose:202-238` (and/or `src/protocol/java/play_actions_chat.goose:122-140`).
   - **Change**: Drain `command::take_pending_recipe_advancements(p.username, evs)` when `command::has_pending_recipe_advancements()` is true and send `java_packets::encode_update_advancements_recipe(pkt, ev.adv_id, ev.granted, now_ms)` to the Java connection so all 1,740 `minecraft:recipes/*` advancements are observed in `CB_PLAY_UPDATE_ADVANCEMENTS`.
2. **`ICR-W8-B2-COV-DEC-02-02` (`/summon falling_block` entity spawn wiring)**:
   - **Files**: `src/protocol/java/play_actions_chat.goose:124-126`, `src/server/tick_players.goose:72`, `src/protocol/bedrock/play_commands.goose:118`.
   - **Change**: In `CommandActionKind.SummonMob`, when `res.target_name == "falling_block"`, call `falling::spawn_falling_block` with `res.block_id` (`blocks::SAND`) instead of `mob::spawn_by_name`.
3. **`ICR-W8-B2-COV-DEC-02-03` (`/enchant` chat & component wire emission)**:
   - **Files**: `src/command/cmd_player_inv.goose:318-353`, `src/gameplay/item.goose`, `src/protocol/java_packets/inventory.goose`.
   - **Change**: `/enchant` strips the `minecraft:` prefix before formatting chat (`"Applied enchantment " + ench`), preventing `_extract_chat_registry_observations` from observing `minecraft:<enchantment>`, and does not write a `minecraft:enchantments` `DataComponentPatch` on `CB_PLAY_CONTAINER_SET_SLOT`. Emit `minecraft:<enchantment>` in chat and persist/serialize `enchantments` component patch on slot updates.
4. **`ICR-W8-B2-COV-DEC-02-04` (`/give potion` component wire emission & token length)**:
   - **Files**: `src/command/cmd_player_inv.goose:41-106`, `src/gameplay/item.goose`, `src/protocol/java_packets/inventory.goose`.
   - **Change**: `/give` discards `[potion_contents={potion:"..."}]` via `strip_item_components` and caps `item_tok` at `u8[..96]` (risking truncation on long `lingering_potion` specs). Parse and store `potion_contents` on `item::ItemStack` and serialize `minecraft:potion_contents` in `CB_PLAY_CONTAINER_SET_SLOT` `DataComponentPatch`.
5. **`ICR-W8-B2-COV-DEC-02-05` (`/fillbiome` `CB_PLAY_CHUNKS_BIOMES` broadcast & `/loot` table evaluation)**:
   - **Files**: `src/protocol/java/play_actions_chat.goose`, `src/gameplay/loot.goose`.
   - **Change**: Broadcast `CB_PLAY_CHUNKS_BIOMES` after `/fillbiome` so `_decode_chunks_biomes` observes mutated biomes live without chunk reload, and wire full MC 26.3 loot-table evaluation into `/loot` for item-drop parity.
