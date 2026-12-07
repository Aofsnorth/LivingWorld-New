# VP-QA04 — Raw Packet, Sound & Observer Feedback Parity Audit

**Agent:** QA04 (`VP-QA04`)  
**Date:** 2026-12-06  
**Owned path:** `docs/work/VP-QA04.md` (read-only audit; zero source edits; no `goose build`, `goose run`, or `server.jar` executed)  
**Scope:** `tools/difftest/damage_feedback.py`, `tools/difftest/difftest_core.py`, `tools/difftest/difftest.py`, sibling `tools/difftest/` feedback/oracle fixtures, `tools/difftest/scenarios/`, and `tests/`.  
**Oracle Registry Baseline (`.cache/mc-26.3/generated/reports/`):** `144` Java 26.3 play/clientbound packets, `1,991` `sound_event` entries, `128` `particle_type` entries, `51` `damage_type` entries.

---

## Executive Summary

Targeted two-client Java damage fixtures capture raw hex payloads faithfully via `TraceBot`, and `tools/difftest/difftest_core.py` enforces a strict session-only whitelist (`NORMALIZER_WHITELIST_KEYS`). However, **live differential parity across raw packets, sounds, particles, animations, and observers has major structural blind spots**:

1. **`difftest_core.py` is dead code in live runners** — zero production harnesses (`difftest.py`, `damage_feedback.py`, `drowning_feedback.py`, `effect_feedback.py`, `fuzzer.py`, `tick_lockstep.py`) import it, contradicting `docs/work/VP-F04.md:49`.
2. **Scripted difftest and fuzzing ignore nearly all wire feedback** — `Java263Bot._handle_play_packet` decodes only `16 / 144` (`11.1%`) play/clientbound packet IDs, and `diff_snapshots()` skips `raw_packets`, `pos`, `entities`, `containers`, `xp_total`, `saturation`, `xp_progress`, and all sound/particle/animation/event packets. As a result, all `40` sound scenarios (`2,031` steps), `4` particle scenarios (`132` steps), and `4` damage-type scenarios (`114` steps) pass with zero diffs even if every sound and particle packet is dropped.
3. **`damage_feedback.py` omits critical sound/HUD/metadata fields** — `check_contact_feedback()` never decodes `category`, `x/y/z`, `volume`, `pitch`, `seed`, or payload length on hurt sounds; skips `x/y/z` and `seed` on lava burn sounds; skips `food` and `saturation` on `minecraft:set_health`; and requires `set_entity_data` health to be the sole field in the packet.
4. **Four feedback packet families have zero difftest coverage** — `minecraft:stop_sound`, `minecraft:level_event`, `minecraft:block_event`, and `minecraft:block_destruction` appear `0` times across `tools/difftest/*.py`.
5. **Bedrock and crossplay lack real audio/FX/vitals diffing** — `Bedrock2666Bot` never updates `self.health` or `self.food` (frozen at `20.0` / `20`), discards decoded `PlaySound` values, omits `animate_packets` and decode errors from `snapshot()`, and `difftest.py` skips all two-client feedback drivers whenever `edition != "java"`.
6. **Goose tests rely heavily on helper constants or packet-ID-only checks** — Area 13 FX tests assert helper logic or `buf.len > 0` (`test_area13_fx3_anim_meta.goose:22,25`), loopback death tests assert packet IDs without decoding payloads (`test_area10_player.goose:688-754`), and `7` of `15` `encode_*` functions in `src/protocol/java_packets/damage_feedback.goose` have zero direct unit tests.

---

## Coverage Matrix

| Surface | Raw Wire Capture | Sound Fields (`cat/xyz/vol/pitch/seed`) | Particles (`level_particles` / options) | Animations & Events (`animate`/`hurt_animation`/`entity_event`) | Metadata (`set_entity_data`) | Observer Role | Tick Enqueue Order |
|---|---|---|---|---|---|---|---|
| `difftest_core.py` | Key-only dict diff (no hex decoding) | Not normalized (good), **unused in live runs** | Not wired | Not wired | Not wired | N/A | Preserved (unused) |
| `difftest.py` (`diff_snapshots`) | Captured only with `--capture-raw`; **never diffed** | None | None | None | None | Single-client only | None |
| `damage_feedback.py` (`check_contact_feedback`) | Retained via `TraceBot` | Hurt: **ID only**. Burn: `cat/vol/pitch` range (no `xyz/seed`) | None | `hurt_animation == 0` only | Single-field `0x09` health exact match only | Victim + Observer | Only via `--damage-trace-dir` (lava `stop_health=4.0` only) |
| `drowning_feedback.py` | Retained via `TraceBot` | `id/cat/vol/pitch/pos` exact (**no `seed`**, skips other IDs) | None | `entity_event` (bubble) + `hurt_animation` | Air (`0x01`) + health (`0x09`) | Victim + Observer | Yes (`tick_summary`) |
| `effect_feedback.py` | Retained via `TraceBot` | **None** | Metadata `0x0a` `entity_effect` color only | `hurt_animation` absence during heal | Exact bytes for `instant_health`; suffix for absorption | Owner + Observer | Yes (`tick_evidence`) |
| `s7_world_systems_fx_oracle.py` | `--capture-raw` count map | Printed only; **not in `hard_pass`** | Printed only; **not in `hard_pass`** | None | Printed only; **not in `hard_pass`** | Single-client only | None |
| `runtime_coverage.py` | Parses `--capture-raw` presence | Length + ID only (**no `cat/xyz/vol/pitch/seed`**) | ID + `>=53B` check (**no options**; legacy 47B fallback) | None | N/A | Single role target | None |
| `melee_combat_fixture.py` (standalone) | Retained | **Name only** (drops `cat/xyz/vol/pitch/seed`/packet type) | `(name, count, raw_hex)` | `hurt_animation` **count only**; `animate`/swing **not compared** | Decoded, **not compared** | Victim + Attacker (**no 3rd observer**) | Motion timeline only |
| `fire_contact_fixture.py` (standalone) | Retained | `holder/cat/xyz/vol` (drops `pitch` without range check, no `seed`; assumes `holder != 0`) | None | `entity_event` in wire slice | Entity ID stripped, body compared | Victim + Observer | Enqueue offsets |
| `absorption_physical_fixture.py` (standalone) | Retained | Decoded, **not compared** | Decoded, **not compared** | Decoded, **not compared** | `absorption` & `health` floats | Owner + Observer | None |
| `respawn_lifecycle_fixture.py` (standalone) | Retained | Decoded, **not compared** | None | `entity_event` status codes only | Timeline names only | Owner + Observer | Timeline order |
| `fall_damage_fixture.py` / `fatal_fall_fixture.py` (standalone) | Retained | Decoded (`round(..., 4)`), **no `compare` function** | None | Decoded, **no `compare` function** | Decoded, **no `compare` function** | Owner + Observer | None |
| `bedrock_bot.py` | **None** (`raw_packets` absent) | `PlaySound` framing validated, **values discarded** | None | `AnimatePacket` decoded, **omitted from `snapshot()`** | None | Single-client only | None |

---

## 1. Audit of `tools/difftest/damage_feedback.py` (`426` lines)

**Verified strengths:**
- `TraceBot._handle_play_packet` (`damage_feedback.py:26-34`) records every play packet's mapped name (falling back to `str(pid)` for unknown IDs) and full unmodified hex payload before calling `super()`.
- `drain()` (`damage_feedback.py:52-64`) polls victim and observer sockets concurrently via `select.select` instead of serial pumping.
- `compare_contact_traces()` (`damage_feedback.py:330-352`) explicitly fails closed on clock, window count, health, and raw packet mismatches rather than silently stripping entity IDs or seeds.
- `_resolve_reports_dir()` (`damage_feedback.py:195-198`) resolves `.cache/mc-26.3/generated/reports` relative to `__file__`, avoiding CWD sensitivity.

**Blind spots & defects:**

| Severity | Finding | Evidence (`file:line`) | Impact |
|---|---|---|---|
| **P0** | **Hurt sound fields completely unverified** | `damage_feedback.py:237-238` | Checks only `holder == sound_id + 1`. Never validates `category`, `x/y/z` quantized coordinates, `volume`, `pitch`, `seed`, or payload byte length. A truncated, muted (`volume=0`), mis-categorized, or mis-positioned hurt sound passes. |
| **P0** | **Lava burn sound ignores coordinates and seed** | `damage_feedback.py:239-248` | Unpacks `_, _, _, volume, pitch, _ = struct.unpack_from(">iiiffq", body, off)` (`line 246`), validating `category == 7`, `volume == 0.4`, and `2.0 <= pitch <= 2.4` (`line 247`), but discards `x, y, z` and `seed`. |
| **P0** | **Spurious/other sounds & inline sounds ignored** | `damage_feedback.py:235-250` | Only counts `minecraft:sound` where `holder == sound_id + 1` (or `burn_id` for lava). Extra wrong hurt sounds, inline direct sounds (`holder == 0`), `minecraft:sound_entity`, and `minecraft:stop_sound` are silently ignored. |
| **P0** | **Zero particle, animation, or combat-event verification** | `damage_feedback.py:201-278` | Never inspects `minecraft:level_particles`, `minecraft:level_event`, `minecraft:entity_event`, `minecraft:animate`, `minecraft:set_entity_motion`, `minecraft:game_event`, or `minecraft:player_combat_kill`. Only asserts `0` `minecraft:hurt_animation` packets (`lines 228-231`). |
| **P1** | **`SetHealth` drops `food`, `saturation`, and trailing bytes** | `damage_feedback.py:265, 276` | Matches `body[:4] == health` only; never decodes `food` (VarInt), `saturation` (f32), or verifies packet length. Hunger exhaustion regressions from damage pass undetected. |
| **P1** | **Rigid single-field health metadata matching** | `damage_feedback.py:255-261` | Requires `body == eid + b"\x09\x03" + health + b"\xff"`. Non-health metadata (on-fire bit `0x00`, air supply `0x01`, pose `0x06`, absorption `0x11`, effect particle list `0x0a`) is completely unchecked—and bundled packets combining `0x09` with another field (e.g., actual oracle body `010903419000000a1100ff` in `test_damage_metadata.py:19`) are missed or rejected. |
| **P1** | **Hardcoded environmental `damage_event` payload** | `damage_feedback.py:217, 226` | Hardcodes `eid + encode_varint(damage_id) + b"\0\0\0"` (`source_cause_id=0`, `source_direct_id=0`, `has_source_position=0`). Cannot validate attacker-sourced or positioned damage. |
| **P1** | **Observer intra-hit ordering unchecked (non-lava)** | `damage_feedback.py:268` | Only asserts `sum(first < i < end for i in sounds) != 1` between damage events; does not enforce whether observer `sound` precedes or follows `set_entity_data` (lava checks burn ordering at `lines 274-277`). |
| **P1** | **Narrow hazard & scenario coverage (`5/51` supported, `3/51` scheduled)** | `damage_feedback.py:178-192`; `scenarios/player_damage_feedback.json:1-68` | `_HAZARD_DAMAGE_TYPES` covers only `cactus`, `magma`, `lava`, `fire`, `water`. `player_damage_feedback.json` schedules only `3` (`cactus`, `magma`, `lava`); `fire` and `water` are absent. Missing `sweet_berry_bush`, `freeze`, `wither_rose`, `campfire`, `on_fire`, `thorns`, `lightning_bolt`, `stalagmite`, `falling_anvil`, `in_wall`, `cramming`, `starve`, `magic`, `sonic_boom`, `explosion`, `out_of_world`, etc. |
| **P1** | **`--damage-types` probe blocked for LivingWorld** | `damage_feedback.py:114-129, 378-379` | CLI explicitly errors when `--binary` is paired with `--damage-types` (`"--damage-types currently requires the official Java oracle"`), preventing candidate parity checks across the `51` damage types. |
| **P1** | **Nonlethal flat damage assumption** | `damage_feedback.py:210, 258` | Hardcodes `damage_per_hit = 4.0 if lava else 2.0 if hazard == "water" else 1.0` and `20.0 - hit * damage_per_hit`. Breaks on lethal clamping to `0.0`, armor, resistance, absorption, or difficulty scaling; verifies zero death feedback. |
| **P1** | **Guaranteed clock mismatch on cactus scenario** | `scenarios/player_damage_feedback.json:2-21`; `damage_feedback.py:170, 333-334` | `magma` and `lava` set `"wall_clock": true`, while `cactus` omits it. Oracle records `clock = "oracle_step_with_player_ticks"` vs candidate `"wall_clock"`, guaranteeing a `clock` diff in `compare_contact_traces()`. LivingWorld lacks tick-step lockstep (`drain(0.05)` wall clock at `line 156`). |
| **P2** | **`compare_contact_traces` truncates at first packet diff; CLI `--check-feedback` skips it** | `damage_feedback.py:338-347, 368-375` | Raw hex differs on first session-varying field (`victim_eid`, `keep_alive_id`, sound `seed`) and only reports `first_difference` index per window, masking subsequent wire bugs. Meanwhile `--check-feedback` only runs `check_contact_feedback()`. |
| **P2** | **Damage type IDs inferred from sorted filenames** | `damage_feedback.py:281-313, 325-326` | Uses alphabetical stem index of `data/minecraft/damage_type/*.json` rather than decoding the server's live Configuration-phase `minecraft:registry_data` packet. |
| **P2** | **Zero unit tests for `check_contact_feedback` or `compare_contact_traces`** | `tools/difftest/test_damage_metadata.py:1-87` | Only tests `decode_metadata()` and `load_feedback_registry()`. No negative-control unit tests verify that `check_contact_feedback()` catches bad sounds, missing metadata, or ordering bugs. |

---

## 2. Audit of `tools/difftest/difftest_core.py` (`167` lines)

**Verified strengths:**
- `NORMALIZER_WHITELIST_KEYS` (`difftest_core.py:17-30`) strictly whitelists only `12` session-specific keys (`uuid`, `player_uuid`, `entity_uuid`, `timestamp`, `timestamp_ms`, `wall_time_ms`, `keep_alive_id`, `keepalive_id`, `player_name`, `username`, `server_brand`, `brand`). Zero gameplay, RNG, tick, sound, or packet-order keys are masked (verified by `test_tick_lockstep.py:198-200`).
- Strict `type(a) is not type(b)` (`difftest_core.py:74`) catches `bool` vs `int` and `list` vs `tuple` coercions.
- `normalize_trace_whitelist_only()` (`difftest_core.py:33-48`) handles `dict`, `list`, and `tuple`, and `minimize_steps_ddmin()` (`difftest_core.py:115-167`) implements balanced, memoized Zeller `ddmin`.

**Blind spots & defects:**

| Severity | Finding | Evidence (`file:line`) | Impact |
|---|---|---|---|
| **P0** | **Completely disconnected from all live difftest harnesses** | Repo-wide grep; `test_difftest_core.py:13`; `test_tick_lockstep.py:15`; `docs/work/VP-F04.md:49` | Only imported by `2` unit tests. `difftest.py`, `damage_feedback.py`, `drowning_feedback.py`, `effect_feedback.py`, `fuzzer.py`, and `tick_lockstep.py` **never call** `normalize_trace_whitelist_only()`, `diff_traces()`, or `minimize_steps_ddmin()`, contradicting `VP-F04.md:49`. |
| **P1** | **Blind to session fields inside raw hex `payload` strings** | `difftest_core.py:33-48`; `damage_feedback.py:34`; `difftest.py:481` | Wire captures serialize packets as `{"packet": "...", "payload": "<hex>"}`. Key-name normalization cannot decode or mask embedded `uuid`, `keep_alive_id`, or `brand` bytes inside raw hex, forcing fixtures to write inconsistent ad-hoc projections. |
| **P2** | **Unscoped recursive key replacement erases intra-trace aliasing** | `difftest_core.py:38` | `if str(k) in NORMALIZER_WHITELIST_KEYS` replaces every matching key at any depth with the same literal `"<NORM:k>"`, losing referential identity (e.g., whether two `entity_uuid` fields point to the same or different entities within one trace). |
| **P2** | **Index-locked list diffing without alignment** | `difftest_core.py:87-91` | Walks `range(min(len(a), len(b)))` strictly by index; one extra keepalive or chunk packet shifts all downstream indices into cascading false `value_mismatch` reports. |
| **P2** | **IEEE-754 `-0.0` vs `+0.0` and NaN payload collapse** | `difftest_core.py:93-95` | `math.isnan(a) and math.isnan(b)` collapses differing NaN bit patterns, and Python `a != b` treats `-0.0 == +0.0` (relevant if decoded floats such as hurt yaw or velocity differ in sign bit). |

---

## 3. Main Harness, Fuzzer, FX Oracle, Coverage & Bedrock Blind Spots

### 3.1 `tools/difftest/difftest.py` (`1,889` lines) & `fuzzer.py`
- **Only `16 / 144` (`11.1%`) Java play/clientbound packets decoded** (`difftest.py:482-591`): `Disconnect`, `KeepAlive`, `Ping`, `ChunkBatchFinished`, `Login`, `PlayerPosition`, `BlockUpdate`, `SectionBlocksUpdate`, `LevelChunkWithLight`, `AddEntity`, `SetHealth`, `SetExperience`, `OpenScreen`, `ContainerSetContent`, `TickingState`, `TickingStep`. **Zero decoding** for `sound`, `sound_entity`, `stop_sound`, `level_particles`, `level_event`, `entity_event`, `hurt_animation`, `animate`, `damage_event`, `set_entity_data`, `set_entity_motion`, `block_event`, `block_destruction`, `update_mob_effect`, `remove_mob_effect`, `system_chat`, `boss_event`, `set_title_text`, `game_event`, `explode`, `container_set_slot`, `remove_entities`.
- **Silent field drops & rounding inside `Java263Bot`**:
  - `raw_packets` strips `minecraft:level_chunk_with_light` hex to `""` (`difftest.py:480`) and **drops unknown packet IDs** (`if pkt_name:` at `line 477`).
  - `PlayerPosition` rounds `x/y/z` to 3 decimals and drops velocity/yaw/pitch (`line 502`).
  - `AddEntity` rounds `x/y/z` to 2 decimals and drops `uuid`, velocity, rotation, `head_yrot`, and data (`lines 542-546`).
  - `SetHealth` rounds `hp`/`sat` to 2 decimals (`lines 553-555`); `SetExperience` rounds `prog` to 3 decimals (`line 562`).
  - `OpenScreen` drops window `title` (`lines 567-569`); `ContainerSetContent` stores only slot `count`, dropping item contents and `state_id` (`lines 574-577`).
  - `snapshot()` (`difftest.py:641-663`) **omits parsed `saturation`, `xp_progress`, `packet_counts`, `tick_rate`, `tick_frozen`, and `tick_step_events`**.
- **`diff_snapshots()` drops most of `snapshot()`** (`difftest.py:956-993`): compares only `("logged_in", "health", "food", "xp_level", "chunks_received_gt0")` (`xp_level` dropped in cross-edition), `block_updates` (key presence only in cross-edition at `line 979`; clipped by `scenario_bounds` at `lines 976-977`), and `open_windows` types (length only in cross-edition at `line 987`). **Completely ignores `raw_packets`, `pos`, `xp_total`, `entities`, `containers`, `disconnected_reason`, and `open_windows[*].window_id`.** `fuzzer.py:63, 1176` inherits every one of these blind spots by calling `diff_snapshots()`.
- **`check_expectations()` only checks 3 keys** (`difftest.py:996-1014`): `logged_in`, `min_open_windows`, `min_block_updates`.
- **Registry sound/particle/damage scenarios are effectively no-op parity gates**:
  - `scenarios/registry_cov_world_sounds.json`: `40` scenarios, `2,031` steps, `driver=None`.
  - `scenarios/registry_cov_world_particles.json`: `4` scenarios, `132` steps, `driver=None`.
  - `scenarios/registry_cov_world_damage_types.json`: `4` scenarios, `114` steps, `driver=None`.
  All run through default single-client `diff_snapshots()`, which **never inspects a single sound, particle, or `damage_event` packet**.
- **`--damage-trace-dir` metadata & motion gate restricted to one scenario** (`difftest.py:1833`): skips all `java_damage_feedback` scenarios except `hazard == "lava" and stop_health == 4.0`. `cactus`, `magma`, `fire`, and `water` get zero enqueue-tick metadata/motion gating.
- **Two-client feedback drivers skipped for Bedrock & crossplay** (`difftest.py:1604, 1645, 1678`): immediately marked `skipped` when `args.edition != "java"`.
- **`java_effect_feedback` hardcodes `absorption_requested: False`** (`difftest.py:1665`): absorption shield checks in `effect_feedback.py:286-329` never run via `difftest.py`.

### 3.2 `tools/difftest/s7_world_systems_fx_oracle.py` (`294` lines)
- Sends `/playsound minecraft:block.stone.break ...` and `/particle minecraft:sweep_attack ...` (`lines 61-62`) and counts `12` packet types (`lines 238-252`), **but `hard_pass` (`lines 269-280`) omits `minecraft:sound`, `minecraft:level_particles`, `minecraft:set_entity_data`, `minecraft:game_event`, `minecraft:boss_event`, `minecraft:set_title_text`, `minecraft:set_objective`, `minecraft:initialize_border`, and `minecraft:set_border_size`**. Exits `0` even if LivingWorld emits `0` sound and `0` particle packets. Single-client only; zero payload checks.

### 3.3 `tools/difftest/runtime_coverage.py` (`1,285` lines)
- Presence-only validator, not an oracle-vs-candidate field comparator.
- `minecraft:sound` / `minecraft:sound_entity` (`lines 865-895`): checks tail size (`>iiiffq` / `>ffq`) and discards `category` (`line 880`), `fixed_range`, `entity_id`, `x/y/z`, `volume`, `pitch`, and `seed`.
- `minecraft:level_particles` (`lines 940-954`): checks only `ptype` at offset `0` and `off + 52 <= len(raw)`. Never decodes particle-specific options (`block_state`, `dust`, `dust_color_transition`, `item`, `sculk_charge`, `shriek`, `vibration`, `entity_effect`, `trail`, `tinted_leaves`), nor coordinates, offsets, speed, `count`, or `randomization_type`. Also retains a legacy `47`-byte synthetic layout branch (`47 <= len(raw) < 53`, reading `ptype` at offset `46`).

### 3.4 `tools/difftest/bedrock_bot.py` & `crossplay_e2e_fixture.py`
- `Bedrock2666Bot._handle_game_packet` (`bedrock_bot.py:598-729`) decodes `14` packets and has **no `raw_packets` capture**.
- `PK_PLAY_SOUND` (`bedrock_bot.py:647-672`) validates framing and **discards `_name`, `_x`, `_y`, `_z`, `Volume+Pitch` (`pos += 8`), `_loop_cnt`, `_bypass`, handle, and playback pos** without recording them anywhere.
- **Zero decoding** for `LevelSoundEvent`, `LevelEvent`, `LevelEventGeneric`, `SpawnParticleEffect`, `ActorEvent`, `SetActorData`, or `UpdateAttributes`.
- `self.health = 20.0` and `self.food = 20` (`bedrock_bot.py:293-294`) are **never mutated anywhere in the file** — Bedrock vs BDS `health`/`food` diffs are silently constant `20.0`/`20`.
- `snapshot()` (`bedrock_bot.py:790-807`) **omits `animate_packets`, `animate_decode_errors`, and `cereal_decode_errors`**.

---

## 4. Secondary Feedback Fixtures (`tools/difftest/`)

Six high-value standalone fixtures are **not dispatched by `difftest.py`** (manual invocation only): `melee_combat_fixture.py`, `fire_contact_fixture.py`, `fall_damage_fixture.py`, `fatal_fall_fixture.py`, `absorption_physical_fixture.py`, and `respawn_lifecycle_fixture.py`. Additional per-fixture blind spots:

- **`drowning_feedback.py`**: Strongest sound/HUD/order check (`category`, `volume`, `pitch`, `position`, `food`, `saturation` at `lines 163-175`), but drops `seed` (`line 165`), skips any sound where `registered != sound_id + 1` (`line 110`), skips `level_particles`/`sound_entity`/`animate` (`line 122`), and **decodes `recovery, recovery_errors` (`line 141`) without checking either in `failures`** (`line 182` checks `errors` only).
- **`effect_feedback.py`**: Zero `minecraft:sound` / `minecraft:sound_entity` / `minecraft:level_particles` assertions (`lines 228-330`). Absorption mode checks `victim_attributes_raw` and `victim_damage_events` non-empty without validating attribute IDs/values or damage types (`lines 317-320`). Hardcodes `instant_health` ID `05` and `entity_effect` particle ID `1c` (`lines 260, 269-270`). `compare()` (`lines 333-345`) returns coarse string labels (`"damage.owner"`) with no packet index or diff payload.
- **`damage_metadata.py`**: Filters solely to `damage_event` and `set_entity_data` (`lines 97, 108`), and reads `Path(".cache/mc-26.3/generated/reports/registries.json")` relative to CWD (`line 76`) instead of `_resolve_reports_dir()`.
- **`damage_timing.py`**: Strips all packet payloads (`line 19`), hardcodes account names `DiffBot`/`Steve` (`line 27`), and omits `motion` from gating (`lines 54-60`).
- **`melee_combat_fixture.py`**: `compare_runs()` (`lines 803-859`) has **no 3rd-party bystander observer** (only `victim`/`attacker`, `line 819`); applies `0.05` float tolerance on damage and `set_health` while dropping `food`/`saturation` (`lines 815, 856`); checks `source_cause_id is not None` only (`line 827`, not attacker ID, `source_direct_id`, or `source_position`); checks `hurt_animations` **count only** (`line 832`, drops `yaw`); compares **sound names only** (`line 844`, drops `category/xyz/volume/pitch/seed` and `sound` vs `sound_entity`); and **never compares `animate`, `swing_animation`, or `set_entity_data`** despite decoding them (`lines 278, 285, 533`).
- **`fire_contact_fixture.py`**: Strong strict-vs-semantic split (`lines 460-496`), but `semantic()` (`lines 479-490`) drops `pitch` into `random_sound_fields` with **no range-bound check** and assumes `holder != 0` (crashes on direct inline sounds where string + optional `fixed_range` precedes `category`).
- **`absorption_physical_fixture.py`**: `compare_runs()` (`lines 625-678`) skips decoded `sounds`, `hurt_animations`, particle metadata, and `food`/`saturation`; checks `len(a["modifiers"])` only (`lines 671-672`), ignoring modifier IDs/amounts/operations.
- **`respawn_lifecycle_fixture.py`**: `compare_runs()` (`lines 907-1059`) skips decoded `sound` and `hurt_animation` payloads entirely (zero references after line `907`).
- **`fall_damage_fixture.py` & `fatal_fall_fixture.py`**: Capture-only scripts (`0` `compare` functions found).

---

## 5. Audit of `tests/` Suite Coverage

- **Area 13 FX unit tests lack wire parity assertions**:
  - `tests/test_area13_fx1_sounds.goose` (`129` lines) and `tests/test_area13_fx2_particles.goose` (`63` lines) test pure helper constants/math in `lw.entity.sound` with **zero packet encoding/decoding or loopback broadcast checks**.
  - `tests/test_area13_fx3_anim_meta.goose:20-25` invokes `java_packets::encode_entity_animation` for swing (`0`) and crit (`4`) and asserts only `assert(buf.len > 0)` — never validating packet ID `123` (`ClientboundGameSwingAnimation`) vs `2` (`Animate`), entity ID, or action byte.
- **Loopback death tests verify packet IDs only, not payloads**:
  - `tests/test_area10_player.goose:688-754` uses `drain_loopback_packet_ids()` for victim + observer fatal cactus, lava, and drowning paths. In `2b` (fatal lava, `lines 723-728`), observer expects two `CB_PLAY_SOUND` IDs without verifying which is `SOUND_EVENT_PLAYER_DEATH` vs `SOUND_EVENT_GENERIC_BURN`, nor sound fields, `damage_event` type ID, `entity_event` status byte (`3` death vs `53` bubble), or `player_combat_kill` payload.
- **Strong localized byte-level tests exist, but gaps remain**:
  - `tests/test_area01_java_protocol.goose:1220-1293` verifies exact 6-byte `CB_PLAY_SET_ENTITY_MOTION` loopback wire bodies for owner and observer; `lines 79-123` test `encode_command_health_metadata`, `encode_living_air_metadata`, `encode_contact_damage_event`, and `encode_registered_player_sound`.
  - `tests/test_vanilla_parity.goose:2326-2882` thoroughly tests cross-dimension observer isolation (`broadcast_named_sound_dim`, `send_observers_only_dim`, `broadcast_play_nearby_dim`, `broadcast_anvil_impact_sound_dim`).
  - **Untested `src/protocol/java_packets/damage_feedback.goose` encoders (`0` direct calls in `tests/`)**: `encode_damage_event` (6-arg entity-sourced), `encode_level_particles_with_override`, `encode_level_particles_simple`, `encode_direct_sound`, `encode_living_health_metadata`, `encode_living_contact_metadata`, and `encode_player_flags_metadata`.
  - **Zero test occurrences anywhere in `tests/`** for `CB_PLAY_BLOCK_DESTRUCTION` / `block_destruction` and `CB_PLAY_SOUND_ENTITY` / `sound_entity`.
- **Master test runner split**: `tests/run_tests.goose` runs `20` modules (`test_area13_*`, `test_area10_player`, `test_area02_bedrock_protocol`, `test_area14_crossplay` are omitted there, though `tools/cli/run_ci.py` lists `59` of the `79` `tests/test_*.goose` files).

---

## 6. Uncovered Wire Packet Families (Zero Difftest Comparison)

The following clientbound feedback packet types have **0 occurrences** across `tools/difftest/*.py`:
- `minecraft:stop_sound` (music/record/command sound interruption)
- `minecraft:level_event` (doors, trapdoors, glass break, brewing stand, dispenser, bone meal, jukebox records, anvil land/break, splash potion sound+particles, portal/dragon effects)
- `minecraft:block_event` (piston extend/retract, chest/barrel/shulker lid counts, note block instrument/pitch, bell ring, beacon)
- `minecraft:block_destruction` (observer block-breaking crack stages `0–9`)

---

## 7. Prioritized Remediation Recommendations

1. **P0 — Wire `difftest_core.py` + packet-aware wire normalizer into `difftest.py` and feedback drivers**: Decode known play/clientbound packets inside `raw_packets` (masking only `NORMALIZER_WHITELIST_KEYS` + explicit session `entity_id` remap tables & separate RNG-seed diagnostics) so raw packet diffs catch silent regressions without noise from `keep_alive_id`/UUIDs.
2. **P0 — Harden `damage_feedback.py:check_contact_feedback()`**: Decode and validate `category`, quantized `x/y/z`, `volume`, `pitch` bounds, and exact byte length on hurt sounds (`line 237`); check `x/y/z` on lava burn sounds (`line 246`); reject unexpected sounds/direct sounds; verify `food` and `saturation` in `SetHealth` (`line 265`); parse full `set_entity_data` TLV stream instead of single-field exact bytes (`line 259`); add negative-control unit tests.
3. **P0 — Gate FX packets in `diff_snapshots()` & `s7_world_systems_fx_oracle.py`**: Extend `Java263Bot` / `diff_snapshots()` to capture and compare `sound`, `sound_entity`, `stop_sound`, `level_particles` (with typed option payloads), `level_event`, `block_event`, `block_destruction`, `animate`, and `hurt_animation` so `registry_cov_world_{sounds,particles,damage_types}.json` and `fuzzer.py` actually assert wire parity. Add sound/particle/metadata/HUD assertions to `s7_world_systems_fx_oracle.py:269-280`.
4. **P1 — Fix `Bedrock2666Bot` feedback capture**: Update `self.health`/`self.food` from `UpdateAttributes`, retain decoded `PlaySound` fields (`bedrock_bot.py:647-672`), decode `LevelSoundEvent`/`LevelEvent`/`SpawnParticleEffect`/`ActorEvent`, and expose `animate_packets` + decode errors in `snapshot()`.
5. **P1 — Unify standalone fixtures & expand `damage_feedback.py` coverage**: Wire `melee_combat_fixture.py` (adding a 3rd bystander observer, removing `0.05` tolerance, checking sound fields, `hurt_animation` yaw, `animate`/`swing_animation`), `fire_contact_fixture.py` (handling `holder == 0` and pitch bounds), `absorption_physical_fixture.py` (comparing sounds/hurt_anims/modifiers), and `respawn_lifecycle_fixture.py` (comparing sounds) into `difftest.py`. Allow `--damage-types` with `--binary` (`damage_feedback.py:378`), add `fire` and `water` to `player_damage_feedback.json`, add `"wall_clock": true` (or LW tick-step lockstep) to `cactus`, and check `recovery_errors` in `drowning_feedback.py:182`.
6. **P2 — Upgrade Goose FX/loopback unit tests**: Replace `buf.len > 0` in `test_area13_fx3_anim_meta.goose:22,25` with exact packet-ID/field assertions; decode payloads in `test_area10_player.goose:688-754`; add direct wire-encoder tests for the `7` untested functions in `src/protocol/java_packets/damage_feedback.goose` plus `CB_PLAY_BLOCK_DESTRUCTION` and `CB_PLAY_SOUND_ENTITY`.
