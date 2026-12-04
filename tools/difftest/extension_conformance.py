#!/usr/bin/env python3
"""Reproducible CLI conformance harness for LivingWorld server modes & listener isolation.

Tests `livingworld.exe` (or `livingworld`) in isolated temp dirs with ephemeral ports
across `--mode java`, `--mode bedrock`, and `--mode crossplay` (or `--mode all`):
  - java:      Java TCP reachable,   Bedrock UDP unreachable
  - bedrock:   Java TCP unreachable, Bedrock UDP reachable (RakNet Pong 0x1C)
  - crossplay: Java TCP reachable,   Bedrock UDP reachable (RakNet Pong 0x1C)
Verifies clean startup and graceful `stop` shutdown exit code 0, emitting a JSON report.
"""
from __future__ import annotations

import argparse
import json
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

HOST = "127.0.0.1"
RAKNET_ID_UNCONNECTED_PING = 0x01
RAKNET_ID_UNCONNECTED_PONG = 0x1C
RAKNET_MAGIC = bytes([
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
])
MODE_EXPECTATIONS: dict[str, dict[str, bool]] = {
    "java": {"java_tcp": True, "bedrock_udp": False},
    "bedrock": {"java_tcp": False, "bedrock_udp": True},
    "crossplay": {"java_tcp": True, "bedrock_udp": True},
}


def alloc_port(sock_type: int, avoid: set[int] | None = None) -> int:
    avoid = avoid or set()
    for _ in range(32):
        with socket.socket(socket.AF_INET, sock_type) as s:
            s.bind((HOST, 0))
            port = int(s.getsockname()[1])
            if port not in avoid:
                return port
    raise RuntimeError("Failed to allocate distinct ephemeral port")


def probe_tcp(port: int, timeout: float = 0.4) -> bool:
    try:
        with socket.create_connection((HOST, port), timeout=timeout):
            return True
    except OSError:
        return False


def wait_for_tcp(proc: subprocess.Popen[str], port: int, timeout: float) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return False
        if probe_tcp(port, timeout=0.35):
            return True
        time.sleep(0.15)
    return False


def probe_bedrock_udp(port: int, timeout: float = 0.5) -> tuple[bool, str | None]:
    """Send RakNet Unconnected Ping (0x01) and check for Unconnected Pong (0x1C)."""
    pkt = (
        bytes([RAKNET_ID_UNCONNECTED_PING])
        + struct.pack(">q", int(time.time() * 1000))
        + RAKNET_MAGIC
        + struct.pack(">Q", 0x1122334455667788)
    )
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(timeout)
        try:
            sock.sendto(pkt, (HOST, port))
            data, _ = sock.recvfrom(4096)
        except OSError:
            return False, None
    if len(data) > 35 and data[0] == RAKNET_ID_UNCONNECTED_PONG:
        motd_len = struct.unpack(">H", data[33:35])[0]
        return True, data[35 : 35 + motd_len].decode("utf-8", errors="replace")
    return False, None


def wait_for_bedrock_udp(
    proc: subprocess.Popen[str], port: int, timeout: float
) -> tuple[bool, str | None]:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return False, None
        ok, motd = probe_bedrock_udp(port, timeout=0.45)
        if ok:
            return True, motd
        time.sleep(0.15)
    return False, None


def prepare_workdir(mode: str, java_port: int, bedrock_port: int, http_port: int) -> Path:
    work_dir = Path(tempfile.mkdtemp(prefix=f"lw_ext_conf_{mode}_"))
    cfg_dir = work_dir / "config"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    (cfg_dir / "ops.txt").write_text("ConformanceBot\n", encoding="utf-8", newline="\n")
    cfg_yml = "\n".join([
        f"serverName: LivingWorld Conformance ({mode})",
        f"motd: LivingWorld Conformance ({mode})",
        f"serverMode: {mode}",
        "defaultGamemode: 1",
        "ops:",
        "  - ConformanceBot",
        "world:",
        "  type: superflat",
        "  seed: 12345",
        "  persistence: false",
        "  directory: worlds",
        "  difficulty: peaceful",
        "  spawnMobs: false",
        "  dayNightCycle: false",
        "  weatherCycle: false",
        "java:",
        f"  bind: {HOST}",
        f"  port: {java_port}",
        "  onlineMode: false",
        "  maxPlayers: 8",
        "  viewDistance: 4",
        "  simulationDistance: 4",
        "  skinSource: none",
        "bedrock:",
        f"  bind: {HOST}",
        f"  port: {bedrock_port}",
        "  authDisabled: true",
        "  maxPlayers: 8",
        "  viewDistance: 4",
        "resourcePacks:",
        "  autoDiscover: false",
        f"  javaHttpPort: {http_port}",
    ]) + "\n"
    (cfg_dir / "config.yml").write_text(cfg_yml, encoding="utf-8", newline="\n")
    return work_dir


def shutdown_process(proc: subprocess.Popen[str], timeout: float = 8.0) -> tuple[str, int | None, bool]:
    if proc.poll() is not None:
        return "exited_early", int(proc.returncode), False
    try:
        if proc.stdin is not None:
            proc.stdin.write("stop\n")
            proc.stdin.flush()
            proc.stdin.close()
    except OSError:
        pass
    try:
        code = int(proc.wait(timeout=timeout))
        return "stdin_stop", code, (code == 0)
    except subprocess.TimeoutExpired:
        proc.terminate()
        try:
            return "terminate", int(proc.wait(timeout=3.0)), False
        except subprocess.TimeoutExpired:
            proc.kill()
            return "kill", int(proc.wait(timeout=3.0)), False


def run_mode_check(
    lw_bin: Path, mode: str, startup_timeout: float, neg_wait: float, keep_workdir: bool
) -> dict[str, Any]:
    expected = MODE_EXPECTATIONS[mode]
    java_port = alloc_port(socket.SOCK_STREAM)
    http_port = alloc_port(socket.SOCK_STREAM, avoid={java_port})
    bedrock_port = alloc_port(socket.SOCK_DGRAM, avoid={java_port, http_port})
    work_dir = prepare_workdir(mode, java_port, bedrock_port, http_port)
    t0 = time.monotonic()
    errors: list[str] = []
    cmd = [str(lw_bin), "--no-tui", "--config", "config/config.yml", "--mode", mode]
    proc: subprocess.Popen[str] | None = None
    java_ok = bedrock_ok = startup_alive = clean_shutdown = False
    bedrock_motd: str | None = None
    shutdown_method, exit_code, log_tail = "not_started", None, ""

    try:
        proc = subprocess.Popen(
            cmd, cwd=str(work_dir), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
        )
        if expected["java_tcp"]:
            java_ok = wait_for_tcp(proc, java_port, startup_timeout)
        if expected["bedrock_udp"]:
            bedrock_ok, bedrock_motd = wait_for_bedrock_udp(proc, bedrock_port, startup_timeout)
        startup_alive = proc.poll() is None

        if startup_alive and not expected["java_tcp"]:
            time.sleep(min(0.4, neg_wait))
            java_ok = probe_tcp(java_port, timeout=0.4)
        if startup_alive and not expected["bedrock_udp"]:
            deadline = time.monotonic() + neg_wait
            while time.monotonic() < deadline:
                ok, motd = probe_bedrock_udp(bedrock_port, timeout=0.35)
                if ok:
                    bedrock_ok, bedrock_motd = True, motd
                    break
                time.sleep(0.15)

        if not startup_alive:
            errors.append(f"Process exited before readiness checks (code={proc.poll()})")
        if java_ok != expected["java_tcp"]:
            errors.append(f"Java TCP mismatch: expected={expected['java_tcp']} observed={java_ok}")
        if bedrock_ok != expected["bedrock_udp"]:
            errors.append(f"Bedrock UDP mismatch: expected={expected['bedrock_udp']} observed={bedrock_ok}")

        shutdown_method, exit_code, clean_shutdown = shutdown_process(proc)
        if not clean_shutdown:
            errors.append(f"Unclean shutdown: method={shutdown_method} exit_code={exit_code}")
        if proc.stdout is not None:
            log_tail = "\n".join(proc.stdout.read().splitlines()[-20:])
    except Exception as exc:
        errors.append(f"Harness exception: {exc}")
        if proc is not None and proc.poll() is None:
            proc.kill()
            proc.wait(timeout=3.0)
    finally:
        if not keep_workdir:
            shutil.rmtree(work_dir, ignore_errors=True)

    return {
        "mode": mode,
        "pass": not errors,
        "java_port": java_port,
        "bedrock_port": bedrock_port,
        "expected": expected,
        "observed": {
            "startup_alive": startup_alive,
            "java_tcp_reachable": java_ok,
            "bedrock_udp_reachable": bedrock_ok,
            "bedrock_motd": bedrock_motd,
            "shutdown_method": shutdown_method,
            "exit_code": exit_code,
            "clean_shutdown": clean_shutdown,
        },
        "duration_s": round(time.monotonic() - t0, 3),
        "errors": errors,
        "log_tail": log_tail,
    }


REPO_ROOT = Path(__file__).resolve().parents[2]
QUICK_GOOSE_TESTS = (
    "test_server_modes",
    "test_extension_core",
    "test_event_bus",
    "test_m3_m4_ecosystems",
    "test_m5_m6_m7_m8",
    "test_datapack_script_pack",
    "test_persistence_telemetry",
    "test_parser_fuzz",
    "test_security_fault_injection",
    "test_discovery_sponge_folia",
)

SIDECAR_SELF_TESTS = (
    ("sidecar_bukkit_bridge", "tools/hosts/bukkit_bridge/bridge_protocol.py"),
    ("sidecar_multi_runtime", "tools/hosts/multi_runtime_bridge/host_harness.py"),
    ("sidecar_endstone_host", "tools/hosts/endstone_bridge/endstone_host.py"),
    ("sidecar_mod_loader_host", "tools/hosts/mod_loader_bridge/mod_host.py"),
    ("sidecar_bedrock_plugin_host", "tools/hosts/bedrock_plugin_bridge/bedrock_host.py"),
)

EXTENSION_EXAMPLE_VALIDATORS = (
    "examples/extensions/bukkit_sample_plugin/sample_bridge_session.py",
    "examples/extensions/bedrock_sample_addon/validate_sample.py",
    "examples/extensions/java_sample_datapack/validate_datapack.py",
    "examples/extensions/fabric_sample_mod/sample_mod_session.py",
    "examples/extensions/endstone_sample_plugin/sample_endstone_session.py",
    "examples/extensions/sponge_sample_plugin/validate_sponge.py",
    "examples/extensions/forge_sample_mod/sample_forge_session.py",
    "examples/extensions/nukkit_sample_plugin/sample_nukkit_session.py",
    "examples/extensions/pmmp_sample_plugin/sample_pmmp_session.py",
    "examples/extensions/quilt_sample_mod/sample_quilt_session.py",
    "examples/extensions/dragonfly_levilamina_sample/sample_df_ll_session.py",
)


def _make_check(
    name: str, status: str, exit_code: int, duration_s: float, cmd: list[str], tail: str
) -> dict[str, Any]:
    return {
        "name": name, "status": status, "pass": status != "FAIL",
        "exit_code": exit_code, "duration_s": round(duration_s, 3), "cmd": cmd, "output_tail": tail,
    }


def _run_cmd_check(name: str, cmd: list[str], cwd: Path, timeout: float = 60.0) -> dict[str, Any]:
    t0 = time.monotonic()
    try:
        proc = subprocess.run(
            cmd, cwd=str(cwd), capture_output=True, text=True,
            encoding="utf-8", errors="replace", timeout=timeout,
        )
        out = (proc.stdout + "\n" + proc.stderr).strip()
        tail = "\n".join(out.splitlines()[-12:])
        status = "PASS" if proc.returncode == 0 else "FAIL"
        return _make_check(name, status, int(proc.returncode), time.monotonic() - t0, cmd, tail)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return _make_check(name, "FAIL", -1, time.monotonic() - t0, cmd, str(exc))


def _run_c99_ext_bridge_unit(gcc: str | None, repo_root: Path) -> dict[str, Any]:
    """Compile and run tests/c/test_lw_ext_bridge.c in a temp dir so no binary is left in repo."""
    if not gcc:
        return _make_check(
            "c99_ext_bridge_unit", "SKIP", 0, 0.0,
            ["gcc", "-std=c99", "tests/c/test_lw_ext_bridge.c", "src/native/lw_ext_bridge.c"],
            "gcc not found in PATH; skipped cleanly",
        )
    t0 = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="lw_c99_ext_bridge_") as tmpdir:
        exe_name = "test_lw_ext_bridge.exe" if sys.platform == "win32" else "test_lw_ext_bridge"
        out_bin = Path(tmpdir) / exe_name
        compile_cmd = [
            gcc, "-std=c99", "-Wall", "-Wextra", "-Isrc/native",
            "tests/c/test_lw_ext_bridge.c", "src/native/lw_ext_bridge.c", "-o", str(out_bin),
        ]
        comp = _run_cmd_check("c99_ext_bridge_unit", compile_cmd, repo_root)
        if not comp["pass"]:
            comp["duration_s"] = round(time.monotonic() - t0, 3)
            return comp
        run = _run_cmd_check("c99_ext_bridge_unit", [str(out_bin)], repo_root)
        run["duration_s"] = round(time.monotonic() - t0, 3)
        return run


def _run_extension_examples_smoke(repo_root: Path) -> dict[str, Any]:
    """Run all Python example validators sequentially and aggregate into one check."""
    t0 = time.monotonic()
    tails: list[str] = []
    for rel_script in EXTENSION_EXAMPLE_VALIDATORS:
        res = _run_cmd_check("extension_examples_smoke", [sys.executable, rel_script], repo_root)
        if res["output_tail"]:
            tails.append(f"[{rel_script}] {res['output_tail']}")
        if not res["pass"]:
            res["duration_s"] = round(time.monotonic() - t0, 3)
            res["output_tail"] = "\n".join(tails[-12:])
            return res
    return _make_check(
        "extension_examples_smoke", "PASS", 0, time.monotonic() - t0,
        [sys.executable, *EXTENSION_EXAMPLE_VALIDATORS], "\n".join(tails[-12:]),
    )


def run_quick_conformance(repo_root: Path = REPO_ROOT) -> dict[str, Any]:
    """Run fast M1-M10 conformance checks (DAG, Goose check/tests, C99 bridge, sidecars)."""
    t0 = time.monotonic()
    checks: list[dict[str, Any]] = [
        _run_cmd_check("dag_check", [sys.executable, "tools/cli/check_deps.py"], repo_root),
        _run_cmd_check("goose_check_main", ["goose", "check", "livingworld.goose"], repo_root),
    ]
    gcc = shutil.which("gcc")
    if gcc:
        checks.append(_run_cmd_check(
            "c99_ext_bridge",
            [gcc, "-std=c99", "-Wall", "-Wextra", "-fsyntax-only", "src/native/lw_ext_bridge.c"],
            repo_root,
        ))
    else:
        checks.append(_make_check(
            "c99_ext_bridge", "SKIP", 0, 0.0,
            ["gcc", "-std=c99", "-fsyntax-only", "src/native/lw_ext_bridge.c"],
            "gcc not found in PATH; skipped cleanly",
        ))
    checks.append(_run_c99_ext_bridge_unit(gcc, repo_root))
    for test_name in QUICK_GOOSE_TESTS:
        checks.append(_run_cmd_check(test_name, ["goose", "run", f"tests/{test_name}.goose"], repo_root))
    for check_name, script in SIDECAR_SELF_TESTS:
        checks.append(_run_cmd_check(check_name, [sys.executable, script, "--self-test"], repo_root))
    checks.append(_run_extension_examples_smoke(repo_root))

    passed = sum(1 for c in checks if c["status"] == "PASS")
    skipped = sum(1 for c in checks if c["status"] == "SKIP")
    failed = sum(1 for c in checks if c["status"] == "FAIL")
    return {
        "schema_version": 1, "suite": "m1_m9_quick", "repo_root": str(repo_root),
        "overall_pass": failed == 0, "passed": passed, "skipped": skipped, "failed": failed,
        "total": len(checks), "duration_s": round(time.monotonic() - t0, 3), "checks": checks,
    }


def print_quick_summary(report: dict[str, Any]) -> None:
    print("=== LivingWorld M1-M9 Quick Conformance ===")
    for chk in report["checks"]:
        print(f"  [{chk['status']:4s}] {chk['name']:<24s} ({chk['duration_s']:.3f}s)")
        if chk["status"] == "FAIL" and chk["output_tail"]:
            for line in chk["output_tail"].splitlines():
                print(f"         {line}")
    print(
        f"Summary: {report['passed']}/{report['total']} passed, "
        f"{report['skipped']} skipped, {report['failed']} failed in {report['duration_s']:.3f}s"
    )


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="LivingWorld M1-M10 extension & server-mode conformance harness.")
    p.add_argument("--quick", action="store_true", help="Run fast M1-M9 static/unit/sidecar conformance suite.")
    p.add_argument("--lw-bin", default="", help="Path to livingworld executable (required unless --quick).")
    p.add_argument("--mode", choices=("java", "bedrock", "crossplay", "all"), default="all", help="Mode to test.")
    p.add_argument(
        "--json-out", "--out-json", dest="json_out", default="",
        help="Optional path to write the structured JSON pass/fail report.",
    )
    p.add_argument("--startup-timeout", type=float, default=15.0, help="Readiness wait timeout in seconds.")
    p.add_argument("--negative-probe-wait", type=float, default=1.0, help="Disabled-listener probe window in seconds.")
    p.add_argument("--keep-workdir", action="store_true", help="Keep isolated temp workdirs for debugging.")
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.quick:
        report = run_quick_conformance()
        if args.json_out:
            out = Path(args.json_out)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8", newline="\n")
        print_quick_summary(report)
        return 0 if report["overall_pass"] else 1

    if not args.lw_bin:
        print(json.dumps({"overall_pass": False, "error": "--lw-bin is required unless --quick is set"}))
        return 2
    lw_bin = Path(args.lw_bin).resolve()
    if not lw_bin.is_file():
        print(json.dumps({"overall_pass": False, "error": f"Binary not found: {lw_bin}"}))
        return 2
    modes = ["java", "bedrock", "crossplay"] if args.mode == "all" else [args.mode]
    results = [
        run_mode_check(lw_bin, m, args.startup_timeout, args.negative_probe_wait, args.keep_workdir)
        for m in modes
    ]
    passed = sum(1 for r in results if r["pass"])
    report: dict[str, Any] = {
        "schema_version": 1,
        "lw_bin": str(lw_bin),
        "requested_mode": args.mode,
        "overall_pass": passed == len(results),
        "passed_modes": passed,
        "total_modes": len(results),
        "results": results,
    }
    payload = json.dumps(report, indent=2)
    if args.json_out:
        out = Path(args.json_out)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(payload + "\n", encoding="utf-8", newline="\n")
    print(payload)
    return 0 if report["overall_pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
