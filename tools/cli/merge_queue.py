#!/usr/bin/env python3
"""LivingWorld-New worktree isolation & merge-queue manager.

Usage:
  python tools/cli/merge_queue.py create <WP> <slot_num> [--base main]
  python tools/cli/merge_queue.py submit <WP> --branch <branch> [--summary "..."]
  python tools/cli/merge_queue.py status
  python tools/cli/merge_queue.py merge <WP> [--dry-run]
  python tools/cli/merge_queue.py remove <WP>
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
QUEUE_FILE = ROOT / ".cache" / "merge_queue.json"
WORKTREE_ROOT = ROOT / ".cache" / "wt_active"
SCRATCH_ROOT = ROOT / ".cache" / "tmp" / "lw"


def load_queue() -> dict:
    if not QUEUE_FILE.exists():
        return {"items": []}
    return json.loads(QUEUE_FILE.read_text(encoding="utf-8"))


def save_queue(data: dict) -> None:
    QUEUE_FILE.parent.mkdir(parents=True, exist_ok=True)
    QUEUE_FILE.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def git(args: list[str], cwd: Path = ROOT, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", *args], cwd=str(cwd), capture_output=True, text=True, check=check)


def cmd_create(args: argparse.Namespace) -> int:
    wp = args.wp
    slot = args.slot
    branch = args.branch or f"wp/{wp.lower()}"
    wt_dir = WORKTREE_ROOT / wp
    goose_home = SCRATCH_ROOT / wp / "goose_home"
    scratch_dir = SCRATCH_ROOT / wp
    port_base = 20000 + 100 * slot

    WORKTREE_ROOT.mkdir(parents=True, exist_ok=True)
    goose_home.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)

    if wt_dir.exists():
        print(f"Worktree already exists: {wt_dir}")
    else:
        existing = git(["branch", "--list", branch], check=False).stdout.strip()
        if existing:
            git(["worktree", "add", str(wt_dir), branch])
        else:
            git(["worktree", "add", "-b", branch, str(wt_dir), args.base])

    info = {
        "wp": wp,
        "branch": branch,
        "worktree": str(wt_dir),
        "goose_home": str(goose_home),
        "scratch_dir": str(scratch_dir),
        "port_base": port_base,
        "port_range": f"{port_base}-{port_base + 99}",
    }
    print(json.dumps(info, indent=2))
    return 0


def cmd_submit(args: argparse.Namespace) -> int:
    q = load_queue()
    now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    items = [x for x in q["items"] if x["wp"] != args.wp]
    items.append(
        {
            "wp": args.wp,
            "branch": args.branch,
            "status": "queued",
            "submitted_at": now,
            "summary": args.summary or "",
        }
    )
    q["items"] = items
    save_queue(q)
    print(f"Queued {args.wp} ({args.branch})")
    return 0


def cmd_status(_: argparse.Namespace) -> int:
    q = load_queue()
    if not q["items"]:
        print("Merge queue is empty.")
        return 0
    for item in q["items"]:
        print(f"- {item['wp']} | {item['branch']} | {item['status']} | {item['submitted_at']} | {item['summary']}")
    return 0


def cmd_merge(args: argparse.Namespace) -> int:
    q = load_queue()
    entry = next((x for x in q["items"] if x["wp"] == args.wp), None)
    if entry is None:
        print(f"WP not found in queue: {args.wp}", file=sys.stderr)
        return 1
    branch = entry["branch"]

    if args.dry_run:
        print(f"[DRY-RUN] Would merge {branch} into main and run tools/cli/run_ci.py")
        return 0

    proc = git(["merge", "--no-ff", branch, "-m", f"chore(merge): integrate {args.wp} ({branch})"], check=False)
    if proc.returncode != 0:
        git(["merge", "--abort"], check=False)
        entry["status"] = "bounced_conflict"
        save_queue(q)
        print(f"BOUNCED {args.wp}: merge conflict\n{proc.stderr}", file=sys.stderr)
        return 1

    ci = subprocess.run([sys.executable, str(ROOT / "tools/cli/run_ci.py")], cwd=str(ROOT))
    if ci.returncode != 0:
        git(["reset", "--hard", "HEAD~1"], check=False)
        entry["status"] = "bounced_ci"
        save_queue(q)
        print(f"BOUNCED {args.wp}: CI failed on main; reverted merge.", file=sys.stderr)
        return 1

    entry["status"] = "merged"
    entry["merged_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    save_queue(q)
    print(f"MERGED {args.wp} ({branch}) into main — CI green.")
    return 0


def cmd_remove(args: argparse.Namespace) -> int:
    wt_dir = WORKTREE_ROOT / args.wp
    if wt_dir.exists():
        git(["worktree", "remove", "--force", str(wt_dir)], check=False)
    q = load_queue()
    q["items"] = [x for x in q["items"] if x["wp"] != args.wp]
    save_queue(q)
    print(f"Removed worktree/queue entry for {args.wp}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="LivingWorld-New merge queue and worktree tool.")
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
    p_submit.set_defaults(func=cmd_submit)

    p_status = sub.add_parser("status")
    p_status.set_defaults(func=cmd_status)

    p_merge = sub.add_parser("merge")
    p_merge.add_argument("wp")
    p_merge.add_argument("--dry-run", action="store_true")
    p_merge.set_defaults(func=cmd_merge)

    p_rm = sub.add_parser("remove")
    p_rm.add_argument("wp")
    p_rm.set_defaults(func=cmd_remove)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
