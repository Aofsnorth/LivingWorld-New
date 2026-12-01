#!/usr/bin/env python3
"""Unit tests for tools/cli/merge_queue.py using isolated temp git repos."""

from __future__ import annotations

import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import merge_queue  # noqa: E402


def _git(args: list[str], cwd: Path) -> str:
    proc = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    return proc.stdout.strip()


def init_temp_git_repo(root: Path) -> merge_queue.MergeQueuePaths:
    _git(["init", "-b", "main"], root)
    _git(["config", "user.name", "Test Bot"], root)
    _git(["config", "user.email", "test@livingworld.local"], root)
    (root / ".gitignore").write_text(".cache/\n", encoding="utf-8")
    (root / "README.md").write_text("base\n", encoding="utf-8")
    _git(["add", ".gitignore", "README.md"], root)
    _git(["commit", "-m", "chore: initial commit"], root)
    return merge_queue.MergeQueuePaths.from_root(root)


class MergeQueueTests(unittest.TestCase):
    def test_enqueue_status_and_dequeue(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)
            _git(["branch", "wp/f12"], root)

            entry = merge_queue.enqueue_wp(paths, "F12", "wp/f12", summary="initial")
            self.assertEqual(entry["status"], "queued")

            # Re-submitting same WP replaces in place rather than duplicating.
            merge_queue.enqueue_wp(paths, "F12", "wp/f12", summary="updated")
            q = merge_queue.load_queue(paths.queue_file)
            self.assertEqual(len(q["items"]), 1)
            self.assertEqual(q["items"][0]["summary"], "updated")

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = merge_queue.main(["--repo-root", str(root), "status", "--json"])
            self.assertEqual(rc, 0)
            self.assertEqual(len(json.loads(buf.getvalue())["items"]), 1)

            self.assertTrue(merge_queue.dequeue_wp(paths, "F12"))
            self.assertFalse(merge_queue.dequeue_wp(paths, "F12"))
            self.assertEqual(merge_queue.load_queue(paths.queue_file)["items"], [])

    def test_atomic_save_and_corrupt_queue_rejection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = merge_queue.MergeQueuePaths.from_root(root)
            merge_queue.save_queue({"version": 1, "items": [{"wp": "A1"}]}, paths.queue_file)

            leftovers = list(paths.queue_file.parent.glob(".merge_queue_*.tmp"))
            self.assertEqual(leftovers, [])
            self.assertEqual(merge_queue.load_queue(paths.queue_file)["items"][0]["wp"], "A1")

            paths.queue_file.write_text('{"bad": true}', encoding="utf-8")
            with self.assertRaises(ValueError):
                merge_queue.load_queue(paths.queue_file)

    def test_queue_lock_contention_and_stale_recovery(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lock_path = Path(tmp) / ".cache" / "merge_queue.lock"
            with merge_queue.queue_lock(lock_path, timeout_s=1.0):
                self.assertTrue(lock_path.exists())
                with self.assertRaises(TimeoutError):
                    with merge_queue.queue_lock(lock_path, timeout_s=0.15, poll_interval_s=0.02):
                        pass
            self.assertFalse(lock_path.exists())

            # Simulate a stale lock owned by a dead PID with an old mtime.
            lock_path.parent.mkdir(parents=True, exist_ok=True)
            lock_path.write_text(json.dumps({"pid": 999999, "acquired_at": 1.0}), encoding="utf-8")
            old_ts = time.time() - 600.0
            os.utime(lock_path, (old_ts, old_ts))

            with merge_queue.queue_lock(lock_path, timeout_s=1.0, stale_after_s=10.0):
                self.assertTrue(lock_path.exists())
            self.assertFalse(lock_path.exists())

    def test_validation_blocks_path_traversal_and_bad_branch(self) -> None:
        for bad_wp in ("", "../escape", "..", "a/b", "a\\b", "-bad"):
            with self.assertRaises(ValueError):
                merge_queue.validate_wp_name(bad_wp)
        for bad_branch in ("", "bad branch", "a..b", "-flag", "branch.lock"):
            with self.assertRaises(ValueError):
                merge_queue.validate_branch_name(bad_branch)

        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp) / "wt_active"
            parent.mkdir(parents=True)
            with self.assertRaises(ValueError):
                merge_queue.ensure_within(parent / ".." / "outside", parent)

    def test_dry_run_validates_clean_and_conflicting_merges_without_mutating(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)
            base_sha = _git(["rev-parse", "HEAD"], root)

            # Clean branch
            _git(["checkout", "-b", "wp/clean"], root)
            (root / "clean.txt").write_text("hello\n", encoding="utf-8")
            _git(["add", "clean.txt"], root)
            _git(["commit", "-m", "feat: add clean file"], root)

            # Conflicting branch
            _git(["checkout", "main"], root)
            _git(["checkout", "-b", "wp/conflict"], root)
            (root / "README.md").write_text("from-branch\n", encoding="utf-8")
            _git(["add", "README.md"], root)
            _git(["commit", "-m", "feat: branch edit"], root)

            # Diverge main on README.md
            _git(["checkout", "main"], root)
            (root / "README.md").write_text("from-main\n", encoding="utf-8")
            _git(["add", "README.md"], root)
            _git(["commit", "-m", "feat: main edit"], root)
            main_sha = _git(["rev-parse", "HEAD"], root)
            self.assertNotEqual(main_sha, base_sha)

            merge_queue.enqueue_wp(paths, "CLEAN", "wp/clean")
            merge_queue.enqueue_wp(paths, "CONFLICT", "wp/conflict")

            rc_ok, msg_ok = merge_queue.merge_wp(paths, "CLEAN", dry_run=True)
            self.assertEqual(rc_ok, 0, msg=msg_ok)
            self.assertIn("[DRY-RUN]", msg_ok)
            self.assertEqual(_git(["rev-parse", "HEAD"], root), main_sha)

            rc_bad, msg_bad = merge_queue.merge_wp(paths, "CONFLICT", dry_run=True)
            self.assertEqual(rc_bad, 1)
            self.assertIn("CONFLICT", msg_bad)
            self.assertEqual(_git(["rev-parse", "HEAD"], root), main_sha)
            self.assertEqual(_git(["status", "--porcelain"], root), "")
            # Queue statuses must remain queued after dry-run.
            statuses = {x["wp"]: x["status"] for x in merge_queue.load_queue(paths.queue_file)["items"]}
            self.assertEqual(statuses, {"CLEAN": "queued", "CONFLICT": "queued"})

    def test_merge_refuses_dirty_worktree_or_wrong_branch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)
            _git(["checkout", "-b", "wp/feat"], root)
            (root / "feat.txt").write_text("feat\n", encoding="utf-8")
            _git(["add", "feat.txt"], root)
            _git(["commit", "-m", "feat: add feat"], root)
            merge_queue.enqueue_wp(paths, "FEAT", "wp/feat")

            # Currently on wp/feat instead of main -> must refuse.
            rc_wrong, msg_wrong = merge_queue.merge_wp(paths, "FEAT", ci_runner=lambda *_: 0)
            self.assertEqual(rc_wrong, 1)
            self.assertIn("expected 'main'", msg_wrong)

            # Switch to main and dirty the working tree -> must refuse.
            _git(["checkout", "main"], root)
            (root / "untracked.txt").write_text("dirty\n", encoding="utf-8")
            rc_dirty, msg_dirty = merge_queue.merge_wp(paths, "FEAT", ci_runner=lambda *_: 0)
            self.assertEqual(rc_dirty, 1)
            self.assertIn("working tree is dirty", msg_dirty)

    def test_merge_success_and_ci_failure_rollback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)

            # Branch 1: will fail CI and roll back to exact pre-merge SHA.
            _git(["checkout", "-b", "wp/fail_ci"], root)
            (root / "bad.txt").write_text("bad\n", encoding="utf-8")
            _git(["add", "bad.txt"], root)
            _git(["commit", "-m", "feat: bad change"], root)

            # Branch 2: will pass CI and stay merged.
            _git(["checkout", "main"], root)
            _git(["checkout", "-b", "wp/pass_ci"], root)
            (root / "good.txt").write_text("good\n", encoding="utf-8")
            _git(["add", "good.txt"], root)
            _git(["commit", "-m", "feat: good change"], root)

            _git(["checkout", "main"], root)
            pre_sha = _git(["rev-parse", "HEAD"], root)

            merge_queue.enqueue_wp(paths, "FAIL_CI", "wp/fail_ci")
            merge_queue.enqueue_wp(paths, "PASS_CI", "wp/pass_ci")

            rc_fail, msg_fail = merge_queue.merge_wp(paths, "FAIL_CI", ci_runner=lambda *_: 1)
            self.assertEqual(rc_fail, 1)
            self.assertIn("rolled back", msg_fail)
            self.assertEqual(_git(["rev-parse", "HEAD"], root), pre_sha)
            self.assertFalse((root / "bad.txt").exists())
            self.assertEqual(_git(["status", "--porcelain"], root), "")

            q_after_fail = {x["wp"]: x for x in merge_queue.load_queue(paths.queue_file)["items"]}
            self.assertEqual(q_after_fail["FAIL_CI"]["status"], "bounced_ci")
            self.assertEqual(q_after_fail["FAIL_CI"]["rolled_back_to"], pre_sha)

            rc_pass, msg_pass = merge_queue.merge_wp(paths, "PASS_CI", ci_runner=lambda *_: 0)
            self.assertEqual(rc_pass, 0, msg=msg_pass)
            self.assertTrue((root / "good.txt").exists())
            merged_sha = _git(["rev-parse", "HEAD"], root)
            self.assertNotEqual(merged_sha, pre_sha)

            q_after_pass = {x["wp"]: x for x in merge_queue.load_queue(paths.queue_file)["items"]}
            self.assertEqual(q_after_pass["PASS_CI"]["status"], "merged")
            self.assertEqual(q_after_pass["PASS_CI"]["merge_sha"], merged_sha)

    def test_merge_conflict_aborts_cleanly_and_bounces(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)

            _git(["checkout", "-b", "wp/conf"], root)
            (root / "README.md").write_text("branch-text\n", encoding="utf-8")
            _git(["add", "README.md"], root)
            _git(["commit", "-m", "feat: branch edit"], root)

            _git(["checkout", "main"], root)
            (root / "README.md").write_text("main-text\n", encoding="utf-8")
            _git(["add", "README.md"], root)
            _git(["commit", "-m", "feat: main edit"], root)
            pre_sha = _git(["rev-parse", "HEAD"], root)

            merge_queue.enqueue_wp(paths, "CONF", "wp/conf")
            rc, msg = merge_queue.merge_wp(paths, "CONF", ci_runner=lambda *_: 0)
            self.assertEqual(rc, 1)
            self.assertIn("merge conflict", msg)
            self.assertEqual(_git(["rev-parse", "HEAD"], root), pre_sha)
            self.assertEqual(_git(["status", "--porcelain"], root), "")
            entry = merge_queue.load_queue(paths.queue_file)["items"][0]
            self.assertEqual(entry["status"], "bounced_conflict")

    def test_create_and_remove_worktree_isolated(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            paths = init_temp_git_repo(root)

            info = merge_queue.create_worktree(paths, "S1_04", slot=3, branch="wp/s1-04-test")
            wt_path = Path(info["worktree"]).resolve()
            self.assertTrue(wt_path.exists())
            self.assertTrue(wt_path.is_relative_to(paths.worktree_root.resolve()))
            self.assertEqual(info["port_range"], "20300-20399")
            self.assertTrue(Path(info["goose_home"]).is_dir())

            merge_queue.enqueue_wp(paths, "S1_04", "wp/s1-04-test")
            wt_removed, q_removed = merge_queue.remove_wp(paths, "S1_04")
            self.assertTrue(wt_removed)
            self.assertTrue(q_removed)
            self.assertFalse(wt_path.exists())
            self.assertEqual(merge_queue.load_queue(paths.queue_file)["items"], [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
