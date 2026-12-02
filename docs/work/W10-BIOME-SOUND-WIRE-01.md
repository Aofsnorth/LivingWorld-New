---
wp: W10-BIOME-SOUND-WIRE-01
wave: 10
branch: wp/w10-biome-sound-wire-01
ports: 29580-29599
status: complete
owned_paths:
  - src/protocol/java/play_actions_chat.goose
  - docs/work/W10-BIOME-SOUND-WIRE-01.md
implements:
  - W8-B2-COV-DEC-02:ICR-W8-B2-COV-DEC-02-05
---

# W10-BIOME-SOUND-WIRE-01 — `/fillbiome` `CB_PLAY_CHUNKS_BIOMES` Wire Broadcast & Command Audit

## 1. Changes Made (`src/protocol/java/play_actions_chat.goose`)

- **Implemented `ICR-W8-B2-COV-DEC-02-05` (`/fillbiome` live biome wire broadcast)**:
  - Added `const CB_PLAY_CHUNKS_BIOMES: i32 = 13;` (MC 26.3 `play/clientbound/minecraft:chunks_biomes`, verified against `.cache/mc-26.3/generated/reports/packets.json`).
  - Added `append_chunk_biomes_section(sec_data, biomes, bbase)` encoding each 4×4×4 (64-cell) biome `PalettedContainer` (single-valued `bpe=0`, indirect `bpe=1..3` for 2..8 unique biomes, direct `bpe=7` for >8 unique biomes) matching `src/protocol/java_packets/chunks.goose:240-314` and `tools/difftest/runtime_coverage.py:699-718` (`_decode_chunks_biomes`).
  - Added `broadcast_fillbiome_chunks(s, c, w, pmgr, cmd_str)` parsing the `/fillbiome` bounding box via `command::tokenize_args` + `command::parse_coord_int`, collecting loaded chunks in `[min_cx..max_cx] × [min_cz..max_cz]` (capped at 64 chunks), serializing `VarInt(count) | [i64be(ChunkPos.asLong(cx, cz)) | VarInt(len) | 24×PalettedContainer]` into `CB_PLAY_CHUNKS_BIOMES`, and broadcasting via `broadcast_play(s, pkt)`.
  - Wired `broadcast_fillbiome_chunks` inside `handle_java_chat_cmd` when `res.ok && res.arg_i32 > 0 && cmd_str[..10] == "fillbiome "` so `_decode_chunks_biomes` observes all 67 biomes live without chunk reload.

## 2. Command Wiring Audit (`src/protocol/java/play_actions_chat.goose`)

All four existing command paths were audited and confirmed regression-free:

- **`/summon falling_block`**: `CommandActionKind.SummonMob` queues `PendingFallingSummon` with `res.block_id` (default `blocks::SAND`) when `res.target_name == "falling_block"`, else spawns via `mob::spawn_by_name`.
- **`/damage`**: `CommandActionKind.DamageTarget` invokes `sync_player_command_damage(s, pmgr, res.target_name, res.extra_text, res.x1, res.y1)` emitting `CB_PLAY_DAMAGE_EVENT` (all 51 damage types).
- **`/playsound` & `/stopsound`**: Drains `command::g_pl9_store.sound_events`, encodes `encode_direct_sound` (direct holder `0`) / `encode_stop_sound`, routes to target player or broadcasts, and clears the queue.
- **`/particle`**: Drains `command::g_pl9_store.particle_events`, resolves protocol ID, encodes `encode_level_particles_with_override`, routes to `@s`/`@a`/named viewer, and clears the queue.

## 3. Optional Follow-Up ICR (Unowned Files)

- **`src/protocol/java_packets/constants.goose:196` & `src/protocol/java_packets/chunks.goose`**: If console or crossplay `/fillbiome` also needs biome sync later, promote `CB_PLAY_CHUNKS_BIOMES = 13` and `encode_chunks_biomes` into `protocol.java_packets`.

## 4. Verification

- `goose format --check src tests tools livingworld.goose`: PASS (0 diffs)
- `goose check livingworld.goose`: PASS (0 warnings)
- `goose check tests/run_tests.goose`: PASS (0 warnings)
- `goose run tests/run_tests.goose`: PASS (all 9 suites passed)
- `python -X utf8 tools/cli/check_deps.py`: PASS (383 files, 2189 edges, 0 violations, 0 cycles)
