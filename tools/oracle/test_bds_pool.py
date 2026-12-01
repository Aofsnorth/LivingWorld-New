#!/usr/bin/env python3
"""Unit tests for BDS 1.26.66.1 oracle pool service & deterministic harness (WP F6)."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

ORACLE_DIR = Path(__file__).resolve().parent
if str(ORACLE_DIR) not in sys.path:
    sys.path.insert(0, str(ORACLE_DIR))

import bds_pool


class TestBdsOraclePool(unittest.TestCase):
    def test_trace_key_determinism(self) -> None:
        k1 = bds_pool.compute_bds_trace_key(scenario={"a": 1}, seed="42", bds_sha256="a" * 64)
        k2 = bds_pool.compute_bds_trace_key(scenario={"a": 1}, seed="42", bds_sha256="a" * 64)
        k3 = bds_pool.compute_bds_trace_key(scenario={"a": 1}, seed="43", bds_sha256="a" * 64)
        self.assertEqual(k1, k2)
        self.assertNotEqual(k1, k3)
        self.assertEqual(len(k1), 64)

    def test_port_allocator_isolation_and_release(self) -> None:
        alloc = bds_pool.BdsPortAllocator(20420, 20429)
        p4a, p6a = alloc.allocate_pair()
        p4b, p6b = alloc.allocate_pair()
        self.assertEqual(p6a, p4a + 1)
        self.assertEqual(p6b, p4b + 1)
        self.assertNotEqual(p4a, p4b)
        alloc.release_pair(p4a, p6a)
        alloc.release_pair(p4b, p6b)

    def test_server_properties_rendering(self) -> None:
        txt = bds_pool.render_bds_server_properties(port_v4=20400, port_v6=20401, seed="999")
        self.assertIn("server-port=20400", txt)
        self.assertIn("server-portv6=20401", txt)
        self.assertIn("level-seed=999", txt)
        self.assertIn("emit-server-telemetry=false", txt)

    def test_record_bds_scenario_dry_run_and_blocker(self) -> None:
        r_dry = bds_pool.record_bds_scenario("smoke", seed="1", port_range="20440-20459", dry_run=True)
        self.assertEqual(r_dry["status"], "recorded_dry_run")
        self.assertEqual(r_dry["protocol"], 2225)
        r_live = bds_pool.record_bds_scenario("smoke", seed="1", port_range="20440-20459", dry_run=False)
        self.assertEqual(r_live["status"], "blocked_auth_required")
        self.assertIn("NetherNet", r_live["blocker"])


if __name__ == "__main__":
    unittest.main()
