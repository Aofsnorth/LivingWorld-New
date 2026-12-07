# VP-F09: Registry Scenarios Generator Parity & Sync Audit

- **Work Package:** `VP-F09` (Agent F09)
- **Owned Paths:** `tools/difftest/gen_registry_scenarios.py`, `docs/work/VP-F09.md`
- **Reference Data:** `.cache/mc-26.3/generated/reports/registries.json` (95 registries; 1,286 `minecraft:block`, 1,658 `minecraft:item`) and `tools/difftest/scenarios/registry_blocks_items.json`.

---

## 1. Findings (Exact `file:line`)

1. **Generator/Artifact Drift — Block Teardown Stripped on Re-run (`tools/difftest/gen_registry_scenarios.py:424-441`, pre-fix)**
   - Commit `6ef2964` (`test(difftest): add /fill air teardown to registry_blocks_items block scenarios`) patched `tools/difftest/scenarios/registry_blocks_items.json` directly by appending three `/fill ... minecraft:air` teardown steps (`fill 9 64 9 26 72 11 minecraft:air`, `fill 9 -59 9 26 63 11 minecraft:air`, `fill 2 -60 2 33 -60 18 minecraft:air`) to all 24 block scenarios, without updating `gen_registry_scenarios.py`.
   - Before this fix, `gen_registry_scenarios.py` disagreed with all 24 block scenarios in `registry_blocks_items.json`, meaning re-running the generator silently wiped out block/gravity/fluid teardown.

2. **Missing Drift-Check Mode (`tools/difftest/gen_registry_scenarios.py:478-540`, pre-fix)**
   - CLI supported `--dry-run` but had no `--check` flag to assert that `registry_blocks_items.json` matches the generator output in CI.

3. **100% Block & Item Coverage Verified (`tools/difftest/gen_registry_scenarios.py:392-475`)**
   - Reads `.cache/mc-26.3/generated/reports/registries.json` directly (zero hand-typed entry tables) and covers all 1,286 `minecraft:block` entries (24 scenarios, area `15_registries_blocks`) and all 1,658 `minecraft:item` entries (29 scenarios, area `15_registries_items`) = 53 scenarios total, matching `tools/difftest/coverage_report.py:283-294` command parsing (`setblock`, `fill`, `give`).

4. **Non-Blocking Observations (Preserved to Avoid Reshuffling Unowned `registry_blocks_items.json`)**
   - `BLOCK_THEME_RULES` (`gen_registry_scenarios.py:114-126`) lists `"bed"` in `colors_wool_concrete_glass` before `"bedrock"` in `stones_ores_and_minerals`, causing `minecraft:bedrock` to bucket into `registry_blocks_colors_wool_concrete_glass_01`. Not reordered here so committed `registry_blocks_items.json` stays 100% byte-equivalent.
   - `minecraft:item` includes `minecraft:air` (expected from MC 26.3 `registries.json`) and item batches issue 64 `give @s <item> 1` commands without `clear @s` teardown; both are unchanged to preserve exact parity with the committed scenario file.
   - Other large MC 26.3 registries (`entity_type`: 161, `mob_effect`: 40, `potion`: 46, `particle_type`: 128, `sound_event`: 1,991) are outside `registry_blocks_items.json` and covered by dedicated scenario suites.

---

## 2. Fixes Applied (`tools/difftest/gen_registry_scenarios.py`)

- Added the 3 `/fill ... minecraft:air` teardown steps to every generated block scenario in `build_scenarios()`, with dynamic `teardown_top_y = max(72, max_y + 5)` (evaluates to `72` for default `--batch-size 64`, scales safely for larger batches).
- Added `--check` CLI flag to compare generated scenarios against `--out` and exit `1` on drift (`0` when in sync).

---

## 3. Verification

- Ran `python tools/difftest/gen_registry_scenarios.py --check`:
  - `IN SYNC: tools\difftest\scenarios\registry_blocks_items.json matches 53 scenarios (1286 blocks, 1658 items).` (exit 0)
- Ran `python tools/difftest/gen_registry_scenarios.py --dry-run`:
  - `DRY RUN: 53 scenarios (24 block batches covering 1286 blocks, 29 item batches covering 1658 items).` (exit 0)
- *(Per rules, no `goose build`, `goose run`, or `server.jar` executed.)*
