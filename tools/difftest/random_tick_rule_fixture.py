"""Compare actual block transitions with random ticks disabled, then enabled.

Uses a covered 16x16 grass layer, not synthetic RNG expectations. Exact
zero-speed block state equality is separate from stochastic enabled decay.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time

from contact_motion_fixture import CaptureBot, TraceTail, drain, next_boundary, packet_ids
from difftest import JavaOracleServer, DEFAULT_ORACLE_JAR, _prepare_lw_workdir, _wait_for_tcp_port
from fire_contact_fixture import block_updates, ORACLE_SHA1

ROOT = Path(".cache/mc-26.3/generated/reports/blocks.json")
CELLS = {(x, 100, z) for x in range(16) for z in range(16)}

class SinglePlayerTrace(TraceTail):
    def boundaries(self, after=-1):
        self.poll()
        return sorted(t for t, roles in self.complete.items()
                      if t > after and "DiffBot" in roles)

def run(args):
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    candidate = bool(args.binary)
    trace = out / ("candidate.log" if candidate else "oracle.tsv")
    report = {"implementation": "candidate" if candidate else "official_java_26.3",
              "complete": False, "commands": [], "sent": [], "received": []}
    oracle = proc = workdir = log = bot = None
    try:
        registry = json.loads(ROOT.read_text(encoding="utf-8"))
        grass = {s["id"] for s in registry["minecraft:grass_block"]["states"]}
        dirt = {s["id"] for s in registry["minecraft:dirt"]["states"]}
        if candidate:
            binary = args.binary.resolve(strict=True)
            report["binary_sha256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
            workdir = _prepare_lw_workdir(12345, "127.0.0.1", args.port, args.port+1)
            log = trace.open("wb")
            proc = subprocess.Popen([str(binary), "--no-tui", "--trace-damage"], cwd=workdir,
                                    stdout=log, stderr=subprocess.STDOUT)
            assert _wait_for_tcp_port("127.0.0.1", args.port)
        else:
            jar = Path(DEFAULT_ORACLE_JAR).resolve(strict=True)
            assert hashlib.sha1(jar.read_bytes()).hexdigest() == ORACLE_SHA1
            report["jar_sha1"] = ORACLE_SHA1
            agent = args.agent.resolve(strict=True)
            report["agent_sha256"] = hashlib.sha256(agent.read_bytes()).hexdigest()
            oracle = JavaOracleServer(jar_path=str(jar), port=args.port, echo_logs=False,
                                      jvm_args=[f"-javaagent:{agent}={trace}"])
            oracle.start()
        tail = SinglePlayerTrace(trace, candidate)
        bot = CaptureBot(args.port, "DiffBot", packet_ids(), report, candidate=True)
        assert bot.login()
        drain([bot], 2)
        if oracle:
            oracle.send_command("op DiffBot")
        rule = "randomTickSpeed" if candidate else "random_tick_speed"
        def cmd(s):
            report["commands"].append(s)
            bot.send_command(s)
            drain([bot], .2)
        cmd(f"gamerule {rule} 0")
        cmd("tp DiffBot 0.5 102 0.5")
        assert tuple(bot.pos) == (0.5, 102.0, 0.5), bot.pos
        cmd("fill 0 101 0 15 101 15 minecraft:stone")
        cmd("fill 0 100 0 15 100 15 minecraft:grass_block")
        def states():
            latest, seen_grass = {}, set()
            for p in report["received"]:
                if p["packet"] in ("minecraft:block_update", "minecraft:section_blocks_update"):
                    for xyz, state in block_updates(p):
                        if xyz in CELLS:
                            latest[xyz] = state
                            if state in grass:
                                seen_grass.add(xyz)
            assert seen_grass == CELLS, f"missing grass placement evidence: {len(seen_grass)}/256"
            assert set(latest) == CELLS
            return {"grass": sum(s in grass for s in latest.values()),
                    "dirt": sum(s in dirt for s in latest.values()),
                    "states": [[*xyz, state] for xyz, state in sorted(latest.items())]}
        def ticks(n):
            old = tail.boundaries()
            tick, _ = next_boundary(tail, [bot], old[-1] if old else None)
            first = tick
            for _ in range(n):
                bot.move_to(0.5, 102, 0.5, on_ground=True)
                tick, _ = next_boundary(tail, [bot], tick)
            assert tick == first + n
            drain([bot], .2)
        ticks(100)
        report["disabled"] = states()
        cmd(f"gamerule {rule} 64")
        ticks(60)
        report["enabled"] = states()
        report["complete"] = True
        report["zero_speed_ok"] = report["disabled"]["grass"] == 256
        report["positive_speed_observed"] = report["enabled"]["dirt"] > report["disabled"]["dirt"]
    except Exception as e:
        report["error"] = f"{type(e).__name__}: {e}"
    finally:
        if bot:
            bot.close()
        if oracle:
            oracle.stop()
            (out / "oracle.log").write_text("\n".join(oracle.logs), encoding="utf-8")
        if proc:
            proc.terminate()
            proc.wait(timeout=15)
        if log:
            log.close()
        if workdir:
            shutil.rmtree(workdir, ignore_errors=True)
        (out / "capture.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print({k: v if k not in ("disabled", "enabled") else {x: v[x] for x in ("grass", "dirt")}
           for k,v in report.items() if k not in ("sent","received")})
    return 0 if report.get("zero_speed_ok") and report.get("positive_speed_observed") else 1


def compare(oracle_dir, candidate_dir):
    oracle, candidate = [json.loads((p / "capture.json").read_text(encoding="utf-8"))
                         for p in (oracle_dir, candidate_dir)]
    if not (oracle.get("complete") and candidate.get("complete")
            and oracle.get("implementation") == "official_java_26.3"
            and oracle.get("jar_sha1") == ORACLE_SHA1
            and candidate.get("implementation") == "candidate"
            and candidate.get("binary_sha256")):
        raise ValueError("Incomplete or unbound captures")
    for capture in (oracle, candidate):
        for phase in ("disabled", "enabled"):
            rows = capture[phase]["states"]
            if len(rows) != len(CELLS) or {tuple(row[:3]) for row in rows} != CELLS:
                raise ValueError("Missing or duplicate block coordinates")
    exact = oracle["disabled"]["states"] == candidate["disabled"]["states"]
    restored = (oracle["enabled"]["dirt"] > oracle["disabled"]["dirt"]
                and candidate["enabled"]["dirt"] > candidate["disabled"]["dirt"])
    return {"ok": exact and restored and oracle["zero_speed_ok"] and candidate["zero_speed_ok"],
            "exact_disabled_states": exact, "positive_speed_observed_both": restored,
            "exact_enabled_states": oracle["enabled"]["states"] == candidate["enabled"]["states"],
            "scope": "exact 256 disabled states; positive-speed behavior only, not RNG parity",
            "oracle": {phase: {k: oracle[phase][k] for k in ("grass", "dirt")}
                       for phase in ("disabled", "enabled")},
            "candidate": {phase: {k: candidate[phase][k] for k in ("grass", "dirt")}
                          for phase in ("disabled", "enabled")}}


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    group = p.add_mutually_exclusive_group(required=True)
    group.add_argument("--agent", type=Path)
    group.add_argument("--binary", type=Path)
    group.add_argument("--compare", nargs=2, type=Path)
    p.add_argument("--port", type=int, default=39962)
    p.add_argument("--out", type=Path, required=True)
    args = p.parse_args()
    if args.compare:
        result = compare(*args.compare)
        args.out.write_text(json.dumps(result, indent=2), encoding="utf-8")
        print(json.dumps(result, indent=2))
        raise SystemExit(0 if result["ok"] else 1)
    raise SystemExit(run(args))
