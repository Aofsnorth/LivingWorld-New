# DOCS-10 Automated Audit Report

- **Branch**: `wp/docs-10`
- **Baseline Commit**: `49d7972` (`main`, GitHub Actions 7/7 GREEN)
- **Worktree**: `D:\LivingWorld-New\.cache\worktrees\docs_10`
- **Audit Scope**: Markdown internal links, old-version string hygiene, `AGENTS.md` byte budget, `tools/cli/run_ci.py`, and `goose format --check`.

---

## Executive Summary

| Check | Status | Key Metric / Result |
| :--- | :--- | :--- |
| Internal Markdown File Links | **PASS** | `0` broken file links across `191` Markdown files (`8` internal file links verified) |
| Internal Markdown Heading Anchors | **PASS** | `0` broken anchors (`12` intra-file GFM anchors verified) |
| `old_version_grep` (`tools/cli/run_ci.py`) | **PASS** | `0` hits across `src/**/*.goose` and `livingworld.goose` (`0.18s`) |
| Direct Docs Old-Version Sweep | **PASS** | `0` unintended leaks (`21` files / `87` lines matched; all classified as historical changelogs, rejection/audit records, or non-version numeric false positives) |
| `AGENTS.md` Size Budget (`< 13,500` bytes) | **PASS** | `9,491` bytes (`9.49 KB`, LF line endings, `94` lines; `4,009` bytes under limit) |
| `tools/cli/run_ci.py` Full Gate | **PASS** | `12/12` steps PASS (`0` failures, `93/93` Python unit tests OK, `224.30s` total) |
| `goose format --check` | **PASS** | Exit `0` across `src tests tools livingworld.goose` (`1.83s` standalone / `2.18s` in CI) |

---

## 1. Internal Markdown Link Audit

### Scope & Methodology
- **Files scanned**: `191` Markdown files total:
  - Root/bench files (`3`): `README.md`, `AGENTS.md`, `bench/RESULTS.md`
  - Documentation tree (`188`): `docs/**/*.md` (excluding `.cache/`)
- **Parser rules**:
  - Skipped fenced code blocks (` ``` ` / `~~~`) and inline code spans.
  - Parsed standard links `[text](target)`, image links `![alt](target)`, nested badge links `[![alt](img)](target)`, reference-style link definitions, and HTML `href="..."` attributes.
  - Resolved relative file targets against the containing file's directory (and `/` targets against repo root).
  - Validated GFM heading slugs (including blockquote headings such as `> ### 🤖 AI Development Disclosure`).

### Link Breakdown

| Category | Count | Broken |
| :--- | ---: | ---: |
| Markdown files scanned | `191` | — |
| Total links extracted | `151` | — |
| External links (`http://`, `https://`, `mailto:`) | `131` | *(out of scope)* |
| Internal file links (`[text](path)` / `[text](path#anchor)`) | `8` | **`0`** |
| Intra-file heading anchor links (`[text](#anchor)`) | `12` | **`0`** |
| HTML / reference-style internal links | `0` | **`0`** |

### Verified Internal File Links (`8/8` Valid)

| Source File:Line | Target | Exists |
| :--- | :--- | :--- |
| `README.md:15` | `./LICENSE` | Yes |
| `README.md:33` | `docs/PROGRESS.md` | Yes |
| `README.md:33` | `docs/BLOCKERS.md` | Yes |
| `README.md:33` | `bench/RESULTS.md` | Yes |
| `README.md:287` | `./config/config.yml` | Yes |
| `README.md:333` | `./.github/workflows/ci.yml` | Yes |
| `README.md:347` | `./AGENTS.md` | Yes |
| `README.md:358` | `./LICENSE` | Yes |

All `12` intra-file anchor links in `README.md` (lines `10`, `11`, `13`, `14`, and `17`) resolve to valid GFM heading anchors in `README.md`, including `> ### 🤖 AI Development Disclosure` (`README.md:23`).

---

## 2. Old-Version String Audit

### 2.1 `tools/cli/run_ci.py` Scope Inspection
Inspected `check_old_versions(cwd)` in `tools/cli/run_ci.py` (lines 17–19, 173–196):
- **Scanned paths**: `src/**/*.goose` and `livingworld.goose` only (`docs/` and `docs/work/` are **not** scanned by `old_version_grep`).
- **Pattern**: `OLD_VERSION_PATTERN` (`tools/cli/run_ci.py:17-19`), checking legacy Bedrock protocol IDs, legacy `1.26.4x`/`1.26.5x` version strings, legacy LUT prefixes, and legacy build labels.
- **CI Result**: **PASS (`0` hits)** in `0.18s`.

### 2.2 Direct Grep Across Documentation (`191` Markdown Files)
Ran `OLD_VERSION_PATTERN` directly across `README.md`, `AGENTS.md`, `bench/RESULTS.md`, and `docs/**/*.md`:
- `README.md`: `0` hits
- `AGENTS.md`: `0` hits
- `bench/RESULTS.md`: `0` hits
- `docs/**/*.md`: `21` files / `87` lines matched — **`0` unintended leaks**.

#### Classification of Matched Documentation Files

| Classification | Files (`21` total) | Matched Lines | Assessment |
| :--- | :--- | ---: | :--- |
| **Allowed historical changelogs & migration/decision docs** | `docs/changes/` (historical pre-26.60 Bedrock baseline changelog, `bedrock-26.60.md`, `bedrock-26.61-26.66.md`), `docs/VERSION_MIGRATION.md`, `docs/DECISIONS.md` | `24` | **Expected / Allowed** — documents prior protocol baselines and migration history |
| **Explicit rejection specs, smoke-test negative checks & historical audit/work logs** | `docs/BEDROCK_LOGIN_EVIDENCE.md`, `docs/BLOCKERS.md`, `docs/MANUAL_SMOKE_TEST.md`, `docs/PARITY.md` (4 policy/checklist lines), `docs/PROGRESS.md`, `docs/work/F13.md`, `docs/work/F2.md`, `docs/work/F2_bedrock_handshake_cereal.md`, `docs/work/F2_bedrock_play.md`, `docs/work/REL-GATE.md`, `docs/work/REL-REPORT.md`, `docs/work/W5-VER-CLEAN-01.md`, `docs/work/W5-VER-CLEAN-02.md`, `docs/work/W5-VER-DOCS.md` | `33` | **Expected / Allowed** — explicitly documents rejected legacy protocols, resolved historical blockers, or grep commands |
| **Numeric false positives (non-version data)** | `docs/COVERAGE_REPORT.md` (`14` lines: block-state numeric indices), `docs/PARITY.md` (`14` lines: same block-state numeric indices), `docs/work/PERF-PROF.md` (`2` lines: tick-phase CPU share percentage) | `30` | **Benign false positive** — Minecraft block-state IDs and profiling percentages, not version strings |

---

## 3. `AGENTS.md` Size Verification

| Metric | Value |
| :--- | :--- |
| File path | `AGENTS.md` |
| Exact size on disk | **`9,491` bytes** (`9.49 KB`) |
| LF-normalized size | `9,491` bytes (LF only, no CRLF) |
| Line count | `94` lines |
| Policy limit | `< 13,500` bytes (`13.5 KB`) |
| Headroom remaining | `4,009` bytes (`29.7%` below cap) |
| Result | **PASS** |

---

## 4. `tools/cli/run_ci.py` & `goose format --check` Verification

### 4.1 Standalone `goose format --check`
- **Command**: `goose format --check src tests tools livingworld.goose`
- **Exit code**: `0` (`1.825s`, zero diffs/stderr)

### 4.2 Unified CI Gate (`tools/cli/run_ci.py`)
- **Command**: `python -X utf8 tools/cli/run_ci.py --cwd D:\LivingWorld-New\.cache\worktrees\docs_10 --json`
- **Non-destructive build**: `--out-bin` omitted so `goose build` wrote to a temporary scratch directory (`temp_out_bin: true`), leaving the worktree clean.
- **Overall Result**: **PASS (`12/12` steps passed, `0` failed, exit code `0`, wall time `224.30s`)**

| # | Step Name | Status | Exit | Duration (s) | Key Output |
| ---: | :--- | :--- | ---: | ---: | :--- |
| 1 | `goose_format` | PASS | `0` | `2.175` | Clean (`0` formatting diffs) |
| 2 | `goose_check_main` | PASS | `0` | `12.551` | Clean typecheck (`livingworld.goose`) |
| 3 | `goose_check_tests` | PASS | `0` | `15.363` | Clean typecheck (`tests/run_tests.goose`) |
| 4 | `dag_check` | PASS | `0` | `1.144` | `257` `.goose` files, `1,394` import edges; `0` violations, `0` cycles |
| 5 | `goose_test_suite` | PASS | `0` | `49.327` | `=== ALL TESTS PASSED ===` |
| 6 | `goose_build` | PASS | `0` | `82.647` | Built native binary in temp scratch dir |
| 7 | `gen_indexes_check` | PASS | `0` | `0.167` | Index up-to-date (`308` `.goose` files, `sha256=95989e27ca15`) |
| 8 | `py_tests:tools/cli` | PASS | `0` | `8.559` | `Ran 21 tests in 8.329s — OK` |
| 9 | `py_tests:tools/codegen` | PASS | `0` | `4.104` | `Ran 7 tests in 3.935s — OK` |
| 10 | `py_tests:tools/difftest` | PASS | `0` | `0.356` | `Ran 42 tests in 0.132s — OK` |
| 11 | `py_tests:tools/oracle` | PASS | `0` | `14.850` | `Ran 23 tests in 14.644s — OK` |
| 12 | `old_version_grep` | PASS | `0` | `0.180` | `0` hits across `src/` and `livingworld.goose` |

---

## 5. Findings & Follow-Up

- **Actionable issues requiring follow-up**: **None (`0`)**.
- All internal Markdown links (`8` file links, `12` intra-file anchors), `AGENTS.md` size limits (`9,491 / 13,500` bytes), formatting checks, DAG checks, Goose test/build gates, `93/93` Python unit tests, and old-version hygiene checks pass cleanly on `49d7972`.
- This report (`docs/work/DOCS_LINK_AUDIT.md`) is verified to introduce `0` matches against `OLD_VERSION_PATTERN`.
