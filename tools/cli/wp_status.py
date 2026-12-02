#!/usr/bin/env python3
"""LivingWorld-New Work Package & File Ownership Validator.

Usage:
    python -X utf8 tools/cli/wp_status.py --check-ownership
    python -X utf8 tools/cli/wp_status.py --summary
"""

from __future__ import annotations

import argparse
from collections import Counter
from pathlib import Path
import re
import subprocess
import sys

REPO_ROOT = Path(__file__).resolve().parents[2]
OWNERSHIP_DOC = REPO_ROOT / "docs" / "OWNERSHIP.md"
WORK_DIR = REPO_ROOT / "docs" / "work"

OWNERSHIP_ROW_RE = re.compile(
    r"^\|\s*`([^`]+)`\s*\|\s*([^|]+?)\s*\|\s*([^|]+?)\s*\|"
)
YAML_STATUS_RE = re.compile(r"^status\s*:\s*(.+)$", re.MULTILINE | re.IGNORECASE)
MD_STATUS_RE = re.compile(
    r"^\s*[-*]\s*\*{0,2}Status\*{0,2}\s*:?\s*\*{0,2}\s*:?\s*(.+)$",
    re.MULTILINE | re.IGNORECASE,
)


def git_tracked_source_files(repo_root: Path) -> list[str]:
    """Return sorted tracked .goose and .c files under src/ plus livingworld.goose."""
    src_out = subprocess.check_output(
        ["git", "-C", str(repo_root), "ls-files", "src/"],
        text=True,
        encoding="utf-8",
    )
    tracked = [
        line.strip().replace("\\", "/")
        for line in src_out.splitlines()
        if line.strip().endswith((".goose", ".c"))
    ]
    root_out = subprocess.check_output(
        ["git", "-C", str(repo_root), "ls-files", "livingworld.goose"],
        text=True,
        encoding="utf-8",
    )
    for line in root_out.splitlines():
        p = line.strip().replace("\\", "/")
        if p:
            tracked.append(p)
    return sorted(set(tracked))


def parse_ownership_doc(ownership_path: Path) -> tuple[list[tuple[str, str, str]], list[str]]:
    """Parse canonical file-ownership rows from docs/OWNERSHIP.md.

    Returns (entries, empty_owner_paths) where entries are (path, area, wp_owner).
    """
    if not ownership_path.exists():
        return [], []
    entries: list[tuple[str, str, str]] = []
    empty_owners: list[str] = []
    for raw_line in ownership_path.read_text(encoding="utf-8").splitlines():
        m = OWNERSHIP_ROW_RE.match(raw_line.strip())
        if not m:
            continue
        file_path = m.group(1).strip().replace("\\", "/")
        area = m.group(2).strip()
        wp_owner = m.group(3).strip()
        # Only consider source file rows (.goose or .c)
        if not file_path.endswith((".goose", ".c")):
            continue
        if not area or area == "-" or not wp_owner or wp_owner == "-":
            empty_owners.append(file_path)
        entries.append((file_path, area, wp_owner))
    return entries, empty_owners


def check_ownership(repo_root: Path = REPO_ROOT) -> int:
    """Validate docs/OWNERSHIP.md against git ls-files src/ (+ livingworld.goose)."""
    ownership_path = repo_root / "docs" / "OWNERSHIP.md"
    if not ownership_path.exists():
        print(f"FAIL: {ownership_path} does not exist.", file=sys.stderr)
        return 1

    tracked = git_tracked_source_files(repo_root)
    tracked_set = set(tracked)

    entries, empty_owners = parse_ownership_doc(ownership_path)
    counts = Counter(path for path, _, _ in entries)
    mapped_set = set(counts.keys())

    duplicates = sorted(p for p, c in counts.items() if c > 1)
    orphans = sorted(tracked_set - mapped_set)
    stale = sorted(mapped_set - tracked_set)

    area_counts = Counter(area for _, area, _ in entries)

    print("LivingWorld Ownership Check")
    print(f"  Tracked source files (src/**/*.{{goose,c}} + livingworld.goose): {len(tracked)}")
    print(f"  Mapped entries in docs/OWNERSHIP.md:                             {len(entries)}")
    print(f"  Unique mapped files:                                             {len(mapped_set)}")
    print(f"  Orphans:                                                         {len(orphans)}")
    print(f"  Duplicates:                                                      {len(duplicates)}")
    print(f"  Stale (not tracked by git):                                      {len(stale)}")
    print(f"  Missing Area/WP owner:                                           {len(empty_owners)}")
    print("  Breakdown by Area/Squad:")
    for area, cnt in sorted(area_counts.items()):
        print(f"    - {area}: {cnt}")

    failed = False
    if orphans:
        failed = True
        print("\nERROR: Orphan source files not mapped in docs/OWNERSHIP.md:", file=sys.stderr)
        for p in orphans:
            print(f"  - {p}", file=sys.stderr)
    if duplicates:
        failed = True
        print("\nERROR: Duplicate ownership entries in docs/OWNERSHIP.md:", file=sys.stderr)
        for p in duplicates:
            print(f"  - {p} (count={counts[p]})", file=sys.stderr)
    if stale:
        failed = True
        print("\nERROR: Stale entries in docs/OWNERSHIP.md not tracked in git:", file=sys.stderr)
        for p in stale:
            print(f"  - {p}", file=sys.stderr)
    if empty_owners:
        failed = True
        print("\nERROR: Rows with missing Area/WP owner in docs/OWNERSHIP.md:", file=sys.stderr)
        for p in empty_owners:
            print(f"  - {p}", file=sys.stderr)

    if failed:
        print("FAIL: Ownership validation failed.", file=sys.stderr)
        return 1

    print("PASS: 0 orphans, 0 duplicates, 0 stale entries.")
    return 0


def classify_status(raw_status: str | None) -> str:
    """Normalize a raw status string into a canonical bucket."""
    if not raw_status:
        return "unspecified"
    low = raw_status.lower()
    if any(tok in low for tok in ("blocked", "fail", "icr")):
        if "done" in low or "complete" in low or "verified" in low:
            return "done"
        return "blocked"
    if any(tok in low for tok in ("in_progress", "in progress", "wip", "pending", "open")):
        return "in_progress"
    if any(tok in low for tok in ("done", "complete", "pass", "verified", "merged", "closed")):
        return "done"
    if "audit" in low or "read-only" in low:
        return "audit"
    return "other"


def extract_work_doc_status(path: Path) -> tuple[bool, str]:
    """Return (has_front_matter, normalized_status) for a docs/work/*.md file."""
    text = path.read_text(encoding="utf-8", errors="replace")
    has_fm = False
    raw_status: str | None = None

    if text.startswith("---"):
        end_idx = text.find("\n---", 3)
        if end_idx != -1:
            has_fm = True
            fm = text[3:end_idx]
            m = YAML_STATUS_RE.search(fm)
            if m:
                raw_status = m.group(1).strip().strip("\"'`")

    if raw_status is None:
        header = "\n".join(text.splitlines()[:40])
        m = MD_STATUS_RE.search(header)
        if m:
            raw_status = m.group(1).strip().strip("\"'`")

    return has_fm, classify_status(raw_status)


def wave_bucket(stem: str) -> str:
    """Group a WP doc filename stem into a wave/domain prefix."""
    upper = stem.upper()
    for prefix in ("W8-", "W7-", "W6-", "W5-", "W4-", "W3-", "W2-", "W1-", "W0-"):
        if upper.startswith(prefix):
            return prefix.rstrip("-")
    for prefix in ("WG", "BP", "CG", "IT", "MB", "PL", "WS", "FX", "XT", "VER", "PERF", "REL"):
        if re.match(rf"^{prefix}\d+", upper) or upper.startswith(f"{prefix}_") or upper.startswith(f"{prefix}-"):
            return prefix
    return "OTHER"


def summarize_work_docs(repo_root: Path = REPO_ROOT) -> int:
    """Summarize docs/work/*.md status counts."""
    work_dir = repo_root / "docs" / "work"
    if not work_dir.exists():
        print(f"FAIL: {work_dir} does not exist.", file=sys.stderr)
        return 1

    md_files = sorted(work_dir.glob("*.md"))
    status_counts: Counter[str] = Counter()
    wave_counts: Counter[str] = Counter()
    fm_count = 0

    for md in md_files:
        has_fm, status = extract_work_doc_status(md)
        if has_fm:
            fm_count += 1
        status_counts[status] += 1
        wave_counts[wave_bucket(md.stem)] += 1

    print("LivingWorld Work Package Summary (docs/work/*.md)")
    print(f"  Total WP reports:       {len(md_files)}")
    print(f"  With YAML front matter: {fm_count}")
    print("  Status counts:")
    for status in ("done", "in_progress", "blocked", "audit", "other", "unspecified"):
        if status_counts[status]:
            print(f"    - {status}: {status_counts[status]}")
    print("  Wave / prefix counts:")
    for bucket, cnt in sorted(wave_counts.items()):
        print(f"    - {bucket}: {cnt}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Validate docs/OWNERSHIP.md and summarize docs/work/*.md."
    )
    parser.add_argument(
        "--check-ownership",
        action="store_true",
        help="Validate docs/OWNERSHIP.md against git ls-files src/ (+ livingworld.goose).",
    )
    parser.add_argument(
        "--summary",
        action="store_true",
        help="Summarize docs/work/*.md status counts.",
    )
    args = parser.parse_args(argv)

    run_ownership = args.check_ownership or not (args.check_ownership or args.summary)
    run_summary = args.summary or not (args.check_ownership or args.summary)

    rc = 0
    if run_ownership:
        rc = max(rc, check_ownership(REPO_ROOT))
    if run_summary:
        rc = max(rc, summarize_work_docs(REPO_ROOT))
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
