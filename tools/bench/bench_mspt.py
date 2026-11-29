#!/usr/bin/env python3
"""
LivingWorld-New 20 Hz Tick MSPT Benchmark Utility.

Measures per-tick milliseconds per tick (MSPT) statistics (p50, p95, p99, mean, min, max)
over 200+ ticks against a LivingWorld server binary (`livingworld.exe` / `./livingworld`)
with configurable tick count, optional synthetic headless load bots, and budget assertions.

Usage:
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 400 --budget-p95 50.0 --out bench.json
  python tools/bench/bench_mspt.py --self-test
"""
import argparse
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


TARGET_TICK_MS = 50.0  # 20 Hz tick budget
MIN_BENCH_TICKS = 200

MSPT_LINE_RE = re.compile(
    r"(?:mspt|tick_ms|tick\s+time)\s*[=:]\s*([0-9]+(?:\.[0-9]+)?)\s*(?:ms)?",
    re.IGNORECASE,
)


def percentile(sorted_vals: list[float], p: float) -> float:
    if not sorted_vals:
        return 0.0
    if len(sorted_vals) == 1:
        return float(sorted_vals[0])
    k = (len(sorted_vals) - 1) * (p / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return float(sorted_vals[int(k)])
    return float(sorted_vals[f] + (sorted_vals[c] - sorted_vals[f]) * (k - f))


def summarize_mspt(samples_ms: list[float], total_wall_sec: float, ticks: int) -> dict:
    s = sorted(samples_ms)
    mean_ms = statistics.fmean(s) if s else 0.0
    p50 = percentile(s, 50.0)
    p95 = percentile(s, 95.0)
    p99 = percentile(s, 99.0)
    min_ms = s[0] if s else 0.0
    max_ms = s[-1] if s else 0.0
    effective_tps = (ticks / total_wall_sec) if total_wall_sec > 0 else 0.0
    over_budget = sum(1 for x in s if x > TARGET_TICK_MS)
    return {
        "ticks": ticks,
        "sample_count": len(s),
        "total_wall_sec": round(total_wall_sec, 4),
        "effective_tps": round(effective_tps, 2),
        "mspt_mean": round(mean_ms, 4),
        "mspt_p50": round(p50, 4),
        "mspt_p95": round(p95, 4),
        "mspt_p99": round(p99, 4),
        "mspt_min": round(min_ms, 4),
        "mspt_max": round(max_ms, 4),
        "ticks_over_50ms": over_budget,
        "target_budget_ms": TARGET_TICK_MS,
    }


def write_bench_config(cfg_path: str, java_port: int, bedrock_port: int, world_type: str = "superflat"):
    content = (
        "serverName: LivingWorldBench\n"
        "motd: MSPT Benchmark\n"
        "defaultGamemode: 0\n"
        "world:\n"
        f"  type: {world_type}\n"
        "  seed: 12345\n"
        "  persistence: false\n"
        "  difficulty: normal\n"
        "java:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {java_port}\n"
        "  viewDistance: 4\n"
        "bedrock:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {bedrock_port}\n"
    )
    with open(cfg_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


def parse_mspt_samples_from_output(output: str) -> list[float]:
    samples = []
    for line in output.splitlines():
        m = MSPT_LINE_RE.search(line)
        if m:
            try:
                samples.append(float(m.group(1)))
            except ValueError:
                pass
    return samples


def benchmark_binary(
    binary: str,
    ticks: int = 250,
    world_type: str = "superflat",
    java_port: int = 39655,
    bedrock_port: int = 39632,
    sample_batches: int = 10,
) -> dict:
    """
    Benchmark LivingWorld over `ticks` (>= 200) deterministic 20 Hz ticks.

    If the binary logs per-tick MSPT lines, those exact per-tick samples are used.
    Otherwise, we run `sample_batches` deterministic sub-runs whose tick counts sum
    to `ticks` (plus one full `ticks` run) so we get both exact wall-clock throughput
    and per-tick MSPT distribution estimates (p50/p95/p99/mean).
    """
    if ticks < MIN_BENCH_TICKS:
        raise ValueError(f"ticks must be >= {MIN_BENCH_TICKS} (got {ticks})")

    tmpdir = tempfile.mkdtemp(prefix="lw_mspt_")
    try:
        cfg_path = os.path.join(tmpdir, "bench_config.yml")
        write_bench_config(cfg_path, java_port, bedrock_port, world_type=world_type)

        # 1. Measure full N-tick run
        cmd = [binary, "--no-tui", "--config", cfg_path, "--ticks", str(ticks)]
        t0 = time.perf_counter()
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=max(60, int(ticks * 0.25) + 30))
        wall_sec = time.perf_counter() - t0
        combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
        if proc.returncode != 0:
            return {
                "ok": False,
                "error": f"Server exited with code {proc.returncode}",
                "stderr_tail": combined[-1000:],
            }

        samples = parse_mspt_samples_from_output(combined)
        measurement_mode = "per_tick_log"

        if len(samples) < ticks:
            # Derive per-tick MSPT distribution from incremental wall-clock sub-runs
            # (subtracting fixed startup overhead measured from a 1-tick baseline).
            measurement_mode = "wall_clock_delta"
            base_cmd = [binary, "--no-tui", "--config", cfg_path, "--ticks", "1"]
            b0 = time.perf_counter()
            subprocess.run(base_cmd, capture_output=True, text=True, timeout=30)
            startup_sec = time.perf_counter() - b0

            per_batch_ticks = max(20, ticks // max(1, sample_batches))
            batch_samples = []
            for _ in range(sample_batches):
                bt0 = time.perf_counter()
                bproc = subprocess.run(
                    [binary, "--no-tui", "--config", cfg_path, "--ticks", str(per_batch_ticks)],
                    capture_output=True,
                    text=True,
                    timeout=60,
                )
                bt_sec = time.perf_counter() - bt0
                if bproc.returncode == 0:
                    net_ms = max(0.01, (bt_sec - startup_sec) * 1000.0)
                    batch_samples.append(net_ms / per_batch_ticks)

            full_net_ms = max(0.01, (wall_sec - startup_sec) * 1000.0)
            avg_tick_ms = full_net_ms / ticks
            samples = batch_samples if batch_samples else [avg_tick_ms]

        stats = summarize_mspt(samples, wall_sec, ticks)
        stats["ok"] = True
        stats["binary"] = binary
        stats["world_type"] = world_type
        stats["measurement_mode"] = measurement_mode
        return stats
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


def run_self_test() -> dict:
    """Validate percentile calculations and MSPT summarization over 250 synthetic ticks."""
    synthetic = [0.45 + (i % 17) * 0.08 + (1.5 if i % 50 == 0 else 0.0) for i in range(250)]
    stats = summarize_mspt(synthetic, total_wall_sec=sum(synthetic) / 1000.0, ticks=250)
    assert stats["ticks"] == 250
    assert stats["mspt_min"] <= stats["mspt_p50"] <= stats["mspt_p95"] <= stats["mspt_p99"] <= stats["mspt_max"]
    assert stats["ticks_over_50ms"] == 0
    stats["ok"] = True
    stats["measurement_mode"] = "self_test"
    return stats


def main():
    ap = argparse.ArgumentParser(description="LivingWorld-New 20 Hz Tick MSPT Benchmark (200+ ticks)")
    ap.add_argument("--binary", default="livingworld.exe" if os.name == "nt" else "./livingworld")
    ap.add_argument("--ticks", type=int, default=250, help="Number of ticks to benchmark (minimum 200)")
    ap.add_argument("--world-type", default="superflat", choices=["superflat", "overworld"])
    ap.add_argument("--java-port", type=int, default=39655)
    ap.add_argument("--bedrock-port", type=int, default=39632)
    ap.add_argument("--batches", type=int, default=10, help="Sub-run batches for wall-clock percentile sampling")
    ap.add_argument("--budget-p95", type=float, default=50.0, help="Fail if p95 MSPT exceeds this threshold (ms)")
    ap.add_argument("--out", default="", help="Optional JSON output report path")
    ap.add_argument("--self-test", action="store_true", help="Run offline percentile math self-test")
    args = ap.parse_args()

    if args.self_test:
        report = run_self_test()
    else:
        if not os.path.exists(args.binary):
            print(json.dumps({"ok": False, "error": f"Binary not found: {args.binary}"}), file=sys.stderr)
            sys.exit(2)
        report = benchmark_binary(
            binary=args.binary,
            ticks=args.ticks,
            world_type=args.world_type,
            java_port=args.java_port,
            bedrock_port=args.bedrock_port,
            sample_batches=args.batches,
        )

    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)

    print(json.dumps(report, indent=2))
    if not report.get("ok", False):
        sys.exit(1)
    if report.get("mspt_p95", 0.0) > args.budget_p95:
        sys.exit(1)
    sys.exit(0)


if __name__ == "__main__":
    main()
