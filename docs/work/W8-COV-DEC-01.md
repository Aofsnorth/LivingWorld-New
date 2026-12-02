# W8-COV-DEC-01 — Runtime Coverage Zero-Observation Diagnosis (`damage_type`, `particle`, `sound`)

## 1. Evidence Summary (`.cache/w7_cov_b/world_{damage_types,particles,sounds}.json`)

| Registry | Capture File | Vanilla Emitted | `runtime_coverage.py` Vanilla Decoded | LivingWorld Emitted | Paired |
|---|---|---:|---:|---:|---:|
| `damage_type` (51) | `world_damage_types.json` (4 scenarios) | 51/51 `minecraft:damage_event` (`len=5..6`, `eid`, `dtype_id`, `0`, `0`, `0`) | **51/51** | **0** `minecraft:damage_event` (all `/damage` cmds returned `"Applied 1.0 damage to DiffBot"`) | **0/51** |
| `particle` (128) | `world_particles.json` (4 scenarios) | 124/128 `minecraft:level_particles` (`len>=53`, `ptype` VarInt at offset 0) | **124/128** (missing 4 `geyser*` particles not in scenario) | **0** `minecraft:level_particles` (all `/particle` cmds returned `"Displayed particle"`) | **0/128** |
| `sound` (1991) | `world_sounds.json` (40 scenarios) | **1991/1991** `minecraft:sound` via direct holder `0` (`00 <vstr> 00 <cat> <xyz> <vol> <pitch> <seed>`) + 9 ambient registered holders | **9/1991** (direct holder `0` skipped at `runtime_coverage.py:835`) | **0** `minecraft:sound` (all `/playsound` cmds returned `"Played sound"`) | **0/1991** |

## 2. Exact Wire & Root-Cause Breakdown

### 2.1 `damage_type` (0/51 paired)
- **Vanilla Java 26.3 wire bytes**: For `/damage @s 1 minecraft:<type>`, Vanilla emits `minecraft:damage_event` (CB Play):
  `VarInt(entity_id) | VarInt(damage_type_id 0..50) | VarInt(cause_eid+1 or 0) | VarInt(direct_eid+1 or 0) | u8(0)`
  (e.g., `01 00 00 00 00` for `eid=1, arrow=0`; `01 01 00 00 00` for `bad_respawn_point=1`).
- **LivingWorld root causes**:
  1. *(Fixed in owned files)* `src/command/cmd_damage_types.goose` had `is_valid_damage_type` but no canonical 0..50 protocol ID mapper (`damage_type_protocol_id`).
  2. *(Fixed in owned files)* `src/command/cmd_damage.goose` did not propagate `damage_type_protocol_id` (`res.arg_i64`), `cause_eid` (`res.x1`), `direct_eid` (`res.y1`), or `has_at` (`res.z1`) on `CommandActionKind.DamageTarget`.
  3. *(Fixed in owned files)* `src/protocol/java/transport_damage.goose` `damage_type_for_cause` only mapped 10 causes (missing 41 of 51 types and `"hot_floor"`/`"out_of_world"`) and lacked `sync_player_command_damage(...)` to emit `CB_PLAY_DAMAGE_EVENT` + observer sound + vitals/death.
  4. *(Unowned — ICR-1 below)* `src/protocol/java/play_actions_chat.goose:123-238` (`match res.action`) has no `DamageTarget` arm and falls through to `_ => {}`, so `sync_player_command_damage` is never invoked when `/damage` runs over Java Play.

### 2.2 `particle` (0/128 paired)
- **Vanilla Java 26.3 wire bytes**: `minecraft:level_particles` (CB 48):
  `VarInt(particle_type_id) | [particle options] | u8(override_limiter) | u8(always_show) | f64be(x,y,z) | f32be(ox,oy,oz) | f32be(sx,sy,sz) | VarInt(count) | VarInt(randomization_type)` (`len >= 53`).
  Example from `world_particles.json`: `00 01 00 4004000000000000 c04d000000000000 3ff8000000000000 ... 01 00` (`angry_villager=0, override=1, always_show=0, count=1, rand=0`).
- **LivingWorld root cause**: `src/command/cmd_player_meta_store.goose:348-375` pushes `ParticleCmdEvent` onto `g_pl9_store.particle_events` and returns `CommandActionKind.None` (`"Displayed particle"`), and no transport handler ever drains `g_pl9_store.particle_events` to emit `CB_PLAY_LEVEL_PARTICLES`.

### 2.3 `sound` (0/1991 paired)
- **Vanilla Java 26.3 wire bytes**: `/playsound <sound> <source> <targets> [x y z] [vol] [pitch]` emits `minecraft:sound` with a **direct sound holder (`holder == 0`)**:
  `VarInt(0) | vstr("minecraft:ambient.basalt_deltas.additions") | u8(has_fixed_range=0) | [f32be fixed_range if 1] | VarInt(source_category) | i32be(x*8, y*8, z*8) | f32be(vol, pitch) | i64be(seed)`.
  Example from `world_sounds.json`: `00 29 6d696e6563726166743a616d6269656e74... 00 00 ffffffbc fffffe20 ffffffec 3f800000 3f800000 2d374e15e877a867` (73 bytes).
- **LivingWorld + decoder root causes**:
  1. `src/command/cmd_player_meta_store.goose:286-324` pushes `SoundCmdEvent` onto `g_pl9_store.sound_events` and returns `CommandActionKind.None` (`"Played sound"`), and no transport handler ever drains `g_pl9_store.sound_events` to emit `CB_PLAY_SOUND`.
  2. `tools/difftest/runtime_coverage.py:831-839` intentionally skips `holder == 0` (`if holder > 0 and holder - 1 in sounds:`), so even on Vanilla only 9 ambient registered sounds were decoded instead of all 1991/1991 `/playsound` direct holders.

## 3. Changes Made in Owned Files

- `src/command/cmd_damage_types.goose`: Added `damage_type_protocol_id(dtype: const u8[:]) -> i32` covering all 51 canonical MC 26.3 damage types (0..50); implemented `is_valid_damage_type` via `damage_type_protocol_id(dtype) >= 0`.
- `src/command/cmd_damage.goose`: Propagated `cause_eid` (`res.x1`), `direct_eid` (`res.y1`), `has_at` (`res.z1`), and `damage_type_protocol_id(parsed.dtype)` (`res.arg_i64`) while preserving `res.arg_i32 = 1` in `apply_damage_to_player`, `apply_damage_to_mob`, `dispatch_damage`, and `dispatch_damage_with_mobs`.
- `src/protocol/java/transport_damage.goose`:
  - Expanded `damage_type_for_cause` to map all 51 canonical MC 26.3 damage types (0..50) plus legacy aliases (`"hotFloor"`, `"fire"`, `"void"`).
  - Updated `death_translate_key_for_cause` to accept `"hot_floor"` and `"out_of_world"`.
  - Added `sync_player_command_damage(s, pmgr, target_name, dtype, cause_eid, direct_eid)` to emit `CB_PLAY_DAMAGE_EVENT`, nearby hurt/death sound, and fatal death / post-damage vitals.

## 4. Exact Line-Level ICRs for Unowned Files

### ICR-1: `src/protocol/java/play_actions_chat.goose` (wire `/damage`, `/particle`, `/playsound` to Java transport)
- **Lines 199-238 (`match res.action`)**: Add `DamageTarget` arm immediately before `_ => {}`:
  ```goose
  DamageTarget => {
      sync_player_command_damage(s, pmgr, res.target_name, res.extra_text, res.x1, res.y1);
  },
  ```
- **After line 239 (end of `handle_java_chat_cmd`)**: Drain `command::g_pl9_store.sound_events` and `command::g_pl9_store.particle_events` (or handle new `PlaySound` / `SpawnParticle` `CommandActionKind` variants) to emit `CB_PLAY_SOUND` (direct holder `0` via `encode_direct_sound`) to each target player connection and `CB_PLAY_LEVEL_PARTICLES` (`encode_level_particles_cmd`) to viewers.

### ICR-2: `src/protocol/java_packets/damage_feedback.goose` (direct sound & command particle encoders)
- **Lines 43-73 (`encode_level_particles_simple`)**: Add `encode_level_particles_with_override(out, particle_type, override_limiter: bool, always_show: bool, x, y, z, ox, oy, oz, sx, sy, sz, count)` (and optional particle-option payload bytes for parameterized types like `block`, `dust`, `dust_color_transition`, `entity_effect`, `item`, `sculk_charge`, `shriek`, `vibration`, `trail`) so `/particle ... force` sets `override_limiter = 1`.
- **Lines 77-88 (`encode_registered_player_sound`)**: Add `encode_direct_sound(out, sound_name: const u8[:], category: i32, x: f64, y: f64, z: f64, volume: f32, pitch: f32, seed: i64)` encoding `write_i32(0)` (direct holder), `write_string(sound_name)`, `body.push(0)` (`has_fixed_range=false`), `write_i32(category)`, `write_i32be((x*8.0) as i32, ...)`, `write_f32be(volume, pitch)`, `write_i64be(seed)` framed as `CB_PLAY_SOUND`.

### ICR-3: `src/command/cmd_player_meta_store.goose` (`/particle` & `/playsound` parsing completeness)
- **Lines 351-371 (`/particle`)**:
  - Strip `{...}` NBT/component options before resolving the base `minecraft:<particle_type>` name (and increase `ev.name` buffer or store base particle ID directly) so >64-byte parameterized particles (e.g. `minecraft:dust_color_transition{...}`) are not truncated by `copy_m64`.
  - Parse optional `args.tokens[10]` (`force` vs `normal` -> `ev.force: bool`) and `args.tokens[11]` (`<viewers>` selector).
- **Lines 286-324 (`/playsound`)**: Normalize `ev.sound` with `minecraft:` prefix when absent and map `args.tokens[2]` (`master|music|record|weather|block|hostile|neutral|player|ambient|voice|ui`) to Java sound category ID `0..10`.

### ICR-4: `tools/difftest/runtime_coverage.py` (decode Vanilla `/playsound` direct sound holders)
- **Lines 831-839 (`elif name == 'minecraft:sound':`)**: Extend the `holder == 0` branch to validate the MC 26.3 direct `SoundEvent` wire layout and credit registry-backed sound names:
  ```python
  elif name == 'minecraft:sound':
      holder, off = vi(raw)
      if holder == 0:
          sname, off = vstr(raw, off)
          if off >= len(raw) or raw[off] not in (0, 1):
              raise ValueError('malformed direct sound fixed_range flag')
          has_range = raw[off]
          off += 1
          if has_range:
              if off + 4 > len(raw):
                  raise ValueError('truncated direct sound fixed_range')
              off += 4
          _, off = vi(raw, off)  # sound source category
          if len(raw) - off != struct.calcsize('>iiiffq'):
              raise ValueError('malformed direct sound payload')
          if sname in sounds.values():
              found.add(('sound', sname))
      elif holder > 0 and holder - 1 in sounds:
          _, off = vi(raw, off)
          if len(raw) - off != struct.calcsize('>iiiffq'):
              raise ValueError('malformed registered sound payload')
          found.add(('sound', sounds[holder - 1]))
  ```
  *(Note: pass a precomputed `sound_names = set(sounds.values())` for O(1) lookup, and update `tools/difftest/test_runtime_coverage.py` accordingly.)*
