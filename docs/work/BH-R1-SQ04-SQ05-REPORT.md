# Bug-Hunter Round 1 Adversarial Audit Report — Squads SQ04 & SQ05 (W15-10)

- **Task**: W15-10 — Read-Only Static & Adversarial Audit (Build-Free)
- **Squads**: SQ04 (Redstone, Pistons, Comparators, Block Physics & Ticks) & SQ05 (Mob AI, Spawning, Despawn, Weather/Biome & Village Mechanics)
- **Baseline Commit**: `3fee7e9` (dirty working tree containing un-committed W14/W15 edits; audited against working-tree state)
- **Candidate Database Export**: `.cache/tmp/bh_r1_sq04_sq05_candidates.json` (24 records compliant with `tools/cli/bug_db.py`)
- **Deduplication Baseline**: `docs/work/bugs.json` (`BH-R1-001`..`BH-R1-016`)

## Executive Summary

| Squad | Total | Confirmed (`root_cause_identified`) | Suspected (`triaged`) | P0 | P1 | P2 | P3 |
|---|---:|---:|---:|---:|---:|---:|---:|
| SQ04 — Redstone & Block Physics | 15 | 15 | 0 | 0 | 2 | 12 | 1 |
| SQ05 — Mob AI & Spawning | 9 | 9 | 0 | 0 | 4 | 5 | 0 |
| **Total** | 24 | 24 | 0 | 0 | 6 | 17 | 1 |

### Priority Highlights (P1)

- **P1 (`BH-R1-CAND-SQ04-01`)**: Opposing piston destroys extended minecraft:piston_head via unguarded _head substring match (`src/world/redstone/pistons_resolve.goose:151`, `src/world/redstone/pistons_resolve.goose:382`, `src/world/redstone/pistons_resolve.goose:441`).
- **P1 (`BH-R1-CAND-SQ04-04`)**: Container-reading comparator stays permanently stuck OFF after side-suppression signal drops (`src/world/redstone/components.goose:306`, `src/world/redstone/components.goose:314`, `src/world/redstone/propagate.goose:374`).
- **P1 (`BH-R1-CAND-SQ05-01`)**: Spectator and dead players prevent natural mob despawn in live brain tick (`src/entity/mob/brain.goose:112`, `src/entity/mob/brain.goose:130`, `src/entity/mob/brain.goose:227`).
- **P1 (`BH-R1-CAND-SQ05-03`)**: mob::is_raining_at_dim ignores biome precipitation, hurting Endermen/Blazes in dry or snowy biomes (`src/entity/mob/physics.goose:30`, `src/entity/mob/physics.goose:51`, `src/entity/mob/physics.goose:208`).
- **P1 (`BH-R1-CAND-SQ05-06`)**: Nether natural spawning is dead across Y=48..126 and probes invalid void Y=-62..-1 (`src/entity/mobspawn.goose:325`, `src/entity/mobspawn.goose:336`, `src/entity/mobspawn.goose:713`).
- **P1 (`BH-R1-CAND-SQ05-09`)**: Village Iron Golem spawner hardcodes slept_recently=true, panic_or_gossip=true over dimension-wide villager count (`src/server/tick_boss_raid.goose:501`, `src/server/tick_boss_raid.goose:503`, `src/server/tick_boss_raid.goose:799`).

---

## Squad SQ04 Findings — Redstone & Block Physics

### `BH-R1-CAND-SQ04-01` — Opposing piston destroys extended minecraft:piston_head via unguarded _head substring match
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `world.redstone.pistons_resolve`
- **Locations**: `src/world/redstone/pistons_resolve.goose:151`, `src/world/redstone/pistons_resolve.goose:382`, `src/world/redstone/pistons_resolve.goose:441`, `src/world/fluid_state.goose:278`
- **Signatures**: `world:redstone:piston:opposing_piston_destroys_piston_head` | `src/world/redstone/pistons_resolve.goose:is_destroyable_by_piston:unguarded_head_substring`
- **Expected**: Piston B is blocked because Vanilla 26.3 PistonBaseBlock.isPushable() treats piston_head as immovable.
- **Observed**: piston_head matches has_sub(name, "_head") and is queued in to_destroy, leaving an orphaned extended piston base.
- **Root Cause**: pistons_resolve.goose:151 omits name != "minecraft:piston_head" (unlike fluid_state.goose:278) and runs before is_immovable_by_piston() at lines 382 and 441.
- **Reproduction**: Extend Piston A facing +X so minecraft:piston_head occupies (x+1,y,z). -> Power opposing/orthogonal Piston B to push into (x+1,y,z). -> Observe is_destroyable_by_piston() fires before is_immovable_by_piston() and destroys piston_head.
- **Notes**: bucket=confirmed; category=redstone.pistons; proposed_fix=Guard line 151 with name != "minecraft:piston_head" and run is_immovable_by_piston() before is_destroyable_by_piston().

### `BH-R1-CAND-SQ04-02` — minecraft:budding_amethyst missing from is_destroyable_by_piston and can be pushed or pulled
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.pistons_resolve`
- **Locations**: `src/world/redstone/pistons_resolve.goose:154`, `src/world/redstone/pistons_resolve.goose:158`
- **Signatures**: `world:redstone:piston:budding_amethyst_pushable` | `src/world/redstone/pistons_resolve.goose:is_destroyable_by_piston:missing_budding_amethyst`
- **Expected**: Vanilla 26.3 assigns PushReaction.DESTROY to budding_amethyst (breaks with no drop when pushed, ignored on sticky retract).
- **Observed**: is_destroyable_by_piston() returns false, allowing budding_amethyst to be pushed and pulled intact.
- **Root Cause**: pistons_resolve.goose:154 only checks has_sub(name, "_amethyst_bud") and omits minecraft:budding_amethyst.
- **Reproduction**: Place minecraft:budding_amethyst in front of a regular or sticky piston and power it. -> Inspect target position after extension.
- **Notes**: bucket=confirmed; category=redstone.pistons; proposed_fix=Add name == "minecraft:budding_amethyst" to is_destroyable_by_piston() with zero item drop.

### `BH-R1-CAND-SQ04-03` — Nether piston Y-bounds capped at y <= 127 despite dimension build height y <= 255
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.pistons_resolve`
- **Locations**: `src/world/redstone/pistons_resolve.goose:256`, `src/world/redstone/pistons_resolve.goose:257`, `src/world/dimension.goose:46`, `src/world/chunk_access.goose:329`
- **Signatures**: `world:redstone:piston:nether_roof_y_capped_127` | `src/world/redstone/pistons_resolve.goose:piston_y_in_bounds:hardcoded_nether_127`
- **Expected**: Vanilla 26.3 the_nether has min_y=0, height=256 (logical_height=128 is only for portals/chorus), so pistons work up to y=255.
- **Observed**: Pistons reject all moves above y=127 in the Nether, disagreeing with chunk_access::dim_max_y(-1) == 255.
- **Root Cause**: pistons_resolve.goose:257 hardcodes y <= 127 matching dimension.goose:46 height: 128 instead of dim_min_y/dim_max_y.
- **Reproduction**: In DIM_NETHER (-1), place and power a piston above the bedrock roof at y=128..254. -> Observe piston_y_in_bounds(-1, 128) returns false.
- **Notes**: bucket=confirmed; category=redstone.pistons; proposed_fix=Use world::dim_min_y(dim)..=world::dim_max_y(dim) in piston_y_in_bounds() and separate height (256) from logical_height (128).

### `BH-R1-CAND-SQ04-04` — Container-reading comparator stays permanently stuck OFF after side-suppression signal drops
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `world.redstone.components`
- **Locations**: `src/world/redstone/components.goose:306`, `src/world/redstone/components.goose:314`, `src/world/redstone/propagate.goose:374`
- **Signatures**: `world:redstone:comparator:stuck_off_after_side_signal_drops_on_container` | `src/world/redstone/components.goose:schedule_comparator_check_dim:hardcoded_container_rear_minus1`
- **Expected**: Vanilla 26.3 ComparatorBlock.checkTickOnNeighbor() reads the real rear container signal and schedules a 2-tick update restoring output.
- **Observed**: want_out computes as 0 == cur_out, so no 2-tick refresh is scheduled and the comparator remains stuck OFF forever.
- **Root Cause**: components.goose:306-321 omits container storage access and passes hardcoded container_rear = -1.
- **Reproduction**: Place a non-empty chest behind a comparator so output > 0. -> Apply side signal 15 so comparator turns OFF (cur_out=0). -> Remove side signal; propagate.goose:374 invokes schedule_comparator_check_dim() which passes container_rear=-1.
- **Notes**: bucket=confirmed; category=redstone.comparator; proposed_fix=Pass container::Store& (or always schedule a 2-tick check when the rear/rear+1 block is a container) in schedule_comparator_check_dim().

### `BH-R1-CAND-SQ04-05` — Empty container behind opaque conductor fails MC-64394 weak-signal (<15) override because csig==0 becomes -1
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.ticks`
- **Locations**: `src/world/redstone/ticks.goose:283`, `src/world/redstone/ticks.goose:290`, `src/world/redstone/components.goose:264`
- **Signatures**: `world:redstone:comparator:empty_container_zero_collapsed_to_minus1` | `src/world/redstone/ticks.goose:tick_comparator_with_containers:zero_to_minus1_sentinel`
- **Expected**: Vanilla 26.3 ComparatorBlock.getInputSignal() prefers a container across one solid block whenever indirect power < 15; an empty container reports 0.
- **Observed**: csig==0 is collapsed to sentinel -1 (absent), so comparator skips the container override and outputs the weak wire power.
- **Root Cause**: ticks.goose:290 conflates container signal 0 with no-container sentinel -1.
- **Reproduction**: Place empty chest -> opaque stone -> comparator. -> Weakly power stone (signal 1..14) and run tick_comparator_with_containers(). -> Observe ticks.goose:290 rewrites csig==0 to -1.
- **Notes**: bucket=confirmed; category=redstone.comparator; proposed_fix=Return -1 from comparator_container_signal_dim() only when no readable container exists; preserve 0 in ticks.goose:290.

### `BH-R1-CAND-SQ04-06` — Comparator container readout omits Brewing Stand and Crafter (brewing_comparator_signal unwired)
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.components`
- **Locations**: `src/world/redstone/components.goose:127`, `src/gameplay/container/types.goose:163`, `src/gameplay/container/workstation_brewing.goose:446`
- **Signatures**: `world:redstone:comparator:missing_brewing_stand_and_crafter_signal` | `src/world/redstone/components.goose:comparator_container_signal_dim:unwired_brewing_and_crafter`
- **Expected**: Vanilla 26.3 comparators output 0..15 for Brewing Stands and 0..9 (filled + disabled slots) for Crafters.
- **Observed**: Comparator always outputs 0 for Brewing Stands and Crafters; brewing_comparator_signal() has zero callers.
- **Root Cause**: container::Store lacks brewing_stands and crafters arrays and comparator_container_signal_dim() omits both.
- **Reproduction**: Place a filled Brewing Stand or Crafter behind a comparator. -> Inspect container::Store (types.goose:163-175) and grep brewing_comparator_signal in src/.
- **Notes**: bucket=confirmed; category=redstone.comparator; proposed_fix=Store Brewing Stand and Crafter block entities in container::Store and wire brewing_comparator_signal() + Crafter slot/disabled count.

### `BH-R1-CAND-SQ04-07` — Redstone torch burnout hard-locks relighting for 160 ticks instead of Vanilla 60-tick history window
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.components_diodes`
- **Locations**: `src/world/redstone/components_diodes.goose:88`, `src/world/redstone/components_diodes.goose:91`, `src/world/redstone/ticks.goose:177`, `src/world/redstone/ticks.goose:185`
- **Signatures**: `world:redstone:torch:burnout_hard_locks_160t_instead_of_60t_window` | `src/world/redstone/components_diodes.goose:record_torch_toggle:burned_until_160t_lockout`
- **Expected**: Vanilla 26.3 RedstoneTorchBlock uses a 60-tick sliding toggle window; external block updates after 60t relight the torch (160t is only the auto-restart delay).
- **Observed**: torch_burnout_remaining_dim() refuses relight for the full 160 ticks.
- **Root Cause**: components_diodes.goose:91 sets burned_until = now_tick + TORCH_BURNOUT_COOLDOWN (160) and ticks.goose:185 hard-blocks relight until it expires.
- **Reproduction**: Trigger a 1-torch burnout clock (>=8 toggles within 60 ticks). -> Remove feedback dust and send a neighbor update at burnout_tick + 65.
- **Notes**: bucket=confirmed; category=redstone.torch; proposed_fix=Check count of toggles within 60 ticks (<8) on relight, keeping 160t strictly for the self-scheduled restart tick.

### `BH-R1-CAND-SQ04-08` — emitted_power_in_dir_dim omits sculk_sensor and calibrated_sculk_sensor despite wire support
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.power`
- **Locations**: `src/world/redstone/power.goose:96`, `src/world/redstone/power_wire.goose:30`, `src/world/redstone/power_wire.goose:47`, `src/world/redstone/power_wire.goose:258`
- **Signatures**: `world:redstone:power:sculk_sensor_emits_zero_power` | `src/world/redstone/power.goose:emitted_power_in_dir_dim:missing_sculk_sensors`
- **Expected**: Vanilla 26.3 SculkSensorBlock.getSignal() (and CalibratedSculkSensorBlock) emits weak power equal to blockstate power (0..15).
- **Observed**: Dust visually connects (power_wire.goose) but receives 0 power because emitted_power_in_dir_dim() omits both blocks.
- **Root Cause**: power.goose lacks cases for minecraft:sculk_sensor and minecraft:calibrated_sculk_sensor.
- **Reproduction**: Place an active sculk_sensor or calibrated_sculk_sensor with power=12 beside redstone dust. -> Trigger propagation and inspect adjacent dust power.
- **Notes**: bucket=confirmed; category=redstone.power; proposed_fix=Return the integer power property (0..15) for both sculk sensor blocks on weak-signal queries in emitted_power_in_dir_dim().

### `BH-R1-CAND-SQ04-09` — Double slabs (type=double) excluded from RSK_OPAQUE_COND by name-only slab check
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.types`
- **Locations**: `src/world/redstone/types.goose:403`, `src/world/redstone/types.goose:405`, `src/world/redstone/types.goose:409`
- **Signatures**: `world:redstone:power:double_slab_non_conductive` | `src/world/redstone/types.goose:classify_block:name_only_slab_exclusion`
- **Expected**: Vanilla 26.3 double slabs are full opaque redstone conductors (isRedstoneConductor == true).
- **Observed**: All double slabs are classified as non-conductive half-slabs, blocking repeater strong power and failing to cut vertical dust.
- **Root Cause**: types.goose:405 excludes any block whose name contains "slab" without checking blockstate type == "double".
- **Reproduction**: Place minecraft:stone_slab[type=double] between a powered repeater and redstone dust. -> Observe dust stays unpowered.
- **Notes**: bucket=confirmed; category=redstone.power; proposed_fix=Include slabs in RSK_OPAQUE_COND when blockstate property type == "double".

### `BH-R1-CAND-SQ04-10` — TNT ignites from any adjacent powered redstone wire including parallel lines, dots, and wire beneath
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.propagate`
- **Locations**: `src/world/redstone/propagate.goose:278`, `src/world/redstone/propagate.goose:281`, `src/world/redstone/propagate.goose:290`
- **Signatures**: `world:redstone:tnt:ignites_from_unconnected_or_below_wire` | `src/world/redstone/propagate.goose:tnt_wire_fallback_6dir`
- **Expected**: Vanilla 26.3 TntBlock uses level.hasNeighborSignal(pos): parallel dust lines, unconnected dots (1.16+), and dust below TNT do NOT ignite it.
- **Observed**: Any powered wire in any of the 6 cardinal neighbors ignites TNT.
- **Root Cause**: propagate.goose:278-290 adds a raw 6-neighbor wire_power > 0 fallback bypassing directional wire emission.
- **Reproduction**: Run a powered redstone line parallel to TNT (or place powered dust directly under TNT at y-1). -> Observe propagate.goose:278-290 ignites the TNT.
- **Notes**: bucket=confirmed; category=redstone.devices; proposed_fix=Remove the 6-direction wire fallback at propagate.goose:278-290 and rely strictly on is_block_powered_dim().

### `BH-R1-CAND-SQ04-11` — Unconditional QC air-gap wakeup immediately extends pistons without a neighbor update, breaking BUD switches
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.redstone.propagate`
- **Locations**: `src/world/redstone/propagate.goose:93`, `src/world/redstone/propagate.goose:96`, `src/world/redstone/propagate.goose:119`
- **Signatures**: `world:redstone:qc:unconditional_air_gap_wakeup_breaks_bud` | `src/world/redstone/propagate.goose:push_qc_neighbors:synthetic_y_minus_2_wakeup`
- **Expected**: Vanilla 26.3 quasi-connectivity (MC-108) only activates when the piston/dispenser/dropper receives a neighbor block update (enabling BUD switches).
- **Observed**: Synthetic air-gap pushes immediately extend pistons across air when (x,y+2,z) or (x+-1,y+1,z) changes power.
- **Root Cause**: propagate.goose:93-119 unconditionally enqueues cy-2, ny-1, and nny-1 on every redstone propagation.
- **Reproduction**: Place a piston at (10,64,84) with air at (10,65,84) and power (10,66,84) without updating any neighbor of (10,64,84). -> Observe immediate extension (masked in bp8_qc_and_1tick_spitting by placing stone at (10,64,85) in the same batch).
- **Notes**: bucket=confirmed; category=redstone.qc; proposed_fix=Remove synthetic cy-2/ny-1/nny-1 pushes in propagate.goose:93-119 while keeping the pos.above() QC check on normal neighbor updates.

### `BH-R1-CAND-SQ04-12` — waterSourceConversion and lavaSourceConversion gamerules are ignored by fluid flow
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.fluid_flow`
- **Locations**: `src/world/fluid_flow.goose:196`, `src/command/state/gamerule.goose:54`, `src/command/state/gamerule.goose:55`, `src/command/state/gamerule.goose:106`, `src/command/state/gamerule.goose:107`
- **Signatures**: `world:fluid:gamerule:source_conversion_rules_ignored` | `src/world/fluid_flow.goose:fluid_tick:hardcoded_not_is_lava_source_conversion`
- **Expected**: Vanilla 26.3 WaterFluid/LavaFluid canConvertToSource() consults RULE_WATER_SOURCE_CONVERSION and RULE_LAVA_SOURCE_CONVERSION.
- **Observed**: Water always converts to infinite source and lava never converts; both gamerules have zero readers outside gamerule.goose.
- **Root Cause**: fluid_flow.goose:196 hardcodes if !is_lava && adj_sources >= 2.
- **Reproduction**: Set /gamerule waterSourceConversion false (or lavaSourceConversion true) and remove a corner from a 2x2 pool. -> Allow fluids to tick.
- **Notes**: bucket=confirmed; category=fluid.gamerules; proposed_fix=Pass waterSourceConversion and lavaSourceConversion into fluid tick and gate line 196 on the matching rule.

### `BH-R1-CAND-SQ04-13` — Waterlogged blocks lack canPassThroughWall face-occlusion checks and leak through solid slab/stair faces
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.fluid_flow`
- **Locations**: `src/world/fluid_flow.goose:245`, `src/world/fluid_flow.goose:261`, `src/world/fluid_flow.goose:317`, `src/world/fluid_flow.goose:334`
- **Signatures**: `world:fluid:waterlogged:leaks_through_solid_slab_and_stair_faces` | `src/world/fluid_flow.goose:spread_fluid:missing_can_pass_through_wall_check`
- **Expected**: Vanilla 26.3 FlowingFluid.canPassThroughWall() blocks outflow through full solid faces of slabs, stairs, and closed trapdoors.
- **Observed**: Water leaks downward through bottom slabs and horizontally out solid stair backs.
- **Root Cause**: fluid_flow.goose:245-261 and 317-334 omit directional face-occlusion checks for origin exit and destination entry faces.
- **Reproduction**: Suspend a waterlogged bottom slab over air, or place a waterlogged stair with air behind its solid back face. -> Let fluid flow tick.
- **Notes**: bucket=confirmed; category=fluid.waterlogging; proposed_fix=Add face_occludes_fluid(blk, dir) for slabs, stairs, and trapdoors and check both exit and entry faces before spreading.

### `BH-R1-CAND-SQ04-14` — Empty bucket cannot scoop water from waterlogged blocks or bubble_column (Java & Bedrock)
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `world.fluid_flow`
- **Locations**: `src/world/fluid_flow.goose:427`, `src/world/fluid_flow.goose:436`, `src/protocol/java/play_world_items.goose:365`, `src/protocol/bedrock/play_blocks_items.goose:454`
- **Signatures**: `world:fluid:bucket:cannot_scoop_waterlogged_or_bubble_column` | `src/world/fluid_flow.goose:raycast_source_dim:exact_water_lava_id_only`
- **Expected**: Vanilla 26.3 BucketItem.use() drains waterlogged=true blocks (to waterlogged=false) and bubble_column (to air), filling a water_bucket.
- **Observed**: Raycast and both protocol empty-bucket handlers ignore waterlogged blocks and bubble_column.
- **Root Cause**: raycast_source_dim(), play_world_items.goose:365-378, and play_blocks_items.goose:454-469 match only exact blocks::WATER || blocks::LAVA.
- **Reproduction**: Target a waterlogged slab/stair/fence or minecraft:bubble_column with an empty bucket on Java or Bedrock. -> Observe bucket stays empty.
- **Notes**: bucket=confirmed; category=fluid.bucket; proposed_fix=Extend raycast_source_dim() and share a try_pickup_fluid_dim() helper handling waterlogged=true and bubble_column.

### `BH-R1-CAND-SQ04-15` — fire_tick reuses source humidity flag instead of evaluating destination biome humidity in spread loop
- **Severity**: `P3` | **Status**: `root_cause_identified` | **Module**: `world.fire_tick`
- **Locations**: `src/world/fire_tick.goose:429`, `src/world/fire_tick.goose:459`
- **Signatures**: `world:fire:spread:reuses_source_humidity_across_biome_border` | `src/world/fire_tick.goose:fire_tick:source_humid_reused_in_spread_loop`
- **Expected**: Vanilla 26.3 FireBlock.tick() calls level.isHumidAt(targetPos) per candidate (nx,ny,nz) inside the spread box.
- **Observed**: Source (x,y,z) humidity is reused for every candidate target cell across the biome border.
- **Root Cause**: fire_tick.goose:429 computes humid once outside the 3x6x3 loop and reuses it at line 459.
- **Reproduction**: Place fire beside a dry/humid biome boundary with oak planks across the border inside the 3x6x3 spread volume. -> Inspect fire_tick.goose:429,459.
- **Notes**: bucket=confirmed; category=fire.spread; proposed_fix=Call is_humid_at(w, dim, nx, ny, nz) per valid candidate at fire_tick.goose:459.


---

## Squad SQ05 Findings — Mob AI & Spawning

### `BH-R1-CAND-SQ05-01` — Spectator and dead players prevent natural mob despawn in live brain tick
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `entity.mob.brain`
- **Locations**: `src/entity/mob/brain.goose:112`, `src/entity/mob/brain.goose:130`, `src/entity/mob/brain.goose:227`, `src/entity/mob/physics.goose:399`
- **Signatures**: `entity:mob:despawn:spectator_and_dead_players_prevent_despawn` | `src/entity/mob/brain.goose:tick_single_mob_with_scratch:unfiltered_min_dist_passed_to_despawn`
- **Expected**: Vanilla 26.3 Mob.checkDespawn() excludes spectators and dead players; mob despawns immediately >128 blocks.
- **Observed**: brain.goose:227 passes unfiltered has_online/min_dist_sq, contradicting physics.goose:399.
- **Root Cause**: Unfiltered distance (skipping only !online || dim!=m.dim) is passed to despawn_system_with_dist() at L227.
- **Reproduction**: Place spectator (gamemode==3) or dead (!alive) player within 16 blocks of a hostile mob while living non-spectators are >128 blocks away. -> Tick tick_single_mob_with_scratch().
- **Notes**: bucket=confirmed; category=mob.despawn; proposed_fix=Track despawn_has_player/despawn_min_sq skipping !alive and gamemode==3 and pass them at L227.

### `BH-R1-CAND-SQ05-02` — Active combat target resets no_player_ticks = 0 beyond 32 blocks, blocking soft 1/800 despawn
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mob.physics`
- **Locations**: `src/entity/mob/physics.goose:373`, `src/entity/mob/physics.goose:374`, `src/entity/mob/physics.goose:375`, `src/entity/mob/physics.goose:380`
- **Signatures**: `entity:mob:despawn:active_target_blocks_random_despawn_over_32` | `src/entity/mob/physics.goose:despawn_system_with_instant_dist:target_id_resets_idle`
- **Expected**: Vanilla 26.3 Mob.checkDespawn() increments noActionTime at dist>=32 regardless of active target.
- **Observed**: no_player_ticks resets to 0 every tick while target_entity_id>=0, blocking 1/800 random despawn.
- **Root Cause**: physics.goose:374 appends || m.target_entity_id >= 0 to nearest_sq <= rand_sq.
- **Reproduction**: Aggro a mob with >32-block follow range so target_entity_id>=0 and stand 35..60 blocks away for >600t.
- **Notes**: bucket=confirmed; category=mob.despawn; proposed_fix=Remove || m.target_entity_id >= 0 from physics.goose:374.

### `BH-R1-CAND-SQ05-03` — mob::is_raining_at_dim ignores biome precipitation, hurting Endermen/Blazes in dry or snowy biomes
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `entity.mob.physics`
- **Locations**: `src/entity/mob/physics.goose:30`, `src/entity/mob/physics.goose:51`, `src/entity/mob/physics.goose:208`, `src/world/fire_tick.goose:257`
- **Signatures**: `entity:mob:environment:is_raining_at_ignores_biome_precipitation` | `src/entity/mob/physics.goose:is_raining_at_dim:missing_biome_precipitation_gate`
- **Expected**: Vanilla 26.3 Level.isRainingAt(pos) returns false in NONE/SNOW biomes (matching fire::is_raining_at at fire_tick.goose:257).
- **Observed**: Returns true globally under open sky, dealing rain damage in dry/snowy biomes and misreporting wetness.
- **Root Cause**: physics.goose:30-33 checks only w.raining and sky exposure without biome precipitation.
- **Reproduction**: Set /weather rain in desert (Precipitation.NONE) or snowy plains (SNOW) and spawn Enderman/Blaze under open sky.
- **Notes**: bucket=confirmed; category=mob.environment; proposed_fix=Delegate mob::is_raining_at_dim() to shared biome-aware world::is_raining_at() matching fire_tick.goose:257-272.

### `BH-R1-CAND-SQ05-04` — Undead sunburn uses 60t fire instead of 160t, never damages helmets, and uses tod < 12000 instead of skyDarken < 4
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mob.physics`
- **Locations**: `src/entity/mob/physics.goose:43`, `src/entity/mob/physics.goose:64`, `src/entity/mob/brain.goose:437`, `src/entity/mob/brain.goose:438`
- **Signatures**: `entity:mob:sunburn:wrong_duration_helmet_durability_and_daylight_gate` | `src/entity/mob/physics.goose:sunburn:60t_no_helmet_damage_tod_12000`
- **Expected**: Vanilla 26.3 checks skyDarken < 4 (~12541 clear, off in thunder), sets 160t (8s) fire, and damages helmets by nextInt(2).
- **Observed**: Sets 60t (3s) fire, stops at tod=12000, and helmets never lose durability.
- **Root Cause**: physics.goose:64 hardcodes fire_ticks=60, L43 skips helmet wear, brain.goose:438 checks tod < 12000.
- **Reproduction**: Expose bare and helmeted Zombies to sun at tod=1000, tod=12200, and during thunderstorms.
- **Notes**: bucket=confirmed; category=mob.sunburn; proposed_fix=Set fire_ticks=160, deduct r.rand_int(2) helmet durability, and check sky_darken < 4.

### `BH-R1-CAND-SQ05-05` — Charged Creeper (power 6.0) and flint-and-steel ignition are unwired dead code
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mob.hostile_a`
- **Locations**: `src/entity/mob/hostile_a.goose:70`, `src/entity/mob/hostile_a.goose:83`, `src/entity/mob/brain.goose:322`, `src/entity/mob/types.goose:409`
- **Signatures**: `entity:mob:creeper:charged_and_flint_steel_ignite_unwired` | `src/entity/mob/hostile_a.goose:tick_creeper_fuse:zero_callers_missing_entity_fields`
- **Expected**: Vanilla 26.3 charged Creepers explode at power 6.0 (lightning), and flint_and_steel/fire_charge permanently ignites them.
- **Observed**: Creepers always explode at power 3.0 and cannot be ignited with flint-and-steel.
- **Root Cause**: tick_creeper_fuse() has 0 callers; MobEntity lacks charged/ignited; brain.goose:322 hardcodes def.explosion_power.
- **Reproduction**: Inspect MobEntity (no charged/ignited fields, only last_ignited_net); grep tick_creeper_fuse (0 callers).
- **Notes**: bucket=confirmed; category=mob.creeper; proposed_fix=Add charged/ignited fields, wire tick_creeper_fuse(), lightning charging, flint-and-steel interact, and 2x power.

### `BH-R1-CAND-SQ05-06` — Nether natural spawning is dead across Y=48..126 and probes invalid void Y=-62..-1
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `entity.mobspawn`
- **Locations**: `src/entity/mobspawn.goose:325`, `src/entity/mobspawn.goose:336`, `src/entity/mobspawn.goose:713`, `src/entity/mobspawn.goose:716`
- **Signatures**: `entity:mobspawn:nether_dead_zone_y48_126_and_negative_y_probe` | `src/entity/mobspawn.goose:find_underground_spawn_y_dim:hardcoded_min_y_and_y47_cap`
- **Expected**: Vanilla 26.3 NaturalSpawner samples uniformly across [0, 128] in the Nether, populating Y=1..126.
- **Observed**: Surface hits bedrock roof (hm_y+1=128, rejected); underground helper caps start_y<=47 and probes down to -62.
- **Root Cause**: mobspawn.goose:713-716 uses bedrock heightmap; L325-336 hardcodes chunk::MIN_Y+2 (-62) and start_y<=47.
- **Reproduction**: Stand in DIM_NETHER (-1) on ledges/fortresses at Y=60..115 and run natural spawn ticks.
- **Notes**: bucket=confirmed; category=mob.spawning; proposed_fix=Use world::dim_min_y(dim) and sample Nether Y uniformly in [0, 126].

### `BH-R1-CAND-SQ05-07` — doInsomnia gamerule ignored; Phantoms spawn on night 1 right after sleeping via flat 1/32 roll
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mobspawn`
- **Locations**: `src/entity/mobspawn.goose:471`, `src/entity/mobspawn.goose:480`, `src/entity/mobspawn.goose:691`, `src/entity/mob/hostile_b.goose:68`, `src/command/state/gamerule.goose:42`
- **Signatures**: `entity:mobspawn:phantom_ignores_doinsomnia_and_72000t_timer` | `src/entity/mobspawn.goose:try_spawn_phantom_for_player:flat_roll_no_insomnia_gate`
- **Expected**: Vanilla 26.3 PhantomSpawner requires doInsomnia=true and TIME_SINCE_REST>=72000 with probability (t-72000)/t.
- **Observed**: Flat 1/32 roll spawns Phantoms on night 1 right after sleeping and with doInsomnia false.
- **Root Cause**: doInsomnia (gamerule.goose:42) has 0 callers; PHANTOM_INSOMNIA_TICKS=72000 (hostile_b.goose:68) is unused.
- **Reproduction**: Set /gamerule doInsomnia false or sleep, then stand outside on night 1 (tod=13500).
- **Notes**: bucket=confirmed; category=mob.spawning; proposed_fix=Gate on doInsomnia, track per-player ticks_since_rest (>=72000t, reset on sleep/death), and apply Vanilla timer/prob.

### `BH-R1-CAND-SQ05-08` — Passive creature spawning runs every 5 ticks (80x too fast) and blocks torch-lit night spawns
- **Severity**: `P2` | **Status**: `root_cause_identified` | **Module**: `entity.mobspawn`
- **Locations**: `src/server/tick_state.goose:34`, `src/entity/mobspawn.goose:682`, `src/entity/mobspawn.goose:739`
- **Signatures**: `entity:mobspawn:passive_period_5t_and_blocks_lit_night_spawns` | `src/entity/mobspawn.goose:spawn_tick:5t_cadence_and_not_is_night_gate`
- **Expected**: Vanilla 26.3 runs CREATURE spawning every 400 ticks and allows grass spawns whenever raw light > 8 (even at night).
- **Observed**: Runs every 5 ticks (80x faster) and hard-blocks night spawns via !is_night regardless of block light.
- **Root Cause**: MOB_SPAWN_PERIOD_TICKS=5 lacks a separate 400t creature gate; mobspawn.goose:682,739 checks !is_night.
- **Reproduction**: Check respawn cadence (5t vs 400t) and test a torch-lit grass pad (light>=9) at midnight (tod=18000).
- **Notes**: bucket=confirmed; category=mob.spawning; proposed_fix=Gate CREATURE spawns on w.age % 400 == 0 and replace !is_night with raw_brightness > 8.

### `BH-R1-CAND-SQ05-09` — Village Iron Golem spawner hardcodes slept_recently=true, panic_or_gossip=true over dimension-wide villager count
- **Severity**: `P1` | **Status**: `root_cause_identified` | **Module**: `server.tick_boss_raid`
- **Locations**: `src/server/tick_boss_raid.goose:501`, `src/server/tick_boss_raid.goose:503`, `src/server/tick_boss_raid.goose:799`, `src/server/tick_boss_raid.goose:802`, `src/server/tick_boss_raid.goose:808`, `src/server/tick_boss_raid.goose:814`, `src/entity/mob/golem.goose:139`
- **Signatures**: `entity:mob:golem:village_spawn_hardcodes_sleep_gossip_global_count` | `src/server/tick_boss_raid.goose:tick_boss_raid_and_spawners:hardcoded_true_true_dim_vcnt`
- **Expected**: Vanilla 26.3 requires 3 panicked or 5 gossiping villagers within 10 blocks who slept within 24,000t.
- **Observed**: Iron Golems spawn without beds, panic/gossip, or clustering — even in Nether and End.
- **Root Cause**: tick_boss_raid.goose:503,802,808,814 uses global dim_vcnt and literal true, true for sleep and panic/gossip.
- **Reproduction**: Spawn 3 scattered villagers with no beds/zombies in Overworld, Nether, or End and wait 200t.
- **Notes**: bucket=confirmed; category=mob.golem; proposed_fix=Track per-villager last_slept_tick and panic/gossip, cluster within 10 blocks, and pass real flags.

