---
id: W8-B2-WIRE-01
owner: worker
branch: wp/w8-b2-wire-01
status: done
deps:
  - W8-COV-DEC-01
---

# W8-B2-WIRE-01 — Wire `/damage`, `/particle`, and `/playsound` to Java 26.3 Play Packets

## Brief
Implements ICR-1, ICR-2, and ICR-3 from `docs/work/W8-COV-DEC-01.md` to connect `/damage`, `/particle`, and `/playsound` (plus `/stopsound`) to live Java Edition 26.3 Play-state wire packets (`CB_PLAY_DAMAGE_EVENT`, `CB_PLAY_LEVEL_PARTICLES`, `CB_PLAY_SOUND`, `CB_PLAY_STOP_SOUND`), unlocking runtime coverage parity across all 51 damage types, 128 particle types, and 1,991 sounds.

## Changes (Owned Paths Only)
- `src/protocol/java/play_actions_chat.goose` (ICR-1):
  - Added `DamageTarget` arm in `match res.action` calling `sync_player_command_damage(s, pmgr, res.target_name, res.extra_text, res.x1, res.y1)`.
  - Drained `command::g_pl9_store.sound_events` after `handle_java_chat_cmd` dispatch to emit `CB_PLAY_SOUND` (direct holder `0` via `java_packets::encode_direct_sound`) or `CB_PLAY_STOP_SOUND` to each target player connection and cleared the queue via `command::pl9_clear_sound_events()`.
  - Drained `command::g_pl9_store.particle_events` after dispatch to emit `CB_PLAY_LEVEL_PARTICLES` (via `java_packets::encode_level_particles_with_override`) respecting `ev.force` and optional `ev.viewers` selector, and cleared the queue via `command::pl9_clear_particle_events()`.
- `src/protocol/java_packets/damage_feedback.goose` (ICR-2):
  - Added `encode_level_particles_with_override(...)` supporting `override_limiter`, `always_show`, and MC 26.3 default option payloads for parameterized particle kinds (`BlockState`, `Dust`, `DustColorTransition`, `EntityEffect`, `ItemStack`, `SculkCharge`, `Shriek`, `Vibration`, `Trail`); routed `encode_level_particles_simple(...)` through it.
  - Added `encode_direct_sound(...)` encoding direct sound holder `0`, `sound_name`, `has_fixed_range=0`, `category`, fixed-point `(x, y, z) * 8`, `volume`, `pitch`, and `seed` framed as `CB_PLAY_SOUND`.
- `src/command/cmd_player_meta_store.goose` (ICR-3):
  - Added `strip_particle_options`, `particle_type_protocol_id` (all 128 canonical Java 26.3 particle IDs `0..127`), `sound_source_category_id` (`0..10`), and `normalize_sound_id` (`minecraft:` prefix normalization).
  - Extended `SoundCmdEvent` (`sound: u8[..128]`, `source_id: i32 = 0`) and `ParticleCmdEvent` (`particle_id: i32 = -1`, `force: bool = false`, `viewers: u8[..32] = ""`) with backwards-compatible defaults.
  - Updated `/particle` to strip `{...}` options before copying/resolving the particle name and parse optional `force|normal` (`tokens[10]`) and `<viewers>` (`tokens[11]`).
  - Updated `/playsound` and `/stopsound` to normalize sound IDs with `minecraft:` and map sound source categories `0..10`.
- `docs/work/W8-B2-WIRE-01.md`: Added this work-package report.

## Verification Results
All checks ran inside `D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-WIRE-01`:
- `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area13_fx1_sounds.goose` — **PASS** (`[PASS] test_area13_fx1_sounds (3 suites)`)
- `goose run tests/test_area13_fx2_particles.goose` — **PASS** (`[PASS] test_area13_fx2_particles (3 suites)`)
- `goose build -o livingworld.exe livingworld.goose` — **PASS** (binary built cleanly and removed before commit)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2181 internal import edges`, 0 violations, 0 cycles)

## ICRs
None. All three ICRs (`ICR-1`, `ICR-2`, `ICR-3`) from `W8-COV-DEC-01` were implemented within owned paths; `ICR-4` (`tools/difftest/runtime_coverage.py`) remains owned by its separate coverage WP.
