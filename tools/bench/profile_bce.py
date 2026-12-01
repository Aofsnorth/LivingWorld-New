#!/usr/bin/env python3
"""Run and analyze Goose --bce-lines --stacks --stats diagnostics for LivingWorld-New.

Usage:
  python tools/bench/profile_bce.py --entry livingworld.goose --json-out .cache/tmp/PERF-PROF/bce_summary.json
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import json
import os
from pathlib import Path
import re
import subprocess
import sys


BCE_SUMMARY_RE = re.compile(
    r"bce:\s+elided\s+(\d+)/(\d+)\s+index\s+and\s+(\d+)/(\d+)\s+slice\s+checks"
)
BCE_LINE_RE = re.compile(
    r"^bce-line:\s+(.+):(\d+):\s+(\d+)\s+elided,\s+(\d+)\s+kept$"
)
STACK_FN_RE = re.compile(
    r"^fn\s+(.+?):\s+(\d+)\s+own,\s+(\d+)\s+with callees$"
)
STACK_MAIN_RE = re.compile(
    r"^main program:\s+(\d+)\s+data stacks\s+\+\s+(\d+)\s+global stacks\s+=\s+(\d+)\s+regions$"
)
FN_DEF_RE = re.compile(
    r"^\s*(?:export\s+)?(?:checkfree\s+)?(?:inline\s+)?(?:simd\s+)?(?:recursive\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)\b"
)


def normalize_rel(raw_path: str, repo_root: Path) -> str:
    p = raw_path.replace("\\", "/")
    root_norm = str(repo_root.resolve()).replace("\\", "/")
    if p.lower().startswith(root_norm.lower() + "/"):
        return p[len(root_norm) + 1:]
    try:
        return Path(raw_path).resolve().relative_to(repo_root.resolve()).as_posix()
    except ValueError:
        return p


def build_fn_index(file_path: Path) -> list[tuple[int, str]]:
    if not file_path.is_file():
        return []
    fns: list[tuple[int, str]] = []
    for idx, line in enumerate(file_path.read_text(encoding="utf-8", errors="replace").splitlines(), start=1):
        m = FN_DEF_RE.match(line)
        if m:
            fns.append((idx, m.group(1)))
    return fns


def enclosing_fn(fns: list[tuple[int, str]], line_no: int) -> tuple[str, int]:
    chosen = ("<top-level>", 1)
    for start_line, name in fns:
        if start_line <= line_no:
            chosen = (name, start_line)
        else:
            break
    return chosen


def subsystem_of(rel_path: str) -> str:
    parts = rel_path.split("/")
    if len(parts) >= 2 and parts[0] == "src":
        return f"src/{parts[1]}"
    return parts[0]


def is_hot_path(rel_path: str) -> bool:
    return (
        rel_path == "livingworld.goose"
        or rel_path == "src/server/server_loop.goose"
        or rel_path == "src/entity/spatial.goose"
        or rel_path.startswith("src/world/")
        or rel_path.startswith("src/protocol/")
    )


def run_goose_check(entry: str, repo_root: Path, goose_home: str | None) -> tuple[int, str]:
    env = dict(os.environ)
    if goose_home:
        env["GOOSE_HOME"] = goose_home
    proc = subprocess.run(
        ["goose", "check", "--bce-lines", "--stacks", "--stats", entry],
        cwd=str(repo_root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    return proc.returncode, proc.stdout


def analyze(output: str, repo_root: Path) -> dict:
    overall: dict = {}
    bce_lines: list[dict] = []
    stack_fns: list[dict] = []
    stack_summary: dict = {}

    for raw_line in output.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        m = BCE_SUMMARY_RE.search(line)
        if m:
            idx_elided, idx_total, sl_elided, sl_total = map(int, m.groups())
            overall["bce"] = {
                "index_elided": idx_elided,
                "index_total": idx_total,
                "index_kept": idx_total - idx_elided,
                "slice_elided": sl_elided,
                "slice_total": sl_total,
                "slice_kept": sl_total - sl_elided,
                "total_elided": idx_elided + sl_elided,
                "total_checks": idx_total + sl_total,
                "total_kept": (idx_total - idx_elided) + (sl_total - sl_elided),
            }
            continue
        m = BCE_LINE_RE.match(line)
        if m:
            raw_path, line_s, elided_s, kept_s = m.groups()
            rel = normalize_rel(raw_path, repo_root)
            bce_lines.append({
                "file": rel,
                "line": int(line_s),
                "elided": int(elided_s),
                "kept": int(kept_s),
            })
            continue
        m = STACK_FN_RE.match(line)
        if m:
            fn_name, own_s, cal_s = m.groups()
            stack_fns.append({
                "fn": fn_name,
                "own": int(own_s),
                "with_callees": int(cal_s),
            })
            continue
        m = STACK_MAIN_RE.match(line)
        if m:
            ds, gs, reg = map(int, m.groups())
            stack_summary["main_data_stacks"] = ds
            stack_summary["global_stacks"] = gs
            stack_summary["total_regions"] = reg
            continue
        if line.startswith("parsed ok:") or line.startswith("typechecked ok:") or line.startswith("data stacks:"):
            overall.setdefault("compiler_lines", []).append(line)

    fn_cache: dict[str, list[tuple[int, str]]] = {}
    by_file: dict[str, dict] = defaultdict(lambda: {"elided": 0, "kept": 0, "lines": 0, "kept_lines": 0})
    by_subsystem: dict[str, dict] = defaultdict(lambda: {"elided": 0, "kept": 0, "files": set()})
    by_fn: dict[tuple[str, str, int], dict] = defaultdict(
        lambda: {"elided": 0, "kept": 0, "kept_sites": []}
    )

    for entry in bce_lines:
        rel = entry["file"]
        if rel not in fn_cache:
            fn_cache[rel] = build_fn_index(repo_root / rel)
        fn_name, fn_line = enclosing_fn(fn_cache[rel], entry["line"])
        entry["fn"] = fn_name
        entry["fn_line"] = fn_line

        f = by_file[rel]
        f["elided"] += entry["elided"]
        f["kept"] += entry["kept"]
        f["lines"] += 1
        if entry["kept"] > 0:
            f["kept_lines"] += 1

        sub = by_subsystem[subsystem_of(rel)]
        sub["elided"] += entry["elided"]
        sub["kept"] += entry["kept"]
        sub["files"].add(rel)

        fk = by_fn[(rel, fn_name, fn_line)]
        fk["elided"] += entry["elided"]
        fk["kept"] += entry["kept"]
        if entry["kept"] > 0:
            fk["kept_sites"].append({"line": entry["line"], "kept": entry["kept"], "elided": entry["elided"]})

    # Deduplicate stack_fns (specializations appear multiple times; keep max own/with_callees + count)
    dedup_stacks: dict[str, dict] = {}
    for sf in stack_fns:
        cur = dedup_stacks.get(sf["fn"])
        if cur is None:
            dedup_stacks[sf["fn"]] = {"fn": sf["fn"], "own": sf["own"], "with_callees": sf["with_callees"], "specs": 1}
        else:
            cur["own"] = max(cur["own"], sf["own"])
            cur["with_callees"] = max(cur["with_callees"], sf["with_callees"])
            cur["specs"] += 1

    files_ranked = sorted(
        [{"file": k, "hot_path": is_hot_path(k), **v} for k, v in by_file.items()],
        key=lambda x: (-x["kept"], -x["elided"], x["file"]),
    )
    subsystems_ranked = sorted(
        [{"subsystem": k, "elided": v["elided"], "kept": v["kept"], "file_count": len(v["files"])}
         for k, v in by_subsystem.items()],
        key=lambda x: (-x["kept"], -x["elided"]),
    )
    fns_ranked = sorted(
        [{"file": k[0], "fn": k[1], "fn_line": k[2], "hot_path": is_hot_path(k[0]),
          "elided": v["elided"], "kept": v["kept"], "kept_sites": v["kept_sites"]}
         for k, v in by_fn.items()],
        key=lambda x: (-x["kept"], -x["elided"], x["file"], x["fn_line"]),
    )
    stacks_by_own = sorted(dedup_stacks.values(), key=lambda x: (-x["own"], -x["with_callees"], x["fn"]))
    stacks_by_callees = sorted(dedup_stacks.values(), key=lambda x: (-x["with_callees"], -x["own"], x["fn"]))

    return {
        "overall": overall,
        "stack_summary": stack_summary,
        "subsystems": subsystems_ranked,
        "top_files": files_ranked[:40],
        "hot_path_files": [f for f in files_ranked if f["hot_path"]],
        "top_functions_kept": fns_ranked[:50],
        "hot_path_functions_kept": [f for f in fns_ranked if f["hot_path"] and f["kept"] > 0][:50],
        "hot_path_functions_zero_kept": sorted(
            [f for f in fns_ranked if f["hot_path"] and f["kept"] == 0 and f["elided"] >= 4],
            key=lambda x: (-x["elided"], x["file"], x["fn_line"]),
        )[:40],
        "top_stacks_own": stacks_by_own[:30],
        "top_stacks_with_callees": stacks_by_callees[:30],
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Analyze Goose --bce-lines and --stacks output.")
    ap.add_argument("--entry", default="livingworld.goose", help="Goose entrypoint file")
    ap.add_argument("--repo-root", default=".", help="Repository root directory")
    ap.add_argument("--goose-home", default=None, help="Optional GOOSE_HOME override")
    ap.add_argument("--raw-out", default=None, help="Optional path to save raw goose output")
    ap.add_argument("--json-out", default=None, help="Optional path to write JSON analysis")
    args = ap.parse_args()

    repo_root = Path(args.repo_root).resolve()
    rc, output = run_goose_check(args.entry, repo_root, args.goose_home)
    if args.raw_out:
        Path(args.raw_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.raw_out).write_text(output, encoding="utf-8")
    if rc != 0:
        print(f"goose check failed (exit {rc}):\n{output[-2000:]}", file=sys.stderr)
        return rc

    report = analyze(output, repo_root)
    if args.json_out:
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json_out).write_text(json.dumps(report, indent=2), encoding="utf-8")

    bce = report["overall"].get("bce", {})
    print(f"BCE: index {bce.get('index_elided')}/{bce.get('index_total')} elided ({bce.get('index_kept')} kept), "
          f"slice {bce.get('slice_elided')}/{bce.get('slice_total')} elided ({bce.get('slice_kept')} kept), "
          f"total kept={bce.get('total_kept')}")
    ss = report["stack_summary"]
    print(f"Stacks: {ss.get('main_data_stacks')} main + {ss.get('global_stacks')} global = {ss.get('total_regions')} regions")
    print("\nSubsystems by kept checks:")
    for s in report["subsystems"]:
        print(f"  {s['subsystem']:20s} kept={s['kept']:4d}  elided={s['elided']:4d}  files={s['file_count']}")
    print("\nTop 15 hot-path files by kept checks:")
    for f in report["hot_path_files"][:15]:
        print(f"  {f['file']:55s} kept={f['kept']:4d}  elided={f['elided']:4d}")
    print("\nTop 15 hot-path functions by kept checks:")
    for fn in report["hot_path_functions_kept"][:15]:
        print(f"  {fn['file']}:{fn['fn_line']} {fn['fn']:35s} kept={fn['kept']:3d}  elided={fn['elided']:3d}")
    print("\nTop 15 functions by own data stacks:")
    for st in report["top_stacks_own"][:15]:
        print(f"  {st['fn']:55s} own={st['own']:2d}  with_callees={st['with_callees']:2d}  specs={st['specs']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
