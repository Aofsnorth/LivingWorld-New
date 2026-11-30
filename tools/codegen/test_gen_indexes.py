#!/usr/bin/env python3
"""Unit tests for tools/codegen/gen_indexes.py (WP F12)."""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

CODEGEN_DIR = Path(__file__).resolve().parent
if str(CODEGEN_DIR) not in sys.path:
    sys.path.insert(0, str(CODEGEN_DIR))

import gen_indexes


class TestGenIndexes(unittest.TestCase):
    def test_deterministic_write_check_and_drift_detection(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "src" / "core").mkdir(parents=True)
            (root / "src" / "core" / "version.goose").write_text("// version\n", encoding="utf-8")
            (root / "tests").mkdir(parents=True)
            (root / "tests" / "run_tests.goose").write_text("// tests\n", encoding="utf-8")

            rc_write = gen_indexes.main(["--root", str(root), "--out", "idx.json", "--write"])
            self.assertEqual(rc_write, 0)

            rc_check_ok = gen_indexes.main(["--root", str(root), "--out", "idx.json", "--check"])
            self.assertEqual(rc_check_ok, 0)

            # Adding a new file must trigger drift failure in --check mode
            (root / "src" / "core" / "extra.goose").write_text("// extra\n", encoding="utf-8")
            rc_check_drift = gen_indexes.main(["--root", str(root), "--out", "idx.json", "--check"])
            self.assertEqual(rc_check_drift, 1)


if __name__ == "__main__":
    unittest.main()
