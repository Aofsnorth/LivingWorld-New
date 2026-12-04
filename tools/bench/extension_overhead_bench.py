#!/usr/bin/env python3
"""M9 Extension Overhead & ABI v1 IPC Benchmark Suite (Python stdlib only).

Benchmarks:
  1. ABI v1 frame encode/decode throughput (50,000 frames default; 10,000 with --quick)
  2. Sidecar --self-test cold-start & round-trip latency across all 4 ecosystem hosts
  3. Goose standalone extension test run timings (test_server_modes & test_extension_core)
"""

from __future__ import annotations

import argparse
import json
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


def bench_abi_codec(frame_count: int) -> dict[str, Any]:
    """Measure ABI v1 frame encode + decode round-trip throughput."""
    sample_env = {
        "abi": LW_EXT_ABI_VERSION,
        "type": "event_dispatch",
        "seq": 1,
        "ext": "bench.probe",
        "payload": {"event": "player_move", "x": 128, "y": 64, "z": -32},
    }
    raw_payload = json.dumps(sample_env, separators=(",", ":")).encode("utf-8")

    # Sanity check one round-trip before timing loop
    encoded = encode_frame(raw_payload)
    decoded, next_off = decode_frame(encoded, 0)
    ok = decoded == raw_payload and next_off == len(encoded)

    t0 = time.perf_counter()
    for _ in range(frame_count):
        frame = encode_frame(raw_payload)
        payload, _ = decode_frame(frame, 0)
    elapsed_s = max(time.perf_counter() - t0, 1e-9)

    ok = ok and (payload == raw_payload)
    fps = frame_count / elapsed_s
    us_per_frame = (elapsed_s * 1_000_000.0) / frame_count
    return {
        "name": "abi_v1_codec",
        "frames": frame_count,
        "payload_bytes": len(raw_payload),
        "elapsed_ms": round(elapsed_s * 1000.0, 2),
        "frames_per_sec": round(fps, 1),
        "us_per_frame": round(us_per_frame, 3),
        "passed": ok,
    }


def bench_sidecars(runs: int) -> list[dict[str, Any]]:
    """Measure cold-start and round-trip latency of sidecar --self-test runs."""
    results: list[dict[str, Any]] = []
    for name, rel_path in SIDECAR_HOSTS:
        script = REPO_ROOT / rel_path
        if not script.is_file():
            results.append({
                "name": name,
                "runs": 0,
                "cold_ms": 0.0,
                "avg_ms": 0.0,
                "min_ms": 0.0,
                "max_ms": 0.0,
                "passed": False,
                "error": f"missing {rel_path}",
            })
            continue

        timings_ms: list[float] = []
        passed = True
        err_msg = ""
        for _ in range(runs):
            t0 = time.perf_counter()
            proc = subprocess.run(
                [sys.executable, str(script), "--self-test"],
                cwd=str(REPO_ROOT),
                capture_output=True,
                text=True,
                timeout=20,
            )
            dt_ms = (time.perf_counter() - t0) * 1000.0
            timings_ms.append(dt_ms)
            if proc.returncode != 0:
                passed = False
                err_msg = (proc.stderr or proc.stdout).strip()[:160]
                break

        results.append({
            "name": name,
            "runs": len(timings_ms),
            "cold_ms": round(timings_ms[0], 2) if timings_ms else 0.0,
            "avg_ms": round(sum(timings_ms) / len(timings_ms), 2) if timings_ms else 0.0,
            "min_ms": round(min(timings_ms), 2) if timings_ms else 0.0,
            "max_ms": round(max(timings_ms), 2) if timings_ms else 0.0,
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
        metric = f"cold={s['cold_ms']:.1f}ms avg={s['avg_ms']:.1f}ms (n={s['runs']})"
        print(f"{s['name']:<24} {metric:<34} {s['avg_ms']:>11.2f} ms {st:>8}")
    for g in report["goose_tests"]:
        st = "PASS" if g["passed"] else "FAIL"
        print(f"{g['name']:<24} {g['path']:<34} {g['elapsed_ms']:>11.2f} ms {st:>8}")
    print("-" * 84)
    print(f"OVERALL: {'PASS' if report['passed'] else 'FAIL'}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="LivingWorld M9 extension overhead & IPC benchmark")
    parser.add_argument("--quick", action="store_true", help="Fast mode: 10,000 frames and 1 sidecar run each")
    parser.add_argument("--json", dest="as_json", action="store_true", help="Emit JSON report")
    args = parser.parse_args(argv)

    frame_count = 10_000 if args.quick else 50_000
    sidecar_runs = 1 if args.quick else 3

    codec_res = bench_abi_codec(frame_count)
    sidecar_res = bench_sidecars(sidecar_runs)
    goose_res = bench_goose_tests()

    overall_pass = (
        codec_res["passed"]
        and all(item["passed"] for item in sidecar_res)
        and all(item["passed"] for item in goose_res)
    )
    report: dict[str, Any] = {
        "mode": "quick" if args.quick else "default",
        "passed": overall_pass,
        "codec": codec_res,
        "sidecars": sidecar_res,
        "goose_tests": goose_res,
    }

    if args.as_json:
        print(json.dumps(report, indent=2))
    else:
        print_summary(report)
    return 0 if overall_pass else 1


if __name__ == "__main__":
    raise SystemExit(main())
