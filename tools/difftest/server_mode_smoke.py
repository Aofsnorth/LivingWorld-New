#!/usr/bin/env python3
"""Live binary 3-mode (+ invalid fail-closed) smoke test for LivingWorld.

Launches `livingworld.exe` in isolated temp working directories with non-colliding
ephemeral ports for:
  1. --mode invalid   -> fail-closed immediate abort (no listeners started)
  2. --mode java      -> Java TCP listener active, Bedrock UDP listener disabled
  3. --mode bedrock   -> Bedrock UDP listener active, Java TCP listener disabled
  4. --mode crossplay -> both Java TCP and Bedrock UDP listeners active
"""
from __future__ import annotations

import argparse
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOST = "127.0.0.1"
RAKNET_PING = 0x01
RAKNET_PONG = 0x1C
RAKNET_MAGIC = bytes([
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
])


def alloc_port(sock_type: int, avoid: set[int] | None = None) -> int:
    avoid = avoid or set()
    for _ in range(32):
        with socket.socket(socket.AF_INET, sock_type) as s:
            s.bind((HOST, 0))
            port = int(s.getsockname()[1])
            if port not in avoid:
                return port
    raise RuntimeError("Unable to allocate distinct ephemeral port")


def probe_tcp(port: int, timeout: float = 0.35) -> bool:
    try:
        with socket.create_connection((HOST, port), timeout=timeout):
            return True
    except OSError:
        return False


def wait_tcp(proc: subprocess.Popen[str], port: int, timeout: float) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return False
        if probe_tcp(port):
            return True
        time.sleep(0.15)
    return False


def probe_bedrock_udp(port: int, timeout: float = 0.45) -> bool:
    pkt = (
        bytes([RAKNET_PING])
        + struct.pack(">q", int(time.time() * 1000))
        + RAKNET_MAGIC
        + struct.pack(">Q", 0x1122334455667788)
    )
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(timeout)
        try:
            sock.sendto(pkt, (HOST, port))
            data, _ = sock.recvfrom(4096)
            return len(data) > 35 and data[0] == RAKNET_PONG
        except OSError:
            return False


def wait_bedrock_udp(proc: subprocess.Popen[str], port: int, timeout: float) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return False
        if probe_bedrock_udp(port):
            return True
        time.sleep(0.15)
    return False


def make_workdir(tag: str, java_port: int, bedrock_port: int, http_port: int) -> Path:
    wd = Path(tempfile.mkdtemp(prefix=f"lw_mode_smoke_{tag}_"))
    cfg = wd / "config"
    cfg.mkdir(parents=True, exist_ok=True)
    (cfg / "ops.txt").write_text("SmokeOp\n", encoding="utf-8", newline="\n")
    yml = "\n".join([
        f"serverName: LivingWorld Smoke ({tag})",
        f"motd: LivingWorld Smoke ({tag})",
        "serverMode: crossplay",
        "defaultGamemode: 1",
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
        "  maxPlayers: 4",
        "  viewDistance: 4",
        "  simulationDistance: 4",
        "  skinSource: none",
        "bedrock:",
        f"  bind: {HOST}",
        f"  port: {bedrock_port}",
        "  authDisabled: true",
        "  maxPlayers: 4",
        "  viewDistance: 4",
        "resourcePacks:",
        "  autoDiscover: false",
        f"  javaHttpPort: {http_port}",
    ]) + "\n"
    (cfg / "config.yml").write_text(yml, encoding="utf-8", newline="\n")
    return wd


def stop_cleanly(proc: subprocess.Popen[str], timeout: float = 8.0) -> tuple[str, int]:
    if proc.poll() is not None:
        return "already_exited", int(proc.returncode)
    try:
        if proc.stdin is not None:
            proc.stdin.write("stop\n")
            proc.stdin.flush()
            proc.stdin.close()
    except OSError:
        pass
    try:
        return "stdin_stop", int(proc.wait(timeout=timeout))
    except subprocess.TimeoutExpired:
        proc.terminate()
        try:
            return "terminate", int(proc.wait(timeout=3.0))
        except subprocess.TimeoutExpired:
            proc.kill()
            return "kill", int(proc.wait(timeout=3.0))


def test_invalid_mode(lw_bin: Path) -> tuple[bool, str]:
    jp = alloc_port(socket.SOCK_STREAM)
    hp = alloc_port(socket.SOCK_STREAM, {jp})
    bp = alloc_port(socket.SOCK_DGRAM, {jp, hp})
    wd = make_workdir("invalid", jp, bp, hp)
    try:
        res = subprocess.run(
            [str(lw_bin), "--no-tui", "--config", "config/config.yml", "--mode", "invalid"],
            cwd=str(wd), capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=8.0,
        )
        out = (res.stdout or "") + (res.stderr or "")
        err_logged = "invalid --mode value" in out
        no_listeners = (not probe_tcp(jp, 0.2)) and (not probe_bedrock_udp(bp, 0.2))
        passed = (res.returncode != 0) and err_logged and no_listeners
        detail = f"rc={res.returncode} err_logged={err_logged} no_listeners={no_listeners}"
        return passed, detail
    except subprocess.TimeoutExpired:
        return False, "timed out waiting for invalid --mode exit"
    finally:
        shutil.rmtree(wd, ignore_errors=True)


def test_valid_mode(
    lw_bin: Path, mode: str, expect_java: bool, expect_bedrock: bool, timeout: float
) -> tuple[bool, str]:
    jp = alloc_port(socket.SOCK_STREAM)
    hp = alloc_port(socket.SOCK_STREAM, {jp})
    bp = alloc_port(socket.SOCK_DGRAM, {jp, hp})
    wd = make_workdir(mode, jp, bp, hp)
    proc: subprocess.Popen[str] | None = None
    try:
        proc = subprocess.Popen(
            [str(lw_bin), "--no-tui", "--config", "config/config.yml", "--mode", mode],
            cwd=str(wd), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
        )
        java_ok = wait_tcp(proc, jp, timeout) if expect_java else False
        bedrock_ok = wait_bedrock_udp(proc, bp, timeout) if expect_bedrock else False
        if not expect_java:
            time.sleep(0.3)
            java_ok = probe_tcp(jp, 0.35)
        if not expect_bedrock:
            time.sleep(0.3)
            bedrock_ok = probe_bedrock_udp(bp, 0.45)
        alive = proc.poll() is None
        how, rc = stop_cleanly(proc)
        passed = alive and (java_ok == expect_java) and (bedrock_ok == expect_bedrock) and (rc == 0)
        detail = (
            f"java_tcp={java_ok}(exp={expect_java}) bedrock_udp={bedrock_ok}(exp={expect_bedrock}) "
            f"shutdown={how} rc={rc}"
        )
        return passed, detail
    finally:
        if proc is not None and proc.poll() is None:
            proc.kill()
            proc.wait(timeout=3.0)
        shutil.rmtree(wd, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser(description="LivingWorld live binary 3-mode smoke test")
    ap.add_argument("--lw-bin", default="D:/LivingWorld-New/livingworld.exe", help="Path to livingworld binary")
    ap.add_argument("--timeout", type=float, default=12.0, help="Startup detection timeout in seconds")
    args = ap.parse_args()

    lw_bin = Path(args.lw_bin).resolve()
    if not lw_bin.is_file():
        print(f"[FAIL] binary not found: {lw_bin}")
        return 2

    cases = [
        ("mode_invalid", lambda: test_invalid_mode(lw_bin)),
        ("mode_java", lambda: test_valid_mode(lw_bin, "java", True, False, args.timeout)),
        ("mode_bedrock", lambda: test_valid_mode(lw_bin, "bedrock", False, True, args.timeout)),
        ("mode_crossplay", lambda: test_valid_mode(lw_bin, "crossplay", True, True, args.timeout)),
    ]
    passed_count = 0
    for name, fn in cases:
        ok, detail = fn()
        status = "PASS" if ok else "FAIL"
        if ok:
            passed_count += 1
        print(f"[{status}] {name}: {detail}")

    total = len(cases)
    overall = "PASS" if passed_count == total else "FAIL"
    print(f"SUMMARY: {overall} ({passed_count}/{total})")
    return 0 if passed_count == total else 1


if __name__ == "__main__":
    sys.exit(main())
