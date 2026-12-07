#!/usr/bin/env python3
"""Measure instrumented LivingWorld tick work, capacity, I/O, memory, and oracle comparisons.

Examples (run an instrumented binary on an otherwise idle host):
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario idle
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario bots20
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario bots100
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario bots300
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario chunkgen
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario world_io
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --workload lava --lava-trials 3
  python tools/bench/bench_mspt.py --compare-reports baseline.json candidate.json
  python tools/bench/bench_mspt.py --abba --baseline-binary ./livingworld_base.exe --candidate-binary ./livingworld.exe --scenario idle
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --scenario idle --run-oracle
  python tools/bench/bench_mspt.py --lw-report lw_idle.json --run-oracle --oracle-out java263_idle.json
  python tools/bench/bench_mspt.py --self-test

Work MSPT is the elapsed time inside tick_once, excluding pacing sleep and
any sub-tick polling outside tick_once. TPS is measured independently from
the server's monotonic tick timestamps. Missing telemetry is a hard error.
Movement is offered once per observed server tick boundary, not wall time.
Telemetry does not acknowledge when the server processes individual packets.
"""
import argparse
from collections import deque
from concurrent.futures import ThreadPoolExecutor
import ctypes
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import queue
import re
import select
import selectors
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "difftest"))
from difftest import Java263Bot, decode_varint_from_buf, encode_varint  # noqa: E402


TARGET_TICK_MS = 50.0
MIN_BENCH_TICKS = 200
MAX_BENCH_BOTS = 300
TAIL_TICKS = 10
MOVEMENT_WARMUP_TICKS = 40
MAX_DISPATCH_LAG_NS = 15_000_000
LAVA_COMMAND_SPACING = 4
LAVA_SETUP_SETTLE = 20
LAVA_MIN_TICKS = 20
LAVA_MAX_TICKS = 32
DEFAULT_REGRESSION_THRESHOLD = 0.05
SUPPORTED_ENGINES = ("livingworld", "java_26.3_oracle", "bds_26.66_oracle")
EXECUTION_SLOTS = ("exclusive", "shared_load_proxy")
SUPPORTED_WORKLOAD_VERSIONS = (
    "tick_boundary_v1",
    "lava_contact_v1",
    "chunkgen_v1",
    "world_io_v1",
    "oracle_bench_v1",
)
SCENARIO_PRESETS: dict[str, dict] = {
    "idle": {
        "workload": "movement",
        "bots": 0,
        "ticks": 250,
        "warmup_ticks": 200,
        "world_type": "superflat",
        "persistence": False,
    },
    "bots20": {
        "workload": "movement",
        "bots": 20,
        "ticks": 250,
        "warmup_ticks": 200,
        "world_type": "superflat",
        "persistence": False,
    },
    "bots100": {
        "workload": "movement",
        "bots": 100,
        "ticks": 250,
        "warmup_ticks": 300,
        "world_type": "superflat",
        "persistence": False,
    },
    "bots300": {
        "workload": "movement",
        "bots": 300,
        "ticks": 250,
        "warmup_ticks": 400,
        "world_type": "superflat",
        "persistence": False,
    },
    "chunkgen": {
        "workload": "chunkgen",
        "bots": 2,
        "ticks": 200,
        "warmup_ticks": 100,
        "world_type": "overworld",
        "persistence": False,
    },
    "world_io": {
        "workload": "world_io",
        "bots": 0,
        "ticks": 200,
        "warmup_ticks": 100,
        "world_type": "superflat",
        "persistence": True,
    },
    "lava": {
        "workload": "lava",
        "bots": 2,
        "ticks": 32,
        "warmup_ticks": 200,
        "world_type": "superflat",
        "persistence": False,
    },
}
LAVA_TRACE_PACKETS = {
    8: "block_update", 25: "damage_event", 34: "entity_event", 39: "game_event",
    43: "hurt_animation", 73: "player_position", 84: "respawn",
    101: "entity_metadata", 103: "entity_motion", 106: "set_health", 118: "sound_entity",
    119: "sound", 124: "system_chat",
}
TELEMETRY_RE = re.compile(
    r"LW_BENCH tick=(\d+) work_ns=(\d+) online=(\d+) end_ns=(\d+)"
    r"(?: chunks=(\d+))?(?: entities=(\d+))?"
)
PHASES = ("input", "scheduled", "random", "players", "entities", "tail")
PROFILE_RE = re.compile(r"LW_PROFILE tick=(\d+)" + "".join(fr" {p}=(\d+)" for p in PHASES))
SHUTDOWN_SAVED_RE = re.compile(r"Shutdown complete \(saved (\d+) dirty chunks\)")
JAVA_DONE_RE = re.compile(r'Done \(([0-9.]+)s\)! For help, type "help"')
JAVA_TICK_AVG_RE = re.compile(r"Average time per tick:\s*([0-9.]+)ms")
JAVA_TICK_PCT_RE = re.compile(
    r"Percentiles:\s*P50:\s*([0-9.]+)ms\s+P95:\s*([0-9.]+)ms\s+P99:\s*([0-9.]+)ms[.,]\s*[Ss]ample:\s*(\d+)"
)
BDS_STARTED_RE = re.compile(r"Server started\.")

# Comparison metric directionality: True means lower is better, False means higher is better.
METRIC_LOWER_IS_BETTER: dict[str, bool] = {
    "mspt_mean": True,
    "mspt_p50": True,
    "mspt_p95": True,
    "mspt_p99": True,
    "mspt_max": True,
    "effective_tps": False,
    "startup_time_ms": True,
    "join_ms_p95": True,
    "chunkgen_chunks_per_sec": False,
    "world_load_ms": True,
    "world_save_ms": True,
    "rss_peak_bytes": True,
    "bytes_per_loaded_chunk": True,
    "bytes_per_entity": True,
    "net_rx_bytes_per_player_sec": True,
    "net_tx_bytes_per_player_sec": True,
    "net_rx_pps_per_player": True,
    "net_tx_pps_per_player": True,
}


@dataclass(frozen=True)
class TickSample:
    tick: int
    work_ns: int
    online: int
    end_ns: int
    chunks: int | None = None
    entities: int | None = None


@dataclass(frozen=True)
class MovementDispatch:
    after_tick: int
    received_ns: int
    sent_ns: tuple[int, ...]


class _ProcessMemoryCounters(ctypes.Structure):
    _fields_ = [
        ("cb", ctypes.c_uint32),
        ("PageFaultCount", ctypes.c_uint32),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
    ]


def sample_process_rss_bytes(pid: int) -> tuple[int, int] | None:
    """Return (working_set_bytes, peak_working_set_bytes) for pid, or None."""
    if pid <= 0:
        return None
    if os.name == "nt":
        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        PROCESS_VM_READ = 0x0010
        kernel32 = ctypes.windll.kernel32
        handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, False, int(pid))
        if not handle:
            handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return None
        try:
            counters = _ProcessMemoryCounters()
            counters.cb = ctypes.sizeof(counters)
            get_mem = getattr(kernel32, "K32GetProcessMemoryInfo", None)
            if get_mem is None:
                get_mem = ctypes.windll.psapi.GetProcessMemoryInfo
            ok = get_mem(handle, ctypes.byref(counters), counters.cb)
            if not ok:
                return None
            return int(counters.WorkingSetSize), int(counters.PeakWorkingSetSize)
        finally:
            kernel32.CloseHandle(handle)
    status_path = Path(f"/proc/{pid}/status")
    if status_path.exists():
        rss = None
        hwm = None
        try:
            for line in status_path.read_text(encoding="utf-8", errors="replace").splitlines():
                if line.startswith("VmRSS:"):
                    rss = int(line.split()[1]) * 1024
                elif line.startswith("VmHWM:"):
                    hwm = int(line.split()[1]) * 1024
            if rss is not None:
                return rss, max(rss, hwm or rss)
        except (OSError, ValueError, IndexError):
            return None
    return None


def file_sha256(path: str | Path | None) -> str | None:
    if not path:
        return None
    p = Path(path)
    if not p.is_file():
        return None
    h = hashlib.sha256()
    with p.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _git_provenance(cwd: Path | None = None) -> tuple[str | None, bool | None]:
    run_cwd = str(cwd or Path(__file__).resolve().parents[2])
    try:
        commit = subprocess.check_output(
            ["git", "rev-parse", "--short=12", "HEAD"], cwd=run_cwd,
            stderr=subprocess.DEVNULL, text=True, timeout=5,
        ).strip()
        dirty_out = subprocess.check_output(
            ["git", "status", "--porcelain"], cwd=run_cwd,
            stderr=subprocess.DEVNULL, text=True, timeout=5,
        ).strip()
        return commit or None, bool(dirty_out)
    except (OSError, subprocess.SubprocessError):
        return None, None


def build_provenance(engine: str = "livingworld", binary: str | None = None,
                     execution_slot: str = "exclusive", cwd: Path | None = None) -> dict:
    if engine not in SUPPORTED_ENGINES:
        raise ValueError(f"Unsupported engine {engine!r}; expected one of {SUPPORTED_ENGINES}")
    if execution_slot not in EXECUTION_SLOTS:
        raise ValueError(f"Unsupported execution_slot {execution_slot!r}; expected one of {EXECUTION_SLOTS}")
    commit, dirty = _git_provenance(cwd)
    prov = {
        "engine": engine,
        "binary_path": str(binary) if binary else None,
        "binary_sha256": file_sha256(binary) if binary else None,
        "git_commit": commit,
        "git_dirty": dirty,
        "host_os": platform.platform(),
        "host_arch": platform.machine(),
        "cpu_count": os.cpu_count(),
        "python_version": platform.python_version(),
        "timestamp_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "execution_slot": execution_slot,
        "exclusive_slot_eligible": execution_slot == "exclusive",
    }
    if execution_slot == "shared_load_proxy":
        prov["exclusive_slot_note"] = (
            "Shared-load proxy run; MSPT/RSS/throughput are NOT valid for exclusive-slot main regression gates."
        )
    return prov


def movement_position(anchor: tuple[float, float, float], step: int) -> tuple[float, float, float]:
    x, y, z = anchor
    # Move toward the center of the spawn chunk so repeated movement does
    # not cross a chunk boundary merely because spawn is at x=0.
    direction = 1 if x % 16 < 8 else -1
    return x + direction * (0.15 if step % 2 == 0 else 0.30), y, z


def chunkgen_position(anchor: tuple[float, float, float], step: int, bot_index: int = 0) -> tuple[float, float, float]:
    """Advance deterministically across chunk boundaries (+16 blocks/step) along distinct bot lanes."""
    x, y, z = anchor
    lane_z = z + bot_index * 32.0
    # Stay inside safe world coordinates while forcing fresh chunk generation each step.
    return x + (step + 1) * 16.0, y, lane_z


def validate_dispatch(dispatch: MovementDispatch, following: TickSample,
                      following_received_ns: int, clock_offset_upper_ns: int,
                      bots: int, max_lag_ns: int | None = None) -> tuple[int, int]:
    if bots <= 0 or dispatch.after_tick + 1 != following.tick or len(dispatch.sent_ns) != bots:
        raise ValueError("Incomplete movement dispatch at tick boundary")
    if tuple(sorted(dispatch.sent_ns)) != dispatch.sent_ns or dispatch.sent_ns[0] < dispatch.received_ns:
        raise ValueError("Non-monotonic movement dispatch")
    completed_ns = dispatch.sent_ns[-1]
    lag_ns = completed_ns - dispatch.received_ns
    # Scale dispatch budget modestly for large bot counts (20/100/300 bots) while
    # keeping the strict 15ms default for small runs.
    effective_max_lag = MAX_DISPATCH_LAG_NS if max_lag_ns is None else max_lag_ns
    # For two monotonic clocks with the same rate, receipt minus server end
    # time is an upper bound on their offset (it includes transport delay).
    # This catches definitely late sends; it cannot prove timely processing.
    latest_possible_start_ns = following.end_ns - following.work_ns + clock_offset_upper_ns
    lead_upper_ns = latest_possible_start_ns - completed_ns
    if lag_ns > effective_max_lag or completed_ns >= following_received_ns or lead_upper_ns <= 0:
        raise ValueError(f"Late movement dispatch after tick {dispatch.after_tick}: "
                         f"lag={lag_ns / 1e6:.3f}ms, next-tick lead upper bound={lead_upper_ns / 1e6:.3f}ms")
    return lag_ns, lead_upper_ns


def workload_fingerprint(spec: dict) -> str:
    return hashlib.sha256(json.dumps(spec, sort_keys=True, separators=(",", ":"),
                                     allow_nan=False).encode("utf-8")).hexdigest()


def verify_workload_match(report: dict, reference: dict):
    if not isinstance(reference, dict):
        raise ValueError("Reference report must be a JSON object")
    spec = reference.get("workload_spec")
    if (not isinstance(spec, dict) or spec.get("version") not in SUPPORTED_WORKLOAD_VERSIONS
            or workload_fingerprint(spec) != reference.get("workload_fingerprint")):
        raise ValueError("Reference report lacks a valid scheduled workload fingerprint")
    if report.get("workload_fingerprint") != reference["workload_fingerprint"]:
        raise ValueError("Offered workload differs from reference (configuration, schedule, or spawn anchors)")


def parse_tick(line: str) -> TickSample | None:
    line = line.strip()
    if not line.startswith("LW_BENCH"):
        return None
    match = TELEMETRY_RE.fullmatch(line)
    if match is None:
        raise ValueError(f"Malformed benchmark telemetry: {line}")
    tick, work_ns, online, end_ns, chunks, entities = match.groups()
    return TickSample(
        tick=int(tick),
        work_ns=int(work_ns),
        online=int(online),
        end_ns=int(end_ns),
        chunks=int(chunks) if chunks is not None else None,
        entities=int(entities) if entities is not None else None,
    )


def parse_java_oracle_tick_query(output: str) -> dict:
    """Parse official Java 26.3 `/tick query` stdout into normalized MSPT stats."""
    avg_match = JAVA_TICK_AVG_RE.search(output)
    pct_match = JAVA_TICK_PCT_RE.search(output)
    if avg_match is None or pct_match is None:
        raise ValueError("Missing Java 26.3 /tick query average or percentile lines")
    mean_ms = float(avg_match.group(1))
    p50_ms, p95_ms, p99_ms = map(float, pct_match.groups()[:3])
    sample_count = int(pct_match.group(4))
    if sample_count <= 0 or not (0 <= p50_ms <= p95_ms <= p99_ms):
        raise ValueError(f"Invalid Java 26.3 /tick query percentiles: p50={p50_ms}, p95={p95_ms}, p99={p99_ms}")
    return {
        "mspt_mean": round(mean_ms, 6),
        "mspt_p50": round(p50_ms, 6),
        "mspt_p95": round(p95_ms, 6),
        "mspt_p99": round(p99_ms, 6),
        "sample_count": sample_count,
        "measurement_mode": "java_26.3_tick_query",
    }


def parse_startup_seconds_from_log(log_text: str, engine: str = "java_26.3_oracle") -> float | None:
    if engine == "java_26.3_oracle":
        m = JAVA_DONE_RE.search(log_text)
        return float(m.group(1)) if m else None
    if engine == "bds_26.66_oracle":
        return 0.0 if BDS_STARTED_RE.search(log_text) else None
    return None


def percentile(sorted_vals: list[float], p: float) -> float:
    if not sorted_vals:
        raise ValueError("Cannot compute percentile of empty sequence")
    k = (len(sorted_vals) - 1) * (p / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    return sorted_vals[f] + (sorted_vals[c] - sorted_vals[f]) * (k - f)


def compute_dispersion(sorted_vals: list[float], digits: int = 6) -> dict:
    """Compute dispersion statistics (stdev, p25, p75, IQR, CV) on a non-empty sorted sequence."""
    if not sorted_vals:
        raise ValueError("Cannot compute dispersion of empty sequence")
    mean_v = statistics.fmean(sorted_vals)
    stdev_v = statistics.stdev(sorted_vals) if len(sorted_vals) >= 2 else 0.0
    p25_v = percentile(sorted_vals, 25)
    p75_v = percentile(sorted_vals, 75)
    iqr_v = p75_v - p25_v
    cv_v = (stdev_v / mean_v) if mean_v > 0 else 0.0
    return {
        "stdev": round(stdev_v, digits),
        "p25": round(p25_v, digits),
        "p75": round(p75_v, digits),
        "iqr": round(iqr_v, digits),
        "cv": round(cv_v, digits),
    }


def summarize_mspt(samples: list[TickSample], preceding: TickSample, ticks: int,
                   expected_online: int) -> dict:
    if len(samples) != ticks:
        raise ValueError(f"Expected {ticks} work samples, received {len(samples)}")
    prev = preceding
    for sample in samples:
        if sample.tick != prev.tick + 1 or sample.end_ns <= prev.end_ns:
            raise ValueError(f"Non-contiguous or non-monotonic sample: {sample}")
        if sample.work_ns > sample.end_ns - prev.end_ns:
            raise ValueError(f"Tick {sample.tick}: work duration exceeds elapsed tick interval")
        if sample.online != expected_online or prev.online != expected_online:
            raise ValueError(f"Tick {sample.tick}: expected {expected_online} online players, "
                             f"observed {sample.online} (preceding: {prev.online})")
        prev = sample
    s = sorted(sample.work_ns / 1_000_000 for sample in samples)
    disp = compute_dispersion(s, digits=6)
    elapsed_sec = (samples[-1].end_ns - preceding.end_ns) / 1_000_000_000
    return {
        "ticks": ticks,
        "sample_count": len(s),
        "first_tick": samples[0].tick,
        "last_tick": samples[-1].tick,
        "total_wall_sec": round(elapsed_sec, 6),
        "effective_tps": round(ticks / elapsed_sec, 4),
        "mspt_mean": round(statistics.fmean(s), 6),
        "mspt_stdev": disp["stdev"],
        "mspt_p25": disp["p25"],
        "mspt_p50": round(percentile(s, 50), 6),
        "mspt_p75": disp["p75"],
        "mspt_iqr": disp["iqr"],
        "mspt_cv": disp["cv"],
        "mspt_p95": round(percentile(s, 95), 6),
        "mspt_p99": round(percentile(s, 99), 6),
        "mspt_min": round(s[0], 6),
        "mspt_max": round(s[-1], 6),
        "ticks_over_50ms": sum(x > TARGET_TICK_MS for x in s),
        "target_budget_ms": TARGET_TICK_MS,
        "online_min": min(sample.online for sample in samples),
        "online_max": max(sample.online for sample in samples),
        "measurement_mode": "server_tick_work_ns",
        "measurement_scope": "tick_once elapsed work; excludes sleep and out-of-tick polling",
    }


def summarize_rss(rss_samples: list[int], peak_bytes: int | None = None,
                  loaded_chunks: int | None = None, entity_count: int | None = None,
                  chunk_source: str = "unreported") -> dict:
    if any(x < 0 for x in rss_samples):
        raise ValueError("RSS samples must be non-negative")
    if peak_bytes is not None and peak_bytes < 0:
        raise ValueError("Peak RSS must be non-negative")
    if loaded_chunks is not None and loaded_chunks < 0:
        raise ValueError("loaded_chunks must be non-negative")
    if entity_count is not None and entity_count < 0:
        raise ValueError("entity_count must be non-negative")
    if not rss_samples:
        peak = peak_bytes
        return {
            "sample_count": 0,
            "rss_bytes_min": None,
            "rss_bytes_mean": None,
            "rss_bytes_stdev": None,
            "rss_bytes_p50": None,
            "rss_bytes_iqr": None,
            "rss_bytes_p95": None,
            "rss_bytes_max": None,
            "rss_peak_bytes": peak,
            "loaded_chunks": loaded_chunks,
            "loaded_chunks_source": chunk_source,
            "entity_count": entity_count,
            "bytes_per_loaded_chunk": round(peak / loaded_chunks, 2) if peak and loaded_chunks else None,
            "bytes_per_entity": round(peak / entity_count, 2) if peak and entity_count else None,
        }
    vals = sorted(float(x) for x in rss_samples)
    disp = compute_dispersion(vals, digits=2)
    rss_max = int(vals[-1])
    peak = max(rss_max, peak_bytes or 0)
    return {
        "sample_count": len(vals),
        "rss_bytes_min": int(vals[0]),
        "rss_bytes_mean": round(statistics.fmean(vals), 2),
        "rss_bytes_stdev": disp["stdev"],
        "rss_bytes_p50": round(percentile(vals, 50), 2),
        "rss_bytes_iqr": disp["iqr"],
        "rss_bytes_p95": round(percentile(vals, 95), 2),
        "rss_bytes_max": rss_max,
        "rss_peak_bytes": peak,
        "loaded_chunks": loaded_chunks,
        "loaded_chunks_source": chunk_source,
        "entity_count": entity_count,
        "bytes_per_loaded_chunk": round(peak / loaded_chunks, 2) if loaded_chunks and loaded_chunks > 0 else None,
        "bytes_per_entity": round(peak / entity_count, 2) if entity_count and entity_count > 0 else None,
    }


def summarize_join_times(join_records: list[dict]) -> dict:
    if not join_records:
        return {
            "count": 0,
            "join_ms_min": None,
            "join_ms_mean": None,
            "join_ms_stdev": None,
            "join_ms_p50": None,
            "join_ms_iqr": None,
            "join_ms_p95": None,
            "join_ms_p99": None,
            "join_ms_max": None,
            "login_ms_mean": None,
            "login_ms_p95": None,
        }
    join_vals = sorted(float(r["join_total_ms"]) for r in join_records)
    login_vals = sorted(float(r["login_ms"]) for r in join_records)
    if any(not math.isfinite(v) or v < 0 for v in (*join_vals, *login_vals)):
        raise ValueError("Join/login durations must be finite and non-negative")
    disp = compute_dispersion(join_vals, digits=3)
    return {
        "count": len(join_vals),
        "join_ms_min": round(join_vals[0], 3),
        "join_ms_mean": round(statistics.fmean(join_vals), 3),
        "join_ms_stdev": disp["stdev"],
        "join_ms_p50": round(percentile(join_vals, 50), 3),
        "join_ms_iqr": disp["iqr"],
        "join_ms_p95": round(percentile(join_vals, 95), 3),
        "join_ms_p99": round(percentile(join_vals, 99), 3),
        "join_ms_max": round(join_vals[-1], 3),
        "login_ms_mean": round(statistics.fmean(login_vals), 3),
        "login_ms_p95": round(percentile(login_vals, 95), 3),
    }


def summarize_network(net_records: list[dict], wall_sec: float) -> dict:
    if not math.isfinite(wall_sec) or wall_sec <= 0:
        raise ValueError("wall_sec must be finite and positive")
    if not net_records:
        return {
            "player_count": 0,
            "wall_sec": round(wall_sec, 6),
            "tx_bytes_total": 0,
            "rx_bytes_total": 0,
            "tx_packets_total": 0,
            "rx_packets_total": 0,
            "tx_bytes_per_player_sec": 0.0,
            "rx_bytes_per_player_sec": 0.0,
            "tx_pps_per_player": 0.0,
            "rx_pps_per_player": 0.0,
        }
    tx_b = sum(int(r["tx_bytes"]) for r in net_records)
    rx_b = sum(int(r["rx_bytes"]) for r in net_records)
    tx_p = sum(int(r["tx_packets"]) for r in net_records)
    rx_p = sum(int(r["rx_packets"]) for r in net_records)
    if min(tx_b, rx_b, tx_p, rx_p) < 0:
        raise ValueError("Network counters must be non-negative")
    n = len(net_records)
    denom = n * wall_sec
    return {
        "player_count": n,
        "wall_sec": round(wall_sec, 6),
        "tx_bytes_total": tx_b,
        "rx_bytes_total": rx_b,
        "tx_packets_total": tx_p,
        "rx_packets_total": rx_p,
        "tx_bytes_per_player_sec": round(tx_b / denom, 3),
        "rx_bytes_per_player_sec": round(rx_b / denom, 3),
        "tx_pps_per_player": round(tx_p / denom, 3),
        "rx_pps_per_player": round(rx_p / denom, 3),
    }


def summarize_chunkgen(initial_chunks: list[int], final_chunks: list[int],
                       wall_sec: float, warmup_sec: float | None = None) -> dict:
    if len(initial_chunks) != len(final_chunks):
        raise ValueError("initial_chunks and final_chunks length mismatch")
    if not math.isfinite(wall_sec) or wall_sec <= 0:
        raise ValueError("wall_sec must be finite and positive")
    if any(f < i or i < 0 for i, f in zip(initial_chunks, final_chunks)):
        raise ValueError("Chunk counts must be non-negative and non-decreasing")
    init_total = sum(initial_chunks)
    final_total = sum(final_chunks)
    during_total = final_total - init_total
    return {
        "chunks_initial_total": init_total,
        "chunks_final_total": final_total,
        "chunks_during_measurement_total": during_total,
        "chunkgen_chunks_per_sec": round(during_total / wall_sec, 3),
        "initial_chunks_per_sec": (
            round(init_total / warmup_sec, 3)
            if warmup_sec is not None and warmup_sec > 0
            else None
        ),
    }


def summarize_world_io(startup_time_ms: float, world_load_ms: float | None,
                       world_save_ms: float | None, saved_dirty_chunks: int | None,
                       persistence: bool, reload_world_load_ms: float | None = None) -> dict:
    for name, val in (
        ("startup_time_ms", startup_time_ms),
        ("world_load_ms", world_load_ms),
        ("world_save_ms", world_save_ms),
        ("reload_world_load_ms", reload_world_load_ms),
    ):
        if val is not None and (not math.isfinite(val) or val < 0):
            raise ValueError(f"{name} must be finite and non-negative")
    if saved_dirty_chunks is not None and saved_dirty_chunks < 0:
        raise ValueError("saved_dirty_chunks must be non-negative")
    return {
        "startup_time_ms": round(startup_time_ms, 3),
        "world_load_ms": round(world_load_ms, 3) if world_load_ms is not None else None,
        "world_save_ms": round(world_save_ms, 3) if world_save_ms is not None else None,
        "reload_world_load_ms": round(reload_world_load_ms, 3) if reload_world_load_ms is not None else None,
        "saved_dirty_chunks": saved_dirty_chunks,
        "persistence": persistence,
    }


def build_oracle_report(engine: str, workload_spec: dict, metrics: dict,
                        binary_path: str | None = None,
                        execution_slot: str = "exclusive") -> dict:
    """Create a normalized benchmark report for Java 26.3 or BDS 1.26.66 oracles."""
    if engine not in ("java_26.3_oracle", "bds_26.66_oracle"):
        raise ValueError("Oracle engine must be 'java_26.3_oracle' or 'bds_26.66_oracle'")
    spec = dict(workload_spec)
    spec.setdefault("version", "oracle_bench_v1")
    report = {
        "ok": True,
        "provenance": build_provenance(engine=engine, binary=binary_path, execution_slot=execution_slot),
        "workload_spec": spec,
        "workload_fingerprint": workload_fingerprint(spec),
        "measurement_mode": f"{engine}_normalized",
    }
    report.update(metrics)
    return report


def oracle_level_type_for_world(world_type: str) -> str:
    """Map LivingWorld world_type names to Vanilla Java 26.3 server.properties level-type."""
    return "minecraft:normal" if world_type == "overworld" else "minecraft:flat"


def validate_zero_bot_oracle_workload(workload_spec: dict) -> None:
    """Fail closed if a 0-bot Java oracle capture is asked to impersonate a bot/lava/chunkgen workload."""
    if not isinstance(workload_spec, dict):
        raise ValueError("Oracle workload_spec must be a JSON object")
    for key in ("bots", "java_bots", "client_count"):
        val = workload_spec.get(key)
        if isinstance(val, (int, float)) and not isinstance(val, bool) and val > 0:
            raise ValueError(
                f"0-bot --run-oracle only supports 0-bot idle/world_io workloads (got {key}={int(val)}); "
                "refusing to stamp a multi-bot workload_fingerprint onto a 0-bot Java oracle report"
            )
    version = workload_spec.get("version")
    workload = workload_spec.get("workload")
    if version in ("lava_contact_v1", "chunkgen_v1") or workload in ("lava", "chunkgen"):
        raise ValueError(
            f"0-bot --run-oracle cannot replicate workload={workload or version!r} without equivalent bot traffic"
        )


def build_java_oracle_report_from_telemetry(
    tick_query_output: str,
    workload_spec: dict,
    startup_seconds: float | None = None,
    log_text: str | None = None,
    rss_samples: list[int] | None = None,
    peak_rss_bytes: int | None = None,
    jar_path: str | None = None,
    execution_slot: str = "exclusive",
) -> dict:
    """Normalize Java 26.3 `/tick query`, startup, and RSS telemetry into an oracle report."""
    parsed = parse_java_oracle_tick_query(tick_query_output)
    boot_sec = startup_seconds
    if boot_sec is None and log_text:
        boot_sec = parse_startup_seconds_from_log(log_text, engine="java_26.3_oracle")
    if boot_sec is not None and (not math.isfinite(boot_sec) or boot_sec < 0):
        raise ValueError("startup_seconds must be finite and non-negative")

    mean_ms = parsed["mspt_mean"]
    effective_tps = round(min(20.0, 1000.0 / mean_ms), 4) if mean_ms > 0 else 20.0
    metrics: dict = {
        "mspt_mean": parsed["mspt_mean"],
        "mspt_p50": parsed["mspt_p50"],
        "mspt_p95": parsed["mspt_p95"],
        "mspt_p99": parsed["mspt_p99"],
        "sample_count": parsed["sample_count"],
        "effective_tps": effective_tps,
        "tick_query_measurement_mode": parsed["measurement_mode"],
        "oracle_bots": 0,
        "oracle_equivalence_verified": True,
    }
    if boot_sec is not None:
        startup_ms = round(boot_sec * 1000.0, 3)
        metrics["startup_time_ms"] = startup_ms
        metrics["world_io"] = summarize_world_io(
            startup_time_ms=startup_ms,
            world_load_ms=startup_ms,
            world_save_ms=None,
            saved_dirty_chunks=None,
            persistence=bool(workload_spec.get("persistence", False)),
        )
    if rss_samples or peak_rss_bytes is not None:
        mem_summary = summarize_rss(
            rss_samples or [],
            peak_bytes=peak_rss_bytes,
            chunk_source="oracle_process",
        )
        metrics["memory_summary"] = mem_summary
        if mem_summary["rss_peak_bytes"] is not None:
            metrics["rss_peak_bytes"] = mem_summary["rss_peak_bytes"]
    return build_oracle_report(
        "java_26.3_oracle",
        workload_spec,
        metrics,
        binary_path=jar_path,
        execution_slot=execution_slot,
    )


def capture_java_oracle_report(
    workload_spec: dict,
    jar_path: str | None = None,
    port: int = 39657,
    seed: int = 12345,
    world_type: str = "superflat",
    memory: str = "1G",
    java_bin: str = "java",
    settle_sec: float = 6.0,
    execution_slot: str = "exclusive",
    boot_timeout: float = 90.0,
) -> dict:
    """Launch official Java 26.3 server.jar via run_java_oracle.py and capture /tick query telemetry."""
    if not math.isfinite(settle_sec) or settle_sec < 0:
        raise ValueError("--oracle-settle-sec must be finite and non-negative")
    validate_zero_bot_oracle_workload(workload_spec)
    oracle_dir = str(Path(__file__).resolve().parents[1] / "oracle")
    if oracle_dir not in sys.path:
        sys.path.insert(0, oracle_dir)
    from run_java_oracle import JavaOracleServer  # noqa: E402

    level_type = oracle_level_type_for_world(world_type)
    rss_samples: list[int] = []
    peak_rss: int | None = None

    with JavaOracleServer(
        jar_path=jar_path,
        seed=seed,
        port=port,
        level_type=level_type,
        gamemode="creative",
        difficulty="normal",
        memory=memory,
        java_bin=java_bin,
        boot_timeout=boot_timeout,
    ) as oracle:
        deadline = time.monotonic() + settle_sec
        while True:
            if oracle.proc is not None:
                rss = sample_process_rss_bytes(oracle.proc.pid)
                if rss is not None:
                    rss_samples.append(rss[0])
                    peak_rss = max(peak_rss or 0, rss[1])
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            time.sleep(min(0.5, remaining))

        tick_out = oracle.send_command("tick query", wait_pattern=JAVA_TICK_PCT_RE, timeout=15.0)
        if oracle.proc is not None:
            rss = sample_process_rss_bytes(oracle.proc.pid)
            if rss is not None:
                rss_samples.append(rss[0])
                peak_rss = max(peak_rss or 0, rss[1])
        boot_sec = oracle.boot_seconds
        resolved_jar = oracle.jar_path
        full_log = "\n".join(oracle.logs)

    return build_java_oracle_report_from_telemetry(
        tick_query_output=tick_out,
        workload_spec=workload_spec,
        startup_seconds=boot_sec,
        log_text=full_log,
        rss_samples=rss_samples,
        peak_rss_bytes=peak_rss,
        jar_path=resolved_jar,
        execution_slot=execution_slot,
    )


def run_oracle_comparison_pipeline(
    lw_report: dict,
    oracle_capture_fn,
    regression_threshold: float = DEFAULT_REGRESSION_THRESHOLD,
    allow_shared_load: bool = False,
) -> dict:
    """Run Java 26.3 oracle capture and compare against a LivingWorld report."""
    if not isinstance(lw_report, dict) or not lw_report.get("ok"):
        err = lw_report.get("error") if isinstance(lw_report, dict) else "invalid LivingWorld report"
        raise ValueError(f"Cannot run oracle comparison against failed LivingWorld report: {err}")
    spec = lw_report.get("workload_spec")
    if not isinstance(spec, dict) or workload_fingerprint(spec) != lw_report.get("workload_fingerprint"):
        raise ValueError("LivingWorld report lacks a valid workload_spec/workload_fingerprint for oracle capture")
    validate_zero_bot_oracle_workload(spec)
    oracle_report = oracle_capture_fn(spec)
    comparison = compare_reports(
        oracle_report,
        lw_report,
        regression_threshold=regression_threshold,
        require_workload_match=True,
        allow_shared_load=allow_shared_load,
    )
    return {
        "ok": comparison["ok"],
        "mode": "run_oracle_side_by_side",
        "comparison_mode": comparison["comparison_mode"],
        "gate_status": comparison["gate_status"],
        "timing_gate_valid": comparison["timing_gate_valid"],
        "workload_fingerprint": comparison["workload_fingerprint"],
        "comparison": comparison,
        "oracle_report": oracle_report,
        "livingworld_report": lw_report,
    }


def _extract_comparable_metrics(report: dict) -> dict[str, float]:
    out: dict[str, float] = {}
    for key in METRIC_LOWER_IS_BETTER:
        val = report.get(key)
        if isinstance(val, (int, float)) and not isinstance(val, bool) and math.isfinite(val):
            out[key] = float(val)
    # Also pull nested section metrics if not already flattened at top level.
    nested_map = (
        ("join_summary", "join_ms_p95", "join_ms_p95"),
        ("chunkgen_summary", "chunkgen_chunks_per_sec", "chunkgen_chunks_per_sec"),
        ("world_io", "startup_time_ms", "startup_time_ms"),
        ("world_io", "world_load_ms", "world_load_ms"),
        ("world_io", "world_save_ms", "world_save_ms"),
        ("memory_summary", "rss_peak_bytes", "rss_peak_bytes"),
        ("memory_summary", "bytes_per_loaded_chunk", "bytes_per_loaded_chunk"),
        ("memory_summary", "bytes_per_entity", "bytes_per_entity"),
        ("network_summary", "rx_bytes_per_player_sec", "net_rx_bytes_per_player_sec"),
        ("network_summary", "tx_bytes_per_player_sec", "net_tx_bytes_per_player_sec"),
        ("network_summary", "rx_pps_per_player", "net_rx_pps_per_player"),
        ("network_summary", "tx_pps_per_player", "net_tx_pps_per_player"),
    )
    for section, subkey, flatkey in nested_map:
        if flatkey not in out and isinstance(report.get(section), dict):
            val = report[section].get(subkey)
            if isinstance(val, (int, float)) and not isinstance(val, bool) and math.isfinite(val):
                out[flatkey] = float(val)
    return out


def compare_reports(baseline: dict, candidate: dict,
                    regression_threshold: float = DEFAULT_REGRESSION_THRESHOLD,
                    require_workload_match: bool = True,
                    allow_shared_load: bool = False) -> dict:
    """Compare two benchmark reports (LivingWorld vs main baseline, Java 26.3 oracle, or BDS oracle)."""
    if not isinstance(baseline, dict) or not isinstance(candidate, dict):
        raise ValueError("Both baseline and candidate reports must be JSON objects")
    if not math.isfinite(regression_threshold) or regression_threshold < 0:
        raise ValueError("regression_threshold must be finite and non-negative")
    if require_workload_match:
        verify_workload_match(candidate, baseline)

    base_prov = baseline.get("provenance") if isinstance(baseline.get("provenance"), dict) else {}
    cand_prov = candidate.get("provenance") if isinstance(candidate.get("provenance"), dict) else {}
    base_engine = base_prov.get("engine", "livingworld")
    cand_engine = cand_prov.get("engine", "livingworld")
    base_slot = base_prov.get("execution_slot", "exclusive")
    cand_slot = cand_prov.get("execution_slot", "exclusive")

    if base_engine == "livingworld" and cand_engine == "livingworld":
        mode = "livingworld_vs_livingworld"
    elif base_engine == "java_26.3_oracle":
        mode = "livingworld_vs_java_26.3_oracle"
    elif base_engine == "bds_26.66_oracle":
        mode = "livingworld_vs_bds_26.66_oracle"
    else:
        mode = f"{cand_engine}_vs_{base_engine}"

    timing_gate_valid = (base_slot == "exclusive" and cand_slot == "exclusive") or allow_shared_load
    base_metrics = _extract_comparable_metrics(baseline)
    cand_metrics = _extract_comparable_metrics(candidate)
    shared_keys = sorted(set(base_metrics) & set(cand_metrics))
    if not shared_keys:
        raise ValueError("No overlapping numeric metrics found between baseline and candidate reports")

    comparisons: dict[str, dict] = {}
    regressions: list[str] = []
    oracle_misses: list[str] = []
    for key in shared_keys:
        b = base_metrics[key]
        c = cand_metrics[key]
        lower_better = METRIC_LOWER_IS_BETTER[key]
        delta = c - b
        pct = ((delta / b) * 100.0) if b != 0 else (0.0 if c == 0 else math.inf)
        if lower_better:
            regressed = (b > 0 and (c - b) / b > regression_threshold) or (b == 0 and c > 0)
            beats_or_matches = c <= b
        else:
            regressed = (b > 0 and (b - c) / b > regression_threshold)
            beats_or_matches = c >= b
        comparisons[key] = {
            "baseline": round(b, 6),
            "candidate": round(c, 6),
            "delta": round(delta, 6),
            "pct_change": round(pct, 3) if math.isfinite(pct) else None,
            "direction": "lower_is_better" if lower_better else "higher_is_better",
            "within_regression_budget": not regressed,
            "beats_or_matches_baseline": beats_or_matches,
        }
        if regressed:
            regressions.append(key)
        if not beats_or_matches:
            oracle_misses.append(key)

    proxy_comparison: dict[str, dict] = {}
    base_proxies = baseline.get("deterministic_proxies")
    cand_proxies = candidate.get("deterministic_proxies")
    if isinstance(base_proxies, dict) and isinstance(cand_proxies, dict):
        for pkey in sorted(set(base_proxies) & set(cand_proxies)):
            bv, cv = base_proxies[pkey], cand_proxies[pkey]
            proxy_comparison[pkey] = {
                "baseline": bv,
                "candidate": cv,
                "equal": bv == cv,
            }

    if not timing_gate_valid:
        gate_status = "pending_exclusive_slot" if not regressions else "pending_exclusive_slot_regression"
        ok = not regressions
    elif mode == "livingworld_vs_livingworld":
        gate_status = "pass" if not regressions else "fail_regression_budget"
        ok = not regressions
    else:
        gate_status = "pass_oracle_target" if not oracle_misses else "below_oracle_target"
        ok = not oracle_misses

    return {
        "ok": ok,
        "comparison_mode": mode,
        "gate_status": gate_status,
        "timing_gate_valid": timing_gate_valid,
        "regression_threshold_pct": round(regression_threshold * 100.0, 2),
        "workload_fingerprint": candidate.get("workload_fingerprint"),
        "baseline_provenance": base_prov,
        "candidate_provenance": cand_prov,
        "metrics": comparisons,
        "regressions": regressions,
        "oracle_misses": oracle_misses,
        "deterministic_proxy_comparison": proxy_comparison,
    }


def _pool_arm_tick_mspt(arm_reports: list[dict]) -> dict | None:
    """Pool raw tick_samples across arm trials if available, computing full percentiles and dispersion."""
    pooled_ms: list[float] = []
    for rep in arm_reports:
        raw = rep.get("tick_samples")
        if not isinstance(raw, list) or not raw:
            return None
        for sample in raw:
            if not isinstance(sample, dict) or "work_ns" not in sample:
                return None
            pooled_ms.append(float(sample["work_ns"]) / 1_000_000.0)
    if not pooled_ms:
        return None
    s = sorted(pooled_ms)
    disp = compute_dispersion(s, digits=6)
    return {
        "sample_count": len(s),
        "mspt_mean": round(statistics.fmean(s), 6),
        "mspt_stdev": disp["stdev"],
        "mspt_p25": disp["p25"],
        "mspt_p50": round(percentile(s, 50), 6),
        "mspt_p75": disp["p75"],
        "mspt_iqr": disp["iqr"],
        "mspt_cv": disp["cv"],
        "mspt_p95": round(percentile(s, 95), 6),
        "mspt_p99": round(percentile(s, 99), 6),
        "mspt_min": round(s[0], 6),
        "mspt_max": round(s[-1], 6),
        "ticks_over_50ms": sum(x > TARGET_TICK_MS for x in s),
    }


def summarize_abba(
    runs: list[dict],
    regression_threshold: float = DEFAULT_REGRESSION_THRESHOLD,
    allow_shared_load: bool = False,
) -> dict:
    """Analyze balanced A->B->B->A interleaved benchmark runs with paired deltas and dispersion."""
    if not isinstance(runs, list) or len(runs) < 4 or len(runs) % 4 != 0:
        raise ValueError("A/B/B/A requires a non-empty multiple of 4 runs (A1, B1, B2, A2 per round)")
    if not math.isfinite(regression_threshold) or regression_threshold < 0:
        raise ValueError("regression_threshold must be finite and non-negative")

    expected_pattern = ("A", "B", "B", "A")
    schedule: list[str] = []
    arm_a_reports: list[dict] = []
    arm_b_reports: list[dict] = []
    pairs: list[tuple[dict, dict]] = []
    ref_report: dict | None = None
    slots: list[str] = []

    for blk in range(0, len(runs), 4):
        block = runs[blk:blk + 4]
        for idx, item in enumerate(block):
            if not isinstance(item, dict) or item.get("arm") != expected_pattern[idx]:
                raise ValueError(
                    f"A/B/B/A order violation at index {blk + idx}: "
                    f"expected arm {expected_pattern[idx]!r}, got {item.get('arm') if isinstance(item, dict) else None!r}"
                )
            rep = item.get("report")
            if not isinstance(rep, dict) or not rep.get("ok"):
                err = rep.get("error") if isinstance(rep, dict) else "invalid report"
                raise ValueError(f"A/B/B/A run {item.get('slot', blk + idx)} failed: {err}")
            if ref_report is None:
                verify_workload_match(rep, rep)
                ref_report = rep
            else:
                verify_workload_match(rep, ref_report)
            prov = rep.get("provenance") if isinstance(rep.get("provenance"), dict) else {}
            slots.append(prov.get("execution_slot", "exclusive"))
            schedule.append(str(item.get("slot") or f"{item['arm']}{blk // 2 + (1 if idx < 2 else 2)}"))
        a1, b1, b2, a2 = (b["report"] for b in block)
        arm_a_reports.extend((a1, a2))
        arm_b_reports.extend((b1, b2))
        pairs.append((a1, b1))
        pairs.append((a2, b2))

    timing_gate_valid = all(s == "exclusive" for s in slots) or allow_shared_load
    a_metrics_list = [_extract_comparable_metrics(r) for r in arm_a_reports]
    b_metrics_list = [_extract_comparable_metrics(r) for r in arm_b_reports]
    shared_keys = sorted(
        set.intersection(*(set(m) for m in (*a_metrics_list, *b_metrics_list)))
    )
    if not shared_keys:
        raise ValueError("No overlapping numeric metrics found across A/B/B/A runs")

    metrics_out: dict[str, dict] = {}
    regressions: list[str] = []
    for key in shared_keys:
        lower_better = METRIC_LOWER_IS_BETTER[key]
        a_vals = [m[key] for m in a_metrics_list]
        b_vals = [m[key] for m in b_metrics_list]
        a_sorted = sorted(a_vals)
        b_sorted = sorted(b_vals)
        a_disp = compute_dispersion(a_sorted, digits=6)
        b_disp = compute_dispersion(b_sorted, digits=6)
        a_mean = statistics.fmean(a_vals)
        b_mean = statistics.fmean(b_vals)
        delta_mean = b_mean - a_mean
        pct_mean = ((delta_mean / a_mean) * 100.0) if a_mean != 0 else (0.0 if b_mean == 0 else math.inf)

        paired_deltas: list[float] = []
        paired_pcts: list[float] = []
        pair_regressed_flags: list[bool] = []
        for rep_a, rep_b in pairs:
            va = _extract_comparable_metrics(rep_a)[key]
            vb = _extract_comparable_metrics(rep_b)[key]
            pd = vb - va
            paired_deltas.append(pd)
            pp = ((pd / va) * 100.0) if va != 0 else (0.0 if vb == 0 else math.inf)
            if math.isfinite(pp):
                paired_pcts.append(pp)
            if lower_better:
                pair_regressed_flags.append((va > 0 and (vb - va) / va > regression_threshold) or (va == 0 and vb > 0))
            else:
                pair_regressed_flags.append(va > 0 and (va - vb) / va > regression_threshold)

        if lower_better:
            pooled_regressed = (a_mean > 0 and (b_mean - a_mean) / a_mean > regression_threshold) or (a_mean == 0 and b_mean > 0)
            beats_or_matches = b_mean <= a_mean
        else:
            pooled_regressed = a_mean > 0 and (a_mean - b_mean) / a_mean > regression_threshold
            beats_or_matches = b_mean >= a_mean

        consistent_regression = pooled_regressed and all(pair_regressed_flags)
        metrics_out[key] = {
            "direction": "lower_is_better" if lower_better else "higher_is_better",
            "baseline_mean": round(a_mean, 6),
            "baseline_stdev": a_disp["stdev"],
            "baseline_iqr": a_disp["iqr"],
            "baseline_min": round(a_sorted[0], 6),
            "baseline_max": round(a_sorted[-1], 6),
            "baseline_values": [round(v, 6) for v in a_vals],
            "candidate_mean": round(b_mean, 6),
            "candidate_stdev": b_disp["stdev"],
            "candidate_iqr": b_disp["iqr"],
            "candidate_min": round(b_sorted[0], 6),
            "candidate_max": round(b_sorted[-1], 6),
            "candidate_values": [round(v, 6) for v in b_vals],
            "delta_mean": round(delta_mean, 6),
            "pct_change_mean": round(pct_mean, 3) if math.isfinite(pct_mean) else None,
            "paired_deltas": [round(d, 6) for d in paired_deltas],
            "paired_pct_changes": [round(p, 3) for p in paired_pcts],
            "paired_delta_stdev": round(statistics.stdev(paired_deltas), 6) if len(paired_deltas) >= 2 else 0.0,
            "within_regression_budget": not consistent_regression,
            "beats_or_matches_baseline": beats_or_matches,
        }
        if consistent_regression:
            regressions.append(key)

    if not timing_gate_valid:
        gate_status = "pending_exclusive_slot" if not regressions else "pending_exclusive_slot_regression"
        ok = not regressions
    else:
        gate_status = "pass" if not regressions else "fail_regression_budget"
        ok = not regressions

    return {
        "ok": ok,
        "mode": "abba_interleaved",
        "comparison_mode": "livingworld_vs_livingworld_abba",
        "rounds": len(runs) // 4,
        "schedule": schedule,
        "gate_status": gate_status,
        "timing_gate_valid": timing_gate_valid,
        "regression_threshold_pct": round(regression_threshold * 100.0, 2),
        "workload_fingerprint": ref_report.get("workload_fingerprint") if ref_report else None,
        "baseline_provenance": arm_a_reports[0].get("provenance"),
        "candidate_provenance": arm_b_reports[0].get("provenance"),
        "arm_a_pooled_mspt": _pool_arm_tick_mspt(arm_a_reports),
        "arm_b_pooled_mspt": _pool_arm_tick_mspt(arm_b_reports),
        "metrics": metrics_out,
        "regressions": regressions,
        "runs": runs,
    }


def write_bench_config(cfg_path: Path, java_port: int, bedrock_port: int,
                       world_type: str, bots: int, lava_trial: bool = False,
                       seed: int = 12345, view_distance: int = 4,
                       simulation_distance: int = 4, persistence: bool = False):
    cfg_path.parent.mkdir(parents=True, exist_ok=True)
    cfg_path.write_text(
        "serverName: LivingWorldBench\n"
        "motd: MSPT Benchmark\n"
        'pluginsDir: ""\n'
        "defaultGamemode: 1\n"
        "world:\n"
        f"  type: {world_type}\n"
        f"  seed: {seed}\n"
        f"  persistence: {'true' if persistence else 'false'}\n"
        "  directory: worlds\n"
        "  difficulty: normal\n"
        "  spawnMobs: true\n"
        "  weatherCycle: false\n"
        "java:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {java_port}\n"
        "  onlineMode: false\n"
        f"  maxPlayers: {max(2, bots)}\n"
        f"  viewDistance: {view_distance}\n"
        f"  simulationDistance: {simulation_distance}\n"
        "  skinSource: none\n"
        "bedrock:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {bedrock_port}\n"
        "  authDisabled: true\n"
        f"  viewDistance: {view_distance}\n",
        encoding="utf-8",
    )
    if lava_trial:
        # Both roles issue their own teleport; this also guarantees the
        # existing command path sends each role its position synchronization.
        (cfg_path.parent / "ops.txt").write_text("BenchBot0\nBenchBot1\n", encoding="utf-8")


class ScheduledJavaBot(Java263Bot):
    """Serialize writes from the receiver and benchmark scheduler, with TX/RX accounting."""

    def __init__(self, *args, **kwargs):
        self.send_lock = threading.RLock()
        self.net_lock = threading.Lock()
        self.tx_packets = 0
        self.tx_bytes = 0
        self.rx_packets = 0
        self.rx_bytes = 0
        self._rx_off = 0
        self._rx_yielded = False
        super().__init__(*args, **kwargs)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        try:
            self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024 * 1024)
        except OSError:
            pass

    def net_snapshot(self) -> dict[str, int]:
        return {
            "tx_packets": self.tx_packets,
            "tx_bytes": self.tx_bytes,
            "rx_packets": self.rx_packets,
            "rx_bytes": self.rx_bytes,
        }

    @staticmethod
    def encode_move_coalesced_wire(x: float, y: float, z: float, on_ground: bool = True,
                                   compression_threshold: int = -1) -> bytes:
        """Encode MovePlayerPos (0x1E) + ClientTickEnd (0x0D) into one coalesced wire buffer."""
        flags = 1 if on_ground else 0
        payload = struct.pack(">dddB", x, y, z, flags)
        if compression_threshold < 0:
            return b"\x1a\x1e" + payload + b"\x01\x0d"
        move_inner = b"\x1e" + payload
        if len(move_inner) >= compression_threshold:
            move_frame = encode_varint(len(move_inner)) + zlib.compress(move_inner)
        else:
            move_frame = b"\x00" + move_inner
        move_wire = encode_varint(len(move_frame)) + move_frame
        tick_inner = b"\x0d"
        if 1 >= compression_threshold:
            tick_frame = b"\x01" + zlib.compress(tick_inner)
        else:
            tick_frame = b"\x00\x0d"
        tick_wire = encode_varint(len(tick_frame)) + tick_frame
        return move_wire + tick_wire

    def _send_all_nonblocking_safe(self, data: bytes):
        view = memoryview(data)
        total = len(data)
        sent = 0
        sock = self.sock
        send_fn = sock.send
        while sent < total:
            try:
                n = send_fn(view[sent:])
                if n <= 0:
                    raise EOFError("Socket closed during send")
                sent += n
            except BlockingIOError:
                select.select([], [sock], [], 0.001)

    def send_wire_nonblocking_try(self, wire: bytes, packet_count: int = 2) -> memoryview | None:
        """Attempt one non-blocking write of pre-encoded wire bytes.

        Returns None when the full buffer is sent, or a remaining memoryview if the socket
        accepted a partial write or raised BlockingIOError so a batched dispatcher can retry
        without sleeping inside the per-bot loop.
        """
        with self.send_lock:
            sock = self.sock
            send_fn = getattr(sock, "send", None)
            if send_fn is None:
                sock.sendall(wire)
                self.tx_packets += packet_count
                self.tx_bytes += len(wire)
                return None
            total = len(wire)
            try:
                n = send_fn(wire)
            except BlockingIOError:
                return memoryview(wire)
            if n <= 0:
                raise EOFError("Socket closed during send")
            if n == total:
                self.tx_packets += packet_count
                self.tx_bytes += total
                return None
            return memoryview(wire)[n:]

    def send_wire_remaining_try(self, rem: memoryview, total_len: int,
                                packet_count: int = 2) -> memoryview | None:
        """Attempt to flush remaining bytes of an in-flight pre-encoded write."""
        with self.send_lock:
            try:
                n = self.sock.send(rem)
            except BlockingIOError:
                return rem
            if n <= 0:
                raise EOFError("Socket closed during send")
            if n == len(rem):
                self.tx_packets += packet_count
                self.tx_bytes += total_len
                return None
            return rem[n:]

    def send_packet(self, pid: int, payload: bytes = b""):
        with self.send_lock:
            inner = encode_varint(pid) + payload
            if self.compression_threshold >= 0:
                if len(inner) >= self.compression_threshold:
                    comp = zlib.compress(inner)
                    frame = encode_varint(len(inner)) + comp
                else:
                    frame = encode_varint(0) + inner
            else:
                frame = inner
            wire = encode_varint(len(frame)) + frame
            if hasattr(self.sock, "send"):
                self._send_all_nonblocking_safe(wire)
            else:
                self.sock.sendall(wire)
            with self.net_lock:
                self.tx_packets += 1
                self.tx_bytes += len(wire)

    def send_move_coalesced(self, x: float, y: float, z: float, on_ground: bool = True):
        """Send MovePlayerPos (0x1E) + ClientTickEnd (0x0D) in a single coalesced write."""
        wire = self.encode_move_coalesced_wire(x, y, z, on_ground, self.compression_threshold)
        with self.send_lock:
            if hasattr(self.sock, "send"):
                self._send_all_nonblocking_safe(wire)
            else:
                self.sock.sendall(wire)
            with self.net_lock:
                self.tx_packets += 2
                self.tx_bytes += len(wire)
        self.pos = [round(x, 3), round(y, 3), round(z, 3)]

    _FAST_PLAY_PIDS = frozenset((0x20, 0x2D, 0x3E, 0x0B, 0x32, 0x49, 0x2E))

    def drain_nonblocking(self, pause_flag: list[bool] | None = None,
                          max_packets: int = 4096) -> int:
        """Read available socket bytes and process complete frames with cooperative TX yield."""
        rx_buf = self.rx_buf
        recv_fn = self.sock.recv
        while True:
            if pause_flag is not None and pause_flag[0]:
                self._rx_yielded = True
                break
            try:
                chunk = recv_fn(262144)
            except BlockingIOError:
                break
            if not chunk:
                raise EOFError("Connection closed by server")
            rx_buf.extend(chunk)
            if len(chunk) < 262144:
                break
        buf_len = len(rx_buf)
        off = self._rx_off
        if off >= buf_len:
            if buf_len:
                rx_buf.clear()
                self._rx_off = 0
            self._rx_yielded = False
            return 0
        start_off = off
        drained = 0
        comp_thresh = self.compression_threshold
        fast_pids = self._FAST_PLAY_PIDS
        self._rx_yielded = False
        if comp_thresh >= 0:
            while off < buf_len and drained < max_packets:
                if pause_flag is not None and (drained & 127) == 0 and pause_flag[0]:
                    self._rx_yielded = True
                    break
                b0 = rx_buf[off]
                if b0 < 0x80:
                    end = off + 1 + b0
                    if end > buf_len:
                        break
                    pos = off + 1
                    if rx_buf[pos] == 0:
                        pb0 = rx_buf[pos + 1]
                        if pb0 < 0x80:
                            if pb0 == 0x2E:
                                self.chunks_received += 1
                            elif pb0 in fast_pids:
                                self._handle_play_packet(pb0, bytes(rx_buf[pos + 2:end]))
                        else:
                            pid = 0
                            pshift = 0
                            ppos = pos + 1
                            while ppos < end and pshift < 35:
                                pb = rx_buf[ppos]
                                ppos += 1
                                pid |= (pb & 0x7F) << pshift
                                if not (pb & 0x80):
                                    break
                                pshift += 7
                            if pid == 0x2E:
                                self.chunks_received += 1
                            elif pid in fast_pids:
                                self._handle_play_packet(pid, bytes(rx_buf[ppos:end]))
                    else:
                        frame = bytes(rx_buf[pos:end])
                        data_len, dpos = decode_varint_from_buf(frame, 0)
                        raw = frame[dpos:] if data_len == 0 else zlib.decompress(frame[dpos:])
                        pid, ppos = decode_varint_from_buf(raw, 0)
                        if pid == 0x2E:
                            self.chunks_received += 1
                        elif pid in fast_pids:
                            self._handle_play_packet(pid, raw[ppos:])
                    off = end
                    drained += 1
                    continue
                frame_len = 0
                shift = 0
                pos = off
                complete = False
                while pos < buf_len and shift < 35:
                    b = rx_buf[pos]
                    pos += 1
                    frame_len |= (b & 0x7F) << shift
                    if not (b & 0x80):
                        complete = True
                        break
                    shift += 7
                if not complete:
                    if pos - off >= 5:
                        raise ValueError("Frame length VarInt too long")
                    break
                if not 0 < frame_len <= 8 * 1024 * 1024:
                    raise ValueError(f"Invalid frame length {frame_len}")
                end = pos + frame_len
                if end > buf_len:
                    break
                if rx_buf[pos] == 0:
                    pb0 = rx_buf[pos + 1]
                    if pb0 < 0x80:
                        if pb0 == 0x2E:
                            self.chunks_received += 1
                        elif pb0 in fast_pids:
                            self._handle_play_packet(pb0, bytes(rx_buf[pos + 2:end]))
                    else:
                        pid, ppos = decode_varint_from_buf(rx_buf, pos + 1)
                        if pid == 0x2E:
                            self.chunks_received += 1
                        elif pid in fast_pids:
                            self._handle_play_packet(pid, bytes(rx_buf[ppos:end]))
                else:
                    frame = bytes(rx_buf[pos:end])
                    data_len, dpos = decode_varint_from_buf(frame, 0)
                    raw = frame[dpos:] if data_len == 0 else zlib.decompress(frame[dpos:])
                    pid, ppos = decode_varint_from_buf(raw, 0)
                    if pid == 0x2E:
                        self.chunks_received += 1
                    elif pid in fast_pids:
                        self._handle_play_packet(pid, raw[ppos:])
                off = end
                drained += 1
        else:
            while off < buf_len and drained < max_packets:
                if pause_flag is not None and (drained & 127) == 0 and pause_flag[0]:
                    self._rx_yielded = True
                    break
                b0 = rx_buf[off]
                if b0 < 0x80:
                    end = off + 1 + b0
                    if end > buf_len:
                        break
                    pos = off + 1
                else:
                    frame_len = 0
                    shift = 0
                    pos = off
                    complete = False
                    while pos < buf_len and shift < 35:
                        b = rx_buf[pos]
                        pos += 1
                        frame_len |= (b & 0x7F) << shift
                        if not (b & 0x80):
                            complete = True
                            break
                        shift += 7
                    if not complete:
                        if pos - off >= 5:
                            raise ValueError("Frame length VarInt too long")
                        break
                    if not 0 < frame_len <= 8 * 1024 * 1024:
                        raise ValueError(f"Invalid frame length {frame_len}")
                    end = pos + frame_len
                    if end > buf_len:
                        break
                pb0 = rx_buf[pos]
                if pb0 < 0x80:
                    if pb0 == 0x2E:
                        self.chunks_received += 1
                    elif pb0 in fast_pids:
                        self._handle_play_packet(pb0, bytes(rx_buf[pos + 1:end]))
                else:
                    pid, ppos = decode_varint_from_buf(rx_buf, pos)
                    if pid == 0x2E:
                        self.chunks_received += 1
                    elif pid in fast_pids:
                        self._handle_play_packet(pid, bytes(rx_buf[ppos:end]))
                off = end
                drained += 1
        if drained >= max_packets and off < buf_len:
            self._rx_yielded = True
        consumed = off - start_off
        if off >= buf_len:
            rx_buf.clear()
            self._rx_off = 0
        elif off >= 262144 and (off << 1) >= buf_len:
            del rx_buf[:off]
            self._rx_off = 0
        else:
            self._rx_off = off
        if drained:
            self.rx_packets += drained
            self.rx_bytes += consumed
        return drained

    def recv_packet(self) -> tuple[int, bytes]:
        pid, data = super().recv_packet()
        body_len = len(encode_varint(pid)) + len(data)
        frame_len = len(encode_varint(body_len)) + body_len
        with self.net_lock:
            self.rx_packets += 1
            self.rx_bytes += frame_len
        return pid, data

    def move_to(self, x: float, y: float, z: float, on_ground: bool = True):
        with self.send_lock:
            super().move_to(x, y, z, on_ground)


class SelectorBotSlot:
    """Lightweight non-blocking bot state driven by BotSelectorPool (no per-bot thread)."""

    def __init__(self, port: int, index: int, chunkgen_mode: bool = False):
        self.port = port
        self.index = index
        self.name = f"BenchBot{index}"
        self.ready = threading.Event()
        self.error: str | None = None
        self.moves = 0
        self.chunks_received = 0
        self.anchor: tuple[float, float, float] | None = None
        self.bot: ScheduledJavaBot | None = None
        self.chunkgen_mode = chunkgen_mode
        self.connect_start_ns: int = 0
        self.login_done_ns: int = 0
        self.ready_ns: int = 0
        self._alive = True
        self._wire_cache_key: tuple[tuple[float, float, float], int] | None = None
        self._wire_pair: tuple[bytes, bytes] | None = None
        self._pos_pair: tuple[list[float], list[float]] | None = None

    def is_alive(self) -> bool:
        return self._alive and self.error is None

    def snapshot_trace(self) -> list[dict]:
        return []

    def net_snapshot(self) -> dict[str, int]:
        if self.bot is None:
            return {"tx_packets": 0, "tx_bytes": 0, "rx_packets": 0, "rx_bytes": 0}
        return self.bot.net_snapshot()

    def join_record(self) -> dict:
        login_ms = max(0.0, (self.login_done_ns - self.connect_start_ns) / 1e6) if self.login_done_ns else 0.0
        total_ms = max(0.0, (self.ready_ns - self.connect_start_ns) / 1e6) if self.ready_ns else 0.0
        return {
            "name": self.name,
            "login_ms": round(login_ms, 3),
            "join_total_ms": round(total_ms, 3),
        }

    def preencode_movement_wires(self):
        """Pre-encode alternating movement + ClientTickEnd frames once anchor is known."""
        if self.chunkgen_mode or self.anchor is None or self.bot is None:
            return
        comp = self.bot.compression_threshold
        key = (self.anchor, comp)
        if self._wire_cache_key == key:
            return
        p0 = movement_position(self.anchor, 0)
        p1 = movement_position(self.anchor, 1)
        w0 = ScheduledJavaBot.encode_move_coalesced_wire(*p0, True, comp)
        w1 = ScheduledJavaBot.encode_move_coalesced_wire(*p1, True, comp)
        self._wire_pair = (w0, w1)
        self._pos_pair = (
            [round(p0[0], 3), round(p0[1], 3), round(p0[2], 3)],
            [round(p1[0], 3), round(p1[1], 3), round(p1[2], 3)],
        )
        self._wire_cache_key = key

    def get_movement_wire(self, step: int) -> tuple[bytes, list[float]]:
        if not self.ready.is_set() or self.anchor is None or self.bot is None:
            raise RuntimeError(f"{self.name}: not ready for scheduled movement")
        if not self.chunkgen_mode:
            comp = self.bot.compression_threshold
            if self._wire_cache_key != (self.anchor, comp):
                self.preencode_movement_wires()
            idx = step & 1
            return self._wire_pair[idx], self._pos_pair[idx]
        pos = chunkgen_position(self.anchor, step, self.index)
        wire = ScheduledJavaBot.encode_move_coalesced_wire(*pos, True, self.bot.compression_threshold)
        return wire, [round(pos[0], 3), round(pos[1], 3), round(pos[2], 3)]

    def send_movement_fast(self, step: int) -> int:
        wire, pos_list = self.get_movement_wire(step)
        bot = self.bot
        rem = bot.send_wire_nonblocking_try(wire, 2)
        if rem is not None:
            total_len = len(wire)
            while rem is not None:
                select.select([], [bot.sock], [], 0.001)
                rem = bot.send_wire_remaining_try(rem, total_len, 2)
        bot.pos = pos_list
        self.moves += 1
        return time.perf_counter_ns()

    def join(self, timeout: float | None = None):
        if self.bot is not None:
            self.bot.close()


def _set_current_thread_priority(priority: int) -> None:
    """Best-effort Win32 thread priority hint so telemetry reader & TX beat background RX."""
    if sys.platform != "win32":
        return
    try:
        import ctypes
        k32 = ctypes.windll.kernel32
        k32.SetThreadPriority(k32.GetCurrentThread(), int(priority))
    except Exception:
        pass


class BotSelectorPool:
    """Sharded non-blocking selector RX + pre-encoded single-thread batched TX dispatcher.

    Eliminates CPython GIL thrashing from spawning 100-300 per-bot polling threads by
    multiplexing up to 60 sockets per DefaultSelector thread, pre-encoding alternating
    coalesced movement + ClientTickEnd wire frames, cooperatively yielding RX decoding
    during tick-boundary TX bursts, and dispatching non-blocking socket writes directly
    without barrier wakeup or inter-worker GIL contention.
    """

    SOCKETS_PER_SELECTOR = 320
    BOTS_PER_TX_WORKER = 48
    MAX_TX_WORKERS = 8

    def __init__(self, port: int, count: int, stop: threading.Event,
                 chunkgen_mode: bool = False):
        self.port = port
        self.count = count
        self.stop = stop
        self.chunkgen_mode = chunkgen_mode
        self.clients: list[SelectorBotSlot] = [
            SelectorBotSlot(port, i, chunkgen_mode=chunkgen_mode) for i in range(count)
        ]
        self._selector_threads: list[threading.Thread] = []
        # Single-thread pre-encoded non-blocking dispatch avoids CPython GIL ping-pong and
        # Windows barrier wakeup overhead (~1.5-2.0ms vs ~5.9ms for 7 barrier workers).
        self._dispatch_workers = 1
        self._prev_switch_interval: float | None = None
        self._dispatching = False
        self._dispatch_flag: list[bool] = [False]
        self._rx_resume_event = threading.Event()
        self._rx_resume_event.set()
        self._connect_thread: threading.Thread | None = None
        self._tx_stop = False
        self._tx_threads: list[threading.Thread] = []
        self._tx_slices: list[tuple[int, list[SelectorBotSlot]]] = []
        self._tx_start_barrier: threading.Barrier | None = None
        self._tx_done_barrier: threading.Barrier | None = None
        self._tx_step: int = 0
        self._tx_sent_ns: list[int] = []
        self._tx_errors: list[BaseException | None] = []
        if self._dispatch_workers > 1:
            self._init_tx_workers()

    def _init_tx_workers(self):
        n = self.count
        w = self._dispatch_workers
        chunk = math.ceil(n / w)
        slices: list[tuple[int, list[SelectorBotSlot]]] = []
        for idx in range(0, n, chunk):
            slices.append((idx, self.clients[idx:idx + chunk]))
        self._dispatch_workers = len(slices)
        self._tx_slices = slices
        self._tx_errors = [None] * self._dispatch_workers
        if self._dispatch_workers <= 1:
            return
        self._tx_start_barrier = threading.Barrier(self._dispatch_workers)
        self._tx_done_barrier = threading.Barrier(self._dispatch_workers)
        for worker_idx in range(1, self._dispatch_workers):
            start_idx, slot_slice = slices[worker_idx]
            t = threading.Thread(
                target=self._tx_worker_loop,
                args=(worker_idx, start_idx, slot_slice),
                name=f"lw_tx_{worker_idx}",
                daemon=True,
            )
            self._tx_threads.append(t)
            t.start()

    def _dispatch_slice(self, start_idx: int, slot_slice: list[SelectorBotSlot],
                        step: int, sent_ns: list[int]):
        pending: list[tuple[SelectorBotSlot, memoryview, int, list[float], int]] = []
        perf_ns = time.perf_counter_ns
        for offset, slot in enumerate(slot_slice):
            wire, pos_list = slot.get_movement_wire(step)
            rem = slot.bot.send_wire_nonblocking_try(wire, 2)
            if rem is None:
                slot.bot.pos = pos_list
                slot.moves += 1
                sent_ns[start_idx + offset] = perf_ns()
            else:
                pending.append((slot, rem, len(wire), pos_list, start_idx + offset))
        while pending:
            socks = [item[0].bot.sock for item in pending]
            select.select([], socks, [], 0.001)
            still_pending: list[tuple[SelectorBotSlot, memoryview, int, list[float], int]] = []
            for slot, rem, total_len, pos_list, target_idx in pending:
                rem2 = slot.bot.send_wire_remaining_try(rem, total_len, 2)
                if rem2 is None:
                    slot.bot.pos = pos_list
                    slot.moves += 1
                    sent_ns[target_idx] = perf_ns()
                else:
                    still_pending.append((slot, rem2, total_len, pos_list, target_idx))
            pending = still_pending

    def _tx_worker_loop(self, worker_idx: int, start_idx: int, slot_slice: list[SelectorBotSlot]):
        start_b = self._tx_start_barrier
        done_b = self._tx_done_barrier
        while not self._tx_stop:
            try:
                start_b.wait()
            except threading.BrokenBarrierError:
                return
            if self._tx_stop:
                return
            try:
                self._dispatch_slice(start_idx, slot_slice, self._tx_step, self._tx_sent_ns)
                self._tx_errors[worker_idx] = None
            except BaseException as exc:
                self._tx_errors[worker_idx] = exc
            try:
                done_b.wait()
            except threading.BrokenBarrierError:
                return

    @property
    def selector_thread_count(self) -> int:
        return max(1, math.ceil(self.count / self.SOCKETS_PER_SELECTOR)) if self.count > 0 else 0

    @property
    def dispatch_worker_count(self) -> int:
        return self._dispatch_workers

    def start(self):
        if self.count <= 0:
            return
        self._connect_thread = threading.Thread(target=self._connect_and_serve, daemon=True)
        self._connect_thread.start()

    def _login_one(self, slot: SelectorBotSlot):
        if self.stop.is_set():
            return
        try:
            slot.connect_start_ns = time.perf_counter_ns()
            bot = ScheduledJavaBot("127.0.0.1", slot.port, slot.name, timeout=15.0)
            slot.bot = bot
            if not bot.login():
                raise RuntimeError(f"login failed: {bot.disconnected_reason}")
            slot.login_done_ns = time.perf_counter_ns()
            bot.sock.setblocking(False)
        except Exception as exc:
            if not self.stop.is_set():
                slot.error = f"{slot.name}: {exc}"
                slot._alive = False

    def _serve_shard(self, shard: list[SelectorBotSlot]):
        sel = selectors.DefaultSelector()
        registered: list[SelectorBotSlot] = []
        dispatch_flag = self._dispatch_flag
        resume_ev = self._rx_resume_event
        try:
            for slot in shard:
                if slot.bot is not None and slot.error is None:
                    try:
                        sel.register(slot.bot.sock, selectors.EVENT_READ, slot)
                        registered.append(slot)
                    except Exception as exc:
                        slot.error = f"{slot.name}: selector register failed: {exc}"
                        slot._alive = False
            # Drain any packets already buffered during login before waiting.
            for slot in registered:
                self._process_readable(slot, sel)
            pending_buffered: list[SelectorBotSlot] = []
            while not self.stop.is_set() and sel.get_map():
                if dispatch_flag[0]:
                    resume_ev.wait(timeout=0.05)
                    continue
                events = sel.select(timeout=0.0 if pending_buffered else 0.005)
                if pending_buffered:
                    seen: set[int] = set()
                    work: list[SelectorBotSlot] = []
                    for slot in pending_buffered:
                        sid = slot.index
                        if sid not in seen:
                            seen.add(sid)
                            work.append(slot)
                    for key, _ in events:
                        slot = key.data
                        sid = slot.index
                        if sid not in seen:
                            seen.add(sid)
                            work.append(slot)
                    pending_buffered = []
                else:
                    work = [key.data for key, _ in events]
                for slot in work:
                    if dispatch_flag[0]:
                        pending_buffered.append(slot)
                        continue
                    self._process_readable(slot, sel)
                    if slot.bot is not None and getattr(slot.bot, "_rx_yielded", False):
                        pending_buffered.append(slot)
        finally:
            try:
                sel.close()
            except Exception:
                pass
            for slot in shard:
                slot._alive = False
                if slot.bot is not None:
                    slot.bot.close()

    def _process_readable(self, slot: SelectorBotSlot, sel: selectors.BaseSelector):
        bot = slot.bot
        if bot is None or slot.error is not None:
            return
        try:
            bot.drain_nonblocking(self._dispatch_flag)
            if bot.state != "play":
                raise RuntimeError(f"disconnected: {bot.disconnected_reason}")
            slot.chunks_received = bot.chunks_received
            if slot.anchor is None:
                if bot.player_eid >= 0 and bot._sent_player_loaded and slot.chunks_received > 0:
                    slot.anchor = tuple(bot.pos)
                    slot.preencode_movement_wires()
                    slot.ready_ns = time.perf_counter_ns()
                    slot.ready.set()
        except Exception as exc:
            if not self.stop.is_set():
                slot.error = f"{slot.name}: {exc}"
            slot._alive = False
            try:
                sel.unregister(bot.sock)
            except Exception:
                pass

    def _connect_and_serve(self):
        # Parallel bounded login (avoid 300 simultaneous threads while staying fast).
        login_workers = min(16, max(4, self.count))
        with ThreadPoolExecutor(max_workers=login_workers, thread_name_prefix="lw_login") as login_pool:
            list(login_pool.map(self._login_one, self.clients))
        if self.stop.is_set():
            return
        for i in range(0, self.count, self.SOCKETS_PER_SELECTOR):
            shard = self.clients[i:i + self.SOCKETS_PER_SELECTOR]
            t = threading.Thread(target=self._serve_shard, args=(shard,), daemon=True)
            self._selector_threads.append(t)
            t.start()

    def pause_rx(self):
        """Cooperatively pause selector RX threads so telemetry wakeup + TX run uncontended."""
        self._dispatching = True
        self._dispatch_flag[0] = True
        self._rx_resume_event.clear()

    def resume_rx(self):
        """Resume selector RX threads after tick-boundary processing/dispatch completes."""
        self._dispatching = False
        self._dispatch_flag[0] = False
        self._rx_resume_event.set()

    def dispatch_movements(self, step: int) -> tuple[int, ...]:
        """Dispatch one pre-encoded coalesced movement + ClientTickEnd per bot."""
        # Cooperatively pause selector RX threads so tick-boundary TX dispatch runs with
        # minimal GIL contention and completes well inside next-tick lead bounds.
        self.pause_rx()
        try:
            sent_ns = [0] * self.count
            if self._dispatch_workers <= 1:
                self._dispatch_slice(0, self.clients, step, sent_ns)
                return tuple(sent_ns)
            self._tx_step = step
            self._tx_sent_ns = sent_ns
            self._tx_start_barrier.wait()
            try:
                start0, slice0 = self._tx_slices[0]
                self._dispatch_slice(start0, slice0, step, sent_ns)
                self._tx_errors[0] = None
            except BaseException as exc:
                self._tx_errors[0] = exc
            self._tx_done_barrier.wait()
            for err in self._tx_errors:
                if err is not None:
                    raise err
            sent_ns.sort()
            return tuple(sent_ns)
        finally:
            self.resume_rx()

    def close(self):
        self.stop.set()
        self._dispatching = False
        self._dispatch_flag[0] = False
        self._rx_resume_event.set()
        self._tx_stop = True
        if self._tx_start_barrier is not None:
            self._tx_start_barrier.abort()
        if self._tx_done_barrier is not None:
            self._tx_done_barrier.abort()
        for t in self._tx_threads:
            t.join(timeout=2)
        if self._connect_thread is not None:
            self._connect_thread.join(timeout=5)
        for t in self._selector_threads:
            t.join(timeout=5)
        for slot in self.clients:
            if slot.bot is not None:
                slot.bot.close()
        if self._prev_switch_interval is not None:
            try:
                sys.setswitchinterval(self._prev_switch_interval)
            except Exception:
                pass
            self._prev_switch_interval = None


class LoadBot(threading.Thread):
    """Drain one Java client's packets; the main thread schedules movement."""

    def __init__(self, port: int, index: int, stop: threading.Event,
                 capture: bool = False, chunkgen_mode: bool = False):
        super().__init__(daemon=True)
        self.port = port
        self.index = index
        self.name = f"BenchBot{index}"
        self.stop = stop
        self.ready = threading.Event()
        self.error: str | None = None
        self.moves = 0
        self.chunks_received = 0
        self.anchor: tuple[float, float, float] | None = None
        self.bot: ScheduledJavaBot | None = None
        self.capture = capture
        self.chunkgen_mode = chunkgen_mode
        self.trace: list[dict] = []
        self.trace_lock = threading.Lock()
        self.connect_start_ns: int = 0
        self.login_done_ns: int = 0
        self.ready_ns: int = 0

    def snapshot_trace(self) -> list[dict]:
        with self.trace_lock:
            return self.trace[:]

    def net_snapshot(self) -> dict[str, int]:
        if self.bot is None:
            return {"tx_packets": 0, "tx_bytes": 0, "rx_packets": 0, "rx_bytes": 0}
        return self.bot.net_snapshot()

    def join_record(self) -> dict:
        login_ms = max(0.0, (self.login_done_ns - self.connect_start_ns) / 1e6) if self.login_done_ns else 0.0
        total_ms = max(0.0, (self.ready_ns - self.connect_start_ns) / 1e6) if self.ready_ns else 0.0
        return {
            "name": self.name,
            "login_ms": round(login_ms, 3),
            "join_total_ms": round(total_ms, 3),
        }

    def send_command(self, command: str) -> int:
        if not self.ready.is_set() or self.bot is None:
            raise RuntimeError(f"{self.name}: not ready for command")
        self.bot.send_command(command)
        return time.perf_counter_ns()

    def send_movement(self, step: int) -> int:
        if not self.ready.is_set() or self.anchor is None or self.bot is None:
            raise RuntimeError(f"{self.name}: not ready for scheduled movement")
        if self.chunkgen_mode:
            pos = chunkgen_position(self.anchor, step, self.index)
        else:
            pos = movement_position(self.anchor, step)
        self.bot.move_to(*pos)
        self.moves += 1
        return time.perf_counter_ns()

    def run(self):
        try:
            self.connect_start_ns = time.perf_counter_ns()
            self.bot = ScheduledJavaBot("127.0.0.1", self.port, self.name)
            if not self.bot.login():
                raise RuntimeError(f"login failed: {self.bot.disconnected_reason}")
            self.login_done_ns = time.perf_counter_ns()
            self.bot.sock.settimeout(0.01)
            while not self.stop.is_set():
                try:
                    pid, data = self.bot.recv_packet()
                except socket.timeout:
                    continue
                received_ns = time.perf_counter_ns() if self.capture else 0
                self.bot._handle_play_packet(pid, data)
                if self.capture and pid in LAVA_TRACE_PACKETS:
                    with self.trace_lock:
                        self.trace.append({"received_ns": received_ns, "packet": LAVA_TRACE_PACKETS[pid],
                                           "packet_id": pid, "payload": data.hex()})
                if self.bot.state != "play":
                    raise RuntimeError(f"disconnected: {self.bot.disconnected_reason}")
                self.chunks_received = self.bot.chunks_received
                if self.anchor is None:
                    if self.bot.player_eid < 0 or not self.bot._sent_player_loaded or not self.chunks_received:
                        continue
                    self.anchor = tuple(self.bot.pos)
                    self.ready_ns = time.perf_counter_ns()
                    self.ready.set()
        except Exception as exc:
            if not self.stop.is_set():
                self.error = f"{self.name}: {exc}"
        finally:
            if self.bot is not None:
                self.bot.close()


def check_bots(clients: list[LoadBot], require_ready: bool):
    for bot in clients:
        if bot.error:
            raise RuntimeError(bot.error)
        if require_ready and (not bot.ready.is_set() or not bot.is_alive()):
            raise RuntimeError(f"{bot.name}: not in play with chunks before scheduled workload; "
                               "increase --warmup-ticks")


def ensure_ports_available(java_port: int, bedrock_port: int):
    # Avoid accidentally connecting benchmark bots to a pre-existing server.
    if java_port == bedrock_port or not all(1 <= p <= 65535 for p in (java_port, bedrock_port)):
        raise ValueError("Choose distinct Java and Bedrock ports in the range 1..65535")
    for port, socktype in ((java_port, socket.SOCK_STREAM), (bedrock_port, socket.SOCK_DGRAM),
                           (bedrock_port, socket.SOCK_STREAM)):
        with socket.socket(socket.AF_INET, socktype) as sock:
            if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            sock.bind(("127.0.0.1", port))


def lava_schedule(warmup: int, ticks: int) -> dict[int, tuple[int, str, str]]:
    """Fixed commands: sender, command, expected reply substring."""
    fixture = [(0, "gamerule natural_health_regeneration false", "is now set to: false")]
    blocks = [(0, 98, 0, "stone"), (0, 100, 0, "air"), (0, 101, 0, "air"),
              (0, 99, 0, "stone")]
    blocks.extend((x, y, z, "stone") for y in (100, 101)
                  for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1)))
    blocks.extend(((0, 100, 0, "lava"), (2, 99, 0, "stone")))
    fixture.extend((0, f"setblock {x} {y} {z} minecraft:{block}", f"Set block at {x} {y} {z}")
                   for x, y, z, block in blocks)
    fixture.extend(((1, "tp BenchBot1 2 100 0.5", "Teleported BenchBot1"),
                    (0, "tp BenchBot0 0.5 100 0.5", "Teleported BenchBot0")))
    first = warmup - LAVA_SETUP_SETTLE - len(fixture) * LAVA_COMMAND_SPACING
    if first < 1:
        raise ValueError("Increase --warmup-ticks to allow the fixed lava fixture setup")
    schedule = {first + i * LAVA_COMMAND_SPACING: action for i, action in enumerate(fixture)}
    schedule[warmup] = (0, "gamemode survival BenchBot0", "Set gamemode of BenchBot0 to 0")
    schedule[warmup + ticks] = (0, "gamemode creative BenchBot0", "Set gamemode of BenchBot0 to 1")
    return schedule


def observed_health(trace: list[dict]) -> list[dict]:
    return [{"received_ns": p["received_ns"],
             "hp": round(struct.unpack_from(">f", bytes.fromhex(p["payload"]))[0], 3)}
            for p in trace if p["packet"] == "set_health"]


def command_reply(trace: list[dict], after_ns: int, expected: str) -> dict | None:
    return next((p for p in trace if p["received_ns"] >= after_ns
                 and p["packet"] == "system_chat" and expected.encode() in bytes.fromhex(p["payload"])), None)


def lava_observation(clients: list[LoadBot], commands: list[dict]) -> dict:
    """Validate actual nonlethal contact, without imposing a reference hit count."""
    victim, observer = clients
    traces = [bot.snapshot_trace() for bot in clients]
    if victim.bot is None or observer.bot is None:
        raise RuntimeError("Lava clients never joined")
    survival, creative = commands[-2:]
    victim_trace = traces[0]
    gm0 = struct.pack(">Bf", 3, 0.0).hex()
    gm1 = struct.pack(">Bf", 3, 1.0).hex()
    start = next((i for i, p in enumerate(victim_trace) if p["packet"] == "game_event"
                  and p["payload"] == gm0 and p["received_ns"] >= survival["received_ns"]), None)
    end = next((i for i, p in enumerate(victim_trace) if p["packet"] == "game_event"
                and p["payload"] == gm1 and p["received_ns"] >= creative["received_ns"]), None)
    if start is None or end is None or end <= start:
        raise ValueError("Missing or unordered survival/creative game-mode feedback")
    initial = observed_health(victim_trace[:start])
    during = observed_health(victim_trace[start:end])
    settled = observed_health(victim_trace[end:])
    if not initial or initial[-1]["hp"] != 20.0:
        raise ValueError("Fresh lava victim did not report full HP before survival")
    hp = 20.0
    hits = []
    for event in during:
        next_hp = event["hp"]
        if not math.isfinite(next_hp) or not 0 < next_hp <= hp:
            raise ValueError(f"Lava trial included death, healing or invalid HP: {hp} -> {next_hp}")
        if next_hp < hp:
            hits.append(dict(event, lost_hp=round(hp - next_hp, 3)))
        hp = next_hp
    if not hits or any(p["packet"] == "respawn" for p in victim_trace[start:]):
        raise ValueError("No actual nonlethal damage observed, or victim respawned")
    if any(p["hp"] != hp for p in settled):
        raise ValueError("Health changed after creative-mode feedback")
    counts = []
    for role, client, trace in zip(("victim", "observer"), clients, traces):
        window = [p for p in trace if p["received_ns"] >= survival["received_ns"]]
        addressed = [p for p in window if p["packet"] in ("damage_event", "hurt_animation")
                     and decode_varint_from_buf(bytes.fromhex(p["payload"]))[0] == victim.bot.player_eid]
        damage_events = []
        for p in addressed:
            if p["packet"] == "damage_event":
                payload = bytes.fromhex(p["payload"])
                _, pos = decode_varint_from_buf(payload)
                damage_type, _ = decode_varint_from_buf(payload, pos)
                damage_events.append(dict(p, damage_type_id=damage_type))
        counts.append({"role": role, "entity_id": client.bot.player_eid,
                       "victim_damage_events": len(damage_events),
                       "victim_damage_type_ids": [p["damage_type_id"] for p in damage_events],
                       "victim_hurt_animations": sum(p["packet"] == "hurt_animation" for p in addressed),
                       "victim_damage_event_interarrival_ms": [
                           round((b["received_ns"] - a["received_ns"]) / 1e6, 3)
                           for a, b in zip(damage_events, damage_events[1:])],
                       "packet_counts": dict(sorted((name, sum(p["packet"] == name for p in window))
                                                    for name in LAVA_TRACE_PACKETS.values()))})
    return {"initial_hp": 20.0, "final_hp": hp, "hp_loss_events": hits,
            "hp_loss_count": len(hits),
            "hp_loss_interarrival_ms": [round((b["received_ns"] - a["received_ns"]) / 1e6, 3)
                                         for a, b in zip(hits, hits[1:])],
            "health_packets_during_survival": during, "health_packets_after_creative": settled,
            "packet_observation_scope": "client TCP receive order and perf_counter_ns interarrival; "
                                        "not server enqueue ticks; includes settlement tail",
            "roles": counts}


def benchmark_binary(binary: str, ticks: int = 250, world_type: str = "superflat",
                     java_port: int = 39655, bedrock_port: int = 39632,
                     bots: int = 0, warmup_ticks: int = 200, lava_trial: bool = False,
                     profile: bool = False, chunkgen_mode: bool = False,
                     persistence: bool = False, seed: int = 12345,
                     view_distance: int = 4, simulation_distance: int = 4,
                     execution_slot: str = "exclusive",
                     work_dir: Path | None = None) -> dict:
    if lava_trial:
        if not LAVA_MIN_TICKS <= ticks <= LAVA_MAX_TICKS or bots != 2:
            raise ValueError("Lava trials require two bots and 20–32 measured ticks")
    elif ticks < MIN_BENCH_TICKS or warmup_ticks < 1 or not 0 <= bots <= MAX_BENCH_BOTS:
        raise ValueError(f"Require ticks >= {MIN_BENCH_TICKS}, warmup >= 1, and 0..{MAX_BENCH_BOTS} bots")
    if chunkgen_mode and bots < 1:
        raise ValueError("Chunkgen workload requires at least 1 bot")
    if execution_slot not in EXECUTION_SLOTS:
        raise ValueError(f"Unsupported execution_slot: {execution_slot}")
    schedule = lava_schedule(warmup_ticks, ticks) if lava_trial else {}
    binary = str(Path(binary).resolve(strict=True))
    ensure_ports_available(java_port, bedrock_port)
    stop = threading.Event()
    clients: list[LoadBot | SelectorBotSlot] = []
    bot_pool: BotSelectorPool | None = None
    tail = deque(maxlen=40)
    lines: queue.SimpleQueue = queue.SimpleQueue()
    total_ticks = warmup_ticks + ticks + TAIL_TICKS
    movement_warmup = min(MOVEMENT_WARMUP_TICKS, warmup_ticks // 2)
    movement_start = warmup_ticks - movement_warmup
    measurement_end = warmup_ticks + ticks
    ready_tick = min(schedule) if lava_trial else movement_start
    keep_online_until = total_ticks - 1 if lava_trial else measurement_end
    max_lag_ns = MAX_DISPATCH_LAG_NS if bots <= 16 else min(40_000_000, MAX_DISPATCH_LAG_NS + bots * 80_000)

    def _run_in_dir(run_dir: Path) -> dict:
        write_bench_config(
            run_dir / "config/config.yml", java_port, bedrock_port, world_type,
            bots, lava_trial, seed=seed, view_distance=view_distance,
            simulation_distance=simulation_distance, persistence=persistence,
        )
        env = {k: v for k, v in os.environ.items()
               if not k.upper().startswith(("LW_", "LIVINGWORLD_"))}
        proc_start_ns = time.perf_counter_ns()
        proc = subprocess.Popen(
            [binary, "--no-tui", "--config", "config/config.yml",
             "--bench-metrics", "--ticks", str(total_ticks)] + (["--bench-profile"] if profile else []),
            cwd=str(run_dir), env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8", errors="replace", bufsize=1,
        )

        bot_pool: BotSelectorPool | None = None

        def read_output():
            _set_current_thread_priority(2)  # THREAD_PRIORITY_HIGHEST
            try:
                for line in proc.stdout:
                    ts = time.perf_counter_ns()
                    if bot_pool is not None and line.startswith("LW_BENCH "):
                        bot_pool.pause_rx()
                    lines.put((line, ts))
            finally:
                lines.put(None)

        reader = threading.Thread(target=read_output, daemon=True)
        reader.start()
        previous = None
        preceding = None
        samples: list[TickSample] = []
        profile_rows = {}
        pending_dispatch = None
        dispatches = []
        clock_offset_upper_ns = None
        initial_chunks: list[int] = []
        final_chunks: list[int] = []
        initial_net: list[dict[str, int]] = []
        final_net: list[dict[str, int]] = []
        commands = []
        fixture_positions = []
        rss_samples: list[int] = []
        rss_peak_observed: int | None = None
        first_tick_received_ns: int | None = None
        last_tick_received_ns: int | None = None
        shutdown_saved_ns: int | None = None
        saved_dirty_chunks: int | None = None
        import gc
        gc_was_enabled = gc.isenabled()
        if bots > 0:
            _set_current_thread_priority(2)  # THREAD_PRIORITY_HIGHEST
            gc.collect()
            gc.disable()
        try:
            deadline = time.monotonic() + max(60, total_ticks * 0.25 + 30 + bots * 0.5)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("Benchmark timed out")
                try:
                    item = lines.get(timeout=min(15, remaining))
                except queue.Empty:
                    raise RuntimeError("No server output/telemetry for 15 seconds; "
                                       "requires a telemetry-enabled binary") from None
                if item is None:
                    break
                line, received_ns = item
                stripped = line.rstrip()
                tail.append(stripped)
                save_match = SHUTDOWN_SAVED_RE.search(stripped)
                if save_match is not None:
                    saved_dirty_chunks = int(save_match.group(1))
                    shutdown_saved_ns = received_ns
                if line.startswith("LW_PROFILE"):
                    match = PROFILE_RE.fullmatch(line.strip())
                    if not profile or match is None:
                        raise ValueError("Unexpected/malformed phase telemetry")
                    tick, *values = map(int, match.groups())
                    if tick in profile_rows:
                        raise ValueError("Duplicate phase telemetry")
                    profile_rows[tick] = values
                sample = parse_tick(line)
                if sample is None:
                    if bot_pool is not None and line.startswith("LW_BENCH "):
                        bot_pool.resume_rx()
                    continue
                try:
                    if previous is None:
                        if sample.tick != 1:
                            raise ValueError("Benchmark telemetry must begin at tick 1")
                        first_tick_received_ns = received_ns
                        if bots > 0 and not lava_trial:
                            bot_pool = BotSelectorPool(java_port, bots, stop, chunkgen_mode=chunkgen_mode)
                            clients.extend(bot_pool.clients)
                            bot_pool.start()
                        else:
                            for i in range(bots):
                                client = LoadBot(java_port, i, stop, capture=lava_trial, chunkgen_mode=chunkgen_mode)
                                clients.append(client)
                                client.start()
                    elif sample.tick != previous.tick + 1 or sample.end_ns <= previous.end_ns:
                        raise ValueError(f"Missing, duplicate, or non-monotonic tick: {sample}")
                    previous = sample
                    last_tick_received_ns = received_ns
                    if sample.tick <= keep_online_until:
                        offset = received_ns - sample.end_ns
                        clock_offset_upper_ns = (offset if clock_offset_upper_ns is None
                                                 else min(clock_offset_upper_ns, offset))
                        check_bots(clients, require_ready=sample.tick >= ready_tick)
                    if pending_dispatch is not None:
                        validate_dispatch(pending_dispatch, sample, received_ns, clock_offset_upper_ns,
                                          1 if lava_trial else bots, max_lag_ns=max_lag_ns)
                        dispatches.append((pending_dispatch, sample, received_ns))
                        pending_dispatch = None
                    if ready_tick <= sample.tick <= keep_online_until and sample.online != bots:
                        raise RuntimeError(f"Tick {sample.tick}: expected {bots} online players, "
                                           f"observed {sample.online}")
                    if sample.tick == warmup_ticks:
                        preceding = sample
                        initial_chunks = [bot.chunks_received for bot in clients]
                        initial_net = [bot.net_snapshot() for bot in clients]
                    elif warmup_ticks < sample.tick <= measurement_end:
                        samples.append(sample)
                    if lava_trial and sample.tick in schedule:
                        if commands:
                            last = commands[-1]
                            if command_reply(clients[last["sender"]].snapshot_trace(), last["received_ns"],
                                             last["expected_reply"]) is None:
                                raise ValueError(f"No confirmed reply to {last['command']}")
                        if sample.tick == warmup_ticks:
                            for client, expected in zip(clients, ((0.5, 100.0, 0.5), (2.0, 100.0, 0.5))):
                                if client.bot is None or tuple(client.bot.pos) != expected:
                                    raise ValueError(f"{client.name}: fixture teleport not confirmed")
                                fixture_positions.append(list(client.bot.pos))
                            initial_hp = observed_health(clients[0].snapshot_trace())
                            if not initial_hp or initial_hp[-1]["hp"] != 20.0:
                                raise ValueError("Fresh victim must have observed full health before exposure")
                        sender, command, expected_reply = schedule[sample.tick]
                        if time.perf_counter_ns() - received_ns > max_lag_ns:
                            raise RuntimeError(f"Telemetry backlog at command tick {sample.tick}")
                        sent_ns = clients[sender].send_command(command)
                        commands.append({"after_tick": sample.tick, "sender": sender, "command": command,
                                         "expected_reply": expected_reply, "received_ns": received_ns,
                                         "sent_ns": sent_ns})
                        pending_dispatch = MovementDispatch(sample.tick, received_ns, (sent_ns,))
                    elif not lava_trial and bots and movement_start <= sample.tick < measurement_end:
                        if time.perf_counter_ns() - received_ns > max_lag_ns:
                            raise RuntimeError(f"Telemetry backlog at tick {sample.tick}")
                        step = sample.tick - movement_start
                        if bot_pool is not None:
                            sent_ns = bot_pool.dispatch_movements(step)
                        else:
                            sent_ns = tuple(bot.send_movement(step) for bot in clients)
                        pending_dispatch = MovementDispatch(sample.tick, received_ns, sent_ns)
                    if (warmup_ticks < sample.tick <= measurement_end
                            and ((sample.tick - warmup_ticks) % 10 == 0 or sample.tick == measurement_end)):
                        rss_info = sample_process_rss_bytes(proc.pid)
                        if rss_info is not None:
                            rss_samples.append(rss_info[0])
                            rss_peak_observed = max(rss_peak_observed or 0, rss_info[1])
                    if sample.tick == measurement_end:
                        final_chunks = [bot.chunks_received for bot in clients]
                        final_net = [bot.net_snapshot() for bot in clients]
                    if sample.tick == keep_online_until:
                        stop.set()
                finally:
                    if bot_pool is not None:
                        bot_pool.resume_rx()
            if proc.wait(timeout=15) != 0:
                raise RuntimeError(f"Server exited with code {proc.returncode}")
            proc_exit_ns = time.perf_counter_ns()
            if previous is None:
                raise RuntimeError("No LW_BENCH telemetry: cannot infer MSPT from paced wall time")
            if previous.tick != total_ticks or preceding is None:
                raise RuntimeError(f"Incomplete benchmark: final tick {previous.tick}, expected {total_ticks}")
            stats = summarize_mspt(samples, preceding, ticks, bots)

            startup_ms = max(0.0, ((first_tick_received_ns or proc_start_ns) - proc_start_ns) / 1e6)
            world_save_ms = None
            if persistence and last_tick_received_ns is not None:
                end_ref = shutdown_saved_ns or proc_exit_ns
                world_save_ms = max(0.0, (end_ref - last_tick_received_ns) / 1e6)
            world_io = summarize_world_io(
                startup_time_ms=startup_ms,
                world_load_ms=startup_ms,
                world_save_ms=world_save_ms,
                saved_dirty_chunks=saved_dirty_chunks,
                persistence=persistence,
            )

            server_chunks = [s.chunks for s in samples if s.chunks is not None]
            server_entities = [s.entities for s in samples if s.entities is not None]
            if server_chunks:
                loaded_chunks = server_chunks[-1]
                chunk_source = "server_telemetry"
            elif final_chunks:
                loaded_chunks = sum(final_chunks)
                chunk_source = "client_observed_sum_proxy"
            else:
                loaded_chunks = None
                chunk_source = "unreported"
            entity_count = server_entities[-1] if server_entities else (bots if bots > 0 else None)
            mem_summary = summarize_rss(
                rss_samples, peak_bytes=rss_peak_observed,
                loaded_chunks=loaded_chunks, entity_count=entity_count,
                chunk_source=chunk_source,
            )
            join_records = [bot.join_record() for bot in clients]
            join_summary = summarize_join_times(join_records)
            net_deltas = []
            for start_n, end_n in zip(initial_net, final_net):
                net_deltas.append({
                    "tx_packets": max(0, end_n["tx_packets"] - start_n["tx_packets"]),
                    "tx_bytes": max(0, end_n["tx_bytes"] - start_n["tx_bytes"]),
                    "rx_packets": max(0, end_n["rx_packets"] - start_n["rx_packets"]),
                    "rx_bytes": max(0, end_n["rx_bytes"] - start_n["rx_bytes"]),
                })
            net_summary = summarize_network(net_deltas, stats["total_wall_sec"])
            warmup_sec = (preceding.end_ns - (samples[0].end_ns - samples[0].work_ns)) / 1e9 if samples else None
            chunkgen_summary = summarize_chunkgen(
                initial_chunks, final_chunks, stats["total_wall_sec"],
                warmup_sec=abs(warmup_sec) if warmup_sec and warmup_sec > 0 else None,
            )
            provenance = build_provenance(engine="livingworld", binary=binary, execution_slot=execution_slot)

            phase_partition_exact = None
            if profile:
                if set(profile_rows) != set(range(1, total_ticks + 1)):
                    raise ValueError("Incomplete phase telemetry")
                if any(sum(profile_rows[s.tick]) != s.work_ns for s in samples):
                    raise ValueError("Phase timings do not partition measured tick work")
                phase_partition_exact = True
                stats["phase_profile"] = {
                    name: {
                        "mean_ms": statistics.fmean(profile_rows[s.tick][i] for s in samples) / 1e6,
                        "p95_ms": percentile(sorted(profile_rows[s.tick][i] / 1e6 for s in samples), 95),
                    } for i, name in enumerate(PHASES)
                }
                stats["profile_samples_ns"] = [dict(tick=s.tick, **dict(zip(PHASES, profile_rows[s.tick])))
                                               for s in samples]

            deterministic_proxies = {
                "ticks_executed": total_ticks,
                "warmup_ticks": warmup_ticks,
                "measured_ticks": ticks,
                "expected_online_bots": bots,
                "observed_online_min": stats["online_min"],
                "observed_online_max": stats["online_max"],
                "scheduled_dispatches": len(dispatches),
                "chunks_initial_total": chunkgen_summary["chunks_initial_total"],
                "chunks_during_measurement_total": chunkgen_summary["chunks_during_measurement_total"],
                "chunks_final_total": chunkgen_summary["chunks_final_total"],
                "net_tx_packets_total": net_summary["tx_packets_total"],
                "net_tx_bytes_total": net_summary["tx_bytes_total"],
                "net_rx_packets_total": net_summary["rx_packets_total"],
                "net_rx_bytes_total": net_summary["rx_bytes_total"],
                "saved_dirty_chunks": saved_dirty_chunks,
                "phase_partition_exact": phase_partition_exact,
            }

            if lava_trial:
                if [d.after_tick for d, _, _ in dispatches] != list(schedule):
                    raise ValueError("Incomplete lava command schedule")
                for bot in clients:
                    bot.join(timeout=5)
                    if bot.is_alive() or bot.error:
                        raise RuntimeError(f"{bot.name}: receiver did not finish cleanly: {bot.error}")
                for record, (d, following, received) in zip(commands, dispatches):
                    lag, lead = validate_dispatch(d, following, received, clock_offset_upper_ns, 1, max_lag_ns=max_lag_ns)
                    record.update(dispatch_lag_ns=lag, next_tick_lead_upper_ns=lead,
                                  following_tick=asdict(following), following_received_ns=received)
                for record in commands:
                    reply = command_reply(clients[record["sender"]].snapshot_trace(), record["received_ns"],
                                          record["expected_reply"])
                    if reply is None:
                        raise ValueError(f"Missing command reply: {record['command']}")
                    record["reply"] = reply
                spec = {"version": "lava_contact_v1", "world_type": world_type, "seed": seed,
                        "warmup_ticks": warmup_ticks, "ticks": ticks, "java_bots": bots,
                        "anchors": [bot.anchor for bot in clients], "view_distance": view_distance,
                        "simulation_distance": simulation_distance, "spawn_mobs": True, "persistence": persistence,
                        "weather_cycle": False, "initial_gamemode": "creative",
                        "schedule": [[tick, *action] for tick, action in schedule.items()],
                        "tail_ticks": TAIL_TICKS, "heals": 0}
                stats.update(
                    ok=True, binary=binary, provenance=provenance,
                    workload="java_physical_lava_contact",
                    workload_spec=spec, workload_fingerprint=workload_fingerprint(spec),
                    lava_observation=lava_observation(clients, commands),
                    command_dispatches=commands, clock_offset_upper_ns=clock_offset_upper_ns,
                    confirmed_fixture_positions=fixture_positions,
                    chunks_before_measurement=initial_chunks, chunks_at_measurement_end=final_chunks,
                    world_io=world_io, memory_summary=mem_summary, join_summary=join_summary,
                    network_summary=net_summary, chunkgen_summary=chunkgen_summary,
                    deterministic_proxies=deterministic_proxies,
                    clock_scope="client perf_counter_ns; independent server monotonic clock",
                    tick_samples=[asdict(s) for s in samples], preceding_sample=asdict(preceding),
                    packet_traces={bot.name: bot.snapshot_trace() for bot in clients},
                )
                return stats

            expected_schedule = list(range(movement_start, measurement_end)) if bots else []
            if [d.after_tick for d, _, _ in dispatches] != expected_schedule:
                raise RuntimeError("Incomplete scheduled movement workload")
            measured_dispatches = [(d, following, received) for d, following, received in dispatches
                                   if d.after_tick >= warmup_ticks]
            timing = [validate_dispatch(d, following, received, clock_offset_upper_ns, bots, max_lag_ns=max_lag_ns)
                      for d, following, received in dispatches]
            measured_timing = timing[-ticks:] if bots else []
            load = []
            for bot, start_chunks, end_chunks, jrec, ndelta in zip(
                clients, initial_chunks, final_chunks, join_records, net_deltas
            ):
                if bot.moves != len(expected_schedule):
                    raise RuntimeError(f"{bot.name}: expected {len(expected_schedule)} total moves, got {bot.moves}")
                load.append({
                    "name": bot.name,
                    "chunks_received": end_chunks,
                    "chunks_before_measurement": start_chunks,
                    "chunks_during_measurement": end_chunks - start_chunks,
                    "anchor": bot.anchor,
                    "join_total_ms": jrec["join_total_ms"],
                    "login_ms": jrec["login_ms"],
                    "tx_bytes": ndelta["tx_bytes"],
                    "rx_bytes": ndelta["rx_bytes"],
                    "tx_packets": ndelta["tx_packets"],
                    "rx_packets": ndelta["rx_packets"],
                    "movement_warmup_packets_sent": movement_warmup,
                    "movement_packets_sent": len(measured_dispatches),
                    "client_tick_end_packets_sent": len(measured_dispatches),
                    "movement_packets_per_sec": round(ticks / stats["total_wall_sec"], 3),
                })
            spec_version = "chunkgen_v1" if chunkgen_mode else "tick_boundary_v1"
            spec = {
                "version": spec_version, "world_type": world_type, "seed": seed,
                "warmup_ticks": warmup_ticks, "ticks": ticks, "java_bots": bots,
                "movement_warmup_ticks": movement_warmup if bots else 0,
                "movement_per_bot_per_tick": 1 if bots else 0,
                "anchors": [bot.anchor for bot in clients], "view_distance": view_distance,
                "simulation_distance": simulation_distance, "spawn_mobs": True, "persistence": persistence,
                "weather_cycle": False, "gamemode": "creative",
            }
            if chunkgen_mode:
                workload_name = "java_chunkgen_throughput"
            elif bots:
                workload_name = "java_spawn_movement_tick_scheduled"
            else:
                workload_name = "idle"
            stats.update(
                ok=True, binary=binary, provenance=provenance,
                world_type=world_type, seed=seed,
                warmup_ticks=warmup_ticks, java_bots=bots, view_distance=view_distance,
                simulation_distance=simulation_distance, spawn_mobs=True, persistence=persistence,
                weather_cycle=False, gamemode="creative",
                workload=workload_name,
                workload_spec=spec, workload_fingerprint=workload_fingerprint(spec),
                world_io=world_io, memory_summary=mem_summary, join_summary=join_summary,
                network_summary=net_summary, chunkgen_summary=chunkgen_summary,
                deterministic_proxies=deterministic_proxies,
                movement_scope="one position + ClientTickEnd pair per observed tick boundary; "
                               "server receive/processing tick not acknowledged",
                movement_dispatch_clock_scope="client perf_counter_ns, estimated offset upper bound "
                                              "assuming the same monotonic clock rate as server",
                movement_dispatch_mode="selector_batched" if bot_pool is not None else ("threaded_lava" if lava_trial else "idle"),
                movement_selector_threads=bot_pool.selector_thread_count if bot_pool is not None else 0,
                movement_dispatch_workers=bot_pool.dispatch_worker_count if bot_pool is not None else 0,
                movement_dispatch_max_lag_ms=round(max(lag for lag, _ in measured_timing) / 1e6, 6)
                if bots else None,
                movement_next_tick_lead_upper_min_ms=round(min(lead for _, lead in measured_timing) / 1e6, 6)
                if bots else None,
                bot_activity=load,
                movement_dispatches=[dict(asdict(d), following_tick=asdict(following),
                                          following_received_ns=received)
                                     for d, following, received in dispatches],
                clock_offset_upper_ns=clock_offset_upper_ns,
                tick_samples=[asdict(s) for s in samples],
                preceding_sample=asdict(preceding),
            )
            return stats
        except (OSError, RuntimeError, ValueError, EOFError, struct.error, subprocess.TimeoutExpired) as exc:
            return {"ok": False, "error": str(exc), "server_log_tail": list(tail),
                    "validated_movement_boundaries": len(dispatches),
                    "pending_movement_dispatch": asdict(pending_dispatch) if pending_dispatch else None,
                    "command_dispatches": commands,
                    "tick_samples": [asdict(s) for s in samples],
                    "preceding_sample": asdict(preceding) if preceding else None,
                    "packet_traces": {bot.name: bot.snapshot_trace() for bot in clients} if lava_trial else {},
                    "movement_dispatches": [dict(asdict(d), following_tick=asdict(following),
                                                 following_received_ns=received)
                                            for d, following, received in dispatches]}
        finally:
            if bots > 0:
                _set_current_thread_priority(0)  # THREAD_PRIORITY_NORMAL
                if gc_was_enabled:
                    gc.enable()
            stop.set()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            reader.join(timeout=5)
            proc.stdout.close()
            if bot_pool is not None:
                bot_pool.close()
            else:
                for bot in clients:
                    bot.join(timeout=5)

    if work_dir is not None:
        return _run_in_dir(work_dir)
    with tempfile.TemporaryDirectory(prefix="lw_mspt_") as tmpdir:
        return _run_in_dir(Path(tmpdir))


def benchmark_world_io(binary: str, ticks: int = 200, world_type: str = "superflat",
                       java_port: int = 39655, bedrock_port: int = 39632,
                       warmup_ticks: int = 100, seed: int = 12345,
                       view_distance: int = 4, simulation_distance: int = 4,
                       execution_slot: str = "exclusive") -> dict:
    """Measure fresh world creation+save followed by persisted world reload+save in one temp dir."""
    with tempfile.TemporaryDirectory(prefix="lw_world_io_") as tmpdir:
        run_dir = Path(tmpdir)
        phase1 = benchmark_binary(
            binary, ticks=ticks, world_type=world_type,
            java_port=java_port, bedrock_port=bedrock_port,
            bots=0, warmup_ticks=warmup_ticks, persistence=True,
            seed=seed, view_distance=view_distance, simulation_distance=simulation_distance,
            execution_slot=execution_slot, work_dir=run_dir,
        )
        if not phase1.get("ok"):
            return {"ok": False, "error": f"World IO phase 1 failed: {phase1.get('error')}", "phase1": phase1}
        phase2 = benchmark_binary(
            binary, ticks=ticks, world_type=world_type,
            java_port=java_port, bedrock_port=bedrock_port,
            bots=0, warmup_ticks=warmup_ticks, persistence=True,
            seed=seed, view_distance=view_distance, simulation_distance=simulation_distance,
            execution_slot=execution_slot, work_dir=run_dir,
        )
        if not phase2.get("ok"):
            return {"ok": False, "error": f"World IO phase 2 failed: {phase2.get('error')}",
                    "phase1": phase1, "phase2": phase2}
        spec = {
            "version": "world_io_v1",
            "world_type": world_type,
            "seed": seed,
            "warmup_ticks": warmup_ticks,
            "ticks": ticks,
            "view_distance": view_distance,
            "simulation_distance": simulation_distance,
            "persistence": True,
        }
        wio = summarize_world_io(
            startup_time_ms=phase1["world_io"]["startup_time_ms"],
            world_load_ms=phase2["world_io"]["world_load_ms"],
            world_save_ms=phase1["world_io"]["world_save_ms"],
            saved_dirty_chunks=phase1["world_io"]["saved_dirty_chunks"],
            persistence=True,
            reload_world_load_ms=phase2["world_io"]["world_load_ms"],
        )
        return {
            "ok": True,
            "binary": phase1["binary"],
            "provenance": phase1["provenance"],
            "workload": "world_load_save_io",
            "workload_spec": spec,
            "workload_fingerprint": workload_fingerprint(spec),
            "mspt_mean": phase2["mspt_mean"],
            "mspt_p50": phase2["mspt_p50"],
            "mspt_p95": phase2["mspt_p95"],
            "mspt_p99": phase2["mspt_p99"],
            "mspt_max": phase2["mspt_max"],
            "effective_tps": phase2["effective_tps"],
            "ticks_over_50ms": phase2["ticks_over_50ms"],
            "world_io": wio,
            "memory_summary": phase2["memory_summary"],
            "deterministic_proxies": {
                "phase1_ticks": phase1["deterministic_proxies"]["ticks_executed"],
                "phase2_ticks": phase2["deterministic_proxies"]["ticks_executed"],
                "phase1_saved_dirty_chunks": phase1["world_io"]["saved_dirty_chunks"],
                "phase2_saved_dirty_chunks": phase2["world_io"]["saved_dirty_chunks"],
            },
        }


def benchmark_lava(binary: str, ticks: int, trials: int, world_type: str,
                   java_port: int, bedrock_port: int, warmup_ticks: int,
                   execution_slot: str = "exclusive") -> dict:
    if not 1 <= trials <= 20:
        raise ValueError("--lava-trials must be between 1 and 20")
    if not LAVA_MIN_TICKS <= ticks <= LAVA_MAX_TICKS:
        raise ValueError("--lava-ticks must be between 20 and 32")
    lava_schedule(warmup_ticks, ticks)
    java_ports = range(java_port, java_port + trials)
    bedrock_ports = range(bedrock_port, bedrock_port + trials)
    if (set(java_ports) & set(bedrock_ports)
            or not all(1 <= p <= 65535 for p in (*java_ports, *bedrock_ports))):
        raise ValueError("Lava trials need disjoint valid consecutive Java and Bedrock port ranges")
    results = []
    for index, (jp, bp) in enumerate(zip(java_ports, bedrock_ports), start=1):
        try:
            trial = benchmark_binary(binary, ticks, world_type, jp, bp, 2, warmup_ticks,
                                     lava_trial=True, execution_slot=execution_slot)
        except (OSError, ValueError) as exc:
            trial = {"ok": False, "error": str(exc)}
        trial.update(trial=index, java_port=jp, bedrock_port=bp)
        results.append(trial)
        if not trial.get("ok"):
            return {"ok": False, "error": f"Lava trial {index}: {trial.get('error')}", "trials": results}
        if index > 1:
            try:
                verify_workload_match(trial, results[0])
            except ValueError as exc:
                return {"ok": False, "error": f"Lava trial {index}: {exc}", "trials": results}
    work = sorted(sample["work_ns"] / 1e6 for trial in results for sample in trial["tick_samples"])
    disp = compute_dispersion(work, digits=6)
    spec = dict(results[0]["workload_spec"], trials=trials)
    elapsed = sum(trial["total_wall_sec"] for trial in results)
    return {
        "ok": True, "binary": results[0]["binary"], "provenance": results[0]["provenance"],
        "workload": "java_physical_lava_contact",
        "workload_spec": spec, "workload_fingerprint": workload_fingerprint(spec),
        "ticks_per_trial": ticks, "trial_count": trials, "sample_count": len(work),
        "total_wall_sec": round(elapsed, 6), "effective_tps": round(len(work) / elapsed, 4),
        "mspt_mean": round(statistics.fmean(work), 6),
        "mspt_stdev": disp["stdev"], "mspt_p25": disp["p25"],
        "mspt_p50": round(percentile(work, 50), 6), "mspt_p75": disp["p75"],
        "mspt_iqr": disp["iqr"], "mspt_cv": disp["cv"],
        "mspt_p95": round(percentile(work, 95), 6),
        "mspt_p99": round(percentile(work, 99), 6), "mspt_min": round(work[0], 6), "mspt_max": round(work[-1], 6),
        "ticks_over_50ms": sum(x > TARGET_TICK_MS for x in work),
        "measurement_mode": "server_tick_work_ns", "measurement_scope": results[0]["measurement_scope"],
        "damage_scope": "actual observed nonlethal health loss and feedback, not matched damage counts; "
                        "command processing ticks are not acknowledged",
        "trial_summaries": [{"trial": t["trial"], "mspt_mean": t["mspt_mean"],
                             "mspt_stdev": t.get("mspt_stdev"), "mspt_iqr": t.get("mspt_iqr"),
                             "mspt_p95": t["mspt_p95"], "mspt_p99": t["mspt_p99"],
                             "final_hp": t["lava_observation"]["final_hp"],
                             "hp_loss_count": t["lava_observation"]["hp_loss_count"],
                             "hp_loss_interarrival_ms": t["lava_observation"]["hp_loss_interarrival_ms"],
                             "roles": t["lava_observation"]["roles"]} for t in results],
        "trials": results,
    }


def benchmark_abba(
    baseline_binary: str,
    candidate_binary: str,
    workload: str,
    ticks: int,
    world_type: str,
    java_port: int,
    bedrock_port: int,
    bots: int,
    warmup_ticks: int,
    rounds: int = 1,
    lava_ticks: int = 32,
    lava_trials: int = 3,
    seed: int = 12345,
    view_distance: int = 4,
    simulation_distance: int = 4,
    persistence: bool = False,
    execution_slot: str = "exclusive",
    regression_threshold: float = DEFAULT_REGRESSION_THRESHOLD,
    allow_shared_load: bool = False,
) -> dict:
    """Execute balanced A->B->B->A interleaved runs across baseline (A) and candidate (B) binaries."""
    if not 1 <= rounds <= 5:
        raise ValueError("--abba-rounds must be between 1 and 5")
    runs: list[dict] = []
    port_stride = max(1, lava_trials) if workload == "lava" else 1
    step_idx = 0
    for r in range(rounds):
        block_spec = (
            ("A", f"A{r * 2 + 1}", baseline_binary),
            ("B", f"B{r * 2 + 1}", candidate_binary),
            ("B", f"B{r * 2 + 2}", candidate_binary),
            ("A", f"A{r * 2 + 2}", baseline_binary),
        )
        for arm, slot, binary in block_spec:
            jp = java_port + step_idx * port_stride
            bp = bedrock_port + step_idx * port_stride
            step_idx += 1
            if jp > 65535 or bp > 65535:
                raise ValueError("A/B/B/A port range exceeded 65535")
            if workload == "lava":
                rep = benchmark_lava(
                    binary, lava_ticks, lava_trials, world_type, jp, bp, warmup_ticks,
                    execution_slot=execution_slot,
                )
            elif workload == "world_io":
                rep = benchmark_world_io(
                    binary, ticks=ticks, world_type=world_type, java_port=jp, bedrock_port=bp,
                    warmup_ticks=warmup_ticks, seed=seed, view_distance=view_distance,
                    simulation_distance=simulation_distance, execution_slot=execution_slot,
                )
            else:
                rep = benchmark_binary(
                    binary, ticks, world_type, jp, bp, bots, warmup_ticks,
                    profile=False, chunkgen_mode=(workload == "chunkgen"), persistence=persistence,
                    seed=seed, view_distance=view_distance, simulation_distance=simulation_distance,
                    execution_slot=execution_slot,
                )
            runs.append({"arm": arm, "slot": slot, "binary": binary, "java_port": jp, "bedrock_port": bp, "report": rep})
            if not rep.get("ok"):
                return {
                    "ok": False,
                    "mode": "abba_interleaved",
                    "error": f"A/B/B/A run {slot} ({binary}) failed: {rep.get('error')}",
                    "runs": runs,
                }
    return summarize_abba(
        runs,
        regression_threshold=regression_threshold,
        allow_shared_load=allow_shared_load,
    )


def run_self_test() -> dict:
    preceding = parse_tick("LW_BENCH tick=100 work_ns=1000 online=2 end_ns=5000000000")
    ext_sample = parse_tick("LW_BENCH tick=101 work_ns=2000 online=2 end_ns=5050000000 chunks=162 entities=44")
    assert ext_sample is not None and ext_sample.chunks == 162 and ext_sample.entities == 44
    samples = [
        TickSample(101 + i, 450_000 + (i % 17) * 80_000, 2,
                   preceding.end_ns + (i + 1) * 50_000_000)
        for i in range(250)
    ]
    stats = summarize_mspt(samples, preceding, 250, 2)
    assert stats["sample_count"] == 250 and stats["effective_tps"] == 20.0
    assert stats["mspt_min"] == 0.45 and stats["mspt_max"] == 1.73
    assert stats["mspt_min"] <= stats["mspt_p25"] <= stats["mspt_p50"] <= stats["mspt_p75"] <= stats["mspt_p95"] <= stats["mspt_p99"] <= stats["mspt_max"]
    assert stats["mspt_stdev"] > 0 and stats["mspt_iqr"] >= 0 and stats["mspt_cv"] > 0
    assert parse_tick("legacy mspt=50") is None
    assert movement_position((0.0, 4.0, 0.0), 0) == (0.15, 4.0, 0.0)
    assert movement_position((0.0, 4.0, 0.0), 1) == (0.30, 4.0, 0.0)
    assert chunkgen_position((0.0, 64.0, 0.0), 0, bot_index=1) == (16.0, 64.0, 32.0)
    assert chunkgen_position((0.0, 64.0, 0.0), 1, bot_index=1) == (32.0, 64.0, 32.0)

    # Check the actual inherited movement encoder and frame order without
    # opening sockets, including the ClientTickEnd packet and TX accounting.
    class CaptureSocket:
        def __init__(self):
            self.frames = []

        def sendall(self, data):
            self.frames.append(data)

    client = ScheduledJavaBot.__new__(ScheduledJavaBot)
    client.send_lock = threading.RLock()
    client.net_lock = threading.Lock()
    client.tx_packets = 0
    client.tx_bytes = 0
    client.rx_packets = 0
    client.rx_bytes = 0
    client.sock = CaptureSocket()
    client.compression_threshold = -1
    bot = LoadBot(0, 0, threading.Event())
    bot.bot = client
    bot.anchor = (0.0, 4.0, 0.0)
    bot.ready.set()
    for step in range(2):
        bot.send_movement(step)
    assert bot.moves == 2
    assert client.sock.frames == [
        b"\x1a\x1e" + struct.pack(">dddB", 0.15, 4.0, 0.0, 1), b"\x01\x0d",
        b"\x1a\x1e" + struct.pack(">dddB", 0.30, 4.0, 0.0, 1), b"\x01\x0d",
    ]
    nsnap = bot.net_snapshot()
    assert nsnap["tx_packets"] == 4 and nsnap["tx_bytes"] == sum(len(f) for f in client.sock.frames)

    for x in (-16.0, -0.01, 0.0, 15.99, 16.0):
        assert all(math.floor(movement_position((x, 4.0, 0.0), step)[0] / 16)
                   == math.floor(x / 16) for step in (0, 1))
    offset = 10_000_000_000
    received = preceding.end_ns + offset + 1_000_000
    dispatched = MovementDispatch(preceding.tick, received, (received + 1_000_000, received + 2_000_000))
    following_received = samples[0].end_ns + offset + 1_000_000
    lag, lead = validate_dispatch(dispatched, samples[0], following_received, offset, 2)
    assert lag == 2_000_000 and lead == 46_550_000

    # Validate 20/100/300 bot presets & RSS / Join / Net / Chunkgen / World IO summaries.
    for preset_name in ("idle", "bots20", "bots100", "bots300", "chunkgen", "world_io", "lava"):
        assert preset_name in SCENARIO_PRESETS
    assert SCENARIO_PRESETS["bots300"]["bots"] == 300 and MAX_BENCH_BOTS >= 300
    rss_self = sample_process_rss_bytes(os.getpid())
    if os.name == "nt" or Path(f"/proc/{os.getpid()}/status").exists():
        assert rss_self is not None and rss_self[0] > 0 and rss_self[1] >= rss_self[0]
    rss_sum = summarize_rss([50_000_000, 60_000_000, 70_000_000], peak_bytes=75_000_000,
                            loaded_chunks=150, entity_count=300, chunk_source="server_telemetry")
    assert rss_sum["rss_peak_bytes"] == 75_000_000
    assert rss_sum["bytes_per_loaded_chunk"] == 500_000.0
    assert rss_sum["bytes_per_entity"] == 250_000.0
    join_sum = summarize_join_times([
        {"login_ms": 10.0, "join_total_ms": 25.0},
        {"login_ms": 14.0, "join_total_ms": 40.0},
        {"login_ms": 12.0, "join_total_ms": 30.0},
    ])
    assert join_sum["count"] == 3 and join_sum["join_ms_p50"] == 30.0 and join_sum["join_ms_max"] == 40.0
    net_sum = summarize_network(
        [{"tx_bytes": 1000, "rx_bytes": 5000, "tx_packets": 20, "rx_packets": 40},
         {"tx_bytes": 1000, "rx_bytes": 5000, "tx_packets": 20, "rx_packets": 40}],
        wall_sec=10.0,
    )
    assert net_sum["tx_bytes_per_player_sec"] == 100.0 and net_sum["rx_pps_per_player"] == 4.0
    cg_sum = summarize_chunkgen([81, 81], [121, 121], wall_sec=10.0, warmup_sec=2.0)
    assert cg_sum["chunks_during_measurement_total"] == 80 and cg_sum["chunkgen_chunks_per_sec"] == 8.0
    wio_sum = summarize_world_io(120.5, 118.0, 22.4, 14, persistence=True, reload_world_load_ms=65.2)
    assert wio_sum["saved_dirty_chunks"] == 14 and wio_sum["reload_world_load_ms"] == 65.2

    # Validate Java 26.3 oracle parser & oracle/baseline comparison mode + shared-load guard.
    java_tick_out = (
        "The game is running normally\n"
        "Target tick rate: 20.0 per second.\n"
        "Average time per tick: 2.4ms (Target: 50.0ms)\n"
        "Percentiles: P50: 2.1ms P95: 3.4ms P99: 4.8ms, sample: 100\n"
    )
    parsed_java = parse_java_oracle_tick_query(java_tick_out)
    assert parsed_java["mspt_mean"] == 2.4 and parsed_java["mspt_p95"] == 3.4 and parsed_java["sample_count"] == 100
    assert parse_startup_seconds_from_log('[01:02:03] [Server thread/INFO]: Done (1.842s)! For help, type "help"') == 1.842
    assert parse_startup_seconds_from_log("INFO] Server started.", engine="bds_26.66_oracle") == 0.0

    spec = {"version": "tick_boundary_v1", "ticks": 250, "anchors": [[0.0, 4.0, 0.0]]}
    reference = {"workload_spec": spec, "workload_fingerprint": workload_fingerprint(spec)}
    verify_workload_match(reference, reference)

    oracle_rep = build_oracle_report(
        "java_26.3_oracle", spec,
        {"mspt_mean": 2.4, "mspt_p95": 3.4, "effective_tps": 20.0, "rss_peak_bytes": 400_000_000},
        execution_slot="exclusive",
    )
    lw_rep = {
        "ok": True,
        "provenance": build_provenance("livingworld", execution_slot="exclusive"),
        "workload_spec": spec,
        "workload_fingerprint": workload_fingerprint(spec),
        "mspt_mean": 0.35,
        "mspt_p95": 0.55,
        "effective_tps": 20.0,
        "rss_peak_bytes": 45_000_000,
        "deterministic_proxies": {"ticks_executed": 460, "chunks_initial_total": 81},
    }
    cmp_oracle = compare_reports(oracle_rep, lw_rep)
    assert cmp_oracle["ok"] and cmp_oracle["gate_status"] == "pass_oracle_target"
    assert cmp_oracle["comparison_mode"] == "livingworld_vs_java_26.3_oracle"

    bds_rep = build_oracle_report(
        "bds_26.66_oracle", spec,
        {"mspt_p95": 1.2, "rss_peak_bytes": 120_000_000},
        execution_slot="exclusive",
    )
    cmp_bds = compare_reports(bds_rep, lw_rep)
    assert cmp_bds["ok"] and cmp_bds["comparison_mode"] == "livingworld_vs_bds_26.66_oracle"

    lw_regressed = dict(lw_rep, mspt_p95=0.70)
    cmp_reg = compare_reports(lw_rep, lw_regressed, regression_threshold=0.05)
    assert not cmp_reg["ok"] and "mspt_p95" in cmp_reg["regressions"]

    lw_shared = dict(lw_rep, provenance=build_provenance("livingworld", execution_slot="shared_load_proxy"))
    cmp_shared = compare_reports(lw_rep, lw_shared)
    assert cmp_shared["gate_status"] == "pending_exclusive_slot" and not cmp_shared["timing_gate_valid"]

    # Validate --run-oracle report builder & comparator pipeline deterministically without spawning a JVM.
    assert oracle_level_type_for_world("superflat") == "minecraft:flat"
    assert oracle_level_type_for_world("overworld") == "minecraft:normal"
    java_boot_log = '[01:02:03] [Server thread/INFO]: Done (1.842s)! For help, type "help"\n'

    def _fake_oracle_capture(wspec: dict) -> dict:
        return build_java_oracle_report_from_telemetry(
            tick_query_output=java_tick_out,
            workload_spec=wspec,
            log_text=java_boot_log,
            rss_samples=[380_000_000, 400_000_000],
            peak_rss_bytes=405_000_000,
            execution_slot="exclusive",
        )

    oracle_pipeline_pass = run_oracle_comparison_pipeline(lw_rep, _fake_oracle_capture)
    assert oracle_pipeline_pass["ok"] is True
    assert oracle_pipeline_pass["mode"] == "run_oracle_side_by_side"
    assert oracle_pipeline_pass["comparison_mode"] == "livingworld_vs_java_26.3_oracle"
    assert oracle_pipeline_pass["gate_status"] == "pass_oracle_target"
    assert oracle_pipeline_pass["workload_fingerprint"] == lw_rep["workload_fingerprint"]
    captured_oracle = oracle_pipeline_pass["oracle_report"]
    assert captured_oracle["provenance"]["engine"] == "java_26.3_oracle"
    assert captured_oracle["mspt_mean"] == 2.4 and captured_oracle["mspt_p95"] == 3.4
    assert captured_oracle["startup_time_ms"] == 1842.0
    assert captured_oracle["rss_peak_bytes"] == 405_000_000

    lw_slow = dict(lw_rep, mspt_p95=5.0)
    oracle_pipeline_miss = run_oracle_comparison_pipeline(lw_slow, _fake_oracle_capture)
    assert oracle_pipeline_miss["ok"] is False
    assert oracle_pipeline_miss["gate_status"] == "below_oracle_target"
    assert "mspt_p95" in oracle_pipeline_miss["comparison"]["oracle_misses"]

    # Validate 0-bot --run-oracle guard rejects multi-bot / chunkgen / lava workloads.
    validate_zero_bot_oracle_workload({"version": "tick_boundary_v1", "bots": 0})
    validate_zero_bot_oracle_workload({"version": "world_io_v1", "bots": 0})
    for bad_oracle_spec in (
        {"version": "tick_boundary_v1", "bots": 20},
        {"version": "tick_boundary_v1", "java_bots": 1},
        {"version": "chunkgen_v1", "bots": 0},
        {"version": "lava_contact_v1", "bots": 0},
    ):
        try:
            validate_zero_bot_oracle_workload(bad_oracle_spec)
        except ValueError:
            pass
        else:
            raise AssertionError(f"0-bot oracle guard accepted invalid workload: {bad_oracle_spec}")

    # Validate A/B/B/A statistical summary (pass, consistent regression, and order check).
    abba_pass = summarize_abba([
        {"arm": "A", "slot": "A1", "report": dict(lw_rep, mspt_mean=0.40, mspt_p95=0.60)},
        {"arm": "B", "slot": "B1", "report": dict(lw_rep, mspt_mean=0.38, mspt_p95=0.58)},
        {"arm": "B", "slot": "B2", "report": dict(lw_rep, mspt_mean=0.39, mspt_p95=0.59)},
        {"arm": "A", "slot": "A2", "report": dict(lw_rep, mspt_mean=0.41, mspt_p95=0.61)},
    ])
    assert abba_pass["ok"] and abba_pass["gate_status"] == "pass" and abba_pass["rounds"] == 1
    assert abba_pass["schedule"] == ["A1", "B1", "B2", "A2"]
    assert abba_pass["metrics"]["mspt_mean"]["baseline_stdev"] >= 0
    assert abba_pass["metrics"]["mspt_mean"]["paired_delta_stdev"] >= 0

    abba_reg = summarize_abba([
        {"arm": "A", "slot": "A1", "report": dict(lw_rep, mspt_mean=0.40, mspt_p95=0.60)},
        {"arm": "B", "slot": "B1", "report": dict(lw_rep, mspt_mean=0.50, mspt_p95=0.75)},
        {"arm": "B", "slot": "B2", "report": dict(lw_rep, mspt_mean=0.52, mspt_p95=0.78)},
        {"arm": "A", "slot": "A2", "report": dict(lw_rep, mspt_mean=0.41, mspt_p95=0.61)},
    ], regression_threshold=0.05)
    assert not abba_reg["ok"] and abba_reg["gate_status"] == "fail_regression_budget"
    assert "mspt_mean" in abba_reg["regressions"] and "mspt_p95" in abba_reg["regressions"]

    schedule = lava_schedule(200, 32)
    assert schedule[200][1] == "gamemode survival BenchBot0"
    assert schedule[232][1] == "gamemode creative BenchBot0"
    assert len([a for a in schedule.values() if a[1].startswith("setblock")]) == 14
    assert not any("effect" in a[1] or "damage " in a[1] for a in schedule.values())
    assert list(schedule) == sorted(schedule)
    assert max(t for t in schedule if t < 200) <= 200 - LAVA_SETUP_SETTLE

    def packet(name, payload, received_ns):
        return {"packet": name, "payload": payload.hex(), "received_ns": received_ns}

    def health(hp, when):
        return packet("set_health", struct.pack(">f", hp), when)

    victim = LoadBot(0, 0, threading.Event())
    observer = LoadBot(0, 1, threading.Event())
    victim.bot = client
    victim.bot.player_eid = 1
    observer.bot = ScheduledJavaBot.__new__(ScheduledJavaBot)
    observer.bot.player_eid = 2
    victim.trace = [health(20, 10), packet("game_event", struct.pack(">Bf", 3, 0), 100),
                    health(16, 101), health(12, 500_000_101),
                    packet("game_event", struct.pack(">Bf", 3, 1), 2_000_000_000)]
    commands = [{"received_ns": 90}, {"received_ns": 1_900_000_000}]
    observed = lava_observation([victim, observer], commands)
    assert observed["hp_loss_count"] == 2 and observed["final_hp"] == 12
    assert observed["hp_loss_interarrival_ms"] == [500.0]
    victim.trace[3] = health(12, 550_000_101)
    observer.trace = [packet("hurt_animation", b"\x01" + struct.pack(">f", 0), 101),
                      packet("hurt_animation", b"\x02" + struct.pack(">f", 0), 102)]
    old = lava_observation([victim, observer], commands)
    assert old["hp_loss_interarrival_ms"] == [550.0]
    assert old["roles"][1]["victim_damage_events"] == 0
    assert old["roles"][1]["victim_hurt_animations"] == 1
    victim.trace.insert(-1, health(8, 1_100_000_101))
    observer.trace = [packet("damage_event", b"\x01\x12\x00\x00\x00", 101),
                      packet("damage_event", b"\x01\x12\x00\x00\x00", 550_000_101),
                      packet("damage_event", b"\x02\x12\x00\x00\x00", 550_000_102)]
    changed = lava_observation([victim, observer], commands)
    assert changed["hp_loss_count"] == 3
    assert changed["roles"][1]["victim_damage_type_ids"] == [18, 18]
    assert changed["roles"][1]["victim_damage_event_interarrival_ms"] == [550.0]
    reply = packet("system_chat", b"Set block at 0 100 0", 100)
    assert command_reply([reply], 90, "Set block at 0 100 0") == reply
    assert command_reply([reply], 101, "Set block at 0 100 0") is None
    victim.trace.insert(-1, health(0, 1_500_000_101))
    for invalid in (
        lambda: parse_tick("LW_BENCH tick=100 work_ns=50"),
        lambda: summarize_mspt(samples[:-1], preceding, 250, 2),
        lambda: summarize_mspt([samples[1], *samples[1:]], preceding, 250, 2),
        lambda: summarize_mspt(samples, preceding, 250, 1),
        lambda: summarize_mspt([TickSample(101, 60_000_000, 2, samples[0].end_ns),
                                *samples[1:]], preceding, 250, 2),
        lambda: validate_dispatch(dispatched, samples[1], following_received, offset, 2),
        lambda: validate_dispatch(dispatched, samples[0], following_received, offset, 1),
        lambda: validate_dispatch(dispatched, samples[0], received, offset, 2),
        lambda: validate_dispatch(MovementDispatch(preceding.tick, received,
                                                   (received + 1, received + 16_000_000)),
                                  samples[0], following_received, offset, 2),
        lambda: validate_dispatch(dispatched, TickSample(101, 49_000_000, 2, samples[0].end_ns),
                                  following_received, offset, 2),
        lambda: verify_workload_match({"workload_fingerprint": "different"}, reference),
        lambda: verify_workload_match(reference, {"workload_spec": spec, "workload_fingerprint": "invalid"}),
        lambda: verify_workload_match(reference, None),
        lambda: lava_observation([victim, observer], commands),
        lambda: lava_schedule(20, 32),
        lambda: summarize_rss([-1]),
        lambda: summarize_join_times([{"login_ms": -1.0, "join_total_ms": 1.0}]),
        lambda: summarize_network([{"tx_bytes": 1, "rx_bytes": 1, "tx_packets": 1, "rx_packets": 1}], 0.0),
        lambda: summarize_chunkgen([10], [5], 1.0),
        lambda: parse_java_oracle_tick_query("not tick output"),
        lambda: build_provenance(engine="unknown_engine"),
        lambda: compare_reports(oracle_rep, dict(lw_rep, workload_fingerprint="mismatch")),
        lambda: run_oracle_comparison_pipeline({"ok": False, "error": "boom"}, _fake_oracle_capture),
        lambda: build_java_oracle_report_from_telemetry(java_tick_out, spec, startup_seconds=-1.0),
    ):
        try:
            invalid()
        except ValueError:
            pass
        else:
            raise AssertionError("Invalid measurement was accepted")
    # Verify BotSelectorPool coalesced TX framing & deterministic 100-bot / 300-bot dispatch lag.
    dispatch_bench: dict[str, dict] = {}
    for n_bots in (100, 300):
        stop_ev = threading.Event()
        pool = BotSelectorPool(0, n_bots, stop_ev)
        try:
            for slot in pool.clients:
                c = ScheduledJavaBot.__new__(ScheduledJavaBot)
                c.send_lock = threading.RLock()
                c.net_lock = threading.Lock()
                c.tx_packets = 0
                c.tx_bytes = 0
                c.rx_packets = 0
                c.rx_bytes = 0
                c.sock = CaptureSocket()
                c.compression_threshold = -1
                slot.bot = c
                slot.anchor = (0.0, 4.0, 0.0)
                slot.ready.set()
            t0 = time.perf_counter_ns()
            sent_ns = pool.dispatch_movements(0)
            lag_ms = (sent_ns[-1] - t0) / 1e6
            assert len(sent_ns) == n_bots and tuple(sorted(sent_ns)) == sent_ns
            assert lag_ms < MAX_DISPATCH_LAG_NS / 1e6, f"bots{n_bots} dispatch lag {lag_ms:.3f} ms exceeded limit"
            expected_wire = b"\x1a\x1e" + struct.pack(">dddB", 0.15, 4.0, 0.0, 1) + b"\x01\x0d"
            assert pool.clients[0].bot.sock.frames == [expected_wire]
            assert pool.clients[0].net_snapshot()["tx_packets"] == 2
            assert pool.clients[0].net_snapshot()["tx_bytes"] == 29
            dispatch_bench[f"bots{n_bots}"] = {
                "dispatch_lag_ms": round(lag_ms, 3),
                "selector_threads": pool.selector_thread_count,
                "dispatch_workers": pool.dispatch_worker_count,
            }
        finally:
            pool.close()

    stats.update(
        ok=True,
        measurement_mode="self_test",
        provenance=build_provenance("livingworld", execution_slot="shared_load_proxy"),
        supported_scenarios=sorted(SCENARIO_PRESETS),
        max_bots=MAX_BENCH_BOTS,
        rss_sampler_available=rss_self is not None,
        selector_dispatch_self_test=dispatch_bench,
        run_oracle_self_test={
            "ok": True,
            "comparison_mode": oracle_pipeline_pass["comparison_mode"],
            "gate_status": oracle_pipeline_pass["gate_status"],
            "oracle_miss_detected": (not oracle_pipeline_miss["ok"])
            and ("mspt_p95" in oracle_pipeline_miss["comparison"]["oracle_misses"]),
        },
    )
    return stats


def _strip_raw_samples(report: dict) -> dict:
    raw_keys = ("tick_samples", "movement_dispatches", "packet_traces", "trials", "profile_samples_ns")
    concise = {k: v for k, v in report.items() if k not in raw_keys}
    if isinstance(concise.get("livingworld_report"), dict):
        concise["livingworld_report"] = {
            k: v for k, v in concise["livingworld_report"].items() if k not in raw_keys
        }
    if isinstance(concise.get("runs"), list):
        concise["runs"] = [
            {
                **r,
                "report": {k: v for k, v in r["report"].items() if k not in raw_keys}
                if isinstance(r.get("report"), dict)
                else r.get("report"),
            }
            if isinstance(r, dict)
            else r
            for r in concise["runs"]
        ]
    return concise


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--binary", default="livingworld.exe" if os.name == "nt" else "./livingworld")
    ap.add_argument("--scenario", choices=sorted(SCENARIO_PRESETS), default=None,
                    help="Named scenario preset (idle, bots20, bots100, bots300, chunkgen, world_io, lava)")
    ap.add_argument("--ticks", type=int, default=None, help="Measured ticks (minimum 200; 20-32 for lava)")
    ap.add_argument("--warmup-ticks", type=int, default=None, help="Ticks excluded before measurement")
    ap.add_argument("--bots", type=int, default=None, help=f"Number of real Java clients (0..{MAX_BENCH_BOTS})")
    ap.add_argument("--workload", choices=["movement", "lava", "chunkgen", "world_io"], default=None)
    ap.add_argument("--lava-ticks", type=int, default=32, help="Nonlethal measured ticks per fresh lava victim (20–32)")
    ap.add_argument("--lava-trials", type=int, default=3, help="Fresh isolated lava trials, sequential ports")
    ap.add_argument("--world-type", default=None, choices=["superflat", "overworld"])
    ap.add_argument("--seed", type=int, default=12345)
    ap.add_argument("--view-distance", type=int, default=4)
    ap.add_argument("--simulation-distance", type=int, default=4)
    ap.add_argument("--persistence", action="store_true", help="Enable world persistence and measure save timing")
    ap.add_argument("--java-port", type=int, default=39655)
    ap.add_argument("--bedrock-port", type=int, default=39632)
    ap.add_argument("--budget-p95", type=float, default=50.0, help="Maximum allowed work MSPT p95")
    ap.add_argument("--execution-slot", choices=EXECUTION_SLOTS, default="exclusive",
                    help="Mark run as exclusive bench slot or shared_load_proxy")
    ap.add_argument("--shared-load", action="store_true",
                    help="Shorthand for --execution-slot shared_load_proxy")
    ap.add_argument("--out", default="", help="Optional JSON report including raw tick samples")
    ap.add_argument("--compare-workload", type=Path,
                    help="Require the same offered movement workload as this scheduled benchmark JSON")
    ap.add_argument("--compare-reports", nargs=2, metavar=("BASELINE", "CANDIDATE"), type=Path,
                    help="Compare two benchmark JSON reports (main baseline, Java 26.3 oracle, or BDS oracle)")
    ap.add_argument("--abba", action="store_true",
                    help="Run balanced A->B->B->A interleaved trials comparing --baseline-binary (A) vs --candidate-binary (B)")
    ap.add_argument("--baseline-binary", default="",
                    help="Baseline binary (Arm A) for --abba interleaved mode")
    ap.add_argument("--candidate-binary", default="",
                    help="Candidate binary (Arm B) for --abba interleaved mode (defaults to --binary)")
    ap.add_argument("--abba-rounds", type=int, default=1,
                    help="Number of 4-run A-B-B-A blocks for --abba mode (default: 1, range: 1..5)")
    ap.add_argument("--run-oracle", action="store_true",
                    help="Run side-by-side 0-bot Java 26.3 server.jar oracle capture (/tick query -> build_oracle_report -> compare_reports)")
    ap.add_argument("--oracle-jar", default=None,
                    help="Optional path to official Java 26.3 server.jar (default: .cache/mc-26.3/server.jar)")
    ap.add_argument("--oracle-port", type=int, default=None,
                    help="TCP port for the Java 26.3 oracle server (default: --java-port + 2)")
    ap.add_argument("--oracle-memory", default="1G",
                    help="JVM -Xmx/-Xms heap size for --run-oracle (default: 1G)")
    ap.add_argument("--oracle-java", default="java",
                    help="Path to java executable for --run-oracle (default: java)")
    ap.add_argument("--oracle-settle-sec", type=float, default=6.0,
                    help="Seconds to let Java 26.3 oracle tick before /tick query (default: 6.0)")
    ap.add_argument("--oracle-out", default="",
                    help="Optional path to write the standalone normalized Java 26.3 oracle JSON report")
    ap.add_argument("--lw-report", type=Path, default=None,
                    help="Optional existing LivingWorld JSON report to compare against --run-oracle without re-running LivingWorld")
    ap.add_argument("--regression-threshold", type=float, default=DEFAULT_REGRESSION_THRESHOLD,
                    help="Max allowed relative regression for LivingWorld-vs-LivingWorld comparisons (default 0.05)")
    ap.add_argument("--allow-shared-load", action="store_true",
                    help="Allow comparison gate evaluation on shared_load_proxy reports")
    ap.add_argument("--self-test", action="store_true", help="Run offline telemetry, metric, and oracle checks")
    ap.add_argument("--profile-tick", action="store_true", help="Measure internal phases in a separate diagnostic run")
    args = ap.parse_args()

    preset = SCENARIO_PRESETS[args.scenario] if args.scenario else {}
    workload = args.workload or preset.get("workload", "movement")
    bots = args.bots if args.bots is not None else preset.get("bots", 0)
    ticks = args.ticks if args.ticks is not None else preset.get("ticks", 250)
    warmup_ticks = args.warmup_ticks if args.warmup_ticks is not None else preset.get("warmup_ticks", 200)
    world_type = args.world_type or preset.get("world_type", "superflat")
    persistence = args.persistence or preset.get("persistence", False)
    execution_slot = "shared_load_proxy" if args.shared_load else args.execution_slot

    try:
        if not math.isfinite(args.budget_p95) or args.budget_p95 < 0:
            raise ValueError("--budget-p95 must be finite and non-negative")
        if args.lw_report and not args.run_oracle:
            raise ValueError("--lw-report requires --run-oracle")
        if args.baseline_binary and not args.abba:
            raise ValueError("--baseline-binary requires --abba")
        if args.abba and (args.compare_reports or args.run_oracle or args.self_test or args.profile_tick):
            raise ValueError("--abba cannot be combined with --compare-reports, --run-oracle, --self-test, or --profile-tick")
        if args.run_oracle and (args.compare_reports or args.self_test):
            raise ValueError("--run-oracle cannot be combined with --compare-reports or --self-test")
        if args.abba:
            if not args.baseline_binary:
                raise ValueError("--abba requires --baseline-binary")
            cand_bin = args.candidate_binary or args.binary
            lava_ticks = args.ticks if args.ticks is not None else args.lava_ticks
            report = benchmark_abba(
                baseline_binary=args.baseline_binary,
                candidate_binary=cand_bin,
                workload=workload,
                ticks=ticks,
                world_type=world_type,
                java_port=args.java_port,
                bedrock_port=args.bedrock_port,
                bots=bots,
                warmup_ticks=warmup_ticks,
                rounds=args.abba_rounds,
                lava_ticks=lava_ticks,
                lava_trials=args.lava_trials,
                seed=args.seed,
                view_distance=args.view_distance,
                simulation_distance=args.simulation_distance,
                persistence=persistence,
                execution_slot=execution_slot,
                regression_threshold=args.regression_threshold,
                allow_shared_load=args.allow_shared_load,
            )
        elif args.compare_reports:
            base_doc = json.loads(args.compare_reports[0].read_text(encoding="utf-8"))
            cand_doc = json.loads(args.compare_reports[1].read_text(encoding="utf-8"))
            report = compare_reports(
                base_doc, cand_doc,
                regression_threshold=args.regression_threshold,
                allow_shared_load=args.allow_shared_load,
            )
        else:
            reference = json.loads(args.compare_workload.read_text(encoding="utf-8")) if args.compare_workload else None
            if args.compare_workload:
                verify_workload_match(reference, reference)
            if args.self_test:
                report = run_self_test()
            else:
                if args.run_oracle and args.lw_report:
                    lw_report = json.loads(args.lw_report.read_text(encoding="utf-8"))
                elif workload == "lava":
                    if args.profile_tick:
                        raise ValueError("Phase profiling is currently supported for movement workload only")
                    if bots not in (0, 2):
                        raise ValueError("Lava workload uses exactly two clients: victim and observer")
                    lava_ticks = args.ticks if args.ticks is not None else args.lava_ticks
                    lw_report = benchmark_lava(args.binary, lava_ticks, args.lava_trials,
                                               world_type, args.java_port, args.bedrock_port, warmup_ticks,
                                               execution_slot=execution_slot)
                elif workload == "world_io":
                    lw_report = benchmark_world_io(
                        args.binary, ticks=ticks, world_type=world_type,
                        java_port=args.java_port, bedrock_port=args.bedrock_port,
                        warmup_ticks=warmup_ticks, seed=args.seed,
                        view_distance=args.view_distance, simulation_distance=args.simulation_distance,
                        execution_slot=execution_slot,
                    )
                else:
                    lw_report = benchmark_binary(
                        args.binary, ticks, world_type, args.java_port, args.bedrock_port,
                        bots, warmup_ticks, profile=args.profile_tick,
                        chunkgen_mode=(workload == "chunkgen"), persistence=persistence,
                        seed=args.seed, view_distance=args.view_distance,
                        simulation_distance=args.simulation_distance,
                        execution_slot=execution_slot,
                    )
                if lw_report.get("ok") and "mspt_p95" in lw_report and lw_report["mspt_p95"] > args.budget_p95:
                    lw_report.update(ok=False, error=f"Work MSPT p95 exceeded {args.budget_p95} ms")
                if reference is not None and "workload_fingerprint" in lw_report:
                    try:
                        verify_workload_match(lw_report, reference)
                        lw_report["workload_matches_reference"] = True
                    except ValueError as exc:
                        lw_report.update(ok=False, error=str(exc), workload_matches_reference=False)

                if args.run_oracle:
                    if not lw_report.get("ok"):
                        report = lw_report
                    else:
                        lw_spec = lw_report.get("workload_spec") or {}
                        oracle_port = args.oracle_port if args.oracle_port is not None else args.java_port + 2
                        oracle_world_type = args.world_type or lw_spec.get("world_type", world_type)
                        oracle_seed = lw_spec.get("seed", args.seed)
                        report = run_oracle_comparison_pipeline(
                            lw_report,
                            lambda wspec: capture_java_oracle_report(
                                workload_spec=wspec,
                                jar_path=args.oracle_jar,
                                port=oracle_port,
                                seed=oracle_seed,
                                world_type=oracle_world_type,
                                memory=args.oracle_memory,
                                java_bin=args.oracle_java,
                                settle_sec=args.oracle_settle_sec,
                                execution_slot=execution_slot,
                            ),
                            regression_threshold=args.regression_threshold,
                            allow_shared_load=args.allow_shared_load,
                        )
                        if args.oracle_out:
                            Path(args.oracle_out).parent.mkdir(parents=True, exist_ok=True)
                            Path(args.oracle_out).write_text(
                                json.dumps(report["oracle_report"], indent=2) + "\n",
                                encoding="utf-8",
                            )
                else:
                    report = lw_report
    except (OSError, ValueError, RuntimeError, TimeoutError) as exc:
        report = {"ok": False, "error": str(exc)}
    output = json.dumps(report, indent=2)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(output + "\n", encoding="utf-8")
    # Raw samples remain available in the JSON file; keep terminal output concise.
    print(json.dumps(_strip_raw_samples(report), indent=2))
    return 0 if report.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
