#!/usr/bin/env python3
"""LivingWorld-New 1-hour bot soak test harness & RSS / data-stack flatness verifier.

Usage:
  python tools/bench/bench_soak.py --self-test
  python tools/bench/bench_soak.py --binary .cache/tmp/PERF-SOAK/livingworld.exe --port 29600 --duration-sec 3600 --bots 4 --out .cache/soak-1h.json

Measures:
  - Process RSS (Working Set & Private Bytes on Windows via GetProcessMemoryInfo; VmRSS on Linux)
  - Server tick MSPT (p50 / p95 / p99 / max) & effective TPS via --bench-metrics
  - Post-warmup RSS linear regression slope (KiB/min) and peak-to-baseline drift to detect
    unbounded data-stack or native heap growth (PASS requires flat RSS within threshold).
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import ctypes
import json
import math
import os
import re
import selectors
import shutil
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib
from ctypes import wintypes
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "difftest"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
from bench_mspt import EXECUTION_SLOTS, build_provenance, compute_dispersion  # noqa: E402
from difftest import Java263Bot, decode_varint_from_buf, encode_varint  # noqa: E402

TICK_METRIC_RE = re.compile(
    r"(?:LW_BENCH|BENCH_TICK)\s+tick=(\d+)\s+work_(ns|us)=(\d+)"
)


class _PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD),
        ("PageFaultCount", wintypes.DWORD),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
        ("PrivateUsage", ctypes.c_size_t),
    ]


def sample_process_memory_bytes(pid: int) -> dict[str, int] | None:
    """Return {'rss_bytes': int, 'private_bytes': int} for a running PID, or None."""
    if os.name == "nt":
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        PROCESS_VM_READ = 0x0010
        kernel32 = ctypes.windll.kernel32
        psapi = ctypes.windll.psapi
        handle = kernel32.OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, False, int(pid)
        )
        if not handle:
            handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return None
        try:
            counters = _PROCESS_MEMORY_COUNTERS_EX()
            counters.cb = ctypes.sizeof(_PROCESS_MEMORY_COUNTERS_EX)
            ok = psapi.GetProcessMemoryInfo(
                handle, ctypes.byref(counters), counters.cb
            )
            if not ok:
                return None
            return {
                "rss_bytes": int(counters.WorkingSetSize),
                "private_bytes": int(counters.PrivateUsage),
                "peak_rss_bytes": int(counters.PeakWorkingSetSize),
            }
        finally:
            kernel32.CloseHandle(handle)
    else:
        status_path = Path(f"/proc/{pid}/status")
        if not status_path.exists():
            return None
        rss_kib = 0
        priv_kib = 0
        for line in status_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            if line.startswith("VmRSS:"):
                parts = line.split()
                if len(parts) >= 2:
                    rss_kib = int(parts[1])
            elif line.startswith("VmData:"):
                parts = line.split()
                if len(parts) >= 2:
                    priv_kib = int(parts[1])
        return {
            "rss_bytes": rss_kib * 1024,
            "private_bytes": priv_kib * 1024,
            "peak_rss_bytes": rss_kib * 1024,
        }


def sample_process_handle_count(pid: int) -> int | None:
    """Return open OS handle count (Windows GetProcessHandleCount) or FD count (Linux /proc/<pid>/fd)."""
    if pid <= 0:
        return None
    if os.name == "nt":
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        kernel32 = ctypes.windll.kernel32
        handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return None
        try:
            count = wintypes.DWORD(0)
            ok = kernel32.GetProcessHandleCount(handle, ctypes.byref(count))
            if not ok:
                return None
            return int(count.value)
        finally:
            kernel32.CloseHandle(handle)
    fd_dir = Path(f"/proc/{pid}/fd")
    if not fd_dir.is_dir():
        return None
    try:
        return len(os.listdir(fd_dir))
    except OSError:
        return None


def linear_regression_slope(xs: list[float], ys: list[float]) -> float:
    """Ordinary least-squares slope dy/dx. Returns 0.0 for <2 points or zero variance."""
    n = len(xs)
    if n < 2 or n != len(ys):
        return 0.0
    mx = sum(xs) / n
    my = sum(ys) / n
    denom = sum((x - mx) ** 2 for x in xs)
    if denom <= 1e-12:
        return 0.0
    numer = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    return numer / denom


def percentile(values: list[float], pct: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    if len(s) == 1:
        return s[0]
    rank = (pct / 100.0) * (len(s) - 1)
    lo = int(math.floor(rank))
    hi = min(lo + 1, len(s) - 1)
    frac = rank - lo
    return s[lo] + (s[hi] - s[lo]) * frac


def evaluate_flatness(
    samples: list[dict[str, Any]],
    warmup_sec: float,
    max_rss_slope_kib_per_min: float,
    max_drift_mib: float,
    max_handle_drift: int = 8,
) -> dict[str, Any]:
    """Evaluate post-warmup RSS, private-bytes, and OS handle/FD count flatness."""
    post = [s for s in samples if s["elapsed_s"] >= warmup_sec]
    if len(post) < 2:
        post = samples
    if not post:
        return {
            "ok": False,
            "reason": "no_memory_samples",
            "sample_count": 0,
        }

    ts_min = [s["elapsed_s"] / 60.0 for s in post]
    rss_kib = [s["rss_bytes"] / 1024.0 for s in post]
    priv_kib = [s["private_bytes"] / 1024.0 for s in post]

    rss_slope = linear_regression_slope(ts_min, rss_kib)
    priv_slope = linear_regression_slope(ts_min, priv_kib)
    rss_start_mib = rss_kib[0] / 1024.0
    rss_end_mib = rss_kib[-1] / 1024.0
    rss_peak_mib = max(rss_kib) / 1024.0
    rss_drift_mib = rss_end_mib - rss_start_mib
    priv_drift_mib = (priv_kib[-1] - priv_kib[0]) / 1024.0

    handle_vals = [int(s["handle_count"]) for s in post if s.get("handle_count") is not None]
    if handle_vals:
        handle_start: int | None = handle_vals[0]
        handle_end: int | None = handle_vals[-1]
        handle_peak: int | None = max(handle_vals)
        handle_drift: int | None = handle_end - handle_start
        handle_ok = handle_drift <= max_handle_drift
    else:
        handle_start = None
        handle_end = None
        handle_peak = None
        handle_drift = None
        handle_ok = True

    slope_ok = rss_slope <= max_rss_slope_kib_per_min and priv_slope <= max_rss_slope_kib_per_min
    drift_ok = rss_drift_mib <= max_drift_mib and priv_drift_mib <= max_drift_mib

    return {
        "ok": bool(slope_ok and drift_ok and handle_ok),
        "sample_count": len(post),
        "rss_start_mib": round(rss_start_mib, 3),
        "rss_end_mib": round(rss_end_mib, 3),
        "rss_peak_mib": round(rss_peak_mib, 3),
        "rss_drift_mib": round(rss_drift_mib, 3),
        "rss_slope_kib_per_min": round(rss_slope, 3),
        "private_drift_mib": round(priv_drift_mib, 3),
        "private_slope_kib_per_min": round(priv_slope, 3),
        "max_rss_slope_kib_per_min": max_rss_slope_kib_per_min,
        "max_drift_mib": max_drift_mib,
        "handle_start": handle_start,
        "handle_end": handle_end,
        "handle_peak": handle_peak,
        "handle_drift": handle_drift,
        "max_handle_drift": max_handle_drift,
        "slope_ok": slope_ok,
        "drift_ok": drift_ok,
        "handle_ok": handle_ok,
    }


def parse_tick_work_ms(log_text: str, warmup_ticks: int = 0) -> tuple[list[float], int]:
    """Parse LW_BENCH/BENCH_TICK work durations (ms), excluding ticks <= warmup_ticks."""
    all_ms: list[float] = []
    post_ms: list[float] = []
    excluded = 0
    for m in TICK_METRIC_RE.finditer(log_text):
        tick_num = int(m.group(1))
        val = int(m.group(3))
        ms = val / 1_000_000.0 if m.group(2) == "ns" else val / 1_000.0
        all_ms.append(ms)
        if tick_num <= warmup_ticks:
            excluded += 1
        else:
            post_ms.append(ms)
    if post_ms:
        return post_ms, excluded
    return all_ms, 0


def summarize_ticks(work_ms_samples: list[float], warmup_ticks_excluded: int = 0) -> dict[str, Any]:
    if not work_ms_samples:
        return {
            "count": 0,
            "warmup_ticks_excluded": warmup_ticks_excluded,
            "min_ms": 0.0,
            "mean_ms": 0.0,
            "stdev_ms": 0.0,
            "p25_ms": 0.0,
            "p50_ms": 0.0,
            "p75_ms": 0.0,
            "iqr_ms": 0.0,
            "cv": 0.0,
            "p95_ms": 0.0,
            "p99_ms": 0.0,
            "max_ms": 0.0,
            "ticks_over_50ms": 0,
        }
    ordered = sorted(float(v) for v in work_ms_samples)
    disp = compute_dispersion(ordered, digits=4)
    return {
        "count": len(ordered),
        "warmup_ticks_excluded": warmup_ticks_excluded,
        "min_ms": round(ordered[0], 4),
        "mean_ms": round(statistics.fmean(ordered), 4),
        "stdev_ms": disp["stdev"],
        "p25_ms": disp["p25"],
        "p50_ms": round(percentile(ordered, 50.0), 4),
        "p75_ms": disp["p75"],
        "iqr_ms": disp["iqr"],
        "cv": disp["cv"],
        "p95_ms": round(percentile(ordered, 95.0), 4),
        "p99_ms": round(percentile(ordered, 99.0), 4),
        "max_ms": round(ordered[-1], 4),
        "ticks_over_50ms": sum(1 for v in ordered if v > 50.0),
    }


def format_markdown_summary(report: dict[str, Any]) -> str:
    t = report["ticks"]
    f = report["flatness"]
    status = "PASS" if report["ok"] else "FAIL"
    lines = [
        f"### Soak Benchmark Summary ({status})",
        "",
        "| Metric | Value |",
        "|---|---|",
        f"| Duration (s) | {report['duration_sec_actual']} (warmup {report['warmup_sec']}s / {t['warmup_ticks_excluded']} ticks excluded) |",
        f"| Bots | {report['bots_requested']} (ready={report['bots']['ready']}, disc={report['bots']['disconnected']}) |",
        f"| MSPT mean / stdev / IQR (ms) | {t['mean_ms']} / {t['stdev_ms']} / {t['iqr_ms']} (CV={t['cv']}) |",
        f"| MSPT min / p50 / p95 / p99 / max (ms) | {t['min_ms']} / {t['p50_ms']} / {t['p95_ms']} / {t['p99_ms']} / {t['max_ms']} |",
        f"| Ticks > 50ms | {t['ticks_over_50ms']} / {t['count']} |",
        f"| RSS start / end / peak (MiB) | {f.get('rss_start_mib')} / {f.get('rss_end_mib')} / {f.get('rss_peak_mib')} (slope={f.get('rss_slope_kib_per_min')} KiB/min) |",
        f"| Handles/FDs start / end / peak | {f.get('handle_start')} / {f.get('handle_end')} / {f.get('handle_peak')} (drift={f.get('handle_drift')}) |",
        f"| Clean shutdown | {report.get('clean_shutdown')} (exit_code={report.get('exit_code')}, forced_kill={report.get('forced_kill')}) |",
    ]
    return "\n".join(lines)


class SoakJavaBot(Java263Bot):
    """Non-blocking Java 26.3 (protocol 777) soak bot with coalesced movement TX."""

    def __init__(self, host: str, port: int, username: str, timeout: float = 15.0):
        self.send_lock = threading.RLock()
        super().__init__(host, port, username, timeout=timeout)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

    def _send_all_nb(self, data: bytes):
        view = memoryview(data)
        total = len(data)
        sent = 0
        while sent < total:
            try:
                n = self.sock.send(view[sent:])
                if n <= 0:
                    raise EOFError("Socket closed during send")
                sent += n
            except BlockingIOError:
                time.sleep(0.0005)

    def send_packet(self, pid: int, payload: bytes = b""):
        with self.send_lock:
            inner = encode_varint(pid) + payload
            if self.compression_threshold >= 0:
                if len(inner) >= self.compression_threshold:
                    frame = encode_varint(len(inner)) + zlib.compress(inner)
                else:
                    frame = encode_varint(0) + inner
            else:
                frame = inner
            self._send_all_nb(encode_varint(len(frame)) + frame)

    def send_move_step(self, x: float, y: float, z: float):
        if self.compression_threshold >= 0:
            self.move_to(x, y, z, True)
            return
        wire = b"\x1a\x1e" + struct.pack(">dddB", x, y, z, 1) + b"\x01\x0d"
        with self.send_lock:
            self._send_all_nb(wire)
        self.pos = [round(x, 3), round(y, 3), round(z, 3)]

    def drain_nonblocking(self):
        while True:
            try:
                chunk = self.sock.recv(65536)
            except BlockingIOError:
                break
            if not chunk:
                raise EOFError("Connection closed by server")
            self.rx_buf.extend(chunk)
        while True:
            buf_len = len(self.rx_buf)
            if buf_len == 0:
                break
            prefix_len = 0
            for i in range(min(5, buf_len)):
                if not (self.rx_buf[i] & 0x80):
                    prefix_len = i + 1
                    break
            if prefix_len == 0:
                if buf_len >= 5:
                    raise ValueError("Frame length VarInt too long")
                break
            frame_len, _ = decode_varint_from_buf(self.rx_buf)
            if not 0 < frame_len <= 8 * 1024 * 1024:
                raise ValueError(f"Invalid frame length {frame_len}")
            total_len = prefix_len + frame_len
            if buf_len < total_len:
                break
            frame = bytes(self.rx_buf[prefix_len:total_len])
            del self.rx_buf[:total_len]
            if self.compression_threshold >= 0:
                data_len, pos = decode_varint_from_buf(frame, 0)
                raw = frame[pos:] if data_len == 0 else zlib.decompress(frame[pos:])
            else:
                raw = frame
            pid, pos = decode_varint_from_buf(raw, 0)
            self._handle_play_packet(pid, raw[pos:])


class SoakBotPool:
    """Sharded selector-driven multi-bot pool for long-duration soak runs."""

    SOCKETS_PER_SELECTOR = 60

    def __init__(self, port: int, count: int, move_interval_sec: float = 0.5):
        self.port = port
        self.count = max(0, int(count))
        self.move_interval_sec = max(0.05, float(move_interval_sec))
        self.stop = threading.Event()
        self._lock = threading.Lock()
        self._bots: list[dict[str, Any]] = [
            {
                "index": i,
                "name": f"SoakBot{i}",
                "bot": None,
                "anchor": None,
                "ready": False,
                "connected": False,
                "disconnected": False,
                "moves": 0,
                "error": None,
            }
            for i in range(self.count)
        ]
        self._threads: list[threading.Thread] = []

    def _wait_for_port(self, timeout_sec: float = 20.0) -> bool:
        deadline = time.monotonic() + timeout_sec
        while time.monotonic() < deadline and not self.stop.is_set():
            try:
                with socket.create_connection(("127.0.0.1", self.port), timeout=0.5):
                    return True
            except OSError:
                time.sleep(0.1)
        return False

    def _connect_one(self, slot: dict[str, Any]):
        if self.stop.is_set():
            return
        try:
            bot = SoakJavaBot("127.0.0.1", self.port, slot["name"], timeout=15.0)
            if not bot.login():
                raise RuntimeError(f"login failed: {bot.disconnected_reason}")
            bot.sock.setblocking(False)
            with self._lock:
                slot["bot"] = bot
                slot["connected"] = True
        except Exception as exc:
            with self._lock:
                slot["error"] = str(exc)
                slot["disconnected"] = True

    def _serve_shard(self, shard: list[dict[str, Any]]):
        sel = selectors.DefaultSelector()
        step = 0
        next_move = time.monotonic() + self.move_interval_sec
        try:
            for slot in shard:
                bot = slot["bot"]
                if bot is not None and slot["error"] is None:
                    try:
                        sel.register(bot.sock, selectors.EVENT_READ, slot)
                    except Exception as exc:
                        with self._lock:
                            slot["error"] = str(exc)
                            slot["disconnected"] = True
            while not self.stop.is_set() and sel.get_map():
                events = sel.select(timeout=0.05)
                for key, _ in events:
                    slot = key.data
                    bot = slot["bot"]
                    try:
                        bot.drain_nonblocking()
                        if bot.state != "play":
                            raise RuntimeError(f"disconnected: {bot.disconnected_reason}")
                        if not slot["ready"] and bot.player_eid >= 0 and bot._sent_player_loaded:
                            with self._lock:
                                slot["anchor"] = tuple(bot.pos)
                                slot["ready"] = True
                    except Exception as exc:
                        if not self.stop.is_set():
                            with self._lock:
                                slot["error"] = str(exc)
                                slot["disconnected"] = True
                        try:
                            sel.unregister(bot.sock)
                        except Exception:
                            pass
                now = time.monotonic()
                if now >= next_move:
                    step += 1
                    next_move = now + self.move_interval_sec
                    dx = 0.15 if (step % 2 == 1) else 0.0
                    for slot in shard:
                        bot = slot["bot"]
                        anchor = slot["anchor"]
                        if bot is None or anchor is None or slot["disconnected"]:
                            continue
                        try:
                            bot.send_move_step(anchor[0] + dx, anchor[1], anchor[2])
                            with self._lock:
                                slot["moves"] += 1
                        except Exception as exc:
                            if not self.stop.is_set():
                                with self._lock:
                                    slot["error"] = str(exc)
                                    slot["disconnected"] = True
        finally:
            try:
                sel.close()
            except Exception:
                pass
            for slot in shard:
                bot = slot["bot"]
                if bot is not None:
                    bot.close()

    def start(self):
        if self.count <= 0:
            return
        t = threading.Thread(target=self._run_connect_and_shards, daemon=True)
        self._threads.append(t)
        t.start()

    def _run_connect_and_shards(self):
        if not self._wait_for_port():
            with self._lock:
                for slot in self._bots:
                    slot["error"] = "server port did not open before timeout"
                    slot["disconnected"] = True
            return
        workers = min(16, max(2, self.count))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            list(pool.map(self._connect_one, self._bots))
        if self.stop.is_set():
            return
        for i in range(0, self.count, self.SOCKETS_PER_SELECTOR):
            shard = self._bots[i:i + self.SOCKETS_PER_SELECTOR]
            st = threading.Thread(target=self._serve_shard, args=(shard,), daemon=True)
            self._threads.append(st)
            st.start()

    def summary(self) -> dict[str, Any]:
        with self._lock:
            connected = sum(1 for s in self._bots if s["connected"])
            ready = sum(1 for s in self._bots if s["ready"])
            disconnected = sum(1 for s in self._bots if s["disconnected"])
            moves = sum(s["moves"] for s in self._bots)
            errors = [f"{s['name']}: {s['error']}" for s in self._bots if s["error"]]
        return {
            "requested": self.count,
            "connected": connected,
            "ready": ready,
            "disconnected": disconnected,
            "moves_sent": moves,
            "errors": errors[:10],
        }

    def close(self):
        self.stop.set()
        for t in self._threads:
            t.join(timeout=5)
        for slot in self._bots:
            if slot["bot"] is not None:
                slot["bot"].close()


def run_soak(
    binary: Path,
    port: int,
    duration_sec: float,
    warmup_sec: float,
    sample_interval_sec: float,
    max_rss_slope_kib_per_min: float,
    max_drift_mib: float,
    seed: int = 12345,
    bots: int = 0,
    move_interval_sec: float = 0.5,
    warmup_ticks: int | None = None,
    execution_slot: str = "exclusive",
    max_handle_drift: int = 8,
) -> dict[str, Any]:
    if not binary.is_file():
        raise FileNotFoundError(f"Server binary not found: {binary}")

    tmp_dir = Path(tempfile.mkdtemp(prefix="lw_soak_"))
    cfg_dir = tmp_dir / "config"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    world_dir = tmp_dir / "worlds" / "soak_world"
    world_dir.mkdir(parents=True, exist_ok=True)

    cfg_path = cfg_dir / "config.yml"
    cfg_path.write_text(
        f"""serverName: LivingWorldSoak
motd: LivingWorld Soak Test
pluginsDir: ""
defaultGamemode: 1
world:
  type: superflat
  seed: {seed}
  persistence: false
  directory: worlds
  difficulty: normal
  spawnMobs: true
  weatherCycle: false
java:
  bind: 127.0.0.1
  port: {port}
  onlineMode: false
  maxPlayers: {max(4, bots + 2)}
  viewDistance: 4
  simulationDistance: 4
  skinSource: none
bedrock:
  bind: 127.0.0.1
  port: {port + 1}
  authDisabled: true
  viewDistance: 4
""",
        encoding="utf-8",
    )

    log_path = tmp_dir / "server.log"
    cmd = [
        str(binary),
        "--config",
        str(cfg_path),
        "--no-tui",
        "--bench-metrics",
    ]
    samples: list[dict[str, Any]] = []
    bot_pool = SoakBotPool(port=port, count=bots, move_interval_sec=move_interval_sec) if bots > 0 else None
    t_start = time.monotonic()
    exit_code: int | None = None
    crashed = False

    forced_kill = False
    try:
        with log_path.open("w", encoding="utf-8") as log_f:
            proc = subprocess.Popen(
                cmd,
                cwd=str(tmp_dir),
                stdin=subprocess.PIPE,
                stdout=log_f,
                stderr=subprocess.STDOUT,
            )
            if bot_pool is not None:
                bot_pool.start()
            try:
                while True:
                    elapsed = time.monotonic() - t_start
                    if proc.poll() is not None:
                        exit_code = proc.returncode
                        crashed = True
                        break
                    mem = sample_process_memory_bytes(proc.pid)
                    handles = sample_process_handle_count(proc.pid)
                    if mem is not None:
                        entry: dict[str, Any] = {
                            "elapsed_s": round(elapsed, 3),
                            **mem,
                        }
                        if handles is not None:
                            entry["handle_count"] = handles
                        samples.append(entry)
                    if elapsed >= duration_sec:
                        break
                    sleep_for = min(sample_interval_sec, max(0.05, duration_sec - elapsed))
                    time.sleep(sleep_for)
            finally:
                if bot_pool is not None:
                    bot_pool.close()
                if proc.poll() is None:
                    if proc.stdin is not None:
                        try:
                            proc.stdin.write(b"stop\n")
                            proc.stdin.flush()
                            proc.stdin.close()
                        except OSError:
                            pass
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.terminate()
                        try:
                            proc.wait(timeout=10)
                        except subprocess.TimeoutExpired:
                            forced_kill = True
                            proc.kill()
                            proc.wait(timeout=5)
                exit_code = proc.returncode

        log_text = log_path.read_text(encoding="utf-8", errors="ignore")
        clean_shutdown = (not crashed) and (not forced_kill) and (exit_code == 0 or "Shutdown complete" in log_text)
        eff_warmup_ticks = warmup_ticks if warmup_ticks is not None else max(0, int(round(warmup_sec * 20.0)))
        work_ms, warmup_excluded = parse_tick_work_ms(log_text, warmup_ticks=eff_warmup_ticks)

        flatness = evaluate_flatness(
            samples,
            warmup_sec=warmup_sec,
            max_rss_slope_kib_per_min=max_rss_slope_kib_per_min,
            max_drift_mib=max_drift_mib,
            max_handle_drift=max_handle_drift,
        )
        ticks = summarize_ticks(work_ms, warmup_ticks_excluded=warmup_excluded)
        bot_summary = bot_pool.summary() if bot_pool is not None else {
            "requested": 0,
            "connected": 0,
            "ready": 0,
            "disconnected": 0,
            "moves_sent": 0,
            "errors": [],
        }
        bots_ok = (bots == 0) or (bot_summary["ready"] == bots and bot_summary["disconnected"] == 0)
        ok = (
            (not crashed)
            and clean_shutdown
            and flatness["ok"]
            and ticks["count"] > 0
            and ticks["ticks_over_50ms"] == 0
            and bots_ok
        )
        return {
            "ok": ok,
            "provenance": build_provenance("livingworld", binary=str(binary), execution_slot=execution_slot),
            "binary": str(binary),
            "port": port,
            "bots_requested": bots,
            "duration_sec_target": duration_sec,
            "duration_sec_actual": round(time.monotonic() - t_start, 3),
            "warmup_sec": warmup_sec,
            "warmup_ticks": eff_warmup_ticks,
            "crashed": crashed,
            "clean_shutdown": clean_shutdown,
            "forced_kill": forced_kill,
            "exit_code": exit_code,
            "bots": bot_summary,
            "flatness": flatness,
            "ticks": ticks,
            "samples": samples,
        }
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def run_self_test() -> int:
    # 1. Verify current process memory & OS handle/FD sampling work on this OS
    mem = sample_process_memory_bytes(os.getpid())
    assert mem is not None and mem["rss_bytes"] > 0, f"Memory sampling failed: {mem}"
    handles = sample_process_handle_count(os.getpid())
    assert handles is not None and handles > 0, f"Handle/FD sampling failed: {handles}"

    # 2. Verify flat RSS & flat handle count pass
    flat_samples = [
        {"elapsed_s": float(i * 10), "rss_bytes": 50 * 1024 * 1024 + (i % 3) * 4096, "private_bytes": 40 * 1024 * 1024, "handle_count": 40 + (i % 2)}
        for i in range(20)
    ]
    res_flat = evaluate_flatness(flat_samples, warmup_sec=30.0, max_rss_slope_kib_per_min=64.0, max_drift_mib=8.0, max_handle_drift=8)
    assert res_flat["ok"] and res_flat["handle_ok"], f"Expected flat RSS/handles to pass: {res_flat}"

    # 3. Verify leaking RSS fails and leaking handle/FD count fails
    leak_samples = [
        {"elapsed_s": float(i * 60), "rss_bytes": (50 + i * 2) * 1024 * 1024, "private_bytes": (40 + i * 2) * 1024 * 1024}
        for i in range(10)
    ]
    res_leak = evaluate_flatness(leak_samples, warmup_sec=60.0, max_rss_slope_kib_per_min=64.0, max_drift_mib=8.0)
    assert not res_leak["ok"] and not res_leak["slope_ok"], f"Expected leaking RSS to fail: {res_leak}"

    handle_leak_samples = [
        {"elapsed_s": float(i * 10), "rss_bytes": 50 * 1024 * 1024, "private_bytes": 40 * 1024 * 1024, "handle_count": 40 + i * 3}
        for i in range(10)
    ]
    res_handle_leak = evaluate_flatness(handle_leak_samples, warmup_sec=20.0, max_rss_slope_kib_per_min=64.0, max_drift_mib=8.0, max_handle_drift=8)
    assert not res_handle_leak["ok"] and not res_handle_leak["handle_ok"], f"Expected handle leak to fail: {res_handle_leak}"

    # 4. Verify LW_BENCH work_ns regex + tick percentile summary
    sample_log = (
        "LW_BENCH tick=1 work_ns=200000 online=4 end_ns=1000000000\n"
        "LW_BENCH tick=2 work_ns=300000 online=4 end_ns=1050000000\n"
        "LW_BENCH tick=3 work_ns=400000 online=4 end_ns=1100000000\n"
        "LW_BENCH tick=4 work_ns=500000 online=4 end_ns=1150000000\n"
        "LW_BENCH tick=5 work_ns=1000000 online=4 end_ns=1200000000\n"
    )
    parsed_ms, excluded = parse_tick_work_ms(sample_log, warmup_ticks=0)
    assert parsed_ms == [0.2, 0.3, 0.4, 0.5, 1.0] and excluded == 0, f"Unexpected work_ns parse: {parsed_ms}"
    t_sum = summarize_ticks(parsed_ms)
    assert t_sum["count"] == 5 and t_sum["ticks_over_50ms"] == 0 and t_sum["max_ms"] == 1.0
    assert t_sum["min_ms"] == 0.2 and t_sum["stdev_ms"] > 0 and t_sum["iqr_ms"] >= 0 and t_sum["cv"] > 0

    post_ms, post_excluded = parse_tick_work_ms(sample_log, warmup_ticks=2)
    assert post_ms == [0.4, 0.5, 1.0] and post_excluded == 2, f"Warmup exclusion failed: {post_ms}, {post_excluded}"

    # 5. Verify SoakBotPool schema when bots=0
    pool_zero = SoakBotPool(port=23400, count=0)
    bs = pool_zero.summary()
    assert bs["requested"] == 0 and bs["connected"] == 0 and bs["errors"] == []

    print(
        json.dumps(
            {
                "self_test": "PASS",
                "self_rss_mib": round(mem["rss_bytes"] / (1024 * 1024), 2),
                "self_handle_count": handles,
                "flat_slope_kib_per_min": res_flat["rss_slope_kib_per_min"],
                "leak_slope_kib_per_min": res_leak["rss_slope_kib_per_min"],
                "handle_leak_detected": not res_handle_leak["handle_ok"],
                "work_ns_parsed_count": len(parsed_ms),
                "bots_flag_supported": True,
            },
            indent=2,
        )
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", help="Run deterministic harness unit tests")
    parser.add_argument("--binary", type=Path, default=ROOT / "livingworld.exe")
    parser.add_argument("--port", type=int, default=int(os.environ.get("LW_BENCH_PORT", "29600")))
    parser.add_argument("--bots", type=int, default=0, help="Number of Java 26.3 bots to keep active during soak")
    parser.add_argument("--move-interval-sec", type=float, default=0.5, help="Per-bot movement cadence during soak")
    parser.add_argument("--duration-sec", type=float, default=3600.0, help="Soak duration (default 3600s = 1h)")
    parser.add_argument("--warmup-sec", type=float, default=60.0, help="Warmup excluded from slope regression and ticks")
    parser.add_argument("--warmup-ticks", type=int, default=None, help="Explicit warmup ticks excluded from tick MSPT summary (default: warmup_sec * 20)")
    parser.add_argument("--execution-slot", choices=EXECUTION_SLOTS, default="exclusive", help="Provenance execution slot tag")
    parser.add_argument("--sample-interval-sec", type=float, default=5.0)
    parser.add_argument("--max-rss-slope-kib-per-min", type=float, default=64.0)
    parser.add_argument("--max-drift-mib", type=float, default=16.0)
    parser.add_argument("--max-handle-drift", type=int, default=8, help="Max post-warmup OS handle/FD count growth (default: 8)")
    parser.add_argument("--seed", type=int, default=12345)
    parser.add_argument("--out", type=Path, default=None, help="Optional JSON output report path")
    parser.add_argument("--markdown", action="store_true", help="Print concise Markdown summary table instead of JSON")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    report = run_soak(
        binary=args.binary,
        port=args.port,
        duration_sec=args.duration_sec,
        warmup_sec=args.warmup_sec,
        warmup_ticks=args.warmup_ticks,
        execution_slot=args.execution_slot,
        sample_interval_sec=args.sample_interval_sec,
        max_rss_slope_kib_per_min=args.max_rss_slope_kib_per_min,
        max_drift_mib=args.max_drift_mib,
        max_handle_drift=args.max_handle_drift,
        seed=args.seed,
        bots=args.bots,
        move_interval_sec=args.move_interval_sec,
    )
    text = json.dumps(report, indent=2)
    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(text + "\n", encoding="utf-8")
    if args.markdown:
        print(format_markdown_summary(report))
    else:
        print(text)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
