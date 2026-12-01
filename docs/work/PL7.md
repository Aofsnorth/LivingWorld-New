# PL7 — Squad 6 (Player & Commands): Advancements, Statistics & Recipe Book

- **Worktree / Branch**: `.cache/worktrees/s6-w2` / `wp/s6-w2` (superseding initial `wp/s6-pl7` draft)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **Owned Paths Touched**:
  - `src/command/advancement_data.goose`
  - `src/command/advancement.goose`
  - `tests/test_area11_commands.goose`
  - `docs/work/PL7.md`

---

## 1. Official Java 26.3 `server.jar` Oracle Audit

Audited directly against the official Java `26.3` server jars in `D:\LivingWorld-New\.cache\mc-26.3\`:

- **Bundler JAR**: `.cache/mc-26.3/server.jar` — SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` (`62,294,556` bytes)
- **Extracted Inner Server JAR**: `.cache/mc-26.3/versions/26.3/server-26.3.jar` — SHA-1 `cc3964451a3b32a0488110d5e3e6ad8d75fe6a66` (`26,652,008` bytes)
- **Official Advancement & Recipe Counts (`server-26.3.jar`)**:
  - Non-recipe advancements (`data/minecraft/advancement/**/*.json` excluding `recipes/`): **126**
    - `story`: **16** (`0..15`)
    - `nether`: **23** (`16..38`)
    - `end`: **9** (`39..47`)
    - `adventure`: **47** (`48..94`)
    - `husbandry`: **31** (`95..125`)
  - Recipe advancements (`data/minecraft/advancement/recipes/**/*.json`): **1,740**
  - Official recipes (`data/minecraft/recipe/*.json`): **2,042**
  - Canonical `src/command/recipe_book.goose` entries: **43 / 43** verified present in `data/minecraft/recipe/*.json` (`0` invalid IDs).

### Discrepancies Found & Fixed (122 -> 126)

1. **Moved/Added Advancements (+4 net, 122 -> 126, still fits 128-bit bitmask)**:
   - Removed stale `minecraft:nether/use_lodestone` -> added `minecraft:adventure/use_lodestone` (parent `minecraft:adventure/root`).
   - Removed stale `minecraft:husbandry/brush_armadillo` -> added `minecraft:adventure/brush_armadillo` (parent `minecraft:adventure/root`) and updated `armadillo_scute` trigger in `src/command/advancement.goose`.
   - Added missing Java 26.3 advancements:
     - `minecraft:adventure/heart_transplanter` (parent `minecraft:adventure/root`, icon `minecraft:creaking_heart`)
     - `minecraft:adventure/spear_many_mobs` (parent `minecraft:adventure/kill_a_mob`, frame `goal`, icon `minecraft:iron_spear`)
     - `minecraft:husbandry/place_dried_ghast_in_water` (parent `minecraft:husbandry/root`, icon `minecraft:dried_ghast`)
     - `minecraft:husbandry/uh_oh` (parent `minecraft:husbandry/root`, icon `minecraft:tnt`)
2. **Parent DAG, XP Reward, Hidden Flag & `en_us.json` Metadata Fixes (9 field diffs + 26 text diffs -> 0 diffs)**:
   - `minecraft:adventure/crafters_crafting_crafters`: parent `minecraft:adventure/minecraft_trials_edition` -> `minecraft:adventure/root`.
   - `minecraft:husbandry/remove_wolf_armor`: parent `minecraft:husbandry/repair_wolf_armor` -> `minecraft:husbandry/tame_an_animal`.
   - `minecraft:adventure/kill_mob_near_sculk_catalyst`: `xp_reward` `50` -> `0`.
   - `minecraft:husbandry/froglights`: `xp_reward` `100` -> `0`.
   - Set `hidden: true` on `husbandry/allay_deliver_item_to_player`, `husbandry/allay_deliver_cake_to_note_block`, `husbandry/obtain_sniffer_egg`, `husbandry/feed_snifflet`, `husbandry/plant_any_sniffer_seed`.
   - Synced all 126 titles, descriptions, and item icons verbatim with `assets/minecraft/lang/en_us.json` and `data/minecraft/advancement/**/*.json`.

### Key Node Parent / Descendant / Through Verification (100% Match)

| Advancement ID | Ancestors (`until`) | Descendants (`from`) | `through` (Ancestors ∪ Descendants) | Oracle Match |
|---|---:|---:|---:|---|
| `minecraft:end/kill_dragon` | 2 | 8 | 9 | **100%** |
| `minecraft:story/smelt_iron` | 4 | 13 | 16 | **100%** |
| `minecraft:end/find_end_city` | 4 | 3 | 6 | **100%** |

---

## 2. Summary of Implementation

- **Full Java 26.3 5-Tab Advancement Registry (`src/command/advancement_data.goose`)**: All **126** canonical advancements (`ADV_COUNT = 126`, `<= 128`) with exact parent DAG, display metadata, canonical item icons, frame types, `hidden`/`show_toast`/`announce_to_chat` flags, layout coordinates, and XP rewards.
- **128-Bit Advancement Store & Triggers (`src/command/advancement.goose`)**:
  - 128-bit (`mask_lo`/`mask_hi`) bitmask tracking + pending toast queue (`pending_lo`/`pending_hi`, `adv_take_pending`, `has_pending_notifications`).
  - Full DAG traversal for `only`, `everything`, `from`, `through`, and `until` (`adv_mode_masks`, `adv_apply_masks`), plus backward-compatible `adv_mode_mask`/`adv_apply_mask` bridge carrying the full 128-bit mask.
  - Updated all gameplay trigger bit indices for the 126-node table (including moving `armadillo_scute` -> `adventure/root` + `adventure/brush_armadillo`).
- **Per-Player Statistics Tracking (`src/command/advancement.goose`)**: Zero-heap-alloc `StatStore` (`g_stats`, `reset_stats`, `stat_get`, `stat_set`, `stat_add`).
- **Recipe Book (`src/command/recipe_book.goose` & `tests/test_area11_commands.goose`)**: Verified `/recipe give`, `/recipe take`, and wildcard `*` across all 43 canonical recipes (`RECIPE_BOOK_COUNT = 43`, 100% valid against `server-26.3.jar`).

---

## 3. Verification & Gate Results

| Gate | Command | Result |
|---|---|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** (0 diffs) |
| 2 | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| 3 | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| 4 | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| 5 | `goose build -o livingworld.exe livingworld.goose` | **PASS** (verified binary, removed before commit) |
| Area 11 | `goose run tests/test_area11_commands.goose` | **PASS** (`[PASS] test_area11_commands`) |
| Oracle Audit | Python diff vs `server-26.3.jar` (`cc396445...`) | **PASS** (126/126 IDs, 0 missing, 0 extra, 0 DAG/field diffs) |

---

## 4. Interface Change Requests (ICRs)

1. **`src/command/cmd_player_meta.goose`**: Upgrade `/advancement` dispatch to call `adv_mode_masks` / `adv_apply_masks` directly (removing reliance on the 64-bit compatibility bridge).
2. **`src/protocol/java/play_actions.goose` & `src/protocol/java_packets/play_state.goose`**: Drain `adv_take_pending` to send Java 26.3 `UpdateAdvancements` packets and wire `AwardStats` packets from `command::g_stats`.
3. **`tests/run_tests.goose`**: Include `test_area11_commands::run_all()` in the master suite.

---

## 5. Open Blockers

- Live Java 26.3 `server.jar` wire-level difftest for `UpdateAdvancements`, `AwardStats`, and `RecipeBookAdd` packets awaits protocol wiring (ICR #2).
