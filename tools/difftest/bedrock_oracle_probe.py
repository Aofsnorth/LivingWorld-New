#!/usr/bin/env python3
"""Boot an official BDS distribution in an isolated temporary copy; require actual spawn."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from bedrock_bot import BEDROCK_PROTOCOL, Bedrock2666Bot, PK_START_GAME


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--distribution", default=".cache/bds-1.26.66.1")
    parser.add_argument("--port", type=int, default=39687)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    distribution = Path(args.distribution).resolve(strict=True)
    result = {"attempts": []}
    with tempfile.TemporaryDirectory(prefix="lw-bds-oracle-") as tmp:
        root = Path(tmp) / "server"
        shutil.copytree(distribution, root)
        properties = root / "server.properties"
        overrides = {
            "server-port": str(args.port), "server-portv6": str(args.port + 1),
            "online-mode": "false", "allow-list": "false", "allow-cheats": "true",
            "gamemode": "creative", "level-name": "oracle_damage", "level-seed": "12345",
            "level-type": "FLAT", "enable-lan-visibility": "false", "transport": "raknet",
        }
        lines = [line for line in properties.read_text(encoding="utf-8-sig").splitlines()
                 if line.partition("=")[0] not in overrides]
        lines.extend(f"{key}={value}" for key, value in overrides.items())
        properties.write_text("\n".join(lines) + "\n", encoding="utf-8")
        exe = root / ("bedrock_server.exe" if (root / "bedrock_server.exe").exists() else "bedrock_server")
        log_path = Path(tmp) / "server.log"
        with log_path.open("wb") as log:
            proc = subprocess.Popen([str(exe)], cwd=root, stdin=subprocess.PIPE,
                                    stdout=log, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 60
                while time.monotonic() < deadline and proc.poll() is None:
                    if "Server started" in log_path.read_text(encoding="utf-8", errors="replace"):
                        break
                    time.sleep(0.25)
                for attempt in range(1, 4):
                    bot = Bedrock2666Bot(port=args.port, username=f"OracleBot{attempt}", timeout=2)
                    bot.strict_transport = True
                    try:
                        motd = bot.ping()
                        bot.login()
                        bot.pump(1)
                        entry = {"attempt": attempt, "motd": motd, "snapshot": bot.snapshot(),
                                 "packets": bot.packet_counts, "transport_connected": bot.connected}
                        entry["ok"] = (motd.get("protocol") == BEDROCK_PROTOCOL and bot.spawned
                                       and str(PK_START_GAME) in bot.packet_counts
                                       and bot.chunks_received > 0 and not bot.disconnected_reason)
                    except Exception as exc:
                        entry = {"attempt": attempt, "ok": False, "error": repr(exc),
                                 "snapshot": bot.snapshot(), "packets": bot.packet_counts}
                    finally:
                        bot.close()
                    result["attempts"].append(entry)
                    print(json.dumps(entry), flush=True)
                    if entry["ok"]:
                        break
            finally:
                if proc.poll() is None:
                    proc.stdin.write(b"stop\n")
                    proc.stdin.flush()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
        result["server_log"] = log_path.read_text(encoding="utf-8", errors="replace")
        result["ok"] = any(a["ok"] for a in result["attempts"])
    Path(args.out).write_text(json.dumps(result, indent=2), encoding="utf-8")
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
