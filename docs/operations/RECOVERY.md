# LivingWorld-New Crash & Corruption Recovery Procedure (`D10`)

- **Last Verified:** `2026-12-03` (`staging/w8-batch1 @ 2d33fde`)
- **Authoritative Modules:** `src/world/persistence/chunks.goose`, `src/world/persistence/meta.goose`, `src/entity/player/persistence.goose`, `src/server/server.goose`

## 1. Built-In Data-Integrity Protections

1. **Atomic File Replacement**: `level.meta` (`src/world/persistence/meta.goose`) and LWR2 chunk region files (`src/world/persistence/chunks.goose`) write via `write_file_atomic`, preventing half-written files on abrupt power loss or process termination.
2. **Version & Bitmask Validation**:
   - Chunk decoders validate format version (`v5` or `v6`) and section bitmasks before unpacking sections `0..23`.
   - `level.meta` enforces `DataVersion 5023` (`"26.3"`), maintains `versionHistory`, and explicitly rejects unsupported older/newer save formats rather than silently corrupting state.
3. **Automatic Corrupt Region Quarantine**:
   - If an LWR2 region index fails header/bounds verification during load, `src/world/persistence/chunks.goose` quarantines the corrupt region (`corrupt LWR2 region index (quarantined)`) and emits a structured error rather than panicking or reading out-of-bounds memory.

## 2. Crash Recovery Steps

1. **Verify Process Exit**: Confirm no stale `livingworld.exe` process holds TCP `25565` or UDP `19132` (`tasklist` / `ss -tulpn`).
2. **Inspect Logs for Quarantined Files**: Search server logs for `corrupt LWR2 region index (quarantined)`, `unknown chunk format version`, or `level.meta` rejection errors.
3. **Preserve Forensic Copy**: Copy the `worlds/<name>/` directory before attempting repair or restore.
4. **Restore Clean State**:
   - If `level.meta` is damaged or rejected, restore `level.meta` from the latest verified backup (`docs/operations/BACKUP_RESTORE.md`).
   - If a specific LWR2 region was quarantined, either restore that region file from backup or allow deterministic regeneration from the world seed (accepting loss of player edits in that region only).
5. **Post-Recovery Validation**: Start `livingworld.exe`, verify clean startup logs, connect a test client, and confirm spawn chunk, player inventory (`playerdata/`), and container contents load without errors.
