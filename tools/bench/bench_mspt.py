#!/usr/bin/env python3
"""Measure instrumented LivingWorld tick work, optionally with real Java clients.

Examples (run an instrumented binary on an otherwise idle host):
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --bots 2 --ticks 400
  python tools/bench/bench_mspt.py --binary ./livingworld.exe --workload lava --lava-trials 3
  python tools/bench/bench_mspt.py --self-test

Work MSPT is the elapsed time inside tick_once, excluding pacing sleep and
any sub-tick polling outside tick_once. TPS is measured independently from
the server's monotonic tick timestamps. Missing telemetry is a hard error.
Movement is offered once per observed server tick boundary, not wall time.
Telemetry does not acknowledge when the server processes individual packets.
"""
import argparse
from collections import deque
from dataclasses import asdict, dataclass
import hashlib
import json
import math
import os
from pathlib import Path
import queue
import re
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "difftest"))
from difftest import Java263Bot, decode_varint_from_buf  # noqa: E402


TARGET_TICK_MS = 50.0
MIN_BENCH_TICKS = 200
TAIL_TICKS = 10
MOVEMENT_WARMUP_TICKS = 40
MAX_DISPATCH_LAG_NS = 15_000_000
LAVA_COMMAND_SPACING = 4
LAVA_SETUP_SETTLE = 20
LAVA_MIN_TICKS = 20
LAVA_MAX_TICKS = 32
LAVA_TRACE_PACKETS = {
    8: "block_update", 25: "damage_event", 34: "entity_event", 39: "game_event",
    43: "hurt_animation", 73: "player_position", 84: "respawn",
    101: "entity_metadata", 103: "entity_motion", 106: "set_health", 118: "sound_entity",
    119: "sound", 124: "system_chat",
}
TELEMETRY_RE = re.compile(
    r"LW_BENCH tick=(\d+) work_ns=(\d+) online=(\d+) end_ns=(\d+)"
)
PHASES = ("input", "scheduled", "random", "players", "entities", "tail")
PROFILE_RE = re.compile(r"LW_PROFILE tick=(\d+)" + "".join(fr" {p}=(\d+)" for p in PHASES))


@dataclass(frozen=True)
class TickSample:
    tick: int
    work_ns: int
    online: int
    end_ns: int


@dataclass(frozen=True)
class MovementDispatch:
    after_tick: int
    received_ns: int
    sent_ns: tuple[int, ...]


def movement_position(anchor: tuple[float, float, float], step: int) -> tuple[float, float, float]:
    x, y, z = anchor
    # Move toward the center of the spawn chunk so repeated movement does
    # not cross a chunk boundary merely because spawn is at x=0.
    direction = 1 if x % 16 < 8 else -1
    return x + direction * (0.15 if step % 2 == 0 else 0.30), y, z


def validate_dispatch(dispatch: MovementDispatch, following: TickSample,
                      following_received_ns: int, clock_offset_upper_ns: int,
                      bots: int) -> tuple[int, int]:
    if bots <= 0 or dispatch.after_tick + 1 != following.tick or len(dispatch.sent_ns) != bots:
        raise ValueError("Incomplete movement dispatch at tick boundary")
    if tuple(sorted(dispatch.sent_ns)) != dispatch.sent_ns or dispatch.sent_ns[0] < dispatch.received_ns:
        raise ValueError("Non-monotonic movement dispatch")
    completed_ns = dispatch.sent_ns[-1]
    lag_ns = completed_ns - dispatch.received_ns
    # For two monotonic clocks with the same rate, receipt minus server end
    # time is an upper bound on their offset (it includes transport delay).
    # This catches definitely late sends; it cannot prove timely processing.
    latest_possible_start_ns = following.end_ns - following.work_ns + clock_offset_upper_ns
    lead_upper_ns = latest_possible_start_ns - completed_ns
    if lag_ns > MAX_DISPATCH_LAG_NS or completed_ns >= following_received_ns or lead_upper_ns <= 0:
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
    if (not isinstance(spec, dict) or spec.get("version") not in ("tick_boundary_v1", "lava_contact_v1")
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
                       world_type: str, bots: int, lava_trial: bool = False):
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
    if lava_trial:
        # Both roles issue their own teleport; this also guarantees the
        # existing command path sends each role its position synchronization.
        (cfg_path.parent / "ops.txt").write_text("BenchBot0\nBenchBot1\n", encoding="utf-8")


class ScheduledJavaBot(Java263Bot):
    """Serialize writes from the receiver and benchmark scheduler."""

    def __init__(self, *args, **kwargs):
        self.send_lock = threading.RLock()
        super().__init__(*args, **kwargs)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

    def send_packet(self, pid: int, payload: bytes = b""):
        with self.send_lock:
            super().send_packet(pid, payload)

    def move_to(self, x: float, y: float, z: float, on_ground: bool = True):
        with self.send_lock:
            super().move_to(x, y, z, on_ground)


class LoadBot(threading.Thread):
    """Drain one Java client's packets; the main thread schedules movement."""

    def __init__(self, port: int, index: int, stop: threading.Event, capture: bool = False):
        super().__init__(daemon=True)
        self.port = port
        self.name = f"BenchBot{index}"
        self.stop = stop
        self.ready = threading.Event()
        self.error: str | None = None
        self.moves = 0
        self.chunks_received = 0
        self.anchor: tuple[float, float, float] | None = None
        self.bot: ScheduledJavaBot | None = None
        self.capture = capture
        self.trace: list[dict] = []
        self.trace_lock = threading.Lock()

    def snapshot_trace(self) -> list[dict]:
        with self.trace_lock:
            return self.trace[:]

    def send_command(self, command: str) -> int:
        if not self.ready.is_set() or self.bot is None:
            raise RuntimeError(f"{self.name}: not ready for command")
        self.bot.send_command(command)
        return time.perf_counter_ns()

    def send_movement(self, step: int) -> int:
        if not self.ready.is_set() or self.anchor is None or self.bot is None:
            raise RuntimeError(f"{self.name}: not ready for scheduled movement")
        self.bot.move_to(*movement_position(self.anchor, step))
        self.moves += 1
        return time.perf_counter_ns()

    def run(self):
        try:
            self.bot = ScheduledJavaBot("127.0.0.1", self.port, self.name)
            if not self.bot.login():
                raise RuntimeError(f"login failed: {self.bot.disconnected_reason}")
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
    # Packet order on the victim TCP stream provides stronger phase evidence
    # than comparing independent client/server clocks.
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
        # Include late feedback during the fixed tail; no inference that
        # packet receipt time equals server enqueue time or simulation tick.
        window = [p for p in trace if p["received_ns"] >= survival["received_ns"]]
        # Filter entity-addressed feedback to the actual victim. Positional
        # sound packets cannot be attributed by entity ID.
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
                     profile: bool = False) -> dict:
    if lava_trial:
        if not LAVA_MIN_TICKS <= ticks <= LAVA_MAX_TICKS or bots != 2:
            raise ValueError("Lava trials require two bots and 20–32 measured ticks")
    elif ticks < MIN_BENCH_TICKS or warmup_ticks < 1 or not 0 <= bots <= 16:
        raise ValueError(f"Require ticks >= {MIN_BENCH_TICKS}, warmup >= 1, and 0..16 bots")
    schedule = lava_schedule(warmup_ticks, ticks) if lava_trial else {}
    binary = str(Path(binary).resolve(strict=True))
    ensure_ports_available(java_port, bedrock_port)
    stop = threading.Event()
    clients: list[LoadBot] = []
    tail = deque(maxlen=20)
    lines: queue.Queue = queue.Queue()
    total_ticks = warmup_ticks + ticks + TAIL_TICKS
    movement_warmup = min(MOVEMENT_WARMUP_TICKS, warmup_ticks // 2)
    movement_start = warmup_ticks - movement_warmup
    measurement_end = warmup_ticks + ticks
    ready_tick = min(schedule) if lava_trial else movement_start
    keep_online_until = total_ticks - 1 if lava_trial else measurement_end
    with tempfile.TemporaryDirectory(prefix="lw_mspt_") as tmpdir:
        # Relative config path avoids the server's fixed-length path limit.
        write_bench_config(Path(tmpdir) / "config/config.yml", java_port, bedrock_port, world_type, bots, lava_trial)
        env = {k: v for k, v in os.environ.items()
               if not k.upper().startswith(("LW_", "LIVINGWORLD_"))}
        proc = subprocess.Popen(
            [binary, "--no-tui", "--config", "config/config.yml",
             "--bench-metrics", "--ticks", str(total_ticks)] + (["--bench-profile"] if profile else []),
            cwd=tmpdir, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, encoding="utf-8", errors="replace", bufsize=1,
        )

        def read_output():
            try:
                for line in proc.stdout:
                    lines.put((line, time.perf_counter_ns()))
            finally:
                lines.put(None)

        reader = threading.Thread(target=read_output, daemon=True)
        reader.start()
        previous = None
        preceding = None
        samples = []
        profile_rows = {}
        pending_dispatch = None
        dispatches = []
        clock_offset_upper_ns = None
        initial_chunks = []
        final_chunks = []
        commands = []
        fixture_positions = []
        try:
            deadline = time.monotonic() + max(60, total_ticks * 0.25 + 30)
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
                tail.append(line.rstrip())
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
                    continue
                if previous is None:
                    if sample.tick != 1:
                        raise ValueError("Benchmark telemetry must begin at tick 1")
                    for i in range(bots):
                        client = LoadBot(java_port, i, stop, capture=lava_trial)
                        clients.append(client)
                        client.start()
                elif sample.tick != previous.tick + 1 or sample.end_ns <= previous.end_ns:
                    raise ValueError(f"Missing, duplicate, or non-monotonic tick: {sample}")
                previous = sample
                if sample.tick <= keep_online_until:
                    offset = received_ns - sample.end_ns
                    clock_offset_upper_ns = (offset if clock_offset_upper_ns is None
                                             else min(clock_offset_upper_ns, offset))
                    check_bots(clients, require_ready=sample.tick >= ready_tick)
                if pending_dispatch is not None:
                    validate_dispatch(pending_dispatch, sample, received_ns, clock_offset_upper_ns,
                                      1 if lava_trial else bots)
                    dispatches.append((pending_dispatch, sample, received_ns))
                    pending_dispatch = None
                if ready_tick <= sample.tick <= keep_online_until and sample.online != bots:
                    raise RuntimeError(f"Tick {sample.tick}: expected {bots} online players, "
                                       f"observed {sample.online}")
                if sample.tick == warmup_ticks:
                    preceding = sample
                    initial_chunks = [bot.chunks_received for bot in clients]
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
                    if time.perf_counter_ns() - received_ns > MAX_DISPATCH_LAG_NS:
                        raise RuntimeError(f"Telemetry backlog at command tick {sample.tick}")
                    sent_ns = clients[sender].send_command(command)
                    commands.append({"after_tick": sample.tick, "sender": sender, "command": command,
                                     "expected_reply": expected_reply, "received_ns": received_ns,
                                     "sent_ns": sent_ns})
                    pending_dispatch = MovementDispatch(sample.tick, received_ns, (sent_ns,))
                elif not lava_trial and bots and movement_start <= sample.tick < measurement_end:
                    if time.perf_counter_ns() - received_ns > MAX_DISPATCH_LAG_NS:
                        raise RuntimeError(f"Telemetry backlog at tick {sample.tick}")
                    sent_ns = tuple(bot.send_movement(sample.tick - movement_start) for bot in clients)
                    pending_dispatch = MovementDispatch(sample.tick, received_ns, sent_ns)
                if sample.tick == measurement_end:
                    final_chunks = [bot.chunks_received for bot in clients]
                if sample.tick == keep_online_until:
                    stop.set()
            if proc.wait(timeout=10) != 0:
                raise RuntimeError(f"Server exited with code {proc.returncode}")
            if previous is None:
                raise RuntimeError("No LW_BENCH telemetry: cannot infer MSPT from paced wall time")
            if previous.tick != total_ticks or preceding is None:
                raise RuntimeError(f"Incomplete benchmark: final tick {previous.tick}, expected {total_ticks}")
            stats = summarize_mspt(samples, preceding, ticks, bots)
            if profile:
                if set(profile_rows) != set(range(1, total_ticks+1)):
                    raise ValueError("Incomplete phase telemetry")
                if any(sum(profile_rows[s.tick]) != s.work_ns for s in samples):
                    raise ValueError("Phase timings do not partition measured tick work")
                stats["phase_profile"] = {
                    name: {
                        "mean_ms": statistics.fmean(profile_rows[s.tick][i] for s in samples) / 1e6,
                        "p95_ms": percentile(sorted(profile_rows[s.tick][i] / 1e6 for s in samples), 95),
                    } for i, name in enumerate(PHASES)
                }
                stats["profile_samples_ns"] = [dict(tick=s.tick, **dict(zip(PHASES, profile_rows[s.tick])))
                                               for s in samples]
            if lava_trial:
                if [d.after_tick for d, _, _ in dispatches] != list(schedule):
                    raise ValueError("Incomplete lava command schedule")
                for bot in clients:
                    bot.join(timeout=5)
                    if bot.is_alive() or bot.error:
                        raise RuntimeError(f"{bot.name}: receiver did not finish cleanly: {bot.error}")
                for record, (d, following, received) in zip(commands, dispatches):
                    lag, lead = validate_dispatch(d, following, received, clock_offset_upper_ns, 1)
                    record.update(dispatch_lag_ns=lag, next_tick_lead_upper_ns=lead,
                                  following_tick=asdict(following), following_received_ns=received)
                for record in commands:
                    reply = command_reply(clients[record["sender"]].snapshot_trace(), record["received_ns"],
                                          record["expected_reply"])
                    if reply is None:
                        raise ValueError(f"Missing command reply: {record['command']}")
                    record["reply"] = reply
                spec = {"version": "lava_contact_v1", "world_type": world_type, "seed": 12345,
                        "warmup_ticks": warmup_ticks, "ticks": ticks, "java_bots": bots,
                        "anchors": [bot.anchor for bot in clients], "view_distance": 4,
                        "simulation_distance": 4, "spawn_mobs": True, "persistence": False,
                        "weather_cycle": False, "initial_gamemode": "creative",
                        "schedule": [[tick, *action] for tick, action in schedule.items()],
                        "tail_ticks": TAIL_TICKS, "heals": 0}
                stats.update(ok=True, binary=binary, workload="java_physical_lava_contact",
                             workload_spec=spec, workload_fingerprint=workload_fingerprint(spec),
                             lava_observation=lava_observation(clients, commands),
                             command_dispatches=commands, clock_offset_upper_ns=clock_offset_upper_ns,
                             confirmed_fixture_positions=fixture_positions,
                             chunks_before_measurement=initial_chunks, chunks_at_measurement_end=final_chunks,
                             clock_scope="client perf_counter_ns; independent server monotonic clock",
                             tick_samples=[asdict(s) for s in samples], preceding_sample=asdict(preceding),
                             packet_traces={bot.name: bot.snapshot_trace() for bot in clients})
                return stats
            expected_schedule = list(range(movement_start, measurement_end)) if bots else []
            if [d.after_tick for d, _, _ in dispatches] != expected_schedule:
                raise RuntimeError("Incomplete scheduled movement workload")
            measured_dispatches = [(d, following, received) for d, following, received in dispatches
                                   if d.after_tick >= warmup_ticks]
            timing = [validate_dispatch(d, following, received, clock_offset_upper_ns, bots)
                      for d, following, received in dispatches]
            measured_timing = timing[-ticks:] if bots else []
            load = []
            for bot, start_chunks, end_chunks in zip(clients, initial_chunks, final_chunks):
                if bot.moves != len(expected_schedule):
                    raise RuntimeError(f"{bot.name}: expected {len(expected_schedule)} total moves, got {bot.moves}")
                load.append({"name": bot.name, "chunks_received": end_chunks,
                             "chunks_before_measurement": start_chunks,
                             "chunks_during_measurement": end_chunks - start_chunks,
                             "anchor": bot.anchor, "movement_warmup_packets_sent": movement_warmup,
                             "movement_packets_sent": len(measured_dispatches),
                             "client_tick_end_packets_sent": len(measured_dispatches),
                             "movement_packets_per_sec": round(ticks / stats["total_wall_sec"], 3)})
            spec = {
                "version": "tick_boundary_v1", "world_type": world_type, "seed": 12345,
                "warmup_ticks": warmup_ticks, "ticks": ticks, "java_bots": bots,
                "movement_warmup_ticks": movement_warmup if bots else 0,
                "movement_per_bot_per_tick": 1 if bots else 0,
                "anchors": [bot.anchor for bot in clients], "view_distance": 4,
                "simulation_distance": 4, "spawn_mobs": True, "persistence": False,
                "weather_cycle": False, "gamemode": "creative",
            }
            stats.update(ok=True, binary=binary, world_type=world_type, seed=12345,
                         warmup_ticks=warmup_ticks, java_bots=bots, view_distance=4,
                         simulation_distance=4, spawn_mobs=True, persistence=False,
                         weather_cycle=False, gamemode="creative",
                         workload="java_spawn_movement_tick_scheduled" if bots else "idle",
                         workload_spec=spec, workload_fingerprint=workload_fingerprint(spec),
                         movement_scope="one position + ClientTickEnd pair per observed tick boundary; "
                                        "server receive/processing tick not acknowledged",
                         movement_dispatch_clock_scope="client perf_counter_ns, estimated offset upper bound "
                                                       "assuming the same monotonic clock rate as server",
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
                         preceding_sample=asdict(preceding))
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
            stop.set()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            reader.join(timeout=5)
            proc.stdout.close()
            for bot in clients:
                bot.join(timeout=5)


def benchmark_lava(binary: str, ticks: int, trials: int, world_type: str,
                   java_port: int, bedrock_port: int, warmup_ticks: int) -> dict:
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
        # A fresh process and temporary world guarantee no persisted victim
        # health, effects, or damage cooldown from the prior trial.
        try:
            trial = benchmark_binary(binary, ticks, world_type, jp, bp, 2, warmup_ticks, lava_trial=True)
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
    # Pool work samples, not per-trial percentiles. Keep the individual
    # distributions and observed damage counts available in the report.
    work = sorted(sample["work_ns"] / 1e6 for trial in results for sample in trial["tick_samples"])
    spec = dict(results[0]["workload_spec"], trials=trials)
    elapsed = sum(trial["total_wall_sec"] for trial in results)
    return {
        "ok": True, "binary": results[0]["binary"], "workload": "java_physical_lava_contact",
        "workload_spec": spec, "workload_fingerprint": workload_fingerprint(spec),
        "ticks_per_trial": ticks, "trial_count": trials, "sample_count": len(work),
        "total_wall_sec": round(elapsed, 6), "effective_tps": round(len(work) / elapsed, 4),
        "mspt_mean": round(statistics.fmean(work), 6),
        "mspt_p50": round(percentile(work, 50), 6), "mspt_p95": round(percentile(work, 95), 6),
        "mspt_p99": round(percentile(work, 99), 6), "mspt_min": work[0], "mspt_max": work[-1],
        "ticks_over_50ms": sum(x > TARGET_TICK_MS for x in work),
        "measurement_mode": "server_tick_work_ns", "measurement_scope": results[0]["measurement_scope"],
        "damage_scope": "actual observed nonlethal health loss and feedback, not matched damage counts; "
                        "command processing ticks are not acknowledged",
        "trial_summaries": [{"trial": t["trial"], "mspt_mean": t["mspt_mean"],
                             "mspt_p95": t["mspt_p95"], "mspt_p99": t["mspt_p99"],
                             "final_hp": t["lava_observation"]["final_hp"],
                             "hp_loss_count": t["lava_observation"]["hp_loss_count"],
                             "hp_loss_interarrival_ms": t["lava_observation"]["hp_loss_interarrival_ms"],
                             "roles": t["lava_observation"]["roles"]} for t in results],
        "trials": results,
    }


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
    assert movement_position((0.0, 4.0, 0.0), 0) == (0.15, 4.0, 0.0)
    assert movement_position((0.0, 4.0, 0.0), 1) == (0.30, 4.0, 0.0)
    # Check the actual inherited movement encoder and frame order without
    # opening sockets, including the ClientTickEnd packet for every step.
    class CaptureSocket:
        def __init__(self):
            self.frames = []

        def sendall(self, data):
            self.frames.append(data)

    client = ScheduledJavaBot.__new__(ScheduledJavaBot)
    client.send_lock = threading.RLock()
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
    for x in (-16.0, -0.01, 0.0, 15.99, 16.0):
        assert all(math.floor(movement_position((x, 4.0, 0.0), step)[0] / 16)
                   == math.floor(x / 16) for step in (0, 1))
    offset = 10_000_000_000
    received = preceding.end_ns + offset + 1_000_000
    dispatched = MovementDispatch(preceding.tick, received, (received + 1_000_000, received + 2_000_000))
    following_received = samples[0].end_ns + offset + 1_000_000
    lag, lead = validate_dispatch(dispatched, samples[0], following_received, offset, 2)
    assert lag == 2_000_000 and lead == 46_550_000
    spec = {"version": "tick_boundary_v1", "ticks": 250, "anchors": [[0.0, 4.0, 0.0]]}
    reference = {"workload_spec": spec, "workload_fingerprint": workload_fingerprint(spec)}
    verify_workload_match(reference, reference)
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
    ap.add_argument("--workload", choices=["movement", "lava"], default="movement")
    ap.add_argument("--lava-ticks", type=int, default=32, help="Nonlethal measured ticks per fresh lava victim (20–32)")
    ap.add_argument("--lava-trials", type=int, default=3, help="Fresh isolated lava trials, sequential ports")
    ap.add_argument("--world-type", default="superflat", choices=["superflat", "overworld"])
    ap.add_argument("--java-port", type=int, default=39655)
    ap.add_argument("--bedrock-port", type=int, default=39632)
    ap.add_argument("--budget-p95", type=float, default=50.0, help="Maximum allowed work MSPT p95")
    ap.add_argument("--out", default="", help="Optional JSON report including raw tick samples")
    ap.add_argument("--compare-workload", type=Path,
                    help="Require the same offered movement workload as this scheduled benchmark JSON")
    ap.add_argument("--self-test", action="store_true", help="Run offline telemetry and math checks")
    ap.add_argument("--profile-tick", action="store_true", help="Measure internal phases in a separate diagnostic run")
    args = ap.parse_args()

    try:
        if not math.isfinite(args.budget_p95) or args.budget_p95 < 0:
            raise ValueError("--budget-p95 must be finite and non-negative")
        reference = json.loads(args.compare_workload.read_text(encoding="utf-8")) if args.compare_workload else None
        if args.compare_workload:
            verify_workload_match(reference, reference)
        if args.self_test:
            report = run_self_test()
        elif args.workload == "lava":
            if args.profile_tick:
                raise ValueError("Phase profiling is currently supported for movement workload only")
            if args.bots not in (0, 2):
                raise ValueError("Lava workload uses exactly two clients: victim and observer")
            report = benchmark_lava(args.binary, args.lava_ticks, args.lava_trials,
                                    args.world_type, args.java_port, args.bedrock_port, args.warmup_ticks)
        else:
            report = benchmark_binary(args.binary, args.ticks, args.world_type, args.java_port,
                                      args.bedrock_port, args.bots, args.warmup_ticks, profile=args.profile_tick)
        if report.get("ok") and report["mspt_p95"] > args.budget_p95:
            report.update(ok=False, error=f"Work MSPT p95 exceeded {args.budget_p95} ms")
        if reference is not None and "workload_fingerprint" in report:
            try:
                verify_workload_match(report, reference)
                report["workload_matches_reference"] = True
            except ValueError as exc:
                report.update(ok=False, error=str(exc), workload_matches_reference=False)
    except (OSError, ValueError) as exc:
        report = {"ok": False, "error": str(exc)}
    output = json.dumps(report, indent=2)
    if args.out:
        Path(args.out).write_text(output + "\n", encoding="utf-8")
    # Raw samples remain available in the JSON file; keep terminal output concise.
    print(json.dumps({k: v for k, v in report.items()
                      if k not in ("tick_samples", "movement_dispatches", "packet_traces", "trials", "profile_samples_ns")}, indent=2))
    return 0 if report.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
