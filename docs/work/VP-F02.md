# VP-F02 — Java 26.3 Oracle Runner & Pool Audit

- **Agent**: F02 (`VP-F02`)
- **Target**: Java 26.3 (Protocol 777, DataVersion 5023)
- **Owned Paths**: `tools/oracle/run_java_oracle.py`, `tools/oracle/java_pool.py`, `docs/work/VP-F02.md`
- **Build / Live Server Execution**: `goose build`, `goose run`, and `server.jar` were NOT executed per mission rules. Non-live Python unit tests (`TestJavaOraclePool`, `TestCliAndGuards`) and offline property/lifecycle checks were executed and passed.

## 1. Audit Summary

| Area | Status | Key Evidence & Outcome |
|---|---|---|
| World Type (`superflat` vs `default`) & Spawn Y (`-60` vs `64`) | Fixed | `tools/oracle/java_pool.py:161-174`, `tools/oracle/run_java_oracle.py:217,257-260,327` — added `normalize_level_type()` so `"superflat"`/`"flat"` canonicalize to `"minecraft:flat"` (Classic Flat: surface `Y=-61`, spawn `Y=-60`, `generate-structures=false`) instead of silently falling back to Overworld `minecraft:normal` (`Y>=64`) in Vanilla 26.3. Added `expected_spawn_y` property (`-60` flat / `64` normal). |
| `server.properties` Generation | Fixed | `tools/oracle/run_java_oracle.py:173-180,327-357` — escaped `\r`, `\n`, `\`, `:`, `=` in `_escape_properties_value`, applied escaping to `level-seed` and `rcon.password` (previously only `level-type` was escaped), made `generate-structures` flat detection case-insensitive, and added optional `extra_properties` (included in `oracle_config_dict()` for cache-key soundness). Verified `pause-when-empty-seconds=-1`, `online-mode=false`, `enforce-secure-profile=false`, `force-gamemode=true`, `spawn-protection=0`. |
| Pool & Port Lifecycle (`java_pool.py`) | Fixed | `tools/oracle/java_pool.py:177-186,216-255,320-416` — added `port_min`/`port_max` kwargs (fixing `tools/oracle/record.py:119` `TypeError`), added `self._booting` slot reservation under `self._lock` to close concurrent `max_instances` race, fixed port leak when `factory(...)` raises before `server.start()`, included `rcon_password` and normalized `level_type` in `PoolConfigKey`, and pruned dead weakrefs in `_ACTIVE_POOLS`. |
| Cleanup Reliability (`run_java_oracle.py`) | Fixed | `tools/oracle/run_java_oracle.py:183-195,244,548-601,673-687` — added `self._stop_lock` for thread-safe idempotent `stop()`, avoided redundant stdin `stop` after RCON `stop`, added `_remove_dir_reliable()` with retry loop for Windows `session.lock`/`latest.log` handle release (only clearing `self.work_dir` once removed), pruned dead weakrefs in `_LIVE_SERVERS`, and prevented `--port-range` from allocating a server port equal to an explicit `--rcon-port`. |

## 2. Detailed Findings & Fixes

### 2.1 World Type & Spawn Coordinates (`Y=-60` vs `Y=64`)
- **Finding**: `JavaOracleServer` (`tools/oracle/run_java_oracle.py:180`) and `JavaOraclePool.acquire` (`tools/oracle/java_pool.py:288`) default to `level_type="minecraft:flat"`, which in Vanilla Java 26.3 spawns players at `Y=-60` (Classic Flat: bedrock `-64`, dirt `-63..-62`, grass `-61`). However, passing LivingWorld's alias `"superflat"` (or `"default"`/`"overworld"`) wrote `level-type=superflat` directly to `server.properties`, which Vanilla 26.3 does not recognize and silently falls back to `minecraft:normal` (Overworld spawn `Y>=64`). In addition, `generate-structures` checked `"flat" in self.level_type` case-sensitively.
- **Fix**: Added `normalize_level_type()` in `tools/oracle/java_pool.py:161-174` and wired it into both `JavaOraclePool.acquire` and `JavaOracleServer.__init__` (`tools/oracle/run_java_oracle.py:217`). Exposed `JavaOracleServer.expected_spawn_y` (`-60` for flat, `64` baseline for normal) at `tools/oracle/run_java_oracle.py:257-260`.

### 2.2 `server.properties` Generation
- **Finding**: `_escape_properties_value()` (`tools/oracle/run_java_oracle.py:173-180`) did not escape `\r`/`\n` and was only applied to `level-type`, leaving `level-seed` and `rcon.password` unescaped. Callers also had no way to pass custom `server.properties` overrides (such as `generator-settings` or `spawn-monsters`).
- **Fix**: Extended `_escape_properties_value()` to escape `\r`/`\n`, applied it to `level-seed`, `level-type`, `rcon.password`, and optional `extra_properties` (`tools/oracle/run_java_oracle.py:327-357`), and included `extra_properties` in `oracle_config_dict()` (`tools/oracle/run_java_oracle.py:262-276`).

### 2.3 Pool API & Concurrency (`tools/oracle/java_pool.py`)
- **Finding 1 (Caller crash)**: `tools/oracle/record.py:119` instantiates `JavaOraclePool(port_min=port_min, port_max=port_max, max_instances=4)`, which raised `TypeError` because `JavaOraclePool.__init__` only accepted `port_range`.
- **Finding 2 (`max_instances` race)**: `acquire()` released `self._lock` before calling `server.start()` without reserving a slot, allowing concurrent threads to exceed `max_instances`.
- **Finding 3 (Port leak on factory error)**: `self.port_allocator.allocate(...)` ran outside the `try/except` guarding `factory(...)`, leaking leased ports if `factory(...)` raised.
- **Finding 4 (Cache/reuse key)**: `PoolConfigKey` omitted `rcon_password` and unnormalized `level_type`, risking reuse of an RCON server with the wrong password or missing reuse across `"flat"` vs `"minecraft:flat"`.
- **Fix**: Resolved all four in `tools/oracle/java_pool.py:177-186,216-255,320-416` (`port_min`/`port_max` support, `self._booting` slot reservation, full `try/except` port release, updated `PoolConfigKey`, and dead-weakref pruning in `_ACTIVE_POOLS`).

### 2.4 Cleanup Reliability (`tools/oracle/run_java_oracle.py`)
- **Finding 1 (Windows temp-dir leak)**: `stop()` called `shutil.rmtree(self.work_dir, ignore_errors=True)` once immediately after process exit and unconditionally cleared `self.work_dir = ""`, silently leaking `lw_java_oracle_*` temp dirs when Windows briefly held locks on `session.lock` or `latest.log`.
- **Finding 2 (Non-idempotent concurrent `stop()`)**: `stop()` had no lock against concurrent `atexit`/signal/main-thread calls and wrote `"stop\n"` to stdin even after a successful RCON `"stop"`.
- **Finding 3 (CLI port collision)**: `--port-range` with an explicit `--rcon-port` inside the range could allocate `port == rcon_port`, failing in `_prepare_dir()`.
- **Fix**: Added `_remove_dir_reliable()` (`tools/oracle/run_java_oracle.py:183-195`), `self._stop_lock` and `rcon_stopped` check in `stop()` (`tools/oracle/run_java_oracle.py:548-601`), dead-weakref pruning in `_LIVE_SERVERS`, and RCON port exclusion in `main()` (`tools/oracle/run_java_oracle.py:673-687`).

## 3. Verification Performed & Remaining Needs

- **Executed (pass)**:
  - `python -m py_compile tools/oracle/java_pool.py tools/oracle/run_java_oracle.py` — exit 0.
  - `python -m unittest -v tools.oracle.test_java_oracle.TestJavaOraclePool tools.oracle.test_java_oracle.TestCliAndGuards` — 7/7 tests passed (`0.023s`).
  - Offline verification script confirming `normalize_level_type` aliases, `expected_spawn_y` (`-60` vs `64`), escaped `server.properties` + `extra_properties`, temp-dir cleanup in `stop()`, `JavaOraclePool(port_min=..., port_max=...)`, and port/`booting` release on factory failure — `ALL_CHECKS_PASSED`.
- **Remaining (integration gate with `server.jar` enabled)**:
  - Run `python -m unittest -v tools.oracle.test_java_oracle.TestLiveJava263OracleSmoke` against `.cache/mc-26.3/server.jar` to verify live Java 26.3 (Protocol 777 / DataVersion 5023) boot, SLP ping, `/tick freeze` + `/tick step`, and clean shutdown/temp-dir removal.
