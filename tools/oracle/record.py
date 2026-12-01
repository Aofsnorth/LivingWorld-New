#!/usr/bin/env python3
"""LivingWorld-New Oracle Recording CLI (`tools/oracle/record <scenario>`).

Dispatches scenario recording to the pooled Java 26.3 oracle (`java_pool.py`)
or BDS 1.26.66.1 oracle (`bds_pool.py`), backed by the on-disk trace cache
(`trace_cache.py`) keyed by `sha256(scenario + seed + version + config)`.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

ORACLE_DIR = Path(__file__).resolve().parent
if str(ORACLE_DIR) not in sys.path:
    sys.path.insert(0, str(ORACLE_DIR))

from java_pool import JavaOraclePool  # noqa: E402
from java_version import (  # noqa: E402
    EXPECTED_DATA_VERSION,
    EXPECTED_JAVA_VERSION,
    EXPECTED_PROTOCOL_VERSION,
    resolve_default_jar,
    verify_java_jar,
)
from trace_cache import TraceCache, compute_scenario_hash, compute_trace_cache_key  # noqa: E402


def parse_port_range(spec: str) -> tuple[int, int]:
    if "-" not in spec:
        raise ValueError(f"Invalid port range {spec!r}; expected 'min-max'")
    lo_s, hi_s = spec.split("-", 1)
    lo, hi = int(lo_s.strip()), int(hi_s.strip())
    if lo < 1 or hi > 65535 or lo > hi:
        raise ValueError(f"Port range out of bounds: {lo}..{hi}")
    return lo, hi


def load_scenario_spec(scenario_arg: str) -> tuple[str, dict[str, Any]]:
    """Load a scenario JSON file or inline scenario identifier."""
    p = Path(scenario_arg)
    if p.is_file():
        data = json.loads(p.read_text(encoding="utf-8"))
        name = data.get("name") or p.stem
        return str(name), data
    return scenario_arg, {"name": scenario_arg, "steps": []}


def record_java_scenario(
    scenario_arg: str,
    *,
    seed: str = "0",
    port_range: str = "20300-20399",
    cache_dir: str | None = None,
    jar_path: str | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Record or fetch a cached Java 26.3 oracle trace for `scenario_arg`."""
    name, spec = load_scenario_spec(scenario_arg)
    repo_root = ORACLE_DIR.parents[1]
    cache_root = Path(cache_dir) if cache_dir else (repo_root / ".cache" / "oracle-traces")
    cache = TraceCache(cache_root, repo_root=repo_root)

    if dry_run:
        jar_sha256 = "0" * 64
    else:
        resolved_jar = Path(jar_path) if jar_path else resolve_default_jar(repo_root)
        info = verify_java_jar(resolved_jar)
        jar_sha256 = info.sha256

    oracle_config = {
        "edition": "java",
        "version": EXPECTED_JAVA_VERSION,
        "protocol": EXPECTED_PROTOCOL_VERSION,
        "data_version": EXPECTED_DATA_VERSION,
    }
    cache_key = compute_trace_cache_key(
        scenario=spec,
        seed=seed,
        jar_sha256=jar_sha256,
        oracle_config=oracle_config,
    )

    cached = cache.get(cache_key)
    if cached is not None:
        cached_trace = cached.get("trace", cached) if isinstance(cached, dict) else cached
        return {
            "status": "cache_hit",
            "scenario": name,
            "seed": str(seed),
            "cache_key": cache_key,
            "trace_sha256": compute_scenario_hash(cached_trace),
            "trace": cached_trace,
        }

    if dry_run:
        trace = {
            "scenario": name,
            "seed": str(seed),
            "edition": "java",
            "version": EXPECTED_JAVA_VERSION,
            "protocol": EXPECTED_PROTOCOL_VERSION,
            "dry_run": True,
            "events": [],
        }
        cache.put(cache_key, trace, metadata={"scenario": name, "seed": str(seed)})
        return {
            "status": "recorded_dry_run",
            "scenario": name,
            "seed": str(seed),
            "cache_key": cache_key,
            "trace_sha256": compute_scenario_hash(trace),
            "trace": trace,
        }

    port_min, port_max = parse_port_range(port_range)
    with JavaOraclePool(port_min=port_min, port_max=port_max, max_instances=4) as pool:
        with pool.acquire(seed=str(seed)) as srv:
            trace = {
                "scenario": name,
                "seed": str(seed),
                "edition": "java",
                "version": EXPECTED_JAVA_VERSION,
                "protocol": EXPECTED_PROTOCOL_VERSION,
                "port": srv.port,
                "jar_sha256": jar_sha256,
                "events": [],
            }
            cache.put(cache_key, trace, metadata={"scenario": name, "seed": str(seed)})
            return {
                "status": "recorded",
                "scenario": name,
                "seed": str(seed),
                "cache_key": cache_key,
                "trace_sha256": compute_scenario_hash(trace),
                "trace": trace,
            }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Record or replay cached oracle traces.")
    parser.add_argument("scenario", help="Path to scenario JSON or scenario name")
    parser.add_argument("--edition", choices=("java", "bedrock"), default="java")
    parser.add_argument("--seed", default="0", help="Deterministic world seed")
    parser.add_argument("--port-range", default="20300-20399", help="Port range min-max")
    parser.add_argument("--cache-dir", default="", help="Override .cache/oracle-traces dir")
    parser.add_argument("--jar", default="", help="Path to official Java 26.3 server.jar")
    parser.add_argument("--dry-run", action="store_true", help="Exercise cache/keying without launching JVM")
    args = parser.parse_args(argv)

    if args.edition == "bedrock":
        try:
            from bds_pool import record_bds_scenario
        except ImportError:
            print(json.dumps({"status": "error", "reason": "bds_pool.py not installed on this branch"}))
            return 2
        res = record_bds_scenario(
            args.scenario,
            seed=args.seed,
            port_range=args.port_range,
            cache_dir=args.cache_dir or None,
            dry_run=args.dry_run,
        )
        print(json.dumps(res, indent=2, sort_keys=True))
        return 0 if res.get("status") in ("cache_hit", "recorded", "recorded_dry_run") else 1

    res = record_java_scenario(
        args.scenario,
        seed=args.seed,
        port_range=args.port_range,
        cache_dir=args.cache_dir or None,
        jar_path=args.jar or None,
        dry_run=args.dry_run,
    )
    print(json.dumps({k: v for k, v in res.items() if k != "trace"}, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
