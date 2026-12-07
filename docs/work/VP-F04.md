# VP-F04 — Difftest Core Audit & Fixes (`tools/difftest/difftest_core.py`)

**Agent:** F04 (`VP-F04`)  
**Owned paths:** `tools/difftest/difftest_core.py`, `docs/work/VP-F04.md`

---

## 1. Audit Findings

### 1.1 Whitelist-Only Normalizer (`normalize_trace_whitelist_only`)
- **Whitelist compliance verified** (`tools/difftest/difftest_core.py:16-30`): `NORMALIZER_WHITELIST_KEYS` remains strictly limited to session-specific keys (`uuid`, `player_uuid`, `entity_uuid`, `timestamp`, `timestamp_ms`, `wall_time_ms`, `keep_alive_id`, `keepalive_id`, `player_name`, `username`, `server_brand`, `brand`) — zero gameplay, tick, RNG, or packet-order keys are normalized away (`test_tick_lockstep.py:198-200` compliant).
- **Bug — `tuple` containers bypassed normalization** (`tools/difftest/difftest_core.py:33-47`): `normalize_trace_whitelist_only` recursed into `dict` and `list`, but fell through to `copy.deepcopy(obj)` on `tuple`, leaving whitelisted session fields inside tuples unnormalized.

### 1.2 Structured Differ (`diff_traces`)
1. **Bug — `NaN == NaN` false divergence** (`tools/difftest/difftest_core.py:93-96`): Comparing `a != b` reported a spurious `value_mismatch` when both oracle and candidate held `float('nan')`.
2. **Bug — Mixed-type dict keys crashed `sorted(...)`** (`tools/difftest/difftest_core.py:58-65, 80-85`): `sorted(a_keys - b_keys)` raised `TypeError` when a dictionary contained mixed key types (e.g., `int` and `str`).
3. **Bug — `tuple` sequences lost element-level diff paths** (`tools/difftest/difftest_core.py:87-92`): Only `list` was walked element-by-element; `tuple` fell through to opaque `a != b` comparison instead of emitting `$[idx]` paths (while still preserving strict `list` vs `tuple` `type_mismatch` via `type(a) is not type(b)`).

### 1.3 Delta-Debugging Minimizer (`minimize_steps_ddmin`)
1. **Bug — Unbalanced chunk partitioning created `(n+1)` chunks** (`tools/difftest/difftest_core.py:102-112, 137`): Prior `chunk_size = max(1, len(current) // n)` produced `3` chunks for `len=7, n=2` (`[3, 3, 1]`) and `5` chunks for `len=5, n=3` (`[1, 1, 1, 1, 1]`), violating Zeller's `ddmin` granularity schedule.
2. **Bug — Duplicate evaluations (2-chunk complements & unmemoized predicate)** (`tools/difftest/difftest_core.py:123-159`): When `len(chunks) == 2`, the complement loop re-evaluated the exact same two individual chunks already tested, and repeated granularities re-tested previously evaluated subsets.

---

## 2. Fixes Applied (`tools/difftest/difftest_core.py`)

- Handled `tuple` recursion in `normalize_trace_whitelist_only` (`:45-46`).
- Added `_dict_sort_key` (`:58-64`) and applied it to all three key-set sorts in `diff_traces` (`:80, 82, 84`).
- Extended sequence diffing in `diff_traces` to `(list, tuple)` (`:87`) while keeping strict `type(a) is not type(b)` enforcement (`:74`).
- Added `isinstance(a, float) and math.isnan(a) and math.isnan(b)` equality handling (`:93-94`).
- Added `_partition_indices` (`:102-112`) using `divmod(len(indices), n)` for exact `n`-way balanced partitioning.
- Rewrote `minimize_steps_ddmin` (`:115-165`) to memoize `fails_predicate` by index tuple (`cache: dict[tuple[int, ...], bool]`, supporting unhashable `dict` steps) and skip the complement loop when `len(chunks) <= 2` (`:152`).

---

## 3. Verification

### Completed Offline Verification
- `python -m py_compile tools/difftest/difftest_core.py` — **PASS**
- `python -m unittest tools/difftest/test_difftest_core.py tools/difftest/test_tick_lockstep.py -v` — **PASS** (`11/11` tests OK)
- Direct unit assertions (`ALL_CORE_CHECKS_PASSED`):
  - Tuple normalization and `$[0].hp` element-level diffing
  - `NaN` vs `NaN` equality and `NaN` vs `1.0` mismatch
  - Mixed `int`/`str` dict keys without `TypeError`
  - `_partition_indices(range(7), 2) -> [4, 3]` and `_partition_indices(range(5), 3) -> [2, 2, 1]`
  - `minimize_steps_ddmin` on 7-step 2-trigger case: shrunk `7 -> 2` in `14` evaluations with **zero duplicate predicate calls**

### Pending Downstream Integration Verification
- No live server/oracle run is required directly by `difftest_core.py`; downstream harnesses (`difftest.py`, `tick_lockstep.py`) will exercise it automatically during the integration verification wave.
