# VER-MIN — Divergence Minimizer & Deterministic Regression Generator

- **Squad / Port Range:** Squad 9 (`28400-28499`, Java `28400`, Bedrock `28401`, Oracle `28402`)
- **Date (UTC):** `2026-11-30T23:48:30Z`
- **Candidate Binary:** `livingworld.exe` (`4,896,768` B, SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`)
- **Oracle Binary:** `.cache/mc-26.3/server.jar` (Java 26.3 / Protocol 777, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)

## 1. Delta-Debugging Shrinker Verification (`--dry-run --shrink`)

- Command: `python tools/difftest/fuzzer.py --dry-run --scenarios 50 --ticks 5000 --seed 50001 --shrink --max-shrink-steps 64`
- Result: **PASS (`exit_code=0`, `0.057s`)** — determinism self-check passed; synthetic 2-action bug minimized from **`200 -> 2` steps** in **`41` evaluations** (`verified: true`).

## 2. Live Minimized Regressions Saved (`tools/difftest/scenarios/`)

| Regression Scenario File | Origin | Original -> Minimized Steps | Shrink Evals | Root Divergence / Filing |
| --- | --- | ---: | ---: | --- |
| `tools/difftest/scenarios/regression_fuzz_sc0000_seed832703729_min.json` | Live `--use-oracle` fuzz (`seed=50001`, ports `28400/28402`) | `16 -> 1` | `8` | LivingWorld timed out during rapid reconnect login (`logged_in: reference=true, candidate=false`, `chunks_received_gt0: true vs false`) while Java 26.3 oracle accepted the session. **Filed WP/ICR: Squad 8 (`src/protocol/java/handshake.goose` / `poll.goose`)** |
| `tools/difftest/scenarios/regression_fuzz_burst_socket_close.json` | Sustained 200-action/scenario fuzz burst (`VER-FUZZ-1` `seed=1025837456`, port `28000`) | `200 -> 1` | `8` | `Server closed socket unexpectedly` (`socket_closed_unexpectedly: true`) under high-rate packet burst without `--step-delay` pacing. **Filed WP/ICR: Squad 6/8 (Java play packet buffer / keep-alive handling)** |

## 3. Interface Change Requests (ICRs)

- **ICR-VER-MIN-01 (`tools/difftest/fuzzer.py`):** Support `--lw-config` or auto-generate an isolated `config.yml` when `--lw-port != 25565`, and reuse/gracefully close oracle sessions during shrinking so `--use-oracle --shrink` does not crash the Java 26.3 oracle JVM on rapid teardown.
- **ICR-VER-MIN-02 (Squad 8 — Java Connection Lifecycle):** Investigate rapid-reconnect login timeout (`regression_fuzz_sc0000_seed832703729_min.json`) and sustained-burst TCP socket close (`regression_fuzz_burst_socket_close.json`).
