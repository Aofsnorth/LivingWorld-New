# VP-CI06: Workstations Vanilla Java 26.3 Parity Audit

**Owned paths audited:** `src/gameplay/container/workstation_anvil.goose`, `src/gameplay/container/workstations.goose`

---

## 1. Audit Findings (File:Line Citations)

### Anvil (`src/gameplay/container/workstation_anvil.goose`)
- **Prior Work Penalty (`2^n - 1`):** `anvil_prior_work_penalty` (`workstation_anvil.goose:31-35`) computes `(1 << prior_work) - 1` for `prior_work > 0`, clamping `<= 0` to `0` and `>= 15` (`ANVIL_MAX_PRIOR_WORK`) to `32767` (`ANVIL_MAX_PRIOR_PENALTY`). Result prior work (`workstation_anvil.goose:240-244`) updates to `max(left_pw, right_pw) + 1` only when `used_right` is true. Matches Vanilla Java 26.3 `AnvilMenu`.
- **Too Expensive (`40+` cap):** `ANVIL_TOO_EXPENSIVE = 40` (`workstation_anvil.goose:15`). Survival operations with `total_cost >= 40` set `too_expensive = true` and `ok = false` (`workstation_anvil.goose:251-255`), bypassed in Creative (`!creative`). Pure renames without a right-slot input clamp `total_cost` at `39` (`ANVIL_TOO_EXPENSIVE - 1`, `workstation_anvil.goose:234-238`). Matches Vanilla Java 26.3.
- **Material & Item Repair:**
  - Material repair (`workstation_anvil.goose:130-148`) restores `max(1, max_dur / 4)` (25%) per unit at `+1` level per unit consumed; `is_repair_material_for` (`workstation_anvil.goose:37-65`) covers wood/shield (`_planks`), stone (`cobblestone`, `cobbled_deepslate`, `blackstone`), iron/chainmail, gold, diamond, netherite, copper, leather, elytra (`phantom_membrane`), turtle helmet (`turtle_scute`), mace (`breeze_rod`), and wolf armor (`armadillo_scute`).
  - Identical-item repair (`workstation_anvil.goose:151-162`) grants `left_rem + right_rem + (max_dur * 12) / 100` (12% bonus) at `+2` levels.
- **Enchantment Combining & Multipliers:** `anvil_ench_multiplier` (`workstation_anvil.goose:67-103`) implements Vanilla weights (`1/2/4/8`, halved with floor `1` when `from_book`). Combining (`workstation_anvil.goose:165-204`) checks `is_applicable_to_item` before `are_compatible`, charges `+1` per incompatible sacrifice enchantment, upgrades equal levels (`cur + 1` up to `max_level`), and charges `next * mult` only when `cur == 0 || next > cur`.

### Grindstone (`src/gameplay/container/workstations.goose:101-190`)
- Strips non-curse enchantments while preserving `ENCH_BINDING_CURSE` and `ENCH_VANISHING_CURSE` (`strip_non_curse_enchants`, `workstations.goose:116-127`), resets `result_prior_work = 0` (`workstations.goose:183`), and converts an `enchanted_book` with no remaining curses to `minecraft:book` (`workstations.goose:173-176`).
- Two-item repair (`workstations.goose:151-162`) requires matching damageable `item_id` and adds a `5%` durability bonus (`(max_dur * 5) / 100`).
- **Minor Approximation:** `strip_non_curse_enchants` (`workstations.goose:124`) computes `min_xp += e.level * 5` instead of per-enchantment `getMinCost(level)` before randomizing `[ceil(min_xp / 2), min_xp]`.

### Smithing Table (`src/gameplay/container/workstations.goose:192-270`)
- **Netherite Upgrade (`workstations.goose:204-217`, `248-256`):** Upgrades diamond tools/weapons/armor (including `diamond_spear` -> `netherite_spear`) using `netherite_upgrade_smithing_template` + `netherite_ingot`, preserving durability.
- **Armor Trims (`workstations.goose:219-240`, `258-268`):** Supports `*_armor_trim_smithing_template` with all 11 Vanilla trim materials (including `resin_brick`) on armor (`armor_slot > 0 || turtle_helmet`).

### Stonecutter (Missing)
- **Gap:** `minecraft:stonecutter` recipe matching and output calculation are not implemented in `src/gameplay/container/workstations.goose` or elsewhere in `src/gameplay/`.

---

## 2. Fixes Made

- No code edits required in `workstation_anvil.goose` or `workstations.goose` (all implemented Anvil, Grindstone, and Smithing Table mechanics match Vanilla Java 26.3 rules).

---

## 3. Verification Needs

1. Run `goose build` and workstation unit/differential tests (excluded per task rules) to verify existing Anvil, Grindstone, and Smithing Table parity cases.
2. Implement `minecraft:stonecutter` recipe evaluation (requires stonecutting recipe table/registry integration).
3. Optionally replace the `e.level * 5` XP refund approximation in `strip_non_curse_enchants` (`workstations.goose:124`) once `gameplay.enchant` exposes per-enchantment `min_cost(id, level)`.
