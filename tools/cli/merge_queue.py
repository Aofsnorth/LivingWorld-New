#!/usr/bin/env python3
"""LivingWorld-New worktree isolation & merge-queue manager.

Usage:
  python tools/cli/merge_queue.py create <WP> <slot_num> [--base main]
  python tools/cli/merge_queue.py submit <WP> --branch <branch> [--summary "..."]
  python tools/cli/merge_queue.py dequeue <WP>
  python tools/cli/merge_queue.py status [--json]
  python tools/cli/merge_queue.py merge <WP> [--base main] [--dry-run]
  python tools/cli/merge_queue.py remove <WP>
"""

from __future__ import annotations

import argparse
import contextlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterator

ROOT = Path(__file__).resolve().parents[2]
QUEUE_FILE = ROOT / ".cache" / "merge_queue.json"
WORKTREE_ROOT = ROOT / ".cache" / "wt_active"
SCRATCH_ROOT = ROOT / ".cache" / "tmp" / "lw"

WP_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
BRANCH_BAD_RE = re.compile(r"[\s~^:?*\[\]\\]|\.\.|@\{|//|/$|^\.|^-|\.lock$")


@dataclass(frozen=True)
class MergeQueuePaths:
    repo_root: Path
    queue_file: Path
    lock_file: Path
    worktree_root: Path
    scratch_root: Path

    @classmethod
    def from_root(cls, repo_root: Path) -> MergeQueuePaths:
        root = repo_root.resolve()
        cache_dir = root / ".cache"
        return cls(
            repo_root=root,
            queue_file=cache_dir / "merge_queue.json",
            lock_file=cache_dir / "merge_queue.lock",
            worktree_root=cache_dir / "wt_active",
            scratch_root=cache_dir / "tmp" / "lw",
        )


def validate_wp_name(wp: str) -> str:
    if not wp or ".." in wp or "/" in wp or "\\" in wp or not WP_NAME_RE.match(wp):
        raise ValueError(
            f"Invalid WP name {wp!r}: must match {WP_NAME_RE.pattern} with no path traversal"
        )
    return wp


def validate_branch_name(branch: str) -> str:
    if not branch or BRANCH_BAD_RE.search(branch):
        raise ValueError(f"Invalid git branch name: {branch!r}")
    return branch


def ensure_within(target: Path, parent: Path) -> Path:
    parent_resolved = parent.resolve()
    target_resolved = target.resolve()
    if not target_resolved.is_relative_to(parent_resolved) or target_resolved == parent_resolved:
        raise ValueError(f"Path {target_resolved} escapes allowed directory {parent_resolved}")
    return target_resolved


def _pid_is_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    if os.name == "nt":
        try:
            proc = subprocess.run(
                ["tasklist", "/FI", f"PID eq {pid}", "/NH"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=5,
            )
            return str(pid) in (proc.stdout or "")
        except Exception:
            return True
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def _is_lock_stale(lock_path: Path, stale_after_s: float) -> bool:
    try:
        st = lock_path.stat()
    except FileNotFoundError:
        return False
    age = time.time() - st.st_mtime
    if age < stale_after_s:
        return False
    try:
        meta = json.loads(lock_path.read_text(encoding="utf-8"))
        pid = int(meta.get("pid", -1))
        if pid > 0 and _pid_is_alive(pid):
            return False
    except Exception:
        pass
    return True


@contextlib.contextmanager
def queue_lock(
    lock_path: Path,
    timeout_s: float = 30.0,
    poll_interval_s: float = 0.05,
    stale_after_s: float = 300.0,
) -> Iterator[None]:
    """Cross-platform advisory file lock using atomic O_CREAT | O_EXCL lockfile creation."""
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    deadline = time.monotonic() + timeout_s
    acquired = False

    while True:
        try:
            fd = os.open(str(lock_path), os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            try:
                payload = json.dumps({"pid": os.getpid(), "acquired_at": time.time()}) + "\n"
                os.write(fd, payload.encode("utf-8"))
                os.fsync(fd)
            finally:
                os.close(fd)
            acquired = True
            break
        except FileExistsError:
            if _is_lock_stale(lock_path, stale_after_s):
                try:
                    lock_path.unlink()
                    continue
                except FileNotFoundError:
                    continue
                except OSError:
                    pass
            if time.monotonic() >= deadline:
                raise TimeoutError(f"Timed out waiting for merge queue lock: {lock_path}")
            time.sleep(poll_interval_s)

    try:
        yield
    finally:
        if acquired:
            try:
                lock_path.unlink()
            except FileNotFoundError:
                pass


def load_queue(queue_file: Path = QUEUE_FILE) -> dict:
    if not queue_file.exists():
        return {"version": 1, "items": []}
    raw = queue_file.read_text(encoding="utf-8")
    if not raw.strip():
        return {"version": 1, "items": []}
    data = json.loads(raw)
    if not isinstance(data, dict) or not isinstance(data.get("items"), list):
        raise ValueError(f"Malformed merge queue state in {queue_file}: expected object with 'items' list")
    data.setdefault("version", 1)
    return data


def save_queue(data: dict, queue_file: Path = QUEUE_FILE) -> None:
    """Atomically persist queue state via same-directory temp file + fsync + os.replace."""
    queue_file.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(data, indent=2) + "\n"
    fd, tmp_name = tempfile.mkstemp(
        prefix=".merge_queue_",
        suffix=".tmp",
        dir=str(queue_file.parent),
    )
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(payload)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(str(tmp_path), str(queue_file))
    except BaseException:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def git(args: list[str], cwd: Path = ROOT, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=check,
    )


def current_branch(cwd: Path) -> str:
    proc = git(["rev-parse", "--abbrev-ref", "HEAD"], cwd=cwd, check=False)
    if proc.returncode != 0:
        return ""
    return proc.stdout.strip()


def is_clean_worktree(cwd: Path) -> tuple[bool, str]:
    proc = git(["status", "--porcelain"], cwd=cwd, check=False)
    if proc.returncode != 0:
        return False, proc.stderr.strip() or "git status failed"
    output = proc.stdout.strip()
    return (len(output) == 0), output


def branch_exists(cwd: Path, branch: str) -> bool:
    proc = git(["rev-parse", "--verify", "--quiet", f"refs/heads/{branch}"], cwd=cwd, check=False)
    return proc.returncode == 0


def registered_worktrees(cwd: Path) -> set[Path]:
    proc = git(["worktree", "list", "--porcelain"], cwd=cwd, check=False)
    if proc.returncode != 0:
        return set()
    paths: set[Path] = set()
    for line in proc.stdout.splitlines():
        if line.startswith("worktree "):
            raw = line[len("worktree ") :].strip()
            if raw:
                paths.add(Path(raw).resolve())
    return paths


def check_merge_clean(cwd: Path, base_ref: str, branch: str) -> tuple[bool, str]:
    """Read-only merge conflict check using git merge-tree --write-tree (Git >= 2.38)."""
    proc = git(["merge-tree", "--write-tree", base_ref, branch], cwd=cwd, check=False)
    if proc.returncode == 0:
        return True, proc.stdout.strip()
    detail = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    return False, detail


def _default_ci_runner(repo_root: Path, wp: str, goose_home: Path) -> int:
    ci_script = repo_root / "tools" / "cli" / "run_ci.py"
    env = os.environ.copy()
    goose_home.mkdir(parents=True, exist_ok=True)
    env["GOOSE_HOME"] = str(goose_home)
    proc = subprocess.run(
        [
            sys.executable,
            str(ci_script),
            "--cwd",
            str(repo_root),
            "--goose-home",
            str(goose_home),
        ],
        cwd=str(repo_root),
        env=env,
    )
    return proc.returncode


def create_worktree(
    paths: MergeQueuePaths,
    wp: str,
    slot: int,
    branch: str = "",
    base: str = "main",
) -> dict:
    validate_wp_name(wp)
    if slot < 0:
        raise ValueError(f"Slot number must be >= 0, got {slot}")
    branch_name = validate_branch_name(branch or f"wp/{wp.lower()}")
    validate_branch_name(base)

    wt_dir = ensure_within(paths.worktree_root / wp, paths.worktree_root)
    scratch_dir = ensure_within(paths.scratch_root / wp, paths.scratch_root)
    goose_home = scratch_dir / "goose_home"
    port_base = 20000 + 100 * slot

    paths.worktree_root.mkdir(parents=True, exist_ok=True)
    goose_home.mkdir(parents=True, exist_ok=True)

    created = False
    if not wt_dir.exists():
        if branch_exists(paths.repo_root, branch_name):
            git(["worktree", "add", str(wt_dir), branch_name], cwd=paths.repo_root)
        else:
            git(["worktree", "add", "-b", branch_name, str(wt_dir), base], cwd=paths.repo_root)
        created = True

    return {
        "wp": wp,
        "branch": branch_name,
        "worktree": str(wt_dir),
        "goose_home": str(goose_home),
        "scratch_dir": str(scratch_dir),
        "port_base": port_base,
        "port_range": f"{port_base}-{port_base + 99}",
        "created": created,
    }


def enqueue_wp(
    paths: MergeQueuePaths,
    wp: str,
    branch: str,
    summary: str = "",
    verify_branch: bool = True,
) -> dict:
    validate_wp_name(wp)
    validate_branch_name(branch)
    if verify_branch and not branch_exists(paths.repo_root, branch):
        raise ValueError(f"Branch does not exist in {paths.repo_root}: {branch}")

    with queue_lock(paths.lock_file):
        q = load_queue(paths.queue_file)
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        items = [x for x in q["items"] if x.get("wp") != wp]
        entry = {
            "wp": wp,
            "branch": branch,
            "status": "queued",
            "submitted_at": now,
            "summary": summary or "",
        }
        items.append(entry)
        q["items"] = items
        save_queue(q, paths.queue_file)
        return entry


def dequeue_wp(paths: MergeQueuePaths, wp: str) -> bool:
    validate_wp_name(wp)
    with queue_lock(paths.lock_file):
        q = load_queue(paths.queue_file)
        before = len(q["items"])
        q["items"] = [x for x in q["items"] if x.get("wp") != wp]
        removed = len(q["items"]) < before
        if removed:
            save_queue(q, paths.queue_file)
        return removed


def merge_wp(
    paths: MergeQueuePaths,
    wp: str,
    base: str = "main",
    dry_run: bool = False,
    ci_runner: Callable[[Path, str, Path], int] | None = None,
) -> tuple[int, str]:
    validate_wp_name(wp)
    validate_branch_name(base)

    with queue_lock(paths.lock_file):
        q = load_queue(paths.queue_file)
        entry = next((x for x in q["items"] if x.get("wp") == wp), None)
        if entry is None:
            return 1, f"WP not found in queue: {wp}"

        branch = validate_branch_name(entry["branch"])
        if not branch_exists(paths.repo_root, branch):
            return 1, f"Queued branch does not exist: {branch}"

        cur = current_branch(paths.repo_root)
        if cur != base:
            return 1, f"Refusing merge: repo is on branch {cur!r}, expected {base!r}"

        clean, dirty_out = is_clean_worktree(paths.repo_root)
        if not clean:
            return 1, f"Refusing merge: working tree is dirty:\n{dirty_out}"

        if dry_run:
            ok_merge, detail = check_merge_clean(paths.repo_root, "HEAD", branch)
            if not ok_merge:
                return 1, f"[DRY-RUN] CONFLICT merging {branch} into {base}:\n{detail}"
            return (
                0,
                f"[DRY-RUN] Validated clean merge of {branch} into {base} (would run tools/cli/run_ci.py)",
            )

        pre_merge_sha = git(["rev-parse", "HEAD"], cwd=paths.repo_root).stdout.strip()
        proc = git(
            ["merge", "--no-ff", branch, "-m", f"chore(merge): integrate {wp} ({branch})"],
            cwd=paths.repo_root,
            check=False,
        )
        if proc.returncode != 0:
            git(["merge", "--abort"], cwd=paths.repo_root, check=False)
            entry["status"] = "bounced_conflict"
            entry["bounced_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
            save_queue(q, paths.queue_file)
            return 1, f"BOUNCED {wp}: merge conflict\n{proc.stderr.strip()}"

        goose_home = ensure_within(paths.scratch_root / wp, paths.scratch_root) / "goose_home"
        runner = ci_runner or _default_ci_runner
        try:
            ci_rc = runner(paths.repo_root, wp, goose_home)
        except Exception as exc:
            ci_rc = 1
            ci_err = f" ({exc})"
        else:
            ci_err = ""

        if ci_rc != 0:
            git(["reset", "--hard", pre_merge_sha], cwd=paths.repo_root, check=False)
            entry["status"] = "bounced_ci"
            entry["bounced_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
            entry["rolled_back_to"] = pre_merge_sha
            save_queue(q, paths.queue_file)
            return 1, f"BOUNCED {wp}: CI failed on {base}{ci_err}; rolled back to {pre_merge_sha}."

        merge_sha = git(["rev-parse", "HEAD"], cwd=paths.repo_root).stdout.strip()
        entry["status"] = "merged"
        entry["merged_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        entry["merge_sha"] = merge_sha
        save_queue(q, paths.queue_file)
        return 0, f"MERGED {wp} ({branch}) into {base} @ {merge_sha[:8]} — CI green."


def remove_wp(paths: MergeQueuePaths, wp: str) -> tuple[bool, bool]:
    """Safely remove a managed worktree (strictly inside worktree_root) and its queue entry."""
    validate_wp_name(wp)
    wt_dir = ensure_within(paths.worktree_root / wp, paths.worktree_root)
    wt_removed = False
    if wt_dir.exists():
        known = registered_worktrees(paths.repo_root)
        if wt_dir in known:
            proc = git(["worktree", "remove", "--force", str(wt_dir)], cwd=paths.repo_root, check=False)
            wt_removed = proc.returncode == 0
    q_removed = dequeue_wp(paths, wp)
    return wt_removed, q_removed


def cmd_create(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        info = create_worktree(paths, args.wp, args.slot, branch=args.branch, base=args.base)
    except (ValueError, subprocess.CalledProcessError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(info, indent=2))
    return 0


def cmd_submit(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        entry = enqueue_wp(
            paths,
            args.wp,
            args.branch,
            summary=args.summary,
            verify_branch=not args.no_verify_branch,
        )
    except (ValueError, TimeoutError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print(f"Queued {entry['wp']} ({entry['branch']})")
    return 0


def cmd_dequeue(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        removed = dequeue_wp(paths, args.wp)
    except (ValueError, TimeoutError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    if not removed:
        print(f"WP not found in queue: {args.wp}", file=sys.stderr)
        return 1
    print(f"Dequeued {args.wp}")
    return 0


def cmd_status(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        q = load_queue(paths.queue_file)
    except (ValueError, json.JSONDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    if args.json:
        print(json.dumps(q, indent=2))
        return 0
    if not q["items"]:
        print("Merge queue is empty.")
        return 0
    for item in q["items"]:
        print(
            f"- {item['wp']} | {item['branch']} | {item['status']} | "
            f"{item['submitted_at']} | {item['summary']}"
        )
    return 0


def cmd_merge(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        rc, msg = merge_wp(paths, args.wp, base=args.base, dry_run=args.dry_run)
    except (ValueError, TimeoutError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    stream = sys.stdout if rc == 0 else sys.stderr
    print(msg, file=stream)
    return rc


def cmd_remove(args: argparse.Namespace, paths: MergeQueuePaths) -> int:
    try:
        wt_removed, q_removed = remove_wp(paths, args.wp)
    except (ValueError, TimeoutError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print(
        f"Removed for {args.wp} (worktree_removed={wt_removed}, queue_removed={q_removed})"
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="LivingWorld-New merge queue and worktree tool.")
    parser.add_argument(
        "--repo-root",
        default=str(ROOT),
        help="Target repository root (defaults to script repository root)",
    )
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_create = sub.add_parser("create")
    p_create.add_argument("wp")
    p_create.add_argument("slot", type=int)
    p_create.add_argument("--branch", default="")
    p_create.add_argument("--base", default="main")
    p_create.set_defaults(func=cmd_create)

    p_submit = sub.add_parser("submit")
    p_submit.add_argument("wp")
    p_submit.add_argument("--branch", required=True)
    p_submit.add_argument("--summary", default="")
    p_submit.add_argument(
        "--no-verify-branch",
        action="store_true",
        help="Skip verifying that --branch exists in local git refs",
    )
    p_submit.set_defaults(func=cmd_submit)

    p_dequeue = sub.add_parser("dequeue")
    p_dequeue.add_argument("wp")
    p_dequeue.set_defaults(func=cmd_dequeue)

    p_status = sub.add_parser("status")
    p_status.add_argument("--json", action="store_true")
    p_status.set_defaults(func=cmd_status)

    p_merge = sub.add_parser("merge")
    p_merge.add_argument("wp")
    p_merge.add_argument("--base", default="main")
    p_merge.add_argument("--dry-run", action="store_true")
    p_merge.set_defaults(func=cmd_merge)

    p_rm = sub.add_parser("remove")
    p_rm.add_argument("wp")
    p_rm.set_defaults(func=cmd_remove)

    args = parser.parse_args(argv)
    paths = MergeQueuePaths.from_root(Path(args.repo_root))
    return args.func(args, paths)


if __name__ == "__main__":
    raise SystemExit(main())
