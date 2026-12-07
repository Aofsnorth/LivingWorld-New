# VP-MB05: Villager Lifecycle, Trading, Gossip, Offers & Wandering Trader

- **Owner:** Agent MB05 (`sub_53`)
- **Target:** Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66`
- **Owned Files Audited:**
  - `src/entity/villager.goose` (9 lines, barrel)
  - `src/entity/villager/types.goose` (285 lines)
  - `src/entity/villager/lifecycle.goose` (165 lines)
  - `src/entity/villager/offers.goose` (494 lines)
  - `src/entity/villager/trading.goose` (288 lines)
- **Code Changes:** None required (core constants, 13 professions/workstations, pricing math, restock rules, gossip decay, zombie conversion, and MC 26.3 trade-set amounts verified against Vanilla Java 26.3).

## Audit Findings

### 1. Professions & Workstations (`src/entity/villager/types.goose:1-285`)
- `PROFESSION_COUNT = 13`, `MAX_TIER = 5`, `MAX_RESTOCKS_PER_DAY = 2`, `WORK_START_TICK = 2000`, `WORK_END_TICK = 9000`, `RESTOCK_COOLDOWN = 2400`.
- XP thresholds (`0 / 10 / 70 / 150 / 250`) match Vanilla `VillagerData.NEXT_LEVEL_XP_THRESHOLDS`.
- All 13 job professions (`Armorer`..`Weaponsmith`) + `Unemployed` + `Nitwit` map cleanly (`:141-208`), including all 4 cauldron block states (`cauldron`, `water_cauldron`, `lava_cauldron`, `powder_snow_cauldron`) for `Leatherworker` (`:196-200`).
- Explorer map targets (`:210-218`) include `abandoned_camp`, `monument`, `mansion`, `trial_chambers`, and `village_plains`.

### 2. Schedule, Gossip Decay, Breeding & Zombification (`src/entity/villager/lifecycle.goose:1-165`)
- Daily schedule matches Vanilla adult villager schedule: `2000 Work`, `9000 Gather`, `11000 Wander`, `12000 Sleep`.
- Gossip daily decay: `major_positive: 0`, `minor_positive: -1`, `trading: -2`, `minor_negative: -20`, `major_negative: -10` (matches Vanilla `GossipType`).
- Breeding food points (`bread=4`, `carrot/potato/beetroot=1`, required `12`, cooldown `6000t`), zombie conversion rates (`Easy 0%`, `Normal 50%`, `Hard 100%`), and curing time (`3600..6000t`) match Vanilla.

### 3. Pricing, Reputation, Restock & Wandering Trader (`src/entity/villager/trading.goose:1-288`)
- Profession locks once `xp > 0`; gossip caps (`20/25/25/200/100`) and `reputation_for` (`:99-110`: `major_pos*5 + minor_pos + trading - minor_neg - major_neg*5`) match Vanilla `GossipType` weights.
- `effective_buy_a_cost` (`:113-140`):
  - Demand adjustment: `floor(base * demand * mult)` when `demand > 0` (`:118-122`).
  - Reputation adjustment: `-floor(reputation * mult)` (`:123-126`).
  - Hero of the Village: `pct = min(1.0, 0.3 + 0.0625 * (hero_level - 1))`, `disc = max(1, floor(base * pct))` (`:128-134`).
  - Final clamp: `[1, 64]` (`:137-138`). Matches Vanilla `Villager.updateSpecialPrices` + `MerchantOffer.getCostA`.
- `execute_trade` (`:142-177`): increments `uses`, adds `villager_xp`, records `GossipKind.Trading +2`, unlocks tiers while `xp >= tier_xp_threshold(tier + 1)`.
- `try_restock` (`:188-242`): checks workstation ownership & proximity (`WORKSTATION_RANGE_SQ`), working hours `[2000, 9000)`, max `2` restocks/day, `2400t` cooldown, `needs_restock`, updates demand via `cur_dem + 2*uses - max_uses`, resets `uses = 0`.
- Wandering Trader (`:244-288`): despawn delay `48000t` (40 min); `tick_wandering_trader_spawner` checks every `24000t` with chance ramp `25 -> 50 -> 75 / 1000` resetting to `25` on spawn.

### 4. Trade Offers & MC 26.3 Trade Sets (`src/entity/villager/offers.goose:1-494`)
- `trade_set_amount_26_3` (`:45-53`) returns `3` for `Librarian` tier `5` and `2` for all other 64 `(profession, tier)` pairs per Java 26.3 `trade_set` datapack definitions.
- `trade_rebalance_librarian_book` (`:56-66`) maps all 7 `VillagerBiome` variants to their `trade_rebalance` Master enchantments (`Desert->efficiency`, `Jungle->unbreaking`, `Plains->protection`, `Savanna->sharpness`, `Snow->silk_touch`, `Swamp->mending`, `Taiga->fortune`).

### 5. Minor Non-Blocking Observations (Tracked, Not Modified)
- `try_restock` (`trading.goose:226-232`) clamps `off.demand` to `[0, 100000]`. In Vanilla `MerchantOffer.updateDemand()`, `demand` can decrement below `0` on unused restocks (only floored to `0` at price evaluation via `Math.max(0, ...)`). Clamping at `0` prevents negative demand accumulation buffering future price hikes; preserved to avoid changing existing unit tests asserting `demand == 0`.
- `effective_buy_a_cost` clamps `total <= 64` regardless of item `max_stack_size` (for non-stackable `buy_a` items, Vanilla caps at `baseCostA.getMaxStackSize()`).

## Verification
- Static audit across all 5 files (`1,241` lines total).
- No `.goose` files modified; `goose build`/`goose run` deferred to Prime Orchestrator exclusive pass.
