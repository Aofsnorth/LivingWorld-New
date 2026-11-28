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
  python tools/difftest/difftest.py --edition bedrock --mode livingworld-only --bedrock-port 19132
  python tools/difftest/difftest.py --edition crossplay --lw-port 25565 --bedrock-port 19132
"""
import argparse
import glob
import json
import os
import socket
import struct
import sys
import time
import uuid
import zlib

# Allow sibling import of bedrock_bot regardless of CWD
_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)

from bedrock_bot import BEDROCK_PROTOCOL, BEDROCK_VERSION, Bedrock2666Bot, run_bedrock_scenario  # noqa: E402


JAVA_PROTOCOL = 777
JAVA_VERSION = "26.3"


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


def encode_string(s: str) -> bytes:
    b = s.encode("utf-8")
    return encode_varint(len(b)) + b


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


class Java263Bot:
    """Headless Java 26.3 (Protocol 777) client for differential testing."""

    def __init__(self, host: str, port: int, username: str = "DiffBot", timeout: float = 10.0):
        self.host = host
        self.port = port
        self.username = username
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.settimeout(timeout)
        self.compression_threshold = -1
        self.state = "handshake"
        self.rx_buf = bytearray()

        # Observable state snapshot
        self.player_eid = -1
        self.pos = [0.0, 64.0, 0.0]
        self.health = 20.0
        self.food = 20
        self.saturation = 5.0
        self.xp_progress = 0.0
        self.xp_level = 0
        self.xp_total = 0
        self.block_updates: dict[str, int] = {}
        self.entities: dict[str, dict] = {}
        self.open_windows: list[dict] = []
        self.containers: dict[str, int] = {}
        self.packet_counts: dict[str, int] = {}
        self.chat_messages: list[str] = []
        self.chunks_received = 0
        self.disconnected_reason: str | None = None

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass

    def _recv_exact(self, n: int) -> bytes:
        while len(self.rx_buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError("Connection closed by server")
            self.rx_buf.extend(chunk)
        out = bytes(self.rx_buf[:n])
        del self.rx_buf[:n]
        return out

    def _recv_varint(self) -> int:
        val = 0
        shift = 0
        while True:
            b = self._recv_exact(1)[0]
            val |= (b & 0x7F) << shift
            if not (b & 0x80):
                if val >= (1 << 31):
                    val -= (1 << 32)
                return val
            shift += 7

    def send_packet(self, pid: int, payload: bytes = b""):
        inner = encode_varint(pid) + payload
        if self.compression_threshold >= 0:
            if len(inner) >= self.compression_threshold:
                comp = zlib.compress(inner)
                frame = encode_varint(len(inner)) + comp
            else:
                frame = encode_varint(0) + inner
        else:
            frame = inner
        self.sock.sendall(encode_varint(len(frame)) + frame)

    def recv_packet(self) -> tuple[int, bytes]:
        frame_len = self._recv_varint()
        frame = self._recv_exact(frame_len)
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
            elif pid in (0x0E, 0x0F):  # Select Known Packs (0x0F in 26.3 / 777)
                self.send_packet(0x07, encode_varint(0))
            elif pid == 0x03:  # Finish Configuration
                self.send_packet(0x03, b"")  # Acknowledge Finish Configuration
                self.state = "play"

        return self.state == "play"

    def pump(self, duration_sec: float = 0.5):
        end = time.time() + duration_sec
        self.sock.settimeout(0.05)
        while time.time() < end:
            try:
                pid, data = self.recv_packet()
            except socket.timeout:
                continue
            except EOFError:
                break
            self._handle_play_packet(pid, data)
        self.sock.settimeout(10.0)

    def _handle_play_packet(self, pid: int, data: bytes):
        self.packet_counts[str(pid)] = self.packet_counts.get(str(pid), 0) + 1
        # Protocol 777 Play CB packet IDs (verified against reports/packets.json)
        if pid == 0x2D:  # KeepAlive (45) -> respond SB 0x1C (28)
            self.send_packet(0x1C, data)
        elif pid == 0x3E:  # Ping (62) -> respond SB 0x2C (Pong)
            self.send_packet(0x2C, data)
        elif pid == 0x49:  # PlayerPosition (73)
            try:
                tid, pos = decode_varint_from_buf(data, 0)
                x, y, z = struct.unpack_from(">ddd", data, pos)
                self.pos = [round(x, 3), round(y, 3), round(z, 3)]
                self.send_packet(0x00, encode_varint(tid))  # AcceptTeleportation
            except Exception:
                pass
        elif pid == 0x08:  # BlockUpdate (8)
            if len(data) >= 9:
                packed = struct.unpack_from(">Q", data, 0)[0]
                x, y, z = unpack_block_pos(packed)
                sid, _ = decode_varint_from_buf(data, 8)
                self.block_updates[f"{x},{y},{z}"] = sid
        elif pid == 0x2E:  # LevelChunkWithLight (46)
            self.chunks_received += 1
        elif pid == 0x01:  # AddEntity (1)
            try:
                eid, pos = decode_varint_from_buf(data, 0)
                pos += 16  # uuid
                etype, pos = decode_varint_from_buf(data, pos)
                x, y, z = struct.unpack_from(">ddd", data, pos)
                self.entities[str(eid)] = {
                    "type": etype,
                    "pos": [round(x, 2), round(y, 2), round(z, 2)],
                }
            except Exception:
                pass
        elif pid == 0x6A:  # SetHealth (106)
            if len(data) >= 5:
                hp = struct.unpack_from(">f", data, 0)[0]
                food, pos = decode_varint_from_buf(data, 4)
                sat = struct.unpack_from(">f", data, pos)[0] if pos + 4 <= len(data) else 0.0
                self.health = round(hp, 2)
                self.food = food
                self.saturation = round(sat, 2)
        elif pid == 0x69:  # SetExperience (105)
            if len(data) >= 5:
                prog = struct.unpack_from(">f", data, 0)[0]
                lvl, pos = decode_varint_from_buf(data, 4)
                tot, _ = decode_varint_from_buf(data, pos)
                self.xp_progress = round(prog, 3)
                self.xp_level = lvl
                self.xp_total = tot
        elif pid == 0x3C:  # OpenScreen (60)
            try:
                wid, pos = decode_varint_from_buf(data, 0)
                wtype, _ = decode_varint_from_buf(data, pos)
                self.open_windows.append({"window_id": wid, "type": wtype})
            except Exception:
                pass
        elif pid == 0x12:  # ContainerSetContent (18)
            try:
                wid, pos = decode_varint_from_buf(data, 0)
                _state, pos = decode_varint_from_buf(data, pos)
                count, _ = decode_varint_from_buf(data, pos)
                self.containers[str(wid)] = count
            except Exception:
                pass

    def move_to(self, x: float, y: float, z: float, on_ground: bool = True):
        # SB MovePlayerPos (30 = 0x1E in 777)
        flags = 1 if on_ground else 0
        self.send_packet(0x1E, struct.pack(">dddB", x, y, z, flags))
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
        return {
            "edition": "java",
            "protocol": JAVA_PROTOCOL,
            "version": JAVA_VERSION,
            "logged_in": self.state == "play",
            "disconnected_reason": self.disconnected_reason,
            "pos": self.pos,
            "health": self.health,
            "food": self.food,
            "xp_level": self.xp_level,
            "xp_total": self.xp_total,
            "chunks_received_gt0": self.chunks_received > 0,
            "block_updates": self.block_updates,
            "entities": self.entities,
            "open_windows": self.open_windows,
            "containers": self.containers,
        }


def run_scenario_on_port(port: int, scenario: dict, host: str = "127.0.0.1") -> dict:
    bot = Java263Bot(host, port, username=scenario.get("username", "DiffBot"))
    try:
        if not bot.login():
            return {"ok": False, "error": f"Login failed: {bot.disconnected_reason}", "snapshot": bot.snapshot()}
        bot.pump(0.8)
        seq = 1
        for step in scenario.get("steps", []):
            act = step["action"]
            if act == "wait":
                bot.pump(float(step.get("seconds", 0.25)))
            elif act == "move":
                bot.move_to(step["x"], step["y"], step["z"], step.get("on_ground", True))
                bot.pump(0.15)
            elif act == "slot":
                bot.select_hotbar_slot(int(step.get("slot", 0)))
                bot.pump(0.05)
            elif act == "dig":
                bot.dig_block(step["x"], step["y"], step["z"], status=0, face=step.get("face", 1), seq=seq)
                seq += 1
                bot.dig_block(step["x"], step["y"], step["z"], status=2, face=step.get("face", 1), seq=seq)
                seq += 1
                bot.pump(0.25)
            elif act in ("interact", "place"):
                if "slot" in step:
                    bot.select_hotbar_slot(int(step["slot"]))
                bot.place_or_interact(step["x"], step["y"], step["z"], face=step.get("face", 1), seq=seq)
                seq += 1
                bot.pump(0.25)
            elif act == "attack":
                eid = int(step.get("entity_id", 0))
                if eid == 0 and bot.entities:
                    eid = int(next(iter(bot.entities.keys())))
                if eid > 0:
                    bot.attack_entity(eid)
                bot.pump(0.25)
            elif act == "container_click":
                bot.container_click(
                    int(step.get("window_id", 1)),
                    int(step.get("slot", 0)),
                    button=int(step.get("button", 0)),
                    mode=int(step.get("mode", 0)),
                )
                bot.pump(0.2)
            elif act == "command":
                bot.send_command(step["cmd"])
                bot.pump(0.25)
        bot.pump(0.3)
        return {"ok": True, "snapshot": bot.snapshot()}
    finally:
        bot.close()


def diff_snapshots(reference: dict, candidate: dict, cross_edition: bool = False) -> list[dict]:
    diffs = []
    vs = reference.get("snapshot", {})
    ls = candidate.get("snapshot", {})
    keys = ("logged_in", "health", "food", "chunks_received_gt0") if cross_edition else (
        "logged_in", "health", "food", "xp_level", "chunks_received_gt0"
    )
    for key in keys:
        if vs.get(key) != ls.get(key):
            diffs.append({"field": key, "reference": vs.get(key), "candidate": ls.get(key)})
    # Compare block updates (keys in cross-edition mode since Bedrock uses runtime IDs)
    vb = vs.get("block_updates", {})
    lb = ls.get("block_updates", {})
    for pos_k in sorted(set(vb.keys()) | set(lb.keys())):
        if cross_edition:
            if (pos_k in vb) != (pos_k in lb):
                diffs.append({"field": f"block[{pos_k}]", "reference": vb.get(pos_k), "candidate": lb.get(pos_k)})
        else:
            if vb.get(pos_k) != lb.get(pos_k):
                diffs.append({"field": f"block[{pos_k}]", "reference": vb.get(pos_k), "candidate": lb.get(pos_k)})
    if len(vs.get("open_windows", [])) != len(ls.get("open_windows", [])):
        diffs.append({"field": "open_windows", "reference": vs.get("open_windows"), "candidate": ls.get("open_windows")})
    return diffs


def check_expectations(scenario: dict, result: dict) -> list[dict]:
    failures = []
    expect = scenario.get("expect", {})
    snap = result.get("snapshot", {})
    if expect.get("logged_in") is True and not snap.get("logged_in"):
        failures.append({"field": "logged_in", "expected": True, "actual": snap.get("logged_in")})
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


def main():
    ap = argparse.ArgumentParser(description="LivingWorld-New Differential Test Harness (Java 26.3 + Bedrock 26.66)")
    ap.add_argument("--scenario", default="tools/difftest/scenarios/core_scenarios.json")
    ap.add_argument("--scenarios-dir", default="", help="Load and execute all *.json scenario suites in directory")
    ap.add_argument("--edition", choices=["java", "bedrock", "crossplay"], default="java")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--lw-port", type=int, default=25565)
    ap.add_argument("--vanilla-port", type=int, default=25566)
    ap.add_argument("--bedrock-port", type=int, default=19132)
    ap.add_argument("--bds-port", type=int, default=19134)
    ap.add_argument("--mode", choices=["both", "livingworld-only", "vanilla-only"], default="both")
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    scenarios = load_scenarios(args.scenario, args.scenarios_dir)
    results = []
    total_diffs = 0
    for sc in scenarios:
        entry = {"name": sc["name"], "area": sc.get("area", "general"), "source": sc.get("_source", "")}
        if args.edition == "java":
            if args.mode in ("both", "vanilla-only"):
                entry["vanilla"] = run_scenario_on_port(args.vanilla_port, sc, host=args.host)
            if args.mode in ("both", "livingworld-only"):
                entry["livingworld"] = run_scenario_on_port(args.lw_port, sc, host=args.host)
                entry["expect_failures"] = check_expectations(sc, entry["livingworld"])
                total_diffs += len(entry["expect_failures"])
            if args.mode == "both":
                entry["diffs"] = diff_snapshots(entry["vanilla"], entry["livingworld"])
                total_diffs += len(entry["diffs"])
        elif args.edition == "bedrock":
            if args.mode in ("both", "vanilla-only"):
                entry["bds"] = run_bedrock_scenario(args.host, args.bds_port, sc)
            if args.mode in ("both", "livingworld-only"):
                entry["livingworld"] = run_bedrock_scenario(args.host, args.bedrock_port, sc)
                entry["expect_failures"] = check_expectations(sc, entry["livingworld"])
                total_diffs += len(entry["expect_failures"])
            if args.mode == "both":
                entry["diffs"] = diff_snapshots(entry["bds"], entry["livingworld"])
                total_diffs += len(entry["diffs"])
        else:  # crossplay: Java 26.3/777 vs Bedrock 26.66/2225 on LivingWorld
            entry["java"] = run_scenario_on_port(args.lw_port, sc, host=args.host)
            entry["bedrock"] = run_bedrock_scenario(args.host, args.bedrock_port, sc)
            entry["diffs"] = diff_snapshots(entry["java"], entry["bedrock"], cross_edition=True)
            total_diffs += len(entry["diffs"])
        results.append(entry)

    report = {
        "edition": args.edition,
        "java_protocol": JAVA_PROTOCOL,
        "bedrock_protocol": BEDROCK_PROTOCOL,
        "bedrock_version": BEDROCK_VERSION,
        "total_scenarios": len(results),
        "total_diffs": total_diffs,
        "results": results,
    }
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))
    sys.exit(0 if total_diffs == 0 else 1)


if __name__ == "__main__":
    main()
