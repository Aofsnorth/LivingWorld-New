---
wp: W8-OWNERSHIP-01
wave: 8
branch: wp/w8-ownership-01
ports: 28900-28999
status: done
owned_paths:
  - docs/OWNERSHIP.md
  - tools/cli/wp_status.py
  - docs/work/W8-OWNERSHIP-01.md
---

# W8-OWNERSHIP-01 — Canonical Source Ownership Registry & WP Status CLI

- **Work Package**: `W8-OWNERSHIP-01` (ports `28900-28999`)
- **Branch / Worktree**: `wp/w8-ownership-01` (`D:\LivingWorld-New\.cache\wt_w8\W8-OWNERSHIP-01`)
- **Status**: `done`
- **Owned Paths**:
  - `docs/OWNERSHIP.md`
  - `tools/cli/wp_status.py`
  - `docs/work/W8-OWNERSHIP-01.md`

## 1. Deliverables

1. **`docs/OWNERSHIP.md`**: Canonical 1-to-1 ownership table mapping every tracked `.goose` and `.c` file under `src/` (`383` `.goose` + `7` `.c`) plus root `livingworld.goose` (`391` files total) to exactly one Area/Squad and WP owner derived from `docs/ORCHESTRATOR_SQUADS.md` and `docs/work/W7-CLEANUP-01.md`, with `0` orphans and `0` double ownership.
2. **`tools/cli/wp_status.py`**: Clean standard-library CLI under `tools/cli/` (per `AGENTS.md` §1) supporting:
   - `--check-ownership`: Validates `docs/OWNERSHIP.md` against `git ls-files src/` + `livingworld.goose` and exits non-zero on any orphan, duplicate, stale entry, or missing owner.
   - `--summary`: Summarizes `docs/work/*.md` counts by YAML front matter presence, normalized status, and wave/domain prefix.

## 2. Ownership Breakdown (`391` Source Files)

| Area / Squad | WP Owner | Source Files |
| :--- | :--- | ---: |
| Squad 1: Foundation & Core (Area 00) | `F1-F3 / Core, Native, Plugin` | 24 |
| Squad 2: Worldgen Parity (Area 03) | `WG*` | 23 |
| Squad 3: Block Physics & Redstone (Area 04-05) | `BP*` | 38 |
| Squad 4: Containers & Items (Area 06-07) | `CG* / IT*` | 36 |
| Squad 5: Mobs & AI (Area 08-09) | `MB*` | 38 |
| Squad 6: Player & Commands (Area 10-11) | `PL*` | 59 |
| Squad 7: World Systems & FX (Area 12-13) | `WS* / FX*` | 38 |
| Squad 8: Wire & Crossplay (Area 01-02, 14) | `Wire / XT*` | 126 |
| Squad 9: Fuzzing & Coverage Closure (Area 16) | `VER* (tools/docs only)` | 0 |
| Squad 10: Server, Spatial & Perf (Area 15) | `PERF* / REL*` | 9 |
| **Total** | — | **391** |

## 3. Verification Results

All four mandatory checks passed with exit code `0`:

```text
$ python -X utf8 -m py_compile tools/cli/wp_status.py
exit=0

$ python -X utf8 tools/cli/wp_status.py --check-ownership
LivingWorld Ownership Check
  Tracked source files (src/**/*.{goose,c} + livingworld.goose): 391
  Mapped entries in docs/OWNERSHIP.md:                             391
  Unique mapped files:                                             391
  Orphans:                                                         0
  Duplicates:                                                      0
  Stale (not tracked by git):                                      0
  Missing Area/WP owner:                                           0
PASS: 0 orphans, 0 duplicates, 0 stale entries.
exit=0

$ python -X utf8 tools/cli/wp_status.py --summary
LivingWorld Work Package Summary (docs/work/*.md)
  Total WP reports:       193
  With YAML front matter: 1
  Status counts:
    - done: 20
    - blocked: 1
    - unspecified: 172
  Wave / prefix counts:
    - BP: 10, CG: 10, FX: 3, IT: 8, MB: 10, OTHER: 60, PERF: 6, PL: 10, REL: 3, VER: 10, W5: 10, W6: 18, W7: 13, W8: 1, WG: 10, WS: 7, XT: 4
exit=0

$ python -X utf8 tools/cli/check_deps.py
LivingWorld DAG Check: scanned 383 .goose files (2181 internal import edges)
PASS: 0 layer/edition/lw.build violations, 0 import cycles.
exit=0
```
