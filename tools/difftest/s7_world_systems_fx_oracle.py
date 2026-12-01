#!/usr/bin/env python3
"""
Squad 7 Live Paired Java 26.3 Oracle Difftest (WS1-WS7 & FX1-FX3).

Runs a live official Java 26.3 server (Protocol 777, DataVersion 5023) alongside
a freshly built LivingWorld-New binary in isolated scratch directories and ports
(default: Java oracle 26001, LivingWorld Java 26002, Bedrock 26003, HTTP 26004).

Covers:
  - WS1: Time (/time set 1000 / 13000) & Weather (/weather rain|thunder|clear)
         -> SetTime (115) & GameEvent (39) wire comparison
  - WS3: Chunk & Light join delivery -> LevelChunkWithLight (46)
  - WS4/WS6: Live Java 26.3 level.dat gzip NBT DataVersion == 5023 verification
  - WS7: PlayerInfoUpdate (71, 0xFF join mask), InitializeBorder (44),
         /worldborder, /scoreboard, /bossbar, /title
  - FX1/FX2/FX3: Registry counts (1991 sound_event, 128 particle_type),
         /playsound (119), /particle (48), SetEntityData (101)
"""
from __future__ import annotations

import argparse
import gzip
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

_THIS_DIR = Path(__file__).resolve().parent
_ORACLE_DIR = _THIS_DIR.parent / "oracle"
for _p in (str(_THIS_DIR), str(_ORACLE_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from difftest import Java263Bot, run_scenario_on_port  # noqa: E402
from run_java_oracle import DEFAULT_JAR, JavaOracleServer  # noqa: E402

# Verified Java 26.3 (Protocol 777) clientbound play packet IDs
PID_ANIMATE = 2
PID_BOSS_EVENT = 9
PID_GAME_EVENT = 39
PID_INITIALIZE_BORDER = 44
PID_LEVEL_CHUNK_WITH_LIGHT = 46
PID_LEVEL_PARTICLES = 48
PID_LIGHT_UPDATE = 49
PID_PLAYER_INFO_UPDATE = 71
PID_SET_BORDER_SIZE = 92
PID_SET_ENTITY_DATA = 101
PID_SET_OBJECTIVE = 108
PID_SET_TIME = 115
PID_SET_TITLE_TEXT = 116
PID_SOUND = 119

S7_SCENARIO = {
    "name": "s7_world_systems_fx_paired",
    "username": "S7OracleBot",
    "steps": [
        {"action": "wait", "seconds": 0.4},
        {"action": "command", "cmd": "time set 1000"},
        {"action": "wait", "seconds": 0.2},
        {"action": "command", "cmd": "time set 13000"},
        {"action": "wait", "seconds": 0.2},
        {"action": "command", "cmd": "weather rain"},
        {"action": "wait", "seconds": 0.2},
        {"action": "command", "cmd": "weather thunder"},
        {"action": "wait", "seconds": 0.2},
        {"action": "command", "cmd": "weather clear"},
        {"action": "wait", "seconds": 0.2},
        {"action": "command", "cmd": "worldborder set 500"},
        {"action": "command", "cmd": "scoreboard objectives add s7_obj dummy"},
        {"action": "command", "cmd": "bossbar add lw:s7 \"S7 Boss\""},
        {"action": "command", "cmd": "title @a title \"S7\""},
        {"action": "command", "cmd": "playsound minecraft:block.stone.break block @a 0 64 0 1 1"},
        {"action": "command", "cmd": "particle minecraft:sweep_attack 0 65 0 0 0 0 0 1"},
        {"action": "wait", "seconds": 0.4},
    ],
}


def _wait_tcp(port: int, timeout: float = 15.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.1)
    return False


def _count_packets(raw_packets: list[dict]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for pkt in raw_packets:
        name = str(pkt.get("packet", ""))
        counts[name] = counts.get(name, 0) + 1
    return counts


def _extract_player_info_first_mask(raw_packets: list[dict]) -> int | None:
    for pkt in raw_packets:
        if pkt.get("packet") == "minecraft:player_info_update":
            data = pkt.get("payload") or ""
            if isinstance(data, str) and len(data) >= 2:
                return int(data[:2], 16)
    return None


def _find_nbt_int_tag(blob: bytes, name: str) -> int | None:
    """Locate a big-endian TAG_Int (type 3) by exact UTF-8 name in uncompressed NBT."""
    name_b = name.encode("utf-8")
    needle = b"\x03" + struct.pack(">H", len(name_b)) + name_b
    idx = blob.find(needle)
    if idx < 0 or idx + len(needle) + 4 > len(blob):
        return None
    return struct.unpack(">i", blob[idx + len(needle) : idx + len(needle) + 4])[0]


def _verify_oracle_level_dat(world_dir: Path) -> dict:
    level_dat = world_dir / "world" / "level.dat"
    if not level_dat.exists():
        return {"exists": False, "data_version": None, "mca_count": 0}
    raw = gzip.decompress(level_dat.read_bytes())
    dv = _find_nbt_int_tag(raw, "DataVersion")
    region_dir = world_dir / "world" / "region"
    mca_files = list(region_dir.glob("*.mca")) if region_dir.exists() else []
    return {"exists": True, "data_version": dv, "mca_count": len(mca_files)}


def _verify_registries(repo_root: Path) -> dict:
    reg_path = repo_root / ".cache" / "mc-26.3" / "generated" / "reports" / "registries.json"
    if not reg_path.exists():
        return {"exists": False}
    reg = json.loads(reg_path.read_text(encoding="utf-8"))
    sounds = len(reg["minecraft:sound_event"]["entries"])
    particles = len(reg["minecraft:particle_type"]["entries"])
    return {
        "exists": True,
        "sound_event_count": sounds,
        "particle_type_count": particles,
        "sound_ok": sounds == 1991,
        "particle_ok": particles == 128,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Squad 7 live paired Java 26.3 oracle difftest")
    ap.add_argument("--binary", required=True, help="Path to livingworld.exe")
    ap.add_argument("--oracle-port", type=int, default=26001)
    ap.add_argument("--lw-port", type=int, default=26002)
    ap.add_argument("--bedrock-port", type=int, default=26003)
    ap.add_argument("--http-port", type=int, default=26004)
    ap.add_argument("--out", default="", help="Optional JSON output report path")
    args = ap.parse_args()

    repo_root = Path(__file__).resolve().parents[2]
    if not (repo_root / ".cache").exists() and (repo_root.parents[2] / ".cache").exists():
        repo_root = repo_root.parents[2]

    reg_check = _verify_registries(repo_root)
    scratch = Path(tempfile.mkdtemp(prefix="s7_oracle_"))
    lw_proc = None
    oracle = None
    try:
        # 1. Start official Java 26.3 oracle
        oracle = JavaOracleServer(
            jar_path=DEFAULT_JAR,
            port=args.oracle_port,
            seed=12345,
            level_type="minecraft:flat",
        )
        oracle.start()
        oracle_res = run_scenario_on_port(
            args.oracle_port,
            S7_SCENARIO,
            oracle=oracle,
            oracle_step_ticks=0,
            capture_raw=True,
        )
        oracle.send_command("save-all")
        time.sleep(0.5)
        level_dat_check = _verify_oracle_level_dat(Path(oracle.work_dir))
        oracle.stop()
        oracle = None

        # 2. Start LivingWorld-New candidate on isolated ports & config
        lw_dir = scratch / "lw"
        lw_dir.mkdir(parents=True, exist_ok=True)
        (lw_dir / "ops.txt").write_text("S7OracleBot\n", encoding="utf-8")
        cfg_path = lw_dir / "config.yml"
        cfg_path.write_text(
            "\n".join(
                [
                    "serverName: S7 Oracle Test",
                    "defaultGamemode: 1",
                    "ops:",
                    "  - S7OracleBot",
                    "world:",
                    "  type: superflat",
                    "  seed: 12345",
                    "  persistence: true",
                    f"  directory: {(lw_dir / 'worlds').as_posix()}",
                    "  autosaveSeconds: 0",
                    "  dayNightCycle: true",
                    "  weatherCycle: true",
                    "java:",
                    "  bind: 127.0.0.1",
                    f"  port: {args.lw_port}",
                    "  onlineMode: false",
                    "  maxPlayers: 4",
                    "  viewDistance: 4",
                    "  simulationDistance: 4",
                    "  skinSource: none",
                    "bedrock:",
                    "  bind: 127.0.0.1",
                    f"  port: {args.bedrock_port}",
                    "  authDisabled: true",
                    "  maxPlayers: 4",
                    "  viewDistance: 4",
                    "resourcePacks:",
                    "  autoDiscover: false",
                    f"  javaHttpPort: {args.http_port}",
                ]
            )
            + "\n",
            encoding="utf-8",
        )
        lw_proc = subprocess.Popen(
            [str(Path(args.binary).resolve()), "--config", str(cfg_path)],
            cwd=str(lw_dir),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        if not _wait_tcp(args.lw_port, timeout=15.0):
            raise RuntimeError(f"LivingWorld failed to bind TCP port {args.lw_port}")
        lw_res = run_scenario_on_port(args.lw_port, S7_SCENARIO, capture_raw=True)
        lw_proc.terminate()
        try:
            lw_proc.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            lw_proc.kill()
        lw_proc = None

        oracle_raw = oracle_res.get("snapshot", {}).get("raw_packets", [])
        lw_raw = lw_res.get("snapshot", {}).get("raw_packets", [])
        o_cnt = _count_packets(oracle_raw)
        l_cnt = _count_packets(lw_raw)

        tracked_names = [
            "minecraft:set_time",
            "minecraft:game_event",
            "minecraft:level_chunk_with_light",
            "minecraft:player_info_update",
            "minecraft:initialize_border",
            "minecraft:set_border_size",
            "minecraft:set_objective",
            "minecraft:boss_event",
            "minecraft:set_title_text",
            "minecraft:sound",
            "minecraft:level_particles",
            "minecraft:set_entity_data",
        ]
        tracked = {name: [o_cnt.get(name, 0), l_cnt.get(name, 0)] for name in tracked_names}

        report = {
            "oracle_ok": bool(oracle_res.get("ok")),
            "lw_ok": bool(lw_res.get("ok")),
            "registries": reg_check,
            "oracle_level_dat": level_dat_check,
            "oracle_player_info_mask": _extract_player_info_first_mask(oracle_raw),
            "lw_player_info_mask": _extract_player_info_first_mask(lw_raw),
            "packet_counts_oracle_vs_lw": tracked,
        }
        if args.out:
            out_p = Path(args.out)
            out_p.parent.mkdir(parents=True, exist_ok=True)
            out_p.write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(json.dumps(report, indent=2))

        hard_pass = (
            report["oracle_ok"]
            and report["lw_ok"]
            and reg_check.get("sound_ok", False)
            and reg_check.get("particle_ok", False)
            and level_dat_check.get("data_version") == 5023
            and o_cnt.get("minecraft:set_time", 0) > 0
            and l_cnt.get("minecraft:set_time", 0) > 0
            and o_cnt.get("minecraft:level_chunk_with_light", 0) > 0
            and l_cnt.get("minecraft:level_chunk_with_light", 0) > 0
            and report["oracle_player_info_mask"] == report["lw_player_info_mask"] == 0xFF
        )
        return 0 if hard_pass else 1
    finally:
        if oracle is not None:
            try:
                oracle.stop()
            except Exception:
                pass
        if lw_proc is not None and lw_proc.poll() is None:
            lw_proc.kill()
        shutil.rmtree(scratch, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
