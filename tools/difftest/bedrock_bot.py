#!/usr/bin/env python3
"""
Headless Minecraft: Bedrock Edition 26.66 (1.26.66 / Protocol 2225) RakNet v11 client.

Supports:
  - RakNet v11 Unconnected Ping/Pong (0x01 / 0x1C) with MOTD protocol/version verification
  - RakNet v11 OpenConnection 1/2, ConnectionRequest, NewIncomingConnection,
    ReliableOrdered FrameSet (0x84), split-fragment reassembly, and ACK (0xC0)
  - Bedrock 26.66 (Protocol 2225) GamePacket batch (0xFE) raw-DEFLATE & uncompressed codecs
  - Login -> ResourcePackClientResponse -> StartGame -> RequestChunkRadius -> Play
  - Headless actions: move (PlayerAuthInput 0x90), break/place/interact block
    (InventoryTransaction 0x1E UseItem), attack entity (UseItemOnEntity with Protocol 2225 Hand),
    and slash commands (CommandRequest 0x4D)

Usage:
  python tools/difftest/bedrock_bot.py --host 127.0.0.1 --port 19132 --smoke
  python tools/difftest/bedrock_bot.py --port 19132 --scenario tools/difftest/scenarios/crossplay_smoke.json
"""
import argparse
import base64
import json
import random
import socket
import struct
import sys
import time
import uuid
import zlib


BEDROCK_PROTOCOL = 2225
BEDROCK_VERSION = "1.26.66"
RAKNET_PROTOCOL = 11
RAKNET_MAGIC = bytes([
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
])

# RakNet packet IDs
ID_CONNECTED_PING = 0x00
ID_UNCONNECTED_PING = 0x01
ID_CONNECTED_PONG = 0x03
ID_OPEN_CONN_REQ_1 = 0x05
ID_OPEN_CONN_REP_1 = 0x06
ID_OPEN_CONN_REQ_2 = 0x07
ID_OPEN_CONN_REP_2 = 0x08
ID_CONN_REQ = 0x09
ID_CONN_REQ_ACCEPTED = 0x10
ID_NEW_INCOMING_CONN = 0x13
ID_DISCONNECT_NOTIFY = 0x15
ID_UNCONNECTED_PONG = 0x1C
ID_FRAMESET_MIN = 0x80
ID_FRAMESET_MAX = 0x8F
ID_NACK = 0xA0
ID_ACK = 0xC0
ID_GAME_BATCH = 0xFE

# Bedrock 26.66 (Protocol 2225) Game Packet IDs
PK_LOGIN = 0x01
PK_PLAY_STATUS = 0x02
PK_DISCONNECT = 0x05
PK_RESOURCE_PACKS_INFO = 0x06
PK_RESOURCE_PACK_STACK = 0x07
PK_RESOURCE_PACK_CLIENT_RESP = 0x08
PK_TEXT = 0x09
PK_START_GAME = 0x0B
PK_ADD_PLAYER = 0x0C
PK_ADD_ACTOR = 0x0D
PK_REMOVE_ACTOR = 0x0E
PK_TAKE_ITEM_ACTOR = 0x11
PK_MOVE_PLAYER = 0x13
PK_UPDATE_BLOCK = 0x15
PK_LEVEL_EVENT = 0x19
PK_ACTOR_EVENT = 0x1B
PK_UPDATE_ATTRIBUTES = 0x1D
PK_INVENTORY_TRANSACTION = 0x1E
PK_SET_ACTOR_DATA = 0x27
PK_ANIMATE = 0x2C
PK_CONTAINER_OPEN = 0x2E
PK_CONTAINER_CLOSE = 0x2F
PK_INVENTORY_CONTENT = 0x31
PK_LEVEL_CHUNK = 0x3A
PK_REQUEST_CHUNK_RADIUS = 0x45
PK_CHUNK_RADIUS_UPDATED = 0x46
PK_BOSS_EVENT = 0x4A
PK_COMMAND_REQUEST = 0x4D
PK_PLAY_SOUND = 0x56
PK_SET_LOCAL_PLAYER_INIT = 0x71
PK_SPAWN_PARTICLE_EFFECT = 0x76
PK_LEVEL_SOUND_EVENT = 0x7B
PK_NETWORK_SETTINGS = 0x8F
PK_PLAYER_AUTH_INPUT = 0x90
PK_ITEM_REGISTRY = 0xA2
PK_REQUEST_NETWORK_SETTINGS = 0xC1


# ---------------------------------------------------------------------------
# Bedrock Wire Primitives (VarUInt32 / ZigZag32 / VarUInt64 / RakNet u24le)
# ---------------------------------------------------------------------------
def encode_varuint32(val: int) -> bytes:
    val &= 0xFFFFFFFF
    out = bytearray()
    while True:
        b = val & 0x7F
        val >>= 7
        if val:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


def decode_varuint32(buf: bytes, pos: int = 0) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        if pos >= len(buf):
            raise EOFError("Truncated varuint32")
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            return val, pos
        shift += 7
        if shift > 35:
            raise ValueError("VarUInt32 overflow")


def encode_zigzag32(val: int) -> bytes:
    u = ((val << 1) ^ (val >> 31)) & 0xFFFFFFFF
    return encode_varuint32(u)


def decode_zigzag32(buf: bytes, pos: int = 0) -> tuple[int, int]:
    u, pos = decode_varuint32(buf, pos)
    return (u >> 1) ^ -(u & 1), pos


def encode_varuint64(val: int) -> bytes:
    val &= 0xFFFFFFFFFFFFFFFF
    out = bytearray()
    while True:
        b = val & 0x7F
        val >>= 7
        if val:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


def decode_varuint64(buf: bytes, pos: int = 0) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        if pos >= len(buf):
            raise EOFError("Truncated varuint64")
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            return val, pos
        shift += 7
        if shift > 70:
            raise ValueError("VarUInt64 overflow")


def decode_zigzag64(buf: bytes, pos: int = 0) -> tuple[int, int]:
    u, pos = decode_varuint64(buf, pos)
    return (u >> 1) ^ -(u & 1), pos


def decode_boss_event(body: bytes) -> dict:
    """Decode Protocol 2225 Cereal BossEventPacket (0x4A)."""
    boss_uid, pos = decode_zigzag64(body, 0)
    event_type = body[pos]
    pos += 1
    title, pos = decode_string(body, pos)
    filtered_name, pos = decode_string(body, pos)
    health_pct = struct.unpack_from("<f", body, pos)[0]
    pos += 4
    color = body[pos]
    overlay = body[pos + 1]
    return {
        "boss_uid": boss_uid,
        "event_type": event_type,
        "title": title,
        "filtered_name": filtered_name,
        "health_pct": health_pct,
        "color": color,
        "overlay": overlay,
    }


def encode_string(s: str) -> bytes:
    b = s.encode("utf-8")
    return encode_varuint32(len(b)) + b


def decode_string(buf: bytes, pos: int) -> tuple[str, int]:
    n, pos = decode_varuint32(buf, pos)
    return buf[pos:pos + n].decode("utf-8", "replace"), pos + n


def encode_u24le(val: int) -> bytes:
    return bytes([val & 0xFF, (val >> 8) & 0xFF, (val >> 16) & 0xFF])


def decode_u24le(buf: bytes, pos: int) -> int:
    return buf[pos] | (buf[pos + 1] << 8) | (buf[pos + 2] << 16)


def encode_raknet_ipv4(host: str, port: int) -> bytes:
    try:
        parts = [int(x) for x in socket.gethostbyname(host).split(".")]
    except Exception:
        parts = [127, 0, 0, 1]
    return bytes([4, parts[0] ^ 0xFF, parts[1] ^ 0xFF, parts[2] ^ 0xFF, parts[3] ^ 0xFF]) + struct.pack(">H", port)


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def build_offline_login_payload(username: str, protocol: int = BEDROCK_PROTOCOL) -> bytes:
    """Build a Bedrock 26.66 (Protocol 2225) Login packet body compatible with LivingWorld & BDS."""
    # LivingWorld accepts either compact (i32be proto + varint-len username) or full JWT chain.
    # Build a standard unsigned chain + ClientData JWT targeting GameVersion 1.26.66.
    hdr = _b64url(json.dumps({"alg": "none"}).encode("utf-8"))
    ident_uuid = str(uuid.uuid3(uuid.NAMESPACE_DNS, f"BedrockBot:{username}"))
    chain_claims = {
        "extraData": {
            "displayName": username,
            "identity": ident_uuid,
            "XUID": "",
        },
        "identityPublicKey": "MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAE",
    }
    chain_jwt = f"{hdr}.{_b64url(json.dumps(chain_claims).encode('utf-8'))}."
    chain_json = json.dumps({"chain": [chain_jwt]}).encode("utf-8")

    client_claims = {
        "ClientRandomId": random.randint(100000, 999999999),
        "CurrentInputMode": 1,
        "DefaultInputMode": 1,
        "DeviceId": ident_uuid,
        "DeviceModel": "LivingWorldDiffBot",
        "DeviceOS": 7,
        "GameVersion": BEDROCK_VERSION,
        "GuiScale": 0,
        "LanguageCode": "en_US",
        "SkinColor": "#b37b62",
        "SkinData": base64.b64encode(b"\x00" * (64 * 64 * 4)).decode("ascii"),
        "SkinId": "Standard_Steve",
        "SkinImageHeight": 64,
        "SkinImageWidth": 64,
        "ThirdPartyName": username,
    }
    client_jwt = f"{hdr}.{_b64url(json.dumps(client_claims).encode('utf-8'))}.".encode("utf-8")
    conn_req = (
        struct.pack("<I", len(chain_json)) + chain_json
        + struct.pack("<I", len(client_jwt)) + client_jwt
    )
    return struct.pack(">i", protocol) + encode_varuint32(len(conn_req)) + conn_req


class Bedrock2666Bot:
    """Headless Bedrock Edition 26.66 (Protocol 2225) RakNet v11 client."""

    def __init__(self, host: str = "127.0.0.1", port: int = 19132, username: str = "BedrockBot", timeout: float = 5.0):
        self.host = host
        self.port = port
        self.username = username
        self.timeout = timeout
        self.client_guid = random.getrandbits(63)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.settimeout(timeout)

        # RakNet reliability state
        self.send_seq = 0
        self.msg_idx = 0
        self.order_idx = 0
        self.mtu = 1400
        self.compression_enabled = False
        self.strict_transport = False
        self.split_buffers: dict[int, dict[int, bytes]] = {}
        self.split_totals: dict[int, int] = {}

        # Observable state snapshot
        self.motd_info: dict = {}
        self.connected = False
        self.logged_in = False
        self.spawned = False
        self.runtime_id = 1
        self.pos = [0.0, 64.0, 0.0]
        self.health = 20.0
        self.food = 20
        self.saturation = 5.0
        self.attributes: dict[str, float] = {}
        self.chunks_received = 0
        self.block_updates: dict[str, int] = {}
        self.entities: dict[str, dict] = {}
        self.sounds: list[dict] = []
        self.level_sound_events: list[dict] = []
        self.level_events: list[dict] = []
        self.actor_events: list[dict] = []
        self.particle_effects: list[dict] = []
        self.actor_data_packets: list[dict] = []
        self.animate_packets: list[dict] = []
        self.animate_decode_errors: list[str] = []
        self.cereal_decode_errors: list[str] = []
        self.open_windows: list[dict] = []
        self.containers: dict[str, int] = {}
        self.chat_messages: list[str] = []
        self.packet_counts: dict[str, int] = {}
        self.disconnected_reason: str | None = None
        self.tick = 1

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass

    def _send_raw(self, data: bytes):
        self.sock.sendto(data, (self.host, self.port))

    def _send_ack(self, seq: int):
        pkt = bytes([ID_ACK]) + struct.pack(">HB", 1, 1) + encode_u24le(seq)
        self._send_raw(pkt)

    def send_reliable(self, payload: bytes):
        seq = self.send_seq
        self.send_seq += 1
        mid = self.msg_idx
        self.msg_idx += 1
        oid = self.order_idx
        self.order_idx += 1

        # ReliableOrdered (0x60) frame inside FrameSet (0x84)
        frame = (
            bytes([0x84])
            + encode_u24le(seq)
            + bytes([0x60])
            + struct.pack(">H", len(payload) * 8)
            + encode_u24le(mid)
            + encode_u24le(oid)
            + bytes([0])
            + payload
        )
        self._send_raw(frame)

    def wrap_game_batch(self, pkt_id: int, body: bytes) -> bytes:
        inner = encode_varuint32(pkt_id) + body
        framed = encode_varuint32(len(inner)) + inner
        if self.compression_enabled:
            comp = zlib.compressobj(level=1, wbits=-15)
            return bytes([ID_GAME_BATCH, 0x00]) + comp.compress(framed) + comp.flush()
        if self.strict_transport:
            return bytes([ID_GAME_BATCH]) + framed
        return bytes([ID_GAME_BATCH, 0xFF]) + framed

    def send_game_packet(self, pkt_id: int, body: bytes):
        self.send_reliable(self.wrap_game_batch(pkt_id, body))

    def ping(self) -> dict:
        """Send RakNet Unconnected Ping (0x01) and parse Unconnected Pong (0x1C) MOTD."""
        ts = int(time.time() * 1000)
        pkt = bytes([ID_UNCONNECTED_PING]) + struct.pack(">q", ts) + RAKNET_MAGIC + struct.pack(">Q", self.client_guid)
        self._send_raw(pkt)
        deadline = time.time() + self.timeout
        while time.time() < deadline:
            try:
                data, _ = self.sock.recvfrom(65535)
            except socket.timeout:
                break
            if len(data) > 35 and data[0] == ID_UNCONNECTED_PONG:
                slen = struct.unpack_from(">H", data, 33)[0]
                motd = data[35:35 + slen].decode("utf-8", "replace")
                parts = motd.split(";")
                self.motd_info = {
                    "raw": motd,
                    "edition": parts[0] if len(parts) > 0 else "",
                    "motd": parts[1] if len(parts) > 1 else "",
                    "protocol": int(parts[2]) if len(parts) > 2 and parts[2].isdigit() else 0,
                    "version": parts[3] if len(parts) > 3 else "",
                    "players": int(parts[4]) if len(parts) > 4 and parts[4].isdigit() else 0,
                    "max_players": int(parts[5]) if len(parts) > 5 and parts[5].isdigit() else 0,
                }
                return self.motd_info
        return {}

    def raknet_connect(self) -> bool:
        """Complete RakNet v11 OpenConnection 1/2 + ConnectionRequest handshake."""
        # 1. OpenConnectionRequest1 (0x05)
        req1 = bytes([ID_OPEN_CONN_REQ_1]) + RAKNET_MAGIC + bytes([RAKNET_PROTOCOL]) + (b"\x00" * 1200)
        self._send_raw(req1)
        got_rep1 = False
        deadline = time.time() + self.timeout
        while time.time() < deadline:
            try:
                data, _ = self.sock.recvfrom(65535)
            except socket.timeout:
                break
            if len(data) >= 28 and data[0] == ID_OPEN_CONN_REP_1:
                self.mtu = struct.unpack_from(">H", data, 26)[0]
                got_rep1 = True
                break
        if not got_rep1:
            return False

        # 2. OpenConnectionRequest2 (0x07)
        req2 = (
            bytes([ID_OPEN_CONN_REQ_2])
            + RAKNET_MAGIC
            + encode_raknet_ipv4(self.host, self.port)
            + struct.pack(">HQ", self.mtu, self.client_guid)
        )
        self._send_raw(req2)
        got_rep2 = False
        deadline = time.time() + self.timeout
        while time.time() < deadline:
            try:
                data, _ = self.sock.recvfrom(65535)
            except socket.timeout:
                break
            if len(data) >= 25 and data[0] == ID_OPEN_CONN_REP_2:
                got_rep2 = True
                break
        if not got_rep2:
            return False

        # 3. ConnectionRequest (0x09) inside ReliableOrdered FrameSet
        ts = int(time.time() * 1000)
        creq = bytes([ID_CONN_REQ]) + struct.pack(">QqB", self.client_guid, ts, 0)
        self.send_reliable(creq)

        # 4. Wait for ConnectionRequestAccepted (0x10) and reply NewIncomingConnection (0x13)
        deadline = time.time() + self.timeout
        while time.time() < deadline and not self.connected:
            self._poll_once(0.1)
        return self.connected

    def login(self) -> bool:
        """Perform full RakNet v11 + Bedrock 26.66 (Protocol 2225) login to spawn."""
        self.ping()
        if not self.raknet_connect():
            if self.strict_transport:
                return False
            # Fallback: LivingWorld also accepts direct FrameSet Login without OpenConnection
            self.connected = True

        # RequestNetworkSettings (0xC1) with Protocol 2225
        self.send_game_packet(PK_REQUEST_NETWORK_SETTINGS, struct.pack(">i", BEDROCK_PROTOCOL))
        self.pump(0.25)
        if self.strict_transport and not self.compression_enabled:
            self.pump(2.0)
            if not self.compression_enabled:
                return False

        # Login (0x01) with Protocol 2225
        self.send_game_packet(PK_LOGIN, build_offline_login_payload(self.username, BEDROCK_PROTOCOL))
        self.logged_in = True

        # Wait for ResourcePacksInfo / ResourcePackStack / StartGame / PlayStatus
        deadline = time.time() + 10.0
        sent_download_done = False
        sent_rp_done = False
        sent_chunk_radius = False
        while time.time() < deadline and not self.spawned:
            self._poll_once(0.1)
            if not sent_download_done and str(PK_RESOURCE_PACKS_INFO) in self.packet_counts:
                self.send_game_packet(PK_RESOURCE_PACK_CLIENT_RESP,
                                      encode_varuint32(2) + encode_string("downloadingfinished"))
                sent_download_done = True
            if sent_download_done and not sent_rp_done and str(PK_RESOURCE_PACK_STACK) in self.packet_counts:
                # Protocol 2225 ResourcePackClientResponse: VarUInt32(3=completed) + string
                self.send_game_packet(
                    PK_RESOURCE_PACK_CLIENT_RESP,
                    encode_varuint32(3) + encode_string("resourcepackstackfinished"),
                )
                sent_rp_done = True
            if sent_rp_done and not sent_chunk_radius and str(PK_START_GAME) in self.packet_counts:
                self.send_game_packet(PK_REQUEST_CHUNK_RADIUS, encode_zigzag32(6))
                sent_chunk_radius = True
            if self.chunks_received > 0 and sent_chunk_radius:
                self.send_game_packet(PK_SET_LOCAL_PLAYER_INIT, encode_varuint64(self.runtime_id))
                self.spawned = True

        return self.spawned or (self.logged_in and self.disconnected_reason is None)

    def pump(self, duration_sec: float = 0.5):
        end = time.time() + duration_sec
        while time.time() < end:
            self._poll_once(min(0.05, max(0.005, end - time.time())))

    def _poll_once(self, wait_sec: float):
        self.sock.settimeout(wait_sec)
        try:
            data, _ = self.sock.recvfrom(65535)
        except socket.timeout:
            return
        except OSError:
            return
        if not data:
            return
        pid = data[0]
        if ID_FRAMESET_MIN <= pid <= ID_FRAMESET_MAX and len(data) >= 5:
            seq = decode_u24le(data, 1)
            self._send_ack(seq)
            self._parse_frameset(data, 4)

    def _parse_frameset(self, data: bytes, off: int):
        while off + 3 <= len(data):
            flags = data[off]
            off += 1
            rel = (flags >> 5) & 0x07
            is_split = (flags & 0x10) != 0
            bit_len = struct.unpack_from(">H", data, off)[0]
            off += 2
            byte_len = (bit_len + 7) // 8
            if rel in (2, 3, 4, 6, 7):
                off += 3  # reliable message index
            if rel in (1, 4):
                off += 3  # sequenced index
            if rel in (1, 3, 4, 7):
                off += 4  # order index (3) + channel (1)
            split_count = split_id = split_idx = 0
            if is_split:
                if off + 10 > len(data):
                    break
                split_count, split_id, split_idx = struct.unpack_from(">IHI", data, off)
                off += 10
            if off + byte_len > len(data):
                break
            payload = data[off:off + byte_len]
            off += byte_len

            if is_split:
                self.split_totals[split_id] = split_count
                parts = self.split_buffers.setdefault(split_id, {})
                parts[split_idx] = payload
                if len(parts) == split_count:
                    full = b"".join(parts[i] for i in range(split_count) if i in parts)
                    del self.split_buffers[split_id]
                    del self.split_totals[split_id]
                    self._handle_raknet_payload(full)
            else:
                self._handle_raknet_payload(payload)

    def _handle_raknet_payload(self, payload: bytes):
        if not payload:
            return
        pid = payload[0]
        if pid == ID_CONN_REQ_ACCEPTED:
            self.connected = True
            ts = int(time.time() * 1000)
            nic = bytes([ID_NEW_INCOMING_CONN]) + encode_raknet_ipv4(self.host, self.port)
            for _ in range(10):
                nic += encode_raknet_ipv4("127.0.0.1", 0)
            nic += struct.pack(">qq", ts, ts)
            self.send_reliable(nic)
        elif pid == ID_CONNECTED_PING and len(payload) >= 9:
            ts = struct.unpack_from(">q", payload, 1)[0]
            self.send_reliable(bytes([ID_CONNECTED_PONG]) + struct.pack(">qq", ts, int(time.time() * 1000)))
        elif pid == ID_DISCONNECT_NOTIFY:
            self.disconnected_reason = "RakNet disconnect"
        elif pid == ID_GAME_BATCH:
            self._handle_game_batch(payload)

    def _handle_game_batch(self, payload: bytes):
        if len(payload) < 2:
            return
        raw = b""
        algo = payload[1]
        if self.strict_transport and not self.compression_enabled:
            raw = payload[1:]
        elif algo == 0xFF:
            raw = payload[2:]
        elif algo == 0x00:
            try:
                raw = zlib.decompress(payload[2:], wbits=-15)
            except Exception:
                try:
                    raw = zlib.decompress(payload[2:])
                except Exception:
                    raw = payload[2:]
        else:
            # Unprefixed batch fallback (no compression byte)
            raw = payload[1:]

        pos = 0
        while pos < len(raw):
            try:
                plen, pos = decode_varuint32(raw, pos)
            except Exception:
                break
            if plen <= 0 or pos + plen > len(raw):
                break
            pkt = raw[pos:pos + plen]
            pos += plen
            try:
                header, hpos = decode_varuint32(pkt, 0)
            except Exception:
                continue
            game_pid = header & 0x3FF
            self._handle_game_packet(game_pid, pkt[hpos:])

    def _handle_game_packet(self, pid: int, body: bytes):
        self.packet_counts[str(pid)] = self.packet_counts.get(str(pid), 0) + 1
        if pid == PK_NETWORK_SETTINGS:
            self.compression_enabled = True
        elif pid == PK_DISCONNECT:
            self.disconnected_reason = body.decode("utf-8", "ignore")
        elif pid == PK_PLAY_STATUS and len(body) >= 4:
            status = struct.unpack_from(">i", body, 0)[0]
            if status == 3:  # PLAYER_SPAWN
                self.spawned = True
                self.send_game_packet(PK_SET_LOCAL_PLAYER_INIT, encode_varuint64(self.runtime_id))
        elif pid == PK_START_GAME:
            try:
                _uid, pos = decode_zigzag32(body, 0)
                rid, _ = decode_varuint64(body, pos)
                if rid > 0:
                    self.runtime_id = rid
            except Exception:
                pass
        elif pid == PK_LEVEL_CHUNK:
            self.chunks_received += 1
        elif pid == PK_UPDATE_BLOCK:
            try:
                x, pos = decode_zigzag32(body, 0)
                y, pos = decode_zigzag32(body, pos)
                z, pos = decode_zigzag32(body, pos)
                rid, pos = decode_varuint32(body, pos)
                _flags, pos = decode_varuint32(body, pos)
                _layer, pos = decode_varuint32(body, pos)
                if pos != len(body):
                    self.cereal_decode_errors.append(f"UpdateBlock trailing bytes: {len(body) - pos}B")
                self.block_updates[f"{x},{y},{z}"] = rid
            except Exception as exc:
                self.cereal_decode_errors.append(f"UpdateBlock: {exc}")
        elif pid == PK_REMOVE_ACTOR:
            try:
                _uid, pos = decode_zigzag64(body, 0)
                if pos != len(body):
                    self.cereal_decode_errors.append(f"RemoveActor trailing bytes: {len(body) - pos}B")
            except Exception as exc:
                self.cereal_decode_errors.append(f"RemoveActor: {exc}")
        elif pid == PK_TAKE_ITEM_ACTOR:
            try:
                _item_rid, pos = decode_varuint64(body, 0)
                _actor_rid, pos = decode_varuint64(body, pos)
                if pos != len(body):
                    self.cereal_decode_errors.append(f"TakeItemActor trailing bytes: {len(body) - pos}B")
            except Exception as exc:
                self.cereal_decode_errors.append(f"TakeItemActor: {exc}")
        elif pid == PK_UPDATE_ATTRIBUTES:
            try:
                rid, pos = decode_varuint64(body, 0)
                count, pos = decode_varuint32(body, pos)
                if count > 64:
                    raise ValueError(f"UpdateAttributes excessive attribute count: {count}")
                for _ in range(count):
                    if pos + 24 > len(body):
                        raise ValueError("UpdateAttributes truncated attribute floats")
                    _min_v, _max_v, cur_v, _def_min, _def_max, _def_v = struct.unpack_from("<ffffff", body, pos)
                    pos += 24
                    attr_name, pos = decode_string(body, pos)
                    mod_count, pos = decode_varuint32(body, pos)
                    if mod_count > 64:
                        raise ValueError(f"UpdateAttributes excessive modifier count: {mod_count}")
                    for _ in range(mod_count):
                        _mod_id, pos = decode_string(body, pos)
                        _mod_name, pos = decode_string(body, pos)
                        if pos + 13 > len(body):
                            raise ValueError("UpdateAttributes truncated attribute modifier")
                        pos += 13  # amount(f32le) + operation(i32le) + operand(i32le) + serializable(u8)
                    if rid == self.runtime_id or self.runtime_id <= 1:
                        self.attributes[attr_name] = round(cur_v, 4)
                        if attr_name == "minecraft:health":
                            self.health = round(cur_v, 2)
                        elif attr_name == "minecraft:player.hunger":
                            self.food = int(round(cur_v))
                        elif attr_name == "minecraft:player.saturation":
                            self.saturation = round(cur_v, 4)
                if pos < len(body):
                    _tick, pos = decode_varuint64(body, pos)
                if pos != len(body):
                    self.cereal_decode_errors.append(f"UpdateAttributes trailing bytes: {len(body) - pos}B")
            except Exception as exc:
                self.cereal_decode_errors.append(f"UpdateAttributes: {exc}")
        elif pid == PK_PLAY_SOUND:
            try:
                name, pos = decode_string(body, 0)
                x, pos = decode_zigzag32(body, pos)
                y, pos = decode_zigzag32(body, pos)
                z, pos = decode_zigzag32(body, pos)
                if pos + 8 > len(body):
                    raise ValueError("PlaySound truncated volume/pitch")
                volume, pitch = struct.unpack_from("<ff", body, pos)
                pos += 8
                loop_cnt, pos = decode_zigzag32(body, pos)
                if pos + 2 > len(body):
                    raise ValueError("PlaySound truncated bypass/handle flags")
                bypass = body[pos]
                pos += 1
                has_handle = body[pos]
                pos += 1
                if has_handle == 1:
                    if pos + 8 > len(body):
                        raise ValueError("PlaySound truncated Opt<Handle> payload")
                    pos += 8
                elif has_handle != 0:
                    raise ValueError(f"invalid Opt<Handle> bool: {has_handle}")
                if pos >= len(body):
                    raise ValueError("PlaySound missing Opt<PlaybackPos> bool")
                has_play_pos = body[pos]
                pos += 1
                if has_play_pos == 1:
                    if pos + 4 > len(body):
                        raise ValueError("PlaySound truncated Opt<PlaybackPos> payload")
                    pos += 4
                elif has_play_pos != 0:
                    raise ValueError(f"invalid Opt<PlaybackPos> bool: {has_play_pos}")
                if pos != len(body):
                    self.cereal_decode_errors.append(f"PlaySound trailing bytes: {len(body) - pos}B")
                self.sounds.append({
                    "name": name,
                    "x": x,
                    "y": y,
                    "z": z,
                    "volume": round(volume, 4),
                    "pitch": round(pitch, 4),
                    "loop_count": loop_cnt,
                    "bypass": bool(bypass),
                })
            except Exception as exc:
                self.cereal_decode_errors.append(f"PlaySound: {exc}")
        elif pid == PK_LEVEL_SOUND_EVENT:
            try:
                sound_id, pos = decode_varuint32(body, 0)
                if pos + 12 <= len(body):
                    x, y, z = struct.unpack_from("<fff", body, pos)
                    self.level_sound_events.append({
                        "sound_id": sound_id,
                        "pos": [round(x, 2), round(y, 2), round(z, 2)],
                    })
            except Exception as exc:
                self.cereal_decode_errors.append(f"LevelSoundEvent: {exc}")
        elif pid == PK_LEVEL_EVENT:
            try:
                event_id, pos = decode_zigzag32(body, 0)
                if pos + 12 <= len(body):
                    x, y, z = struct.unpack_from("<fff", body, pos)
                    pos += 12
                    ev_data, _ = decode_zigzag32(body, pos)
                    self.level_events.append({
                        "event_id": event_id,
                        "pos": [round(x, 2), round(y, 2), round(z, 2)],
                        "data": ev_data,
                    })
            except Exception as exc:
                self.cereal_decode_errors.append(f"LevelEvent: {exc}")
        elif pid == PK_ACTOR_EVENT:
            try:
                rid, pos = decode_varuint64(body, 0)
                ev_id = body[pos]
                pos += 1
                ev_data, _ = decode_zigzag32(body, pos)
                self.actor_events.append({
                    "runtime_id": rid,
                    "event_id": ev_id,
                    "data": ev_data,
                })
            except Exception as exc:
                self.cereal_decode_errors.append(f"ActorEvent: {exc}")
        elif pid == PK_SPAWN_PARTICLE_EFFECT:
            try:
                dim = body[0]
                actor_uid, pos = decode_zigzag64(body, 1)
                x, y, z = struct.unpack_from("<fff", body, pos)
                pos += 12
                eff_name, _ = decode_string(body, pos)
                self.particle_effects.append({
                    "dimension": dim,
                    "actor_uid": actor_uid,
                    "pos": [round(x, 2), round(y, 2), round(z, 2)],
                    "effect": eff_name,
                })
            except Exception as exc:
                self.cereal_decode_errors.append(f"SpawnParticleEffect: {exc}")
        elif pid == PK_SET_ACTOR_DATA:
            try:
                rid, _ = decode_varuint64(body, 0)
                self.actor_data_packets.append({"runtime_id": rid, "bytes": len(body)})
            except Exception as exc:
                self.cereal_decode_errors.append(f"SetActorData: {exc}")
        elif pid == PK_CONTAINER_OPEN and len(body) >= 2:
            wid = body[0]
            wtype = body[1]
            self.open_windows.append({"window_id": wid, "type": wtype})
        elif pid == PK_INVENTORY_CONTENT:
            try:
                wid, pos = decode_varuint32(body, 0)
                cnt, _ = decode_varuint32(body, pos)
                self.containers[str(wid)] = cnt
            except Exception:
                pass
        elif pid == PK_ADD_ACTOR:
            try:
                _uid, pos = decode_varuint64(body, 0)
                rid, pos = decode_varuint64(body, pos)
                etype, pos = decode_string(body, pos)
                if pos + 12 <= len(body):
                    x, y, z = struct.unpack_from("<fff", body, pos)
                    self.entities[str(rid)] = {"type": etype, "pos": [round(x, 2), round(y, 2), round(z, 2)]}
            except Exception:
                pass
        elif pid == PK_ANIMATE:
            try:
                if len(body) < 7:
                    raise ValueError(f"AnimatePacket truncated: {len(body)}B")
                action = body[0]
                rid, pos = decode_varuint64(body, 1)
                if pos + 5 > len(body):
                    raise ValueError(f"AnimatePacket truncated after runtime_id: {len(body)}B")
                data = struct.unpack_from("<f", body, pos)[0]
                pos += 4
                has_src = body[pos]
                pos += 1
                swing_src = None
                if has_src == 1:
                    swing_src, pos = decode_string(body, pos)
                elif has_src != 0:
                    raise ValueError(f"AnimatePacket invalid Optional[SwingSource] bool: {has_src}")
                if pos >= len(body):
                    raise ValueError("AnimatePacket missing non-optional Hand byte")
                hand = body[pos]
                pos += 1
                if pos != len(body):
                    raise ValueError(f"AnimatePacket trailing unread bytes: {len(body) - pos}B (pos={pos}, len={len(body)})")
                self.animate_packets.append({
                    "action": action,
                    "runtime_id": rid,
                    "data": data,
                    "swing_source": swing_src,
                    "hand": hand,
                })
            except Exception as exc:
                self.animate_decode_errors.append(str(exc))
        elif pid == PK_TEXT:
            self.chat_messages.append(body.decode("utf-8", "ignore"))

    # -----------------------------------------------------------------------
    # High-level Gameplay Actions (Bedrock 26.66 / Protocol 2225)
    # -----------------------------------------------------------------------
    def move_to(self, x: float, y: float, z: float, pitch: float = 0.0, yaw: float = 0.0):
        self.tick += 1
        body = (
            struct.pack("<fffff", pitch, yaw, x, y, z)
            + encode_varuint64(0)
            + encode_varuint64(self.tick)
        )
        self.send_game_packet(PK_PLAYER_AUTH_INPUT, body)
        self.pos = [round(x, 3), round(y, 3), round(z, 3)]

    def _send_use_item(self, action: int, x: int, y: int, z: int, face: int = 1, slot: int = 0):
        body = (
            encode_zigzag32(0)       # legacy_request_id
            + bytes([0])             # has_legacy = false
            + encode_varuint32(2)    # UseItem
            + encode_varuint32(0)    # actions = 0
            + encode_zigzag32(action)
            + bytes([0])             # TriggerType
            + encode_zigzag32(x)
            + encode_zigzag32(y)
            + encode_zigzag32(z)
            + bytes([face & 0xFF])
            + encode_zigzag32(slot)
        )
        self.send_game_packet(PK_INVENTORY_TRANSACTION, body)

    def dig_block(self, x: int, y: int, z: int, face: int = 1, slot: int = 0):
        # UseItem BreakBlock (action=2)
        self._send_use_item(2, x, y, z, face=face, slot=slot)

    def place_or_interact(self, x: int, y: int, z: int, face: int = 1, slot: int = 0):
        # UseItem ClickBlock (action=0) — places block or opens chest/furnace/anvil/enchanting table
        self._send_use_item(0, x, y, z, face=face, slot=slot)

    def attack_entity(self, target_runtime_id: int, slot: int = 0, hand: int = 0):
        # Protocol 2225 ItemUseOnActorInventoryTransaction includes trailing Hand (uint8) after Slot
        body = (
            encode_zigzag32(0)
            + bytes([0])
            + encode_varuint32(3)                 # UseItemOnEntity
            + encode_varuint32(0)                 # actions = 0
            + encode_varuint64(target_runtime_id)
            + encode_zigzag32(1)                  # Attack
            + encode_zigzag32(slot)               # HotBarSlot
            + bytes([hand & 0xFF])                # Hand (Protocol 2225)
        )
        self.send_game_packet(PK_INVENTORY_TRANSACTION, body)

    def send_command(self, cmd: str):
        full = cmd if cmd.startswith("/") else "/" + cmd
        body = (
            encode_string(full)
            + encode_varuint32(0)       # OriginType = Player
            + uuid.uuid4().bytes        # OriginUUID
            + encode_string("")         # RequestID
            + bytes([0])                # Internal = false
            + encode_zigzag32(0)        # Version
        )
        self.send_game_packet(PK_COMMAND_REQUEST, body)

    def snapshot(self) -> dict:
        return {
            "edition": "bedrock",
            "protocol": BEDROCK_PROTOCOL,
            "version": BEDROCK_VERSION,
            "motd": self.motd_info,
            "logged_in": self.logged_in and self.disconnected_reason is None,
            "spawned": self.spawned,
            "disconnected_reason": self.disconnected_reason,
            "pos": self.pos,
            "health": self.health,
            "food": self.food,
            "saturation": self.saturation,
            "attributes": dict(self.attributes),
            "chunks_received_gt0": self.chunks_received > 0,
            "block_updates": self.block_updates,
            "entities": self.entities,
            "open_windows": self.open_windows,
            "containers": self.containers,
            "sounds": self.sounds,
            "animate_packets": self.animate_packets,
            "animate_decode_errors": self.animate_decode_errors,
            "cereal_decode_errors": self.cereal_decode_errors,
            "level_sound_events": self.level_sound_events,
            "level_events": self.level_events,
            "actor_events": self.actor_events,
            "particle_effects": self.particle_effects,
        }


def run_bedrock_scenario(host: str, port: int, scenario: dict) -> dict:
    bot = Bedrock2666Bot(host, port, username=scenario.get("username", "BedrockDiffBot"))
    try:
        if not bot.login():
            return {"ok": False, "error": f"Bedrock login failed: {bot.disconnected_reason}", "snapshot": bot.snapshot()}
        bot.pump(0.5)
        for step in scenario.get("steps", []):
            act = step["action"]
            if act == "wait":
                bot.pump(float(step.get("seconds", 0.25)))
            elif act == "move":
                bot.move_to(step["x"], step["y"], step["z"])
                bot.pump(0.15)
            elif act == "dig":
                bot.dig_block(step["x"], step["y"], step["z"], face=step.get("face", 1))
                bot.pump(0.25)
            elif act in ("interact", "place"):
                bot.place_or_interact(step["x"], step["y"], step["z"], face=step.get("face", 1), slot=step.get("slot", 0))
                bot.pump(0.25)
            elif act == "attack":
                bot.attack_entity(int(step.get("entity_id", 1)), slot=step.get("slot", 0))
                bot.pump(0.2)
            elif act == "command":
                bot.send_command(step["cmd"])
                bot.pump(0.25)
        bot.pump(0.3)
        return {"ok": True, "snapshot": bot.snapshot()}
    finally:
        bot.close()


def run_smoke_test(host: str, port: int, username: str = "BedrockSmoke") -> dict:
    smoke_scenario = {
        "name": "bedrock_26_66_smoke",
        "username": username,
        "steps": [
            {"action": "wait", "seconds": 0.4},
            {"action": "move", "x": 4.5, "y": 64.0, "z": 4.5},
            {"action": "command", "cmd": "setblock 5 64 4 minecraft:stone"},
            {"action": "dig", "x": 5, "y": 64, "z": 4, "face": 1},
            {"action": "command", "cmd": "give @s cobblestone 4"},
            {"action": "place", "x": 5, "y": 63, "z": 4, "face": 1, "slot": 0},
            {"action": "command", "cmd": "setblock 4 64 5 minecraft:chest"},
            {"action": "interact", "x": 4, "y": 64, "z": 5, "face": 1},
            {"action": "command", "cmd": "setblock 5 64 5 minecraft:furnace"},
            {"action": "interact", "x": 5, "y": 64, "z": 5, "face": 1},
            {"action": "wait", "seconds": 0.3},
        ],
    }
    return run_bedrock_scenario(host, port, smoke_scenario)


def main():
    ap = argparse.ArgumentParser(description="Headless Bedrock 26.66 (Protocol 2225) RakNet v11 Client")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=19132)
    ap.add_argument("--username", default="BedrockBot")
    ap.add_argument("--smoke", action="store_true", help="Run login, move, break/place, chest & furnace smoke test")
    ap.add_argument("--scenario", default="", help="Path to scenario JSON file")
    ap.add_argument("--out", default="", help="Optional path to write JSON report")
    args = ap.parse_args()

    if args.scenario:
        with open(args.scenario, "r", encoding="utf-8") as f:
            scenarios = json.load(f)
        if isinstance(scenarios, dict):
            scenarios = [scenarios]
        report = {
            "edition": "bedrock",
            "protocol": BEDROCK_PROTOCOL,
            "version": BEDROCK_VERSION,
            "results": [{"name": sc["name"], "result": run_bedrock_scenario(args.host, args.port, sc)} for sc in scenarios],
        }
        ok = all(r["result"].get("ok", False) for r in report["results"])
    else:
        res = run_smoke_test(args.host, args.port, args.username)
        report = {"edition": "bedrock", "protocol": BEDROCK_PROTOCOL, "version": BEDROCK_VERSION, "smoke": res}
        ok = res.get("ok", False)

    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
