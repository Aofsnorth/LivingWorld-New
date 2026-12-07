# VP-F03 — BDS 1.26.66.1 Oracle Pool & Protocol 2225 Probe Audit

- **Work Package**: `VP-F03` (Agent `F03`)
- **Target Versions**: Bedrock `26.66` (`1.26.66`), Protocol `2225`, official BDS `1.26.66.1`
- **Owned Paths**:
  - `tools/oracle/bds_pool.py`
  - `tools/difftest/bedrock_oracle_probe.py`
  - `docs/work/VP-F03.md`

---

## 1. Evidence-Backed Findings

### `tools/oracle/bds_pool.py`
1. **Protocol/version identity (`bds_pool.py:28-30`)**: `EXPECTED_BEDROCK_VERSION = "1.26.66"` and `EXPECTED_BEDROCK_PROTOCOL = 2225` match the target, but `EXPECTED_BDS_VERSION = "1.26.66.1"` was not surfaced in JSON result payloads.
2. **Unused `cache_dir` & missing scenario JSON hashing (`bds_pool.py:5-6, 154-190`)**: The module docstring promised trace metadata caching under `.cache/oracle-traces/`, and `tools/oracle/record.py:163` passes `cache_dir=args.cache_dir or None` while expecting `status in ("cache_hit", "recorded", "recorded_dry_run")`, yet `record_bds_scenario()` ignored `cache_dir` and hashed raw `scenario_arg` path strings instead of file contents when given a JSON scenario path.
3. **Unvalidated `port_range` parsing (`bds_pool.py:163`)**: Split `port_range` via raw `int(x)` comprehension without bounds/format validation.
4. **IPv6 port availability gap (`bds_pool.py:97-130`)**: `BdsPortAllocator.allocate_pair()` allocated `(p4, p6)` for `server-port` and `server-portv6`, but checked `p6` only on IPv4 `127.0.0.1` (`AF_INET`), never `::1` (`AF_INET6`).
5. **CLI exit code & missing `--cache-dir` (`bds_pool.py:193-214`)**: `main()` always returned exit code `0` even when live mode returned `status: "blocked_auth_required"`, diverging from `tools/oracle/record.py:167` (`0` only for `cache_hit`/`recorded`/`recorded_dry_run`, else `1`).
6. **`server.properties` determinism (`bds_pool.py:65-94`)**: Omitted `level-type` and `enable-lan-visibility=false`.

### `tools/difftest/bedrock_oracle_probe.py`
1. **Hardcoded `"transport": "raknet"` (`bedrock_oracle_probe.py:29`)**: Official BDS `1.26.66.1` enforces NetherNet-only transport (`docs/BEDROCK_LOGIN_EVIDENCE.md:50-52`, `tools/oracle/bds_pool.py:8-15`), yet the probe had no `--transport` flag and did not classify NetherNet-only or `PacketViolationWarning (156)` / `readNoHeader failed` diagnostics in `server.log`.
2. **Silent startup timeout & early-crash fallthrough (`bedrock_oracle_probe.py:38-45`)**: The 60s wait loop broke on `"Server started"` or timeout/process-exit without checking whether startup actually succeeded, falling through into bot connection attempts even if BDS crashed or timed out.
3. **Synthetic offline Login retry loop & hardcoded timeouts (`bedrock_oracle_probe.py:46-66`)**: Defaulted to 3 synthetic offline `bot.login()` attempts (conflicting with the no-looping-synthetic-Login rule in `bds_pool.py:12-16`) with hardcoded `timeout=2`, `bot.pump(1)`, `60`s startup, and `15`s shutdown timeouts.
4. **Unsafe BDS shutdown (`bedrock_oracle_probe.py:68-74`)**: Wrote `b"stop\n"` to `proc.stdin` without guarding `BrokenPipeError`/`OSError`, never closed `proc.stdin`, and called unbounded `proc.wait()` after `proc.kill()`.
5. **Missing distribution crash & shallow parity telemetry (`bedrock_oracle_probe.py:21, 52-57, 77`)**: `Path(args.distribution).resolve(strict=True)` crashed with an unhandled traceback instead of writing structured failure JSON to `--out`; `out_path.parent` was not created; parity output lacked explicit `expected_protocol` (`2225`), `expected_version` (`1.26.66`), `expected_bds_version` (`1.26.66.1`), and per-packet Protocol 2225 handshake milestones (`PK_NETWORK_SETTINGS` `0x8F`, `PK_PLAY_STATUS` `0x02`, `PK_START_GAME` `0x0B`, `PK_LEVEL_CHUNK` `0x3A`).

---

## 2. Fixes Made

### `tools/oracle/bds_pool.py`
- Added `EXPECTED_BDS_VERSION = "1.26.66.1"` and included `"bds_version"` in all `record_bds_scenario()` responses.
- Added `parse_port_range()` with strict `min-max` and `1..65535` validation.
- Added `level_type` and `enable_lan_visibility=False` to `render_bds_server_properties()`.
- Extended `is_udp_port_free()` with `family` support and added `_is_udp_v6_port_free(p6)` inside `BdsPortAllocator.allocate_pair()`.
- Wired `cache_dir` persistence/lookup (`metadata.json` keyed by `key[:2]/key`) and JSON scenario file loading (`_load_scenario_payload()`) in `record_bds_scenario()`, returning `status: "cache_hit"` when cached metadata matches `cache_key` and `protocol == 2225`.
- Added `--cache-dir` to `main()` and aligned exit codes with `tools/oracle/record.py` (`0` for `cache_hit`/`recorded`/`recorded_dry_run`, `1` otherwise).

### `tools/difftest/bedrock_oracle_probe.py`
- Surfaced `BEDROCK_PROTOCOL` (`2225`), `BEDROCK_VERSION` (`1.26.66`), and `EXPECTED_BDS_VERSION` (`1.26.66.1`) in output JSON.
- Added `classify_server_log()` to extract `server_started`, `nethernet_only_detected`, and `auth_violation_detected` diagnostics.
- Added `evaluate_attempt_parity()` checking MOTD protocol/version and Protocol 2225 packet milestones (`PK_NETWORK_SETTINGS`, `PK_PLAY_STATUS`, `PK_START_GAME`, `PK_LEVEL_CHUNK`, spawn, disconnect reason).
- Added fail-fast startup tracking (`started`, `startup_elapsed_s`, `startup_error`) so early exit or timeout skips bot attempts cleanly.
- Added configurable CLI flags: `--transport {raknet,nethernet}`, `--attempts` (default `1`), `--startup-timeout`, `--bot-timeout`, `--pump-seconds`, and `--shutdown-timeout`.
- Added `stop_bds_process()` with safe `BrokenPipeError`/`OSError` guards, `stdin.close()`, and bounded post-kill wait (`timeout=5.0`).
- Handled missing distribution directory / executable gracefully by creating `out_path.parent` and writing structured failure JSON with exit code `1`.

---

## 3. Verification Performed & Remaining Verification Needs

### Verified (this WP)
- `python -X utf8 -m py_compile tools/oracle/bds_pool.py tools/difftest/bedrock_oracle_probe.py`: **PASS**.
- `python -X utf8 -m unittest tools/oracle/test_bds_pool.py tools/oracle/test_record_cli.py -v`: **6/6 PASS**.
- Smoke verification of `parse_port_range()`, `bds_pool` `cache_dir` write + `cache_hit` roundtrip, `bds_pool.main()` exit codes (`0` dry-run, `1` live `blocked_auth_required`), `bedrock_oracle_probe.main()` missing-distribution structured JSON output, and `classify_server_log()`: **PASS**.

### Remaining Verification Needs
- **Local BDS binary absent**: `.cache/bds-1.26.66.1` is not present in the current workspace, so live BDS boot/shutdown timing (`bedrock_oracle_probe.py` against `bedrock_server.exe`) could not be executed in this pass.
- **Licensed Auth Blocker (external)**: Live BDS `1.26.66.1` gameplay capture remains blocked on NetherNet + licensed Xbox Live / PlayFab authentication (`PacketViolationWarning 156: Connection Request invalid. readNoHeader failed! packetId: 1`, per `docs/BEDROCK_LOGIN_EVIDENCE.md`).
- **Optional follow-up (outside owned paths)**: Add unit tests in `tools/oracle/test_bds_pool.py` covering `parse_port_range()`, `cache_dir` hit/miss, and CLI exit code `1` on `blocked_auth_required`, plus unit tests for `bedrock_oracle_probe.py` helpers (`classify_server_log`, `evaluate_attempt_parity`, `stop_bds_process`).
