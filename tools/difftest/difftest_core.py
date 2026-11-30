#!/usr/bin/env python3
"""Difftest Core: Whitelist-Only Normalizer, Structured Differ, and Delta-Debugging Minimizer (WP F7).

Enforces docs/SUBAGENT_RULES.md §2.4:
  - Whitelist ONLY session-specific fields: UUIDs, timestamps, keep-alive IDs,
    player names, and server brand.
  - NEVER normalize away gameplay state, RNG outputs, packet order, or tick timing.
  - Provides deterministic `ddmin` (Zeller 1999/2002) scenario minimization.
"""
from __future__ import annotations

import copy
from dataclasses import dataclass
from typing import Any, Callable

NORMALIZER_WHITELIST_KEYS: frozenset[str] = frozenset({
    "uuid",
    "player_uuid",
    "entity_uuid",
    "timestamp",
    "timestamp_ms",
    "wall_time_ms",
    "keep_alive_id",
    "keepalive_id",
    "player_name",
    "username",
    "server_brand",
    "brand",
})


def normalize_trace_whitelist_only(obj: Any) -> Any:
    """Recursively replace ONLY strictly whitelisted session-specific fields."""
    if isinstance(obj, dict):
        out: dict[str, Any] = {}
        for k, v in obj.items():
            if str(k) in NORMALIZER_WHITELIST_KEYS:
                out[k] = f"<NORM:{k}>"
            else:
                out[k] = normalize_trace_whitelist_only(v)
        return out
    if isinstance(obj, list):
        return [normalize_trace_whitelist_only(item) for item in obj]
    return copy.deepcopy(obj)


@dataclass(frozen=True)
class TraceDiff:
    path: str
    kind: str  # "value_mismatch" | "missing_key" | "extra_key" | "length_mismatch" | "type_mismatch"
    expected: Any
    actual: Any


def diff_traces(oracle_trace: Any, candidate_trace: Any, *, normalize: bool = True) -> list[TraceDiff]:
    """Compare oracle vs candidate traces strictly after optional whitelist-only normalization."""
    ref = normalize_trace_whitelist_only(oracle_trace) if normalize else oracle_trace
    cand = normalize_trace_whitelist_only(candidate_trace) if normalize else candidate_trace
    diffs: list[TraceDiff] = []

    def _walk(a: Any, b: Any, path: str) -> None:
        if type(a) is not type(b):
            diffs.append(TraceDiff(path=path, kind="type_mismatch", expected=a, actual=b))
            return
        if isinstance(a, dict):
            a_keys = set(a.keys())
            b_keys = set(b.keys())
            for k in sorted(a_keys - b_keys):
                diffs.append(TraceDiff(path=f"{path}.{k}", kind="missing_key", expected=a[k], actual=None))
            for k in sorted(b_keys - a_keys):
                diffs.append(TraceDiff(path=f"{path}.{k}", kind="extra_key", expected=None, actual=b[k]))
            for k in sorted(a_keys & b_keys):
                _walk(a[k], b[k], f"{path}.{k}")
            return
        if isinstance(a, list):
            if len(a) != len(b):
                diffs.append(TraceDiff(path=f"{path}.len", kind="length_mismatch", expected=len(a), actual=len(b)))
            for idx in range(min(len(a), len(b))):
                _walk(a[idx], b[idx], f"{path}[{idx}]")
            return
        if a != b:
            diffs.append(TraceDiff(path=path, kind="value_mismatch", expected=a, actual=b))

    _walk(ref, cand, "$")
    return diffs


def minimize_steps_ddmin(
    steps: list[Any],
    fails_predicate: Callable[[list[Any]], bool],
) -> list[Any]:
    """Zeller's ddmin algorithm to shrink a failing scenario step list to a 1-minimal subset."""
    if not steps or not fails_predicate(steps):
        return list(steps)

    current = list(steps)
    n = 2
    while len(current) >= 2:
        chunk_size = max(1, len(current) // n)
        chunks = [current[i : i + chunk_size] for i in range(0, len(current), chunk_size)]
        reduced = False

        # 1. Try each chunk alone
        for chunk in chunks:
            if chunk and fails_predicate(chunk):
                current = chunk
                n = 2
                reduced = True
                break
        if reduced:
            continue

        # 2. Try complements (removing one chunk)
        if len(chunks) > 1:
            for idx in range(len(chunks)):
                complement = [item for j, c in enumerate(chunks) if j != idx for item in c]
                if complement and fails_predicate(complement):
                    current = complement
                    n = max(n - 1, 2)
                    reduced = True
                    break
        if reduced:
            continue

        if n >= len(current):
            break
        n = min(len(current), n * 2)

    return current
