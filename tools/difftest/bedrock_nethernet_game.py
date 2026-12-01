"""Protocol 2225 game login over already opened NetherNet data channels."""
import asyncio
import base64
import json
import struct
import time
import uuid
import zlib

from bedrock_bot import (BEDROCK_PROTOCOL, BEDROCK_VERSION, PK_LOGIN, PK_PLAY_STATUS,
                         PK_DISCONNECT, PK_RESOURCE_PACKS_INFO, PK_RESOURCE_PACK_STACK,
                         PK_RESOURCE_PACK_CLIENT_RESP, PK_START_GAME, PK_LEVEL_CHUNK,
                         PK_REQUEST_CHUNK_RADIUS, PK_SET_LOCAL_PLAYER_INIT, PK_NETWORK_SETTINGS,
                         PK_REQUEST_NETWORK_SETTINGS, encode_varuint32, decode_varuint32,
                         encode_varuint64, decode_varuint64, encode_zigzag32, decode_zigzag32)

PK_SERVER_HANDSHAKE = 3
PK_CLIENT_HANDSHAKE = 4
PK_CLIENT_CACHE_STATUS = 129
PK_VIOLATION = 156
PLAY_LOGIN_SUCCESS = 0
PLAY_PLAYER_SPAWN = 3
PACKS_DOWNLOADED = 3
PACK_STACK_FINISHED = 4


def login_payload(username, port, identity, cpk, key, token, jws):
    # Offline OIDC uses the self-signed multiplayer token and a legacy
    # certificate placeholder, as the modern offline client serializer does.
    envelope = json.dumps({"AuthenticationType": 2, "Token": token,
                           "Certificate": json.dumps({"chain": [""]}, separators=(",", ":"))},
                          separators=(",", ":")).encode()
    skin = {
        "AnimatedImageData": [], "ArmSize": "wide", "CapeData": "", "CapeId": "",
        "CapeImageHeight": 0, "CapeImageWidth": 0, "CapeOnClassicSkin": False,
        "ClientRandomId": int(time.time() * 1000), "CurrentInputMode": 1, "DefaultInputMode": 1,
        "DeviceId": str(uuid.uuid4()), "DeviceModel": "LivingWorldOracle", "DeviceOS": 7,
        "FilterProfanity": False, "GameVersion": BEDROCK_VERSION, "GuiScale": -1,
        "LanguageCode": "en_US", "GraphicsMode": 1, "PlatformOfflineId": "", "PlatformOnlineId": "",
        "PlayFabId": uuid.uuid4().hex[:16], "SelfSignedId": identity,
        "ServerAddress": f"127.0.0.1:{port}", "ThirdPartyName": username, "UIProfile": 0,
        "IsEditorMode": False, "ClientIsEditorCapable": False, "ClientEditorConnectionIntent": 0,
        "TrustedSkin": False, "OverrideSkin": False, "CompatibleWithClientSideChunkGen": False,
        "MaxViewDistance": 6, "MemoryTier": 0, "PlatformType": 0,
        "PersonaSkin": False, "PremiumSkin": False, "PersonaPieces": [], "PieceTintColors": [],
        "SkinAnimationData": "", "SkinColor": "#b37b62", "SkinId": "OracleSkin",
        "SkinData": base64.b64encode(bytes([179, 123, 98, 255]) * 4096).decode(),
        "SkinImageWidth": 64, "SkinImageHeight": 64, "SkinGeometryData": "",
        "SkinGeometryDataEngineVersion": "", "SkinResourcePatch": base64.b64encode(
            b'{"geometry":{"default":"geometry.humanoid.custom"}}').decode(),
    }
    skin_jwt = jws(key, skin, {"alg": "ES384", "x5u": cpk}).encode()
    connection = (struct.pack("<I", len(envelope)) + envelope
                  + struct.pack("<I", len(skin_jwt)) + skin_jwt)
    return struct.pack(">i", BEDROCK_PROTOCOL) + encode_varuint32(len(connection)) + connection


async def gameplay(reliable, unreliable, report, login):
    queue = asyncio.Queue()
    fragments = {"reliable": bytearray(), "unreliable": bytearray()}
    countdown = {"reliable": None, "unreliable": None}
    trace = []
    report["packets"] = trace
    report["play_status"] = []
    report["chunks"] = 0
    report["start_game"] = False
    report["spawned"] = False
    threshold = None
    compression = None
    runtime_id = None
    initialized = False

    def receive(channel, data):
        try:
            if not isinstance(data, bytes) or not data:
                raise ValueError("Empty or nonbinary NetherNet message")
            remaining = data[0]
            if channel == "unreliable" and remaining:
                raise ValueError("Fragmented unreliable message")
            expected = countdown[channel]
            if expected is not None and remaining != expected:
                raise ValueError("Unexpected fragment countdown")
            fragments[channel].extend(data[1:])
            countdown[channel] = remaining - 1 if remaining else None
            if not remaining:
                queue.put_nowait(bytes(fragments[channel]))
                fragments[channel].clear()
        except ValueError as exc:
            queue.put_nowait(exc)

    reliable.on("message", lambda data: receive("reliable", data))
    unreliable.on("message", lambda data: receive("unreliable", data))

    def send(pid, body=b""):
        packet = encode_varuint32(pid) + body
        batch = encode_varuint32(len(packet)) + packet
        if threshold is not None:
            if compression == 0 and len(batch) >= threshold > 0:
                compressor = zlib.compressobj(wbits=-15)
                batch = b"\x00" + compressor.compress(batch) + compressor.flush()
            else:
                batch = b"\xff" + batch
        # No RakNet 0xfe wrapper over NetherNet. Prefix is fragment countdown.
        reliable.send(b"\x00" + batch)
        trace.append({"direction": "send", "id": pid, "size": len(body)})

    def unpack(batch):
        if threshold is not None:
            algorithm, batch = batch[0], batch[1:]
            if algorithm == 0:
                batch = zlib.decompress(batch, wbits=-15)
            elif algorithm != 255:
                raise ValueError(f"Unsupported compression {algorithm}")
        pos = 0
        while pos < len(batch):
            size, pos = decode_varuint32(batch, pos)
            if size <= 0 or pos + size > len(batch):
                raise ValueError("Invalid packet batch length")
            packet = batch[pos:pos + size]
            pos += size
            header, offset = decode_varuint32(packet)
            yield header & 0x3ff, packet[offset:]

    send(PK_REQUEST_NETWORK_SETTINGS, struct.pack(">i", BEDROCK_PROTOCOL))
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        try:
            batch = await asyncio.wait_for(queue.get(), min(1, deadline - time.monotonic()))
        except asyncio.TimeoutError:
            if reliable.readyState != "open":
                raise RuntimeError("Reliable data channel closed before spawn")
            continue
        if isinstance(batch, Exception):
            raise batch
        for pid, body in unpack(batch):
            event = {"direction": "receive", "id": pid, "size": len(body)}
            trace.append(event)
            if pid == PK_NETWORK_SETTINGS:
                threshold, compression = struct.unpack_from("<HH", body)
                report["compression"] = {"threshold": threshold, "algorithm": compression}
                if compression not in (0, 65535):
                    raise RuntimeError(f"Unsupported compression {compression}")
                send(PK_LOGIN, login)
            elif pid == PK_SERVER_HANDSHAKE:
                # DTLS already protects NetherNet; BDS still requires the acknowledgement.
                send(PK_CLIENT_HANDSHAKE)
            elif pid == PK_PLAY_STATUS:
                status = struct.unpack_from(">i", body)[0]
                report["play_status"].append(status)
                if status == PLAY_PLAYER_SPAWN:
                    report["spawned"] = True
                elif status != PLAY_LOGIN_SUCCESS:
                    raise RuntimeError(f"PlayStatus failure {status}")
            elif pid == PK_RESOURCE_PACKS_INFO:
                send(PK_RESOURCE_PACK_CLIENT_RESP, bytes([PACKS_DOWNLOADED]))
                send(PK_CLIENT_CACHE_STATUS, b"\x00")
            elif pid == PK_RESOURCE_PACK_STACK:
                send(PK_RESOURCE_PACK_CLIENT_RESP, bytes([PACK_STACK_FINISHED]))
            elif pid == PK_START_GAME:
                _, offset = decode_varuint64(body)
                runtime_id, offset = decode_varuint64(body, offset)
                _, offset = decode_zigzag32(body, offset)
                report["position"] = struct.unpack_from("<fff", body, offset)
                report["runtime_id"] = runtime_id
                report["start_game"] = True
                send(PK_REQUEST_CHUNK_RADIUS, encode_zigzag32(6) + b"\x06")
            elif pid == PK_LEVEL_CHUNK:
                report["chunks"] += 1
            elif pid in (PK_DISCONNECT, PK_VIOLATION):
                event["body_hex"] = body.hex()
                event["body_text"] = body.decode("utf-8", "replace")
                raise RuntimeError(f"BDS rejected game packet: {event}")
            if report["spawned"] and runtime_id is not None and not initialized:
                send(PK_SET_LOCAL_PLAYER_INIT, encode_varuint64(runtime_id))
                initialized = True
            if initialized and report["chunks"] > 0:
                report["ok"] = True
                return
    raise TimeoutError("Missing StartGame, LevelChunk or PlayerSpawn status")
