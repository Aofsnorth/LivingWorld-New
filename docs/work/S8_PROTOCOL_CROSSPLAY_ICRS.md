# Squad 8: Java/Bedrock Wire & Crossplay ICRs (`wp/s8-protocol-crossplay-icrs`)

- **Base**: `main` @ `ae2416e`
- **Targets**: Java `26.3` (Protocol `777`) & Bedrock `26.66` (Protocol `2225`) exclusively
- **Ports / Scratch**: `27000-27999`, isolated `GOOSE_HOME`

## 1. Performance ICRs (`ICR-NET-01..05` from `docs/work/PERF-NET.md`)
- **`ICR-NET-01` (`src/protocol/codec.goose`, commit `1723121`)**: Added `varint_len_u32`, fast-path `write_u32`, zero-stack `frame_java_packet`, `begin_java_packet_small`/`end_java_packet_small`, and explicit `at < 0` + single-index `idx` guards in `read_i32`/`read_i64`/`read_string`. Empirical `--bce-lines`: `4 elided / 5 kept` -> **`15 elided / 0 kept`** (100% BCE elimination).
- **`ICR-NET-02` (`src/protocol/nbt.goose`)**: Outside Squad 8's explicit owned paths; audited as `0 elided / 0 kept` BCE in server binary (`docs/work/S8_ICR_NET_01.md`).
- **`ICR-NET-03` (`src/protocol/java/{types,transport,chunks,poll}.goose`)**: Added `tx_head`, `rx_head`, and `chunk_q_head` cursors to `JavaConn`; eliminated O(N) `tx_buf`/`rx_buf`/`chunk_queue` shift+pop loops on partial drains (compact only at `>=65536` / `>=16384` / `>=512`); eliminated `g_tx_inner` double-copy in `frame_compressed_into` and `send_conn` using `codec::varint_len_u32`; aligned `RX_BUF_CAP` (`32768`) with `rx_buf: u8[..32768]`.
- **`ICR-NET-04` (`src/protocol/bedrock/session.goose`, `src/protocol/bedrock_packets/raknet.goose`)**: Replaced all 30 local `u8[>..]` buffers in `send_spawn_bootstrap` (`23->0`), `send_start_game_sequence` (`4->0`), and `trigger_redstone_and_tnt` (`3->0`) with module-level `g_sess_pkt` + `g_bed_rs_*` scratch reuse; replaced 3 local `u8[>..]` in `wrap_game_batch` with `g_bed_batch_framed`/`g_bed_batch_zbuf` + `wrap_game_batch_framed` helper.
- **`ICR-NET-05` (Compression Offload)**: Pure sync compression paths preserved for TinyCC `goose run` compatibility (`reference.md §22` TLS constraint); companion `src/native/lw_net.c` TLS workspace remains outside Squad 8 ownership.

## 2. Protocol Wiring & Fuzz Reconnect Fix
- **`Pl9DomainStore` & `WorldBorderState` Wiring**: Added official Java 26.3 (`CB_PLAY_CLEAR_TITLES=14`, `CB_PLAY_STOP_SOUND=121`, `encode_initialize_border`, `encode_clear_titles`, `encode_stop_sound`) and Bedrock 26.66 (`PK_STOP_SOUND=0x57`, `encode_stop_sound`) codecs; wired `crossplay::sync_pl9_domain_store` into `crossplay::flush_cross_edition_events` covering `/title`, `/playsound`/`/stopsound`, `/particle`, `/scoreboard`, `/bossbar`, and `/worldborder` for both editions.
- **Shared Cross-Edition Containers (`XT3 ICR-3`)**: Added cycle-free `JavaContainerSlotRelay` (`g_java_pending_chest_slots`) and `BedrockContainerSlotRelay` (`bsrv.pending_container_slots`), populated on Java (`play_actions_containers.goose`) and Bedrock (`play_inventory.goose`) chest mutations, drained in `crossplay::flush_cross_edition_events` via `broadcast_shared_chest_slot`.
- **Rapid-Reconnect Login Timeout Fix (`regression_fuzz_sc0000_seed832703729_min.json`)**: Reused closed `JavaConn` slots in `poll.goose`, evicted stale same-username connections on `SB_LOGIN_HELLO`, and skipped blocking external Mojang/Ely.by HTTPS skin fetches on offline ephemeral/test ports (`!s.online_mode && s.skin_source == "auto" && s.port != 25565`) in `handshake.goose`.

## 3. XT1–XT4 Verification & Version Hygiene
- Implemented `XT2 ICR-1` (`java_packets::encode_mob_metadata` for `on_fire` + Creeper `ignited`) and hooked it into `crossplay::sync_mobs`.
- Added `test_s8_pl9_and_mob_metadata` (and fixed pre-existing `Player` field order) in `tests/test_area14_crossplay.goose`; verified all XT1–XT4 tests pass.
- Old-version grep across `src/protocol/**`: **0 old-version code identifiers** (only 4 historical format comments in `nbt.goose` & `signaling.goose`).
- `python tools/cli/check_deps.py`: **PASS** (`256` files, `1,370` edges, `0` violations, `0` cycles).
