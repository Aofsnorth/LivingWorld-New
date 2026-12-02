---
wp: W8-B2-SOUNDS-DIFFS-01
branch: wp/w8-b2-sounds-diffs-01
base_commit: 3e901f6
status: completed
owned_paths:
  - docs/work/W8-B2-SOUNDS-DIFFS-01.md
---

# WP W8-B2-SOUNDS-DIFFS-01: Classification of `world_sounds.json` (98 diffs) & `world_damage_types.json` (3 diffs)

## 1. Executive Summary

| Capture File | Scenarios (With Diffs) | Total Diffs | Classification | Root Cause |
|---|---:|---:|---|---|
| `.cache/w7_cov_b/world_sounds.json` | 40 (33 with diffs, 7 clean) | **98** | **100% Harness Isolation Noise** (98/98) | Vanilla superflat passive mobs (`v_ent = 41..98`, `l_ent = 0`): wandering sheep graze `grass_block` (`9`) -> `dirt` (`10`) at `y = -61` (54 diffs) and random ticks regrow `dirt` -> `grass_block` (`9`) (44 diffs). **0** parity bugs in diffed fields. |
| `.cache/w7_cov_b/world_damage_types.json` | 4 (3 with diffs, 1 masked) | **3** | **100% Genuine LivingWorld Parity Bug** (3/3) + secondary Vanilla regen timing | `src/protocol/java/play_actions_chat.goose:123-238` has no `DamageTarget` arm in `match res.action`, so `/damage @s 1 ...` never calls `sync_player_command_damage` (0 `damage_event`, 0 post-damage `set_health`). Client stays at `20.0` from prior `instant_health` instead of `19.0` (Vanilla `19.0`–`19.83` with saturation regen). |

---

## 2. `world_sounds.json` Full Breakdown (98 Diffs Across 33/40 Scenarios)

Every single one of the **98 diffs** is a `block[x, -61, z]` mismatch where `candidate = None` (LivingWorld had `0` passive mobs and `0` block updates at `y = -61`) and `reference` is either:
- **`10`** (`minecraft:dirt`, `src/gameplay/blocks.goose:14`): **54 diffs** — Vanilla sheep grazing `grass_block` at superflat surface `y = -61`.
- **`9`** (`minecraft:grass_block[snowy=false]`, `src/gameplay/blocks.goose:13`): **44 diffs** — Vanilla random ticks regrowing grass over previously grazed dirt at `y = -61` (the exact same coordinates flip `10` -> `9` across consecutive batches, e.g., `[29,-61,-74]`, `[35,-61,-81]`, `[53,-61,26]`, `[41,-61,23]`, `[34,-61,-80]`, `[11,-61,33]`, `[48,-61,16]`, `[16,-61,38]`).
- **0 diffs** in any other field, Y layer, player state, or packet attribute.

### Per-Scenario Table (`world_sounds.json`)

| Scenario | Total Diffs | `block[y=-61]` `ref=10` (`dirt`) | `block[y=-61]` `ref=9` (`grass_block`) | X Range | Z Range | Classification |
|---|---:|---:|---:|---|---|---|
| `registry_cov_world_sounds_block_01` | 2 | 2 | 0 | `29..35` | `-81..-74` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_block_02` | 3 | 1 | 2 | `29..53` | `-74..26` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_03` | 2 | 0 | 2 | `42..53` | `-68..26` | Harness isolation (grass regrowth) |
| `registry_cov_world_sounds_block_04` | 3 | 3 | 0 | `28..42` | `-74..24` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_block_05` | 3 | 1 | 2 | `35..45` | `-81..16` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_06` | 2 | 2 | 0 | `37..41` | `-83..23` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_block_07` | 2 | 2 | 0 | `30..41` | `-78..33` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_block_08` | 4 | 3 | 1 | `34..49` | `-88..-70` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_09` | 3 | 2 | 1 | `34..56` | `-81..23` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_10` | 3 | 1 | 2 | `29..41` | `-90..33` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_11` | 5 | 4 | 1 | `16..55` | `-78..38` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_12` | 6 | 3 | 3 | `11..50` | `-85..33` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_13` | 5 | 2 | 3 | `11..49` | `-100..33` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_block_14` | 1 | 1 | 0 | `38..38` | `-87..-87` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_01` | 3 | 1 | 2 | `26..55` | `-88..23` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_entity_02` | 3 | 2 | 1 | `16..39` | `-88..38` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_entity_03` | 2 | 2 | 0 | `24..29` | `-83..29` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_04` | 3 | 3 | 0 | `31..36` | `-89..29` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_06` | 2 | 2 | 0 | `15..32` | `-84..6` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_07` | 1 | 1 | 0 | `7..7` | `38..38` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_08` | 2 | 2 | 0 | `35..36` | `-84..-78` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_09` | 3 | 3 | 0 | `18..41` | `-78..26` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_10` | 1 | 1 | 0 | `29..29` | `-94..-94` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_11` | 3 | 3 | 0 | `22..41` | `-78..31` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_12` | 2 | 2 | 0 | `19..46` | `-83..15` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_entity_14` | 5 | 2 | 3 | `11..31` | `-95..39` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_entity_15` | 4 | 0 | 4 | `7..41` | `-78..38` | Harness isolation (grass regrowth) |
| `registry_cov_world_sounds_item_01` | 8 | 1 | 7 | `-1..46` | `-100..34` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_item_02` | 7 | 1 | 6 | `14..40` | `-85..39` | Harness isolation (sheep + grass regrowth) |
| `registry_cov_world_sounds_misc` | 1 | 0 | 1 | `34..34` | `-80..-80` | Harness isolation (grass regrowth) |
| `registry_cov_world_sounds_music` | 2 | 0 | 2 | `20..35` | `-78..36` | Harness isolation (grass regrowth) |
| `registry_cov_world_sounds_music_disc` | 1 | 1 | 0 | `56..56` | `-55..-55` | Harness isolation (sheep grazing) |
| `registry_cov_world_sounds_ui` | 1 | 0 | 1 | `33..33` | `27..27` | Harness isolation (grass regrowth) |
| **7 Zero-Diff Scenarios** (`ambient`, `enchant`, `entity_05`, `entity_13`, `event`, `particle`, `weather`) | 0 | 0 | 0 | — | — | Clean |
| **Total (40 scenarios)** | **98** | **54** | **44** | — | — | **98/98 Harness Isolation Noise** |

---

## 3. `world_damage_types.json` Full Breakdown (3 Diffs Across 3/4 Scenarios)

Each batch runs alternating `effect give @s minecraft:instant_health 1 10 true` and `damage @s 1 minecraft:<type>` commands, **ending on a `/damage @s 1 ...` command**.

| Scenario | Diff Field | Reference (Vanilla) | Candidate (LW) | Vanilla `set_health` Tail & `damage_event` Count | LW `set_health` Sequence & `damage_event` Count | Classification |
|---|---|---:|---:|---|---|---|
| `registry_cov_world_damage_types_batch_01` | *(none — masked)* | `20.0` | `20.0` | `... 19.0 -> 19.833 -> 20.0` (`dmg_ev=16`) | 16x `20.0` (`dmg_ev=0`) | Masked genuine LW parity bug |
| `registry_cov_world_damage_types_batch_02` | `health` | `19.83` | `20.0` | `... 19.0 -> 19.5 -> 19.833` (`dmg_ev=16`) | `[19.0, 20.0 x16]` (`dmg_ev=0`) | Genuine LW parity bug + Vanilla regen |
| `registry_cov_world_damage_types_batch_03` | `health` | `19.33` | `20.0` | `... 19.0 -> 19.167 -> 19.333` (`dmg_ev=16`) | `[19.0, 20.0 x16]` (`dmg_ev=0`) | Genuine LW parity bug + Vanilla regen |
| `registry_cov_world_damage_types_batch_04` | `health` | `19.0` | `20.0` | `[19.333, 20.0, 19.0, 20.0, 19.0, 20.0, 19.0]` (`dmg_ev=3`) | `[19.0, 20.0 x3]` (`dmg_ev=0`) | Genuine LW parity bug |

### Root Cause Proof
- On LivingWorld, `cmd_damage.goose` decrements `p.health` (`20.0 -> 19.0`) and returns `CommandActionKind.DamageTarget`, **but `src/protocol/java/play_actions_chat.goose:123-238` (`match res.action`) has no `DamageTarget` arm and falls through to `_ => {}`**.
- Consequently, `sync_player_command_damage` (`src/protocol/java/transport_damage.goose:130`) is never called: LivingWorld emits **0** `minecraft:damage_event` packets and **0** post-damage `minecraft:set_health` packets.
- The client only receives `set_health(20.0)` from `instant_health` before the final `/damage`, leaving the client snapshot at `20.0` while server-side `p.health` was mutated to `19.0` (proven by batches 02–04 receiving `set_health[0] = 19.0` on reconnect!).
- Meanwhile, Vanilla drops health to `19.0` on every `/damage`, and its saturation regeneration (`+1/6` HP steps: `19.0 -> 19.167 -> 19.333 -> 19.5 -> 19.833 -> 20.0`) partially heals between the final `/damage` and snapshot capture in batches 01–03.

---

## 4. Exact File/Line ICRs

### ICR-1 (Genuine Parity Bug — `src/protocol/java/play_actions_chat.goose:236-238`)
- Wire the missing `DamageTarget` arm in `match res.action` (immediately before `_ => {}` at line 237) to call `sync_player_command_damage(s, pmgr, res.target_name, res.extra_text, res.x1, res.y1);` (already implemented in `src/protocol/java/transport_damage.goose:130`; also tracked in `docs/work/W8-COV-DEC-01.md` ICR-1). This fixes both the 3 `health` diffs and the `0/51` `minecraft:damage_event` observation gap.

### ICR-2 (Harness Isolation — `tools/difftest/scenarios/registry_cov_world_sounds.json`)
- Add setup commands at the start of the suite (or in the scripted harness prologue) to eliminate Vanilla superflat sheep grazing and grass regrowth noise:
  - `gamerule doMobSpawning false`
  - `gamerule doMobGriefing false`
  - `gamerule randomTickSpeed 0`
  - `kill @e[type=!player]`
- This eliminates all **98/98** `block[x,-61,z]` diffs in `world_sounds.json`.

### ICR-3 (Harness Isolation — `tools/difftest/scenarios/registry_cov_world_damage_types.json`)
- Add `gamerule naturalRegeneration false` at the start of `registry_cov_world_damage_types_batch_01..04` so Vanilla does not emit sub-tick fractional saturation regen (`19.167`, `19.333`, `19.5`, `19.833`, `20.0`) between the final `/damage @s 1 ...` and the snapshot, ensuring deterministic `health == 19.0` parity once ICR-1 is wired.
