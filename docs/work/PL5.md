# PL5 — Hunger, Saturation, Exhaustion, Natural Regeneration & Status Effect Ticking

- **Branch / Worktree**: `wp/s6-pl5` (`.cache/worktrees/s6-pl5`)
- **Port Range**: `25400-25499`
- **Status**: Completed (5/5 mandatory Goose gates PASS + standalone `test_area10_player` PASS)

## Changes Implemented
1. **Hunger, Exhaustion & Adventure Mode Parity (`src/entity/player/vitals.goose`)**:
   - Enabled hunger ticking, natural regeneration (`natural_health_regeneration`), starvation, `EFFECT_HUNGER`, and `EFFECT_SATURATION` for both Survival (`0`) and Adventure (`2`) modes (previously restricted to Survival only).
   - Added Survival/Adventure-gated player exhaustion helpers: `exhaust_player_move`, `exhaust_player_jump`, `exhaust_player_attack`, `exhaust_player_break_block`.
2. **Status Effect Ticking (`src/entity/player/{types,effects,vitals}.goose`)**:
   - Implemented `EFFECT_HEALTH_BOOST` (`max_health = 20 + 4*(amp+1)` on apply; restores `20.0` and clamps `health <= max_health` on remove/expire/clear).
   - Implemented `EFFECT_ABSORPTION` (`4*(amp+1)` shield on apply, shield-first `apply_absorbed_health_loss`, auto-expiry on depletion).
   - Fixed `EFFECT_POISON` to skip Creative/Spectator, respect absorption shield, and preserve the non-lethal `1.0` HP floor.
   - Verified `EFFECT_INSTANT_HEALTH` (`4 << amp` + 1-tick deferred `queue_command_instant_health` lifecycle), `EFFECT_INSTANT_DAMAGE` (`6 << amp`), `EFFECT_REGEN` (`50 >> amp`), and `EFFECT_WITHER` (`40 >> amp`, lethal).
3. **Tests (`tests/test_area10_player.goose`)**:
   - Added `test_pl5_hunger_regen_and_status_effects`.

## Squad 6 W6 — Live Java 26.3 Oracle Verification & Audit (`wp/s6-w6`)
- **Branch / Worktree**: `wp/s6-w6` (`.cache/worktrees/s6-w6`, base `b72317f`)
- **Port Range / Scratch**: `25500-25599` / `.cache/tmp/S6_w6`
- **Oracle Provenance**: Official Minecraft Java Edition `26.3` `server.jar` (`SHA1: 33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, Protocol `777`)

### Live Java 26.3 Oracle Difftest Results
| Suite / Fixture | Ports (Oracle / LW) | Oracle Contract | Candidate Contract | Parity / Diffs | Notes |
|---|---|---|---|---|---|
| `tools/difftest/absorption_physical_fixture.py` | `25510` / `25512` | **PASS (4/4 phases)** | **PASS (4/4 phases)** | **0 diffs (PASS)** | Shield-first 4.0→2.0→0.0, HP 20.0→20.0→18.0→18.0, `SetHealth` suppressed on absorbed hit, `update_mob_effect`/`remove_mob_effect` ID `21`, `max_absorption` modifiers `[1]`→`[0]`, 0 extra removals on `clear_after`. |
| `difftest.py --scenario player_effect_feedback.json` | `25524` / `25520` | **PASS (0 failures)** | **PASS (0 failures)** | **4 raw-byte diffs** | 1/1 scenario contract pass (HP 20.0→14.0→18.0, exact `instant_health` packet/particle sequence); raw diffs are EID `1` vs `100`, `set_time`/`keep_alive`, and client command `system_chat` echo. |
| `tools/difftest/effect_feedback.py` (`cactus` + tick-trace) | `25530` / `25532` | **PASS (0 failures)** | **PASS (0 failures)** | **0 diffs (`PROFILE_MATCH: True`)** | Exact 7-packet `T+0`/`T+1`/`T+2` command-relative enqueue profile match for 1-tick deferred `instant_health`. Invoked via module functions to stay inside `25500-25599` (see `ICR-PL5-04`). |
| `tools/difftest/effect_feedback.py` (`command --absorption`) | `25534` / `25536` | **PASS (0 failures)** | **FAIL (19 failures)** | **Blocked by `ICR-PL5-02`** | `/damage` mutates player HP internally (`20->14`), but `CommandActionKind.DamageTarget` has no Java protocol handler to emit `damage_event`, `set_health`, or `set_entity_data`. |

### Owned-Path Audit & Fixes (`src/entity/player/effects.goose`, `src/entity/player/types.goose`)
- Verified all 40 `minecraft:mob_effect` registry entries (`1..40` ↔ protocol `0..39`) and `synced_effect_mask: u64` (bits `1..40`) against `.cache/mc-26.3/generated/reports/registries.json` (40/40 exact match).
- Clamped `p.health <= p.max_health` in `apply_effect` when `EFFECT_HEALTH_BOOST` is re-applied at a lower amplifier.
- Reset `p.max_health = 20.0` in `finalize_player_death` so death clears active Health Boost max-HP immediately.
- Updated stale file header comments in `effects.goose` and `types.goose` from 20 to 40 vanilla Java 26.3 status effects.

## Interface Change Requests (ICRs)
- **ICR-PL5-01 (`src/world/hunger.goose`)**: Audit exact Java 26.3 saturation-boosted regeneration exhaustion formula (`min(sat, 6.0)` / 6.0 HP-scaled exhaustion) outside Squad 6 owned paths.
- **ICR-PL5-02 (`src/protocol/java/play_actions.goose`, `src/protocol/java/transport.goose`)**: Handle `CommandActionKind.DamageTarget` (emitted by `/damage` in `src/command/cmd_damage.goose`) to broadcast `minecraft:damage_event`, `minecraft:set_entity_data` (health index 9 / absorption index 17), owner `minecraft:set_health` (suppressed when `p.last_damage_absorbed_only`), and absorption removal/attribute sync on shield depletion. Required for `effect_feedback.py --damage-mode command --absorption` parity.
- **ICR-PL5-03 (`src/protocol/crossplay/sync.goose`, `src/protocol/java/transport.goose`)**: Emit `minecraft:update_attributes` (`minecraft:max_health`) on `EFFECT_HEALTH_BOOST` grant/update/removal/expiry so Java clients display bonus hearts, and re-send `minecraft:update_mob_effect` when an active effect is refreshed with a changed amplifier or duration (`synced_effect_mask` currently tracks 1-bit presence only).
- **ICR-PL5-04 (`tools/difftest/effect_feedback.py`)**: Allow isolated subagent port ranges (e.g., `25500-25599`) or add a `--allow-custom-port` flag rather than hardcoding `39780 <= args.port < 65535` in `main()`.
