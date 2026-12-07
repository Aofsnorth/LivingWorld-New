#!/usr/bin/env python3
"""M9 Extension Overhead & ABI v1 IPC Benchmark Suite (Python stdlib only).

Benchmarks:
  1. ABI v1 frame encode/decode throughput (50,000 frames default; 10,000 with --quick)
  2. Sidecar --self-test cold-start & round-trip latency across all 4 ecosystem hosts
  3. Goose standalone extension test run timings (test_server_modes & test_extension_core)
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import math
import os
import platform
import statistics
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
BRIDGE_DIR = REPO_ROOT / "tools" / "hosts" / "bukkit_bridge"
if str(BRIDGE_DIR) not in sys.path:
    sys.path.insert(0, str(BRIDGE_DIR))

from bridge_protocol import LW_EXT_ABI_VERSION, decode_frame, encode_frame  # noqa: E402

SIDECAR_HOSTS: tuple[tuple[str, str], ...] = (
    ("bukkit_bridge", "tools/hosts/bukkit_bridge/bridge_protocol.py"),
    ("endstone_bridge", "tools/hosts/endstone_bridge/endstone_host.py"),
    ("mod_loader_bridge", "tools/hosts/mod_loader_bridge/mod_host.py"),
    ("bedrock_plugin_bridge", "tools/hosts/bedrock_plugin_bridge/bedrock_host.py"),
)

GOOSE_TESTS: tuple[tuple[str, str], ...] = (
    ("test_server_modes", "tests/test_server_modes.goose"),
    ("test_extension_core", "tests/test_extension_core.goose"),
)

EXECUTION_SLOTS = ("exclusive", "shared_load_proxy")


def _percentile(sorted_vals: list[float], pct: float) -> float:
    if not sorted_vals:
        return 0.0
    if len(sorted_vals) == 1:
        return sorted_vals[0]
    rank = (max(0.0, min(100.0, pct)) / 100.0) * (len(sorted_vals) - 1)
    lo = int(math.floor(rank))
    hi = int(math.ceil(rank))
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (rank - lo)


def _summarize_samples(samples: list[float], digits: int = 3) -> dict[str, float]:
    if not samples:
        return {
            "min": 0.0,
            "mean": 0.0,
            "stdev": 0.0,
            "p25": 0.0,
            "p50": 0.0,
            "p75": 0.0,
            "iqr": 0.0,
            "cv": 0.0,
            "p95": 0.0,
            "p99": 0.0,
            "max": 0.0,
        }
    ordered = sorted(float(v) for v in samples)
    mean_v = statistics.fmean(ordered)
    stdev_v = statistics.stdev(ordered) if len(ordered) >= 2 else 0.0
    p25_v = _percentile(ordered, 25.0)
    p75_v = _percentile(ordered, 75.0)
    return {
        "min": round(ordered[0], digits),
        "mean": round(mean_v, digits),
        "stdev": round(stdev_v, digits),
        "p25": round(p25_v, digits),
        "p50": round(_percentile(ordered, 50.0), digits),
        "p75": round(p75_v, digits),
        "iqr": round(p75_v - p25_v, digits),
        "cv": round((stdev_v / mean_v) if mean_v > 0 else 0.0, digits),
        "p95": round(_percentile(ordered, 95.0), digits),
        "p99": round(_percentile(ordered, 99.0), digits),
        "max": round(ordered[-1], digits),
    }


def _collect_provenance(execution_slot: str = "exclusive") -> dict[str, Any]:
    commit = None
    dirty = None
    try:
        commit = subprocess.check_output(
            ["git", "rev-parse", "--short=12", "HEAD"],
            cwd=str(REPO_ROOT),
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=5,
        ).strip() or None
        dirty = bool(
            subprocess.check_output(
                ["git", "status", "--porcelain"],
                cwd=str(REPO_ROOT),
                stderr=subprocess.DEVNULL,
                text=True,
                timeout=5,
            ).strip()
        )
    except (OSError, subprocess.SubprocessError):
        pass
    return {
        "engine": "livingworld",
        "git_commit": commit,
        "git_dirty": dirty,
        "host_os": platform.platform(),
        "host_arch": platform.machine(),
        "cpu_count": os.cpu_count(),
        "python_version": platform.python_version(),
        "timestamp_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "execution_slot": execution_slot,
        "exclusive_slot_eligible": execution_slot == "exclusive",
    }


def bench_abi_codec(frame_count: int, warmup_frames: int = 1000) -> dict[str, Any]:
    """Measure ABI v1 frame encode + decode round-trip throughput with explicit warmup and dispersion."""
    sample_env = {
        "abi": LW_EXT_ABI_VERSION,
        "type": "event_dispatch",
        "seq": 1,
        "ext": "bench.probe",
        "payload": {"event": "player_move", "x": 128, "y": 64, "z": -32},
    }
    raw_payload = json.dumps(sample_env, separators=(",", ":")).encode("utf-8")

    # Warmup loop (excluded from timed measurement)
    ok = True
    for _ in range(max(1, warmup_frames)):
        encoded = encode_frame(raw_payload)
        decoded, next_off = decode_frame(encoded, 0)
        if decoded != raw_payload or next_off != len(encoded):
            ok = False

    batches = min(50, max(1, frame_count))
    batch_size = max(1, frame_count // batches)
    rem = frame_count - batch_size * batches
    per_frame_us: list[float] = []
    payload = b""
    t0 = time.perf_counter()
    for b in range(batches):
        n = batch_size + (1 if b < rem else 0)
        tb0 = time.perf_counter()
        for _ in range(n):
            frame = encode_frame(raw_payload)
            payload, _ = decode_frame(frame, 0)
        tb_us = ((time.perf_counter() - tb0) * 1_000_000.0) / n
        per_frame_us.append(tb_us)
    elapsed_s = max(time.perf_counter() - t0, 1e-9)

    ok = ok and (payload == raw_payload)
    fps = frame_count / elapsed_s
    us_per_frame = (elapsed_s * 1_000_000.0) / frame_count
    dist = _summarize_samples(per_frame_us, digits=3)
    return {
        "name": "abi_v1_codec",
        "frames": frame_count,
        "warmup_frames": max(1, warmup_frames),
        "batches": batches,
        "payload_bytes": len(raw_payload),
        "elapsed_ms": round(elapsed_s * 1000.0, 2),
        "frames_per_sec": round(fps, 1),
        "us_per_frame": round(us_per_frame, 3),
        "min_us": dist["min"],
        "p50_us": dist["p50"],
        "p95_us": dist["p95"],
        "p99_us": dist["p99"],
        "max_us": dist["max"],
        "stdev_us": dist["stdev"],
        "iqr_us": dist["iqr"],
        "cv": dist["cv"],
        "passed": ok,
    }


def bench_sidecars(runs: int, warmup_runs: int = 1) -> list[dict[str, Any]]:
    """Measure cold-start and post-warmup round-trip latency of sidecar --self-test runs."""
    results: list[dict[str, Any]] = []
    eff_warmup = max(0, warmup_runs)
    for name, rel_path in SIDECAR_HOSTS:
        script = REPO_ROOT / rel_path
        if not script.is_file():
            results.append({
                "name": name,
                "runs": 0,
                "warmup_runs": eff_warmup,
                "cold_ms": 0.0,
                "avg_ms": 0.0,
                "min_ms": 0.0,
                "p50_ms": 0.0,
                "p95_ms": 0.0,
                "p99_ms": 0.0,
                "max_ms": 0.0,
                "stdev_ms": 0.0,
                "iqr_ms": 0.0,
                "cv": 0.0,
                "passed": False,
                "error": f"missing {rel_path}",
            })
            continue

        cold_ms = 0.0
        timings_ms: list[float] = []
        passed = True
        err_msg = ""
        total_iters = eff_warmup + max(1, runs)
        for idx in range(total_iters):
            t0 = time.perf_counter()
            proc = subprocess.run(
                [sys.executable, str(script), "--self-test"],
                cwd=str(REPO_ROOT),
                capture_output=True,
                text=True,
                timeout=20,
            )
            dt_ms = (time.perf_counter() - t0) * 1000.0
            if idx == 0:
                cold_ms = dt_ms
            if idx >= eff_warmup:
                timings_ms.append(dt_ms)
            if proc.returncode != 0:
                passed = False
                err_msg = (proc.stderr or proc.stdout).strip()[:160]
                break

        dist = _summarize_samples(timings_ms, digits=2)
        results.append({
            "name": name,
            "runs": len(timings_ms),
            "warmup_runs": eff_warmup,
            "cold_ms": round(cold_ms, 2),
            "avg_ms": dist["mean"],
            "min_ms": dist["min"],
            "p50_ms": dist["p50"],
            "p95_ms": dist["p95"],
            "p99_ms": dist["p99"],
            "max_ms": dist["max"],
            "stdev_ms": dist["stdev"],
            "iqr_ms": dist["iqr"],
            "cv": dist["cv"],
            "passed": passed,
            "error": err_msg,
        })
    return results


def bench_goose_tests() -> list[dict[str, Any]]:
    """Measure Goose standalone runtime timings for core mode & extension tests."""
    results: list[dict[str, Any]] = []
    for name, rel_path in GOOSE_TESTS:
        t0 = time.perf_counter()
        proc = subprocess.run(
            ["goose", "run", rel_path],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            timeout=30,
        )
        dt_ms = (time.perf_counter() - t0) * 1000.0
        results.append({
            "name": name,
            "path": rel_path,
            "elapsed_ms": round(dt_ms, 2),
            "passed": proc.returncode == 0,
            "error": "" if proc.returncode == 0 else (proc.stderr or proc.stdout).strip()[:160],
        })
    return results


def print_summary(report: dict[str, Any]) -> None:
    """Print a clean aligned summary table."""
    c = report["codec"]
    print("=== LivingWorld M9 Extension Overhead & IPC Benchmark ===")
    print(f"{'Category':<24} {'Metric':<34} {'Value':>14} {'Status':>8}")
    print("-" * 84)
    c_status = "PASS" if c["passed"] else "FAIL"
    c_metric = f"{c['frames']} frames encode+decode"
    print(f"{'ABI v1 Codec':<24} {c_metric:<34} {c['elapsed_ms']:>11.2f} ms {c_status:>8}")
    print(f"{'ABI v1 Throughput':<24} {'frames/sec (us/frame)':<34} {c['frames_per_sec']:>10.1f}/s {c['us_per_frame']:>6.2f}us")
    for s in report["sidecars"]:
        st = "PASS" if s["passed"] else "FAIL"
        metric = f"p50={s['p50_ms']:.1f}ms p95={s['p95_ms']:.1f}ms sd={s['stdev_ms']:.1f}"
        print(f"{s['name']:<24} {metric:<34} {s['avg_ms']:>11.2f} ms {st:>8}")
    for g in report["goose_tests"]:
        st = "PASS" if g["passed"] else "FAIL"
        print(f"{g['name']:<24} {g['path']:<34} {g['elapsed_ms']:>11.2f} ms {st:>8}")
    print("-" * 84)
    print(f"OVERALL: {'PASS' if report['passed'] else 'FAIL'}")


def format_markdown_summary(report: dict[str, Any]) -> str:
    c = report["codec"]
    lines = [
        f"### Extension Overhead & ABI v1 Benchmark ({'PASS' if report['passed'] else 'FAIL'})",
        "",
        "| Target | Unit | Mean | Stdev | IQR | p50 | p95 | p99 | Min / Max | Status |",
        "|---|---|---:|---:|---:|---:|---:|---:|---|---|",
        f"| ABI v1 Codec ({c['frames']}f, warmup {c['warmup_frames']}) | us/frame | {c['us_per_frame']} | {c['stdev_us']} | {c['iqr_us']} | {c['p50_us']} | {c['p95_us']} | {c['p99_us']} | {c['min_us']} / {c['max_us']} | {'PASS' if c['passed'] else 'FAIL'} |",
    ]
    for s in report["sidecars"]:
        lines.append(
            f"| {s['name']} (n={s['runs']}, warmup={s['warmup_runs']}) | ms | {s['avg_ms']} | {s['stdev_ms']} | {s['iqr_ms']} | {s['p50_ms']} | {s['p95_ms']} | {s['p99_ms']} | {s['min_ms']} / {s['max_ms']} | {'PASS' if s['passed'] else 'FAIL'} |"
        )
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="LivingWorld M9 extension overhead & IPC benchmark")
    parser.add_argument("--quick", action="store_true", help="Fast mode: 10,000 frames and 1 sidecar run each")
    parser.add_argument("--warmup-frames", type=int, default=None, help="ABI codec warmup frames excluded from timing")
    parser.add_argument("--warmup-runs", type=int, default=None, help="Sidecar warmup runs excluded from steady-state stats")
    parser.add_argument("--execution-slot", choices=EXECUTION_SLOTS, default="exclusive", help="Provenance execution slot tag")
    parser.add_argument("--json", dest="as_json", action="store_true", help="Emit JSON report")
    parser.add_argument("--markdown", action="store_true", help="Emit Markdown table summary")
    args = parser.parse_args(argv)

    frame_count = 10_000 if args.quick else 50_000
    warmup_frames = args.warmup_frames if args.warmup_frames is not None else (200 if args.quick else 1_000)
    sidecar_runs = 1 if args.quick else 3
    warmup_runs = args.warmup_runs if args.warmup_runs is not None else (0 if args.quick else 1)

    codec_res = bench_abi_codec(frame_count, warmup_frames=warmup_frames)
    sidecar_res = bench_sidecars(sidecar_runs, warmup_runs=warmup_runs)
    goose_res = bench_goose_tests()

    overall_pass = (
        codec_res["passed"]
        and all(item["passed"] for item in sidecar_res)
        and all(item["passed"] for item in goose_res)
    )
    report: dict[str, Any] = {
        "mode": "quick" if args.quick else "default",
        "passed": overall_pass,
        "provenance": _collect_provenance(execution_slot=args.execution_slot),
        "codec": codec_res,
        "sidecars": sidecar_res,
        "goose_tests": goose_res,
    }

    if args.as_json:
        print(json.dumps(report, indent=2))
    elif args.markdown:
        print(format_markdown_summary(report))
    else:
        print_summary(report)
    return 0 if overall_pass else 1


if __name__ == "__main__":
    raise SystemExit(main())
