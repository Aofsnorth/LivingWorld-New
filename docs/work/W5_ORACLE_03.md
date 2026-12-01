# W5-ORACLE-03 — Containers, Crafting & Workstations Live Java 26.3 Oracle Verification (CG1–CG10)

- **Branch / Worktree**: `wp/w5-oracle-03` (`.cache/worktrees/w5_oracle_03`) from `main @ 5cfecc3`
- **Owned Paths**: `src/gameplay/container/*`, `src/gameplay/crafting/*`, `tools/difftest/scenarios/*`, `docs/work/W5_ORACLE_03.md`
- **Oracle**: Official Java `26.3` `server.jar` (`SHA-1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `--oracle-memory 768M`)
- **Port Range**: `21200–21299`

## 1. Live Paired Java 26.3 Oracle Difftest Results

| Suite | Scenarios | Pass (0 diffs) | Diffs | Saved JSON Report |
| :--- | :---: | :---: | :---: | :--- |
| `tools/difftest/scenarios/containers_crafting.json` | 3 | 3 | 0 | `.cache/tmp/w5_oracle_03/containers_crafting.json` |
| `tools/difftest/scenarios/enchant_anvil_brewing.json` | 3 | 3 | 0 | `.cache/tmp/w5_oracle_03/enchant_anvil_brewing.json` |
| `tools/difftest/scenarios/cg1_cg10_containers_workstations.json` (new) | 9 | 6 | 3 | `.cache/tmp/w5_oracle_03/cg1_cg10_reverify.json` |

### New CG1–CG10 Scenarios Added (`tools/difftest/scenarios/cg1_cg10_containers_workstations.json`)
All 9 new scenarios teleport the bot in-reach (`tp @s 0.5 64.0 0.5`) onto a stone platform (`y=63`) so `interact` and `container_click` actually open windows and mutate containers on both servers:
- `cg1_furnace_blast_smoker_in_reach` — **0 diffs** (opened windows `14/10/22`, shift-clicked `raw_iron` + `coal`, furnace transitioned to lit state `6887`).
- `cg2_enchant_table_15_bookshelves_in_reach` — **0 diffs** (15 bookshelves, XP level 30, opened window `13`, shift-clicked pickaxe + lapis).
- `cg3_anvil_grindstone_smithing_in_reach` — **0 diffs** (opened windows `8/15/21`, XP level 32, anvil shift-click).
- `cg4_brewing_stand_in_reach` — **1 external diff** (`block[2,64,0]` `11189` vs `11193`; window `11` matched; see ICR-1).
- `cg5_crafting_table_and_crafter` — **1 external diff** (`block[2,64,2]` `35499` vs `35500`; windows `12/7` matched; see ICR-2).
- `cg6_storage_containers_and_hopper` — **1 external diff** (`block[0,64,2]` `24099` vs `24100`; all 5 windows `2/16/2/20/2` matched; see ICR-3).
- `cg7_beacon_and_workstations` — **0 diffs** (3x3 iron pyramid + beacon, loom, stonecutter, cartography_table, lectern, jukebox; opened windows `9/18/24/23`).
- `cg8_misc_block_entities` — **0 diffs** (composter `pumpkin_pie` -> level 1 `25101`, cauldron `water_bucket` -> level 3 `11197`, campfire, decorated_pot, chiseled_bookshelf).
- `cg9_cg10_inventory_clicks_chest` — **0 diffs** (chest window `2`, left-click pickup, right-click place-1, half-split, shift-click quick-move).

## 2. Owned-Path Fixes
- `src/gameplay/container/block_entities.goose`: Fixed `composter_chance_percent` vanilla 26.3 tiers — replaced non-compostable `minecraft:flower_pot` with `minecraft:flowering_azalea` in the 85% tier, and removed duplicate `minecraft:sugar_cane` from the 65% tier so it reaches the vanilla 50% tier.

## 3. Interface Change Requests (Outside Owned Paths)
All 3 remaining diffs in `cg1_cg10_containers_workstations.json` require wiring existing `src/gameplay/container/*` and `src/gameplay/crafting/*` logic into protocol/redstone layers outside `W5-ORACLE-03` owned paths:

1. **ICR-1 — Brewing Stand `has_bottle_0/1/2` Block State Sync (`src/protocol/java/play_actions_slots.goose`, `src/protocol/java/play_actions_quickmove.goose`)**:
   - **Diff**: `cg4_brewing_stand_in_reach` — `block[2,64,0]` vanilla `11189` (`has_bottle_0=true`) vs LivingWorld `11193` (`has_bottle_0=false`).
   - **Requested Change**: Call existing `container::brewing_bottle_mask` after brewing stand slot mutations (`slots 0..2`) and broadcast the updated `minecraft:brewing_stand[has_bottle_0=...,has_bottle_1=...,has_bottle_2=...]` block state.
2. **ICR-2 — Crafter Redstone `triggered` State & Pulse Wiring (`src/world/redstone/devices.goose`)**:
   - **Diff**: `cg5_crafting_table_and_crafter` — `block[2,64,2]` vanilla `35499` (`triggered=true`) vs LivingWorld `35500` (`triggered=false`) when adjacent `redstone_block` is placed.
   - **Requested Change**: On redstone neighbor update for `minecraft:crafter`, update `triggered` block property and invoke existing `crafting::crafter_pulse`.
3. **ICR-3 — Barrel `open` Block State Toggle (`src/protocol/java/play_world.goose`)**:
   - **Diff**: `cg6_storage_containers_and_hopper` — `block[0,64,2]` vanilla `24099` (`open=true`) vs LivingWorld `24100` (`open=false`) on interact.
   - **Requested Change**: Toggle `minecraft:barrel[open=true]` when opened and `open=false` when last viewer closes.
4. **CG10 Bedrock Note**: Live BDS `1.26.66` oracle comparison for Bedrock `ItemStackRequest` remains blocked on NetherNet transport per `docs/BLOCKERS.md`.
