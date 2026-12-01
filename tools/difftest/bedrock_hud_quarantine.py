"""Exercise the *real* pack quarantine and normal chat around attack input.

The input archive is copied only into a temporary isolated server. Never
install it in the repository or in a retail client.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time

from bedrock_cooldown_fixture import (
    CaptureBot, JavaCapture, offer, spawn, respond, absent, await_packet,
    PACK_NAME, PACK_UUID, PACK_DATA, PACK_CHUNK, PACK_CHUNK_REQ, PK_TEXT,
    SET_TITLE, PK_START_GAME,
)
from bedrock_bot import PK_DISCONNECT, encode_string, decode_string
import struct


def probe(binary, archive, out, port, explicit):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out, prefix="server-") as tmp:
        work = Path(tmp)
        (work / "config").mkdir()
        (work / "packs").mkdir()
        name = "renamed.mcpack" if explicit else PACK_NAME
        (work / "packs" / name).write_bytes(archive.read_bytes())
        (work / "config/config.yml").write_text(
            "world:\n  type: superflat\n  seed: 12345\n  persistence: false\n"
            f"java:\n  bind: 127.0.0.1\n  port: {port+1}\n  skinSource: none\n  onlineMode: false\n"
            f"bedrock:\n  bind: 127.0.0.1\n  port: {port}\n  authDisabled: true\n"
            + (f"  resourcePackPath: packs/{name}\n" if explicit else ""),
            encoding="utf-8",
        )
        with (out / "server.log").open("wb") as log:
            server = subprocess.Popen([str(binary.resolve()), "--no-tui", "--ticks", "500"],
                                      cwd=work, stdout=log, stderr=subprocess.STDOUT)
            probe_bot = CaptureBot(port, "HUDProbe")
            bot = CaptureBot(port, "HUDProbe")
            try:
                time.sleep(0.6)
                java = JavaCapture(port+1)
                try:
                    assert java.login(), java.disconnected_reason
                    assert not java.offers, "reserved pack leaked to Java"
                finally:
                    java.close()
                offer(probe_bot, b"")  # must advertise zero packs, even with archive present
                stale = PACK_UUID + "_1.0.5"
                respond(probe_bot, 1, "downloading", b"\x01" + encode_string(stale))
                disc = await_packet(probe_bot, PK_DISCONNECT)
                assert b"Unknown resource pack requested" in disc, disc
                absent(probe_bot, PACK_DATA)
                probe_bot.close()

                # Fresh Bedrock connection completes normal spawn and chat/attack isolation checks.
                time.sleep(0.25)
                offer(bot, b"")
                spawn(bot, False)
                bot.pump(0.3)
                bot.capture.clear()
                # A normal player message on either side of the attack; the
                # server must not replace it with a synthetic HUD message.
                for msg in ("before attack", "after attack"):
                    bot.send_game_packet(PK_TEXT, b"\x00\x01\x01" + encode_string(bot.username)
                                         + encode_string(msg) + b"\x00\x00\x00")
                    bot.pump(0.15)
                    if msg == "before attack":
                        bot.attack_entity(100000)
                        bot.pump(0.4)
                bot.pump(0.5)
                assert not bot.capture.get(SET_TITLE), "attack emitted SetTitle"
                messages = []
                for body in bot.capture.get(PK_TEXT, []):
                    assert len(body) >= 3 and body[2] != 5, "attack emitted Text tip"
                    pos = 3
                    if body[1] == 1:
                        _, pos = decode_string(body, pos)
                    message, _ = decode_string(body, pos)
                    assert "LWCD:" not in message
                    assert not any(0xE000 <= ord(c) <= 0xF8FF for c in message)
                    messages.append(message)
                assert "<HUDProbe> before attack" in messages, messages
                assert "<HUDProbe> after attack" in messages, messages
                return {"pack_offers": 0, "java_pack_offers": 0, "attack_hud_packets": 0,
                        "chat": messages, "stale_request_rejected": True, "explicit": explicit}
            finally:
                probe_bot.close()
                bot.close()
                if server.poll() is None:
                    server.terminate()
                server.wait(timeout=10)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary", type=Path, default=Path("livingworld.exe"))
    p.add_argument("--archive", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--port", type=int, default=39740)
    p.add_argument("--explicit", action="store_true")
    a = p.parse_args()
    result = probe(a.binary, a.archive, a.out, a.port, a.explicit)
    (a.out / "summary.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
