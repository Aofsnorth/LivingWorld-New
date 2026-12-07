---
wp: VP-F07
agent: F07
title: Audit & Fix Java 26.3 Registry & Runtime Coverage Accounting
status: complete
owned_paths:
  - tools/difftest/coverage_report.py
  - tools/difftest/runtime_coverage.py
  - docs/work/VP-F07.md
---

# VP-F07 — Java 26.3 Registry & Runtime Coverage Accounting Audit

## 1. Scope & Registry Cross-Check

Audited `tools/difftest/coverage_report.py` and `tools/difftest/runtime_coverage.py` against the official Minecraft Java `26.3` (Protocol `777`) generated reports in `.cache/mc-26.3/generated/reports/` (`registries.json`, `blocks.json`, `packets.json`, `commands.json`) and `.cache/mc-26.3/generated/data/minecraft/`.

Verified accurate against Java 26.3 registries without changes needed:
- **Brigadier parser IDs** (`tools/difftest/runtime_coverage.py:22-27`): All 12 parameterized parser IDs (`1, 3`, `2, 4`, `5`, `6, 31`, `43`, `44..48`) match `minecraft:command_argument_type` in `registries.json` (`0..61`).
- **Recipe display IDs** (`tools/difftest/runtime_coverage.py:390-476`): `0..4` match `minecraft:recipe_display` (`crafting_shapeless`, `crafting_shaped`, `furnace`, `stonecutter`, `smithing`).
- **Data-driven registry ordering** (`tools/difftest/runtime_coverage.py:785-790`, `tools/difftest/coverage_report.py:182-189`): `_load_data_ids` and `_data_entries` match identically in count and lexicographical order for `damage_type` (51), `enchantment` (43), and `worldgen/biome` (67).
- **Scenario login/action packet maps** (`tools/difftest/coverage_report.py:45-100`): Every packet key resolves in `packets.json`.

## 2. Verified Findings & Fixes Applied

### F1 — 22 Unmapped `java_packets::` Constants in Static Test Accounting (`tools/difftest/coverage_report.py:124-193`, `:485`)
- **Finding**: Scanning all 79 `tests/test_*.goose` files revealed 88 referenced `java_packets::CB_*`/`SB_*` constants, of which 22 (e.g., `CB_LOGIN_COMPRESSION`, `CB_PLAY_ENTITY_META`, `CB_PLAY_SET_CONTENT`, `CB_PLAY_SET_SLOT`, `CB_PLAY_SPAWN_ENTITY`, `CB_PLAY_UPDATE_TIME`, `SB_PLAY_CHAT_CMD`, `SB_PLAY_SET_HELD`, `CB_STATUS_RESPONSE`, `SB_HS_INTENTION`) were missing from `JAVA_PACKET_CONST_MAP` and failed the heuristic fallback (which also lacked `"HS": "handshake"` in `phase_map`).
- **Fix**: Added all verified mappings from `src/protocol/java_packets/constants.goose` / `packets.json` to `JAVA_PACKET_CONST_MAP` and added `"HS": "handshake"` to `phase_map`.
- **Impact**: Goose unit-test packet accounting rose from `65 / 260` to `88 / 260` (`+23`, `0` unmapped constants).

### F2 — Missing `minecraft:smithing_trim` (`dtype == 8`) in `SlotDisplay` Decoder (`tools/difftest/runtime_coverage.py:372-384`)
- **Finding**: In MC 26.3 `registries.json` (`minecraft:slot_display`, IDs `0..10`), ID `8` is `minecraft:smithing_trim`. `_decode_slot_display` handled `0..7, 9, 10` and fell through to `(off, [], False)` on `dtype == 8`, causing `_decode_recipe_book_add` to abort early whenever Vanilla sent armor-trim smithing recipes and drop all subsequent recipes in the packet.
- **Fix**: Implemented `dtype == 8` (`base` SlotDisplay, `material` SlotDisplay, `Holder<TrimPattern>` VarInt; fails closed on negative holder and stops gracefully on inline `0`).

### F3 — Premature Bailout in `DataComponentPatch` Decoder (`tools/difftest/runtime_coverage.py:235-326`)
- **Finding**: Because Java serializes `DataComponentPatch` in map iteration order, encountering common MC 26.3 components (`minecraft:unbreakable` [4], `creative_slot_lock` [20], `intangible_projectile` [22], `glider` [34], `rarity` [12], `map_id` [48], `ominous_bottle_amplifier` [65], `minimum_attack_charge` [7], `dyed_color` [47], `item_model` [10], `tooltip_style` [35]) before `minecraft:enchantments` [13], `stored_enchantments` [45], or `potion_contents` [53] triggered `return off, False` and hid downstream enchantment/potion observations on the same stack.
- **Fix**: Added these verified MC 26.3 `minecraft:data_component_type` entries (dynamically resolved via `comp_ids` with MC 26.3 fallback IDs) to `_decode_component_patch`.

### F4 — Undecoded `minecraft:sound_entity` & Non-Fail-Closed Negative Sound Holder (`tools/difftest/runtime_coverage.py:855-883`)
- **Finding**:
  1. `play/clientbound/minecraft:sound_entity` (`ClientboundSoundEntityPacket`: `Holder<SoundEvent>`, `source` VarInt, `entity_id` VarInt, `volume` f32, `pitch` f32, `seed` i64) was never decoded, leaving entity-bound sounds uncredited in `sound` runtime coverage.
  2. In `minecraft:sound`, a negative `holder` or out-of-range `holder - 1` silently skipped payload length validation instead of failing closed.
- **Fix**: Unified `minecraft:sound` and `minecraft:sound_entity` decoding with strict `holder < 0` rejection and exact tail-size validation (`>iiiffq` vs `>ffq`).

## 3. Verification Executed & Remaining Needs

### Executed (No `goose build`, `goose run`, or `server.jar` invoked)
- `PYTHONPATH=tools/difftest python -m unittest tools/difftest/test_runtime_coverage.py` — **PASS** (`Ran 12 tests in 0.181s — OK`).
- `python tools/difftest/coverage_report.py --summary` — **PASS** (`46,955 / 46,955` static references; Goose test packet coverage `88 / 260`).
- Targeted Python assertions verifying: `0` unmapped `java_packets::` constants across `tests/test_*.goose`, `smithing_trim` (`dtype == 8`) decoding, multi-component `DataComponentPatch` decoding preceding `enchantments`, `minecraft:sound_entity` decoding, and negative `sound` holder `ValueError` fail-closed behavior — **PASS** (`ALL_F07_CHECKS_PASS`).

### Follow-Up Verification Needs (Outside F07 Owned Paths / No-Build Rule)
- Add unit tests covering `smithing_trim` (`dtype == 8`), new `DataComponentPatch` component types, `minecraft:sound_entity`, and negative `sound` holder rejection to `tools/difftest/test_runtime_coverage.py` (not in F07 owned paths).
- Run a paired live Java 26.3 oracle capture (`difftest.py --capture-raw`) and pass the resulting report to `coverage_report.py --runtime-report` to measure live `recipe` and `sound` coverage gains from `smithing_trim` and `sound_entity`.
- Note: `coverage_report.py --summary` still shows `command` covered by scenarios as `93 / 94` (1 command covered only by Goose tests, not scenarios); scenario authors should verify whether `--require-scenarios` needs that command added.
