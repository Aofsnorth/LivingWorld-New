#!/usr/bin/env python3
"""Capture independent physical dry/magma/lava motion on Java 26.3 or LivingWorld.

No builds: use an existing tick-agent.jar and its sibling tick-sink.jar.
Run only in the coordinated exclusive server window:
  python -B tools/difftest/contact_motion_fixture.py --agent .cache/java-tick-agent/tick-agent.jar --port 39920 --out-dir .cache/contact-motion-fresh
  python -B tools/difftest/contact_motion_fixture.py --binary PATH/TO/livingworld.exe --port 39930 --out-dir .cache/contact-motion-candidate

Each case starts a fresh isolated server, uses the same geometry except hazard blocks,
and sends the same fixed position/onGround + ClientTickEnd pairs for BOTH
clients at observed doTick (oracle) or environment:after (candidate)
completion boundaries. The server is not frozen:
freeze/step does not freeze player ticks. The capture rejects missed observed
boundaries but cannot prove the input processing tick. No motion values or
hit counts are assumed; this is evidence acquisition, not a parity comparator.

Oracle traces retain deltaMovement and any additional fields from the
selected agent. Candidate traces retain push, not deltaMovement. Neither
offered wire nor observed completion boundaries prove input acceptance.
Client mode/abilities packets are retained separately from actual state.
"""
import argparse
import hashlib
import json
from pathlib import Path
import select
import shutil
import socket
import struct
import subprocess
import tempfile
import time

from difftest import (Java263Bot, JavaOracleServer, DEFAULT_ORACLE_JAR,
                      _prepare_lw_workdir, _wait_for_tcp_port)


CASES = ("dry", "magma", "lava")
POSITIONS = {"DiffBot": (0.5, 100., 0.5), "Steve": (2.5, 100., 0.5)}
CREATIVE = 12
SURVIVAL = 16
SETTLE = 8
TOTAL = CREATIVE + SURVIVAL + SETTLE
MAX_LAG_NS = 15_000_000
PACKETS = {
    "minecraft:damage_event", "minecraft:set_entity_motion", "minecraft:set_entity_data",
    "minecraft:set_health", "minecraft:game_event", "minecraft:player_abilities",
    "minecraft:player_position", "minecraft:system_chat", "minecraft:entity_event",
    "minecraft:hurt_animation", "minecraft:player_combat_kill", "minecraft:respawn",
    "minecraft:move_entity_pos", "minecraft:move_entity_pos_rot", "minecraft:entity_position_sync",
    "minecraft:sound", "minecraft:sound_entity",
}
GAPS = [
    "Actual per-tick onGround, fluid height, game mode and flying state are not instrumented.",
    "Input packet send timestamp is not the server receive/processing tick.",
    "doTick completion observed via file polling is not a synchronized server barrier.",
    "Client game-event/abilities and NBT query output are separate observations, not per-tick ground truth.",
    "Headless stationary input is not a real client's integrated movement physics.",
]
CANDIDATE_GAPS = [
    "Candidate environment:before/after is not the oracle tick/doTick phase.",
    "Candidate push is not vanilla deltaMovement; no motion-state equivalence is asserted.",
    "Input send timestamps and observed environment boundaries do not establish input processing ticks.",
    "Candidate mode/abilities packets are wire observations, not authoritative flight/mode state.",
    "Candidate trace lacks direct fluid height/membership and ground state.",
    "File polling is not a synchronized server barrier; stationary headless inputs are not real client physics.",
    "Fresh flat world disables mob spawning in config; nonplayer kill is omitted (candidate selector scope).",
    "Candidate randomTickSpeed rule storage is not proof of world random-tick suppression.",
]


def schedule():
    return [{"step": i, "phase": "creative" if i < CREATIVE else
             "survival" if i < CREATIVE + SURVIVAL else "settle",
             "command": "gamemode survival DiffBot" if i == CREATIVE else
             "gamemode creative DiffBot" if i == CREATIVE + SURVIVAL else None,
             "moves": [{"player": name, "position": pos, "on_ground": True,
                        "client_tick_end": True} for name, pos in POSITIONS.items()]}
            for i in range(TOTAL)]


def fixture_commands(case):
    # Same solid floor, walls and observer position; only floor/contact block
    # differs. Absolute half-block coordinates avoid vanilla integer centering.
    commands = ["gamerule spawn_mobs false", "gamerule natural_health_regeneration false",
                "gamerule random_tick_speed 0", "gamemode creative DiffBot",
                "gamemode creative Steve", "kill @e[type=!minecraft:player]",
                "setblock 0 98 0 minecraft:stone",
                "setblock 0 99 0 minecraft:" + ("magma_block" if case == "magma" else "stone"),
                "setblock 0 100 0 minecraft:" + ("lava" if case == "lava" else "air"),
                "setblock 0 101 0 minecraft:air"]
    # Build containment before installing fluid; no early spill.
    contact = commands.pop(-2)
    commands.extend(f"setblock {x} {y} {z} minecraft:stone" for y in (100, 101)
                    for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1)))
    commands.extend((contact, "setblock 2 99 0 minecraft:stone",
                     "setblock 2 100 0 minecraft:air", "setblock 2 101 0 minecraft:air",
                     "op DiffBot", "tp Steve 2.5 100 0.5", "tp DiffBot 0.5 100 0.5"))
    return commands


def candidate_setup(case):
    """Same geometry and modes; adapt only command dialect and safe setup."""
    for command in fixture_commands(case):
        if command in ("kill @e[type=!minecraft:player]", "op DiffBot"):
            # Fresh isolated world, spawnMobs:false and both accounts pre-opped.
            # Do not issue an unsupported kill selector to the player-only command.
            yield command, None, None
        elif command == "gamerule spawn_mobs false":
            yield command, "DiffBot", "gamerule doMobSpawning false"
        elif command == "gamerule random_tick_speed 0":
            yield command, "DiffBot", "gamerule randomTickSpeed 0"
        else:
            # Candidate sends teleport feedback to the command sender; have
            # Steve teleport himself instead of silently assuming remote TP ack.
            sender = "Steve" if command.startswith("tp Steve ") else "DiffBot"
            yield command, sender, command


def packet_ids():
    path = Path(".cache/mc-26.3/generated/reports/packets.json")
    report = json.loads(path.read_text(encoding="utf-8"))["play"]
    names = {v["protocol_id"]: k for k, v in report["clientbound"].items()}
    incoming = {k: v["protocol_id"] for k, v in report["serverbound"].items()}
    for name, expected in (("minecraft:move_player_pos", 30), ("minecraft:client_tick_end", 13),
                           ("minecraft:accept_teleportation", 0), ("minecraft:chat_command", 7)):
        if incoming.get(name) != expected:
            raise ValueError(f"Official serverbound registry mismatch: {name}={incoming.get(name)}")
    return names


class CaptureBot(Java263Bot):
    def __init__(self, port, name, names, record, candidate=False):
        self.names = names
        self.record = record
        self.candidate = candidate
        super().__init__("127.0.0.1", port, name)

    def send_packet(self, pid, payload=b""):
        super().send_packet(pid, payload)
        if self.state == "play" and pid in (0, 7, 13, 30, 44):
            self.record["sent"].append({"ns": time.perf_counter_ns(), "id": pid,
                                        "payload": payload.hex()})

    def _handle_play_packet(self, pid, data):
        name = self.names.get(pid, str(pid))
        if name in PACKETS or (self.candidate and name in {
                "minecraft:block_update", "minecraft:section_blocks_update", "minecraft:add_entity"}):
            self.record["received"].append({"ns": time.perf_counter_ns(), "packet": name,
                                            "id": pid, "payload": data.hex()})
        super()._handle_play_packet(pid, data)


class TraceTail:
    """Read only complete newline-terminated records; preserve raw trace file."""
    def __init__(self, path, candidate=False):
        self.path = path
        self.candidate = candidate
        self.phase = "environment" if candidate else "doTick"
        self.offset = 0
        self.partial = b""
        self.states = []
        self.complete = {}
        self.ready = set()

    def poll(self):
        if not self.path.exists():
            return
        with self.path.open("rb") as stream:
            stream.seek(self.offset)
            chunk = stream.read()
            self.offset += len(chunk)
        lines = (self.partial + chunk).split(b"\n")
        self.partial = lines.pop()
        for raw in lines:
            line = raw.decode("utf-8").rstrip("\r")
            if line.startswith("ERROR"):
                raise RuntimeError(f"Trace agent error: {line}")
            if line in ("READY", "PLAYER_READY"):
                self.ready.add(line)
            if self.candidate:
                if not line.startswith("LW_DAMAGE_STATE "):
                    continue
                data = dict(part.split("=", 1) for part in line.removeprefix("LW_DAMAGE_STATE ").split())
                tick, name, phase = (data.pop(k) for k in ("tick", "player", "phase"))
                if phase not in ("environment:before", "environment:after"):
                    continue
                required = ("entity", "health", "air", "pos", "push")
            else:
                if not line.startswith("STATE\t"):
                    continue
                _, tick, name, phase, details = line.split("\t", 4)
                data = dict(part.split("=", 1) for part in details.split(";"))
                required = ("entity", "health", "inLava", "pos", "motion")
            if name not in POSITIONS:
                continue
            for key in required:
                if key not in data:
                    raise ValueError(f"Missing actual state field {key}")
            tick = int(tick)
            self.states.append({"tick": tick, "name": name, "phase": phase, **data})
            if phase == self.phase + ":after":
                roles = self.complete.setdefault(tick, {})
                if name in roles:
                    raise RuntimeError(f"Duplicate {name} {phase} at tick {tick}")
                roles[name] = time.perf_counter_ns()

    def boundaries(self, after=-1):
        self.poll()
        return sorted(t for t, roles in self.complete.items()
                      if t > after and set(roles) == set(POSITIONS))


def drain(bots, seconds):
    deadline = time.perf_counter() + seconds
    while time.perf_counter() < deadline:
        for bot in bots:
            if bot.state != "play" or bot.disconnected_reason:
                raise RuntimeError(f"{bot.username}: {bot.disconnected_reason or bot.state}")
        ready, _, _ = select.select([bot.sock for bot in bots], [], [],
                                    min(.003, max(0., deadline - time.perf_counter())))
        for bot in bots:
            if bot.rx_buf or bot.sock in ready:
                bot.sock.settimeout(.002)
                try:
                    pid, data = bot.recv_packet()
                except socket.timeout:
                    continue
                bot._handle_play_packet(pid, data)


def next_boundary(tail, bots, previous=None):
    deadline = time.perf_counter() + 10
    while time.perf_counter() < deadline:
        ticks = tail.boundaries(-1 if previous is None else previous)
        if ticks:
            if previous is not None and (ticks != [previous + 1]):
                raise RuntimeError(f"Missed observed player tick boundary after {previous}: {ticks}")
            tick = ticks[-1]
            return tick, max(tail.complete[tick].values())
        drain(bots, .003)
    raise RuntimeError(f"No complete player {tail.phase} boundary")


def summarize_case(report, tail):
    tail.poll()
    if not tail.candidate and tail.ready != {"READY", "PLAYER_READY"}:
        raise RuntimeError("Trace agent readiness markers missing")
    first = report["dispatches"][0]["after_tick"]
    last = report["final_boundary"]
    states = [s for s in tail.states if first <= s["tick"] <= last]
    report["observed_states"] = states
    for name in POSITIONS:
        for phase in (tail.phase + ":before", tail.phase + ":after"):
            snapshots = [s for s in states if s["name"] == name and s["phase"] == phase]
            if [s["tick"] for s in snapshots] != list(range(first, last + 1)):
                raise RuntimeError(f"Incomplete or duplicate {name} {phase} state ticks")
            if any(int(s["entity"]) != report["clients"][name]["entity_id"] for s in snapshots):
                raise RuntimeError(f"{name}: state entity ID changed")
    victim = [s for s in states if s["name"] == "DiffBot" and s["phase"] == tail.phase + ":after"]
    if any(float(s["health"]) <= 0 for s in victim):
        raise RuntimeError("Nonlethal fixture victim died")
    hp = [float(s["health"]) for s in victim]
    hits = [{"tick": s["tick"], "health_before": a, "health_after": b}
            for s, a, b in zip(victim[1:], hp, hp[1:]) if b < a]
    report["observed_hp_loss"] = hits
    if tail.candidate:
        before = {s["tick"]: s for s in states
                  if s["name"] == "DiffBot" and s["phase"] == "environment:before"}
        report["environment_health_changes"] = [
            {"tick": s["tick"], "health_before": float(before[s["tick"]]["health"]),
             "health_after": float(s["health"])}
            for s in victim if float(before[s["tick"]]["health"]) != float(s["health"])]
    if hp[0] != 20.:
        raise RuntimeError("Expected fresh full health")
    if not tail.candidate and any(b > a for a, b in zip(hp, hp[1:])):
        raise RuntimeError("Expected fresh health without healing")
    if not tail.candidate and any(h["tick"] <= first + CREATIVE or h["tick"] > first + CREATIVE + SURVIVAL + 1
           for h in hits):
        raise RuntimeError("HP loss outside scheduled survival exposure/transition")
    if not tail.candidate and bool(hits) != (report["case"] != "dry"):
        raise RuntimeError("Dry control damaged or physical hazard failed to damage")
    # Client game-event feedback is only a wire observation, not a
    # per-tick authoritative game-mode trace.
    sent = report["dispatches"]
    start_ns = sent[CREATIVE]["command_send_start_ns"]
    modes = [p for p in report["clients"]["DiffBot"]["received"]
             if p["packet"] == "minecraft:game_event" and p["ns"] >= start_ns
             and len(bytes.fromhex(p["payload"])) == 5 and p["payload"].startswith("03")]
    report["mode_feedback"] = modes
    if [struct.unpack(">Bf", bytes.fromhex(p["payload"]))[1] for p in modes] != [0., 1.]:
        raise RuntimeError("Missing or unexpected survival/creative mode feedback")
    if not tail.candidate and report["case"] == "lava" and not any(s["inLava"] == "true" for s in victim):
        raise RuntimeError("No observed lava membership")
    if not tail.candidate and report["case"] != "lava" and any(s["inLava"] == "true" for s in victim):
        raise RuntimeError("Dry/magma control unexpectedly in lava")
    # Verify actual recorded outbound payloads, not just the planned list.
    for name, pos in POSITIONS.items():
        actual = [(p["id"], p["payload"]) for p in report["clients"][name]["sent"]
                  if p["id"] in (30, 13)]
        expected = [(30, struct.pack(">dddB", *pos, 1).hex()), (13, "")] * TOTAL
        if actual != expected:
            raise RuntimeError(f"{name}: offered movement wire sequence differs from schedule")
    report["offered_movement_wire_verified"] = True


def run_case(case, port, agent, jar, directory, names, binary=None):
    candidate = binary is not None
    trace = directory / f"{case}.{'log' if candidate else 'tsv'}"
    report = {"case": case, "port": port, "trace": str(trace), "ok": False,
              "implementation": "candidate" if candidate else "official_java_26.3",
              "schedule": schedule(), "dispatches": [], "commands": [], "clients": {},
              "instrumentation_gaps": CANDIDATE_GAPS if candidate else GAPS, "observed_states": [],
              "clock": f"observed {'candidate environment' if candidate else 'oracle doTick'} boundaries; client perf_counter_ns timestamps",
              "input_processing_tick_verified": False}
    tail = TraceTail(trace, candidate)
    oracle = None
    process = workdir = log = None
    bots = []
    try:
        with socket.socket() as check:
            if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                check.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            check.bind(("127.0.0.1", port))
        if candidate:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as check:
                if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
                    check.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
                check.bind(("127.0.0.1", port + 1))
            report["bedrock_port"] = port + 1
            workdir = _prepare_lw_workdir(12345, "127.0.0.1", port, port + 1,
                                           gamemode="creative", extra_ops=list(POSITIONS))
            log = trace.open("wb")
            process = subprocess.Popen([str(binary), "--no-tui", "--trace-damage"],
                                       cwd=workdir, stdout=log, stderr=subprocess.STDOUT)
            if not _wait_for_tcp_port("127.0.0.1", port):
                raise RuntimeError("Candidate did not listen")
        else:
            oracle = JavaOracleServer(jar_path=str(jar), port=port, echo_logs=False,
                                      jvm_args=[f"-javaagent:{agent}={trace.resolve()}"])
            oracle.start()
        for name in POSITIONS:
            record = {"sent": [], "received": []}
            report["clients"][name] = record
            bot = CaptureBot(port, name, names, record, candidate=candidate)
            bots.append(bot)
            if not bot.login():
                raise RuntimeError(f"{name} failed login")
            bot.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            drain(bots, 2.)
            record["entity_id"] = bot.player_eid
        if candidate:
            by_name = {bot.username: bot for bot in bots}
            for original, sender, cmd in candidate_setup(case):
                entry = {"oracle_command": original, "command": cmd, "sender": sender}
                report["commands"].append(entry)
                if cmd is None:
                    entry["omitted"] = "fresh world with preconfigured ops and disabled mob spawning"
                    continue
                bot = by_name[sender]
                start = len(bot.record["received"])
                bot.send_command(cmd)
                drain(bots, .15)
                entry["response_packets"] = bot.record["received"][start:]
            # Block updates and chat responses are evidence, not direct server
            # block-state reads; retain both without assuming command success.
            report["setup_block_updates"] = {bot.username: dict(bot.block_updates) for bot in bots}
            report["setup_geometry_verified"] = False
            report["setup_geometry_evidence"] = "issued matching setblock commands and retained raw feedback; no direct block-state read"
        else:
            for cmd in fixture_commands(case):
                response = oracle.send_command(cmd)
                report["commands"].append({"command": cmd, "response": response})
                drain(bots, .15)
        for bot in bots:
            if (bot.player_eid < 0 or not bot._sent_player_loaded or not bot.chunks_received
                    or tuple(bot.pos) != POSITIONS[bot.username]):
                raise RuntimeError(f"{bot.username}: missing login/chunks/fixture teleport confirmation")
        if bots[0].player_eid == bots[1].player_eid:
            raise RuntimeError("Duplicate client entity ID")
        # NBT queries are outside the measured schedule, with output retained.
        if oracle:
            for name in POSITIONS:
                cmd = f"data get entity {name}"
                report["commands"].append({"command": cmd, "response": oracle.send_command(cmd)})
        drain(bots, .2)
        # Synchronize to a NEW boundary rather than sending on stale history.
        old = tail.boundaries()
        tick, received = next_boundary(tail, bots, old[-1] if old else None)
        initial = [s for s in tail.states if s["tick"] == tick and s["phase"] == tail.phase + ":after"]
        report["initial_state"] = initial
        for state in initial:
            if tuple(float(x) for x in state["pos"].split(",")) != POSITIONS[state["name"]]:
                raise RuntimeError(f"{state['name']}: authoritative initial fixture position differs")
        if len(initial) != 2:
            raise RuntimeError("Missing authoritative initial fixture state")
        if not candidate and (next(s for s in initial if s["name"] == "DiffBot")["inLava"] == "true") != (case == "lava"):
            raise RuntimeError("Initial fixture fluid membership not confirmed")
        for action in report["schedule"]:
            record = {"step": action["step"], "after_tick": tick, "boundary_observed_ns": received,
                      "command": action["command"], "moves": []}
            report["dispatches"].append(record)
            if action["command"]:
                record["command_send_start_ns"] = time.perf_counter_ns()
                bots[0].send_command(action["command"])
            for bot, move in zip(bots, action["moves"]):
                bot.move_to(*move["position"], on_ground=move["on_ground"])
                record["moves"].append({**move, "sent_ns": time.perf_counter_ns()})
            record["complete_ns"] = time.perf_counter_ns()
            if record["complete_ns"] - received > MAX_LAG_NS:
                raise RuntimeError(f"Late movement dispatch at observed tick {tick}")
            tick, received = next_boundary(tail, bots, tick)
            record["following_boundary"] = tick
            record["following_boundary_observed_ns"] = received
        report["final_boundary"] = tick
        drain(bots, .2)
        summarize_case(report, tail)
        if oracle:
            for name in POSITIONS:
                cmd = f"data get entity {name}"
                report["commands"].append({"command": cmd, "response": oracle.send_command(cmd)})
        report["ok"] = True
    except Exception as exc:
        report["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        for bot in bots:
            bot.close()
        try:
            if oracle:
                oracle.stop()
            if process:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
        finally:
            if oracle:
                (directory / f"{case}.log").write_text("\n".join(oracle.logs), encoding="utf-8")
            if log:
                log.close()
            if workdir:
                shutil.rmtree(workdir, ignore_errors=True)
            if not report["observed_states"]:
                report["observed_states"] = tail.states
            (directory / f"{case}.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    return report


def self_test():
    # No sockets or processes; verify equal offered input and actual encoder.
    plans = [fixture_commands(case) for case in CASES]
    assert len({len(p) for p in plans}) == 1
    assert all(sum(a != b for a, b in zip(plans[0], p)) == 1 for p in plans[1:])
    actions = schedule()
    assert len(actions) == TOTAL
    assert [a["step"] for a in actions if a["command"]] == [CREATIVE, CREATIVE + SURVIVAL]
    assert all(a["moves"] == actions[0]["moves"] for a in actions)
    for case in CASES:
        setup = list(candidate_setup(case))
        assert [original for original, _, _ in setup] == fixture_commands(case)
        assert [cmd for _, _, cmd in setup if cmd and cmd.startswith("setblock ")] == [
            cmd for cmd in fixture_commands(case) if cmd.startswith("setblock ")]
        assert ("tp Steve 2.5 100 0.5", "Steve", "tp Steve 2.5 100 0.5") in setup
    class Wire:
        def __init__(self):
            self.sent = []
        def send_packet(self, pid, payload=b""):
            self.sent.append((pid, payload))
    bot = Wire()
    Java263Bot.move_to(bot, *POSITIONS["DiffBot"], on_ground=True)
    assert bot.sent == [(30, struct.pack(">dddB", *POSITIONS["DiffBot"], 1)), (13, b"")]
    names = packet_ids()
    assert names[103] == "minecraft:set_entity_motion"
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "trace.tsv"
        tail = TraceTail(path)
        row = ("STATE\t10\tDiffBot\tdoTick:after\tentity=1;health=20.0;"
               "inLava=true;pos=0.5,100,0.5;motion=0,-0.02,0")
        path.write_bytes(("READY\nPLAYER_READY\n" + row).encode())
        assert tail.boundaries() == [] and not tail.states
        with path.open("ab") as stream:
            stream.write(("\n" + row.replace("DiffBot", "Steve").replace("entity=1", "entity=2") + "\n").encode())
        assert tail.boundaries() == [10] and len(tail.states) == 2
        assert tail.ready == {"READY", "PLAYER_READY"}
        with path.open("ab") as stream:
            stream.write((row.replace("\t10\t", "\t12\t") + "\n" +
                          row.replace("\t10\t", "\t12\t").replace("DiffBot", "Steve") + "\n").encode())
        try:
            next_boundary(tail, [], 10)
        except RuntimeError as exc:
            assert "Missed observed" in str(exc)
        else:
            raise AssertionError("Missed tick was accepted")
        path = Path(directory) / "candidate.log"
        tail = TraceTail(path, candidate=True)
        row = ("LW_DAMAGE_STATE tick=10 player=DiffBot phase=environment:after "
               "entity=100 health=20.0 air=300 fireTicks=0 onFire=false pos=0.5,100,0.5 push=0.0,0.0,0.0")
        path.write_bytes(("unrelated server output\n" + row).encode())
        assert tail.boundaries() == [] and not tail.states
        with path.open("ab") as stream:
            stream.write(("\n" + row.replace("DiffBot", "Steve").replace("entity=100", "entity=101") + "\n").encode())
        assert tail.boundaries() == [10]
        assert all("push" in s and "motion" not in s and "inLava" not in s for s in tail.states)
        with path.open("ab") as stream:
            stream.write((row.replace("tick=10", "tick=12") + "\n" +
                          row.replace("tick=10", "tick=12").replace("DiffBot", "Steve") + "\n").encode())
        try:
            next_boundary(tail, [], 10)
        except RuntimeError as exc:
            assert "Missed observed" in str(exc)
        else:
            raise AssertionError("Missed candidate tick was accepted")
    print("PASS: fixture schedule, real movement encoder, official registry, partial trace and missed-boundary rejection")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--agent", type=Path)
    source.add_argument("--binary", type=Path)
    parser.add_argument("--jar", type=Path, default=Path(DEFAULT_ORACLE_JAR))
    parser.add_argument("--port", type=int, default=39920)
    parser.add_argument("--out-dir", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    if not (args.agent or args.binary) or not args.out_dir:
        parser.error("--agent or --binary, and --out-dir required (use existing compiled artifacts)")
    stride = 2 if args.binary else 1
    if not 1024 <= args.port <= 65535 - (len(CASES) * stride - 1):
        parser.error("Three isolated case ports required, plus adjacent Bedrock ports for candidate")
    binary = args.binary.resolve(strict=True) if args.binary else None
    if binary:
        agent = jar = None
        artifacts = (binary,)
    else:
        agent, jar = args.agent.resolve(strict=True), args.jar.resolve(strict=True)
        sink = agent.with_name("tick-sink.jar").resolve(strict=True)
        artifacts = (agent, sink, jar)
    names = packet_ids()
    directory = args.out_dir.resolve()
    directory.mkdir(parents=True, exist_ok=False)
    hashes = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in artifacts}
    manifest = {"cases": [], "schedule": schedule(), "sha256": hashes,
                "implementation": "candidate" if binary else "official_java_26.3",
                "instrumentation_gaps": CANDIDATE_GAPS if binary else GAPS}
    for i, case in enumerate(CASES):
        report = run_case(case, args.port + i * stride, agent, jar, directory, names, binary=binary)
        manifest["cases"].append({"case": case, "ok": report["ok"], "error": report.get("error"),
                                  "observed_hp_loss": report.get("observed_hp_loss")})
        (directory / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        print(case, "PASS" if report["ok"] else report.get("error"), flush=True)
        if not report["ok"]:
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
