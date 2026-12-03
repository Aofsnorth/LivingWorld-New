# LivingWorld-New Backup & Restore Procedure (`D10`)

- **Last Verified:** `2026-12-03` (`staging/w8-batch1 @ 2d33fde`)
- **Critical Directories:** `config/` (`config.yml`, `ops.txt`), `worlds/<world_name>/` (`level.meta`, `region/` LWR2 files, `playerdata/`, `containers/`)

## 1. Consistent Backup Procedure

To guarantee point-in-time consistency across `level.meta`, LWR2 regions, and `playerdata/`:

1. **Cold Backup (Recommended for Zero-Drift Snapshots)**:
   - Stop the server gracefully via console `stop` or `SIGINT` so `stop_server` flushes all dirty chunks and metadata atomically.
   - Archive `config/` and `worlds/<world_name>/` with a UTC timestamp and record SHA-256 checksums.
2. **Hot Snapshot (When Downtime Is Not Acceptable)**:
   - Because `write_file_atomic` ensures each individual `level.meta` and LWR2 file is atomically replaced on disk, copy `worlds/<world_name>/` immediately after a save flush (`save-all`) and verify checksums on the copied archive.

## 2. Restore & Verification Procedure

A backup is **not** considered valid until restore verification passes:

1. Stop `livingworld.exe` gracefully.
2. Move the existing `worlds/<world_name>/` to a dated `.pre_restore` staging folder (never delete prior data before verification).
3. Extract the verified backup archive into `worlds/<world_name>/` and verify SHA-256 checksums match the backup manifest.
4. Start `livingworld.exe` on an isolated verification port (or production port during maintenance window) and verify:
   - `level.meta` loads with `dataVersion: 5023` (`"26.3"`) and zero quarantine warnings.
   - Modified blocks, chests/furnaces, and player inventory/health/position match pre-backup state.
5. **Automated Persistence Round-Trip Evidence**: Save/load round-trip correctness for chunks (LWR2 v5/v6), `level.meta`, playerdata, and container persistence is continuously validated in `tests/run_tests.goose` and standalone persistence suites inside `tools/cli/run_ci.py` (as well as the `world_io` benchmark with `persistence: true` in `bench/RESULTS.md`).
