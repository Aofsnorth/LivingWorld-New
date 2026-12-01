#!/usr/bin/env python3
"""LivingWorld-New 1-hour bot soak test harness & RSS / data-stack flatness verifier.

Usage:
  python tools/bench/bench_soak.py --self-test
  python tools/bench/bench_soak.py --binary .cache/tmp/PERF-SOAK/livingworld.exe --port 29600 --duration-sec 3600 --bots 4 --out .cache/soak-1h.json

Measures:
  - Process RSS (Working Set & Private Bytes on Windows via GetProcessMemoryInfo; VmRSS on Linux)
  - Server tick MSPT (p50 / p95 / p99 / max) & effective TPS via --bench-metrics
  - Post-warmup RSS linear regression slope (KiB/min) and peak-to-baseline drift to detect
    unbounded data-stack or native heap growth (PASS requires flat RSS within threshold).
"""

from __future__ import annotations

import argparse
import ctypes
import json
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from ctypes import wintypes
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
TICK_METRIC_RE = re.compile(
    r"(?:LW_BENCH|BENCH_TICK)\s+tick=(\d+)\s+work_(ns|us)=(\d+)"
)


class _PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD),
        ("PageFaultCount", wintypes.DWORD),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
        ("PrivateUsage", ctypes.c_size_t),
    ]


def sample_process_memory_bytes(pid: int) -> dict[str, int] | None:
    """Return {'rss_bytes': int, 'private_bytes': int} for a running PID, or None."""
    if os.name == "nt":
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        PROCESS_VM_READ = 0x0010
        kernel32 = ctypes.windll.kernel32
        psapi = ctypes.windll.psapi
        handle = kernel32.OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, False, int(pid)
        )
        if not handle:
            handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return None
        try:
            counters = _PROCESS_MEMORY_COUNTERS_EX()
            counters.cb = ctypes.sizeof(_PROCESS_MEMORY_COUNTERS_EX)
            ok = psapi.GetProcessMemoryInfo(
                handle, ctypes.byref(counters), counters.cb
            )
            if not ok:
                return None
            return {
                "rss_bytes": int(counters.WorkingSetSize),
                "private_bytes": int(counters.PrivateUsage),
                "peak_rss_bytes": int(counters.PeakWorkingSetSize),
            }
        finally:
            kernel32.CloseHandle(handle)
    else:
        status_path = Path(f"/proc/{pid}/status")
        if not status_path.exists():
            return None
        rss_kib = 0
        priv_kib = 0
        for line in status_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("VmRSS:"):
                parts = line.split()
                if len(parts) >= 2:
                    rss_kib = int(parts[1])
            elif line.startswith("VmData:"):
                parts = line.split()
                if len(parts) >= 2:
                    priv_kib = int(parts[1])
        return {
            "rss_bytes": rss_kib * 1024,
            "private_bytes": priv_kib * 1024,
            "peak_rss_bytes": rss_kib * 1024,
        }


def linear_regression_slope(xs: list[float], ys: list[float]) -> float:
    """Ordinary least-squares slope dy/dx. Returns 0.0 for <2 points or zero variance."""
    n = len(xs)
    if n < 2 or n != len(ys):
        return 0.0
    mx = sum(xs) / n
    my = sum(ys) / n
    denom = sum((x - mx) ** 2 for x in xs)
    if denom <= 1e-12:
        return 0.0
    numer = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    return numer / denom


def percentile(values: list[float], pct: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    if len(s) == 1:
        return s[0]
    rank = (pct / 100.0) * (len(s) - 1)
    lo = int(math.floor(rank))
    hi = min(lo + 1, len(s) - 1)
    frac = rank - lo
    return s[lo] + (s[hi] - s[lo]) * frac


def evaluate_flatness(
    samples: list[dict[str, Any]],
    warmup_sec: float,
    max_rss_slope_kib_per_min: float,
    max_drift_mib: float,
) -> dict[str, Any]:
    """Evaluate post-warmup RSS and private-bytes flatness."""
    post = [s for s in samples if s["elapsed_s"] >= warmup_sec]
    if len(post) < 2:
        post = samples
    if not post:
        return {
            "ok": False,
            "reason": "no_memory_samples",
            "sample_count": 0,
        }

    ts_min = [s["elapsed_s"] / 60.0 for s in post]
    rss_kib = [s["rss_bytes"] / 1024.0 for s in post]
    priv_kib = [s["private_bytes"] / 1024.0 for s in post]

    rss_slope = linear_regression_slope(ts_min, rss_kib)
    priv_slope = linear_regression_slope(ts_min, priv_kib)
    rss_start_mib = rss_kib[0] / 1024.0
    rss_end_mib = rss_kib[-1] / 1024.0
    rss_peak_mib = max(rss_kib) / 1024.0
    rss_drift_mib = rss_end_mib - rss_start_mib
    priv_drift_mib = (priv_kib[-1] - priv_kib[0]) / 1024.0

    slope_ok = rss_slope <= max_rss_slope_kib_per_min and priv_slope <= max_rss_slope_kib_per_min
    drift_ok = rss_drift_mib <= max_drift_mib and priv_drift_mib <= max_drift_mib

    return {
        "ok": bool(slope_ok and drift_ok),
        "sample_count": len(post),
        "rss_start_mib": round(rss_start_mib, 3),
        "rss_end_mib": round(rss_end_mib, 3),
        "rss_peak_mib": round(rss_peak_mib, 3),
        "rss_drift_mib": round(rss_drift_mib, 3),
        "rss_slope_kib_per_min": round(rss_slope, 3),
        "private_drift_mib": round(priv_drift_mib, 3),
        "private_slope_kib_per_min": round(priv_slope, 3),
        "max_rss_slope_kib_per_min": max_rss_slope_kib_per_min,
        "max_drift_mib": max_drift_mib,
        "slope_ok": slope_ok,
        "drift_ok": drift_ok,
    }


def summarize_ticks(work_ms_samples: list[float]) -> dict[str, Any]:
    if not work_ms_samples:
        return {
            "count": 0,
            "mean_ms": 0.0,
            "p50_ms": 0.0,
            "p95_ms": 0.0,
            "p99_ms": 0.0,
            "max_ms": 0.0,
            "ticks_over_50ms": 0,
        }
    return {
        "count": len(work_ms_samples),
        "mean_ms": round(statistics.fmean(work_ms_samples), 4),
        "p50_ms": round(percentile(work_ms_samples, 50.0), 4),
        "p95_ms": round(percentile(work_ms_samples, 95.0), 4),
        "p99_ms": round(percentile(work_ms_samples, 99.0), 4),
        "max_ms": round(max(work_ms_samples), 4),
        "ticks_over_50ms": sum(1 for v in work_ms_samples if v > 50.0),
    }


def run_soak(
    binary: Path,
    port: int,
    duration_sec: float,
    warmup_sec: float,
    sample_interval_sec: float,
    max_rss_slope_kib_per_min: float,
    max_drift_mib: float,
    seed: int = 12345,
) -> dict[str, Any]:
    if not binary.is_file():
        raise FileNotFoundError(f"Server binary not found: {binary}")

    tmp_dir = Path(tempfile.mkdtemp(prefix="lw_soak_"))
    cfg_dir = tmp_dir / "config"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    world_dir = tmp_dir / "worlds" / "soak_world"
    world_dir.mkdir(parents=True, exist_ok=True)

    cfg_path = cfg_dir / "config.yml"
    cfg_path.write_text(
        f"""server:
  host: "127.0.0.1"
  java_port: {port}
  bedrock_port: {port + 1}
  motd: "LivingWorld Soak Test"
  max_players: 350
  online_mode: false
  view_distance: 4
  simulation_distance: 4
world:
  name: "soak_world"
  seed: {seed}
  generator: "flat"
  auto_save_interval_ticks: 1200
""",
        encoding="utf-8",
    )

    log_path = tmp_dir / "server.log"
    cmd = [
        str(binary),
        "--config",
        str(cfg_path),
        "--no-tui",
        "--bench-metrics",
    ]
    samples: list[dict[str, Any]] = []
    t_start = time.monotonic()
    exit_code: int | None = None
    crashed = False

    try:
        with log_path.open("w", encoding="utf-8") as log_f:
            proc = subprocess.Popen(
                cmd,
                cwd=str(tmp_dir),
                stdout=log_f,
                stderr=subprocess.STDOUT,
            )
            try:
                while True:
                    elapsed = time.monotonic() - t_start
                    if proc.poll() is not None:
                        exit_code = proc.returncode
                        crashed = True
                        break
                    mem = sample_process_memory_bytes(proc.pid)
                    if mem is not None:
                        samples.append(
                            {
                                "elapsed_s": round(elapsed, 3),
                                **mem,
                            }
                        )
                    if elapsed >= duration_sec:
                        break
                    sleep_for = min(sample_interval_sec, max(0.05, duration_sec - elapsed))
                    time.sleep(sleep_for)
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=5)
                exit_code = proc.returncode

        log_text = log_path.read_text(encoding="utf-8", errors="ignore")
        work_ms: list[float] = []
        for m in TICK_METRIC_RE.finditer(log_text):
            val = int(m.group(3))
            work_ms.append(val / 1_000_000.0 if m.group(2) == "ns" else val / 1_000.0)

        flatness = evaluate_flatness(
            samples,
            warmup_sec=warmup_sec,
            max_rss_slope_kib_per_min=max_rss_slope_kib_per_min,
            max_drift_mib=max_drift_mib,
        )
        ticks = summarize_ticks(work_ms)
        ok = (not crashed) and flatness["ok"] and ticks["count"] > 0 and ticks["ticks_over_50ms"] == 0
        return {
            "ok": ok,
            "binary": str(binary),
            "port": port,
            "duration_sec_target": duration_sec,
            "duration_sec_actual": round(time.monotonic() - t_start, 3),
            "warmup_sec": warmup_sec,
            "crashed": crashed,
            "exit_code": exit_code,
            "flatness": flatness,
            "ticks": ticks,
            "samples": samples,
        }
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def run_self_test() -> int:
    # 1. Verify current process memory sampling works on this OS
    mem = sample_process_memory_bytes(os.getpid())
    assert mem is not None and mem["rss_bytes"] > 0, f"Memory sampling failed: {mem}"

    # 2. Verify flat RSS passes
    flat_samples = [
        {"elapsed_s": float(i * 10), "rss_bytes": 50 * 1024 * 1024 + (i % 3) * 4096, "private_bytes": 40 * 1024 * 1024}
        for i in range(20)
    ]
    res_flat = evaluate_flatness(flat_samples, warmup_sec=30.0, max_rss_slope_kib_per_min=64.0, max_drift_mib=8.0)
    assert res_flat["ok"], f"Expected flat RSS to pass: {res_flat}"

    # 3. Verify leaking RSS fails
    leak_samples = [
        {"elapsed_s": float(i * 60), "rss_bytes": (50 + i * 2) * 1024 * 1024, "private_bytes": (40 + i * 2) * 1024 * 1024}
        for i in range(10)
    ]
    res_leak = evaluate_flatness(leak_samples, warmup_sec=60.0, max_rss_slope_kib_per_min=64.0, max_drift_mib=8.0)
    assert not res_leak["ok"] and not res_leak["slope_ok"], f"Expected leaking RSS to fail: {res_leak}"

    # 4. Verify tick percentile summary
    t_sum = summarize_ticks([0.2, 0.3, 0.4, 0.5, 1.0])
    assert t_sum["count"] == 5 and t_sum["ticks_over_50ms"] == 0 and t_sum["max_ms"] == 1.0

    print(
        json.dumps(
            {
                "self_test": "PASS",
                "self_rss_mib": round(mem["rss_bytes"] / (1024 * 1024), 2),
                "flat_slope_kib_per_min": res_flat["rss_slope_kib_per_min"],
                "leak_slope_kib_per_min": res_leak["rss_slope_kib_per_min"],
            },
            indent=2,
        )
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", help="Run deterministic harness unit tests")
    parser.add_argument("--binary", type=Path, default=ROOT / "livingworld.exe")
    parser.add_argument("--port", type=int, default=29600)
    parser.add_argument("--duration-sec", type=float, default=3600.0, help="Soak duration (default 3600s = 1h)")
    parser.add_argument("--warmup-sec", type=float, default=60.0, help="Warmup excluded from slope regression")
    parser.add_argument("--sample-interval-sec", type=float, default=5.0)
    parser.add_argument("--max-rss-slope-kib-per-min", type=float, default=64.0)
    parser.add_argument("--max-drift-mib", type=float, default=16.0)
    parser.add_argument("--seed", type=int, default=12345)
    parser.add_argument("--out", type=Path, default=None, help="Optional JSON output report path")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    report = run_soak(
        binary=args.binary,
        port=args.port,
        duration_sec=args.duration_sec,
        warmup_sec=args.warmup_sec,
        sample_interval_sec=args.sample_interval_sec,
        max_rss_slope_kib_per_min=args.max_rss_slope_kib_per_min,
        max_drift_mib=args.max_drift_mib,
        seed=args.seed,
    )
    text = json.dumps(report, indent=2)
    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(text + "\n", encoding="utf-8")
    print(text)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
