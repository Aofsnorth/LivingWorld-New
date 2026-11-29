#!/usr/bin/env python3
"""Measure instrumented LivingWorld tick work, optionally with real Java clients.

Examples (run an instrumented binary on an otherwise idle host):
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --bots 2 --ticks 400
  python tools/bench/bench_mspt.py --self-test

Work MSPT is the elapsed time inside tick_once, excluding pacing sleep and
any sub-tick polling outside tick_once. TPS is measured independently from
the server's monotonic tick timestamps. Missing telemetry is a hard error.
"""
import argparse
from collections import deque
from dataclasses import asdict, dataclass
import json
import math
import os
from pathlib import Path
import queue
import re
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "difftest"))
from difftest import Java263Bot  # noqa: E402


TARGET_TICK_MS = 50.0
MIN_BENCH_TICKS = 200
TAIL_TICKS = 10
MOVEMENT_HZ = 20
MIN_MOVEMENT_HZ = 10
TELEMETRY_RE = re.compile(
    r"LW_BENCH tick=(\d+) work_ns=(\d+) online=(\d+) end_ns=(\d+)"
)


@dataclass(frozen=True)
class TickSample:
    tick: int
    work_ns: int
    online: int
    end_ns: int


def parse_tick(line: str) -> TickSample | None:
    line = line.strip()
    if not line.startswith("LW_BENCH"):
        return None
    match = TELEMETRY_RE.fullmatch(line)
    if match is None:
        raise ValueError(f"Malformed benchmark telemetry: {line}")
    return TickSample(*map(int, match.groups()))


def percentile(sorted_vals: list[float], p: float) -> float:
    k = (len(sorted_vals) - 1) * (p / 100.0)
    f = math.floor(k)
    c = math.ceil(k)
    return sorted_vals[f] + (sorted_vals[c] - sorted_vals[f]) * (k - f)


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
    elapsed_sec = (samples[-1].end_ns - preceding.end_ns) / 1_000_000_000
    return {
        "ticks": ticks,
        "sample_count": len(s),
        "first_tick": samples[0].tick,
        "last_tick": samples[-1].tick,
        "total_wall_sec": round(elapsed_sec, 6),
        "effective_tps": round(ticks / elapsed_sec, 4),
        "mspt_mean": round(statistics.fmean(s), 6),
        "mspt_p50": round(percentile(s, 50), 6),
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


def write_bench_config(cfg_path: Path, java_port: int, bedrock_port: int,
                       world_type: str, bots: int):
    cfg_path.parent.mkdir(parents=True, exist_ok=True)
    cfg_path.write_text(
        "serverName: LivingWorldBench\n"
        "motd: MSPT Benchmark\n"
        'pluginsDir: ""\n'
        "defaultGamemode: 1\n"
        "world:\n"
        f"  type: {world_type}\n"
        "  seed: 12345\n"
        "  persistence: false\n"
        "  directory: worlds\n"
        "  difficulty: normal\n"
        "  spawnMobs: true\n"
        "  weatherCycle: false\n"
        "java:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {java_port}\n"
        "  onlineMode: false\n"
        f"  maxPlayers: {max(2, bots)}\n"
        "  viewDistance: 4\n"
        "  simulationDistance: 4\n"
        "  skinSource: none\n"
        "bedrock:\n"
        "  bind: 127.0.0.1\n"
        f"  port: {bedrock_port}\n"
        "  authDisabled: true\n"
        "  viewDistance: 4\n",
        encoding="utf-8",
    )


class LoadBot(threading.Thread):
    """Keep one offline-mode Java client in play and moving."""

    def __init__(self, port: int, index: int, stop: threading.Event):
        super().__init__(daemon=True)
        self.port = port
        self.name = f"BenchBot{index}"
        self.stop = stop
        self.ready = threading.Event()
        self.error: str | None = None
        self.moves = 0
        self.chunks_received = 0
        self.bot: Java263Bot | None = None

    def run(self):
        try:
            self.bot = Java263Bot("127.0.0.1", self.port, self.name)
            if not self.bot.login():
                raise RuntimeError(f"login failed: {self.bot.disconnected_reason}")
            anchor = None
            next_move = time.monotonic()
            while not self.stop.is_set():
                self.bot.pump(0.025)
                if self.bot.state != "play":
                    raise RuntimeError(f"disconnected: {self.bot.disconnected_reason}")
                self.chunks_received = self.bot.chunks_received
                if anchor is None:
                    if self.bot.player_eid < 0 or not self.bot._sent_player_loaded or not self.chunks_received:
                        continue
                    anchor = tuple(self.bot.pos)
                now = time.monotonic()
                if now >= next_move:
                    x, y, z = anchor
                    # A small repeatable movement near spawn, without teleport commands
                    # or new-chunk exploration. Alternate at approximately 20 Hz.
                    self.bot.move_to(x + (0.15 if self.moves % 2 == 0 else -0.15), y, z)
                    self.moves += 1
                    self.ready.set()
                    next_move = now + 1 / MOVEMENT_HZ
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
            raise RuntimeError(f"{bot.name}: not in play with chunks and movement before sample window; "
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


def benchmark_binary(binary: str, ticks: int = 250, world_type: str = "superflat",
                     java_port: int = 39655, bedrock_port: int = 39632,
                     bots: int = 0, warmup_ticks: int = 200) -> dict:
    if ticks < MIN_BENCH_TICKS or warmup_ticks < 1 or not 0 <= bots <= 16:
        raise ValueError(f"Require ticks >= {MIN_BENCH_TICKS}, warmup >= 1, and 0..16 bots")
    binary = str(Path(binary).resolve(strict=True))
    ensure_ports_available(java_port, bedrock_port)
    stop = threading.Event()
    clients: list[LoadBot] = []
    tail = deque(maxlen=20)
    lines: queue.Queue = queue.Queue()
    total_ticks = warmup_ticks + ticks + TAIL_TICKS
    with tempfile.TemporaryDirectory(prefix="lw_mspt_") as tmpdir:
        # Relative config path avoids the server's fixed-length path limit.
        write_bench_config(Path(tmpdir) / "config/config.yml", java_port, bedrock_port, world_type, bots)
        env = {k: v for k, v in os.environ.items()
               if not k.upper().startswith(("LW_", "LIVINGWORLD_"))}
        proc = subprocess.Popen(
            [binary, "--no-tui", "--config", "config/config.yml",
             "--bench-metrics", "--ticks", str(total_ticks)],
            cwd=tmpdir, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8", errors="replace", bufsize=1,
        )

        def read_output():
            try:
                for line in proc.stdout:
                    lines.put(line)
            finally:
                lines.put(None)

        reader = threading.Thread(target=read_output, daemon=True)
        reader.start()
        previous = None
        preceding = None
        samples = []
        first_moves = []
        last_moves = []
        try:
            deadline = time.monotonic() + max(60, total_ticks * 0.25 + 30)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("Benchmark timed out")
                try:
                    line = lines.get(timeout=min(15, remaining))
                except queue.Empty:
                    raise RuntimeError("No server output/telemetry for 15 seconds; "
                                       "requires a telemetry-enabled binary") from None
                if line is None:
                    break
                tail.append(line.rstrip())
                sample = parse_tick(line)
                if sample is None:
                    continue
                if previous is None:
                    if sample.tick != 1:
                        raise ValueError("Benchmark telemetry must begin at tick 1")
                    for i in range(bots):
                        client = LoadBot(java_port, i, stop)
                        clients.append(client)
                        client.start()
                elif sample.tick != previous.tick + 1 or sample.end_ns <= previous.end_ns:
                    raise ValueError(f"Missing, duplicate, or non-monotonic tick: {sample}")
                previous = sample
                if sample.tick <= warmup_ticks + ticks:
                    check_bots(clients, require_ready=sample.tick >= warmup_ticks)
                if sample.tick == warmup_ticks:
                    preceding = sample
                    first_moves = [bot.moves for bot in clients]
                elif warmup_ticks < sample.tick <= warmup_ticks + ticks:
                    samples.append(sample)
                    if sample.online != bots:
                        raise RuntimeError(f"Tick {sample.tick}: expected {bots} online players, "
                                           f"observed {sample.online}")
                if sample.tick == warmup_ticks + ticks:
                    last_moves = [bot.moves for bot in clients]
                    stop.set()
            if proc.wait(timeout=10) != 0:
                raise RuntimeError(f"Server exited with code {proc.returncode}")
            if previous is None:
                raise RuntimeError("No LW_BENCH telemetry: cannot infer MSPT from paced wall time")
            if previous.tick != total_ticks or preceding is None:
                raise RuntimeError(f"Incomplete benchmark: final tick {previous.tick}, expected {total_ticks}")
            stats = summarize_mspt(samples, preceding, ticks, bots)
            load = []
            for bot, first, last in zip(clients, first_moves, last_moves):
                movement_hz = (last - first) / stats["total_wall_sec"]
                if movement_hz < MIN_MOVEMENT_HZ:
                    raise RuntimeError(f"{bot.name}: only {movement_hz:.2f} movement packets/sec; "
                                       f"expected at least {MIN_MOVEMENT_HZ}")
                load.append({"name": bot.name, "chunks_received": bot.chunks_received,
                             "movement_packets_sent": last - first,
                             "movement_packets_per_sec": round(movement_hz, 3)})
            stats.update(ok=True, binary=binary, world_type=world_type, seed=12345,
                         warmup_ticks=warmup_ticks, java_bots=bots, view_distance=4,
                         simulation_distance=4, spawn_mobs=True, persistence=False,
                         weather_cycle=False, gamemode="creative",
                         workload="java_spawn_movement" if bots else "idle",
                         target_movement_hz=MOVEMENT_HZ if bots else 0,
                         min_movement_hz=MIN_MOVEMENT_HZ if bots else 0,
                         bot_activity=load,
                         tick_samples=[asdict(s) for s in samples],
                         preceding_sample=asdict(preceding))
            return stats
        except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as exc:
            return {"ok": False, "error": str(exc), "server_log_tail": list(tail)}
        finally:
            stop.set()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            reader.join(timeout=5)
            proc.stdout.close()
            for bot in clients:
                bot.join(timeout=5)


def run_self_test() -> dict:
    preceding = parse_tick("LW_BENCH tick=100 work_ns=1000 online=2 end_ns=5000000000")
    samples = [
        TickSample(101 + i, 450_000 + (i % 17) * 80_000, 2,
                   preceding.end_ns + (i + 1) * 50_000_000)
        for i in range(250)
    ]
    stats = summarize_mspt(samples, preceding, 250, 2)
    assert stats["sample_count"] == 250 and stats["effective_tps"] == 20.0
    assert stats["mspt_min"] == 0.45 and stats["mspt_max"] == 1.73
    assert stats["mspt_min"] <= stats["mspt_p50"] <= stats["mspt_p95"] <= stats["mspt_p99"] <= stats["mspt_max"]
    assert parse_tick("legacy mspt=50") is None
    for invalid in (
        lambda: parse_tick("LW_BENCH tick=100 work_ns=50"),
        lambda: summarize_mspt(samples[:-1], preceding, 250, 2),
        lambda: summarize_mspt([samples[1], *samples[1:]], preceding, 250, 2),
        lambda: summarize_mspt(samples, preceding, 250, 1),
        lambda: summarize_mspt([TickSample(101, 60_000_000, 2, samples[0].end_ns),
                                *samples[1:]], preceding, 250, 2),
    ):
        try:
            invalid()
        except ValueError:
            pass
        else:
            raise AssertionError("Invalid measurement was accepted")
    stats.update(ok=True, measurement_mode="self_test")
    return stats


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--binary", default="livingworld.exe" if os.name == "nt" else "./livingworld")
    ap.add_argument("--ticks", type=int, default=250, help="Measured ticks (minimum 200)")
    ap.add_argument("--warmup-ticks", type=int, default=200, help="Ticks excluded before measurement")
    ap.add_argument("--bots", type=int, default=0, help="Number of real Java movement clients (0..16)")
    ap.add_argument("--world-type", default="superflat", choices=["superflat", "overworld"])
    ap.add_argument("--java-port", type=int, default=39655)
    ap.add_argument("--bedrock-port", type=int, default=39632)
    ap.add_argument("--budget-p95", type=float, default=50.0, help="Maximum allowed work MSPT p95")
    ap.add_argument("--out", default="", help="Optional JSON report including raw tick samples")
    ap.add_argument("--self-test", action="store_true", help="Run offline telemetry and math checks")
    args = ap.parse_args()

    try:
        if not math.isfinite(args.budget_p95) or args.budget_p95 < 0:
            raise ValueError("--budget-p95 must be finite and non-negative")
        report = run_self_test() if args.self_test else benchmark_binary(
            args.binary, args.ticks, args.world_type, args.java_port, args.bedrock_port,
            args.bots, args.warmup_ticks,
        )
        if report.get("ok") and report["mspt_p95"] > args.budget_p95:
            report.update(ok=False, error=f"Work MSPT p95 exceeded {args.budget_p95} ms")
    except (OSError, ValueError) as exc:
        report = {"ok": False, "error": str(exc)}
    output = json.dumps(report, indent=2)
    if args.out:
        Path(args.out).write_text(output + "\n", encoding="utf-8")
    # Raw samples remain available in the JSON file; keep terminal output concise.
    print(json.dumps({k: v for k, v in report.items() if k != "tick_samples"}, indent=2))
    return 0 if report.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
