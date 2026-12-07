#!/usr/bin/env python3
"""
LivingWorld-New Official Vanilla Java 26.3 Oracle Runner.

Launches the official Minecraft 26.3 server (.cache/mc-26.3/server.jar) in an
isolated temporary directory with fixed seed, online-mode=false, configurable
level-type (default minecraft:flat), strict Java 26.3 / protocol 777 / data
version 5023 verification, deterministic /tick freeze + /tick step <N> control
via stdin or Source RCON, and guaranteed process-tree / orphan cleanup.

Can be used both as a standalone CLI and imported by tools/difftest/difftest.py
and tools/oracle/java_pool.py.

Examples:
  python tools/oracle/run_java_oracle.py --check-jar-only
  python tools/oracle/run_java_oracle.py --verify-boot --port-range 20400-20499
  python tools/oracle/run_java_oracle.py --seed 12345 --ticks 20 --port 20400 --verify-boot
  python tools/oracle/run_java_oracle.py --seed 12345 --port 20400 --rcon-port 20401
"""
from __future__ import annotations

import argparse
import atexit
import json
import os
import queue
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import weakref
from pathlib import Path
from typing import Any, Iterable

_THIS_DIR = str(Path(__file__).resolve().parent)
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

from java_pool import (  # noqa: E402
    PortAllocator,
    is_tcp_port_free,
    kill_process_tree,
    normalize_level_type,
)
from java_version import (  # noqa: E402
    EXPECTED_DATA_VERSION,
    EXPECTED_JAVA_VERSION,
    EXPECTED_PROTOCOL_VERSION,
    JarVersionInfo,
    OracleVersionError,
    resolve_default_jar,
    verify_java_jar,
    verify_runtime_status,
    verify_runtime_version_log,
)

DEFAULT_JAR = resolve_default_jar()
DONE_RE = re.compile(r'Done \(([0-9.]+)s\)! For help, type "help"')

_LIVE_SERVERS_LOCK = threading.Lock()
_LIVE_SERVERS: list[weakref.ReferenceType["JavaOracleServer"]] = []


def _cleanup_live_servers() -> None:
    with _LIVE_SERVERS_LOCK:
        refs = list(_LIVE_SERVERS)
    for ref in refs:
        srv = ref()
        if srv is not None:
            try:
                srv.stop(timeout=5.0)
            except Exception:
                pass


atexit.register(_cleanup_live_servers)


def parse_port_range(spec: str) -> tuple[int, int]:
    """Parse a 'MIN-MAX' port range string into (port_min, port_max)."""
    raw = spec.strip()
    parts = raw.split("-")
    if len(parts) != 2:
        raise ValueError(f"Invalid port range {spec!r}; expected 'MIN-MAX' (e.g. '20400-20499')")
    lo, hi = int(parts[0].strip()), int(parts[1].strip())
    if lo <= 0 or hi > 65535 or lo > hi:
        raise ValueError(f"Port range out of bounds: {lo}-{hi}")
    return lo, hi


class RconError(RuntimeError):
    """Raised when Source RCON communication or authentication fails."""


class RconClient:
    """Minimal zero-dependency Source RCON client for Minecraft Java servers."""

    SERVERDATA_AUTH = 3
    SERVERDATA_AUTH_RESPONSE = 2
    SERVERDATA_EXECCOMMAND = 2
    SERVERDATA_RESPONSE_VALUE = 0
    MAX_PACKET_LEN = 1024 * 1024

    def __init__(self, host: str, port: int, password: str, timeout: float = 10.0):
        self.host = host
        self.port = port
        self.password = password
        self.timeout = timeout
        self._sock: socket.socket | None = None
        self._req_id = 0

    def connect(self) -> None:
        self._sock = socket.create_connection((self.host, self.port), timeout=self.timeout)
        self._sock.settimeout(self.timeout)
        req_id = self._send_packet(self.SERVERDATA_AUTH, self.password)
        resp_id, _ptype, _body = self._recv_packet()
        if resp_id != req_id:
            self.close()
            raise RconError(f"RCON authentication failed (req_id={req_id}, resp_id={resp_id})")

    def close(self) -> None:
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None

    def command(self, cmd: str) -> str:
        if self._sock is None:
            raise RconError("RCON client is not connected")
        req_id = self._send_packet(self.SERVERDATA_EXECCOMMAND, cmd)
        resp_id, _ptype, body = self._recv_packet()
        if resp_id != req_id:
            raise RconError(f"RCON response ID mismatch (expected {req_id}, got {resp_id})")
        return body

    def _send_packet(self, ptype: int, payload: str) -> int:
        assert self._sock is not None
        self._req_id += 1
        req_id = self._req_id
        data = payload.encode("utf-8")
        body = struct.pack("<ii", req_id, ptype) + data + b"\x00\x00"
        self._sock.sendall(struct.pack("<i", len(body)) + body)
        return req_id

    def _recv_exact(self, n: int) -> bytes:
        assert self._sock is not None
        buf = bytearray()
        while len(buf) < n:
            chunk = self._sock.recv(n - len(buf))
            if not chunk:
                raise RconError("RCON connection closed unexpectedly")
            buf.extend(chunk)
        return bytes(buf)

    def _recv_packet(self) -> tuple[int, int, str]:
        length = struct.unpack("<i", self._recv_exact(4))[0]
        if length < 10 or length > self.MAX_PACKET_LEN:
            raise RconError(f"Invalid RCON packet length: {length}")
        raw = self._recv_exact(length)
        req_id, ptype = struct.unpack("<ii", raw[:8])
        payload = raw[8:-2].decode("utf-8", errors="replace")
        return req_id, ptype, payload


def _escape_properties_value(val: str) -> str:
    return (
        val.replace("\\", "\\\\")
        .replace("\r", "\\r")
        .replace("\n", "\\n")
        .replace(":", "\\:")
        .replace("=", "\\=")
    )


def _remove_dir_reliable(path: str, retries: int = 5, delay: float = 0.1) -> bool:
    """Remove a temp directory reliably on Windows/POSIX, retrying transient handle locks."""
    if not path or not os.path.isdir(path):
        return True
    for attempt in range(retries):
        try:
            shutil.rmtree(path)
            return True
        except OSError:
            if attempt + 1 < retries:
                time.sleep(delay)
    shutil.rmtree(path, ignore_errors=True)
    return not os.path.isdir(path)


class JavaOracleServer:
    """Manages an isolated official Vanilla Java 26.3 server process."""

    def __init__(
        self,
        jar_path: str | None = None,
        seed: str | int = 12345,
        port: int = 25566,
        level_type: str = "minecraft:flat",
        gamemode: str = "creative",
        difficulty: str = "normal",
        rcon_port: int = 0,
        rcon_password: str = "oracle",
        memory: str = "1G",
        java_bin: str = "java",
        work_dir: str | None = None,
        keep_dir: bool = False,
        boot_timeout: float = 90.0,
        echo_logs: bool = False,
        jvm_args: list[str] | None = None,
        verify_version: bool = True,
        verify_status_ping: bool = True,
        extra_properties: dict[str, str] | None = None,
    ):
        resolved_jar = jar_path if jar_path is not None else resolve_default_jar()
        self.jar_path = os.path.abspath(resolved_jar)
        self.seed = str(seed)
        self.port = int(port)
        self.level_type = normalize_level_type(level_type)
        self.gamemode = gamemode
        self.difficulty = difficulty
        self.rcon_port = int(rcon_port)
        self.rcon_password = rcon_password
        self.memory = memory
        self.java_bin = java_bin
        self.keep_dir = keep_dir
        self.boot_timeout = float(boot_timeout)
        self.echo_logs = echo_logs
        self.jvm_args = list(jvm_args or [])
        self.verify_version = bool(verify_version)
        self.verify_status_ping = bool(verify_status_ping)
        self.extra_properties: dict[str, str] = (
            {str(k): str(v) for k, v in extra_properties.items()} if extra_properties else {}
        )

        self._owns_dir = work_dir is None
        self.work_dir = os.path.abspath(work_dir) if work_dir else ""
        self.proc: subprocess.Popen[str] | None = None
        self._rcon: RconClient | None = None
        self._stop_lock = threading.Lock()
        self._log_queue: queue.Queue[str] = queue.Queue()
        self.logs: list[str] = []
        self._reader_thread: threading.Thread | None = None
        self.boot_seconds: float | None = None
        self.frozen = False
        self.jar_info: JarVersionInfo | None = None
        self.runtime_version: str | None = None
        self.status_response: dict[str, Any] | None = None

        with _LIVE_SERVERS_LOCK:
            _LIVE_SERVERS[:] = [ref for ref in _LIVE_SERVERS if ref() is not None]
            _LIVE_SERVERS.append(weakref.ref(self))

    def __enter__(self) -> "JavaOracleServer":
        self.start()
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.stop()

    def is_alive(self) -> bool:
        """Return True if the managed Java server process is currently running."""
        return self.proc is not None and self.proc.poll() is None

    @property
    def expected_spawn_y(self) -> int:
        """Nominal spawn Y for the configured world preset (-60 for Classic Flat, 64 baseline for Overworld)."""
        return -60 if "flat" in self.level_type.lower() else 64

    def oracle_config_dict(self) -> dict[str, Any]:
        """Return a canonical config dictionary suitable for trace cache keying."""
        cfg: dict[str, Any] = {
            "level_type": self.level_type,
            "gamemode": self.gamemode,
            "difficulty": self.difficulty,
            "memory": self.memory,
            "jvm_args": list(self.jvm_args),
            "expected_version": EXPECTED_JAVA_VERSION,
            "expected_protocol": EXPECTED_PROTOCOL_VERSION,
            "expected_data_version": EXPECTED_DATA_VERSION,
        }
        if self.extra_properties:
            cfg["extra_properties"] = dict(sorted(self.extra_properties.items()))
        return cfg

    def _prepare_dir(self) -> None:
        if not os.path.isfile(self.jar_path):
            raise FileNotFoundError(f"Vanilla server.jar not found at: {self.jar_path}")

        if self.verify_version:
            self.jar_info = verify_java_jar(
                self.jar_path,
                expected_version=EXPECTED_JAVA_VERSION,
                expected_protocol=EXPECTED_PROTOCOL_VERSION,
                expected_data_version=EXPECTED_DATA_VERSION,
            )

        if self.port <= 0 or self.port > 65535:
            raise ValueError(f"Invalid server port: {self.port}")
        if not is_tcp_port_free(self.port):
            raise OSError(f"TCP port {self.port} is already in use on 127.0.0.1")
        if self.rcon_port > 0:
            if self.rcon_port == self.port:
                raise ValueError(f"rcon_port ({self.rcon_port}) cannot equal server port ({self.port})")
            if not is_tcp_port_free(self.rcon_port):
                raise OSError(f"RCON TCP port {self.rcon_port} is already in use on 127.0.0.1")

        if not self.work_dir:
            self.work_dir = tempfile.mkdtemp(prefix="lw_java_oracle_")
        else:
            os.makedirs(self.work_dir, exist_ok=True)

        # Accept EULA
        eula_path = os.path.join(self.work_dir, "eula.txt")
        with open(eula_path, "w", encoding="utf-8", newline="\n") as f:
            f.write("eula=true\n")

        # Write deterministic server.properties
        props = {
            "accepts-transfers": "false",
            "allow-flight": "true",
            "broadcast-console-to-ops": "true",
            "broadcast-rcon-to-ops": "true",
            "difficulty": self.difficulty,
            "enable-command-block": "true",
            "enable-jmx-monitoring": "false",
            "enable-query": "false",
            "enable-rcon": "true" if self.rcon_port > 0 else "false",
            "enable-status": "true",
            "enforce-secure-profile": "false",
            "enforce-whitelist": "false",
            "force-gamemode": "true",
            "function-permission-level": "4",
            "gamemode": self.gamemode,
            "generate-structures": "false" if "flat" in self.level_type.lower() else "true",
            "hardcore": "false",
            "level-name": "world",
            "level-seed": _escape_properties_value(self.seed),
            "level-type": _escape_properties_value(self.level_type),
            "max-players": "16",
            "max-tick-time": "-1",
            "motd": "LivingWorld Vanilla 26.3 Oracle",
            "network-compression-threshold": "256",
            "online-mode": "false",
            "op-permission-level": "4",
            "pause-when-empty-seconds": "-1",
            "pvp": "true",
            "rcon.password": _escape_properties_value(self.rcon_password),
            "rcon.port": str(self.rcon_port if self.rcon_port > 0 else 25575),
            "server-ip": "127.0.0.1",
            "server-port": str(self.port),
            "simulation-distance": "6",
            "spawn-protection": "0",
            "sync-chunk-writes": "false",
            "view-distance": "6",
            "white-list": "false",
        }
        for k, v in self.extra_properties.items():
            props[k] = _escape_properties_value(v)
        props_path = os.path.join(self.work_dir, "server.properties")
        with open(props_path, "w", encoding="utf-8", newline="\n") as f:
            f.write("# Generated by LivingWorld tools/oracle/run_java_oracle.py\n")
            for k, v in props.items():
                f.write(f"{k}={v}\n")

    def _pump_stdout(self) -> None:
        proc = self.proc
        if proc is None or proc.stdout is None:
            return
        try:
            for raw_line in proc.stdout:
                line = raw_line.rstrip("\r\n")
                self.logs.append(line)
                self._log_queue.put(line)
                if self.echo_logs:
                    print(f"[vanilla-26.3] {line}", file=sys.stderr, flush=True)
        except ValueError:
            # Pipe closed during shutdown
            pass

    def _drain_queue(self) -> list[str]:
        out: list[str] = []
        while True:
            try:
                out.append(self._log_queue.get_nowait())
            except queue.Empty:
                break
        return out

    def wait_for_log(self, pattern: str | re.Pattern[str], timeout: float = 15.0) -> tuple[re.Match[str], list[str]]:
        regex = re.compile(pattern) if isinstance(pattern, str) else pattern
        deadline = time.monotonic() + timeout
        collected: list[str] = []
        while time.monotonic() < deadline:
            if self.proc is not None and self.proc.poll() is not None:
                collected.extend(self._drain_queue())
                for line in collected:
                    m = regex.search(line)
                    if m:
                        return m, collected
                tail = "\n".join(self.logs[-30:])
                raise RuntimeError(
                    f"Vanilla server exited early with code {self.proc.returncode} while waiting for {regex.pattern!r}.\n"
                    f"Last log lines:\n{tail}"
                )
            remaining = max(0.05, min(0.25, deadline - time.monotonic()))
            try:
                line = self._log_queue.get(timeout=remaining)
            except queue.Empty:
                continue
            collected.append(line)
            m = regex.search(line)
            if m:
                return m, collected
        tail = "\n".join(self.logs[-30:])
        raise TimeoutError(
            f"Timed out after {timeout:.1f}s waiting for pattern {regex.pattern!r}.\nLast log lines:\n{tail}"
        )

    def start(self) -> float:
        self._prepare_dir()
        cmd = [
            self.java_bin,
            f"-Xmx{self.memory}",
            f"-Xms{self.memory}",
            *self.jvm_args,
            "-jar",
            self.jar_path,
            "nogui",
        ]
        popen_kwargs: dict[str, Any] = {
            "cwd": self.work_dir,
            "stdin": subprocess.PIPE,
            "stdout": subprocess.PIPE,
            "stderr": subprocess.STDOUT,
            "text": True,
            "encoding": "utf-8",
            "errors": "replace",
            "bufsize": 1,
        }
        if os.name == "nt":
            popen_kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
        else:
            popen_kwargs["start_new_session"] = True

        try:
            self.proc = subprocess.Popen(cmd, **popen_kwargs)
            self._reader_thread = threading.Thread(target=self._pump_stdout, daemon=True)
            self._reader_thread.start()

            match, _ = self.wait_for_log(DONE_RE, timeout=self.boot_timeout)
            self.boot_seconds = float(match.group(1))

            if self.verify_version:
                self.runtime_version = verify_runtime_version_log(
                    self.logs,
                    expected_version=EXPECTED_JAVA_VERSION,
                )

            if self.verify_status_ping:
                self.status_response = verify_runtime_status(
                    "127.0.0.1",
                    self.port,
                    expected_version=EXPECTED_JAVA_VERSION,
                    expected_protocol=EXPECTED_PROTOCOL_VERSION,
                    timeout=min(10.0, self.boot_timeout),
                )

            if self.rcon_port > 0:
                self.wait_for_log(r"RCON running on", timeout=10.0)
                self._rcon = RconClient("127.0.0.1", self.rcon_port, self.rcon_password)
                self._rcon.connect()

            return self.boot_seconds
        except Exception:
            self.stop(timeout=5.0)
            raise

    def send_command(
        self,
        cmd: str,
        wait_pattern: str | re.Pattern[str] | None = None,
        timeout: float = 10.0,
    ) -> str:
        """Send a server command via RCON (if enabled) or stdin, returning output."""
        clean = cmd.lstrip("/").strip()
        if not clean:
            return ""
        if self._rcon is not None:
            resp = self._rcon.command(clean)
            if wait_pattern is not None:
                regex = re.compile(wait_pattern) if isinstance(wait_pattern, str) else wait_pattern
                if not regex.search(resp):
                    _, lines = self.wait_for_log(regex, timeout=timeout)
                    return "\n".join([resp] + lines).strip()
            return resp

        if self.proc is None or self.proc.stdin is None or self.proc.poll() is not None:
            raise RuntimeError("Vanilla server is not running")

        self._drain_queue()
        self.proc.stdin.write(clean + "\n")
        self.proc.stdin.flush()

        if wait_pattern is not None:
            _, lines = self.wait_for_log(wait_pattern, timeout=timeout)
            return "\n".join(lines)
        time.sleep(0.05)
        return "\n".join(self._drain_queue())

    def tick_freeze(self, timeout: float = 10.0) -> str:
        out = self.send_command("tick freeze", wait_pattern=r"The game is frozen", timeout=timeout)
        self.frozen = True
        return out

    def tick_unfreeze(self, timeout: float = 10.0) -> str:
        out = self.send_command("tick unfreeze", wait_pattern=r"The game is running normally", timeout=timeout)
        self.frozen = False
        return out

    def tick_step(self, ticks: int, timeout: float = 30.0) -> str:
        if ticks <= 0:
            return ""
        if not self.frozen:
            self.tick_freeze(timeout=timeout)
        out = self.send_command(
            f"tick step {int(ticks)}",
            wait_pattern=r"(?:Stopped stepping|Stepped \d+ tick|Stepping \d+ tick)",
            timeout=timeout,
        )
        # Vanilla 26.3 logs "Stepping <N> tick(s)" without a completion line; wait enough time
        # for <N> ticks at 20 TPS (50ms/tick) while still returning immediately if a completion line appears.
        if "Stepping " in out and "Stopped stepping" not in out:
            wait_sec = min(timeout, max(0.25, ticks * 0.06 + 0.15))
            try:
                _, extra = self.wait_for_log(r"(?:Stopped stepping|Stepped \d+ tick)", timeout=wait_sec)
                out = "\n".join([out] + extra)
            except TimeoutError:
                pass
        return out

    def run_commands(self, commands: Iterable[str]) -> list[dict[str, str]]:
        results = []
        for cmd in commands:
            out = self.send_command(cmd)
            results.append({"command": cmd, "output": out})
        return results

    def stop(self, timeout: float = 20.0) -> int | None:
        with self._stop_lock:
            rcon_stopped = False
            if self._rcon is not None:
                try:
                    self._rcon.command("stop")
                    rcon_stopped = True
                except Exception:
                    pass
                self._rcon.close()
                self._rcon = None

            rc: int | None = None
            proc = self.proc
            if proc is not None:
                pid = proc.pid
                if proc.poll() is None:
                    if not rcon_stopped:
                        try:
                            if proc.stdin is not None and not proc.stdin.closed:
                                proc.stdin.write("stop\n")
                                proc.stdin.flush()
                        except Exception:
                            pass
                    try:
                        rc = proc.wait(timeout=timeout)
                    except subprocess.TimeoutExpired:
                        try:
                            proc.terminate()
                            rc = proc.wait(timeout=5.0)
                        except subprocess.TimeoutExpired:
                            kill_process_tree(pid)
                            try:
                                proc.kill()
                            except Exception:
                                pass
                            try:
                                rc = proc.wait(timeout=5.0)
                            except subprocess.TimeoutExpired:
                                rc = -1
                else:
                    rc = proc.returncode

                for pipe in (proc.stdin, proc.stdout, proc.stderr):
                    if pipe is not None:
                        try:
                            pipe.close()
                        except Exception:
                            pass
                self.proc = None

            if self._reader_thread is not None and self._reader_thread.is_alive():
                self._reader_thread.join(timeout=2.0)
            self._reader_thread = None

            if self._owns_dir and not self.keep_dir and self.work_dir and os.path.isdir(self.work_dir):
                if _remove_dir_reliable(self.work_dir):
                    self.work_dir = ""
            return rc


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(
        description="Launch and deterministically step official Vanilla Java 26.3 server (.cache/mc-26.3/server.jar)."
    )
    ap.add_argument("--jar", default=None, help="Path to official Minecraft 26.3 server.jar")
    ap.add_argument("--seed", default="12345", help="Fixed world seed (default: 12345)")
    ap.add_argument("--ticks", type=int, default=0, help="Number of ticks to step deterministically after /tick freeze")
    ap.add_argument("--port", type=int, default=25566, help="TCP port to bind the vanilla server (default: 25566)")
    ap.add_argument(
        "--port-range",
        default=None,
        help="Optional 'MIN-MAX' TCP port range (e.g. 20400-20499) for automatic free port allocation",
    )
    ap.add_argument("--level-type", default="minecraft:flat", help="World level-type (default: minecraft:flat)")
    ap.add_argument("--gamemode", default="creative", help="Default gamemode (default: creative)")
    ap.add_argument("--difficulty", default="normal", help="World difficulty (default: normal)")
    ap.add_argument("--rcon-port", type=int, default=0, help="Enable RCON on this port if > 0 (default: 0 = stdin)")
    ap.add_argument("--rcon-password", default="oracle", help="RCON password when --rcon-port > 0")
    ap.add_argument("--memory", default="1G", help="JVM heap size for -Xmx/-Xms (default: 1G)")
    ap.add_argument("--java", default="java", help="Path to java executable (default: java)")
    ap.add_argument("--work-dir", default=None, help="Optional directory to run the server in (default: temp dir)")
    ap.add_argument("--keep-dir", action="store_true", help="Do not delete temporary working directory on exit")
    ap.add_argument("--timeout", type=float, default=90.0, help="Boot timeout in seconds (default: 90)")
    ap.add_argument("--no-freeze", action="store_true", help="Do not run /tick freeze after boot")
    ap.add_argument("--command", action="append", default=[], help="Command to execute after boot/freeze (repeatable)")
    ap.add_argument("--echo-logs", action="store_true", help="Stream vanilla server logs to stderr")
    ap.add_argument(
        "--skip-version-check",
        action="store_true",
        help="Skip strict Java 26.3 / protocol 777 / data version 5023 verification (not recommended)",
    )
    ap.add_argument(
        "--no-status-ping",
        action="store_true",
        help="Skip live TCP Server List Ping (SLP) protocol 777 readiness check",
    )
    ap.add_argument(
        "--check-jar-only",
        action="store_true",
        help="Verify server.jar version.json (26.3 / 777 / 5023) and print SHA-256 JSON without booting",
    )
    ap.add_argument(
        "--verify-boot",
        action="store_true",
        help="Boot server, run /tick freeze (+ /tick step if --ticks > 0), stop cleanly, and print JSON status",
    )
    return ap


def main(argv: list[str] | None = None) -> int:
    ap = build_arg_parser()
    args = ap.parse_args(argv)

    jar_path = os.path.abspath(args.jar) if args.jar else resolve_default_jar()

    if args.check_jar_only:
        try:
            info = verify_java_jar(jar_path)
            print(json.dumps({"ok": True, **info.to_dict()}, indent=2))
            return 0
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc), "jar": jar_path}, indent=2))
            return 1

    port = int(args.port)
    rcon_port = int(args.rcon_port)
    if args.port_range:
        try:
            lo, hi = parse_port_range(args.port_range)
            if rcon_port == -1:
                alloc = PortAllocator(lo, hi)
                port, rcon_port = alloc.allocate(2)
            elif rcon_port > 0:
                alloc = PortAllocator(
                    lo,
                    hi,
                    probe_fn=lambda p, h: p != rcon_port and is_tcp_port_free(p, h),
                )
                port = alloc.allocate_one()
            else:
                alloc = PortAllocator(lo, hi)
                port = alloc.allocate_one()
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc), "jar": jar_path}, indent=2))
            return 1

    oracle = JavaOracleServer(
        jar_path=jar_path,
        seed=args.seed,
        port=port,
        level_type=args.level_type,
        gamemode=args.gamemode,
        difficulty=args.difficulty,
        rcon_port=rcon_port,
        rcon_password=args.rcon_password,
        memory=args.memory,
        java_bin=args.java,
        work_dir=args.work_dir,
        keep_dir=args.keep_dir,
        boot_timeout=args.timeout,
        echo_logs=args.echo_logs,
        verify_version=not args.skip_version_check,
        verify_status_ping=not args.no_status_ping,
    )

    stop_event = threading.Event()

    def _handle_signal(_signum, _frame):
        stop_event.set()

    signal.signal(signal.SIGINT, _handle_signal)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _handle_signal)

    try:
        boot_sec = oracle.start()
        freeze_out = ""
        if not args.no_freeze:
            freeze_out = oracle.tick_freeze()

        cmd_results = oracle.run_commands(args.command)

        step_out = ""
        step_ticks = args.ticks
        if args.verify_boot and step_ticks <= 0 and not args.no_freeze:
            step_ticks = 1
        if step_ticks > 0:
            step_out = oracle.tick_step(step_ticks)

        summary: dict[str, Any] = {
            "ok": True,
            "jar": oracle.jar_path,
            "jar_info": oracle.jar_info.to_dict() if oracle.jar_info else None,
            "runtime_version": oracle.runtime_version,
            "status_version": (oracle.status_response or {}).get("version"),
            "seed": oracle.seed,
            "port": oracle.port,
            "level_type": oracle.level_type,
            "rcon_port": oracle.rcon_port,
            "boot_seconds": boot_sec,
            "frozen": oracle.frozen,
            "freeze_output": freeze_out,
            "ticks_stepped": step_ticks,
            "step_output": step_out,
            "commands": cmd_results,
        }

        if args.verify_boot:
            rc = oracle.stop()
            summary["exit_code"] = rc
            print(json.dumps(summary, indent=2))
            return 0 if rc in (0, None) else 1

        # Daemon mode: print readiness JSON and wait until interrupted
        print(json.dumps(summary, indent=2), flush=True)
        while not stop_event.is_set() and oracle.is_alive():
            stop_event.wait(0.25)
        oracle.stop()
        return 0
    except Exception as exc:
        oracle.stop()
        err = {
            "ok": False,
            "error": str(exc),
            "jar": oracle.jar_path,
            "port": oracle.port,
        }
        print(json.dumps(err, indent=2))
        return 1


if __name__ == "__main__":
    sys.exit(main())
