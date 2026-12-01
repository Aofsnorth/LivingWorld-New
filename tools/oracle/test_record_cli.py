#!/usr/bin/env python3
"""Unit tests for tools/oracle/record.py CLI and disk trace cache integration."""
from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

ORACLE_DIR = Path(__file__).resolve().parent
if str(ORACLE_DIR) not in sys.path:
    sys.path.insert(0, str(ORACLE_DIR))

import record


class TestOracleRecordCli(unittest.TestCase):
    def test_dry_run_records_then_hits_cache(self) -> None:
        repo_root = ORACLE_DIR.parents[1]
        cache_dir = repo_root / ".cache" / "tmp" / "F5" / "test_record_cache"
        scenario_file = repo_root / ".cache" / "tmp" / "F5" / "sample_scenario.json"
        scenario_file.parent.mkdir(parents=True, exist_ok=True)
        scenario_file.write_text(
            json.dumps({"name": "smoke_login", "steps": [{"action": "login"}]}),
            encoding="utf-8",
        )
        # Clean previous cache subdir if any
        import shutil
        if cache_dir.exists():
            shutil.rmtree(cache_dir)

        r1 = record.record_java_scenario(
            str(scenario_file),
            seed="12345",
            cache_dir=str(cache_dir),
            dry_run=True,
        )
        self.assertEqual(r1["status"], "recorded_dry_run")

        r2 = record.record_java_scenario(
            str(scenario_file),
            seed="12345",
            cache_dir=str(cache_dir),
            dry_run=True,
        )
        self.assertEqual(r2["status"], "cache_hit")
        self.assertEqual(r1["cache_key"], r2["cache_key"])
        self.assertEqual(r1["trace_sha256"], r2["trace_sha256"])

        r3 = record.record_java_scenario(
            str(scenario_file),
            seed="99999",
            cache_dir=str(cache_dir),
            dry_run=True,
        )
        self.assertEqual(r3["status"], "recorded_dry_run")
        self.assertNotEqual(r1["cache_key"], r3["cache_key"])

        # Corrupt cached trace.json -> TraceCache detects SHA-256 mismatch and auto-rebuilds
        entry_dir = cache_dir / r1["cache_key"][:2] / r1["cache_key"]
        (entry_dir / "trace.json").write_text("{corrupt", encoding="utf-8")
        r4 = record.record_java_scenario(
            str(scenario_file),
            seed="12345",
            cache_dir=str(cache_dir),
            dry_run=True,
        )
        self.assertEqual(r4["status"], "recorded_dry_run")
        self.assertEqual(r4["cache_key"], r1["cache_key"])

    def test_parse_port_range_validation(self) -> None:
        self.assertEqual(record.parse_port_range("20100-20199"), (20100, 20199))
        for bad in ("20199-20100", "0-100", "20000-70000", "invalid"):
            with self.assertRaises(ValueError):
                record.parse_port_range(bad)


if __name__ == "__main__":
    unittest.main()
