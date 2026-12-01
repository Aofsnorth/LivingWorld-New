#!/usr/bin/env python3
"""
Squad 5 Live Paired Java 26.3 Oracle Difftest (MB1-MB13: Mobs, AI, Villagers, Bosses, Loot & Vehicles).

Runs:
  1. Official Java 26.3 server-26.3.jar data parity audit (entity_type registry,
     piglin_bartering 19 entries / weight 469 incl. dried_ghast, 109 entity loot tables,
     68 villager trade sets, 15 Hero of the Village gift tables).
  2. Live paired Java 26.3 oracle (port 24001) vs LivingWorld-New (Java 24002,
     Bedrock 24003, HTTP 24004) executing tools/difftest/scenarios/s5_mobs_ai_vehicles.json
     across all MB1-MB13 mob, boss, villager, spawner, loot, and vehicle subsystems.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

_THIS_DIR = Path(__file__).resolve().parent
_ORACLE_DIR = _THIS_DIR.parent / "oracle"
for _p in (str(_THIS_DIR), str(_ORACLE_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import difftest as _difftest  # noqa: E402
from difftest import run_scenario_on_port  # noqa: E402
from run_java_oracle import DEFAULT_JAR, JavaOracleServer  # noqa: E402


def _wait_tcp(port: int, timeout: float = 15.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.1)
    return False


def _load_play_cb_id_to_name(repo_root: Path) -> dict[str, str]:
    pkt_path = repo_root / ".cache" / "mc-26.3" / "generated" / "reports" / "packets.json"
    if not pkt_path.exists():
        return {}
    data = json.loads(pkt_path.read_text(encoding="utf-8"))
    cb = data.get("play", {}).get("clientbound", {})
    return {str(info["protocol_id"]): name for name, info in cb.items() if "protocol_id" in info}


def _count_packets(raw_packets: list[dict]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for pkt in raw_packets:
        name = str(pkt.get("packet", ""))
        counts[name] = counts.get(name, 0) + 1
    return counts


def _verify_jar_data(repo_root: Path) -> dict:
    jar_path = repo_root / ".cache" / "mc-26.3" / "server.jar"
    reg_path = repo_root / ".cache" / "mc-26.3" / "generated" / "reports" / "registries.json"
    if not jar_path.exists() or not reg_path.exists():
        return {"exists": False}

    reg = json.loads(reg_path.read_text(encoding="utf-8"))
    entity_type_count = len(reg["minecraft:entity_type"]["entries"])

    with zipfile.ZipFile(jar_path) as outer:
        inner_bytes = outer.read("META-INF/versions/26.3/server-26.3.jar")
    with zipfile.ZipFile(io.BytesIO(inner_bytes)) as inner:
        names = inner.namelist()
        pb = json.loads(inner.read("data/minecraft/loot_table/gameplay/piglin_bartering.json"))
        pb_entries = pb["pools"][0]["entries"]
        pb_weight = sum(int(e.get("weight", 1)) for e in pb_entries)
        pb_has_dried_ghast = any(
            e.get("name") == "minecraft:dried_ghast" and int(e.get("weight", 1)) == 10
            for e in pb_entries
        )
        entity_loots = [
            n for n in names
            if n.startswith("data/minecraft/loot_table/entities/") and n.endswith(".json")
        ]
        trade_sets = [
            n for n in names
            if n.startswith("data/minecraft/trade_set/") and n.endswith(".json")
        ]
        hero_gifts = [
            n for n in names
            if n.startswith("data/minecraft/loot_table/gameplay/hero_of_the_village/")
            and n.endswith(".json")
        ]

    return {
        "exists": True,
        "entity_type_count": entity_type_count,
        "piglin_barter_entries": len(pb_entries),
        "piglin_barter_total_weight": pb_weight,
        "piglin_barter_has_dried_ghast": pb_has_dried_ghast,
        "entity_loot_table_count": len(entity_loots),
        "trade_set_count": len(trade_sets),
        "hero_gift_table_count": len(hero_gifts),
        "data_ok": (
            entity_type_count == 161
            and len(pb_entries) == 19
            and pb_weight == 469
            and pb_has_dried_ghast
            and len(entity_loots) == 109
            and len(trade_sets) == 68
            and len(hero_gifts) == 15
        ),
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Squad 5 live paired Java 26.3 oracle difftest")
    ap.add_argument("--binary", required=True, help="Path to livingworld.exe")
    ap.add_argument("--oracle-port", type=int, default=int(os.environ.get("LW_ORACLE_PORT", "24001")))
    ap.add_argument("--lw-port", type=int, default=int(os.environ.get("LW_JAVA_PORT", "24002")))
    ap.add_argument("--bedrock-port", type=int, default=int(os.environ.get("LW_BEDROCK_PORT", "24003")))
    ap.add_argument("--http-port", type=int, default=int(os.environ.get("LW_HTTP_PORT", "24004")))
    ap.add_argument("--out", default="", help="Optional JSON output report path")
    args = ap.parse_args()

    repo_root = Path(__file__).resolve().parents[2]
    if not (repo_root / ".cache").exists() and (repo_root.parents[2] / ".cache").exists():
        repo_root = repo_root.parents[2]

    jar_check = _verify_jar_data(repo_root)
    id_to_name = _load_play_cb_id_to_name(repo_root)
    if id_to_name:
        _difftest._PLAY_CB_PACKET_NAMES_CACHE = {int(k): v for k, v in id_to_name.items()}
    scenario_path = _THIS_DIR / "scenarios" / "s5_mobs_ai_vehicles.json"
    scenario = json.loads(scenario_path.read_text(encoding="utf-8"))[0]

    scratch = Path(tempfile.mkdtemp(prefix="s5_oracle_"))
    lw_proc = None
    oracle = None
    try:
        # 1. Run against official Java 26.3 oracle
        oracle = JavaOracleServer(
            jar_path=DEFAULT_JAR,
            port=args.oracle_port,
            seed=12345,
            level_type="minecraft:flat",
        )
        oracle.start()
        oracle_res = run_scenario_on_port(
            args.oracle_port,
            scenario,
            oracle=oracle,
            oracle_step_ticks=0,
            capture_raw=True,
        )
        oracle.stop()
        oracle = None

        # 2. Run against LivingWorld-New candidate on isolated ports & config
        lw_dir = scratch / "lw"
        lw_dir.mkdir(parents=True, exist_ok=True)
        (lw_dir / "ops.txt").write_text("S5OracleBot\n", encoding="utf-8")
        cfg_path = lw_dir / "config.yml"
        cfg_path.write_text(
            "\n".join(
                [
                    "serverName: S5 Mobs Oracle Test",
                    "defaultGamemode: 1",
                    "ops:",
                    "  - S5OracleBot",
                    "world:",
                    "  type: superflat",
                    "  seed: 12345",
                    "  persistence: false",
                    f"  directory: {(lw_dir / 'worlds').as_posix()}",
                    "  autosaveSeconds: 0",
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
        lw_res = run_scenario_on_port(args.lw_port, scenario, capture_raw=True)
        lw_proc.terminate()
        try:
            lw_proc.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            lw_proc.kill()
        lw_proc = None

        o_raw = oracle_res.get("snapshot", {}).get("raw_packets", [])
        l_raw = lw_res.get("snapshot", {}).get("raw_packets", [])
        o_cnt = _count_packets(o_raw)
        l_cnt = _count_packets(l_raw)

        tracked_names = [
            "minecraft:add_entity",
            "minecraft:set_entity_data",
            "minecraft:update_attributes",
            "minecraft:move_entity_pos",
            "minecraft:move_entity_pos_rot",
            "minecraft:rotate_head",
            "minecraft:boss_event",
            "minecraft:remove_entities",
            "minecraft:block_update",
            "minecraft:entity_event",
            "minecraft:system_chat",
        ]
        tracked = {name: [o_cnt.get(name, 0), l_cnt.get(name, 0)] for name in tracked_names}

        report = {
            "oracle_ok": bool(oracle_res.get("ok")),
            "lw_ok": bool(lw_res.get("ok")),
            "jar_data_audit": jar_check,
            "packet_counts_oracle_vs_lw": tracked,
            "oracle_total_packets": sum(o_cnt.values()),
            "lw_total_packets": sum(l_cnt.values()),
        }
        if args.out:
            out_p = Path(args.out)
            out_p.parent.mkdir(parents=True, exist_ok=True)
            out_p.write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(json.dumps(report, indent=2))

        hard_pass = (
            report["oracle_ok"]
            and report["lw_ok"]
            and jar_check.get("data_ok", False)
            and o_cnt.get("minecraft:add_entity", 0) >= 20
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
