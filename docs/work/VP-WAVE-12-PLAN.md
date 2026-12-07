# LivingWorld-New — Wave 11 Static Audit & Wave 12 Disjoint Plan (`VP-W12-01` .. `VP-W12-10`)

- **Document ID**: `VP-WAVE-12-PLAN`
- **Author**: `VP-W11-10` (lane `sub_9`)
- **Date**: `2026-12-07` (`Asia/Jakarta`, UTC+7)
- **Baseline HEAD**: `3fee7e9` (`docs(readme): sync wave 104i status`) + uncommitted VP Waves 1–11 working tree
- **Targets**: Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`)
- **Mode**: Build-free static audit & read-only codebase verification (no `goose build`, `goose run`, `server.jar`, or `git commit` executed; no code files modified)

---

## 1. Static Check Results (Read-Only Gate Snapshot — 2026-12-07)

| # | Command | Result | Exit | Exact Counts / Summary |
|---|---|---|---:|---|
| 1 | `py -X utf8 -u tools/cli/check_deps.py` | **PASS** | `0` | `439` `.goose` files scanned, `2369` internal import edges, `0` layer/edition/`lw.build` violations, `0` import cycles |
| 2 | `py -X utf8 -u tools/cli/check_governance.py` | **PASS** | `0` | `24` files scanned, `250` relative links verified, `5` scoped `AGENTS.md` checked, `0` violations |
| 3 | `py -X utf8 -u tools/cli/wp_status.py --check-ownership` | **PASS** | `0` | `453 / 453` tracked source files mapped (`453` unique), `0` orphans, `0` duplicates, `0` stale, `0` missing Area/WP owners |
| 4 | `goose format --check src tests tools livingworld.goose` | **FAIL** | `1` | **`34` unformatted `.goose` files** (`29` in `src/`, `5` in `tests/`, `0` in `tools/`, `0` `livingworld.goose`) |

### `wp_status.py --check-ownership` Squad Breakdown (`453` Total)
- Squad 1 — Foundation & Core (Area 00): `31`
- Squad 2 — Worldgen Parity (Area 03): `28`
- Squad 3 — Block Physics & Redstone (Area 04-05): `39`
- Squad 4 — Containers & Items (Area 06-07): `37`
- Squad 5 — Mobs & AI (Area 08-09): `41`
- Squad 6 — Player & Commands (Area 10-11): `66`
- Squad 7 — World Systems & FX (Area 12-13): `38`
- Squad 8 — Networking & Crossplay (Area 01-02/14): `29`
- Squad 8 — Wire & Crossplay (Area 01-02, 14): `135`
- Squad 10 — Server, Spatial & Perf (Area 15): `9`

### Exact Unformatted Files Reported by `goose format --check` (`34` Files)

*Recommendation: run `goose format src tests tools livingworld.goose` once in the Prime Orchestrator exclusive integration pass after Wave 12 lands rather than bundling unrelated format-only edits into worker slots.*

**`src/` (`29` files):**
1. `src/core/java_rng.goose`
2. `src/core/version.goose`
3. `src/entity/boat.goose`
4. `src/entity/combat_sim/explosions_core.goose`
5. `src/entity/combat_sim/projectiles.goose`
6. `src/entity/mob/brain.goose`
7. `src/entity/mob/physics_motion.goose`
8. `src/entity/mob/types.goose`
9. `src/entity/pathfind/astar.goose`
10. `src/entity/pathfind/grid.goose`
11. `src/entity/player/effects_registry.goose`
12. `src/entity/raid_core.goose`
13. `src/gameplay/anticheat/types.goose`
14. `src/gameplay/crafting/matcher_shapeless.goose`
15. `src/gameplay/enchant/table.goose`
16. `src/protocol/bedrock/nethernet/sctp_sack.goose`
17. `src/protocol/bedrock/play_movement.goose`
18. `src/protocol/crossplay/entities.goose`
19. `src/protocol/java/handshake.goose` *(touched by `VP-W12-01`)*
20. `src/protocol/java/play_world_move.goose`
21. `src/protocol/java_packets/entities.goose`
22. `src/server/tick_world.goose`
23. `src/world/fluid_flow.goose`
24. `src/world/redstone/propagate.goose`
25. `src/world/worldgen/biome.goose`
26. `src/world/worldgen/carver.goose`
27. `src/world/worldgen/end.goose`
28. `src/world/worldgen/nether_end.goose`
29. `src/world/worldgen/surface.goose`

**`tests/` (`5` files):**
30. `tests/test_area01_java_protocol.goose` *(touched by `VP-W12-01`)*
31. `tests/test_area02_bedrock_protocol.goose` *(touched by `VP-W12-03`)*
32. `tests/test_area12_ws6_nbt_persistence.goose` *(touched by `VP-W12-09`)*
33. `tests/test_area14_crossplay.goose`
34. `tests/test_entity.goose`

---

## 2. Audit Scope & Cross-Checked Already-Fixed Items (Skipped)

Scanned all **`71`** matching audit reports (`VP-WS*.md`, `VP-FX*.md`, `VP-PL*.md`, `VP-WG*.md`, `VP-F*.md`, `VP-NET*.md`, `VP-PF*.md`, `VP-QA*.md`) plus `VP-WAVE-2-COMPLETION-SUMMARY.md` and `docs/BLOCKERS.md`, then verified candidate root causes directly against current `src/` and `tools/`. The following prominent Wave-1 findings are **already fixed in the working tree** and intentionally excluded from Wave 12:

| Prior Audit Ref | Item | Live Verification Evidence |
|---|---|---|
| `VP-PL06.md:63` / `VP-WAVE-2-COMPLETION-SUMMARY` | `flush_pending_death_drops` wiring | Already called in `src/server/server_loop.goose:193,276` |
| `VP-PL09.md:58` (`OD-05`) | Advancement XP on `/give` | `trigger_inventory_changed` already called in `src/command/handlers/player_inv.goose:228` |
| `VP-NET01.md:29` | Java online-mode RSA + AES-CFB8 + Mojang `hasJoined` | Implemented in `src/protocol/java/handshake.goose:704-790` |
| `VP-NET02.md:45-47` | `codec::read_string` UTF-8 & `decode_container_click` mode `0..6` | Fixed in `src/protocol/codec.goose:178` & `src/protocol/java_packets/decoders.goose:24,192` |
| `VP-NET06.md:19,42-43` | Bedrock `pending_disconnect` flush & random SCTP cookie | Fixed in `src/protocol/bedrock/handshake.goose:84` & `src/protocol/bedrock/nethernet/sctp.goose:20-81` |
| `VP-NET07.md:27` | `decode_item_stack_requests` partial return on malformed req | Fixed (`out.clear(); return false;`) in `src/protocol/bedrock_packets/entities_stack_req.goose:450-458` |
| `VP-NET09.md:17-26,47-48` | Bedrock `java_effect_to_bedrock` (`33..39`) & absorption sync | Fixed in `src/protocol/crossplay/entities_effects.goose:36-42` & `sync_player_state.goose:89-126,271-331` |
| `VP-NET10.md:34-37` | Bedrock JWT `alg=none`/empty & empty signature guards | Fixed in `src/core/auth/bedrock.goose:116-117,124-127` |
| `VP-FX09.md:44` (`ICR-FX09-01`) | `ClientboundAnimatePacket` Protocol 777 action IDs | `JAVA_ANIMATE_CRIT = 1` (`players_combat.goose:17`) & `JAVA_ANIM_WAKE_UP = 0` (`play_world.goose:29`) updated |
| `VP-PF03.md:15-16` | `tmp_blocks: u16[98304]` stack frames & `Player.skin_rgba` | Hoisted to globals (`async_gen.goose:37`, `overworld.goose:45,47`); split into `PlayerSkinData` (`player/types.goose:161`) |
| `VP-PF06.md:27,79` | Player cramming CSR indexing & LOS smoothing bound | Wired in `src/server/server_loop.goose:26-114`; `LOS_MAX_LOOKAHEAD` applied in `pathfind/grid.goose:615` |
| `VP-WS06.md:40` | `validate_*_persist` lower-bound `DATA_VERSION_MIN_UPGRADEABLE` | Enforced in `src/world/persistence_upgrade.goose:201-204,221-224` |
| `VP-PL06.md:65` | `Player.respawn_forced` field & `/spawnpoint` flag | Present in `src/entity/player/types.goose:316`, `player_inv.goose:571`, `vitals_spawn.goose:49,251` |
| `VP-QA04.md:56-61` | `damage_feedback.py` hurt/burn sound fields & multi-field TLV | Verified present in `tools/difftest/damage_feedback.py:225-276,314-352` |
| `VP-QA05.md:54-56` | `fuzzer.py` crash restart & subset shrinker signature | Implemented in `tools/difftest/fuzzer.py:812-827,1328-1371,1427` |

---

## 3. Ready-to-Dispatch Wave 12 Plan (`VP-W12-01` .. `VP-W12-10`)

**Disjointness Guarantee:** **`36` unique owned files across `10` slots, `0` overlapping paths.** Every slot owns its primary implementation file(s) plus a dedicated test file and satisfies the repo DAG (`check_deps.py`).

| Slot ID | Sev | Audit Source | Title | Exact Disjoint Owned Files | Verified Still-Open Root Cause (`file:line`) | Acceptance Criteria |
|---|---|---|---|---|---|---|
| **`VP-W12-01`** | **P0** | `VP-PL08.md:51` (`ICR-PL08-01`), `VP-NET01.md:35-38` | Java Login Ban Enforcement & Config Keep-Alive Mismatch Rejection | `src/protocol/java/handshake.goose`, `tests/test_area01_java_protocol.goose` | (1) `SB_LOGIN_HELLO` (`handshake.goose:664-667`) checks `access::allowed(access::g_whitelist, uname)` but **never calls** `command::is_banned(uname)` (`0` hits in `src/protocol/java/`, despite `import command.command;` at `L13` and Bedrock checking bans at `bedrock/handshake.goose:164,275`), letting `/ban`-ned Java players rejoin freely. (2) `SB_CFG_KEEP_ALIVE` (`handshake.goose:898-908`) echoes any mismatched `ka_id != c.last_keep_alive_id` back via `encode_config_keep_alive(ka_id)` and overwrites `c.last_keep_alive_id`, violating Vanilla `ServerCommonPacketListenerImpl.handleKeepAlive` (spoofed keep-alive reflection / timeout bypass). | (a) Reject banned usernames in `SB_LOGIN_HELLO` (and post-`hasJoined` Mojang name in `SB_LOGIN_KEY` if canonical name differs) with `CB_LOGIN_DISCONNECT` JSON (`multiplayer.disconnect.banned` + reason) and `close_pre_play_conn`. (b) On `SB_CFG_KEEP_ALIVE` with `ka_id != c.last_keep_alive_id` (or no pending keep-alive), do not echo or refresh `keep_alive_tick`; disconnect with `disconnect.timeout` / `invalid keepalive` per Vanilla. (c) Add unit tests for banned offline login rejection, unbanned pass-through, and mismatched config keep-alive rejection; format both files with `goose format`. *(Note: Java IP-ban requires `peer_ip` on `JavaConn` — tracked in §4.)* |
| **`VP-W12-02`** | **P1** | `VP-PL08.md:52,55` (`ICR-PL08-02`, `ICR-PL08-05`), `VP-PF02.md:78,111-114` (`PF-17`) | Online Kick on `/ban` & `/ban-ip`, `/save-off` Wiring & Incremental Player Autosave | `src/server/tick_players.goose`, `src/server/tick_state.goose`, `src/protocol/java/play_actions_chat.goose`, `src/protocol/bedrock/play_commands.goose`, `tests/test_server.goose` | (1) `CommandActionKind.BanPlayer` (`parser/types.goose:44`), emitted by `/ban` (`admin.goose:312`) and `/ban-ip` (`admin_bans.goose:357`), has **zero `match` arms** anywhere in `src/`; `tick_players.goose:64-165`, `play_actions_chat.goose:584-586`, and `play_commands.goose:302-304` handle only `KickPlayer`, so banning an online player never disconnects them. (2) `tick_players.goose:638-643` ignores `command::g_autosave_enabled` (`admin_bans.goose:78`), making `/save-off` a no-op. (3) `tick_players.goose:646-649` calls `save_all_players(rt, players)` synchronously for every online player in a single tick after chunks finish, causing autosave p99 spikes (`PF-17`). | (a) Handle `BanPlayer` in `apply_console_command_result` (`tick_players.goose`), Java chat command router (`play_actions_chat.goose`), and Bedrock command router (`play_commands.goose`) to kick matching online username (and any Bedrock peer matching banned IP when `target_name` is an IP). (b) Gate periodic autosave in `tick_players.goose:639` on `command::g_autosave_enabled`. (c) Add `autosave_player_cursor` in `tick_state.goose` and save online players incrementally (e.g., 4/tick within `AUTOSAVE_BUDGET_NS`) before clearing `rt.autosave_pending`. (d) Add regression tests in `tests/test_server.goose`. |
| **`VP-W12-03`** | **P1** | `VP-NET07.md:20`, `VP-QA10.md:82` (`P2-04`) | Bedrock `StartGame` Permission & World Metadata Parity (Drop Hardcoded `OPERATOR`) | `src/protocol/bedrock_packets/handshake.goose`, `src/protocol/bedrock/session_spawn.goose`, `tests/test_area02_bedrock_protocol.goose` | `encode_start_game_with_weather_dim` (`bedrock_packets/handshake.goose:101-175`) hardcodes `PLAYER_PERM_OPERATOR` (`2`, `L160`) for **every** joining Bedrock player regardless of operator status (unlike `encode_update_abilities` at `L262`), granting non-op clients operator permission UI; `L128` also hardcodes `Generator = 1` (Overworld even on superflat) and `L131` hardcodes `Difficulty = 2` (Normal). `session_spawn.goose:64` passes no op/difficulty/flat flags. | (a) Add `encode_start_game_full` (preserving existing `encode_start_game*` wrappers for backward-compatible test callers) accepting `is_op: bool` (`PLAYER_PERM_OPERATOR` vs `PLAYER_PERM_MEMBER`), `difficulty: i32` (`0..3` clamped), and `generator: i32` (`2` Flat when `w.is_superflat`, else `1` Overworld). (b) Update `session_spawn.goose:64` to pass live `permission::is_op` (or `access::is_op`), world difficulty, and `w.is_superflat`. (c) Add packet decode assertions in `tests/test_area02_bedrock_protocol.goose` verifying non-op gets `PLAYER_PERM_MEMBER` (`1`) and superflat encodes `Generator = 2`; format test file. |
| **`VP-W12-04`** | **P1** | `VP-WS04.md:53-58,88`, `VP-PF03.md:18` | Fix 104 `k_bstate_light` Block Light LUT Mismatches & Hoist Local Allocs in `blocks.goose` | `tools/codegen/gen_registries.py`, `tools/codegen/test_gen_registries.py`, `src/native/data/lw_block_table_26_3.c`, `src/gameplay/blocks.goose` | (1) `k_bstate_light[35723]` (`lw_block_table_26_3.c:20802`) has **104 verified wrong light nibbles** vs Vanilla Java `26.3`: `lava` (16 states, `sid=105`, `op=0→1`), `kelp`/`kelp_plant`/`seagrass`/`tall_seagrass` (30 states, `op=0→1`), `glowstone`/`sea_lantern`/`jack_o_lantern` (6 states, `op=0→15`), all 8 `*_copper_grate` variants (16 states, `op=15→0`), `lava_cauldron` (`11198`), `end_portal` (`11202`), `end_gateway` (`16797`) (`em=0→15`), all 8 `*_copper_lantern` variants (32 states, `em=0→15`), and `firefly_bush` (`35722`, `em=0→2`). (2) `src/gameplay/blocks.goose:374,377,393` allocates local `u8[>..]` buffers per call inside hot `light_opacity()` and `hardness()`. | (a) Extend `tools/codegen/gen_registries.py` (following the `moving_piston`/`piston_head` pattern at `L336-360`) to patch & `--check` all 104 state light entries in `lw_block_table_26_3.c`. (b) Replace the 3 local `u8[>..]` buffers in `blocks.goose:374,377,393` with reused module-level scratch buffers. (c) Add unit test in `tools/codegen/test_gen_registries.py` asserting exact `op`/`em` for every representative state ID and all copper grate/lantern variants. |
| **`VP-W12-05`** | **P1** | `VP-PL04.md:22-24` | Wire Mace Smash & Density Enchantment Bonus Into Java Melee Combat | `src/protocol/java/play_actions_combat.goose`, `tests/test_area10_player.goose` | `combat::can_mace_smash` (`weapons.goose:279`) and `combat::mace_smash_bonus_damage` (`L287`) are verified exact formulas and `"mace_smash"` damage type `26` is already registered (`damage_types.goose:53`, `transport_damage.goose:235,290`), yet **neither function is called anywhere in `src/`**. `handle_java_attack` (`play_actions_combat.goose:106-114`) computes only `base_dmg * cd_mult` + crit without mace smash bonus, fall-distance reset, or smash sound/damage cause. | (a) In `handle_java_attack`, call `combat::can_mace_smash(held_id, p_atk.fall_distance, p_atk.elytra_flying)` on valid mob/player melee hits; add `combat::mace_smash_bonus_damage(p_atk.fall_distance, density_lvl)` (extracting Density enchant level if present, else `0`) before damage delivery. (b) On dealt smash hit, reset attacker `fall_distance = 0.0` (negating fall damage), use `"mace_smash"` cause for PvP death/damage events, and emit Vanilla `entity.player.attack.mace_smash` / heavy smash sound (`fall_distance > 5.0`). (c) Add deterministic smash vs non-smash threshold (`fall_distance <= 1.5`, elytra flying) tests in `tests/test_area10_player.goose`. |
| **`VP-W12-06`** | **P1** | `VP-PL06.md:64` (`ICR-VP-PL06-02`) | Wire `doImmediateRespawn` (`immediate_respawn`) Gamerule Into Java Death & Respawn Flow | `src/protocol/java/respawn.goose`, `src/protocol/java/poll.goose`, `src/protocol/java/transport_damage.goose`, `tests/test_vanilla_parity.goose` | `command::g_gamerules.immediate_respawn` (`gamerule.goose:38`) and `java_packets::encode_immediate_respawn_event` (`play_state.goose:168`) both exist, yet `encode_immediate_respawn_event` has **zero callers** in `src/`. Neither `poll.goose:293-305`, `transport_damage.goose:395-404`, nor `respawn.goose:33-125` inspects `g_gamerules.immediate_respawn` to send `GameEvent(11, 1.0/0.0)` on gamerule change/join/respawn or auto-trigger immediate respawn without blocking on the death screen. | (a) Sync `encode_immediate_respawn_event` when `g_gamerules.immediate_respawn` flips (detecting change per-tick in `poll.goose`) and on respawn (`respawn.goose`). (b) On fatal damage in `transport_damage.goose` / `poll.goose:293-305`, preserve death message & `keepInventory` drop emission while ensuring Vanilla `immediate_respawn` packet sequence (`GameEvent(11, 1.0)` causes client to send immediate `ClientCommand(PERFORM_RESPAWN)`, and avoid stale `death_sent` lock). (c) Add unit/wire tests in `tests/test_vanilla_parity.goose` covering both `immediate_respawn = false` and `true`. |
| **`VP-W12-07`** | **P1** | `VP-PF02.md:79,128-136` (`PF-18`, `PF-04`), `VP-PL09.md:65` (`ICR-VP-PL09-02`) | Batch Bedrock→Java Effect Relays, Revision-Gate PL9 Scoreboard Sync & Canonicalize `/bossbar` IDs | `src/protocol/crossplay/sync.goose`, `src/protocol/crossplay/chat_pl9.goose`, `src/command/state/player_meta_store.goose`, `src/command/handlers/player_meta_score.goose`, `tests/test_crossplay.goose` | (1) `sync.goose:254-288` (`PF-18`): `bsrv.pending_effects` clears `g_sync_jpkt` and calls `broadcast_play_dim` **once per effect** inside the loop (unlike `bsrv.pending_blocks` at `L233-249`, already batched per dim). (2) `chat_pl9.goose:370-415` (`PF-04`): `pl9_sync_global_state` runs on **every 20 Hz tick** when any player is online, executing $O(O^2 + S^2)$ objective/score diff scans with no revision gate (unlike `boss_rev`). (3) `player_meta_store.goose:441-488` (`ICR-VP-PL09-02`): `/bossbar` stores raw un-namespaced IDs instead of canonical `minecraft:<id>` keys (so `foo` and `minecraft:foo` collide/diverge from Java `26.3`). | (a) Batch `bsrv.pending_effects` per dimension (flushing only on dimension change and loop end) matching `bsrv.pending_blocks`. (b) Add monotonic `score_rev: u64` to `g_pl9_store` (`player_meta_store.goose`), bump on every objective/display/score mutation in `player_meta_score.goose`, and early-return in `pl9_sync_global_state` (`chat_pl9.goose`) when `score_rev == g_pl9_last_score_rev`. (c) Normalize `/bossbar` IDs without `:` to `minecraft:<id>` across `add`/`remove`/`get`/`set`. (d) Add tests in `tests/test_crossplay.goose` verifying batched emission, zero-work idle tick, and bossbar ID canonicalization. |
| **`VP-W12-08`** | **P1** | `VP-QA09.md:63`, `VP-F06.md:13`, `VP-QA10-W2-ADDENDUM.md:52-53,68` | Fail-Closed `difftest.py` Packet Decoders, `container_close` Tracking & Fix Vacuous `core_scenarios.json` | `tools/difftest/difftest.py`, `tools/difftest/scenarios/core_scenarios.json`, `tools/difftest/test_difftest_isolation.py` | (1) `tools/difftest/difftest.py:509,534,548,571,579,584,591`: All 7 Play-state packet decoders wrap parsing in silent `except Exception: pass` with zero error recording, hiding truncated/malformed wire packets as false-green snapshots. (2) `open_screen` (`0x3C`, `L566-572`) ignores Network NBT title and never handles `container_close` (`0x11` in Protocol 777), distorting `open_windows` counts (`OD-04`). (3) `core_scenarios.json:49-52,62-63,86-93,103-106`: Container `interact` steps target `y=64` while the bot stands at superflat spawn `y=-60` (124 blocks away, out of reach), making `furnace_open_and_smelt` and `chest_open_and_sync` vacuous 0-diff passes (`VP-QA10-W2-ADDENDUM.md:68`). | (a) Record every Play decoder exception in `self.decode_errors: list[dict]` (exposed in `snapshot()` and surfaced as a hard diff/failure when non-empty). (b) Handle `container_close` (`0x11`) in `difftest.py` so closed windows are tracked cleanly without breaking existing `min_open_windows` contracts. (c) In `core_scenarios.json`, teleport/position the bot within 3 blocks of the target container (or place test blocks at superflat ground `y=-60`) with explicit `bounds`/`teardown` so `furnace`, `chest`, `enchanting_table`, and `anvil` interacts genuinely open screens. (d) Add pure-Python negative controls in `tools/difftest/test_difftest_isolation.py`. |
| **`VP-W12-09`** | **P1** | `VP-QA08.md:32,38,44-45`, `VP-FX10.md:30,44` | Fail-Closed Legacy `level.meta` Upgrade, Collision-Safe Player Quarantine & Generic Anvil NBT Skip | `src/world/persistence/meta.goose`, `src/entity/player/persistence.goose`, `src/world/convert.goose`, `tests/test_area12_ws6_nbt_persistence.goose` | (1) `meta.goose:325`: Legacy pre-5023 auto-upgrade discards the `bool` return value (`let _ = save_level_meta(path, m);`), silently claiming upgrade success on read-only/full disks. (2) `player/persistence.goose:244-253`: `quarantine_player_file` formats `<time_ns()>.<filename>.bad` and ignores `rename_file` failure (`L252`), risking silent overwrite/failure on repeated corruptions within the same timer tick on Windows. (3) `world/convert.goose:151-166,183-222`: `decompress_anvil_body` rejects Vanilla Anvil compression types `1` (GZip) and `4` (LZ4), and `parse_anvil_nbt` aborts (`unsupported Anvil NBT tag type`, `L220`) on any root tag other than `TAG_Int` / `TAG_Byte_Array`, breaking real Vanilla `.mca` `read_anvil_data_version` inspection (`L236`). | (a) Surface/log failure in `meta.goose:325` when `save_level_meta` returns `false` (clear `upgraded_from_legacy` or return `(m, false)` consistent with existing callers). (b) Add monotonic counter suffix (`g_quarantine_seq`) in `quarantine_player_file` so same-timestamp collisions cannot occur, and return `bool` / log on rename failure. (c) Implement depth-bounded generic NBT tag skipping (tags `1..12`, max depth `512`) in `parse_anvil_nbt` so real Vanilla `.mca` root compounds with `Status`/`sections`/`Heightmaps` can extract `DataVersion` cleanly (and clearly document/guard GZip `1` / LZ4 `4` header support if native helper exists). (d) Add round-trip & fault-injection tests (corrupt quarantine uniqueness, multi-tag Anvil NBT `DataVersion`, `EnderItems` persistence) in `tests/test_area12_ws6_nbt_persistence.goose`; format test file. |
| **`VP-W12-10`** | **P2** | `VP-WG07.md:62`, `VP-NET03.md:30-32` | Inactive Heightmap-Anchored End Exit Podium & Sparse Overworld `sky_mask` Wire Compression | `src/world/terrain/dimensions_end.goose`, `src/protocol/java_packets/chunks.goose`, `tests/test_area03_worldgen.goose`, `tests/test_world.goose` | (1) `dimensions_end.goose:284-310`: Hardcodes `let portal_y: i32 = 65;` and places lit `end_portal` blocks (`L296-298`) on initial generation before the Ender Dragon is defeated, ignoring the already-implemented Vanilla generator `worldgen::end_podium_block_at(dx, dy, dz, active, end_portal_blk)` (`src/world/worldgen/end.goose:259`). (2) `java_packets/chunks.goose:367-415`: Overworld hardcodes `sky_mask = 0x03FFFFFE`, unconditionally serializing `25 × 2,048 B = 51.2 KB` uncompressed sky-light arrays per chunk even for uniform-zero underground sections (which Vanilla places in `empty_sky_mask`). | (a) Anchor End exit podium in `dimensions_end.goose` using `worldgen::end_podium_block_at(..., active=false, ...)` (`import world.worldgen.end;`) at the central island surface height (updating the legacy `y=65` assertion at `tests/test_area03_worldgen.goose:393,401` to match inactive Vanilla podium invariants). (b) In `java_packets/chunks.goose:369-415`, omit uniform-zero (`sky_uni && sky_uval == 0`) Overworld sections from `sky_mask` and set their bits in `empty_sky_mask`, emitting exact array count `popcount(sky_mask)` (`<= 25`) to slash underground chunk packet size while keeping non-zero sections bit-identical. (c) Add unit tests in `tests/test_world.goose` verifying `sky_mask ^ empty_sky_mask` invariant & array count. |

---

## 4. Deferred Follow-Up Backlog (Wave 13+ & Exclusive Orchestrator Pass)

### Deferred Code Items (Lower Priority or Broad Cross-File Fan-Out)
- **Java IP-Ban Enforcement (`ICR-PL08-01` tail)**: Add `peer_ip: u8[..46]` to `JavaConn` (`src/protocol/java/types.goose`), populate from `net::tcp_accept` peer address (`src/protocol/java/poll.goose:211`), and check `command::is_ip_banned` in `handshake.goose`.
- **Pose-Aware Block Reach (`ICR-PL02-02`, `VP-PL02.md:84`)**: Switch the 18 call sites of `anticheat::check_player_block_reach_dim` (currently hardcoding `PLAYER_EYE_STANDING = 1.62` at `engine.goose:552`) across `src/protocol/{java,bedrock}/play_*.goose` to `check_player_block_reach_dim_eye(..., anticheat::player_eye_height(...))`.
- **Unified Spawn Protection SSoT (`ICR-PL08-03`, `VP-PL08.md:53`)**: Replace duplicate `is_java_spawn_protected` (`src/protocol/java/play_world_place.goose:219-238`, querying `access::g_ops`) with `permission::Engine`.
- **Missing Projectile Kinds (`VP-PL04.md:39-41`)**: Add `PROJ_ENDER_PEARL` and `PROJ_WIND_CHARGE` to `src/entity/combat_sim/types.goose:23-29` (`PROJ_KIND_COUNT` currently `7`).
- **Worldgen Pure-Goose Precision & Carvers (`VP-WG02.md:20`, `VP-WG04.md:89`)**: Promote `fade_f32`/`lerp_f32`/`grad_dot` in `src/world/worldgen/noise.goose:51-65` to `f64`, and complete `#minecraft:overworld_carver_replaceables` in `src/world/worldgen/carver.goose:141`.
- **Extended Commands & Particles (`VP-WS07.md:28`, `VP-FX09.md:39`, `VP-WS01.md:31`)**: `/data` `block`/`entity`/`modify` (`world_border.goose:312-355`), custom parameterized particle payloads in `encode_level_particles_full` (`java_packets/damage_feedback.goose:127-196`), and aligning `WeatherState::tick` (`weather.goose:249-275`) with `VanillaWeatherCycle`.
- **Anvil Native GZip (`1`) & LZ4 (`4`) Decompression (`VP-FX10.md:30`)**: Add GZip/LZ4 decompression backends in `src/native/` if external Java `.mca` import is prioritized.

### Prime Orchestrator Exclusive Pass (Post-Wave-12)
1. Run `goose format src tests tools livingworld.goose` to clear all `34` unformatted files (see §1).
2. Run `goose check livingworld.goose && goose check tests/run_tests.goose` + `py -X utf8 -u tools/cli/run_ci.py` + `goose build -o livingworld.exe livingworld.goose`.
3. Re-run live Java `26.3` oracle sweeps (`core_scenarios.json` + 60-scenario suite) and exclusive `bots20` (`--abba`) + 1-hour soak (`bench_soak.py`).
4. **External Blockers (Unchanged)**: `RSK-01` BDS `1.26.66.1` authenticated NetherNet token, `RSK-02` upstream `steel_bridge.dll` (`99.6833%` Overworld parity / missing Nether+End exports), manual retail GUI walkthrough (`docs/MANUAL_SMOKE_TEST.md`), and independent 3rd-party crypto review.
