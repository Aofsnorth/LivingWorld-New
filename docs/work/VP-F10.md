---
wp: VP-F10
title: "VP-F10: CLI Governance Tools Audit & Hardening"
status: done
owner: Agent F10
---

# VP-F10: CLI Governance Tools Audit & Hardening

- **Work Package:** `VP-F10` (Agent F10)
- **Owned Paths:** `tools/cli/check_deps.py`, `tools/cli/check_governance.py`, `tools/cli/wp_status.py`, `docs/work/VP-F10.md`
- **Status:** `done`

---

## 1. Findings (Exact `file:line`)

### `tools/cli/check_deps.py`
1. **Single-Quoted Char Literals Corrupted Comment Stripping (`tools/cli/check_deps.py:79-119`, pre-fix)**
   - `strip_comments_preserve_lines()` tracked only double-quoted strings (`in_string`) and ignored single-quoted character literals (`'...'`).
   - 18 active `src/**/*.goose` files (e.g., `src/command/parser/parser.goose`, `src/protocol/nbt/snbt_parse.goose`, `src/core/config/parser.goose`) contain `'"'`, which flipped `in_string = True` and prevented subsequent `//` and `/* ... */` comments from being stripped until the next `"`, allowing commented-out `import` lines in block comments to be parsed as active imports.
2. **`src/lw.build` Path Validation & `./` Normalization Gaps (`tools/cli/check_deps.py:199-231`, pre-fix)**
   - `check_lw_build()` checked for `..` escapes but did not reject absolute paths (`/abs/path.c` or `C:/abs/path.c`).
   - Leading `./` prefixes (e.g., `./native/foo.c`) were not stripped before matching against `disk_c.relative_to(src_dir).as_posix()`, causing false-positive `lw_build_unregistered_c` violations.
3. **Unregistered `src/<unknown>/` Directories Silently Bypassed DAG Checks (`tools/cli/check_deps.py:309-310`, pre-fix)**
   - `if src_layer not in ALLOWED_CROSS_LAYER_DEPS: continue` silently skipped `.goose` files placed in unregistered top-level `src/` subdirectories, bypassing both layer DAG and edition-isolation rules.

### `tools/cli/check_governance.py`
4. **Nested / Extended Code Fences Prematurely Closed (`tools/cli/check_governance.py:50, 145-169`, pre-fix)**
   - `FENCE_RE = re.compile(r"^\s*(```|~~~)")` matched only 3 characters, so a 3-backtick fence inside a 4-backtick outer fence prematurely exited `in_fence` mode and caused example links inside fenced blocks to be flagged as broken.
5. **Relative Links with Query Strings Failed Existence Check (`tools/cli/check_governance.py:137-142`, pre-fix)**
   - `_parse_link_target()` stripped `#anchor` fragments but left `?query` suffixes intact before calling `.exists()`.
6. **Docstring Consistency Check Covered Only `plugin` and `command` (`tools/cli/check_governance.py:333-400`, pre-fix)**
   - `_check_deps_docstring()` verified `ALLOWED_CROSS_LAYER_DEPS` against `check_deps.py`'s docstring only for `src/plugin/*` and `src/command/*`, leaving drift in `core`, `gameplay`, `world`, `entity`, `protocol`, or `server` undetected.
7. **Non-Blocking Observation (Preserved for Existing Test Compatibility)**
   - `docs/standards/08-docs-review-dod-and-references.md:262, 362` notes root `AGENTS.md` routing of scoped `AGENTS.md` files (`131` lines currently in root `AGENTS.md`, all 5 `src/**/AGENTS.md` routed). Enforcing root-to-scoped routing in `check_governance.py` was not added because unowned `tools/cli/test_check_governance.py:42-73` (`_make_valid_fixture`) does not link `src/core/AGENTS.md` from its fixture `AGENTS.md`.

### `tools/cli/wp_status.py`
8. **Substring Matching in `classify_status()` Caused False-Positive `blocked` (`tools/cli/wp_status.py:171-184`, pre-fix)**
   - Raw substring checks (`"blocked"`, `"fail"`, `"icr"` in `low`) misclassified negated/passing strings such as `"PASS (0 failures)"` or `"micro-benchmark pass"` as `blocked`.
9. **`wave_bucket()` Dropped `W13B-*` and `VP-*` Reports into `OTHER` (`tools/cli/wp_status.py:31, 187-199`, pre-fix)**
   - `WAVE_NUM_RE = re.compile(r"^W(\d+)[-_]")` missed all 15 `W13B-*` reports, and `VP-*` (21 Vanilla Parity reports) / `RF_*` (2 refactor reports) lacked prefixes in `wave_bucket()`, inflating `OTHER` to 81.
10. **Blockquote Status Lines Missed & `PROGRESS.md` Omitted `other` Count (`tools/cli/wp_status.py:27-30, 320-322`, pre-fix)**
    - `MD_STATUS_RE` only matched `-`/`*` bullets, missing blockquote status lines such as `> **Status:** **10 / 10 COMPLETED**` in `docs/work/RF_TAB2_NET_TESTS.md`.
    - `render_progress_md()` omitted `**Other:** {status_counts['other']}` from the top-level summary line, so counts could fail to sum to `Total WP Reports`.
11. **Non-Blocking Observation (`docs/OWNERSHIP.md` Scope)**
    - `git_tracked_source_files()` (`tools/cli/wp_status.py:59-77`) checks tracked `src/**/*.{goose,c}` + `livingworld.goose` (450 files, 0 orphans/duplicates/stale). Three tracked C headers (`src/native/lw_crypto_backend.h`, `lw_crypto_ct.h`, `lw_ext_bridge.h`) are not listed in unowned `docs/OWNERSHIP.md`, so `.h` exclusion was preserved.

---

## 2. Fixes Applied

- **`tools/cli/check_deps.py`**
  - Added `in_char` single-quoted character literal tracking (with `\` escape handling) to `strip_comments_preserve_lines()`.
  - Updated `check_lw_build()` to reject POSIX/Windows absolute paths as `lw_build_escape` and normalize leading `./` before `c_sources` bijection checks.
  - Updated `check_repository()` to emit an `unknown_layer` violation for any `.goose` file placed in an unregistered top-level `src/<dir>/` directory.
- **`tools/cli/check_governance.py`**
  - Updated `FENCE_RE` and `_iter_markdown_links()` to follow CommonMark fence-length/character matching and trailing-whitespace closing rules.
  - Updated `_parse_link_target()` to strip `?query` strings alongside `#anchor` fragments.
  - Extended `_check_deps_docstring()` to validate docstring-vs-`ALLOWED_CROSS_LAYER_DEPS` consistency across all layers present in both the dict and docstring (remaining compatible with minimal 3-layer test fixtures).
- **`tools/cli/wp_status.py`**
  - Hardened `classify_status()` with underscore normalization (`_ -> " "`), word-boundary token regexes, and negated failure/blocker stripping (`0 failures`, `no blockers`, `unblocked`), plus `pass`/`passed` completion recognition.
  - Updated `WAVE_NUM_RE` to `^W(\d+)[A-Z]?[-_]` (bucketing `W13B-*` into `W13`) and added `"VP"` and `"RF"` prefixes to `wave_bucket()`.
  - Extended `MD_STATUS_RE` to accept `>` blockquote status lines and added `**Other:**` to `render_progress_md()`'s top-level summary bullet.

---

## 3. Verification

- `python -X utf8 tools/cli/check_deps.py`:
  - `LivingWorld DAG Check: scanned 439 .goose files (2345 internal import edges)` -> `PASS: 0 layer/edition/lw.build violations, 0 import cycles.` (exit 0)
- `python -X utf8 tools/cli/check_governance.py`:
  - `GOVERNANCE CHECK PASSED: 24 files scanned, 250 relative links verified, 5 scoped AGENTS.md checked, 0 violations.` (exit 0)
- `python -X utf8 tools/cli/wp_status.py --check-ownership --summary`:
  - `PASS: 0 orphans, 0 duplicates, 0 stale entries.` (450/450 tracked files mapped); `OTHER` reduced from 81 to 49 (`W13`: 61, `VP`: 21, `RF`: 2); `done`: 139, `blocked`: 1, `audit`: 1, `unspecified`: 253 (exit 0)
- `python -X utf8 -m unittest discover -s tools/cli -p "test_*.py" -v`:
  - `Ran 49 tests ... OK` (all 49 existing CLI unit tests pass).
- Targeted edge-case assertions verified: `'"'` char literal + block-comment import stripping, `./native/ok.c` normalization, `/abs/bad.c` escape rejection, `src/misc/rogue.goose` `unknown_layer` violation, 4-backtick nested fence handling, `?raw=1#top` link parsing, and `classify_status()` / `wave_bucket()` cases.
- **Follow-up Verification Needs (Unowned Test Files):** Add permanent regression tests for the new edge cases in `tools/cli/test_check_deps.py`, `tools/cli/test_check_governance.py`, and `tools/cli/test_wp_status.py` when those test files are in scope.
- *(Per mission rules, no `goose build`, `goose run`, or `server.jar` executed.)*
