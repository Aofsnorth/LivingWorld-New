# VP-F06: Java 26.3 (Protocol 777) Bot Facade & Tick Lockstep Audit

- **Work Package**: `VP-F06` (Agent `F06`)
- **Owned Paths**: `tools/difftest/java_bot.py`, `tools/difftest/tick_lockstep.py`, `docs/work/VP-F06.md`
- **Protocol Reference Verified**: `.cache/mc-26.3/generated/reports/packets.json` (Java `26.3`, Protocol `777`, Data Version `5023`)

## 1. Inspection Findings

### 1.1 Protocol 777 Packet IDs & Decoding (`tools/difftest/java_bot.py`, `tools/difftest/difftest.py`)
- **Verified packet IDs**: All Configuration CB/SB IDs (`0x02`/`0x03`/`0x04`/`0x05`/`0x0F` -> `0x03`/`0x04`/`0x05`/`0x07`) and Play CB/SB IDs handled by `Java263Bot` (`difftest.py:410-640`) match `.cache/mc-26.3/generated/reports/packets.json` (`0x01`, `0x08`, `0x0B`, `0x12`, `0x20`, `0x2D`, `0x2E`, `0x32`, `0x3C`, `0x3E`, `0x49`, `0x56`, `0x69`, `0x6A`, `0x82`, `0x83`; SB `0x00`, `0x01`, `0x07`, `0x0B`, `0x0D`, `0x12`, `0x1C`, `0x1E`, `0x29`, `0x2C`, `0x2D`, `0x36`, `0x42`).
- **`tools/difftest/java_bot.py:17-39` (Fixed)**: Facade re-exported `Java263Bot` (identity-asserted by `tools/difftest/test_bots_dsl.py:21`), `encode_varint`, `decode_varint_from_buf`, `encode_string`, `pack_block_pos`, and `unpack_block_pos`, but omitted `decode_varlong_from_buf`, `decode_string`, `unpack_section_pos`, verified Play CB packet ID constants, and standalone decoders for `block_update` (`0x08`), `section_blocks_update` (`0x56`), `open_screen` (`0x3C`), and `container_close` (`0x11`).
- **Out-of-scope findings in `tools/difftest/difftest.py` (read-only; requires `difftest.py` owner follow-up)**:
  - `difftest.py:565-571` (`open_screen` `0x3C`): Records `{"window_id": wid, "type": wtype}` only; ignores Network NBT `title`, does not handle `container_close` (`0x11`), and provides no `close_container` (`SB 0x13`) helper.
  - `difftest.py:976-977` (`diff_snapshots`): Compares only `len(open_windows)` rather than matching window `type` entries.
  - `difftest.py:510-515` (`block_update` `0x08`): `decode_varint_from_buf(data, 8)` is not wrapped in `try/except`, so a truncated multi-byte VarInt on a 9-byte packet raises uncaught `EOFError` inside `_handle_play_packet`.
  - `difftest.py:516-536` (`section_blocks_update` `0x56` / `level_chunk_with_light` `0x2E`): `count` is not checked for `< 0`; initial chunk block states in `0x2E` are not parsed into `block_updates` (delta-only tracking).
  - `difftest.py:537-547` (`add_entity` `0x01`): `remove_entities` (`0x4E`) is not handled, leaving despawned entities in `self.entities`.

### 1.2 Tick Lockstep Reliability (`tools/difftest/tick_lockstep.py`)
- **Stale `ticking_step(0)` false ACK (`tick_lockstep.py:208-216`, `273-277` — Fixed)**: LivingWorld broadcasts `CB_PLAY_TICKING_STEP` (`0x83`) with `step_ticks = 0` on `/tick freeze`, `/tick unfreeze`, and step-countdown completion (`src/protocol/java/play_actions_chat.goose:587-592`, `src/server/server_loop.goose:91-95`). `_wait_for_bot_step_ack` previously checked only `len(events) > prev_event_count`, allowing a late `0` packet to falsely ACK a new `/tick step <N>` command before the server processed it.
- **No step-completion drain on loaded servers (`tick_lockstep.py:278-283` — Fixed)**: On the bot backend, `step()` only pumped `part * tick_period_sec + settle_sec` without checking whether `bot.tick_step_remaining` had reached `0`.
- **Mid-step disconnect accounting bug (`tick_lockstep.py:284-287` — Fixed)**: If `bot.state` transitioned to `"disconnected"` during `pump(...)`, `step()` still incremented `stepped`, `total_steps`, `total_ticks_stepped`, and `step_history`.
- **Oracle idempotency & silent ACK failures (`tick_lockstep.py:224-262` — Fixed)**: `freeze()` and `unfreeze()` double-incremented `freeze_count`/`unfreeze_count` on repeated oracle calls; bot `freeze()` ignored `_wait_for_bot_frozen(True)` return values (marking `frozen = True` even after disconnect) and dropped ACK timeouts silently.
- **Wire validation & Vanilla phrasing (`tick_lockstep.py:28`, `109-121` — Fixed)**: `decode_ticking_state_packet` accepted `NaN`/`Inf`/negative `tick_rate`; `decode_ticking_step_packet` accepted negative VarInts; `_RE_FROZEN` only matched `The game is frozen` and missed `The game is now frozen`.

## 2. Fixes Applied

1. **`tools/difftest/java_bot.py`**:
   - Re-exported `decode_string`, `decode_varlong_from_buf`, and `unpack_section_pos` while preserving `java_bot.Java263Bot is difftest.Java263Bot`.
   - Added verified Protocol `777` Play CB packet ID constants (`CB_PLAY_BLOCK_UPDATE`, `CB_PLAY_CONTAINER_CLOSE`, `CB_PLAY_CONTAINER_SET_CONTENT`, `CB_PLAY_OPEN_SCREEN`, `CB_PLAY_SECTION_BLOCKS_UPDATE`, `CB_PLAY_TICKING_STATE`, `CB_PLAY_TICKING_STEP`).
   - Added validated pure decoders: `decode_block_update_packet`, `decode_section_blocks_update_packet`, `decode_open_screen_packet` (including Network NBT `TAG_STRING` title extraction), and `decode_container_close_packet`.
2. **`tools/difftest/tick_lockstep.py`**:
   - Hardened `decode_ticking_state_packet` (finite non-negative `tick_rate`) and `decode_ticking_step_packet` (non-negative VarInt); broadened `_RE_FROZEN` to match `The game is(?: now)? frozen`.
   - Fixed `_wait_for_bot_step_ack` via `_has_positive_step_ack` to ignore stale `0` completion packets and require a positive step ACK (preferring exact `expected_ticks`); drained queued packets before capturing `prev_len`.
   - Added `_wait_for_bot_step_complete` (active when `tick_period_sec > 0.0`) to wait for `tick_step_remaining <= 0` up to `ack_timeout` after pumping.
   - Fixed oracle `freeze()`/`unfreeze()` idempotency, prevented disconnected bots from inflating `freeze_count`/`stepped`/`total_ticks_stepped`/`step_history`, and added `ack_timeouts` tracking to `TickLockstepDriver` and `summary()`.

## 3. Verification Performed & Remaining Needs

### Executed (No `goose build`, `goose run`, or `server.jar`)
- `python -m unittest discover -s tools/difftest -p "test_java_bot.py" -v`: **3/3 PASS**
- `python -m unittest discover -s tools/difftest -p "test_bots_dsl.py" -v`: **5/5 PASS**
- `python -m unittest discover -s tools/difftest -p "test_tick_lockstep.py" -v`: **7/7 PASS**
- `python -m unittest discover -s tools/difftest -p "test_difftest_core.py" -v`: **4/4 PASS**
- Targeted Python unit verification of new `java_bot` decoders (`0x08`, `0x56`, `0x3C`, `0x11`), `tick_lockstep` stale-`0` ACK filtering, mid-step disconnect handling, negative/NaN wire rejection, and oracle idempotency: **PASS** (`ALL_VP_F06_CHECKS_PASS`).

### Remaining Verification Needs
1. **Live paired lockstep run** (requires `goose run` + `server.jar`, forbidden in this WP): run `python tools/difftest/difftest.py --scenario tools/difftest/scenarios/block_physics.json --use-oracle --tick-lockstep 2` to confirm `ack_timeouts == 0` under live LivingWorld + Vanilla 26.3 load.
2. **Unit test additions** (in `tools/difftest/test_tick_lockstep.py` / `tools/difftest/test_java_bot.py`, outside owned paths): add permanent regression tests for stale-`0` step ACK filtering, mid-step disconnect accounting, negative/NaN ticking packet rejection, and `java_bot` packet decoders.
3. **`tools/difftest/difftest.py` follow-up** (outside owned paths): wire `0x11` (`container_close`), `0x4E` (`remove_entities`), `try/except` on `0x08` (`block_update`), and window `type` comparison in `diff_snapshots`.
