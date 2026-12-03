# LivingWorld-New Operations Runbook (`D10` / `D11` / `D14`)

- **Target Versions:** Java Edition `26.3` (Protocol `777`, TCP `25565`) & Bedrock Edition `26.66` / `1.26.66` (Protocol `2225`, UDP/NetherNet `19132`)
- **Last Verified:** `2026-12-03` (`staging/w8-batch1 @ 2d33fde`)

## 1. Build & Startup

```bash
# Mandatory pre-flight validation gate
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld.exe livingworld.goose

# Start server (reads config/config.yml and config/ops.txt)
./livingworld.exe
```

### Startup Verification Checklist
1. Confirm `config/config.yml` parses cleanly (`java.port`, `bedrock.port`, `world.type`, `world.seed`, `world.persistence`, `defaultGamemode`).
2. Confirm `worlds/<name>/level.meta` reports `"dataVersion": 5023` and `"minecraftVersion": "26.3"`.
3. Confirm Java TCP listener (`25565` or configured port) and Bedrock listener (`19132` or configured port) bind without port conflicts.
4. Confirm startup latency (measured baseline: `~31.6 ms` on Ryzen 7 7435HS).

## 2. Observability & Runtime Diagnostics (`D11`)

- **Structured Logging**: Emitted via `src/core/logging` with subsystem tags (`java`, `bedrock`, `world`, `server`, `persistence`, `anticheat`). Secrets and session tokens are never logged.
- **Tick & Phase Profiling**: Built-in per-tick MSPT telemetry breaks down `input`, `world`, `entities`, `chunks`, `lighting`, and `network` phases (`tools/bench/bench_mspt.py` and `tools/bench/bench_soak.py`).
- **Measured Baselines (`bench/RESULTS.md`)**:
  - `idle`: `0.0709 ms` mean / `0.1181 ms` p99 / `9.45 MiB` peak RSS.
  - `bots20`: `0.6649 ms` mean / `1.0211 ms` p99 / `16.21 MiB` peak RSS.
  - `bots100`: `11.4151 ms` mean / `14.0327 ms` p99 / `33.29 MiB` peak RSS.
  - `bots300`: `21.4675 ms` mean / `30.7881 ms` p99 / `73.40 MiB` peak RSS.
  - `chunkgen` (`2` sprinting bots, `vd=4`): `1.4278 ms` mean / `5.4343 ms` p99 / `5.9320 ms` max / `0` ticks `>50 ms`.

### Diagnosing Tick Spikes (`> 50 ms`)
1. Check per-phase MSPT breakdown (`bench_mspt.py` / server tick profiler) to isolate whether the spike is in `input`, `chunks`, `lighting`, or `world`.
2. Verify lighting budget (`4 ms`/tick edit cap in `src/world/world/lighting.goose` + `2`-chunk/tick relit broadcast cap in `src/world/world/scheduler.goose`).
3. Verify non-loading chunk reads (`world::get_block_or_air`) are used on movement/vitals hot paths so unloaded chunk lookups never stall the tick thread.
4. Check active connections and anticheat packet-rate logs (`MAX_PACKETS_PER_TICK = 256`, `MAX_PACKETS_PER_SEC = 200`).

## 3. Graceful Shutdown

- Send `stop` on the server console or `SIGINT` (`Ctrl+C`).
- `src/server/server.goose` exits the `while !net::stop_requested()` loop, stops the TUI (`tui::stop`), and runs idempotent `stop_server`:
  1. Stops Java listener (`java_proto::stop`) and Bedrock NetherNet/UDP listeners (`bedrock_proto::nethernet_stop`, `bedrock_proto::stop`).
  2. Stops resource-pack HTTP server (`resourcepack::stop_pack_http`).
  3. Drains and shuts down async chunk generation workers (`world::shutdown_async_chunk_gen`).
  4. Flushes dirty chunks, `level.meta`, and `playerdata` atomically via `write_file_atomic`.
