#!/usr/bin/env python3
"""Deterministic Generated-Index Tool for LivingWorld-New (WP F12).

Scans subsystem directories under `src/` and `tests/` to emit a deterministic,
sorted module/dispatch index manifest (`src/generated_module_index.json` or custom
target) and verifies zero drift in `--check` mode. Eliminates hand-edited hotspot
registration tables across parallel squads.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

INDEXED_SUBSYSTEMS: tuple[str, ...] = (
    "src/core",
    "src/plugin",
    "src/gameplay",
    "src/world",
    "src/entity",
    "src/command",
    "src/protocol",
    "src/server",
    "tests",
)


def scan_subsystem_index(root: Path) -> dict[str, Any]:
    """Deterministically scan all Goose files in indexed subsystems."""
    subsystems: dict[str, list[str]] = {}
    total_files = 0
    for rel in INDEXED_SUBSYSTEMS:
        base = root / rel
        if not base.is_dir():
            subsystems[rel] = []
            continue
        files = sorted(
            p.relative_to(root).as_posix()
            for p in base.rglob("*.goose")
            if p.is_file()
        )
        subsystems[rel] = files
        total_files += len(files)

    canonical = json.dumps(subsystems, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return {
        "schema_version": 1,
        "total_goose_files": total_files,
        "index_sha256": hashlib.sha256(canonical).hexdigest(),
        "subsystems": subsystems,
    }


def render_index_json(index: dict[str, Any]) -> str:
    return json.dumps(index, indent=2, sort_keys=True) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate or verify deterministic subsystem module indexes.")
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[2]), help="Repository root")
    parser.add_argument("--out", default="tools/codegen/generated_module_index.json", help="Relative output path")
    parser.add_argument("--check", action="store_true", help="Verify existing index matches current tree")
    parser.add_argument("--write", action="store_true", help="Write/update the generated index file")
    args = parser.parse_args(argv)

    root = Path(args.root).resolve()
    out_path = (root / args.out).resolve()
    index = scan_subsystem_index(root)
    rendered = render_index_json(index)

    if args.check:
        if not out_path.is_file():
            print(f"FAIL: missing generated index at {out_path}", file=sys.stderr)
            return 1
        existing = out_path.read_text(encoding="utf-8")
        if existing != rendered:
            print(f"FAIL: generated index drift detected in {out_path}; run with --write", file=sys.stderr)
            return 1
        print(f"PASS: generated index up-to-date ({index['total_goose_files']} .goose files, sha256={index['index_sha256'][:12]})")
        return 0

    if args.write or not args.check:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")
        print(f"WROTE: {out_path} ({index['total_goose_files']} .goose files, sha256={index['index_sha256'][:12]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
