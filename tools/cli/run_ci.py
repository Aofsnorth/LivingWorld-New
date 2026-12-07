#!/usr/bin/env python3
"""LivingWorld-New unified CI & pre-merge verification gate (WP F12)."""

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

ROOT = Path(__file__).resolve().parents[2]
OLD_VERSION_PATTERN = re.compile(
    r"(?:2193|26\.50|26\.51|26\.52|26_50|1\.26\.40|1\.26\.50|lw_br2193|v26-B)"
    r"|\b(?:26\.2|1\.26\.20|775|776|944|924)\b"
)
# TinyCC (`goose run`) crash exit codes eligible for native `goose build` fallback:
# negative POSIX signals, SIGABRT (134), SIGBUS (138), SIGSEGV (139),
# and Windows STATUS_ACCESS_VIOLATION (0xC0000005 unsigned / signed).
TINYCC_CRASH_EXIT_CODES: frozenset[int] = frozenset(
    {
        134,
        138,
        139,
        3221225477,
        -1073741819,
    }
)
LINE_CAP_MAX: int = 2000
LINE_CAP_EXTENSIONS: tuple[str, ...] = (".goose", ".c", ".h")
# Generated static C LUTs from tools/codegen/gen_registries.py (never hand-edited).
LINE_CAP_EXEMPT_PREFIXES: tuple[str, ...] = ("src/native/data/",)
PY_TEST_DIRS: tuple[str, ...] = (
    "tools/cli",
    "tools/codegen",
    "tools/difftest",
    "tools/oracle",
)
# Verified passing standalone tests/test_*.goose suites (not imported by tests/run_tests.goose).
# Executed sequentially to prevent any port or scratch-dir collisions.
STANDALONE_GOOSE_TESTS: tuple[str, ...] = (
    "tests/test_area02_bedrock_protocol.goose",
    "tests/test_area03_worldgen.goose",
    "tests/test_area04_block_physics.goose",
    "tests/test_area05_redstone.goose",
    "tests/test_area06_cg1_furnace.goose",
    "tests/test_area06_cg2_enchant.goose",
    "tests/test_area06_cg3_anvil_smithing.goose",
    "tests/test_area06_cg4_brewing.goose",
    "tests/test_area06_cg5_crafting.goose",
    "tests/test_area06_cg678_block_entities.goose",
    "tests/test_area06_cg910_inv_clicks.goose",
    "tests/test_area06_containers.goose",
    "tests/test_area07_it123_enchants_items.goose",
    "tests/test_area07_it456_drops_food.goose",
    "tests/test_area07_it78_projectiles_misc.goose",
    "tests/test_area07_items.goose",
    "tests/test_area08_mobs.goose",
    "tests/test_area09_combat.goose",
    "tests/test_area09_villagers_bosses.goose",
    "tests/test_area10_player.goose",
    "tests/test_area11_commands.goose",
    "tests/test_area12_world_systems.goose",
    "tests/test_area12_ws1_time_weather.goose",
    "tests/test_area12_ws2_portals.goose",
    "tests/test_area12_ws3_light.goose",
    "tests/test_area12_ws4_java_save.goose",
    "tests/test_area12_ws5_bedrock_save.goose",
    "tests/test_area12_ws6_nbt_persistence.goose",
    "tests/test_area12_ws7_hud_border.goose",
    "tests/test_area13_fx1_sounds.goose",
    "tests/test_area13_fx2_particles.goose",
    "tests/test_area13_fx3_anim_meta.goose",
    "tests/test_area13_sounds_hud.goose",
    "tests/test_area14_crossplay.goose",
    "tests/test_bedrock_subchunk_enc.goose",
    "tests/test_boss_summon_event.goose",
    "tests/test_bp11_devices.goose",
    "tests/test_bp12_14_interact.goose",
    "tests/test_bp3_fire.goose",
    "tests/test_bp4_bp5_crops.goose",
    "tests/test_bp6_randomticks.goose",
    "tests/test_bp7_support.goose",
    "tests/test_bp9_bp10_redstone.goose",
    "tests/test_cross_edition_coexistence_e2e.goose",
    "tests/test_datapack_script_pack.goose",
    "tests/test_discovery_sponge_folia.goose",
    "tests/test_door_parity.goose",
    "tests/test_event_bus.goose",
    "tests/test_extension_core.goose",
    "tests/test_fluid_parity.goose",
    "tests/test_m3_m4_ecosystems.goose",
    "tests/test_m5_m6_m7_m8.goose",
    "tests/test_parser_fuzz.goose",
    "tests/test_persistence_telemetry.goose",
    "tests/test_reload_and_resource_pack.goose",
    "tests/test_security_fault_injection.goose",
    "tests/test_server_modes.goose",
    "tests/test_vitals_combat.goose",
    "tests/test_w13_bl01_heightmap_cache.goose",
)


@dataclass(frozen=True)
class StepSpec:
    name: str
    cmd: list[str]
    timeout: int = 300


def default_exe_name(os_name: str | None = None) -> str:
    return "livingworld.exe" if (os_name or os.name) == "nt" else "livingworld"


def resolve_out_bin(
    cwd: Path,
    out_bin_arg: str,
    temp_dir: Path | None = None,
    os_name: str | None = None,
) -> tuple[Path, bool]:
    """Resolve build output binary path.

    When ``out_bin_arg`` is omitted, place the compiled binary inside ``temp_dir``
    so isolated git worktrees are never dirtied by build artifacts.
    """
    if out_bin_arg:
        candidate = Path(out_bin_arg)
        if not candidate.is_absolute():
            candidate = cwd / candidate
        return candidate.resolve(), False
    if temp_dir is None:
        raise ValueError("temp_dir is required when out_bin_arg is empty")
    return (temp_dir / default_exe_name(os_name)).resolve(), True


def discover_py_test_dirs(
    cwd: Path,
    candidate_dirs: tuple[str, ...] = PY_TEST_DIRS,
) -> list[tuple[str, list[Path]]]:
    """Discover all directories under tools/{cli,codegen,difftest,oracle} with test_*.py files."""
    discovered: list[tuple[str, list[Path]]] = []
    for rel_dir in candidate_dirs:
        full_dir = cwd / Path(*rel_dir.split("/"))
        if not full_dir.is_dir():
            continue
        tests = sorted(p for p in full_dir.glob("test_*.py") if p.is_file())
        if tests:
            discovered.append((rel_dir, tests))
    return discovered


def discover_standalone_goose_tests(
    cwd: Path,
    candidates: tuple[str, ...] = STANDALONE_GOOSE_TESTS,
) -> list[str]:
    """Return existing verified standalone tests/test_*.goose suites under cwd."""
    found: list[str] = []
    for rel_path in candidates:
        if (cwd / Path(*rel_path.split("/"))).is_file():
            found.append(rel_path)
    return found


def assemble_standalone_goose_steps(
    cwd: Path,
    check_only: bool = False,
) -> list[StepSpec]:
    """Assemble standalone tests/test_*.goose run or check steps."""
    subcmd = "check" if check_only else "run"
    prefix = "goose_check_standalone" if check_only else "goose_standalone"
    timeout = 90 if check_only else 120
    steps: list[StepSpec] = []
    for rel_path in discover_standalone_goose_tests(cwd):
        stem = Path(rel_path).stem
        steps.append(
            StepSpec(
                f"{prefix}:{stem}",
                ["goose", subcmd, rel_path],
                timeout=timeout,
            )
        )
    return steps


def assemble_py_test_steps(
    cwd: Path,
    python_exe: str | None = None,
) -> list[StepSpec]:
    """Assemble unittest discovery steps across all 4 Python test directories plus standalone fuzz checks."""
    py = python_exe or sys.executable
    steps: list[StepSpec] = []
    for rel_dir, _ in discover_py_test_dirs(cwd):
        full_dir = cwd / Path(*rel_dir.split("/"))
        steps.append(
            StepSpec(
                f"py_tests:{rel_dir}",
                [py, "-m", "unittest", "discover", "-s", str(full_dir), "-p", "test_*.py"],
                timeout=180,
            )
        )
    ipc_fuzz_script = cwd / "tools" / "difftest" / "test_ipc_framing_fuzz.py"
    if ipc_fuzz_script.is_file():
        steps.append(
            StepSpec(
                "py_ipc_framing_fuzz",
                [py, str(ipc_fuzz_script)],
                timeout=60,
            )
        )
    return steps


def assemble_ci_steps(
    cwd: Path,
    out_bin: Path,
    python_exe: str | None = None,
    skip_py_tests: bool = False,
    skip_standalone_tests: bool = False,
    skip_ownership_check: bool = False,
) -> list[StepSpec]:
    """Assemble the ordered list of CI verification commands for a repo or worktree."""
    py = python_exe or sys.executable
    check_deps_script = cwd / "tools" / "cli" / "check_deps.py"
    check_governance_script = cwd / "tools" / "cli" / "check_governance.py"
    steps: list[StepSpec] = [
        StepSpec(
            "goose_format",
            ["goose", "format", "--check", "src", "tests", "tools", "livingworld.goose"],
        ),
        StepSpec("goose_check_main", ["goose", "check", "livingworld.goose"]),
        StepSpec("goose_check_tests", ["goose", "check", "tests/run_tests.goose"]),
        StepSpec(
            "dag_check",
            [py, str(check_deps_script), "--root", str(cwd)],
        ),
        StepSpec(
            "governance_check",
            [py, str(check_governance_script), "--root", str(cwd)],
        ),
    ]
    steps.extend(
        [
            StepSpec("goose_test_suite", ["goose", "run", "tests/run_tests.goose"], timeout=240),
            StepSpec(
                "goose_build",
                ["goose", "build", "-o", str(out_bin), "livingworld.goose"],
                timeout=420,
            ),
        ]
    )

    if not skip_standalone_tests:
        steps.extend(assemble_standalone_goose_steps(cwd, check_only=False))

    gen_indexes_script = cwd / "tools" / "codegen" / "gen_indexes.py"
    gen_indexes_json = cwd / "tools" / "codegen" / "generated_module_index.json"
    if gen_indexes_script.is_file() and gen_indexes_json.is_file():
        steps.append(
            StepSpec("gen_indexes_check", [py, str(gen_indexes_script), "--check"])
        )

    wp_status_script = cwd / "tools" / "cli" / "wp_status.py"
    if not skip_ownership_check and wp_status_script.is_file():
        steps.append(
            StepSpec(
                "ownership_check",
                [py, str(wp_status_script), "--check-ownership"],
            )
        )

    if not skip_py_tests:
        steps.extend(assemble_py_test_steps(cwd, python_exe=py))

    return steps


def is_tinycc_crash_returncode(returncode: int) -> bool:
    """Return True if returncode indicates a TinyCC signal/access-violation crash."""
    return returncode < 0 or returncode in TINYCC_CRASH_EXIT_CODES


def run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
    t0 = time.perf_counter()
    tinycc_fallback = False
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            env=env,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
        ok = proc.returncode == 0
        out = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
        # TinyCC (`goose run`) occasionally crashes on large test files (SIGSEGV/SIGABRT/SIGBUS or
        # Windows access violation). Compile and execute the exact same test natively via `goose build`
        # so real code bugs still fail while TinyCC JIT crashes are verified natively.
        if (
            not ok
            and len(cmd) == 3
            and cmd[0] == "goose"
            and cmd[1] == "run"
            and is_tinycc_crash_returncode(proc.returncode)
        ):
            tinycc_fallback = True
            with tempfile.TemporaryDirectory(prefix="lw_ci_native_") as tmp_dir:
                ext = ".exe" if os.name == "nt" else ""
                native_bin = Path(tmp_dir) / f"test_bin{ext}"
                build_proc = subprocess.run(
                    ["goose", "build", "-o", str(native_bin), cmd[2]],
                    cwd=str(cwd),
                    env=env,
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=timeout,
                )
                if build_proc.returncode == 0:
                    run_proc = subprocess.run(
                        [str(native_bin)],
                        cwd=str(cwd),
                        env=env,
                        capture_output=True,
                        text=True,
                        encoding="utf-8",
                        errors="replace",
                        timeout=timeout,
                    )
                    proc = run_proc
                    ok = run_proc.returncode == 0
                    out = (run_proc.stdout or "") + (
                        ("\n" + run_proc.stderr) if run_proc.stderr else ""
                    )
                else:
                    proc = build_proc
                    ok = False
                    out = (build_proc.stdout or "") + (
                        ("\n" + build_proc.stderr) if build_proc.stderr else ""
                    )
    except subprocess.TimeoutExpired as exc:
        out = f"TIMEOUT after {timeout}s: {exc}"
        res = {
            "name": name,
            "ok": False,
            "returncode": -1,
            "duration_s": round(time.perf_counter() - t0, 3),
            "output_tail": out[-2000:],
        }
        if tinycc_fallback:
            res["tinycc_fallback"] = True
        return res
    except OSError as exc:
        out = f"OSERROR launching {cmd[0] if cmd else ''}: {exc}"
        res = {
            "name": name,
            "ok": False,
            "returncode": -1,
            "duration_s": round(time.perf_counter() - t0, 3),
            "output_tail": out[-2000:],
        }
        if tinycc_fallback:
            res["tinycc_fallback"] = True
        return res
    res = {
        "name": name,
        "ok": ok,
        "returncode": proc.returncode,
        "duration_s": round(time.perf_counter() - t0, 3),
        "output_tail": out.strip()[-2000:],
    }
    if tinycc_fallback:
        res["tinycc_fallback"] = True
    return res


def check_old_versions(cwd: Path) -> dict:
    t0 = time.perf_counter()
    hits: list[str] = []
    for rel in ("src", "livingworld.goose"):
        target = cwd / rel
        if not target.exists():
            continue
        files = [target] if target.is_file() else sorted(target.rglob("*.goose"))
        for f in files:
            try:
                text = f.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            rel_posix = f.relative_to(cwd).as_posix()
            for lineno, line in enumerate(text.splitlines(), 1):
                if OLD_VERSION_PATTERN.search(line):
                    hits.append(f"{rel_posix}:{lineno}: {line.strip()}")
    return {
        "name": "old_version_grep",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "hits": hits,
    }


def check_line_caps(
    cwd: Path,
    max_lines: int = LINE_CAP_MAX,
    extensions: tuple[str, ...] = LINE_CAP_EXTENSIONS,
    exempt_prefixes: tuple[str, ...] = LINE_CAP_EXEMPT_PREFIXES,
) -> dict:
    """Enforce the per-file line cap on hand-written .goose/.c/.h files under src/.

    Generated static C LUTs under ``src/native/data/`` are exempt by default.
    """
    t0 = time.perf_counter()
    src_dir = cwd / "src"
    hits: list[str] = []
    checked_files = 0
    exempt_files = 0
    max_seen_lines = 0
    max_seen_file = ""

    if src_dir.is_dir():
        ext_set = {e.lower() for e in extensions}
        for path in sorted(src_dir.rglob("*")):
            if not path.is_file() or path.suffix.lower() not in ext_set:
                continue
            rel_posix = path.relative_to(cwd).as_posix()
            if any(rel_posix.startswith(prefix) for prefix in exempt_prefixes):
                exempt_files += 1
                continue
            try:
                line_count = len(
                    path.read_text(encoding="utf-8", errors="ignore").splitlines()
                )
            except OSError:
                continue
            checked_files += 1
            if line_count > max_seen_lines:
                max_seen_lines = line_count
                max_seen_file = rel_posix
            if line_count > max_lines:
                hits.append(
                    f"{rel_posix}: {line_count} lines (exceeds {max_lines}-line cap)"
                )

    return {
        "name": "line_cap_check",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "max_lines": max_lines,
        "checked_files": checked_files,
        "exempt_files": exempt_files,
        "max_seen_lines": max_seen_lines,
        "max_seen_file": max_seen_file,
        "hits": hits,
    }


def check_test_registration(cwd: Path) -> dict:
    """Verify every tests/test_*.goose file is wired into run_tests.goose or STANDALONE_GOOSE_TESTS."""
    t0 = time.perf_counter()
    tests_dir = cwd / "tests"
    run_tests_file = tests_dir / "run_tests.goose"
    hits: list[str] = []
    checked_files = 0
    if tests_dir.is_dir() and run_tests_file.is_file():
        try:
            runner_text = run_tests_file.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            runner_text = ""
        imported = {
            f"tests/{m}.goose"
            for m in re.findall(r"^\s*import\s+(test_[A-Za-z0-9_]+)\s*;", runner_text, re.MULTILINE)
        }
        registered = imported | set(STANDALONE_GOOSE_TESTS)
        for path in sorted(tests_dir.glob("test_*.goose")):
            if not path.is_file():
                continue
            checked_files += 1
            rel_posix = path.relative_to(cwd).as_posix()
            if rel_posix not in registered:
                hits.append(
                    f"{rel_posix}: unregistered test suite (import in tests/run_tests.goose or add to STANDALONE_GOOSE_TESTS)"
                )
    return {
        "name": "test_registration_check",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "checked_files": checked_files,
        "hits": hits,
    }


def check_generated_provenance(cwd: Path) -> dict:
    """Verify generated C LUTs under src/native/data/lw_*.c carry provenance headers and no local drive paths."""
    t0 = time.perf_counter()
    data_dir = cwd / "src" / "native" / "data"
    hits: list[str] = []
    checked_files = 0
    drive_path_re = re.compile(r"[A-Za-z]:\\")
    if data_dir.is_dir():
        for path in sorted(data_dir.glob("lw_*.c")):
            if not path.is_file():
                continue
            checked_files += 1
            rel_posix = path.relative_to(cwd).as_posix()
            try:
                head_lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()[:10]
            except OSError:
                continue
            header = "\n".join(head_lines)
            if "auto-generated" not in header.lower() and "generated by" not in header.lower():
                hits.append(f"{rel_posix}: missing generated-file provenance header in top 10 lines")
            if drive_path_re.search(header):
                hits.append(f"{rel_posix}: hardcoded local Windows drive path in provenance header")
    return {
        "name": "generated_provenance_check",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "checked_files": checked_files,
        "hits": hits,
    }


def check_compatibility_matrix_drift(cwd: Path) -> dict:
    """Verify docs/COMPATIBILITY_MATRIX.md is non-empty, free of legacy protocol drift, and covers M0-M10."""
    t0 = time.perf_counter()
    matrix_path = cwd / "docs" / "COMPATIBILITY_MATRIX.md"
    hits: list[str] = []
    checked = False
    if matrix_path.is_file():
        checked = True
        try:
            text = matrix_path.read_text(encoding="utf-8", errors="ignore")
        except OSError as exc:
            hits.append(f"docs/COMPATIBILITY_MATRIX.md: unreadable ({exc})")
            text = ""
        if text and not text.strip():
            hits.append("docs/COMPATIBILITY_MATRIX.md: file is empty")
        elif not text and not hits:
            hits.append("docs/COMPATIBILITY_MATRIX.md: file is empty")
        else:
            for lineno, line in enumerate(text.splitlines(), 1):
                if OLD_VERSION_PATTERN.search(line):
                    hits.append(f"docs/COMPATIBILITY_MATRIX.md:{lineno}: legacy version drift: {line.strip()}")
            for milestone in ("M0", "M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "M9", "M10"):
                if f"**{milestone}**" not in text:
                    hits.append(f"docs/COMPATIBILITY_MATRIX.md: missing milestone row **{milestone}**")
    return {
        "name": "compatibility_matrix_drift_check",
        "ok": len(hits) == 0,
        "returncode": 0 if not hits else 1,
        "duration_s": round(time.perf_counter() - t0, 3),
        "checked": checked,
        "hits": hits,
    }


def run_static_checks(
    cwd: Path,
    max_lines: int = LINE_CAP_MAX,
    allow_line_cap: bool = False,
    allow_old_versions: bool = False,
) -> list[dict]:
    """Run all static repository checks (line caps, stale versions, test registration, provenance, compatibility matrix)."""
    static_steps: list[dict] = []

    line_cap = check_line_caps(cwd, max_lines=max_lines)
    if allow_line_cap:
        line_cap["advisory_only"] = True
    static_steps.append(line_cap)

    old_ver = check_old_versions(cwd)
    if allow_old_versions:
        old_ver["advisory_only"] = True
    static_steps.append(old_ver)

    static_steps.append(check_test_registration(cwd))
    static_steps.append(check_generated_provenance(cwd))
    static_steps.append(check_compatibility_matrix_drift(cwd))
    return static_steps


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run LivingWorld-New CI verification gate.")
    parser.add_argument("--cwd", default=str(ROOT), help="Repo or worktree directory")
    parser.add_argument("--goose-home", default="", help="Isolated GOOSE_HOME directory")
    parser.add_argument(
        "--out-bin",
        default="",
        help="Output binary path for goose build (defaults to a temporary scratch path)",
    )
    parser.add_argument("--skip-py-tests", action="store_true", help="Skip Python unit tests")
    parser.add_argument(
        "--skip-standalone-tests",
        action="store_true",
        help="Skip standalone tests/test_*.goose suites",
    )
    parser.add_argument(
        "--skip-ownership-check",
        action="store_true",
        help="Skip wp_status.py --check-ownership",
    )
    parser.add_argument(
        "--max-lines",
        type=int,
        default=LINE_CAP_MAX,
        help="Maximum line count for hand-written .goose/.c/.h files under src/",
    )
    parser.add_argument(
        "--allow-line-cap",
        action="store_true",
        help="Do not fail on line cap check",
    )
    parser.add_argument(
        "--allow-old-versions",
        action="store_true",
        help="Do not fail on old-version grep",
    )
    only_group = parser.add_mutually_exclusive_group()
    only_group.add_argument(
        "--only-standalone-tests",
        action="store_true",
        help="Run only standalone tests/test_*.goose suites",
    )
    only_group.add_argument(
        "--only-check-standalone-tests",
        action="store_true",
        help="Typecheck (goose check) only standalone tests/test_*.goose suites",
    )
    only_group.add_argument(
        "--only-py-tests",
        action="store_true",
        help="Run only Python unittest discovery across tools/{cli,codegen,difftest,oracle}",
    )
    only_group.add_argument(
        "--only-static-checks",
        action="store_true",
        help="Run only static repository checks (line-cap, stale-version, test-registration, generated-provenance, compatibility-matrix-drift)",
    )
    parser.add_argument("--json", action="store_true", help="Print JSON summary")
    args = parser.parse_args(argv)

    cwd = Path(args.cwd).resolve()
    env = os.environ.copy()
    if args.goose_home:
        goose_home = Path(args.goose_home)
        if not goose_home.is_absolute():
            goose_home = cwd / goose_home
        goose_home = goose_home.resolve()
        goose_home.mkdir(parents=True, exist_ok=True)
        env["GOOSE_HOME"] = str(goose_home)

    subset_mode = (
        args.only_standalone_tests
        or args.only_check_standalone_tests
        or args.only_py_tests
        or args.only_static_checks
    )

    with contextlib.ExitStack() as stack:
        out_bin: Path | None = None
        used_temp_bin = False
        if args.only_standalone_tests:
            step_specs = assemble_standalone_goose_steps(cwd, check_only=False)
        elif args.only_check_standalone_tests:
            step_specs = assemble_standalone_goose_steps(cwd, check_only=True)
        elif args.only_py_tests:
            step_specs = assemble_py_test_steps(cwd, python_exe=sys.executable)
        elif args.only_static_checks:
            step_specs = []
        else:
            temp_dir: Path | None = None
            if not args.out_bin:
                temp_dir = Path(stack.enter_context(tempfile.TemporaryDirectory(prefix="lw_ci_build_")))
            out_bin, used_temp_bin = resolve_out_bin(cwd, args.out_bin, temp_dir=temp_dir)
            out_bin.parent.mkdir(parents=True, exist_ok=True)
            step_specs = assemble_ci_steps(
                cwd=cwd,
                out_bin=out_bin,
                python_exe=sys.executable,
                skip_py_tests=args.skip_py_tests,
                skip_standalone_tests=args.skip_standalone_tests,
                skip_ownership_check=args.skip_ownership_check,
            )

        steps = [
            run_step(spec.name, spec.cmd, cwd, env, timeout=spec.timeout)
            for spec in step_specs
        ]

        if args.only_static_checks or not subset_mode:
            steps.extend(
                run_static_checks(
                    cwd,
                    max_lines=args.max_lines,
                    allow_line_cap=args.allow_line_cap,
                    allow_old_versions=args.allow_old_versions,
                )
            )

    all_ok = bool(steps) and all(s["ok"] or s.get("advisory_only") for s in steps)
    summary = {
        "ok": all_ok,
        "cwd": str(cwd),
        "out_bin": str(out_bin) if out_bin is not None else "",
        "temp_out_bin": used_temp_bin,
        "steps": steps,
    }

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
                else:
                    print(f"  (exited with code {s['returncode']}, no output)")
        print(f"OVERALL: {'PASS' if all_ok else 'FAIL'}")

    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
