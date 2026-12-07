# VP-PF10: Docs Sync, Ownership Matrix, `AGENTS.md` Rules & Release Readiness Audit

## Scope & Rules
- **Agent / WP:** PF10 (`VP-PF10`) — read-only audit of `README.md`, `docs/PROGRESS.md`, `docs/PARITY.md`, `docs/BLOCKERS.md`, `docs/RISK_REGISTER.md`, `docs/CODEBASE_HEALTH.md`, `docs/OWNERSHIP.md`, and `AGENTS.md`.
- **Owned path:** `docs/work/VP-PF10.md` only. No source files modified; `goose build`, `goose run`, and `server.jar` were **not** executed.
- **Audit baseline:** `main` @ `3fee7e9` (`Wave 104I` docs sync) + active dirty working tree (`86` modified tracked files, `3` untracked `src/world/worldgen/*.goose` files, `70+` untracked `docs/work/VP-*.md` reports).

---

## 1. Executive Verdict

**Release Readiness: NO-GO (Not Release-Ready).**

Static architecture and governance checks pass (`check_governance.py`, `check_deps.py`, `wp_status.py --check-ownership`, 2,000-line hard cap), but **five** immediate hygiene/doc-sync blockers and **five** open product/oracle release gates remain:
1. **`tools/codegen/gen_indexes.py --check` FAILS (`RC=1`)** due to drift in `tools/codegen/generated_module_index.json`.
2. **Severe cross-doc checkpoint & metric drift:** `README.md` is at **Wave 104I** (`3fee7e9`), `docs/PARITY.md` is at **Wave 29** (`7a2c2b0+`), `docs/CODEBASE_HEALTH.md` is at **2026-12-04** (`refactor/modular-architecture`), and `docs/PROGRESS.md`, `docs/BLOCKERS.md`, and `docs/RISK_REGISTER.md` are stuck at **Wave 18** (`be4614c`, `2026-12-03/04`).
3. **Broken links & anchors:** `docs/RISK_REGISTER.md:12` links to non-existent `../bench/RESULTS.md`; `README.md:17` has a broken ToC anchor (`#-recent-parity-waves-wave-74102` vs heading `Wave 74–103` at `README.md:57`).
4. **Ownership matrix formatting & upcoming orphans:** `docs/OWNERSHIP.md` has `11` malformed 4-column rows, stale header/summary totals (`391` / `407` vs `450`), and omits `3` untracked `src/world/worldgen/{biome,end,surface}.goose` files.
5. **Unassessed `>800` / `>1,000` LOC logic growth:** `7` `.goose` files now sit in `801–1,000` LOC and `2` non-data logic files exceed `1,000` LOC (`mobspawn.goose` `1,220`, `player_meta_score.goose` `1,216`), contradicting `docs/CODEBASE_HEALTH.md:20-21,37`.

---

## 2. Live Read-Only Gate Results

| Check | Result | Live Output Summary |
| :--- | :--- | :--- |
| `py -X utf8 -u tools/cli/check_governance.py` | **PASS (`0`)** | `24` files scanned, `250` relative links verified, `5` scoped `AGENTS.md` checked, `0` violations |
| `py -X utf8 -u tools/cli/check_deps.py --root .` | **PASS (`0`)** | `439` `.goose` files, `2,349` internal import edges, `0` layer/edition/`lw.build` violations, `0` cycles |
| `py -X utf8 -u tools/cli/wp_status.py --check-ownership` | **PASS (`0`)** | `450/450` tracked source files mapped, `0` orphans, `0` duplicates, `0` stale (does not scan untracked files) |
| `py -X utf8 -u tools/codegen/gen_indexes.py --check` | **FAIL (`1`)** | `generated index drift detected in tools/codegen/generated_module_index.json; run with --write` |
| `AGENTS.md:54` 2,000-line hard cap (`src/**/*.{goose,c}`) | **PASS** | `0` handwritten files `> 2,000` LOC (max `.goose`: `1,220`; max manual `.c`: `1,405`; `3` exempt LUTs in `src/native/data/`) |

---

## 3. Document-by-Document Sync & Accuracy Findings

### A. `README.md`
- **Broken ToC anchor & stale wave heading (`README.md:17`, `README.md:57`):** Line `17` links to `#-recent-parity-waves-wave-74102`, which does not match the heading at line `57` (`## 🌊 Recent Parity Waves (Wave 74–103)`). Meanwhile, line `39` already reports **Wave 104A–104I** (`37be18d`), leaving the "Recent Parity Waves" section behind by `9` sub-waves.
- **Slightly stale DAG counts (`README.md:39`):** Reports `436` `.goose` files and `2,336` edges vs live `439` `.goose` files and `2,349` edges (reflecting the `3` new untracked `src/world/worldgen/*.goose` files).
- **Contradictory `bots20` MSPT claim (`README.md:43`, `README.md:50`):** Reports Wave 19 `bots20` mean **`0.7276 ms`** and states the `0.50 ms` target remains open, directly contradicting `docs/PARITY.md:13` which claims `W17-T04 < 0.50 ms achieved` (`0.3805 ms` standard / `0.4177 ms` profiled on `678be9b`). Both cannot be true simultaneously as current status; one needs superseding with a fresh post-Wave-104I measurement.
- **Stale Cooldown HUD pack version (`README.md:44`):** Cites **`v2.3.0`**, whereas `docs/PROGRESS.md:9` and `docs/PARITY.md:18` cite **`v2.5.0`** and `docs/BLOCKERS.md:3` cites **`v2.4.9`**.
- **Stale "Open ICR" listed as open (`README.md:53`):** Lists `ICR-W12-BEDROCK-COOLDOWN-VER` as open, even though `docs/BLOCKERS.md:45` records it **RESOLVED** in Wave 13B (`W13B-01`).

### B. `docs/PROGRESS.md`
- **Severely stale top checkpoint (`docs/PROGRESS.md:3`, `docs/PROGRESS.md:6`, `docs/PROGRESS.md:17`):** Header still cites `2026-12-03` (`staging/w8-batch1 @ 33a97eb` at `:3`, `main @ be4614c` / Wave 18 at `:6`, `59/59` CI at `:17`). It has **zero entries for Waves 19–104I** (`README.md:39` is at Wave 104I with `78/78` `run_ci.py` checks).
- **Chronological inversion at bottom of file (`docs/PROGRESS.md:431-486`):** `2026-12-04` entries (Extension Waves 1–10) are appended *below* `2026-11-29` and `## Phase acceptance checklist` (`:420`), while the top of the file is reverse-chronological (`2026-12-03` down to `2026-11-29`).

### C. `docs/PARITY.md`
- **Stale checkpoint (`docs/PARITY.md:3`):** Top reconciliation checkpoint is `2026-12-05` (`main @ 7a2c2b0+`, Waves 8–29) — **75+ waves behind `main @ 3fee7e9` (Wave 104I)**.
- **Internal self-contradiction on `bots20` MSPT (`docs/PARITY.md:13` vs `docs/PARITY.md:18`):** Line `13` states `W17-T04 < 0.50 ms achieved: bots20 Mean MSPT 0.3805 ms`, while five lines later line `18` states `bots20 0.723–0.759 ms mean`.
- **Conflicting CI step count (`docs/PARITY.md:3`, `docs/PARITY.md:15`):** Reports `Local CI 18/18 PASS` (an `--skip-standalone-tests` count) without noting standalone tests were skipped, conflicting with `README.md:39` (`78/78` full `run_ci.py`), `docs/CODEBASE_HEALTH.md:9` (`61/61`), and `docs/PROGRESS.md:17` (`59/59`).
- **Accurate honesty anchor (`docs/PARITY.md:17`, `docs/PARITY.md:47418`):** Properly preserves `Strict parity certified entries remain 0 / 46,955`.

### D. `docs/BLOCKERS.md`
- **Stale reconciliation header (`docs/BLOCKERS.md:5`):** Reconciled `2026-12-03` against `main @ be4614c` (Wave 18), missing Waves 19–104I.
- **Unresolved HUD version note (`docs/BLOCKERS.md:3`):** Opening paragraph still tracks `v2.4.6`–`v2.4.9` arm-swap retail verification, out of sync with `v2.5.0` (`docs/PROGRESS.md:9`, `docs/PARITY.md:18`) and `v2.3.0` (`README.md:44`).
- **Stale CI & perf numbers (`docs/BLOCKERS.md:13`, `docs/BLOCKERS.md:17`):** Cites `59/59` CI at `ea4d48c`/`ebf8909` and Wave 19 `bots20` `0.7276 ms` (conflicting with `docs/PARITY.md:13` `0.3805 ms`).
- **Missing referenced file (`docs/BLOCKERS.md:5`, `docs/BLOCKERS.md:11`, `docs/BLOCKERS.md:27`):** Repeatedly cites `bench/RESULTS.md`, which **does not exist** in the repository.

### E. `docs/RISK_REGISTER.md`
- **Broken relative link (`docs/RISK_REGISTER.md:12`):** `[Soak results](../bench/RESULTS.md)` is **broken** (`bench/RESULTS.md` does not exist on disk).
- **Stale baseline & metrics (`docs/RISK_REGISTER.md:3-4`, `docs/RISK_REGISTER.md:11`):** Baseline is `be4614c` (`2026-12-04`); `RSK-04` (`:11`) cites `0.7276 ms` at `2d1e118` (conflicting with `docs/PARITY.md:13`).
- **Missing Wave 104+ risks:** Does not track `generated_module_index.json` drift, `>1,000` LOC logic-file growth, or dirty/unreconciled multi-worktree state (`.cache/wt_w13/W13-BS01`, `.cache/wt_w17/W17-T05`, `.cache/wt_w17/W17-T09`, `.cache/wt_w19/W19-S01-FOUNDATION`).

### F. `docs/CODEBASE_HEALTH.md`
- **Stale branch & date (`docs/CODEBASE_HEALTH.md:3-4`):** Dated `2026-12-04` on branch `refactor/modular-architecture` (not `main @ 3fee7e9`).
- **Internal self-contradiction within the same file:** Header (`:6-9, 13, 28`) reports `402` `.goose` files, `2,190` edges, `466` indexed, `415/415` mapped, `61/61` CI steps; Section 4 (`:60-62`) still reports older `395` files, `2,148` edges, `459` indexed, `405/405` mapped.
- **Materially outdated against live repository (`2026-12-06`):**

| Metric | `docs/CODEBASE_HEALTH.md` | Live Workspace (`3fee7e9` + tree) | Status |
| :--- | ---: | ---: | :--- |
| `src/**/*.goose` files / LOC (`:13,28`) | `402` / `118,248` | **`439` / `159,398`** | Stale (`+37` files, `+41,150` LOC) |
| `src/**/*.goose` in `801–1,000` LOC (`:20,37`) | **`0`** ("100% Resolved") | **`7`** | **Contradicted** (needs assessment) |
| `src/**/*.goose` `> 1,000` LOC (`:21,28`) | `2` (data tables only) | **`4`** (incl. **2 logic files**) | **Policy drift** (see below) |
| `src/native/*.c` manual files / LOC (`:30`) | `9` / `7,405` | **`10` / `7,895`** | Stale (`max` `lw_steel_bridge.c` `1,405`) |
| `tests/**/*.goose` files / LOC (`:31`) | `65` / `35,343` | **`81` / `48,442`** | Stale (`+16` suites) |
| `tools/**/*.py` files / LOC (`:33`) | `88` / `39,572` | **`101` / `44,659`** | Stale (`+13` scripts) |

- **Unassessed `> 1,000` LOC logic files & `801–1,000` LOC files (`AGENTS.md:54`):**
  - `> 1,000` LOC logic files (violating `docs/CODEBASE_HEALTH.md:21` "Pure data tables only"):
    - `src/entity/mobspawn.goose` (**`1,220` LOC**)
    - `src/command/handlers/player_meta_score.goose` (**`1,216` LOC**)
  - `> 1,000` LOC data tables (compliant): `src/command/data/recipe_book_a.goose` (`1,112`), `src/command/data/recipe_book_b.goose` (`1,106`).
  - `801–1,000` LOC files requiring decomposition assessment: `src/world/persistence/chunks.goose` (`963`), `src/protocol/bedrock/session.goose` (`932`), `src/protocol/bedrock_packets/handshake_cmd_specs.goose` (`930`), `src/command/handlers/parity_player.goose` (`907`), `src/protocol/bedrock/play_break.goose` (`893`), `src/protocol/crossplay/chat_pl9.goose` (`841`), `src/protocol/java_packets/commands_ext.goose` (`822`).

---

## 4. Ownership Matrix Audit (`docs/OWNERSHIP.md`)

- **Tracked-file check:** `wp_status.py --check-ownership` currently passes (`450/450`, `0` orphans/duplicates/stale).
- **Stale prose & summary table (`docs/OWNERSHIP.md:4`, `docs/OWNERSHIP.md:22`):** Line `4` claims `391` files (`383` `.goose`, `7` `.c`, `1` root); the Area/Squad summary table at line `22` totals **`407`**; actual mapped rows are **`450`**.
- **Malformed 4-column rows (`docs/OWNERSHIP.md:48-51`, `:94`, `:219-220`, `:227-229`, `:423`):** `11` entries have `4` pipe-delimited columns inside the `3`-column `Canonical File Ownership Map`, causing `wp_status.py` to report `4` fragmented synthetic groups (`Area 02: Bedrock Protocol: 5`, `Area 03: Worldgen: 1`, `Area 08: Mobs & Entities: 1`, `Area 11: Commands: 4`) instead of consolidating them into Squads 2, 5, 6, and 8.
- **Untracked files pending registration:** `src/world/worldgen/biome.goose`, `src/world/worldgen/end.goose`, and `src/world/worldgen/surface.goose` are present on disk as untracked files (`git status`) and absent from `docs/OWNERSHIP.md`. Adding them to git without updating `docs/OWNERSHIP.md` will fail `wp_status.py --check-ownership`.

---

## 5. `AGENTS.md` Rules Compliance Summary

| Rule (`AGENTS.md`) | Status | Evidence |
| :--- | :--- | :--- |
| Exclusive targets (`26.3`/`777`, `26.66`/`2225`) (`:32-40`) | **PASS** | Consistent across `README.md:7,35`, `AGENTS.md:36-37`, `docs/PROGRESS.md:3`, `docs/BLOCKERS.md:5` |
| 9-Layer Hard Acyclic DAG + `src/lw.build` (`:45-53`) | **PASS** | `check_deps.py`: `439` `.goose` files, `2,349` edges, `0` violations, `0` cycles |
| 2,000-line hard cap (`:54`) | **PASS (with review debt)** | `0` handwritten `src/` files `> 2,000` LOC; `9` logic files in `801–1,220` LOC need documented decomposition assessment |
| Scoped `AGENTS.md` & governance links (`:95-103`) | **PASS** | `check_governance.py`: `24` files, `250` links, `5/5` scoped `AGENTS.md` (`src/{command,native,plugin,protocol,server}/AGENTS.md`), `0` violations |
| Mandatory Verification Gates (`:61-76`) | **FAIL (in current tree)** | `gen_indexes.py --check` fails (`RC=1`); full `run_ci.py` + `goose format/check/build/test` pending on current dirty tree |
| No stale worktrees / untracked hygiene (`:56`) | **WARN** | `4` old worktrees remain registered (`.cache/wt_w13/W13-BS01`, `.cache/wt_w17/W17-T05`, `.cache/wt_w17/W17-T09`, `.cache/wt_w19/W19-S01-FOUNDATION`) |

---

## 6. Release Readiness Checklist (Go / No-Go)

### Immediate Pre-Commit / Hygiene Blockers (Fixable Locally)
- [ ] Regenerate `tools/codegen/generated_module_index.json` (`python tools/codegen/gen_indexes.py --write`) so `--check` returns `0`.
- [ ] Register `src/world/worldgen/{biome,end,surface}.goose` in `docs/OWNERSHIP.md`, repair the `11` 4-column rows, and update header/summary counts (`391`/`407` -> `453`).
- [ ] Fix broken link `docs/RISK_REGISTER.md:12` (`../bench/RESULTS.md` -> `PERF_LOG.md` or restore `bench/RESULTS.md`) and broken anchor `README.md:17`.
- [ ] Reconcile `README.md`, `docs/PROGRESS.md`, `docs/PARITY.md`, `docs/BLOCKERS.md`, `docs/RISK_REGISTER.md`, and `docs/CODEBASE_HEALTH.md` to a single post-Wave-104I commit SHA, resolving the `bots20` (`0.3805 ms` vs `0.7276 ms`), HUD version (`v2.3.0` vs `v2.4.9` vs `v2.5.0`), and CI check-count (`18/18` vs `59/59` vs `61/61` vs `78/78`) contradictions.
- [ ] Document decomposition assessments (or split) for `mobspawn.goose` (`1,220`), `player_meta_score.goose` (`1,216`), and the `7` `801–1,000` LOC `.goose` files in `docs/CODEBASE_HEALTH.md`.
- [ ] Run the full unskipped pre-commit gate (`goose format --check`, `goose check`, `goose run tests/run_tests.goose`, `goose build`, `python -X utf8 tools/cli/run_ci.py`) after all VP fixes land.

### Open External / Product Release Blockers (Honest Status)
- [ ] **Official BDS `1.26.66.1` authenticated oracle (`RSK-01`):** Blocked on Xbox Live / PlayFab `GameServerToken`.
- [ ] **Overworld 1:1 worldgen parity (`RSK-02`):** `99.6833%` block-state / `15/125` exact chunk match (SteelMC); Pure-Goose fallback still partial.
- [ ] **Strict parity certification (`docs/PARITY.md:47418`):** `0 / 46,955` strict-certified; Wave 15 gameplay suite had `259` diffs (`45/60` 0-diff).
- [ ] **Manual retail Java `26.3` + Bedrock `26.66` GUI walkthrough (`docs/MANUAL_SMOKE_TEST.md`):** Pending user sign-off.
- [ ] **Independent cryptographic review (`README.md:52`, `docs/BLOCKERS.md:19`):** Undocumented for native C Java/DTLS crypto.
