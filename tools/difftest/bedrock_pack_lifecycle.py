"""Live protocol-2225 external pack test with synthetic assets only."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import time
from zipfile import ZIP_STORED, ZipFile

from bedrock_bot import (
    BEDROCK_PROTOCOL, PK_DISCONNECT, PK_LOGIN, PK_NETWORK_SETTINGS,
    PK_REQUEST_NETWORK_SETTINGS, PK_RESOURCE_PACKS_INFO,
    PK_RESOURCE_PACK_STACK, PK_START_GAME, PK_REQUEST_CHUNK_RADIUS,
    build_offline_login_payload, decode_string, decode_varuint32,
    encode_string, encode_zigzag32,
)
from bedrock_cooldown_fixture import CaptureBot, absent, await_packet, respond, PACK_DATA, PACK_CHUNK, PACK_CHUNK_REQ

UUID = "01234567-89ab-4cde-8f01-23456789abcd"
PACK_ID = UUID + "_1.0.0"


def make_archive():
    manifest = {"format_version": 2,
                "header": {"name": "Lifecycle probe", "description": "Synthetic test only",
                           "uuid": UUID, "version": [1, 0, 0], "min_engine_version": [1, 26, 60]},
                "modules": [{"type": "resources", "uuid": "abcdef01-2345-4abc-8def-0123456789ab",
                             "version": [1, 0, 0]}]}
    out = io.BytesIO()
    with ZipFile(out, "w", ZIP_STORED) as z:
        z.writestr("manifest.json", json.dumps(manifest))
        z.writestr("synthetic-padding.bin", bytes(180_000))
    return out.getvalue()


def login(bot):
    assert bot.raknet_connect()
    bot.send_game_packet(PK_REQUEST_NETWORK_SETTINGS, struct.pack(">i", BEDROCK_PROTOCOL))
    await_packet(bot, PK_NETWORK_SETTINGS)
    bot.send_game_packet(PK_LOGIN, build_offline_login_payload(bot.username))
    info = await_packet(bot, PK_RESOURCE_PACKS_INFO)
    _, pos = decode_string(info, 20)
    count, _ = decode_varuint32(info, pos)
    assert count == 1, count


def request_pack(bot, archive):
    respond(bot, 1, "downloading", b"\x01" + encode_string(PACK_ID))
    body = await_packet(bot, PACK_DATA)
    ident, pos = decode_string(body, 0)
    chunk_size, count, total = struct.unpack_from("<IIQ", body, pos)
    digest_len, pos = decode_varuint32(body, pos + 16)
    assert ident == PACK_ID and count == 2 and total == len(archive)
    assert body[pos:pos+digest_len] == hashlib.sha256(archive).digest()
    return chunk_size


def request_chunk(bot, index, archive, size, receive_number):
    bot.send_game_packet(PACK_CHUNK_REQ, encode_string(PACK_ID) + struct.pack("<I", index))
    chunk = await_packet(bot, PACK_CHUNK, receive_number)
    ident, pos = decode_string(chunk, 0)
    got_index, offset = struct.unpack_from("<IQ", chunk, pos)
    length, pos = decode_varuint32(chunk, pos + 12)
    expected = archive[index*size:(index+1)*size]
    assert (ident, got_index, offset, length) == (PACK_ID, index, index*size, len(expected))
    assert chunk[pos:] == expected
    return expected


def run(binary, output, port):
    output.mkdir(parents=True, exist_ok=True)
    archive = make_archive()
    with tempfile.TemporaryDirectory(dir=output, prefix="server-") as tmp:
        work = Path(tmp)
        (work / "config").mkdir()
        (work / "packs").mkdir()
        (work / "packs/probe.mcpack").write_bytes(archive)
        (work / "config/config.yml").write_text(
            "world:\n  type: superflat\n  seed: 12345\n  persistence: false\n"
            f"java:\n  bind: 127.0.0.1\n  port: {port+1}\n  skinSource: none\n  onlineMode: false\n"
            f"bedrock:\n  bind: 127.0.0.1\n  port: {port}\n  authDisabled: true\n"
            "  resourcePackPath: packs/probe.mcpack\n", encoding="utf-8")
        with (output / "server.log").open("wb") as log:
            server = subprocess.Popen([str(binary.resolve()), "--no-tui", "--ticks", "600"],
                                      cwd=work, stdout=log, stderr=subprocess.STDOUT)
            first = CaptureBot(port, "PackProbe")
            second = CaptureBot(port, "PackProbe")
            third = CaptureBot(port, "PackProbe")
            fourth = CaptureBot(port, "PackProbe")
            try:
                time.sleep(0.6)
                login(first)
                size = request_pack(first, archive)
                request_chunk(first, 1, archive, size, 1)
                respond(first, 0, "cancel")
                await_packet(first, PK_DISCONNECT)
                first.close()
                # Fresh connection cannot inherit the cancelled transfer; out-of-order status=3 fails closed.
                time.sleep(0.25)
                login(second)
                second.send_game_packet(PACK_CHUNK_REQ, encode_string(PACK_ID) + struct.pack("<I", 0))
                absent(second, PACK_CHUNK)
                respond(second, 3, "resourcepackstackfinished")
                disc_ooo = await_packet(second, PK_DISCONNECT)
                assert b"Invalid resource pack state" in disc_ooo, disc_ooo
                absent(second, PK_START_GAME)
                second.close()
                # Fresh connection: duplicate chunk 1 without chunk 0 fails closed on downloadingfinished.
                time.sleep(0.25)
                login(third)
                size = request_pack(third, archive)
                request_chunk(third, 1, archive, size, 1)
                request_chunk(third, 1, archive, size, 2)
                respond(third, 2, "downloadingfinished")
                disc_inc = await_packet(third, PK_DISCONNECT)
                assert b"Resource pack download incomplete" in disc_inc, disc_inc
                absent(third, PK_RESOURCE_PACK_STACK)
                third.close()
                # Fresh connection completes full 2-chunk out-of-order + duplicate download and spawns.
                time.sleep(0.25)
                login(fourth)
                size = request_pack(fourth, archive)
                last = request_chunk(fourth, 1, archive, size, 1)
                request_chunk(fourth, 1, archive, size, 2)
                front = request_chunk(fourth, 0, archive, size, 3)
                assert front + last == archive
                respond(fourth, 2, "downloadingfinished")
                stack = await_packet(fourth, PK_RESOURCE_PACK_STACK)
                count, pos = decode_varuint32(stack, 1)
                uid, pos = decode_string(stack, pos)
                ver, _ = decode_string(stack, pos)
                assert count >= 1 and (uid, ver) == (UUID, "1.0.0")
                respond(fourth, 3, "resourcepackstackfinished")
                await_packet(fourth, PK_START_GAME)
                fourth.send_game_packet(PK_REQUEST_CHUNK_RADIUS, encode_zigzag32(2))
                end = time.monotonic() + 8
                while not fourth.spawned and time.monotonic() < end:
                    fourth.pump(0.1)
                assert fourth.spawned, fourth.packet_counts
                return {"bytes": len(archive), "sha256": hashlib.sha256(archive).hexdigest(),
                        "cancelled": True, "reconnect_isolated": True, "out_of_order": True,
                        "duplicate_did_not_finish": True, "spawned": True}
            finally:
                first.close()
                second.close()
                third.close()
                fourth.close()
                if server.poll() is None:
                    server.terminate()
                server.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=Path("livingworld.exe"))
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--port", type=int, default=39746)
    args = parser.parse_args()
    result = run(args.binary, args.out, args.port)
    (args.out / "summary.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))
