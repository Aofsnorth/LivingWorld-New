#!/usr/bin/env python3
"""
LivingWorld-New Differential Testing Harness (Java 26.3 / Protocol 777 & Bedrock 26.66 / Protocol 2225).

Runs scripted bot scenarios against:
  - Java 26.3 vanilla server (.cache/mc-26.3/server.jar) vs LivingWorld Java (Protocol 777)
  - Bedrock 26.66 (Protocol 2225) headless RakNet client (`bedrock_bot.py`) vs LivingWorld Bedrock or BDS
  - Cross-edition parity mode (`--edition crossplay`): Java 26.3/777 vs Bedrock 26.66/2225 on LivingWorld

Usage:
  python tools/difftest/difftest.py --scenario tools/difftest/scenarios/core_scenarios.json
  python tools/difftest/difftest.py --scenarios-dir tools/difftest/scenarios --mode livingworld-only
  python tools/difftest/difftest.py --scenario tools/difftest/scenarios/core_scenarios.json --use-oracle --oracle-step 5
  python tools/difftest/difftest.py --edition bedrock --mode livingworld-only --bedrock-port 19132
  python tools/difftest/difftest.py --edition crossplay --lw-port 25565 --bedrock-port 19132
"""
import argparse
import glob
import hashlib
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import uuid
import zlib

# Allow sibling imports of bedrock_bot and tools/oracle/run_java_oracle regardless of CWD
_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
_ORACLE_DIR = os.path.join(os.path.dirname(_SCRIPT_DIR), "oracle")
for _p in (_SCRIPT_DIR, _ORACLE_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from bedrock_bot import BEDROCK_PROTOCOL, BEDROCK_VERSION, run_bedrock_scenario  # noqa: E402
import difftest_core  # noqa: E402
from run_java_oracle import DEFAULT_JAR as DEFAULT_ORACLE_JAR, JavaOracleServer  # noqa: E402
from tick_lockstep import (  # noqa: E402
    CB_PLAY_TICKING_STATE,
    CB_PLAY_TICKING_STEP,
    DEFAULT_LOCKSTEP_ACTION_TICKS,
    TickLockstepDriver,
    compute_step_ticks,
    decode_ticking_state_packet,
    decode_ticking_step_packet,
)


JAVA_PROTOCOL = 777
JAVA_VERSION = "26.3"
JAVA_ORACLE_SHA1 = "33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c"
CB_PLAY_CONTAINER_CLOSE = 0x11  # 17: minecraft:container_close
CB_PLAY_REMOVE_ENTITIES = 0x4E  # 78: minecraft:remove_entities
_JAVA_ENTITY_TYPE_PLAYER = 159  # minecraft:player in Java 26.3 registries.json

DEFAULT_CONNECT_RETRIES = 5
DEFAULT_CONNECT_BACKOFF_SEC = 0.25
DEFAULT_COMMAND_DELAY_SEC = 0.02
DEFAULT_BURST_SIZE = 16
DEFAULT_BURST_COOLDOWN_SEC = 0.15
DEFAULT_SCENARIO_DELAY_SEC = 0.10
_TRANSIENT_SOCKET_ERRNOS = frozenset({10048, 10053, 10054, 10060, 10061, 104, 111})


def _is_transient_socket_error(exc: BaseException) -> bool:
    if isinstance(exc, (ConnectionRefusedError, ConnectionResetError, ConnectionAbortedError, BrokenPipeError, TimeoutError, socket.timeout)):
        return True
    if isinstance(exc, OSError):
        err = getattr(exc, "winerror", None) or getattr(exc, "errno", None)
        if err in _TRANSIENT_SOCKET_ERRNOS:
            return True
    return False


# ---------------------------------------------------------------------------
# VarInt & Packet Framing Helpers (Java 26.3 / Protocol 777)
# ---------------------------------------------------------------------------
def encode_varint(val: int) -> bytes:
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


def decode_varint_from_buf(buf: bytes, pos: int = 0) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        if pos >= len(buf):
            raise EOFError("Truncated varint")
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            if val >= (1 << 31):
                val -= (1 << 32)
            return val, pos
        shift += 7
        if shift > 35:
            raise ValueError("VarInt too long")


def decode_varlong_from_buf(buf: bytes, pos: int = 0) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        if pos >= len(buf):
            raise EOFError("Truncated varlong")
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            if val >= (1 << 63):
                val -= (1 << 64)
            return val, pos
        shift += 7
        if shift > 70:
            raise ValueError("VarLong too long")


def encode_string(s: str) -> bytes:
    b = s.encode("utf-8")
    return encode_varint(len(b)) + b


def _decode_nbt_payload(buf: bytes, pos: int, tag_type: int) -> tuple[object, int]:
    if tag_type == 1:  # Byte
        return struct.unpack_from(">b", buf, pos)[0], pos + 1
    if tag_type == 2:  # Short
        return struct.unpack_from(">h", buf, pos)[0], pos + 2
    if tag_type == 3:  # Int
        return struct.unpack_from(">i", buf, pos)[0], pos + 4
    if tag_type == 4:  # Long
        return struct.unpack_from(">q", buf, pos)[0], pos + 8
    if tag_type == 5:  # Float
        return struct.unpack_from(">f", buf, pos)[0], pos + 4
    if tag_type == 6:  # Double
        return struct.unpack_from(">d", buf, pos)[0], pos + 8
    if tag_type == 7:  # ByteArray
        n = struct.unpack_from(">i", buf, pos)[0]
        return buf[pos + 4 : pos + 4 + n], pos + 4 + n
    if tag_type == 8:  # String
        n = struct.unpack_from(">H", buf, pos)[0]
        return buf[pos + 2 : pos + 2 + n].decode("utf-8", "replace"), pos + 2 + n
    if tag_type == 9:  # List
        elem_type = buf[pos]
        n = struct.unpack_from(">i", buf, pos + 1)[0]
        pos += 5
        items = []
        for _ in range(max(0, n)):
            v, pos = _decode_nbt_payload(buf, pos, elem_type)
            items.append(v)
        return items, pos
    if tag_type == 10:  # Compound
        out: dict[str, object] = {}
        while pos < len(buf):
            t = buf[pos]
            pos += 1
            if t == 0:
                break
            nlen = struct.unpack_from(">H", buf, pos)[0]
            name = buf[pos + 2 : pos + 2 + nlen].decode("utf-8", "replace")
            pos += 2 + nlen
            val, pos = _decode_nbt_payload(buf, pos, t)
            out[name] = val
        return out, pos
    if tag_type == 11:  # IntArray
        n = struct.unpack_from(">i", buf, pos)[0]
        return [], pos + 4 + max(0, n) * 4
    if tag_type == 12:  # LongArray
        n = struct.unpack_from(">i", buf, pos)[0]
        return [], pos + 4 + max(0, n) * 8
    raise ValueError(f"Unknown NBT tag type {tag_type}")


def _extract_nbt_component_text(obj: object) -> str:
    if isinstance(obj, str):
        return obj
    if isinstance(obj, list):
        return "".join(_extract_nbt_component_text(x) for x in obj)
    if isinstance(obj, dict):
        parts: list[str] = []
        if isinstance(obj.get("text"), str):
            parts.append(obj["text"])
        elif isinstance(obj.get("translate"), str):
            parts.append(obj["translate"])
            with_args = obj.get("with")
            if isinstance(with_args, list) and with_args:
                arg_txt = ", ".join(_extract_nbt_component_text(a) for a in with_args)
                if arg_txt:
                    parts.append(f"({arg_txt})")
        if "extra" in obj:
            parts.append(_extract_nbt_component_text(obj["extra"]))
        return "".join(parts)
    return ""


def _decode_network_nbt_text(data: bytes) -> str:
    if not data:
        return ""
    tag_type = data[0]
    val, _ = _decode_nbt_payload(data, 1, tag_type)
    return _extract_nbt_component_text(val)


def decode_string(buf: bytes, pos: int) -> tuple[str, int]:
    n, pos = decode_varint_from_buf(buf, pos)
    s = buf[pos:pos + n].decode("utf-8", "replace")
    return s, pos + n


def pack_block_pos(x: int, y: int, z: int) -> bytes:
    v = ((x & 0x3FFFFFF) << 38) | ((z & 0x3FFFFFF) << 12) | (y & 0xFFF)
    return struct.pack(">Q", v)


def unpack_block_pos(v: int) -> tuple[int, int, int]:
    x = v >> 38
    if x >= (1 << 25):
        x -= (1 << 26)
    z = (v >> 12) & 0x3FFFFFF
    if z >= (1 << 25):
        z -= (1 << 26)
    y = v & 0xFFF
    if y >= (1 << 11):
        y -= (1 << 12)
    return x, y, z


def unpack_section_pos(v: int) -> tuple[int, int, int]:
    sx = v >> 42
    if sx >= (1 << 21):
        sx -= (1 << 22)
    sz = (v >> 20) & 0x3FFFFF
    if sz >= (1 << 21):
        sz -= (1 << 22)
    sy = v & 0xFFFFF
    if sy >= (1 << 19):
        sy -= (1 << 20)
    return sx, sy, sz


_PLAY_CB_PACKET_NAMES_CACHE: dict[int, str] | None = None


def _get_play_cb_packet_names() -> dict[int, str]:
    global _PLAY_CB_PACKET_NAMES_CACHE
    if _PLAY_CB_PACKET_NAMES_CACHE is None:
        candidates = []
        env_reports = os.environ.get("LW_JAVA_REPORTS_DIR", "").strip()
        if env_reports:
            candidates.append(os.path.join(env_reports, "packets.json"))
        env_jar = os.environ.get("LW_JAVA_ORACLE_JAR", "").strip()
        if env_jar:
            candidates.append(
                os.path.join(os.path.dirname(os.path.abspath(env_jar)), "generated", "reports", "packets.json")
            )
        candidates.extend([
            os.path.join(os.getcwd(), ".cache", "mc-26.3", "generated", "reports", "packets.json"),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".cache", "mc-26.3", "generated", "reports", "packets.json")),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "..", ".cache", "mc-26.3", "generated", "reports", "packets.json")),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "..", "..", ".cache", "mc-26.3", "generated", "reports", "packets.json")),
            os.path.join(tempfile.gettempdir(), "lw-oracle", "java-26.3", "generated", "reports", "packets.json"),
        ])
        pkt_path = next((p for p in candidates if os.path.isfile(p)), "")
        if pkt_path:
            with open(pkt_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            _PLAY_CB_PACKET_NAMES_CACHE = {
                int(meta["protocol_id"]): name
                for name, meta in data.get("play", {}).get("clientbound", {}).items()
            }
        else:
            _PLAY_CB_PACKET_NAMES_CACHE = {}
    return _PLAY_CB_PACKET_NAMES_CACHE


class Java263Bot:
    """Headless Java 26.3 (Protocol 777) client for differential testing."""

    def __init__(
        self,
        host: str,
        port: int,
        username: str = "DiffBot",
        timeout: float = 10.0,
        capture_raw: bool = False,
        connect_retries: int = DEFAULT_CONNECT_RETRIES,
        connect_backoff: float = DEFAULT_CONNECT_BACKOFF_SEC,
    ):
        self.host = host
        self.port = port
        self.username = username
        self.capture_raw = capture_raw
        self.raw_packets: list[dict[str, str]] = []
        self._play_cb_names = _get_play_cb_packet_names() if capture_raw else {}
        self.sock = self._connect_with_retry(
            host,
            port,
            timeout=timeout,
            retries=connect_retries,
            backoff=connect_backoff,
        )
        self.sock.settimeout(timeout)
        self.compression_threshold = -1
        self.state = "handshake"
        self.rx_buf = bytearray()

        # Observable state snapshot
        self.player_eid = -1
        self.pos = [0.0, 64.0, 0.0]
        self.yaw = 0.0
        self.pitch = 0.0
        self.health = 20.0
        self.food = 20
        self.saturation = 5.0
        self.xp_progress = 0.0
        self.xp_level = 0
        self.xp_total = 0
        self.block_updates: dict[str, int] = {}
        self.entities: dict[str, dict] = {}
        self.live_entity_ids: set[int] = set()
        self.open_windows: list[dict] = []
        self.active_windows: dict[str, dict] = {}
        self.closed_windows: list[int] = []
        self.containers: dict[str, int] = {}
        self.packet_counts: dict[str, int] = {}
        self.chat_messages: list[str] = []
        self.decode_errors: list[dict] = []
        self.chunks_received = 0
        self.disconnected_reason: str | None = None
        self._sent_player_loaded = False
        self.tick_rate = 20.0
        self.tick_frozen = False
        self.tick_step_remaining = 0
        self.tick_step_events: list[int] = []

    @staticmethod
    def _connect_with_retry(
        host: str,
        port: int,
        timeout: float = 10.0,
        retries: int = DEFAULT_CONNECT_RETRIES,
        backoff: float = DEFAULT_CONNECT_BACKOFF_SEC,
    ) -> socket.socket:
        attempts = max(1, int(retries))
        last_exc: BaseException | None = None
        for attempt in range(attempts):
            try:
                sock = socket.create_connection((host, port), timeout=timeout)
                try:
                    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                except OSError:
                    pass
                for opt in (socket.SO_RCVBUF, socket.SO_SNDBUF):
                    try:
                        sock.setsockopt(socket.SOL_SOCKET, opt, 262144)
                    except OSError:
                        pass
                return sock
            except BaseException as exc:
                last_exc = exc
                if not _is_transient_socket_error(exc) or attempt + 1 >= attempts:
                    raise
                time.sleep(min(1.5, max(0.05, float(backoff)) * (attempt + 1)))
        assert last_exc is not None
        raise last_exc

    def close(self):
        sock = getattr(self, "sock", None)
        if sock is None:
            return
        try:
            sock.settimeout(0.01)
            drained = 0
            while drained < 262144:
                try:
                    chunk = sock.recv(16384)
                except OSError:
                    break
                if not chunk:
                    break
                drained += len(chunk)
        except Exception:
            pass
        try:
            if hasattr(sock, "shutdown"):
                sock.shutdown(socket.SHUT_WR)
        except OSError:
            pass
        try:
            sock.close()
        except Exception:
            pass

    def _buffer_until(self, n: int):
        while len(self.rx_buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError("Connection closed by server")
            self.rx_buf.extend(chunk)

    def send_packet(self, pid: int, payload: bytes = b""):
        if self.state == "disconnected":
            raise ConnectionResetError(self.disconnected_reason or "Socket already disconnected")
        inner = encode_varint(pid) + payload
        if self.compression_threshold >= 0:
            if len(inner) >= self.compression_threshold:
                comp = zlib.compress(inner)
                frame = encode_varint(len(inner)) + comp
            else:
                frame = encode_varint(0) + inner
        else:
            frame = inner
        try:
            self.sock.sendall(encode_varint(len(frame)) + frame)
        except OSError as exc:
            if _is_transient_socket_error(exc):
                if self.disconnected_reason is None:
                    self.disconnected_reason = f"Socket send error: {exc}"
                self.state = "disconnected"
            raise

    def recv_packet(self) -> tuple[int, bytes]:
        # Do not consume the prefix or body until a complete frame is buffered.
        # A polling timeout can occur at any byte boundary on a TCP stream.
        for prefix_len in range(1, 6):
            self._buffer_until(prefix_len)
            if not self.rx_buf[prefix_len - 1] & 0x80:
                break
        else:
            raise ValueError("Frame length VarInt too long")
        frame_len, _ = decode_varint_from_buf(self.rx_buf)
        if not 0 < frame_len <= 8 * 1024 * 1024:
            raise ValueError(f"Invalid frame length {frame_len}")
        self._buffer_until(prefix_len + frame_len)
        frame = bytes(self.rx_buf[prefix_len:prefix_len + frame_len])
        del self.rx_buf[:prefix_len + frame_len]
        if self.compression_threshold >= 0:
            data_len, pos = decode_varint_from_buf(frame, 0)
            if data_len == 0:
                raw = frame[pos:]
            else:
                raw = zlib.decompress(frame[pos:])
        else:
            raw = frame
        pid, pos = decode_varint_from_buf(raw, 0)
        return pid, raw[pos:]

    def login(self) -> bool:
        # Handshake (0x00): proto=777, host, port, next_state=2 (Login)
        hs = (
            encode_varint(JAVA_PROTOCOL)
            + encode_string(self.host)
            + struct.pack(">H", self.port)
            + encode_varint(2)
        )
        self.send_packet(0x00, hs)
        self.state = "login"

        # Login Start (0x00): username + offline UUID
        u = uuid.uuid3(uuid.NAMESPACE_DNS, f"OfflinePlayer:{self.username}")
        self.send_packet(0x00, encode_string(self.username) + u.bytes)

        # Login loop
        deadline = time.time() + 15.0
        while self.state == "login" and time.time() < deadline:
            pid, data = self.recv_packet()
            if pid == 0x00:  # Disconnect
                self.disconnected_reason = data.decode("utf-8", "ignore")
                return False
            elif pid == 0x03:  # Set Compression
                self.compression_threshold, _ = decode_varint_from_buf(data, 0)
            elif pid == 0x02:  # Login Success
                self.send_packet(0x03, b"")  # Login Acknowledged
                self.state = "config"
                # Send Client Information (0x00)
                ci = (
                    encode_string("en_us")
                    + struct.pack(">b", 6)
                    + encode_varint(0)
                    + b"\x01\x7f"
                    + encode_varint(1)
                    + b"\x00\x01"
                    + encode_varint(0)
                )
                self.send_packet(0x00, ci)

        # Configuration loop
        while self.state == "config" and time.time() < deadline:
            pid, data = self.recv_packet()
            if pid == 0x02:  # Disconnect
                self.disconnected_reason = data.decode("utf-8", "ignore")
                return False
            elif pid == 0x04:  # Keep Alive (Config)
                self.send_packet(0x04, data)
            elif pid == 0x05:  # Ping (Config)
                self.send_packet(0x05, data)
            elif pid == 0x0F:  # Select Known Packs (0x0F=15 in 26.3 / 777; 0x0E=14 is update_tags)
                self.send_packet(0x07, encode_varint(0))
            elif pid == 0x03:  # Finish Configuration
                self.send_packet(0x03, b"")  # Acknowledge Finish Configuration
                self.state = "play"

        return self.state == "play"

    def pump(self, duration_sec: float = 0.5):
        end = time.monotonic() + max(0.0, duration_sec)
        self.sock.settimeout(0.05)
        while time.monotonic() < end and self.state == "play":
            try:
                pid, data = self.recv_packet()
            except socket.timeout:
                continue
            except (EOFError, ConnectionResetError, ConnectionAbortedError, BrokenPipeError, OSError) as exc:
                if self.disconnected_reason is None:
                    self.disconnected_reason = f"Socket closed: {exc}"
                self.state = "disconnected"
                break
            self._handle_play_packet(pid, data)
        try:
            self.sock.settimeout(10.0)
        except OSError:
            pass

    def drain(self, max_packets: int = 256) -> int:
        """Drain immediately available play packets without blocking long."""
        if self.state != "play":
            return 0
        drained = 0
        self.sock.settimeout(0.005)
        try:
            while drained < max_packets and self.state == "play":
                try:
                    pid, data = self.recv_packet()
                except socket.timeout:
                    break
                except (EOFError, ConnectionResetError, ConnectionAbortedError, BrokenPipeError, OSError) as exc:
                    if self.disconnected_reason is None:
                        self.disconnected_reason = f"Socket closed: {exc}"
                    self.state = "disconnected"
                    break
                self._handle_play_packet(pid, data)
                drained += 1
        finally:
            try:
                self.sock.settimeout(10.0)
            except OSError:
                pass
        return drained

    def _record_decode_error(
        self,
        packet_id: int,
        handler: str,
        exc: BaseException,
        payload_len: int,
        phase: str = "play",
    ) -> None:
        errors = getattr(self, "decode_errors", None)
        if errors is None:
            errors = []
            self.decode_errors = errors
        errors.append({
            "packet_id": int(packet_id),
            "packet_id_hex": f"0x{int(packet_id):02X}",
            "phase": phase,
            "handler": handler,
            "error_type": type(exc).__name__,
            "error": str(exc),
            "payload_len": int(payload_len),
        })

    def _handle_play_packet(self, pid: int, data: bytes):
        self.packet_counts[str(pid)] = self.packet_counts.get(str(pid), 0) + 1
        if self.capture_raw:
            pkt_name = self._play_cb_names.get(pid)
            if pkt_name:
                # Omit bulk chunk payload hex to keep reports compact while preserving exact packet identity.
                raw_hex = "" if pkt_name == "minecraft:level_chunk_with_light" else data.hex()
                self.raw_packets.append({"packet": pkt_name, "payload": raw_hex})
        # Protocol 777 Play CB packet IDs (verified against reports/packets.json)
        if pid == 0x20:  # Disconnect (32)
            self.disconnected_reason = data.decode("utf-8", "ignore")
            self.state = "disconnected"
        elif pid == 0x2D:  # KeepAlive (45) -> respond SB 0x1C (28)
            self.send_packet(0x1C, data)
        elif pid == 0x3E:  # Ping (62) -> respond SB 0x2D (45 = Pong)
            self.send_packet(0x2D, data)
        elif pid == 0x0B:  # ChunkBatchFinished (11) -> respond SB 0x0B (11 = ChunkBatchReceived)
            self.send_packet(0x0B, struct.pack(">f", 64.0))
        elif pid == 0x32:  # Login (50)
            try:
                if len(data) < 4:
                    raise EOFError(f"Truncated login payload: {len(data)} < 4 bytes")
                self.player_eid = struct.unpack_from(">i", data, 0)[0]
            except Exception as exc:
                self._record_decode_error(pid, "login", exc, len(data))
        elif pid == 0x49:  # PlayerPosition (73)
            try:
                tid, pos = decode_varint_from_buf(data, 0)
                if pos + 60 > len(data):
                    raise EOFError(
                        f"Truncated player_position payload: {len(data) - pos} < 60 bytes after teleport_id"
                    )
                x, y, z, _vx, _vy, _vz, yrot, xrot, rel = struct.unpack_from(">ddddddffi", data, pos)
            except Exception as exc:
                self._record_decode_error(pid, "player_position", exc, len(data))
            else:
                if rel & 0x01:
                    x = self.pos[0] + x
                if rel & 0x02:
                    y = self.pos[1] + y
                if rel & 0x04:
                    z = self.pos[2] + z
                if rel & 0x08:
                    yrot = self.yaw + yrot
                if rel & 0x10:
                    xrot = self.pitch + xrot
                self.pos = [round(x, 3), round(y, 3), round(z, 3)]
                self.yaw = yrot
                self.pitch = xrot
                # Protocol 777 AcceptTeleportation (SB 0x00): VarInt id + double x,y,z + float yRot,xRot
                self.send_packet(0x00, encode_varint(tid) + struct.pack(">dddff", x, y, z, yrot, xrot))
                if not self._sent_player_loaded:
                    self._sent_player_loaded = True
                    self.send_packet(0x2C, b"")  # PlayerLoaded (44)
        elif pid == 0x08:  # BlockUpdate (8)
            try:
                if len(data) < 9:
                    raise EOFError(f"Truncated block_update payload: {len(data)} < 9 bytes")
                packed = struct.unpack_from(">Q", data, 0)[0]
                x, y, z = unpack_block_pos(packed)
                sid, _ = decode_varint_from_buf(data, 8)
                if sid < 0:
                    raise ValueError(f"Negative block_update state_id: {sid}")
                self.block_updates[f"{x},{y},{z}"] = sid
            except Exception as exc:
                self._record_decode_error(pid, "block_update", exc, len(data))
        elif pid == 0x56:  # SectionBlocksUpdate (86, minecraft:section_blocks_update in 26.3 / 777)
            try:
                if len(data) < 9:
                    raise EOFError(f"Truncated section_blocks_update payload: {len(data)} < 9 bytes")
                packed_sec = struct.unpack_from(">Q", data, 0)[0]
                sx, sy, sz = unpack_section_pos(packed_sec)
                count, pos = decode_varint_from_buf(data, 8)
                if count < 0:
                    raise ValueError(f"Negative section_blocks_update count: {count}")
                decoded_updates: list[tuple[str, int]] = []
                for _ in range(count):
                    entry, pos = decode_varlong_from_buf(data, pos)
                    if entry < 0:
                        raise ValueError(f"Negative section_blocks_update entry: {entry}")
                    local_pos = entry & 0xFFF
                    sid = entry >> 12
                    lx = (local_pos >> 8) & 0xF
                    lz = (local_pos >> 4) & 0xF
                    ly = local_pos & 0xF
                    x = (sx << 4) + lx
                    y = (sy << 4) + ly
                    z = (sz << 4) + lz
                    decoded_updates.append((f"{x},{y},{z}", sid))
                for pos_k, sid in decoded_updates:
                    self.block_updates[pos_k] = sid
            except Exception as exc:
                self._record_decode_error(pid, "section_blocks_update", exc, len(data))
        elif pid == 0x2E:  # LevelChunkWithLight (46)
            self.chunks_received += 1
        elif pid == 0x01:  # AddEntity (1)
            try:
                eid, pos = decode_varint_from_buf(data, 0)
                if pos + 16 > len(data):
                    raise EOFError(f"Truncated add_entity UUID: {len(data) - pos} < 16 bytes")
                pos += 16  # uuid
                etype, pos = decode_varint_from_buf(data, pos)
                x, y, z = struct.unpack_from(">ddd", data, pos)
                self.entities[str(eid)] = {
                    "type": etype,
                    "pos": [round(x, 2), round(y, 2), round(z, 2)],
                }
                if eid != self.player_eid and etype != _JAVA_ENTITY_TYPE_PLAYER:
                    self.live_entity_ids.add(eid)
            except Exception as exc:
                self._record_decode_error(pid, "add_entity", exc, len(data))
        elif pid == CB_PLAY_REMOVE_ENTITIES:  # RemoveEntities (78)
            try:
                count, pos = decode_varint_from_buf(data, 0)
                if count < 0:
                    raise ValueError(f"Negative remove_entities count: {count}")
                eids: list[int] = []
                for _ in range(count):
                    eid, pos = decode_varint_from_buf(data, pos)
                    eids.append(eid)
                for eid in eids:
                    self.live_entity_ids.discard(eid)
                    self.entities.pop(str(eid), None)
            except Exception as exc:
                self._record_decode_error(pid, "remove_entities", exc, len(data))
        elif pid == 0x6A:  # SetHealth (106)
            try:
                if len(data) < 5:
                    raise EOFError(f"Truncated set_health payload: {len(data)} < 5 bytes")
                hp = struct.unpack_from(">f", data, 0)[0]
                food, pos = decode_varint_from_buf(data, 4)
                if pos + 4 > len(data):
                    raise EOFError(f"Truncated set_health saturation: {len(data) - pos} < 4 bytes")
                sat = struct.unpack_from(">f", data, pos)[0]
                self.health = round(hp, 2)
                self.food = food
                self.saturation = round(sat, 2)
            except Exception as exc:
                self._record_decode_error(pid, "set_health", exc, len(data))
        elif pid == 0x69:  # SetExperience (105)
            try:
                if len(data) < 6:
                    raise EOFError(f"Truncated set_experience payload: {len(data)} < 6 bytes")
                prog = struct.unpack_from(">f", data, 0)[0]
                lvl, pos = decode_varint_from_buf(data, 4)
                tot, _ = decode_varint_from_buf(data, pos)
                self.xp_progress = round(prog, 3)
                self.xp_level = lvl
                self.xp_total = tot
            except Exception as exc:
                self._record_decode_error(pid, "set_experience", exc, len(data))
        elif pid == 0x3C:  # OpenScreen (60)
            try:
                wid, pos = decode_varint_from_buf(data, 0)
                wtype, _ = decode_varint_from_buf(data, pos)
                if wid < 0 or wtype < 0:
                    raise ValueError(f"Invalid open_screen header: window_id={wid}, type={wtype}")
                entry = {"window_id": wid, "type": wtype}
                self.open_windows.append(entry)
                active = getattr(self, "active_windows", None)
                if isinstance(active, dict):
                    active[str(wid)] = dict(entry)
            except Exception as exc:
                self._record_decode_error(pid, "open_screen", exc, len(data))
        elif pid == CB_PLAY_CONTAINER_CLOSE:  # ContainerClose (17 / 0x11)
            try:
                if not data:
                    raise EOFError("Truncated container_close payload: 0 bytes")
                wid, pos = decode_varint_from_buf(data, 0)
                if wid < 0:
                    raise ValueError(f"Negative container_close window_id: {wid}")
                if pos != len(data):
                    raise ValueError(
                        f"Unexpected trailing bytes in container_close: {len(data) - pos}"
                    )
                closed = getattr(self, "closed_windows", None)
                if isinstance(closed, list):
                    closed.append(wid)
                else:
                    self.closed_windows = [wid]
                active = getattr(self, "active_windows", None)
                if isinstance(active, dict):
                    active.pop(str(wid), None)
            except Exception as exc:
                self._record_decode_error(pid, "container_close", exc, len(data))
        elif pid == 0x12:  # ContainerSetContent (18)
            try:
                wid, pos = decode_varint_from_buf(data, 0)
                _state, pos = decode_varint_from_buf(data, pos)
                count, _ = decode_varint_from_buf(data, pos)
                if wid < 0 or count < 0:
                    raise ValueError(
                        f"Invalid container_set_content header: window_id={wid}, count={count}"
                    )
                self.containers[str(wid)] = count
            except Exception as exc:
                self._record_decode_error(pid, "container_set_content", exc, len(data))
        elif pid == 0x7C:  # SystemChat (124 = 0x7C in Protocol 777)
            try:
                text = _decode_network_nbt_text(data)
                if text:
                    self.chat_messages.append(text)
            except Exception as exc:
                self._record_decode_error(pid, "system_chat", exc, len(data))
        elif pid == CB_PLAY_TICKING_STATE:  # TickingState (130 / 0x82)
            try:
                self.tick_rate, self.tick_frozen = decode_ticking_state_packet(data)
            except Exception as exc:
                self._record_decode_error(pid, "ticking_state", exc, len(data))
        elif pid == CB_PLAY_TICKING_STEP:  # TickingStep (131 / 0x83)
            try:
                step_ticks = decode_ticking_step_packet(data)
                self.tick_step_remaining = step_ticks
                self.tick_step_events.append(step_ticks)
            except Exception as exc:
                self._record_decode_error(pid, "ticking_step", exc, len(data))

    def move_to(self, x: float, y: float, z: float, on_ground: bool = True):
        # SB MovePlayerPos (30 = 0x1E in 777)
        flags = 1 if on_ground else 0
        self.send_packet(0x1E, struct.pack(">dddB", x, y, z, flags))
        # 26.3 rejects a second position update before ClientTickEnd.
        self.send_packet(0x0D)  # minecraft:client_tick_end (13)
        self.pos = [round(x, 3), round(y, 3), round(z, 3)]

    def select_hotbar_slot(self, slot: int):
        # SB SetCarriedItem (54 = 0x36 in 777)
        self.send_packet(0x36, struct.pack(">h", slot & 0xFF))

    def dig_block(self, x: int, y: int, z: int, status: int = 0, face: int = 1, seq: int = 1):
        # SB PlayerAction (41 = 0x29 in 777)
        payload = encode_varint(status) + pack_block_pos(x, y, z) + struct.pack(">b", face) + encode_varint(seq)
        self.send_packet(0x29, payload)

    def place_or_interact(self, x: int, y: int, z: int, face: int = 1, hand: int = 0, seq: int = 1):
        # SB UseItemOn (66 = 0x42 in 777)
        payload = (
            encode_varint(hand)
            + pack_block_pos(x, y, z)
            + encode_varint(face)
            + struct.pack(">fffBB", 0.5, 0.5, 0.5, 0, 0)
            + encode_varint(seq)
        )
        self.send_packet(0x42, payload)

    def attack_entity(self, entity_id: int, sneaking: bool = False):
        # SB Attack (1 = 0x01 in 777): entityId(VarInt)
        self.send_packet(0x01, encode_varint(entity_id))

    def container_click(self, window_id: int, slot: int, button: int = 0, mode: int = 0, state_id: int = 0):
        # SB ContainerClick (18 = 0x12 in 777)
        payload = (
            encode_varint(window_id)
            + encode_varint(state_id)
            + struct.pack(">hB", slot, button & 0xFF)
            + encode_varint(mode)
            + encode_varint(0)  # changed slots = 0
            + bytes([0])        # carried item = empty
        )
        self.send_packet(0x12, payload)

    def send_command(self, cmd: str):
        # SB ChatCommand (7 = 0x07 in 777)
        self.send_packet(0x07, encode_string(cmd.lstrip("/")))

    def snapshot(self) -> dict:
        snap = {
            "edition": "java",
            "protocol": JAVA_PROTOCOL,
            "version": JAVA_VERSION,
            "logged_in": self.state == "play",
            "disconnected_reason": self.disconnected_reason,
            "pos": self.pos,
            "health": self.health,
            "food": self.food,
            "saturation": self.saturation,
            "xp_level": self.xp_level,
            "xp_progress": self.xp_progress,
            "xp_total": self.xp_total,
            "chunks_received_gt0": self.chunks_received > 0,
            "block_updates": self.block_updates,
            "entities": self.entities,
            "open_windows": self.open_windows,
            "active_windows": dict(getattr(self, "active_windows", {})),
            "closed_windows": list(getattr(self, "closed_windows", [])),
            "containers": self.containers,
            "chat_messages": self.chat_messages,
            "decode_errors": list(getattr(self, "decode_errors", [])),
        }
        if self.capture_raw:
            snap["complete"] = self.state == "play"
            snap["player_eid"] = self.player_eid
            snap["raw_packets"] = self.raw_packets
        return snap


def _wait_for_tcp_port(host: str, port: int, timeout: float = 30.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.5):
                return True
        except OSError:
            time.sleep(0.2)
    return False


def run_scenario_on_port(
    port: int,
    scenario: dict,
    host: str = "127.0.0.1",
    oracle: JavaOracleServer | None = None,
    oracle_step_ticks: int = 0,
    capture_raw: bool = False,
    command_delay: float = DEFAULT_COMMAND_DELAY_SEC,
    burst_size: int = DEFAULT_BURST_SIZE,
    burst_cooldown: float = DEFAULT_BURST_COOLDOWN_SEC,
    connect_retries: int = DEFAULT_CONNECT_RETRIES,
    tick_lockstep: bool = False,
    tick_lockstep_ticks: int = DEFAULT_LOCKSTEP_ACTION_TICKS,
) -> dict:
    username = scenario.get("username", "DiffBot")
    attempts = max(1, int(connect_retries))
    bot: Java263Bot | None = None
    last_login_err: str | None = None
    for attempt in range(attempts):
        candidate_bot: Java263Bot | None = None
        try:
            candidate_bot = Java263Bot(
                host,
                port,
                username=username,
                capture_raw=capture_raw,
                connect_retries=connect_retries,
            )
            if candidate_bot.login():
                bot = candidate_bot
                break
            last_login_err = candidate_bot.disconnected_reason or "login returned False"
            candidate_bot.close()
            if attempt + 1 >= attempts:
                return {"ok": False, "error": f"Login failed: {last_login_err}", "snapshot": candidate_bot.snapshot()}
        except (EOFError, OSError) as exc:
            if candidate_bot is not None:
                candidate_bot.close()
            last_login_err = str(exc)
            if not _is_transient_socket_error(exc) and not isinstance(exc, EOFError):
                raise
            if attempt + 1 >= attempts:
                return {"ok": False, "error": f"Connect/login failed after {attempts} attempts: {last_login_err}", "snapshot": {"logged_in": False, "disconnected_reason": last_login_err}}
        time.sleep(min(1.5, DEFAULT_CONNECT_BACKOFF_SEC * (attempt + 1)))

    assert bot is not None
    lockstep: TickLockstepDriver | None = (
        TickLockstepDriver(
            bot,
            oracle=oracle,
            action_ticks=max(1, int(tick_lockstep_ticks)),
        )
        if tick_lockstep
        else None
    )

    def _advance(seconds: float = 0.25, explicit_ticks: int | None = None):
        if bot.state != "play":
            return
        if lockstep is not None:
            ticks = explicit_ticks if explicit_ticks is not None else lockstep.action_ticks
            if ticks > 0:
                lockstep.step(ticks)
            return
        if oracle is not None and (oracle_step_ticks > 0 or explicit_ticks is not None):
            ticks = explicit_ticks if explicit_ticks is not None else max(1, oracle_step_ticks)
            if ticks > 0:
                oracle.tick_step(ticks)
            bot.pump(0.15)
        else:
            bot.pump(seconds)

    try:
        if oracle is not None:
            try:
                oracle.send_command(f"op {bot.username}")
            except Exception:
                pass
            if lockstep is None and oracle_step_ticks > 0:
                if not oracle.frozen:
                    oracle.tick_freeze()
                oracle.tick_step(max(2, oracle_step_ticks))
        if lockstep is not None:
            lockstep.freeze()
            lockstep.step(max(2, lockstep.action_ticks))
        else:
            bot.pump(0.8)
        seq = 1
        cmd_burst_count = 0
        for step in scenario.get("steps", []):
            if bot.state != "play":
                break
            act = step["action"]
            step_ticks = int(step["ticks"]) if "ticks" in step else None
            try:
                if act == "wait":
                    cmd_burst_count = 0
                    wait_sec = float(step.get("seconds", 0.25))
                    if lockstep is not None:
                        ticks = compute_step_ticks(step, lockstep.action_ticks)
                        _advance(wait_sec, explicit_ticks=ticks)
                    elif oracle is not None and oracle_step_ticks > 0:
                        ticks = step_ticks if step_ticks is not None else max(oracle_step_ticks, round(wait_sec * 20))
                        _advance(wait_sec, explicit_ticks=ticks)
                    else:
                        bot.pump(wait_sec)
                elif act == "tick_step":
                    cmd_burst_count = 0
                    if lockstep is not None:
                        ticks = compute_step_ticks(step, lockstep.action_ticks)
                        lockstep.step(ticks)
                    else:
                        ticks = step_ticks if step_ticks is not None else max(1, oracle_step_ticks or 1)
                        if oracle is not None:
                            oracle.tick_step(ticks)
                            bot.pump(0.15)
                        else:
                            bot.pump(ticks * 0.05)
                elif act == "move":
                    cmd_burst_count = 0
                    bot.move_to(step["x"], step["y"], step["z"], step.get("on_ground", True))
                    _advance(0.15, explicit_ticks=step_ticks)
                elif act == "slot":
                    bot.select_hotbar_slot(int(step.get("slot", 0)))
                    _advance(0.05, explicit_ticks=step_ticks)
                elif act == "dig":
                    cmd_burst_count = 0
                    bot.dig_block(step["x"], step["y"], step["z"], status=0, face=step.get("face", 1), seq=seq)
                    seq += 1
                    bot.dig_block(step["x"], step["y"], step["z"], status=2, face=step.get("face", 1), seq=seq)
                    seq += 1
                    _advance(0.25, explicit_ticks=step_ticks)
                elif act in ("interact", "place"):
                    cmd_burst_count = 0
                    if "slot" in step:
                        bot.select_hotbar_slot(int(step["slot"]))
                    bot.place_or_interact(step["x"], step["y"], step["z"], face=step.get("face", 1), seq=seq)
                    seq += 1
                    _advance(0.25, explicit_ticks=step_ticks)
                elif act == "attack":
                    cmd_burst_count = 0
                    eid = int(step.get("entity_id", 0))
                    if eid == 0:
                        if bot.live_entity_ids:
                            eid = sorted(bot.live_entity_ids)[0]
                        elif bot.entities:
                            eid = int(next(iter(bot.entities.keys())))
                    if eid > 0:
                        bot.attack_entity(eid)
                    _advance(0.25, explicit_ticks=step_ticks)
                elif act == "container_click":
                    cmd_burst_count = 0
                    bot.container_click(
                        int(step.get("window_id", 1)),
                        int(step.get("slot", 0)),
                        button=int(step.get("button", 0)),
                        mode=int(step.get("mode", 0)),
                    )
                    _advance(0.2, explicit_ticks=step_ticks)
                elif act == "command":
                    if cmd_burst_count > 0:
                        bot.drain()
                        if lockstep is None and command_delay > 0:
                            time.sleep(command_delay)
                    bot.send_command(step["cmd"])
                    cmd_burst_count += 1
                    _advance(0.25, explicit_ticks=step_ticks)
                    if lockstep is None and burst_size > 0 and cmd_burst_count % burst_size == 0 and bot.state == "play":
                        if burst_cooldown > 0:
                            bot.pump(burst_cooldown)
                        else:
                            bot.drain()
            except (EOFError, OSError) as exc:
                if _is_transient_socket_error(exc) or isinstance(exc, EOFError):
                    if bot.disconnected_reason is None:
                        bot.disconnected_reason = f"Socket error during {act}: {exc}"
                    bot.state = "disconnected"
                    break
                raise
        if bot.state == "play":
            if lockstep is not None:
                lockstep.step(max(2, lockstep.action_ticks))
            else:
                _advance(0.3)
        res = {"ok": bot.state == "play", "snapshot": bot.snapshot()}
        if lockstep is not None:
            lockstep.unfreeze()
            res["lockstep"] = lockstep.summary()
        if bot.state != "play":
            res["error"] = bot.disconnected_reason or "Disconnected during scenario"
        return res
    finally:
        if lockstep is not None and lockstep.frozen:
            lockstep.unfreeze()
        bot.close()


def _parse_abs_coord(tok: str) -> int | None:
    """Parse an absolute numeric coordinate token (ignoring relative ~ / ^ coordinates)."""
    if not tok or tok[0] in ("~", "^"):
        return None
    try:
        return int(float(tok))
    except ValueError:
        return None


def compute_scenario_bounds(
    scenario: dict,
    pad: int = 8,
) -> tuple[int, int, int, int, int, int] | None:
    """Compute an axis-aligned (min_x, min_y, min_z, max_x, max_y, max_z) box for a scenario.

    Honors an explicit 6-element `scenario["bounds"]` list when present; otherwise derives
    the padded bounding box from all absolute block/position coordinates referenced in
    scenario steps and commands. Returns None if no coordinates are found.
    """
    explicit = scenario.get("bounds")
    if isinstance(explicit, (list, tuple)) and len(explicit) == 6:
        x0, y0, z0, x1, y1, z1 = (int(v) for v in explicit)
        return (min(x0, x1), min(y0, y1), min(z0, z1), max(x0, x1), max(y0, y1), max(z0, z1))
    if isinstance(explicit, dict) and isinstance(explicit.get("min"), (list, tuple)) and isinstance(explicit.get("max"), (list, tuple)):
        mn, mx = explicit["min"], explicit["max"]
        if len(mn) == 3 and len(mx) == 3:
            x0, y0, z0 = (int(v) for v in mn)
            x1, y1, z1 = (int(v) for v in mx)
            return (min(x0, x1), min(y0, y1), min(z0, z1), max(x0, x1), max(y0, y1), max(z0, z1))

    xs: list[int] = []
    ys: list[int] = []
    zs: list[int] = []

    def _add(x: int | None, y: int | None, z: int | None) -> None:
        if x is not None and y is not None and z is not None:
            xs.append(x)
            ys.append(y)
            zs.append(z)

    for step in scenario.get("steps", []):
        if "x" in step and "y" in step and "z" in step:
            try:
                _add(int(float(step["x"])), int(float(step["y"])), int(float(step["z"])))
            except (TypeError, ValueError):
                pass
        cmd = str(step.get("cmd", "")).strip()
        if not cmd:
            continue
        if cmd.startswith("/"):
            cmd = cmd[1:].strip()
        parts = cmd.split()
        if not parts:
            continue
        head = parts[0].lower()
        if head == "setblock" and len(parts) >= 4:
            _add(_parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]))
        elif head == "fill" and len(parts) >= 7:
            _add(_parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]))
            _add(_parse_abs_coord(parts[4]), _parse_abs_coord(parts[5]), _parse_abs_coord(parts[6]))
        elif head == "clone" and len(parts) >= 10:
            _add(_parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]))
            _add(_parse_abs_coord(parts[4]), _parse_abs_coord(parts[5]), _parse_abs_coord(parts[6]))
            _add(_parse_abs_coord(parts[7]), _parse_abs_coord(parts[8]), _parse_abs_coord(parts[9]))
        elif head == "summon" and len(parts) >= 5:
            _add(_parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]), _parse_abs_coord(parts[4]))
        elif head in ("tp", "teleport"):
            if len(parts) >= 5 and _parse_abs_coord(parts[1]) is None:
                _add(_parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]), _parse_abs_coord(parts[4]))
            elif len(parts) >= 4:
                _add(_parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]))

    if not xs:
        return None
    p = max(0, int(pad))
    return (min(xs) - p, min(ys) - p, min(zs) - p, max(xs) + p, max(ys) + p, max(zs) + p)


def _pos_in_bounds(pos_k: str, bounds: tuple[int, int, int, int, int, int]) -> bool:
    parts = pos_k.split(",")
    if len(parts) != 3:
        return True
    try:
        x, y, z = int(parts[0]), int(parts[1]), int(parts[2])
    except ValueError:
        return True
    min_x, min_y, min_z, max_x, max_y, max_z = bounds
    return min_x <= x <= max_x and min_y <= y <= max_y and min_z <= z <= max_z


def _canonicalize_entities(entities: object) -> list:
    """Normalize entity maps/lists for deterministic comparison without session EID drift."""
    if isinstance(entities, dict):
        items = list(entities.values())
    elif isinstance(entities, list):
        items = list(entities)
    else:
        return []
    session_keys = {"eid", "entity_id", "runtime_id", "unique_id", "uuid"}
    norm: list = []
    for item in items:
        if isinstance(item, dict):
            clean = {k: v for k, v in item.items() if k not in session_keys}
            pos = clean.get("pos")
            if isinstance(pos, (list, tuple)) and len(pos) == 3:
                try:
                    clean["pos"] = [round(float(c), 2) for c in pos]
                except (TypeError, ValueError):
                    pass
            norm.append(clean)
        else:
            norm.append(item)
    norm.sort(key=lambda x: json.dumps(x, sort_keys=True, default=str))
    return norm


def _values_equal_float_tolerant(a: object, b: object, tol: float = 1e-4) -> bool:
    if isinstance(a, (int, float)) and not isinstance(a, bool) and isinstance(b, (int, float)) and not isinstance(b, bool):
        return abs(float(a) - float(b)) <= tol
    return a == b


def diff_snapshots(
    reference: dict,
    candidate: dict,
    cross_edition: bool = False,
    scenario_bounds: tuple[int, int, int, int, int, int] | None = None,
) -> list[dict]:
    diffs = []
    if reference.get("ok") is False:
        diffs.append({
            "field": "reference.ok",
            "reference": False,
            "candidate": candidate.get("ok"),
            "error": reference.get("error"),
        })
    if candidate.get("ok") is False:
        diffs.append({
            "field": "candidate.ok",
            "reference": reference.get("ok"),
            "candidate": False,
            "error": candidate.get("error"),
        })
    vs = reference.get("snapshot", {})
    ls = candidate.get("snapshot", {})
    if vs.get("logged_in") is False and ls.get("logged_in") is False:
        diffs.append({
            "field": "logged_in",
            "reference": False,
            "candidate": False,
            "reason": "mutual_login_failure",
        })
    v_disc = vs.get("disconnected_reason")
    l_disc = ls.get("disconnected_reason")
    if v_disc != l_disc:
        diffs.append({"field": "disconnected_reason", "reference": v_disc, "candidate": l_disc})
    elif v_disc:
        diffs.append({
            "field": "disconnected_reason",
            "reference": v_disc,
            "candidate": l_disc,
            "reason": "mutual_disconnect",
        })
    v_dec_err = vs.get("decode_errors") or []
    l_dec_err = ls.get("decode_errors") or []
    if v_dec_err or l_dec_err:
        diffs.append({
            "field": "decode_errors",
            "reference": v_dec_err,
            "candidate": l_dec_err,
            "reason": "mutual_decode_errors" if (v_dec_err and l_dec_err) else "decode_errors",
        })
    keys = ("logged_in", "health", "food", "chunks_received_gt0") if cross_edition else (
        "logged_in", "health", "food", "xp_level", "chunks_received_gt0"
    )
    for key in keys:
        if vs.get(key) != ls.get(key):
            diffs.append({"field": key, "reference": vs.get(key), "candidate": ls.get(key)})
    if "saturation" in vs or "saturation" in ls:
        if not _values_equal_float_tolerant(vs.get("saturation"), ls.get("saturation")):
            diffs.append({"field": "saturation", "reference": vs.get("saturation"), "candidate": ls.get("saturation")})
    if not cross_edition and ("xp_total" in vs or "xp_total" in ls):
        if vs.get("xp_total") != ls.get("xp_total"):
            diffs.append({"field": "xp_total", "reference": vs.get("xp_total"), "candidate": ls.get("xp_total")})
    # Compare block updates (keys in cross-edition mode since Bedrock uses runtime IDs)
    vb = vs.get("block_updates", {})
    lb = ls.get("block_updates", {})
    for pos_k in sorted(set(vb.keys()) | set(lb.keys())):
        if scenario_bounds is not None and not _pos_in_bounds(pos_k, scenario_bounds):
            continue
        if cross_edition:
            if (pos_k in vb) != (pos_k in lb):
                diffs.append({"field": f"block[{pos_k}]", "reference": vb.get(pos_k), "candidate": lb.get(pos_k)})
        else:
            if vb.get(pos_k) != lb.get(pos_k):
                diffs.append({"field": f"block[{pos_k}]", "reference": vb.get(pos_k), "candidate": lb.get(pos_k)})
    if "entities" in vs or "entities" in ls:
        v_ent = _canonicalize_entities(vs.get("entities", {}))
        l_ent = _canonicalize_entities(ls.get("entities", {}))
        if cross_edition:
            if len(v_ent) != len(l_ent):
                diffs.append({"field": "entities", "reference": len(v_ent), "candidate": len(l_ent)})
        elif v_ent != l_ent:
            diffs.append({"field": "entities", "reference": v_ent, "candidate": l_ent})
    v_win = vs.get("open_windows", [])
    l_win = ls.get("open_windows", [])
    if cross_edition:
        if len(v_win) != len(l_win):
            diffs.append({"field": "open_windows", "reference": v_win, "candidate": l_win})
    else:
        v_types = [w.get("type") if isinstance(w, dict) else w for w in v_win]
        l_types = [w.get("type") if isinstance(w, dict) else w for w in l_win]
        if v_types != l_types:
            diffs.append({"field": "open_windows", "reference": v_win, "candidate": l_win})
    if not cross_edition and ("active_windows" in vs or "active_windows" in ls):
        v_active = vs.get("active_windows", {})
        l_active = ls.get("active_windows", {})
        if v_active != l_active:
            diffs.append({"field": "active_windows", "reference": v_active, "candidate": l_active})
    if not cross_edition and ("closed_windows" in vs or "closed_windows" in ls):
        v_closed = vs.get("closed_windows", [])
        l_closed = ls.get("closed_windows", [])
        if v_closed != l_closed:
            diffs.append({"field": "closed_windows", "reference": v_closed, "candidate": l_closed})
    if "containers" in vs or "containers" in ls:
        v_cont = vs.get("containers", {})
        l_cont = ls.get("containers", {})
        if cross_edition:
            v_vals = sorted(v_cont.values()) if isinstance(v_cont, dict) else v_cont
            l_vals = sorted(l_cont.values()) if isinstance(l_cont, dict) else l_cont
            if v_vals != l_vals:
                diffs.append({"field": "containers", "reference": v_cont, "candidate": l_cont})
        elif v_cont != l_cont:
            diffs.append({"field": "containers", "reference": v_cont, "candidate": l_cont})
    if "chat_messages" in vs or "chat_messages" in ls:
        v_chat = vs.get("chat_messages", [])
        l_chat = ls.get("chat_messages", [])
        if v_chat != l_chat:
            diffs.append({"field": "chat_messages", "reference": v_chat, "candidate": l_chat})
    return diffs


def diff_raw_packets_normalized(reference: dict, candidate: dict) -> list[dict]:
    """Compare captured raw play packets after `difftest_core` whitelist-only session normalization."""
    ref_raw = reference.get("snapshot", {}).get("raw_packets")
    cand_raw = candidate.get("snapshot", {}).get("raw_packets")
    if not isinstance(ref_raw, list) or not isinstance(cand_raw, list):
        return []
    ref_norm = difftest_core.normalize_raw_packets(ref_raw)
    cand_norm = difftest_core.normalize_raw_packets(cand_raw)
    return [
        {"path": d.path, "kind": d.kind, "expected": d.expected, "actual": d.actual}
        for d in difftest_core.diff_traces(ref_norm, cand_norm, normalize=True)
    ]


_FALLING_BLOCK_IDS = frozenset({
    "sand",
    "red_sand",
    "suspicious_sand",
    "gravel",
    "suspicious_gravel",
    "anvil",
    "chipped_anvil",
    "damaged_anvil",
    "dragon_egg",
    "pointed_dripstone",
    "scaffolding",
})


def _extract_block_base_id(token: str) -> str:
    raw = token.strip().lower()
    for sep in ("[", "{"):
        idx = raw.find(sep)
        if idx != -1:
            raw = raw[:idx]
    if raw.startswith("minecraft:"):
        raw = raw[len("minecraft:"):]
    return raw


def _is_falling_block_token(token: str) -> bool:
    base = _extract_block_base_id(token)
    return base in _FALLING_BLOCK_IDS or base.endswith("_concrete_powder")


def _extract_prev_scenario_falling_columns(
    prev_scenario: dict | None,
) -> list[tuple[int, int, int, int, int]]:
    """Return `(x0, x1, z0, z1, y_hi)` columns for gravity blocks placed at `y >= -60`."""
    if not prev_scenario or isinstance(prev_scenario.get("teardown"), list) and prev_scenario.get("teardown"):
        return []
    cols: list[tuple[int, int, int, int, int]] = []
    for step in prev_scenario.get("steps", []):
        cmd = str(step.get("cmd", "")).strip()
        if not cmd:
            continue
        if cmd.startswith("/"):
            cmd = cmd[1:].strip()
        parts = cmd.split()
        if not parts:
            continue
        head = parts[0].lower()
        if head == "setblock" and len(parts) >= 5 and _is_falling_block_token(parts[4]):
            x, y, z = _parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3])
            if x is not None and y is not None and z is not None and y >= -60:
                cols.append((x, x, z, z, y))
        elif head == "fill" and len(parts) >= 8 and _is_falling_block_token(parts[7]):
            x0, y0, z0 = _parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3])
            x1, y1, z1 = _parse_abs_coord(parts[4]), _parse_abs_coord(parts[5]), _parse_abs_coord(parts[6])
            if None not in (x0, y0, z0, x1, y1, z1) and max(y0, y1) >= -60:
                cols.append((min(x0, x1), max(x0, x1), min(z0, z1), max(z0, z1), max(y0, y1)))
        elif head == "summon" and len(parts) >= 5 and _extract_block_base_id(parts[1]) == "falling_block":
            x, y, z = _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3]), _parse_abs_coord(parts[4])
            if x is not None and y is not None and z is not None and y >= -60:
                cols.append((x, x, z, z, y))
    return cols


def _build_prev_scenario_block_cleanup_commands(
    prev_scenario: dict | None,
    *,
    is_flat: bool = True,
) -> list[str]:
    """Build deterministic `/fill ... minecraft:air` cleanup commands for blocks/fluids placed by `prev_scenario`.

    Honors an explicit `prev_scenario["teardown"]` command list when present; otherwise derives
    padded `/fill ... minecraft:air` commands from `setblock`/`fill`/`clone` steps (plus gravity-block
    landing columns down to the superflat surface `y=-60` when `is_flat` is True). Executed identically
    on BOTH Vanilla and LivingWorld between sequential scripted scenarios without masking any behavior
    inside the scenario itself.
    """
    if not prev_scenario:
        return []
    explicit_teardown = prev_scenario.get("teardown")
    if isinstance(explicit_teardown, list):
        teardown_cmds: list[str] = []
        for item in explicit_teardown:
            raw = str(item.get("cmd", "") if isinstance(item, dict) else item).strip()
            if raw.startswith("/"):
                raw = raw[1:].strip()
            if raw:
                teardown_cmds.append(raw)
        if teardown_cmds:
            return teardown_cmds
    xs: list[int] = []
    ys: list[int] = []
    zs: list[int] = []
    has_fluid = False
    _FACE_OFFSETS = {
        0: (0, -1, 0),
        1: (0, 1, 0),
        2: (0, 0, -1),
        3: (0, 0, 1),
        4: (-1, 0, 0),
        5: (1, 0, 0),
    }
    for step in prev_scenario.get("steps", []):
        act = str(step.get("action", "")).strip().lower()
        if act in ("place", "dig", "interact"):
            sx, sy, sz = step.get("x"), step.get("y"), step.get("z")
            if isinstance(sx, int) and isinstance(sy, int) and isinstance(sz, int):
                xs.append(sx)
                ys.append(sy)
                zs.append(sz)
                if act in ("place", "interact"):
                    dx, dy, dz = _FACE_OFFSETS.get(int(step.get("face", 1)), (0, 1, 0))
                    xs.append(sx + dx)
                    ys.append(sy + dy)
                    zs.append(sz + dz)
        cmd = str(step.get("cmd", "")).strip()
        if not cmd:
            continue
        if cmd.startswith("/"):
            cmd = cmd[1:].strip()
        parts = cmd.split()
        if not parts:
            continue
        head = parts[0].lower()
        lower_cmd = cmd.lower()
        if "water" in lower_cmd or "lava" in lower_cmd:
            has_fluid = True
        if head == "setblock" and len(parts) >= 4:
            x, y, z = _parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3])
            if x is not None and y is not None and z is not None:
                xs.append(x)
                ys.append(y)
                zs.append(z)
        elif head == "fill" and len(parts) >= 7:
            x0, y0, z0 = _parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3])
            x1, y1, z1 = _parse_abs_coord(parts[4]), _parse_abs_coord(parts[5]), _parse_abs_coord(parts[6])
            if None not in (x0, y0, z0, x1, y1, z1):
                xs.extend([x0, x1])
                ys.extend([y0, y1])
                zs.extend([z0, z1])
        elif head == "clone" and len(parts) >= 10:
            x0, y0, z0 = _parse_abs_coord(parts[1]), _parse_abs_coord(parts[2]), _parse_abs_coord(parts[3])
            x1, y1, z1 = _parse_abs_coord(parts[4]), _parse_abs_coord(parts[5]), _parse_abs_coord(parts[6])
            dx, dy, dz = _parse_abs_coord(parts[7]), _parse_abs_coord(parts[8]), _parse_abs_coord(parts[9])
            if None not in (x0, y0, z0, x1, y1, z1, dx, dy, dz):
                sx, sy, sz = abs(x1 - x0), abs(y1 - y0), abs(z1 - z0)
                xs.extend([dx, dx + sx])
                ys.extend([dy, dy + sy])
                zs.extend([dz, dz + sz])
    falling_cols = _extract_prev_scenario_falling_columns(prev_scenario) if is_flat else []
    if not xs and not falling_cols:
        return []
    cmds: list[str] = []
    seen_cmds: set[str] = set()
    main_box: tuple[int, int, int, int, int] | None = None
    if xs:
        pad_xz = 8 if has_fluid else 1
        min_x, max_x = min(xs) - pad_xz, max(xs) + pad_xz
        min_z, max_z = min(zs) - pad_xz, max(zs) + pad_xz
        min_y = max(-59, min(ys) - (32 if has_fluid else 1))
        max_y = min(319, max(ys) + 1)
        main_box = (min_x, max_x, min_z, max_z, min_y)
        # Chunk vertically so every /fill stays well under Vanilla's 32,768-block limit.
        area = max(1, (max_x - min_x + 1) * (max_z - min_z + 1))
        max_dy = max(1, min(32, 16384 // area))
        y_cur = max_y
        while y_cur >= min_y:
            y_lo = max(min_y, y_cur - max_dy + 1)
            c = f"fill {min_x} {y_lo} {min_z} {max_x} {y_cur} {max_z} minecraft:air"
            if c not in seen_cmds:
                seen_cmds.add(c)
                cmds.append(c)
            y_cur = y_lo - 1
    for fx0, fx1, fz0, fz1, fy_hi in falling_cols:
        top_y = min(319, fy_hi)
        if main_box is not None:
            mx0, mx1, mz0, mz1, m_min_y = main_box
            if mx0 <= fx0 and fx1 <= mx1 and mz0 <= fz0 and fz1 <= mz1:
                top_y = min(top_y, m_min_y - 1)
        if top_y < -59:
            continue
        f_area = max(1, (fx1 - fx0 + 1) * (fz1 - fz0 + 1))
        f_max_dy = max(1, min(128, 16384 // f_area))
        y_cur = top_y
        while y_cur >= -59:
            y_lo = max(-59, y_cur - f_max_dy + 1)
            c = f"fill {fx0} {y_lo} {fz0} {fx1} {y_cur} {fz1} minecraft:air"
            if c not in seen_cmds:
                seen_cmds.add(c)
                cmds.append(c)
            y_cur = y_lo - 1
    return cmds


def check_expectations(scenario: dict, result: dict) -> list[dict]:
    failures = []
    expect = scenario.get("expect", {})
    snap = result.get("snapshot", {})
    if result.get("ok") is False:
        failures.append({
            "field": "ok",
            "expected": True,
            "actual": False,
            "error": result.get("error"),
        })
    if expect.get("logged_in") is True and not snap.get("logged_in"):
        failures.append({"field": "logged_in", "expected": True, "actual": snap.get("logged_in")})
    elif expect.get("logged_in") is not False and snap.get("logged_in") is False:
        failures.append({"field": "logged_in", "expected": True, "actual": False})
    if snap.get("disconnected_reason") and expect.get("allow_disconnect") is not True:
        failures.append({
            "field": "disconnected_reason",
            "expected": None,
            "actual": snap.get("disconnected_reason"),
        })
    dec_errors = snap.get("decode_errors") or []
    if dec_errors:
        failures.append({
            "field": "decode_errors",
            "expected": [],
            "actual": dec_errors,
            "count": len(dec_errors),
        })
    if "min_open_windows" in expect and len(snap.get("open_windows", [])) < int(expect["min_open_windows"]):
        failures.append({
            "field": "open_windows",
            "expected_min": int(expect["min_open_windows"]),
            "actual": len(snap.get("open_windows", [])),
        })
    if "min_block_updates" in expect and len(snap.get("block_updates", {})) < int(expect["min_block_updates"]):
        failures.append({
            "field": "block_updates",
            "expected_min": int(expect["min_block_updates"]),
            "actual": len(snap.get("block_updates", {})),
        })
    return failures


def compute_cli_exit_code(report: dict) -> int:
    """Fail-closed CLI exit code computation for difftest reports.

    Returns 0 ONLY when at least one scenario executed, zero suite/contract/expect/diff
    failures occurred, and no executed server target reported `ok is False`.
    """
    results = report.get("results")
    if not isinstance(results, list) or len(results) == 0:
        return 1
    if report.get("suite_errors"):
        return 1
    if int(report.get("total_diffs", 0)) != 0:
        return 1
    executed = 0
    for entry in results:
        if not isinstance(entry, dict):
            return 1
        if entry.get("skipped"):
            continue
        executed += 1
        for target_key in ("vanilla", "livingworld", "bds", "java", "bedrock"):
            target = entry.get(target_key)
            if isinstance(target, dict):
                if target.get("ok") is False:
                    return 1
                target_snap = target.get("snapshot")
                if isinstance(target_snap, dict) and target_snap.get("decode_errors"):
                    return 1
        for fail_key in (
            "diffs",
            "expect_failures",
            "oracle_expect_failures",
            "bds_expect_failures",
            "oracle_contract_failures",
        ):
            if entry.get(fail_key):
                return 1
    return 0 if executed > 0 else 1


def load_scenarios(scenario_path: str, scenarios_dir: str) -> list[dict]:
    files = []
    if scenarios_dir:
        files = sorted(glob.glob(os.path.join(scenarios_dir, "*.json")))
    elif scenario_path:
        files = [scenario_path]
    loaded = []
    for path in files:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            data = [data]
        for sc in data:
            sc.setdefault("_source", os.path.basename(path))
            loaded.append(sc)
    return loaded


_GAMEMODE_TO_INT = {
    "survival": 0,
    "creative": 1,
    "adventure": 2,
    "spectator": 3,
}


def _prepare_lw_workdir(
    seed: str | int,
    host: str,
    lw_port: int,
    bedrock_port: int,
    level_type: str = "minecraft:flat",
    gamemode: str = "creative",
    extra_ops: list[str] | None = None,
    base_ops: tuple[str, ...] = ("DiffBot", "Steve", "Alex"),
    spawn_mobs: bool = False,
    weather_cycle: bool = False,
) -> str:
    """Create an isolated temp working directory for LivingWorld with ops.txt and config.yml."""
    work_dir = tempfile.mkdtemp(prefix="lw_difftest_")
    cfg_dir = os.path.join(work_dir, "config")
    os.makedirs(cfg_dir, exist_ok=True)

    ops: list[str] = []
    seen: set[str] = set()
    for name in (*base_ops, *(extra_ops or [])):
        clean = str(name).strip()
        if clean and clean.lower() not in seen:
            seen.add(clean.lower())
            ops.append(clean)

    ops_path = os.path.join(cfg_dir, "ops.txt")
    with open(ops_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(ops) + "\n")

    lw_world_type = "superflat" if "flat" in str(level_type).lower() else "overworld"
    gm_int = _GAMEMODE_TO_INT.get(str(gamemode).strip().lower(), 1)
    try:
        seed_int = int(str(seed).strip())
    except ValueError:
        seed_int = 12345

    ops_yaml = "\n".join(f"  - {name}" for name in ops)
    cfg_yml = (
        "serverName: LivingWorld Difftest\n"
        "motd: LivingWorld Difftest\n"
        f"defaultGamemode: {gm_int}\n"
        "ops:\n"
        f"{ops_yaml}\n"
        "world:\n"
        f"  type: {lw_world_type}\n"
        f"  seed: {seed_int}\n"
        "  persistence: true\n"
        "  directory: worlds\n"
        "  difficulty: normal\n"
        f"  spawnMobs: {'true' if spawn_mobs else 'false'}\n"
        "  dayNightCycle: true\n"
        "  alwaysDay: false\n"
        f"  weatherCycle: {'true' if weather_cycle else 'false'}\n"
        "java:\n"
        f"  bind: {host}\n"
        f"  port: {lw_port}\n"
        "  onlineMode: false\n"
        "  maxPlayers: 16\n"
        "  viewDistance: 6\n"
        "  simulationDistance: 6\n"
        "  skinSource: none\n"
        "bedrock:\n"
        f"  bind: {host}\n"
        f"  port: {bedrock_port}\n"
        "  authDisabled: true\n"
        "  maxPlayers: 16\n"
        "  viewDistance: 6\n"
    )
    with open(os.path.join(cfg_dir, "config.yml"), "w", encoding="utf-8", newline="\n") as f:
        f.write(cfg_yml)

    return work_dir


_RANDOM_TICK_OPT_IN_TOKENS = ("crop", "randomtick", "random_tick", "bp4_", "bp5_", "bp6_")
_MOB_SPAWN_OPT_IN_TOKENS = ("mobspawn", "mob_spawn")
_WEATHER_OPT_IN_TOKENS = ("weather", "rain", "thunder", "storm")


def _scenario_uses_random_ticks(scenario: dict) -> bool:
    """Return True if a scenario explicitly opts in to Vanilla random ticks."""
    if scenario.get("allow_random_ticks"):
        return True
    name_and_src = f"{scenario.get('name', '')} {scenario.get('_source', '')}".lower()
    if any(tok in name_and_src for tok in _RANDOM_TICK_OPT_IN_TOKENS):
        return True
    for step in scenario.get("steps", []):
        cmd = str(step.get("cmd", "")).lower()
        if "random_tick_speed" in cmd or "randomtickspeed" in cmd:
            return True
    return False


def _scenario_uses_mob_spawning(scenario: dict) -> bool:
    """Return True if a scenario explicitly opts in to ambient mob spawning."""
    if scenario.get("allow_mob_spawning"):
        return True
    name_and_src = f"{scenario.get('name', '')} {scenario.get('_source', '')}".lower()
    if any(tok in name_and_src for tok in _MOB_SPAWN_OPT_IN_TOKENS):
        return True
    for step in scenario.get("steps", []):
        cmd = " ".join(str(step.get("cmd", "")).lower().split())
        if "gamerule spawn_mobs true" in cmd or "gamerule domobspawning true" in cmd:
            return True
    return False


def _scenario_uses_weather_cycle(scenario: dict) -> bool:
    """Return True only if a scenario explicitly opts in to natural weather cycling."""
    if scenario.get("allow_weather_cycle"):
        return True
    for step in scenario.get("steps", []):
        cmd = " ".join(str(step.get("cmd", "")).lower().split())
        if "gamerule advance_weather true" in cmd or "gamerule doweathercycle true" in cmd:
            return True
    return False


def _scenario_uses_weather(scenario: dict) -> bool:
    """Return True if a scenario explicitly tests weather/rain/thunder."""
    if scenario.get("allow_weather") or _scenario_uses_weather_cycle(scenario):
        return True
    # Match only the scenario name (not _source filename like biomes_weather_world.json)
    # so non-weather scenarios sharing a suite file (e.g. fillbiome_and_locate_biomes) stay isolated.
    name = str(scenario.get("name", "")).lower()
    if any(tok in name for tok in _WEATHER_OPT_IN_TOKENS):
        return True
    for step in scenario.get("steps", []):
        cmd = " ".join(str(step.get("cmd", "")).lower().split())
        if (
            "weather rain" in cmd
            or "weather thunder" in cmd
            or "gamerule advance_weather true" in cmd
            or "gamerule doweathercycle true" in cmd
        ):
            return True
    return False


def _configure_oracle_isolation(oracle: JavaOracleServer, scenarios: list[dict]) -> dict[str, bool]:
    """Apply deterministic Vanilla oracle gamerules and initial entity cleanup (ICR-W8-ADV-01, W9-ISO-01, W11-ISO-WEATHER-01)."""
    allow_mobs = any(_scenario_uses_mob_spawning(sc) for sc in scenarios)
    allow_random_ticks = any(_scenario_uses_random_ticks(sc) for sc in scenarios)
    # Explicit /weather rain|thunder commands still work when advance_weather is false;
    # only disable weather cycle isolation if a scenario explicitly opts in to natural weather cycling.
    allow_weather_cycle = any(_scenario_uses_weather_cycle(sc) for sc in scenarios)
    first_uses_weather_cycle = bool(scenarios) and _scenario_uses_weather_cycle(scenarios[0])
    if not allow_mobs:
        oracle.send_command("gamerule spawn_mobs false")
    if not allow_random_ticks:
        oracle.send_command("gamerule random_tick_speed 0")
    if not allow_weather_cycle or not first_uses_weather_cycle:
        oracle.send_command("gamerule advance_weather false")
        oracle.send_command("weather clear")
    if not allow_mobs:
        oracle.send_command("kill @e[type=!minecraft:player]")
    return {
        "spawn_mobs_disabled": not allow_mobs,
        "random_tick_speed_zero": not allow_random_ticks,
        "weather_cycle_disabled": not allow_weather_cycle,
        "entities_cleared": not allow_mobs,
    }


def _pump_until_vitals_restored(
    bot: Java263Bot,
    *,
    oracle: JavaOracleServer | None = None,
    min_wait: float = 0.15,
    max_wait: float = 0.50,
    step_sec: float = 0.05,
) -> bool:
    """Pump socket (and step frozen oracle) until player health>=20 and food>=20."""
    if oracle is not None and getattr(oracle, "frozen", False):
        oracle.tick_step(2)
        bot.pump(min_wait)
        if bot.health < 20.0 or bot.food < 20:
            oracle.tick_step(2)
            bot.pump(min_wait)
        return bot.health >= 20.0 and bot.food >= 20

    deadline = time.monotonic() + max(min_wait, max_wait)
    min_deadline = time.monotonic() + min_wait
    while True:
        bot.pump(step_sec)
        now = time.monotonic()
        if now >= min_deadline and bot.health >= 20.0 and bot.food >= 20:
            return True
        if now >= deadline:
            return bot.health >= 20.0 and bot.food >= 20


def _bot_live_entity_ids(bot: Java263Bot) -> set[int]:
    live = getattr(bot, "live_entity_ids", None)
    return set(live) if isinstance(live, set) else set()


def _clear_bot_entity_tracker(bot: Java263Bot) -> None:
    entities = getattr(bot, "entities", None)
    if isinstance(entities, dict):
        entities.clear()
    live = getattr(bot, "live_entity_ids", None)
    if isinstance(live, set):
        live.clear()


def _pump_until_chunks_loaded(
    bot: Java263Bot,
    *,
    oracle: JavaOracleServer | None = None,
    min_wait: float = 0.15,
    max_wait: float = 0.50,
    step_sec: float = 0.05,
) -> bool:
    """Pump socket (and step frozen oracle) so initial chunks and entity sections finish loading."""
    has_chunk_counter = isinstance(getattr(bot, "chunks_received", None), int)
    if oracle is not None and getattr(oracle, "frozen", False):
        oracle.tick_step(2)
        bot.pump(min_wait)
        if has_chunk_counter and bot.chunks_received <= 0:
            oracle.tick_step(2)
            bot.pump(min_wait)
        return (not has_chunk_counter) or bot.chunks_received > 0

    deadline = time.monotonic() + max(min_wait, max_wait)
    min_deadline = time.monotonic() + min_wait
    while True:
        if getattr(bot, "state", "play") != "play":
            return False
        bot.pump(step_sec)
        now = time.monotonic()
        loaded = (not has_chunk_counter) or bot.chunks_received > 0
        if now >= min_deadline and loaded:
            return True
        if now >= deadline:
            return loaded


def _pump_until_entities_cleared(
    bot: Java263Bot,
    send_kill,
    *,
    oracle: JavaOracleServer | None = None,
    killed_eids: set[int] | None = None,
    initial_kill_sent: bool = False,
    min_wait: float = 0.10,
    max_wait: float = 1.50,
    step_sec: float = 0.05,
    settle_wait: float = 0.06,
    max_follow_up_kills: int = 4,
    max_frozen_ticks: int = 30,
) -> bool:
    """Issue kill for non-player entities and wait for RemoveEntities (0x4E) before clearing tracker.

    Handles both immediate non-living discards (falling blocks, items) and Vanilla's 20-tick
    LivingEntity death animation plus any death-drop/split or late-loaded entities arriving during
    cleanup. Clears the bot's entity tracker only once all tracked non-player entities despawn.
    """
    targeted: set[int] = set(killed_eids) if killed_eids is not None else set()
    follow_ups = 0
    saw_entities = bool(targeted)

    if not initial_kill_sent:
        current = _bot_live_entity_ids(bot)
        if current:
            saw_entities = True
            targeted.update(current)
        send_kill()

    def _kill_new_entities() -> bool:
        nonlocal follow_ups, saw_entities
        current = _bot_live_entity_ids(bot)
        if current:
            saw_entities = True
        new_eids = current - targeted
        if new_eids and follow_ups < max_follow_up_kills:
            targeted.update(new_eids)
            follow_ups += 1
            send_kill()
            return True
        return False

    if oracle is not None and getattr(oracle, "frozen", False):
        _kill_new_entities()
        stepped = 0
        oracle.tick_step(1)
        stepped += 1
        bot.pump(min_wait)
        while stepped < max_frozen_ticks:
            if _kill_new_entities():
                oracle.tick_step(1)
                stepped += 1
                bot.pump(step_sec)
                continue
            if not _bot_live_entity_ids(bot):
                if saw_entities:
                    oracle.tick_step(1)
                    stepped += 1
                    bot.pump(step_sec)
                    if _bot_live_entity_ids(bot):
                        continue
                _clear_bot_entity_tracker(bot)
                return True
            chunk_ticks = min(5, max_frozen_ticks - stepped)
            oracle.tick_step(chunk_ticks)
            stepped += chunk_ticks
            bot.pump(step_sec)
        if not _bot_live_entity_ids(bot):
            _clear_bot_entity_tracker(bot)
            return True
        return False

    start = time.monotonic()
    min_deadline = start + min_wait
    deadline = start + max(min_wait, max_wait)
    hard_deadline = start + max(min_wait, max_wait) * 2.0
    empty_since: float | None = None

    while True:
        if getattr(bot, "state", "play") != "play":
            return False
        if _kill_new_entities():
            empty_since = None
            deadline = min(hard_deadline, max(deadline, time.monotonic() + max_wait))
        bot.pump(step_sec)
        now = time.monotonic()
        current = _bot_live_entity_ids(bot)
        if current:
            saw_entities = True
            empty_since = None
            if _kill_new_entities():
                deadline = min(hard_deadline, max(deadline, now + max_wait))
        else:
            if empty_since is None:
                empty_since = now
            settled = (not saw_entities) or ((now - empty_since) >= settle_wait)
            if now >= min_deadline and settled:
                _clear_bot_entity_tracker(bot)
                return True
        if now >= deadline:
            if not _bot_live_entity_ids(bot):
                _clear_bot_entity_tracker(bot)
                return True
            return False


def _clear_late_landed_falling_blocks(
    bot: Java263Bot,
    falling_cols: list[tuple[int, int, int, int, int]],
    send_cmd,
    *,
    oracle: JavaOracleServer | None = None,
) -> int:
    """Clear any non-air block update observed in prior gravity-block columns during cleanup drain."""
    updates = getattr(bot, "block_updates", None)
    if not isinstance(updates, dict) or not updates:
        return 0
    cleared = 0
    for pos_k, sid in list(updates.items()):
        if sid == 0:
            continue
        parts = pos_k.split(",")
        if len(parts) != 3:
            continue
        try:
            bx, by, bz = int(parts[0]), int(parts[1]), int(parts[2])
        except ValueError:
            continue
        if by >= -60 and any(
            fx0 <= bx <= fx1 and fz0 <= bz <= fz1 and by <= fy_hi
            for fx0, fx1, fz0, fz1, fy_hi in falling_cols
        ):
            send_cmd(f"setblock {bx} {by} {bz} minecraft:air")
            cleared += 1
    if cleared > 0:
        if oracle is not None and getattr(oracle, "frozen", False):
            oracle.tick_step(1)
        bot.pump(0.05)
    return cleared


def _cleanup_oracle_player_vitals(
    host: str,
    port: int,
    oracle: JavaOracleServer,
    *,
    username: str = "DiffBot",
    connect_retries: int = DEFAULT_CONNECT_RETRIES,
    reset_vitals: bool = True,
    clear_entities: bool = False,
    block_cleanup_cmds: list[str] | None = None,
    falling_cols: list[tuple[int, int, int, int, int]] | None = None,
) -> bool:
    """Connect the player bot to the Vanilla oracle so entity kills, block teardown, and vitals resets run with chunks loaded."""
    if not reset_vitals and not clear_entities and not block_cleanup_cmds:
        return True
    bot = Java263Bot(
        host,
        port,
        username=username,
        connect_retries=min(2, max(1, int(connect_retries))),
    )
    try:
        if not bot.login():
            return False
        if clear_entities:
            _pump_until_chunks_loaded(bot, oracle=oracle)
            killed_eids = _bot_live_entity_ids(bot)
            oracle.send_command("kill @e[type=!minecraft:player]")
        else:
            killed_eids = set()
            bot.pump(0.10)
        for bcmd in (block_cleanup_cmds or []):
            oracle.send_command(bcmd)
        if reset_vitals:
            oracle.send_command(f"effect clear {username}")
            oracle.send_command(f"effect give {username} minecraft:instant_health 1 10 true")
            oracle.send_command(f"effect give {username} minecraft:saturation 1 20 true")
            _pump_until_vitals_restored(bot, oracle=oracle)
            oracle.send_command(f"effect clear {username}")
        if clear_entities:
            _pump_until_entities_cleared(
                bot,
                lambda: oracle.send_command("kill @e[type=!minecraft:player]"),
                oracle=oracle,
                killed_eids=killed_eids,
                initial_kill_sent=True,
            )
            if falling_cols:
                _clear_late_landed_falling_blocks(bot, falling_cols, oracle.send_command, oracle=oracle)
        else:
            if getattr(oracle, "frozen", False):
                oracle.tick_step(1)
            bot.pump(0.10)
        return True
    except (EOFError, OSError):
        return False
    finally:
        bot.close()


def _cleanup_lw_non_player_entities(
    host: str,
    port: int,
    connect_retries: int = DEFAULT_CONNECT_RETRIES,
    *,
    username: str = "DiffBot",
    reset_vitals: bool = True,
    clear_weather: bool = True,
    disable_weather_cycle: bool = True,
    block_cleanup_cmds: list[str] | None = None,
    falling_cols: list[tuple[int, int, int, int, int]] | None = None,
) -> bool:
    """Best-effort inter-scenario cleanup of non-player entities, player vitals, weather, and prior blocks on LivingWorld."""
    bot = Java263Bot(host, port, username=username, connect_retries=connect_retries)
    try:
        if not bot.login():
            return False
        _pump_until_chunks_loaded(bot)
        killed_eids = _bot_live_entity_ids(bot)
        bot.send_command("kill @e[type=!minecraft:player]")
        for bcmd in (block_cleanup_cmds or []):
            bot.send_command(bcmd)
        if reset_vitals:
            bot.send_command("effect clear @s")
            bot.send_command("effect give @s minecraft:instant_health 1 10 true")
            bot.send_command("effect give @s minecraft:saturation 1 20 true")
            _pump_until_vitals_restored(bot)
            bot.send_command("effect clear @s")
        bot.send_command("gamerule advance_weather false" if disable_weather_cycle else "gamerule advance_weather true")
        if clear_weather:
            bot.send_command("weather clear")
        _pump_until_entities_cleared(
            bot,
            lambda: bot.send_command("kill @e[type=!minecraft:player]"),
            killed_eids=killed_eids,
            initial_kill_sent=True,
        )
        if falling_cols:
            _clear_late_landed_falling_blocks(bot, falling_cols, bot.send_command)
        return True
    except (EOFError, OSError):
        return False
    finally:
        bot.close()


def _cleanup_between_scripted_scenarios(
    *,
    mode: str,
    host: str,
    lw_port: int,
    oracle: JavaOracleServer | None,
    vanilla_port: int | None = None,
    connect_retries: int = DEFAULT_CONNECT_RETRIES,
    username: str = "DiffBot",
    next_scenario: dict | None = None,
    prev_scenario: dict | None = None,
    level_type: str = "minecraft:flat",
) -> None:
    """Reset blocks/fluids, entities, player health/food/saturation/effects, and weather between sequential scripted Java scenarios."""
    clear_weather = next_scenario is None or not _scenario_uses_weather(next_scenario)
    disable_weather_cycle = next_scenario is None or not _scenario_uses_weather_cycle(next_scenario)
    effective_level_type = (
        getattr(oracle, "level_type", level_type) if oracle is not None else level_type
    )
    is_flat = "flat" in str(effective_level_type or "minecraft:flat").lower()
    block_cleanup_cmds = _build_prev_scenario_block_cleanup_commands(prev_scenario, is_flat=is_flat)
    falling_cols = _extract_prev_scenario_falling_columns(prev_scenario) if is_flat else []
    if mode in ("both", "vanilla-only"):
        if oracle is not None:
            try:
                oracle.send_command(
                    "gamerule advance_weather false" if disable_weather_cycle else "gamerule advance_weather true"
                )
                if clear_weather:
                    oracle.send_command("weather clear")
                target_port = vanilla_port if vanilla_port is not None else getattr(oracle, "port", None)
                cleaned_online = False
                if isinstance(target_port, int) and target_port > 0:
                    cleaned_online = _cleanup_oracle_player_vitals(
                        host,
                        target_port,
                        oracle,
                        username=username,
                        connect_retries=connect_retries,
                        reset_vitals=True,
                        clear_entities=True,
                        block_cleanup_cmds=block_cleanup_cmds,
                        falling_cols=falling_cols,
                    )
                if not cleaned_online:
                    for bcmd in block_cleanup_cmds:
                        oracle.send_command(bcmd)
                    oracle.send_command("kill @e[type=!minecraft:player]")
                    oracle.send_command(f"effect clear {username}")
                    oracle.send_command(f"effect give {username} minecraft:instant_health 1 10 true")
                    oracle.send_command(f"effect give {username} minecraft:saturation 1 20 true")
                    if getattr(oracle, "frozen", False):
                        oracle.tick_step(2)
                    oracle.send_command(f"effect clear {username}")
            except Exception:
                pass
        elif isinstance(vanilla_port, int) and vanilla_port > 0:
            try:
                _cleanup_lw_non_player_entities(
                    host,
                    vanilla_port,
                    connect_retries=connect_retries,
                    username=username,
                    reset_vitals=True,
                    clear_weather=clear_weather,
                    disable_weather_cycle=disable_weather_cycle,
                    block_cleanup_cmds=block_cleanup_cmds,
                    falling_cols=falling_cols,
                )
            except Exception:
                pass
    if mode in ("both", "livingworld-only"):
        try:
            _cleanup_lw_non_player_entities(
                host,
                lw_port,
                connect_retries=connect_retries,
                username=username,
                reset_vitals=True,
                clear_weather=clear_weather,
                disable_weather_cycle=disable_weather_cycle,
                block_cleanup_cmds=block_cleanup_cmds,
                falling_cols=falling_cols,
            )
        except Exception:
            pass


def _pick_free_udp_port(host: str, preferred: int | None = None) -> int:
    """Return preferred UDP port if bindable, otherwise an OS-assigned free UDP port."""
    if preferred is not None and 1024 <= preferred <= 65535:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.bind((host, preferred))
                return preferred
        except OSError:
            pass
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.bind((host, 0))
        return int(s.getsockname()[1])


def main():
    ap = argparse.ArgumentParser(description="LivingWorld-New Differential Test Harness (Java 26.3 + Bedrock 26.66)")
    ap.add_argument("--scenario", default="tools/difftest/scenarios/core_scenarios.json")
    ap.add_argument("--scenarios-dir", default="", help="Load and execute all *.json scenario suites in directory")
    ap.add_argument("--edition", choices=["java", "bedrock", "crossplay"], default="java")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--lw-port", type=int, default=25565)
    ap.add_argument("--lw-bin", default="", help="Optional path to livingworld.exe to launch alongside the oracle")
    ap.add_argument("--vanilla-port", type=int, default=25566)
    ap.add_argument(
        "--bedrock-port",
        type=int,
        default=None,
        help="Bedrock UDP port (default: 19132, or auto-derived/free port when --lw-bin uses a non-default --lw-port)",
    )
    ap.add_argument("--bds-port", type=int, default=19134)
    ap.add_argument("--mode", choices=["both", "livingworld-only", "vanilla-only"], default="both")
    ap.add_argument(
        "--use-oracle",
        action="store_true",
        help="Launch official Vanilla Java 26.3 server via tools/oracle/run_java_oracle.py on --vanilla-port",
    )
    ap.add_argument(
        "--oracle-step",
        nargs="?",
        const=5,
        default=0,
        type=int,
        metavar="TICKS",
        help="Deterministically freeze and step the Java 26.3 oracle (/tick freeze + /tick step <N>) after each step (implies --use-oracle; default 5 when flag passed without value)",
    )
    ap.add_argument(
        "--tick-lockstep",
        nargs="?",
        const=DEFAULT_LOCKSTEP_ACTION_TICKS,
        default=0,
        type=int,
        metavar="TICKS",
        help="Opt-in deterministic /tick freeze + /tick step lockstep on BOTH Java 26.3 oracle and LivingWorld (eliminates FLK-01 wall-clock drift; default 2 ticks per action step when flag passed without value)",
    )
    ap.add_argument("--oracle-jar", default=DEFAULT_ORACLE_JAR, help="Path to official Minecraft 26.3 server.jar")
    ap.add_argument("--oracle-seed", default="", help="Override fixed world seed for JavaOracleServer")
    ap.add_argument("--oracle-level-type", default="minecraft:flat", help="World level-type for JavaOracleServer")
    ap.add_argument("--oracle-gamemode", default="creative", help="Default gamemode for JavaOracleServer")
    ap.add_argument("--oracle-memory", default="1G", help="JVM heap size for JavaOracleServer (default: 1G)")
    ap.add_argument("--oracle-rcon-port", type=int, default=0, help="Enable RCON on JavaOracleServer if > 0 (0 = stdin)")
    ap.add_argument("--oracle-timeout", type=float, default=90.0, help="Boot timeout in seconds for JavaOracleServer")
    ap.add_argument("--oracle-echo-logs", action="store_true", help="Stream vanilla oracle logs to stderr")
    ap.add_argument("--damage-trace-dir", default="", help="Capture real enqueue/state ticks for the two-client damage scenarios (requires owned Java oracle and candidate)")
    ap.add_argument("--damage-trace-agent", default="", help="Reuse an existing passive agent JAR and its sibling tick-sink.jar")
    ap.add_argument(
        "--capture-raw",
        action="store_true",
        help="Record raw clientbound Java 26.3 play packets on scripted runs for runtime_coverage.py provenance",
    )
    ap.add_argument(
        "--command-delay",
        type=float,
        default=DEFAULT_COMMAND_DELAY_SEC,
        help="Inter-command pacing delay in seconds for bursty scenarios (default: 0.02)",
    )
    ap.add_argument(
        "--burst-size",
        type=int,
        default=DEFAULT_BURST_SIZE,
        help="Pause and drain socket after this many consecutive commands (default: 16; 0 disables)",
    )
    ap.add_argument(
        "--burst-cooldown",
        type=float,
        default=DEFAULT_BURST_COOLDOWN_SEC,
        help="Socket pump cooldown in seconds after each command burst (default: 0.15)",
    )
    ap.add_argument(
        "--scenario-delay",
        type=float,
        default=DEFAULT_SCENARIO_DELAY_SEC,
        help="Cooldown delay in seconds between scenarios in a suite (default: 0.10)",
    )
    ap.add_argument(
        "--connect-retries",
        type=int,
        default=DEFAULT_CONNECT_RETRIES,
        help="Retries on transient TCP connect/reset errors like WinError 10054/10061 (default: 5)",
    )
    ap.add_argument(
        "--scope-scenario-bounds",
        action="store_true",
        help="Filter block[x,y,z] diffs to each scenario's padded coordinate bounding box (W9-ISO-01)",
    )
    ap.add_argument(
        "--bounds-pad",
        type=int,
        default=8,
        help="Block padding added around derived scenario bounding boxes when --scope-scenario-bounds is active (default: 8)",
    )
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    if args.bedrock_port is None:
        if args.lw_bin and args.lw_port != 25565:
            args.bedrock_port = _pick_free_udp_port(args.host, 19132 + (args.lw_port - 25565))
        else:
            args.bedrock_port = 19132

    scenarios = load_scenarios(args.scenario, args.scenarios_dir)
    effect_scenarios = [sc for sc in scenarios if sc.get("driver") == "java_effect_feedback"]
    if len(effect_scenarios) > 1:
        ap.error("java_effect_feedback currently requires one dedicated fixture per run")
    if sum(sc.get("driver") == "java_drowning_feedback" for sc in scenarios) > 1:
        ap.error("java_drowning_feedback requires one dedicated fixture per run")
    use_oracle = bool(args.use_oracle or args.oracle_step > 0)
    oracle: JavaOracleServer | None = None
    oracle_meta: dict | None = None
    lw_proc: subprocess.Popen | None = None
    lw_work_dir: str | None = None
    default_seed = str(args.oracle_seed or (scenarios[0].get("seed", 12345) if scenarios else 12345))
    trace_dir = None
    lw_trace = None
    provenance = {}
    if args.damage_trace_agent and not args.damage_trace_dir:
        ap.error("--damage-trace-agent requires --damage-trace-dir")
    if args.damage_trace_dir:
        if args.edition != "java" or args.mode != "both" or not use_oracle or not args.lw_bin:
            ap.error("--damage-trace-dir requires --edition java --mode both --use-oracle --lw-bin")
        os.makedirs(args.damage_trace_dir, exist_ok=True)
        trace_dir = os.path.abspath(tempfile.mkdtemp(prefix="damage-", dir=args.damage_trace_dir))

    results = []
    total_diffs = 0
    try:
        if use_oracle and args.edition == "java" and args.mode in ("both", "vanilla-only"):
            with open(args.oracle_jar, "rb") as jar:
                sha1 = hashlib.file_digest(jar, "sha1").hexdigest()
            if sha1 != JAVA_ORACLE_SHA1:
                raise RuntimeError("Java oracle JAR is not the official target build")
            provenance["java_oracle_sha1"] = sha1
            jvm_args = []
            if trace_dir:
                from build_tick_agent import build_tick_agent
                agent = os.path.abspath(args.damage_trace_agent or build_tick_agent())
                sink = os.path.join(os.path.dirname(agent), "tick-sink.jar")
                with open(agent, "rb") as jar, open(sink, "rb") as sink_jar:
                    provenance["trace_agent_sha256"] = hashlib.file_digest(jar, "sha256").hexdigest()
                    provenance["trace_sink_sha256"] = hashlib.file_digest(sink_jar, "sha256").hexdigest()
                jvm_args.append(f"-javaagent:{agent}={os.path.join(trace_dir, 'vanilla.tsv')}")
            oracle = JavaOracleServer(
                jar_path=args.oracle_jar,
                seed=default_seed,
                port=args.vanilla_port,
                level_type=args.oracle_level_type,
                gamemode=args.oracle_gamemode,
                rcon_port=args.oracle_rcon_port,
                memory=args.oracle_memory,
                boot_timeout=args.oracle_timeout,
                echo_logs=args.oracle_echo_logs,
                jvm_args=jvm_args,
            )
            boot_sec = oracle.start()
            oracle_isolation = _configure_oracle_isolation(oracle, scenarios)
            if args.oracle_step > 0:
                oracle.tick_freeze()
            oracle_meta = {
                "enabled": True,
                "jar": oracle.jar_path,
                "seed": oracle.seed,
                "port": oracle.port,
                "level_type": oracle.level_type,
                "boot_seconds": boot_sec,
                "frozen": oracle.frozen,
                "step_ticks": args.oracle_step,
                "isolation": oracle_isolation,
            }

        if args.lw_bin and args.mode in ("both", "livingworld-only"):
            with open(args.lw_bin, "rb") as binary:
                provenance["livingworld_sha256"] = hashlib.file_digest(binary, "sha256").hexdigest()
            scenario_usernames = [str(sc[key]) for sc in scenarios for key in ("username", "observer_username")
                                  if sc.get(key)]
            allow_mobs = any(_scenario_uses_mob_spawning(sc) for sc in scenarios)
            allow_weather_cycle = (
                any(_scenario_uses_weather_cycle(sc) for sc in scenarios)
                and bool(scenarios)
                and _scenario_uses_weather_cycle(scenarios[0])
            )
            lw_work_dir = _prepare_lw_workdir(
                seed=default_seed,
                host=args.host,
                lw_port=args.lw_port,
                bedrock_port=args.bedrock_port,
                level_type=args.oracle_level_type,
                gamemode=args.oracle_gamemode,
                extra_ops=scenario_usernames,
                spawn_mobs=allow_mobs,
                weather_cycle=allow_weather_cycle,
            )
            if trace_dir:
                lw_trace = open(os.path.join(trace_dir, "livingworld.tsv"), "w", encoding="utf-8")
            lw_proc = subprocess.Popen(
                [os.path.abspath(args.lw_bin), "--no-tui", *(["--trace-damage"] if trace_dir else [])],
                cwd=lw_work_dir,
                stdout=lw_trace or subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if not _wait_for_tcp_port(args.host, args.lw_port, timeout=30.0):
                raise RuntimeError(f"LivingWorld server ({args.lw_bin}) did not listen on {args.host}:{args.lw_port}")

        for sc_idx, sc in enumerate(scenarios):
            if sc_idx > 0 and args.scenario_delay > 0:
                time.sleep(args.scenario_delay)
            entry = {"name": sc["name"], "area": sc.get("area", "general"), "source": sc.get("_source", "")}
            entry["driver"] = sc.get("driver", "scripted")
            if sc.get("driver") == "java_drowning_feedback":
                if args.edition != "java":
                    entry["skipped"] = "requires Java two-client driver"
                    results.append(entry)
                    continue
                from drowning_feedback import capture, focused, registry, strict_compare, VICTIM, OBSERVER
                if (sc.get("username"), sc.get("observer_username")) != (VICTIM, OBSERVER):
                    raise ValueError("Drowning fixture requires dedicated accounts")
                if args.oracle_step or args.tick_lockstep:
                    raise ValueError("Physical drowning requires continuous player ticks")
                names, damage_id, sound_id = registry()
                for label, enabled, port, server, failure_key in (
                    ("vanilla", args.mode in ("both", "vanilla-only"), args.vanilla_port, oracle, "oracle_contract_failures"),
                    ("livingworld", args.mode in ("both", "livingworld-only"), args.lw_port, None, "expect_failures"),
                ):
                    if not enabled:
                        continue
                    if label == "vanilla" and server is None:
                        raise RuntimeError("java_drowning_feedback requires --use-oracle")
                    result = {"implementation": "official_java_26.3" if server else "candidate",
                              "protocol": JAVA_PROTOCOL, "hazard": "water", "clock": "wall_clock",
                              "windows": [], "complete": False}
                    entry[label] = result
                    try:
                        capture(port, names, result, server, origin_x=64)
                    except Exception as exc:
                        result["error"] = repr(exc)
                    failures, profiles = focused(result, damage_id, sound_id)
                    if not result["complete"]:
                        failures.append("incomplete capture: " + str(result.get("error")))
                    entry[failure_key] = failures
                    result["profiles"] = profiles
                    total_diffs += len(failures)
                if args.mode == "both":
                    entry["diffs"] = strict_compare(entry["vanilla"], entry["livingworld"])
                    total_diffs += len(entry["diffs"])
                    if not trace_dir:
                        entry["drowning_timing"] = {"error": "missing actual per-tick evidence; use --damage-trace-dir"}
                        total_diffs += 1
                results.append(entry)
                continue
            if sc.get("driver") == "java_effect_feedback":
                if args.edition != "java":
                    entry["skipped"] = "requires Java two-client driver"
                    results.append(entry)
                    continue
                from effect_feedback import capture, check, compare, OWNER, OBSERVER, REPORTS
                if (sc.get("username"), sc.get("observer_username")) != (OWNER, OBSERVER):
                    raise ValueError("Effect fixture requires the dedicated owner and observer accounts")
                with open(REPORTS / "packets.json", encoding="utf-8") as f:
                    names = {v["protocol_id"]: k for k, v in json.load(f)["play"]["clientbound"].items()}
                for label, enabled, port, server, failure_key in (
                    ("vanilla", args.mode in ("both", "vanilla-only"), args.vanilla_port, oracle, "oracle_contract_failures"),
                    ("livingworld", args.mode in ("both", "livingworld-only"), args.lw_port, None, "expect_failures"),
                ):
                    if not enabled:
                        continue
                    if label == "vanilla" and server is None:
                        raise RuntimeError("java_effect_feedback requires --use-oracle")
                    result = {"implementation": "official_java_26.3" if server else "candidate",
                              "protocol": JAVA_PROTOCOL, "damage_mode": "cactus", "absorption_requested": False,
                              "windows": [], "complete": False}
                    entry[label] = result
                    try:
                        capture(port, names, result, server, mode="cactus", origin_x=32)
                    except Exception as exc:
                        result["error"] = repr(exc)
                    entry[failure_key] = check(result)
                    total_diffs += len(entry[failure_key])
                if args.mode == "both":
                    entry["diffs"] = compare(entry["vanilla"], entry["livingworld"])
                    total_diffs += len(entry["diffs"])
                results.append(entry)
                continue
            if sc.get("driver") == "java_damage_feedback":
                if args.edition != "java":
                    entry["skipped"] = "requires Java two-client driver"
                    results.append(entry)
                    continue
                from damage_feedback import probe, load_feedback_registry, check_contact_feedback, compare_contact_traces
                hazard = sc.get("hazard", "cactus")
                options = {"hazard": hazard, "samples": sc.get("samples", 21), "wall_clock": sc.get("wall_clock", False)}
                options["stop_health"] = sc.get("stop_health")
                options.update(victim_name=sc.get("username", "DiffBot"), observer_name=sc.get("observer_username", "Steve"))
                names, damage_id, sound_id = load_feedback_registry(hazard)
                if args.mode in ("both", "vanilla-only"):
                    if oracle is None:
                        raise RuntimeError("java_damage_feedback requires --use-oracle")
                    entry["vanilla"] = probe(args.vanilla_port, names, oracle, host=args.host, **options)
                    entry["oracle_contract_failures"] = check_contact_feedback(entry["vanilla"], damage_id, sound_id)
                    total_diffs += len(entry["oracle_contract_failures"])
                if args.mode in ("both", "livingworld-only"):
                    entry["livingworld"] = probe(args.lw_port, names, host=args.host, **options)
                    entry["expect_failures"] = check_contact_feedback(entry["livingworld"], damage_id, sound_id)
                    total_diffs += len(entry["expect_failures"])
                if args.mode == "both":
                    entry["diffs"] = compare_contact_traces(entry["vanilla"], entry["livingworld"])
                    total_diffs += len(entry["diffs"])
                results.append(entry)
                continue
            sc_bounds = (
                compute_scenario_bounds(sc, pad=args.bounds_pad)
                if (args.scope_scenario_bounds or sc.get("bounds"))
                else None
            )
            if args.edition == "java":
                if sc_idx > 0:
                    _cleanup_between_scripted_scenarios(
                        mode=args.mode,
                        host=args.host,
                        lw_port=args.lw_port,
                        vanilla_port=args.vanilla_port,
                        oracle=oracle,
                        connect_retries=args.connect_retries,
                        username=sc.get("username", "DiffBot"),
                        next_scenario=sc,
                        prev_scenario=scenarios[sc_idx - 1],
                        level_type=args.oracle_level_type,
                    )
                if args.mode in ("both", "vanilla-only"):
                    entry["vanilla"] = run_scenario_on_port(
                        args.vanilla_port,
                        sc,
                        host=args.host,
                        oracle=oracle,
                        oracle_step_ticks=args.oracle_step,
                        capture_raw=args.capture_raw,
                        command_delay=args.command_delay,
                        burst_size=args.burst_size,
                        burst_cooldown=args.burst_cooldown,
                        connect_retries=args.connect_retries,
                        tick_lockstep=bool(args.tick_lockstep > 0),
                        tick_lockstep_ticks=args.tick_lockstep or DEFAULT_LOCKSTEP_ACTION_TICKS,
                    )
                    if args.mode == "vanilla-only":
                        entry["oracle_expect_failures"] = check_expectations(sc, entry["vanilla"])
                        total_diffs += len(entry["oracle_expect_failures"])
                if args.mode in ("both", "livingworld-only"):
                    entry["livingworld"] = run_scenario_on_port(
                        args.lw_port,
                        sc,
                        host=args.host,
                        capture_raw=args.capture_raw,
                        command_delay=args.command_delay,
                        burst_size=args.burst_size,
                        burst_cooldown=args.burst_cooldown,
                        connect_retries=args.connect_retries,
                        tick_lockstep=bool(args.tick_lockstep > 0),
                        tick_lockstep_ticks=args.tick_lockstep or DEFAULT_LOCKSTEP_ACTION_TICKS,
                    )
                    entry["expect_failures"] = check_expectations(sc, entry["livingworld"])
                    total_diffs += len(entry["expect_failures"])
                if args.mode == "both":
                    entry["diffs"] = diff_snapshots(
                        entry["vanilla"],
                        entry["livingworld"],
                        scenario_bounds=sc_bounds,
                    )
                    total_diffs += len(entry["diffs"])
            elif args.edition == "bedrock":
                if args.mode in ("both", "vanilla-only"):
                    entry["bds"] = run_bedrock_scenario(args.host, args.bds_port, sc)
                    if args.mode == "vanilla-only":
                        entry["bds_expect_failures"] = check_expectations(sc, entry["bds"])
                        total_diffs += len(entry["bds_expect_failures"])
                if args.mode in ("both", "livingworld-only"):
                    entry["livingworld"] = run_bedrock_scenario(args.host, args.bedrock_port, sc)
                    entry["expect_failures"] = check_expectations(sc, entry["livingworld"])
                    total_diffs += len(entry["expect_failures"])
                if args.mode == "both":
                    entry["diffs"] = diff_snapshots(
                        entry["bds"],
                        entry["livingworld"],
                        scenario_bounds=sc_bounds,
                    )
                    total_diffs += len(entry["diffs"])
            else:  # crossplay: Java 26.3/777 vs Bedrock 26.66/2225 on LivingWorld
                if sc_idx > 0:
                    _cleanup_between_scripted_scenarios(
                        mode="livingworld-only",
                        host=args.host,
                        lw_port=args.lw_port,
                        vanilla_port=args.vanilla_port,
                        oracle=None,
                        connect_retries=args.connect_retries,
                        username=sc.get("username", "DiffBot"),
                        next_scenario=sc,
                        prev_scenario=scenarios[sc_idx - 1],
                        level_type=args.oracle_level_type,
                    )
                entry["java"] = run_scenario_on_port(
                    args.lw_port,
                    sc,
                    host=args.host,
                    capture_raw=args.capture_raw,
                    command_delay=args.command_delay,
                    burst_size=args.burst_size,
                    burst_cooldown=args.burst_cooldown,
                    connect_retries=args.connect_retries,
                    tick_lockstep=bool(args.tick_lockstep > 0),
                    tick_lockstep_ticks=args.tick_lockstep or DEFAULT_LOCKSTEP_ACTION_TICKS,
                )
                entry["java_expect_failures"] = check_expectations(sc, entry["java"])
                total_diffs += len(entry["java_expect_failures"])
                _cleanup_between_scripted_scenarios(
                    mode="livingworld-only",
                    host=args.host,
                    lw_port=args.lw_port,
                    vanilla_port=args.vanilla_port,
                    oracle=None,
                    connect_retries=args.connect_retries,
                    username=sc.get("username", "DiffBot"),
                    next_scenario=sc,
                    prev_scenario=sc,
                    level_type=args.oracle_level_type,
                )
                entry["bedrock"] = run_bedrock_scenario(args.host, args.bedrock_port, sc)
                entry["bedrock_expect_failures"] = check_expectations(sc, entry["bedrock"])
                total_diffs += len(entry["bedrock_expect_failures"])
                entry["diffs"] = diff_snapshots(
                    entry["java"],
                    entry["bedrock"],
                    cross_edition=True,
                    scenario_bounds=sc_bounds,
                )
                total_diffs += len(entry["diffs"])
            results.append(entry)
    finally:
        if oracle is not None:
            oracle.stop()
        if lw_proc is not None and lw_proc.poll() is None:
            lw_proc.terminate()
            try:
                lw_proc.wait(timeout=5.0)
            except subprocess.TimeoutExpired:
                lw_proc.kill()
        if lw_work_dir is not None:
            shutil.rmtree(lw_work_dir, ignore_errors=True)
        if lw_trace is not None:
            lw_trace.close()

    if trace_dir:
        from pathlib import Path
        from damage_feedback import load_feedback_registry
        from damage_metadata import read_trace, profile, compare
        oracle_path = Path(trace_dir) / "vanilla.tsv"
        candidate_path = Path(trace_dir) / "livingworld.tsv"
        oracle_lines = oracle_path.read_text(encoding="utf-8").splitlines()
        if ("READY" not in oracle_lines or "PLAYER_READY" not in oracle_lines
                or any(line.startswith("ERROR") for line in oracle_lines)):
            raise RuntimeError(f"Invalid passive oracle trace: {oracle_path}")
        by_name = {sc["name"]: sc for sc in scenarios}
        for entry in results:
            sc = by_name[entry["name"]]
            if sc.get("driver") == "java_drowning_feedback":
                from drowning_feedback import tick_summary
                evidence = {}
                for label, path in (("vanilla", oracle_path), ("livingworld", candidate_path)):
                    try:
                        evidence[label] = tick_summary(path, label == "vanilla", entry[label])
                    except (OSError, ValueError, KeyError, TypeError, IndexError, EOFError, struct.error) as exc:
                        evidence[label] = {"errors": [f"incomplete or malformed tick evidence: {exc}"]}
                    total_diffs += len(evidence[label]["errors"])
                entry["drowning_timing"] = evidence
                continue
            if sc.get("driver") == "java_effect_feedback":
                from effect_feedback import tick_evidence, REPORTS
                with open(REPORTS / "packets.json", encoding="utf-8") as f:
                    names = {v["protocol_id"]: k for k, v in json.load(f)["play"]["clientbound"].items()}
                evidence = {}
                for label, path in (("vanilla", oracle_path), ("livingworld", candidate_path)):
                    evidence[label] = tick_evidence(path, names, entry[label])
                    total_diffs += len(evidence[label]["failures"])
                if evidence["vanilla"]["enqueue_profile"] != evidence["livingworld"]["enqueue_profile"]:
                    entry["diffs"].append("command-relative enqueue profile differs")
                    total_diffs += 1
                entry["effect_timing"] = evidence
                continue
            if sc.get("driver") != "java_damage_feedback" or sc.get("hazard") != "lava" or sc.get("stop_health") != 4.0:
                continue
            names, _, _ = load_feedback_registry("lava")
            victim = sc.get("username", "DiffBot")
            observer = sc.get("observer_username", "Steve")
            profiles = []
            for path, capture in ((oracle_path, entry["vanilla"]), (candidate_path, entry["livingworld"])):
                packets, states = read_trace(path, capture["victim_eid"], victim, names)
                profiles.append(profile(packets, states, victim, observer))
            failures = compare(*profiles)
            entry["metadata_timing"] = {"oracle": profiles[0], "candidate": profiles[1], "failures": failures,
                                       "scope": "focused lava field/timing gate, not full state parity"}
            total_diffs += len(failures)
            # Independently validate actual player motion, not the push accumulator.
            # The original raw packet diff above remains unchanged.
            from contact_motion import capture_profile, compare as compare_motion
            roles = {"victim": victim, "observer": observer}
            try:
                motion = compare_motion(capture_profile(oracle_path, entry["vanilla"], roles),
                                        capture_profile(candidate_path, entry["livingworld"], roles))
            except (OSError, ValueError, KeyError, TypeError, IndexError, EOFError, struct.error) as exc:
                entry["motion_timing"] = {"focused_packet_pass": False, "error": str(exc),
                                          "scope": "incomplete or inconsistent motion evidence"}
                total_diffs += 1
            else:
                entry["motion_timing"] = motion
                state = motion["state_comparison"]
                total_diffs += (len(motion["focused_failures"])
                                + len(motion["strict_original_motion_payload_failures"])
                                + len(state["failures"]) + len(state["position_failures"])
                                + int(state["status"] == "unavailable"))

    skipped_scenarios = sum(1 for r in results if isinstance(r, dict) and r.get("skipped"))
    executed_scenarios = len(results) - skipped_scenarios
    suite_errors: list[str] = []
    if len(results) == 0:
        suite_errors.append("empty scenario suite: 0 scenarios executed")
        total_diffs += 1
    elif executed_scenarios == 0:
        suite_errors.append(f"all {skipped_scenarios} scenarios were skipped; 0 executed")
        total_diffs += 1

    report = {
        "provenance": provenance,
        "edition": args.edition,
        "java_protocol": JAVA_PROTOCOL,
        "bedrock_protocol": BEDROCK_PROTOCOL,
        "bedrock_version": BEDROCK_VERSION,
        "oracle": oracle_meta,
        "tick_lockstep": {
            "enabled": bool(args.tick_lockstep > 0),
            "action_ticks": args.tick_lockstep,
        },
        "damage_trace_dir": trace_dir,
        "total_scenarios": len(results),
        "executed_scenarios": executed_scenarios,
        "skipped_scenarios": skipped_scenarios,
        "suite_errors": suite_errors,
        "total_diffs": total_diffs,
        "results": results,
    }
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))
    sys.exit(compute_cli_exit_code(report))


if __name__ == "__main__":
    main()
