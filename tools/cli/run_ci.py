#!/usr/bin/env python3
"""LivingWorld-New unified CI & pre-merge verification gate (WP F12 — ICR-MQ-01 fixed)."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OLD_VERSION_PATTERN = re.compile(
    r"(?:2193|26\.50|26\.51|26\.52|26_50|1\.26\.40|1\.26\.50|lw_br2193|v26-B)"
)
PY_TEST_DIRS: tuple[str, ...] = (
    "tools/cli",
    "tools/codegen",
    "tools/difftest",
    "tools/oracle",
)


def run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
    t0 = time.perf_counter()
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        ok = proc.returncode == 0
        out = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
    except subprocess.TimeoutExpired as exc:
        out = f"TIMEOUT after {timeout}s: {exc}"
        return {
            "name": name,
            "ok": False,
            "returncode": -1,
            "duration_s": round(time.perf_counter() - t0, 3),
            "output_tail": out[-2000:],
        }
    return {
        "name": name,
        "ok": ok,
        "returncode": proc.returncode,
        "duration_s": round(time.perf_counter() - t0, 3),
        "output_tail": out.strip()[-2000:],
    }


def check_old_versions(cwd: Path) -> dict:
    t0 = time.perf_counter()
    hits: list[str] = []
    for rel in ("src", "livingworld.goose"):
        target = cwd / rel
        files = [target] if target.is_file() else sorted(target.rglob("*.goose"))
        for f in files:
            try:
                text = f.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            for lineno, line in enumerate(text.splitlines(), 1):
                if OLD_VERSION_PATTERN.search(line):
                    hits.append(f"{f.relative_to(cwd)}:{lineno}: {line.strip()}")
    return {
        "name": "old_version_grep",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "hits": hits,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Run LivingWorld-New CI verification gate.")
    parser.add_argument("--cwd", default=str(ROOT), help="Repo or worktree directory")
    parser.add_argument("--goose-home", default="", help="Isolated GOOSE_HOME directory")
    parser.add_argument("--out-bin", default="", help="Output binary path for goose build")
    parser.add_argument("--skip-py-tests", action="store_true", help="Skip Python unit tests")
    parser.add_argument("--allow-old-versions", action="store_true", help="Do not fail on old-version grep")
    parser.add_argument("--json", action="store_true", help="Print JSON summary")
    args = parser.parse_args()

    cwd = Path(args.cwd).resolve()
    env = os.environ.copy()
    if args.goose_home:
        env["GOOSE_HOME"] = args.goose_home
        Path(args.goose_home).mkdir(parents=True, exist_ok=True)

    exe_name = "livingworld.exe" if os.name == "nt" else "livingworld"
    out_bin = args.out_bin or str(cwd / exe_name)

    steps = [
        run_step("goose_format", ["goose", "format", "--check", "src", "tests", "tools", "livingworld.goose"], cwd, env),
        run_step("goose_check_main", ["goose", "check", "livingworld.goose"], cwd, env),
        run_step("goose_check_tests", ["goose", "check", "tests/run_tests.goose"], cwd, env),
        run_step("dag_check", [sys.executable, "tools/cli/check_deps.py"], cwd, env),
        run_step("goose_test_suite", ["goose", "run", "tests/run_tests.goose"], cwd, env, timeout=240),
        run_step("goose_build", ["goose", "build", "-o", out_bin, "livingworld.goose"], cwd, env, timeout=240),
    ]

    if (cwd / "tools/codegen/gen_indexes.py").is_file() and (cwd / "tools/codegen/generated_module_index.json").is_file():
        steps.append(
            run_step("gen_indexes_check", [sys.executable, "tools/codegen/gen_indexes.py", "--check"], cwd, env)
        )

    if not args.skip_py_tests:
        for test_dir in PY_TEST_DIRS:
            full_dir = cwd / test_dir
            if full_dir.is_dir() and list(full_dir.glob("test_*.py")):
                steps.append(
                    run_step(
                        f"py_tests:{test_dir}",
                        [sys.executable, "-m", "unittest", "discover", "-s", test_dir, "-p", "test_*.py"],
                        cwd,
                        env,
                        timeout=180,
                    )
                )

    old_ver = check_old_versions(cwd)
    if args.allow_old_versions:
        old_ver["advisory_only"] = True
    steps.append(old_ver)

    all_ok = all(s["ok"] or s.get("advisory_only") for s in steps)
    summary = {"ok": all_ok, "cwd": str(cwd), "steps": steps}

    if args.json:
        print(json.dumps(summary, indent=2))
    else:
        for s in steps:
            tag = "PASS" if s["ok"] else ("WARN" if s.get("advisory_only") else "FAIL")
            print(f"[{tag}] {s['name']} ({s['duration_s']}s)")
            if not s["ok"]:
                if "hits" in s:
                    for h in s["hits"][:20]:
                        print(f"  {h}")
                elif s.get("output_tail"):
                    print(s["output_tail"])
        print(f"OVERALL: {'PASS' if all_ok else 'FAIL'}")

    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
