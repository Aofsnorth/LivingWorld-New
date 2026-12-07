# VP-PF09: Cross-Platform CI Reliability Audit (Linux / Windows / macOS)

- **Work Package:** VP-PF09 (Agent PF09 — Read-Only Audit)
- **Scope:** `.github/workflows/ci.yml`, `.github/workflows/release.yml`, `tools/cli/run_ci.py`, `src/lw.build`, `livingworld.build`, `tools/cli/test_crypto_native.py`, `tools/codegen/gen_bedrock_cooldown_pack.py`, `tools/oracle/build_tick_agent.py`, `tools/wp/status.cmd`
- **Date:** 2026-12-06
- **Status:** Complete (audit only; no source or workflow files modified)

---

## Executive Summary

The CI pipeline has strong security hygiene (40-char SHA pinning, `permissions: {}`, `persist-credentials: false`, SHA-256 Goose verification, 3-OS matrix with `fail-fast: false`), and all 79 `tests/test_*.goose` suites are cleanly partitioned across `tests/run_tests.goose` (20) and `STANDALONE_GOOSE_TESTS` (59) with zero unregistered or overlapping suites.

However, the audit identified **1 guaranteed release failure**, **4 high-severity cross-platform reliability/flakiness risks**, and **4 medium-severity gate-coverage and portability gaps** across Linux, Windows, and macOS.

---

## Findings

### Critical (Guaranteed Failure)

1. **Broken CLI tool paths in `release.yml` across all 3 OSes**
   - **Evidence:** `.github/workflows/release.yml:135-136` (Unix) and `.github/workflows/release.yml:150-151` (Windows) invoke:
     - `goose build -o ".../packconvert" tools/packconvert.goose`
     - `goose build -o ".../worldstat" tools/worldstat.goose`
   - **Impact:** Both files were moved into `tools/cli/` (`tools/cli/packconvert.goose`, `tools/cli/worldstat.goose`), and `.github/workflows/ci.yml:152-154` explicitly forbids loose `.goose` files at `tools/` root. Every tagged release will fail on Linux, macOS, and Windows.
   - **Fix:** Update paths to `tools/cli/packconvert.goose` and `tools/cli/worldstat.goose` (and decide whether `regdump`, `versioncheck`, and `worldview` should also be packaged).

---

### High (Cross-Platform Breakage, Flakiness & Timeout Risks)

2. **Unaliased `python` & unpinned Python runtime in `build-and-test` matrix**
   - **Evidence:** `.github/workflows/ci.yml:426` (`python tools/codegen/gen_bedrock_cooldown_pack.py --download`) and `.github/workflows/ci.yml:442` (`python -X utf8 tools/cli/run_ci.py --only-standalone-tests`).
   - **Impact:**
     - `build-and-test` never calls `actions/setup-python`, so Python versions drift with GitHub runner image updates.
     - `macos-latest` and minimal Linux images do not guarantee an unaliased `python` binary (all other jobs in `ci.yml:47,129,182-185,189,194,258,285` use `python3`).
     - `ci.yml:426` omits `-X utf8`, exposing Windows (`cp1252` default) to encoding errors if any stdout/file I/O omits explicit UTF-8.
   - **Fix:** Add SHA-pinned `actions/setup-python` to all Python-using jobs (or normalize invocation to `python3` on Unix / `python` on Windows with `-X utf8`).

3. **Uncached, non-retried external Mojang CDN download on every matrix leg**
   - **Evidence:** `.github/workflows/ci.yml:425-426` calls `gen_bedrock_cooldown_pack.py --download` on all 3 OSes; `tools/codegen/gen_bedrock_cooldown_pack.py:21,326-335` performs a single `urlopen(CLIENT_URL, timeout=60)` with no retry/backoff. Similarly, Goose tarball/zip downloads (`ci.yml:112,242,372,383,395`; `release.yml:76,87,99`) have no `--retry` / retry loop on cache miss.
   - **Impact:** Any transient `piston-data.mojang.com` or GitHub Releases network glitch/rate-limit flakes CI across all 3 OSes.
   - **Fix:** Cache `.cache/mc-26.3/client-hud-reference.jar` (keyed by `CLIENT_SHA1`) or `.cache/bedrock-cooldown-v2/` via `actions/cache`, add bounded exponential-backoff retry in `get_client()`, and add `--retry 3 --retry-all-errors` to `curl` steps.

4. **Windows build output naming & shell-dependent smoke test**
   - **Evidence:** `.github/workflows/ci.yml:444-448` runs `goose build -o livingworld livingworld.goose` and `./livingworld --version` with no `shell:` override and no `.exe` extension on Windows (unlike `.github/workflows/release.yml:148,152` and `tools/cli/run_ci.py:104-105`).
   - **Impact:** Relies on Goose implicitly appending `.exe` and `pwsh` resolving `./livingworld` to `livingworld.exe` on Windows, and dirties the repo root with an untracked binary.
   - **Fix:** Mirror `release.yml` / `run_ci.py` by using platform-appropriate output names (`livingworld.exe` on Windows) or running the smoke test against a temp output binary.

5. **Sequential 59-suite standalone runtime vs. 30-minute job timeout & TinyCC fallback blind spots**
   - **Evidence:**
     - `.github/workflows/ci.yml:346` sets `timeout-minutes: 30` for `build-and-test`, which runs `tests/run_tests.goose` + all **59** suites in `STANDALONE_GOOSE_TESTS` sequentially (`tools/cli/run_ci.py:34-94,162-177`, `timeout=120s` each) + full server build.
     - `.github/workflows/ci.yml:428-439` builds `tests/run_tests.goose` natively on macOS, but runs `goose run` directly on Linux and Windows without the signal-crash fallback.
     - `tools/cli/run_ci.py:296` only triggers native fallback on `proc.returncode < 0 or proc.returncode == 139` — missing Windows access violations (`0xC0000005` / `3221225477`), `SIGABRT` (`134`), and macOS ARM64 `SIGBUS` (`138`).
     - On fallback (`run_ci.py:301-321`), `goose run`, `goose build`, and `native_bin` each receive a full `timeout` budget (up to `360s` per suite), and the JSON summary does not flag that a TinyCC crash occurred.
   - **Fix:** Expand crash detection to include `134`, `138`, and Windows `0xC0000005` (or `-1073741819`), track `tinycc_fallback: true` in step output, enforce a shared per-step deadline, and consider sharding/parallelizing standalone tests with isolated temp dirs if runner wall-clock time approaches 20+ minutes.

---

### Medium (Gate Coverage Drift & Compiler/Tooling Portability)

6. **CI workflow skips 3 local `run_ci.py` gates and narrows 2 others**
   - **Evidence:**
     - `.github/workflows/ci.yml:189,258,442` only invokes `run_ci.py` in `subset_mode` (`--only-py-tests`, `--only-check-standalone-tests`, `--only-standalone-tests`), bypassing `run_ci.py:620-632`:
       - `check_test_registration()` (`run_ci.py:443-475`) — **never runs in CI**.
       - `check_generated_provenance()` (`run_ci.py:478-507`) — **never runs in CI**.
       - `check_compatibility_matrix_drift()` (`run_ci.py:510-541`) — **never runs in CI**.
     - **Line-cap scope mismatch:** `run_ci.py:23,385-440` enforces the 2,000-line cap on `.goose`, `.c`, and `.h` (exempting `src/native/data/`), whereas `ci.yml:135-141` checks only `src/**/*.goose` (skipping hand-written `src/native/*.c` and `*.h`).
     - **Stale-version regex drift:** `ci.yml:197-200` checks `\b(?:26\.2|1\.26\.20|775|776|944|924)\b` in addition to the base pattern, whereas `run_ci.py:19-21` omits that entire alternation.
   - **Fix:** Add a `--only-static-checks` mode to `run_ci.py` (Single Source of Truth) and invoke it from `code-quality-architecture`, unifying the stale-version regex and `.c`/`.h` line-cap rules.

7. **Python & native C99 crypto test suites only run on `ubuntu-latest`**
   - **Evidence:** `.github/workflows/ci.yml:188-189` runs `--only-py-tests` solely inside `code-quality-architecture` (`ubuntu-latest`). `tools/cli/test_crypto_native.py:39-44,51-55,86` compiles C99 crypto KAT/blinding/fuzz harnesses with `gcc`/`clang` (linking `-lbcrypt` on Windows) and silently `SkipTest`s when neither compiler is on `PATH`.
   - **Impact:** Windows (`-lbcrypt`, `LoadLibraryA("bcrypt.dll")` in `src/native/lw_crypto_ct.h:139`) and macOS ARM64 (`clang`) C99 crypto harnesses and Windows path-separator Python unit tests are never exercised in GitHub Actions.
   - **Fix:** Run `--only-py-tests` in `build-and-test` (or a lightweight 3-OS test step) and fail instead of silently skipping in CI (`CI=true`) if no C99 compiler is found.

8. **Native build manifest & helper script platform assumptions**
   - **Evidence:**
     - `src/lw.build:17-18` declares `c_libs_windows = ["ws2_32"];` and `c_libs_linux = ["m", "pthread", "dl"];` with no `c_libs_macos` entry (works implicitly via macOS `libSystem`, but undocumented).
     - `tools/oracle/build_tick_agent.py:45-47` invokes bare `javac`/`jar` with no `timeout` or `JAVA_HOME` fallback.
     - `tools/wp/status.cmd:1-2` is Windows-only (`cmd.exe`) with no POSIX wrapper.
   - **Fix:** Document macOS `libSystem` reliance in `src/lw.build` (or add `c_libs_macos = []` if supported by Goose), add timeouts to `build_tick_agent.py` subprocess calls, and optionally add `tools/wp/status.sh` if CLI wrappers are intended cross-platform.

9. **Minor workflow hygiene & cache-key hardening**
   - **Evidence:**
     - `.github/workflows/ci.yml:59-60`: `workflow-security-check` checks `"timeout-minutes:" not in text` at the file level rather than per job, so a newly added job without `timeout-minutes` passes silently.
     - `.github/workflows/ci.yml:105,235,365` & `.github/workflows/release.yml:69`: Cache key `goose-${{ env.GOOSE_VERSION }}-${{ runner.os }}-${{ runner.arch }}` excludes the SHA-256 digest; if a checksum is updated for the same version tag, stale caches would be restored without re-verifying SHA-256.
   - **Fix:** Validate `timeout-minutes` per job in `workflow-security-check`, and append a short checksum prefix (or hash of the workflow env block) to the Goose cache key.

---

## Summary Matrix

| Priority | Area | File:Line | Affected OSes |
|---|---|---|---|
| **Critical** | Broken `packconvert`/`worldstat` paths | `.github/workflows/release.yml:135-136,150-151` | Linux, Windows, macOS |
| **High** | Unaliased `python`, no `setup-python`, missing `-X utf8` | `.github/workflows/ci.yml:426,442` | macOS, Linux, Windows |
| **High** | Uncached, non-retried Mojang `client.jar` download | `.github/workflows/ci.yml:425-426`, `tools/codegen/gen_bedrock_cooldown_pack.py:326-335` | Linux, Windows, macOS |
| **High** | Missing `.exe` suffix & implicit shell in smoke test | `.github/workflows/ci.yml:444-448` | Windows |
| **High** | 59 sequential suites vs. 30m cap; partial TinyCC crash fallback | `.github/workflows/ci.yml:346,428-439`, `tools/cli/run_ci.py:296-321` | Linux, Windows, macOS |
| **Medium** | 3 `run_ci.py` gates skipped in CI; line-cap & stale-version drift | `.github/workflows/ci.yml:135-141,197-200`, `tools/cli/run_ci.py:19-23,443-541,620-632` | All |
| **Medium** | Python + C99 crypto tests run on Ubuntu only; silent `SkipTest` | `.github/workflows/ci.yml:188-189`, `tools/cli/test_crypto_native.py:39-55` | Windows, macOS |
| **Medium** | Undocumented macOS libs; no `javac`/`jar` timeouts; `.cmd`-only wrapper | `src/lw.build:17-18`, `tools/oracle/build_tick_agent.py:45-47`, `tools/wp/status.cmd:1-2` | macOS, Linux |
| **Low** | File-level `timeout-minutes` check; cache key omits SHA-256 | `.github/workflows/ci.yml:59-60,105,235,365` | All |
