# VP-NET04: Java 26.3 & Crossplay Entity Spawn/Sync Encoding Audit

- **Agent**: NET04 (`sub_30`)
- **Date**: 2026-12-06
- **Owned paths**: `src/protocol/crossplay/entities.goose`, `src/protocol/crossplay/entities_drops.goose`, `src/protocol/crossplay/entities_effects.goose`, `src/protocol/java_packets/entities.goose`, `src/protocol/java_packets/entity_spawn.goose`, `docs/work/VP-NET04.md`
- **Target parity**: Vanilla Java 26.3 (Protocol 777) & Bedrock crossplay
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Fixes Applied

### 1.1 `src/protocol/java_packets/entity_spawn.goose` — `encode_spawn_mob` (`lines 174-192`)
- **Bug**: Hardcoded `0` for `pitch` and `deg_to_angle(m.yaw)` for `head_yaw` on initial `AddEntity` packets instead of encoding the mob's actual `m.head_pitch` and `m.head_yaw`.
- **Fix**: Replaced hardcoded bytes with `deg_to_angle(m.head_pitch)` and `deg_to_angle(m.head_yaw)` (both guarded against non-finite floats by `deg_to_angle`).

### 1.2 `src/protocol/crossplay/entities.goose` — `sync_mob_entry` (`lines 118-139`)
- **Bug**: After sending quantized relative delta packets (`encode_move_entity_pos` / `encode_move_entity_pos_rot`, fixed-point `1/4096` block step), `sync_mob_entry` overwrote `m.last_sync_x/y/z` with the unquantized raw float `m.x/y/z`. Over repeated sub-1/4096-aligned ticks, rounding residuals accumulate into unbounded client/server positional drift.
- **Fix**: On the relative-delta branch, advance `m.last_sync_x/y/z += (dxi/dyi/dzi as f64) / 4096.0` (matching Vanilla `VecDeltaCodec`, where residuals self-correct on subsequent ticks). The full `encode_entity_position_sync` fallback branch still sets `m.last_sync_x/y/z = m.x/y/z`.

## 2. Verified Findings & Remaining Notes

- **Angle quantization (`src/protocol/java_packets/constants.goose:324-334`, outside owned paths)**: `deg_to_angle(deg: f32) -> u8` checks `is_finite(deg)`, normalizes `d % 360.0` into `[0.0, 360.0)` (mapping `-epsilon` safely to `255`), and computes `(((norm * 256.0) / 360.0) as i32) & 0xFF`. Because `norm >= 0.0`, truncation equals `floor`. Minor note: Vanilla uses `Mth.floor(deg * 256.0f / 360.0f) & 0xFF` in `f32`, which can differ by 1 ULP on exact `k * 360/256` multiples.
- **Pseudo-UUID stride reuse (`src/protocol/java_packets/entity_spawn.goose:280, 333`)**: Both `encode_spawn_java_boat` and `encode_spawn_tnt` call `write_pseudo_uuid(..., 29)` (items use `17`, falling blocks `23`, mobs `31`, minecarts `37`). Distinct entity ID spaces normally avoid collision, though giving boats/TNT separate prime strides (e.g. `41`) is recommended if ID pools ever overlap.
- **Spawn velocity (`entity_spawn.goose:186`)**: `encode_spawn_mob` writes zero `lpVec3` velocity byte (`0`), acceptable for stationary spawns; moving spawns rely on subsequent velocity packets.
- **Delta overflow threshold (`crossplay/entities.goose:118`)**: `abs(dx/dy/dz) < 7.9` conservatively stays within `i16` range `[-32768, 32767] / 4096 = [-8.0, 7.999755859375]`. Overflow falls back to `encode_entity_position_sync` (ID 35) for smooth Java 26.3 interpolation.
- **Java 26.3 `LpVec3` velocity (`java_packets/entities.goose:319-357`)**: `encode_set_entity_motion` sanitizes NaN/Inf, clamps to `±17179869183.0`, quantizes `0..32766`, and packs 6-byte LE/BE + VarInt scale extension (`scale >> 2` when `scale > 3`).
- **`encode_move_entity_rot` (`java_packets/entities.goose:175`)**: Preserved unchanged (`entity_id`, `on_ground`, `yaw`, `pitch` per Java 26.3 wire layout comments).
- **Item drops (`crossplay/entities_drops.goose`)**: `d.id as i32` truncates if `d.id > i32::MAX`. Bedrock `AddItemActor` uses `feet_y` while `MoveActorDelta` uses `feet_y + 0.125` (`BEDROCK_ITEM_Y_OFFSET`).
- **Status effect mapping (`crossplay/entities_effects.goose:27-37`)**: `java_effect_to_bedrock` maps Java IDs `0..32` (returning `0` for Java-only `23, 25, 26, 29`) and returns `0` for all `>= 33` (post-1.21 effects such as `trial_omen`, `raid_omen`, `wind_charged`, `weaving`, `oozing`, `infested` are unmapped; existing tests in `tests/test_area14_crossplay.goose:318-331` and `tests/test_vanilla_parity.goose:4474-4480` validate `0..32`).
- **Legacy broadcast & finiteness (`crossplay/entities.goose`)**: Legacy non-`_dim` helpers (`sync_mobs`, `sync_new_primed_tnt`, `sync_primed_tnt`, `broadcast_tnt_explosion`, `sync_new_minecarts`, `sync_minecarts`) broadcast Java packets to all play connections (while Bedrock filters by dim, except `broadcast_tnt_explosion` passing dim `0`). `sync_primed_tnt_entry` and `sync_minecart_entry` lack `!is_finite` guards prior to encoding.

## 3. Recommended Verification (Pending Build)

- Run crossplay and vanilla parity suites covering `encode_spawn_mob`, `sync_mob_entry` drift across small repeated deltas (e.g. `1000 * 0.0001` blocks), and `test_area14_crossplay` / `test_crossplay` / `test_vanilla_parity`.
