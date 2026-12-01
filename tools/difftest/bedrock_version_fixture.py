"""Protocol-2225 connection admission: reject mismatched Login even after
valid RequestNetworkSettings, malformed settings, and duplicate Login."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import time

from bedrock_bot import (
    BEDROCK_PROTOCOL, PK_DISCONNECT, PK_LOGIN, PK_NETWORK_SETTINGS,
    PK_REQUEST_NETWORK_SETTINGS, PK_RESOURCE_PACKS_INFO, PK_START_GAME,
    build_offline_login_payload,
)
from bedrock_cooldown_fixture import CaptureBot, await_packet, spawn


def run(binary, out, port):
    out.mkdir(parents=True, exist_ok=True)
    results = {}
    with tempfile.TemporaryDirectory(dir=out, prefix="server-") as tmp:
        work = Path(tmp)
        (work / "config").mkdir()
        (work / "config/config.yml").write_text(
            "world:\n  type: superflat\n  seed: 12345\n  persistence: false\n"
            f"java:\n  bind: 127.0.0.1\n  port: {port+1}\n  onlineMode: false\n  skinSource: none\n"
            f"bedrock:\n  bind: 127.0.0.1\n  port: {port}\n  authDisabled: true\n", encoding="utf-8")
        with (out / "server.log").open("wb") as log:
            proc = subprocess.Popen([str(binary.resolve()), "--no-tui", "--ticks", "500"],
                                    cwd=work, stdout=log, stderr=subprocess.STDOUT)
            try:
                time.sleep(.6)
                for name, settings, login_version in (
                    ("newerLogin", struct.pack(">i", BEDROCK_PROTOCOL), BEDROCK_PROTOCOL + 1),
                    ("olderLogin", struct.pack(">i", BEDROCK_PROTOCOL), BEDROCK_PROTOCOL - 1),
                    ("shortSettings", b"\x00\x00\x08", None),
                    ("longSettings", struct.pack(">i", BEDROCK_PROTOCOL)+b"\x00", None),
                    ("validLogin", struct.pack(">i", BEDROCK_PROTOCOL), BEDROCK_PROTOCOL),
                ):
                    bot = CaptureBot(port, name)
                    try:
                        assert bot.raknet_connect()
                        bot.send_game_packet(PK_REQUEST_NETWORK_SETTINGS, settings)
                        if login_version is not None:
                            await_packet(bot, PK_NETWORK_SETTINGS)
                            payload = build_offline_login_payload(bot.username, login_version)
                            bot.send_game_packet(PK_LOGIN, payload)
                        bot.pump(.6)
                        row = {"settings": len(bot.capture.get(PK_NETWORK_SETTINGS, [])),
                               "offers": len(bot.capture.get(PK_RESOURCE_PACKS_INFO, [])),
                               "disconnect": len(bot.capture.get(PK_DISCONNECT, []))}
                        if name == "validLogin" and row["offers"] == 1:
                            bot.send_game_packet(PK_LOGIN, payload)
                            bot.pump(.3)
                            row["offers_after_duplicate"] = len(bot.capture.get(PK_RESOURCE_PACKS_INFO, []))
                            spawn(bot, False)
                            row["spawned"] = bot.spawned
                        row["ok"] = ((row["settings"] == 1 and row["offers"] == 0 and row["disconnect"] == 1)
                                     if name.endswith("erLogin") else
                                     (row["settings"] == 0 and row["offers"] == 0 and row["disconnect"] == 1)
                                     if name.endswith("Settings") else
                                     row.get("spawned", False) and row.get("offers_after_duplicate") == 1)
                        results[name] = row
                    finally:
                        bot.close()
            finally:
                proc.terminate()
                proc.wait(timeout=10)
    result = {"ok": all(v["ok"] for v in results.values()), "cases": results}
    (out / "summary.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary", type=Path, default=Path("livingworld.exe"))
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--port", type=int, default=39750)
    a = p.parse_args()
    raise SystemExit(run(a.binary, a.out, a.port))
