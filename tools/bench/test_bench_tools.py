#!/usr/bin/env python3
"""Offline unit tests for LivingWorld benchmark tools.

Covers:
  - tools/bench/bench_mspt.py (compute_dispersion, summarize_abba,
    validate_zero_bot_oracle_workload)
  - tools/bench/bench_soak.py (warmup tick exclusion, dispersion stats,
    cross-platform OS FD/handle helper, evaluate_flatness handle-drift gating)
  - tools/bench/bench_bedrock_latency.py (dispersion metrics, warmup tick exclusion)
"""

from __future__ import annotations

import os
import sys
import unittest
from pathlib import Path

BENCH_DIR = Path(__file__).resolve().parent
if str(BENCH_DIR) not in sys.path:
    sys.path.insert(0, str(BENCH_DIR))

import bench_bedrock_latency  # noqa: E402
import bench_mspt  # noqa: E402
import bench_soak  # noqa: E402


def _make_abba_report(
    mspt_mean: float,
    mspt_p50: float,
    mspt_p95: float,
    mspt_p99: float,
    *,
    workload_spec: dict | None = None,
    execution_slot: str = "exclusive",
    ok: bool = True,
    tick_samples_ms: list[float] | None = None,
) -> dict:
    spec = workload_spec or {"version": "tick_boundary_v1", "bots": 0, "ticks": 200}
    fp = bench_mspt.workload_fingerprint(spec)
    report: dict = {
        "ok": ok,
        "workload_spec": spec,
        "workload_fingerprint": fp,
        "provenance": {
            "engine": "livingworld",
            "execution_slot": execution_slot,
        },
        "mspt_mean": mspt_mean,
        "mspt_p50": mspt_p50,
        "mspt_p95": mspt_p95,
        "mspt_p99": mspt_p99,
    }
    if tick_samples_ms is not None:
        report["tick_samples"] = [
            {"tick": idx + 1, "work_ns": int(ms * 1_000_000)}
            for idx, ms in enumerate(tick_samples_ms)
        ]
    return report


class TestBenchMspt(unittest.TestCase):
    def test_compute_dispersion_multi_element(self) -> None:
        vals = [1.0, 2.0, 3.0, 4.0, 5.0]
        stats = bench_mspt.compute_dispersion(vals)
        self.assertAlmostEqual(stats["stdev"], 1.581139, places=5)
        self.assertAlmostEqual(stats["p25"], 2.0, places=5)
        self.assertAlmostEqual(stats["p75"], 4.0, places=5)
        self.assertAlmostEqual(stats["iqr"], 2.0, places=5)
        self.assertAlmostEqual(stats["cv"], 1.581139 / 3.0, places=5)

    def test_compute_dispersion_single_and_zero_mean(self) -> None:
        single = bench_mspt.compute_dispersion([4.25])
        self.assertEqual(single["stdev"], 0.0)
        self.assertEqual(single["iqr"], 0.0)
        self.assertEqual(single["cv"], 0.0)

        zeros = bench_mspt.compute_dispersion([0.0, 0.0, 0.0])
        self.assertEqual(zeros["stdev"], 0.0)
        self.assertEqual(zeros["cv"], 0.0)

    def test_compute_dispersion_empty_raises(self) -> None:
        with self.assertRaises(ValueError):
            bench_mspt.compute_dispersion([])

    def test_validate_zero_bot_oracle_workload_accepts_zero_bot_specs(self) -> None:
        bench_mspt.validate_zero_bot_oracle_workload(
            {"version": "tick_boundary_v1", "bots": 0}
        )
        bench_mspt.validate_zero_bot_oracle_workload(
            {"version": "world_io_v1", "bots": 0, "java_bots": 0, "client_count": 0}
        )

    def test_validate_zero_bot_oracle_workload_rejects_bots_and_non_oracle(self) -> None:
        bad_specs = [
            "not-a-dict",
            {"version": "tick_boundary_v1", "bots": 1},
            {"version": "tick_boundary_v1", "java_bots": 2},
            {"version": "tick_boundary_v1", "client_count": 4},
            {"version": "chunkgen_v1", "bots": 0},
            {"version": "lava_contact_v1", "bots": 0},
            {"version": "custom_v1", "workload": "lava", "bots": 0},
            {"version": "custom_v1", "workload": "chunkgen", "bots": 0},
        ]
        for spec in bad_specs:
            with self.subTest(spec=spec):
                with self.assertRaises(ValueError):
                    bench_mspt.validate_zero_bot_oracle_workload(spec)  # type: ignore[arg-type]

    def test_summarize_abba_pass_and_pooled_samples(self) -> None:
        runs = [
            {
                "arm": "A",
                "slot": "A1",
                "report": _make_abba_report(
                    10.0, 9.8, 12.0, 14.0, tick_samples_ms=[9.5, 10.0, 10.5]
                ),
            },
            {
                "arm": "B",
                "slot": "B1",
                "report": _make_abba_report(
                    9.8, 9.6, 11.8, 13.8, tick_samples_ms=[9.3, 9.8, 10.3]
                ),
            },
            {
                "arm": "B",
                "slot": "B2",
                "report": _make_abba_report(
                    9.9, 9.7, 11.9, 13.9, tick_samples_ms=[9.4, 9.9, 10.4]
                ),
            },
            {
                "arm": "A",
                "slot": "A2",
                "report": _make_abba_report(
                    10.1, 9.9, 12.1, 14.1, tick_samples_ms=[9.6, 10.1, 10.6]
                ),
            },
        ]
        summary = bench_mspt.summarize_abba(runs, regression_threshold=0.05)
        self.assertTrue(summary["ok"])
        self.assertEqual(summary["gate_status"], "pass")
        self.assertTrue(summary["timing_gate_valid"])
        self.assertEqual(summary["regressions"], [])
        self.assertEqual(summary["rounds"], 1)
        self.assertEqual(summary["schedule"], ["A1", "B1", "B2", "A2"])
        self.assertIn("mspt_mean", summary["metrics"])
        self.assertTrue(summary["metrics"]["mspt_mean"]["within_regression_budget"])
        self.assertEqual(summary["arm_a_pooled_mspt"]["sample_count"], 6)
        self.assertEqual(summary["arm_b_pooled_mspt"]["sample_count"], 6)
        self.assertIn("mspt_iqr", summary["arm_a_pooled_mspt"])
        self.assertIn("mspt_cv", summary["arm_b_pooled_mspt"])

    def test_summarize_abba_consistent_regression(self) -> None:
        runs = [
            {"arm": "A", "slot": "A1", "report": _make_abba_report(10.0, 10.0, 12.0, 14.0)},
            {"arm": "B", "slot": "B1", "report": _make_abba_report(12.0, 12.0, 14.5, 17.0)},
            {"arm": "B", "slot": "B2", "report": _make_abba_report(12.2, 12.1, 14.6, 17.2)},
            {"arm": "A", "slot": "A2", "report": _make_abba_report(10.0, 10.0, 12.0, 14.0)},
        ]
        summary = bench_mspt.summarize_abba(runs, regression_threshold=0.05)
        self.assertFalse(summary["ok"])
        self.assertEqual(summary["gate_status"], "fail_regression_budget")
        self.assertIn("mspt_mean", summary["regressions"])
        self.assertFalse(summary["metrics"]["mspt_mean"]["within_regression_budget"])

    def test_summarize_abba_single_arm_spike_not_consistent_regression(self) -> None:
        runs = [
            {"arm": "A", "slot": "A1", "report": _make_abba_report(10.0, 10.0, 12.0, 14.0)},
            {"arm": "B", "slot": "B1", "report": _make_abba_report(13.0, 13.0, 15.0, 18.0)},
            {"arm": "B", "slot": "B2", "report": _make_abba_report(9.5, 9.5, 11.5, 13.5)},
            {"arm": "A", "slot": "A2", "report": _make_abba_report(10.0, 10.0, 12.0, 14.0)},
        ]
        summary = bench_mspt.summarize_abba(runs, regression_threshold=0.05)
        self.assertTrue(summary["ok"])
        self.assertEqual(summary["regressions"], [])

    def test_summarize_abba_shared_load_gating(self) -> None:
        clean_runs = [
            {
                "arm": "A",
                "slot": "A1",
                "report": _make_abba_report(10.0, 10.0, 12.0, 14.0, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "B",
                "slot": "B1",
                "report": _make_abba_report(9.9, 9.9, 11.9, 13.9, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "B",
                "slot": "B2",
                "report": _make_abba_report(9.9, 9.9, 11.9, 13.9, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "A",
                "slot": "A2",
                "report": _make_abba_report(10.0, 10.0, 12.0, 14.0, execution_slot="shared_load_proxy"),
            },
        ]
        clean_summary = bench_mspt.summarize_abba(clean_runs, allow_shared_load=False)
        self.assertTrue(clean_summary["ok"])
        self.assertEqual(clean_summary["gate_status"], "pending_exclusive_slot")
        self.assertFalse(clean_summary["timing_gate_valid"])

        reg_runs = [
            {
                "arm": "A",
                "slot": "A1",
                "report": _make_abba_report(10.0, 10.0, 12.0, 14.0, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "B",
                "slot": "B1",
                "report": _make_abba_report(12.5, 12.5, 15.0, 18.0, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "B",
                "slot": "B2",
                "report": _make_abba_report(12.5, 12.5, 15.0, 18.0, execution_slot="shared_load_proxy"),
            },
            {
                "arm": "A",
                "slot": "A2",
                "report": _make_abba_report(10.0, 10.0, 12.0, 14.0, execution_slot="shared_load_proxy"),
            },
        ]
        reg_summary = bench_mspt.summarize_abba(reg_runs, allow_shared_load=False)
        self.assertFalse(reg_summary["ok"])
        self.assertEqual(reg_summary["gate_status"], "pending_exclusive_slot_regression")

    def test_summarize_abba_invalid_inputs_raise(self) -> None:
        base = _make_abba_report(10.0, 10.0, 12.0, 14.0)
        # Too few runs
        with self.assertRaises(ValueError):
            bench_mspt.summarize_abba([{"arm": "A", "slot": "A1", "report": base}])

        # Wrong arm order (A, A, B, B)
        bad_order = [
            {"arm": "A", "slot": "A1", "report": base},
            {"arm": "A", "slot": "A2", "report": base},
            {"arm": "B", "slot": "B1", "report": base},
            {"arm": "B", "slot": "B2", "report": base},
        ]
        with self.assertRaises(ValueError):
            bench_mspt.summarize_abba(bad_order)

        # Failed run report
        failed = _make_abba_report(10.0, 10.0, 12.0, 14.0, ok=False)
        bad_run = [
            {"arm": "A", "slot": "A1", "report": base},
            {"arm": "B", "slot": "B1", "report": failed},
            {"arm": "B", "slot": "B2", "report": base},
            {"arm": "A", "slot": "A2", "report": base},
        ]
        with self.assertRaises(ValueError):
            bench_mspt.summarize_abba(bad_run)

        # Mismatched workload fingerprint
        other = _make_abba_report(
            10.0,
            10.0,
            12.0,
            14.0,
            workload_spec={"version": "world_io_v1", "bots": 0, "ticks": 200},
        )
        bad_fp = [
            {"arm": "A", "slot": "A1", "report": base},
            {"arm": "B", "slot": "B1", "report": other},
            {"arm": "B", "slot": "B2", "report": base},
            {"arm": "A", "slot": "A2", "report": base},
        ]
        with self.assertRaises(ValueError):
            bench_mspt.summarize_abba(bad_fp)


class TestBenchSoak(unittest.TestCase):
    def test_parse_tick_work_ms_warmup_exclusion_and_fallback(self) -> None:
        log = "\n".join(
            [
                "LW_BENCH tick=1 work_ns=5000000",
                "LW_BENCH tick=2 work_ns=4000000",
                "BENCH_TICK tick=3 work_us=2500",
                "LW_BENCH tick=4 work_ns=1500000",
            ]
        )
        post_ms, excluded = bench_soak.parse_tick_work_ms(log, warmup_ticks=2)
        self.assertEqual(excluded, 2)
        self.assertEqual(post_ms, [2.5, 1.5])

        # Fallback when all ticks fall within warmup_ticks
        all_ms, fallback_excluded = bench_soak.parse_tick_work_ms(log, warmup_ticks=10)
        self.assertEqual(fallback_excluded, 0)
        self.assertEqual(all_ms, [5.0, 4.0, 2.5, 1.5])

    def test_summarize_ticks_dispersion_and_empty(self) -> None:
        empty = bench_soak.summarize_ticks([], warmup_ticks_excluded=0)
        self.assertEqual(empty["count"], 0)
        self.assertEqual(empty["stdev_ms"], 0.0)
        self.assertEqual(empty["iqr_ms"], 0.0)
        self.assertEqual(empty["cv"], 0.0)

        summary = bench_soak.summarize_ticks([1.0, 2.0, 3.0, 4.0, 60.0], warmup_ticks_excluded=2)
        self.assertEqual(summary["count"], 5)
        self.assertEqual(summary["warmup_ticks_excluded"], 2)
        self.assertEqual(summary["min_ms"], 1.0)
        self.assertEqual(summary["max_ms"], 60.0)
        self.assertEqual(summary["ticks_over_50ms"], 1)
        self.assertGreater(summary["stdev_ms"], 0.0)
        self.assertGreater(summary["iqr_ms"], 0.0)
        self.assertGreater(summary["cv"], 0.0)
        for key in ("p25_ms", "p50_ms", "p75_ms", "p95_ms", "p99_ms"):
            self.assertIn(key, summary)

    def test_sample_process_handle_count_current_and_invalid_pid(self) -> None:
        self.assertIsNone(bench_soak.sample_process_handle_count(0))
        self.assertIsNone(bench_soak.sample_process_handle_count(-1))

        count = bench_soak.sample_process_handle_count(os.getpid())
        if os.name == "nt" or Path("/proc/self/fd").is_dir():
            self.assertIsInstance(count, int)
            self.assertGreater(count, 0)

    def test_evaluate_flatness_handle_drift_pass_and_fail(self) -> None:
        mib = 1024 * 1024
        flat_samples = [
            {"elapsed_s": 0.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 120},
            {"elapsed_s": 60.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 121},
            {"elapsed_s": 120.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 122},
            {"elapsed_s": 180.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 123},
        ]
        passed = bench_soak.evaluate_flatness(
            flat_samples,
            warmup_sec=30.0,
            max_rss_slope_kib_per_min=512.0,
            max_drift_mib=16.0,
            max_handle_drift=8,
        )
        self.assertTrue(passed["ok"])
        self.assertTrue(passed["handle_ok"])
        self.assertEqual(passed["handle_start"], 121)
        self.assertEqual(passed["handle_end"], 123)
        self.assertEqual(passed["handle_peak"], 123)
        self.assertEqual(passed["handle_drift"], 2)

        leaking_samples = [
            {"elapsed_s": 0.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 120},
            {"elapsed_s": 60.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 120},
            {"elapsed_s": 120.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 135},
            {"elapsed_s": 180.0, "rss_bytes": 100 * mib, "private_bytes": 80 * mib, "handle_count": 150},
        ]
        failed = bench_soak.evaluate_flatness(
            leaking_samples,
            warmup_sec=30.0,
            max_rss_slope_kib_per_min=512.0,
            max_drift_mib=16.0,
            max_handle_drift=8,
        )
        self.assertFalse(failed["ok"])
        self.assertFalse(failed["handle_ok"])
        self.assertEqual(failed["handle_drift"], 30)


class TestBenchBedrockLatency(unittest.TestCase):
    def test_summarize_latencies_ms_empty_and_populated(self) -> None:
        empty = bench_bedrock_latency.summarize_latencies_ms([])
        self.assertEqual(empty["count"], 0)
        for key in (
            "min_ms",
            "p25_ms",
            "p50_ms",
            "p75_ms",
            "p95_ms",
            "p99_ms",
            "max_ms",
            "mean_ms",
            "stdev_ms",
            "iqr_ms",
            "cv",
        ):
            self.assertEqual(empty[key], 0.0)

        stats = bench_bedrock_latency.summarize_latencies_ms([2.0, 4.0, 6.0, 8.0, 10.0])
        self.assertEqual(stats["count"], 5)
        self.assertEqual(stats["min_ms"], 2.0)
        self.assertEqual(stats["max_ms"], 10.0)
        self.assertAlmostEqual(stats["mean_ms"], 6.0, places=5)
        self.assertAlmostEqual(stats["p25_ms"], 4.0, places=5)
        self.assertAlmostEqual(stats["p50_ms"], 6.0, places=5)
        self.assertAlmostEqual(stats["p75_ms"], 8.0, places=5)
        self.assertAlmostEqual(stats["iqr_ms"], 4.0, places=5)
        self.assertGreater(stats["stdev_ms"], 0.0)
        self.assertGreater(stats["cv"], 0.0)

    def test_parse_tick_work_ms_warmup_exclusion_and_fallback(self) -> None:
        log = "\n".join(
            [
                "LW_BENCH tick=1 work_ns=8000000",
                "LW_BENCH tick=2 work_ns=6000000",
                "BENCH_TICK tick=3 work_us=3000",
                "LW_BENCH tick=4 work_ns=2000000",
            ]
        )
        post_ms, excluded = bench_bedrock_latency.parse_tick_work_ms(log, warmup_ticks=2)
        self.assertEqual(excluded, 2)
        self.assertEqual(post_ms, [3.0, 2.0])

        all_ms, fallback_excluded = bench_bedrock_latency.parse_tick_work_ms(log, warmup_ticks=50)
        self.assertEqual(fallback_excluded, 0)
        self.assertEqual(all_ms, [8.0, 6.0, 3.0, 2.0])


if __name__ == "__main__":
    unittest.main()
