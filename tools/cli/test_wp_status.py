#!/usr/bin/env python3
"""Unit tests for tools/cli/wp_status.py."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
import sys

CLI_DIR = Path(__file__).resolve().parent
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

import wp_status  # noqa: E402


class TestWpStatus(unittest.TestCase):
    def test_wave_bucket_supports_w0_through_w13_plus(self) -> None:
        self.assertEqual(wp_status.wave_bucket("W13-HD01"), "W13")
        self.assertEqual(wp_status.wave_bucket("w12_cmd_tree"), "W12")
        self.assertEqual(wp_status.wave_bucket("W8-P01"), "W8")
        self.assertEqual(wp_status.wave_bucket("WG01"), "WG")
        self.assertEqual(wp_status.wave_bucket("random_doc"), "OTHER")

    def test_generate_state_docs_clean_and_deterministic(self) -> None:
        with tempfile.TemporaryDirectory(prefix="lw_wp_status_") as tmp:
            root = Path(tmp)
            work = root / "docs" / "work"
            work.mkdir(parents=True)
            (work / "W13-HD01.md").write_text(
                "---\n"
                "wp: W13-HD01\n"
                "status: done\n"
                "---\n"
                "# W13-HD01 WP Status Hardening\n\n"
                "## Parity\n"
                "- Verified ownership check against 393 tracked files.\n\n"
                "## Decisions\n"
                "- Use deterministic markdown rollup from docs/work/*.md.\n\n"
                "## Blockers\n"
                "- None\n",
                encoding="utf-8",
            )
            (work / "W13-BLK01.md").write_text(
                "# W13-BLK01 Example\n\n"
                "- **Status:** blocked\n\n"
                "## Blockers\n"
                "- Waiting on external fixture.\n",
                encoding="utf-8",
            )

            out_dir = root / "generated"
            rc1 = wp_status.generate_state_docs(root, out_dir=out_dir, dry_run=False)
            self.assertEqual(rc1, 0)
            expected_files = ("PROGRESS.md", "PARITY.md", "DECISIONS.md", "BLOCKERS.md")
            snap1 = {f: (out_dir / f).read_text(encoding="utf-8") for f in expected_files}

            self.assertIn("W13-HD01", snap1["PROGRESS.md"])
            self.assertIn("Verified ownership check", snap1["PARITY.md"])
            self.assertIn("deterministic markdown rollup", snap1["DECISIONS.md"])
            self.assertIn("Waiting on external fixture.", snap1["BLOCKERS.md"])
            self.assertNotIn("None", snap1["BLOCKERS.md"].split("## `W13-HD01`")[0])

            rc2 = wp_status.generate_state_docs(root, out_dir=out_dir, dry_run=False)
            self.assertEqual(rc2, 0)
            snap2 = {f: (out_dir / f).read_text(encoding="utf-8") for f in expected_files}
            self.assertEqual(snap1, snap2)

    def test_real_repo_ownership_and_dry_run(self) -> None:
        repo_root = Path(__file__).resolve().parents[2]
        self.assertEqual(wp_status.check_ownership(repo_root), 0)
        self.assertEqual(wp_status.generate_state_docs(repo_root, dry_run=True), 0)


if __name__ == "__main__":
    unittest.main()
