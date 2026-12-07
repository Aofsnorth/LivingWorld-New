# VP-PL09 — Scoreboard, Team, Bossbar, Title & Advancement Vanilla Java 26.3 Parity Audit

- **Work Package**: `VP-PL09` (Agent PL09)
- **Target**: Vanilla Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)
- **Owned Paths**: `src/command/handlers/player_meta*.goose`, `src/command/data/advancement*.goose`, `src/command/state/advancement*.goose`, `docs/work/VP-PL09.md`
- **Authoritative Oracle Sources**:
  - `.cache/mc-26.3/generated/reports/commands.json` (`scoreboard`, `team`, `bossbar`, `title`, `advancement` Brigadier trees)
  - `.cache/mc-26.3/generated/data/minecraft/advancement/**/*.json` (126 non-recipe advancements)

---

## 1. 5-Tier Parity Rubric (T0–T4)

| Subsystem | Files Audited | Tier | Rationale |
|---|---|---:|---|
| **Advancement Data (5 tabs)** | `src/command/data/advancement_*.goose` | **T4** | 126/126 non-recipe advancements verified 1:1 against Vanilla 26.3 JSONs (`id`, `parent_id`, `frame_type`, `xp_reward`, `show_toast`, `announce_to_chat`, `hidden`, `icon_item_id`, `0` diffs). |
| **Advancement Command & State** | `src/command/handlers/player_meta.goose`, `src/command/state/advancement*.goose` | **T3** | Full `grant`/`revoke` (`everything`/`only`/`from`/`through`/`until` + greedy criterion), `en_us.json` feedback parity, 128-bit DAG masks, and all Vanilla `inventory_changed` triggers (including `husbandry/froglights` added here). Blocked on `OD-05` cross-file hook in `player_inv.goose` (`ICR-VP-PL09-01`). |
| **`/title`** | `src/command/handlers/player_meta_score.goose` | **T3** | Supports `title`, `subtitle`, `actionbar`, `clear`, `reset`, and `times` with Vanilla `minecraft:time` units (`t`/`s`/`d`) and exact arity enforcement. Raw text component JSON styling is forwarded as plain text. |
| **`/scoreboard`** | `src/command/handlers/player_meta_score.goose` | **T3** | `objectives` (`list`/`add`/`remove`/`setdisplay`/`modify displayname`) and `players` (`get`/`set`/`add`/`remove`/`operation`/`reset`/`enable`/`list`) with Java `Math.floorDiv`/`Math.floorMod`, 32-bit wrap, and `min=0` on `add`/`remove`. Missing `sidebar.team.<color>`, `modify {displayautoupdate,numberformat,rendertype}`, and `players display` (requires unowned `player_meta_store.goose`). |
| **`/team`** | `src/command/handlers/player_meta_score.goose` | **T3** | `list`, `add`, `remove`, `empty`, `join` (including `@s` default), `leave`, `modify {color,friendlyFire,prefix,suffix}` with Vanilla 16 colors + `reset` and no-op error checks. Missing `displayName`, `collisionRule`, `deathMessageVisibility`, `nametagVisibility`, `seeFriendlyInvisibles` (requires unowned `player_meta_store.goose`). |
| **`/bossbar`** *(read-only audit)* | `src/command/state/player_meta_store.goose` *(unowned)* | **T2** | `list`/`add`/`remove`/`get`/`set` work for single-token names and explicit IDs, but truncate multi-word names, omit `minecraft:` ID canonicalization, and skip Vanilla no-op error checks (`ICR-VP-PL09-02`). |

*(Rubric: **T0** Stub/Missing, **T1** Partial/Divergent, **T2** Functional with known spec gaps, **T3** High Vanilla parity with minor/cross-file gaps, **T4** 1:1 Vanilla 26.3 verified.)*

---

## 2. `OD-05` Root Cause Analysis (Advancement Reward XP Missing on `/give`)

- **Symptom (`docs/work/VP-QA03.md:81`, `docs/work/W15-P02.md:50,64`)**: `23` diffs in `tools/difftest/scenarios/registry_items_s2.json` (`batch_04..26`), all `xp_level` (`reference=11`, `candidate=0`).
- **Exact Vanilla Math**: `registry_items_s2_batch_04` executes `/give @s` for `netherite_boots`, `netherite_chestplate`, `netherite_helmet`, `netherite_hoe`, and `netherite_leggings`.
  - `minecraft:husbandry/obtain_netherite_hoe` awards **100 XP** (verified in `advancement_husbandry.goose`, idx `117`).
  - `minecraft:nether/netherite_armor` awards **100 XP** (verified in `advancement_story_nether.goose`, idx `27`).
  - Total `200` XP = **Level 11** (`13/29` progress; cumulative XP for Level 11 is $\sum_{l=0}^{10}(2l+7) = 187$, Level 12 requires `216`).
- **Causal Chain in LivingWorld**:
  1. `advancement_story_nether.goose` (`idx 27`) and `advancement_husbandry.goose` (`idx 117`) already carry `xp_reward: 100`.
  2. `src/command/state/advancement.goose::trigger_inventory_changed` already triggers both `nether/netherite_armor` (all 4 pieces) and `husbandry/obtain_netherite_hoe`, queuing pending bits.
  3. `src/protocol/crossplay/sync_player_state.goose:513-620` already drains pending bits, sums `sp.xp_reward`, calls `experience::add_points(p.xp_state, total_xp)`, and syncs `SetExperience` (Java) / `UpdateAttributes` (Bedrock).
  4. **Missing Link (Unowned File)**: `src/command/handlers/player_inv.goose:216-228` (`/give`) calls `player::give_item(...)` but **never calls** `trigger_inventory_changed(g_advancements, pmgr.players[pidx].username, item_tok)`. Because `player_inv.goose` is outside `VP-PL09` owned paths, the owned side has been hardened (component-stripping in `trigger_inventory_changed`) and the exact 1-line patch is filed below as **`ICR-VP-PL09-01`**.

---

## 3. Edits Applied (Owned Files Only)

1. **`src/command/handlers/player_meta_score.goose`**:
   - Added `parse_title_time_ticks` implementing Vanilla Java 26.3 `minecraft:time (min=0)` duration units (`t`, `s`, `d`, including fractional seconds/days) for `/title <targets> times <fadeIn> <stay> <fadeOut>`.
   - Enforced exact Brigadier arity: `nargs == 5` for `/title times` and `nargs == 2` for `/title clear` / `/title reset` (rejecting trailing tokens).
   - Verified zero redundant `as` casts and zero compiler warnings (`goose check livingworld.goose` clean).
2. **`src/command/state/advancement.goose`**:
   - Added `adv_strip_item_components` inside `trigger_inventory_changed` so item tokens with Java 26.3 `[component=...]` brackets (e.g. from `/give`) match canonical advancement triggers cleanly.
   - Added `husbandry/froglights` (idx `121`, all-of 3 variants: `ochre_froglight`, `pearlescent_froglight`, `verdant_froglight`) to `trigger_inventory_changed`.
3. **`src/command/state/advancement_store.goose`**:
   - Added 3-criterion all-of definitions for idx `121` (`husbandry/froglights`) in `adv_criterion_count` and `adv_criterion_name`.

---

## 4. Remaining Gaps & Cross-File ICRs

- **`ICR-VP-PL09-01` (P1 — Closes `OD-05`, `23` diffs in `registry_items_s2.json`)**:
  - **Target**: `src/command/handlers/player_inv.goose` (inside the `/give` target loop at lines `216-227`, and optionally `/item replace`).
  - **Change**: After `player::give_item(...)` succeeds for `pmgr.players[pidx]`, call:
    ```goose
    let _ = trigger_inventory_changed(g_advancements, pmgr.players[pidx].username, item_tok);
    ```
  - **Effect**: Queues newly earned item advancements (`obtain_netherite_hoe`, `netherite_armor`, etc.) so `sync_player_state.goose` awards the exact Vanilla XP (`200` XP -> `xp_level = 11`) and sends `UpdateAdvancements` + `SetExperience`.
- **`ICR-VP-PL09-02` (P2 — `/bossbar` Brigadier & Canonicalization Parity)**:
  - **Target**: `src/command/state/player_meta_store.goose:441-555`.
  - **Change**: Use `join_args` for `bossbar add <id> <name>` and `bossbar set <id> name <name>`, canonicalize bare bossbar IDs with `minecraft:` prefix, and return Vanilla "Nothing changed" errors when `set` receives the current value.
- **`ICR-VP-PL09-03` (P3 — Extended Scoreboard & Team Storage Fields)**:
  - **Target**: `src/command/state/player_meta_store.goose` (`ScoreObjective`, `ScoreValue`, `TeamRecord`, `PlayerMetaStore`).
  - **Change**: Add fields for `sidebar.team.<color>` display slots, objective `displayautoupdate`/`numberformat`/`rendertype`, per-score `display name`/`numberformat`, and team `displayName`/`collisionRule`/`deathMessageVisibility`/`nametagVisibility`/`seeFriendlyInvisibles` so `player_meta_score.goose` can wire the remaining `commands.json` subcommands.

---

## 5. Verification Status

- **Ran**:
  - `goose check livingworld.goose` — **PASS** (exit `0`, **0 errors, 0 warnings**).
  - `goose format --check` on `player_meta.goose`, `player_meta_score.goose`, `advancement.goose`, `advancement_store.goose` — **PASS**.
  - `python tools/cli/check_deps.py` — **PASS** (`439 .goose files`, `0 violations`, `0 cycles`).
  - Python oracle audit of all 126 advancements in `src/command/data/advancement_*.goose` vs `.cache/mc-26.3/generated/data/minecraft/advancement/` — **PASS** (`126/126`, `0` metadata diffs).
- **Deferred (per mission rules — no `goose build`, `goose run`, `goose test`, or `server.jar`)**:
  - Run `tests/test_area11_commands.goose` and re-run `registry_items_s2.json` difftest after `ICR-VP-PL09-01` is applied in `src/command/handlers/player_inv.goose`.
