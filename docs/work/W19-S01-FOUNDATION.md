---
wp: W19-S01-FOUNDATION
squad: Squad 1 (Foundation & Core)
branch: wp/w19-s01-foundation
baseline: be4614cdf96b1e31347939e75b7985023fffec0f
status: done
---

# W19-S01 Foundation & Oracle — Wave 19 Audit & Reconciliation Report

## 1. Baseline & Gate Results (`be4614c` + `wp/w19-s01-foundation`)

| Gate / Suite | Result | Exact Details |
|---|---|---|
| `goose format --check livingworld.goose` | **PASS** | Clean |
| `goose check livingworld.goose` | **FAIL (non-owned)** | `src/entity/mob/targeting.goose:88`: `struct MobEntity has no field admiring_gold` (Squad 5 owned) |
| `goose check tests/run_tests.goose` | **FAIL (non-owned)** | Same `src/entity/mob/targeting.goose:88` error via `tests/test_entity.goose:884` |
| `tools/cli/check_deps.py` | **PASS** | `397` `.goose` files, `2,150` internal edges, `0` violations, `0` cycles |
| `tools/cli/wp_status.py --check-ownership` | **PASS** | `407/407` tracked source files mapped, `0` orphans, `0` duplicates, `0` stale |
| `tools/codegen/gen_indexes.py --check` | **PASS** | `461` `.goose` files, `sha256=8d60db324a66` |
| `tools/cli/run_ci.py --only-py-tests` | **PASS (4/4)** | `tools/cli` (`34/34`), `tools/codegen` (`1/1`, 1 skipped offline), `tools/difftest` (`82/82`), `tools/oracle` (`22/23`, 1 skipped without `LW_JAVA_ORACLE_JAR`; `23/23` with env) |

## 2. Subagent Audit Findings (A01–A10)

- **A01 (Baseline CI)**: Python suites (`139/140` + 1 env-gated live smoke), DAG (`0` violations), ownership (`407/407`), and `gen_indexes.py --check` all PASS on `be4614c`. `goose check` fails on non-owned `src/entity/mob/targeting.goose:88` (`MobEntity.admiring_gold` missing).
- **A02 (Java 26.3 Oracle)**: `server.jar` (`62,294,556 B`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`) verified at `%TEMP%\lw-oracle\java-26.3\server.jar`; Proto `777`, DV `5023`, live boot `0.549s`, `tools/oracle` `23/23` PASS with `LW_JAVA_ORACLE_JAR`, fixtures `19/19` PASS. Noted `ORACLE-PATH-01` (missing `.cache/mc-26.3/server.jar`) and `ORACLE-RECORD-01` (`record.py:119` `port_min` kwarg mismatch with `JavaOraclePool.__init__`).
- **A03 (BDS 1.26.66.1 Oracle)**: Proto `2225` (`Mojang/bedrock-protocol-docs v1.26.66`); `test_bds_pool.py` `4/4` PASS, `--dry-run` PASS; live mode fail-closes `blocked_auth_required` (`RSK-01`: NetherNet-only, `Login 0x01` rejected with `readNoHeader failed! packetId: 1` without licensed Xbox Live / PlayFab `GameServerToken`).
- **A04 (Differential Comparator)**: `tools/difftest/difftest_core.py` (`129` lines) enforces whitelist-only normalization (`NORMALIZER_WHITELIST_KEYS`, never strips gameplay/RNG/tick order) and deterministic `ddmin` shrinking; `difftest.py` (`1,856` lines) + `82/82` `tools/difftest` unit tests PASS.
- **A05 (`--tick-lockstep` & FLK-01/FLK-02)**: `tick_lockstep.py` (`306` lines, `7/7` unit tests PASS) + `test_difftest_isolation.py` (`5/5` PASS) + `fuzzer.py --dry-run --shrink` (`5/5` PASS, `SEED_REPEATABLE=True`).
- **A06 (Scenario & Bot Infra)**: `java_bot.py` (`40` lines), `bedrock_bot.py` (`816` lines), `fuzzer.py` (`1,186` lines) + `ddmin` minimization (`test_bots_dsl.py`, `test_java_bot.py`, `test_fuzzer.py`) all PASS in `82/82` `tools/difftest` suite.
- **A07 (Runtime Coverage)**: `coverage_report.py --summary` reports `46,955/46,955` (`100.00%`) static scenario coverage across `65` scenarios and `64` Goose tests; `runtime_coverage.py` (`1,245` lines) enforces paired `livingworld_sha256` & `JAVA_ORACLE_SHA1` provenance binding.
- **A08 (Registry Codegen)**: `gen_indexes.py --check` PASS (`461` files, `sha256=8d60db324a66`); `gen_registries.py --check --java-only --java-reports %TEMP%\lw-oracle\java-26.3\generated\reports` PASS byte-exact (`1,286` blocks, `35,723` states, `lw_java_26_3_sync.c`, `generated_damage_feedback.goose`).
- **A09 (CI, DAG & `docs/DECISIONS.md`)**: `check_deps.py` (`0` violations), `wp_status.py` (`407/407`), `merge_queue.py` (`9/9` unit tests PASS); removed stray `>>>>>>> staging/w8-batch1` conflict marker in `docs/DECISIONS.md`.
- **A10 (Docs Reconciliation)**: Reconciled stale revision refs in `README.md`, `docs/BLOCKERS.md`, `docs/PROGRESS.md`, `docs/FINAL_REPORT.md` (removed stale `"Waiting ~16 min"` soak note), `docs/OWNERSHIP.md` (`391 -> 407`), and `docs/RISK_REGISTER.md` (`2d33fde -> be4614c`).
