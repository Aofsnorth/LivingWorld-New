#!/usr/bin/env python3
"""
LivingWorld-New Live Wire-Protocol Worldgen Parity Diff Tool (Java 26.3 / Protocol 777).

Launches BOTH:
  1. Official Vanilla Java 26.3 server (.cache/mc-26.3/server.jar) in Overworld mode
  2. LivingWorld server (livingworld.exe) in an isolated temp directory with SteelMC

Connects a headless Java 26.3 (Protocol 777) client to each server, teleports to (0, 120, 0),
captures live `LevelChunkWithLight` (CB 0x2E) packets over TCP, decodes all 24 sections
(98,304 block states + 1,536 3D biomes + heightmaps per chunk), and diffs LivingWorld
against Vanilla 26.3 across multiple seeds.

Usage:
  python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 --radius 2
  python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 1 20260326 --radius 2 --md-out docs/WORLDGEN_PARITY_REPORT.md
"""
from __future__ import annotations

import argparse
import collections
import concurrent.futures
import datetime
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
from pathlib import Path
from typing import Any

_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
_ORACLE_DIR = os.path.join(os.path.dirname(_SCRIPT_DIR), "oracle")
for _p in (_SCRIPT_DIR, _ORACLE_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from difftest import (  # noqa: E402
    JAVA_PROTOCOL,
    Java263Bot,
    decode_string,
    decode_varint_from_buf,
    encode_string,
    encode_varint,
)
from run_java_oracle import DEFAULT_JAR as DEFAULT_ORACLE_JAR, JavaOracleServer  # noqa: E402


DEFAULT_SEEDS = [12345, 42, 1337, 1, 20260326]
DEFAULT_MIN_PARITY = 95.0
SECTIONS_COUNT = 24
MIN_Y = -64
BLOCKS_PER_SECTION = 4096
BIOMES_PER_SECTION = 64
BLOCKS_PER_CHUNK = SECTIONS_COUNT * BLOCKS_PER_SECTION  # 98,304
BIOMES_PER_CHUNK = SECTIONS_COUNT * BIOMES_PER_SECTION  # 1,536


# ---------------------------------------------------------------------------
# Block state & biome name registries (from .cache/mc-26.3/generated/reports)
# ---------------------------------------------------------------------------
def load_block_state_map(blocks_json_path: Path) -> dict[int, str]:
    """Load Java 26.3 global block state ID -> canonical string map."""
    if not blocks_json_path.is_file():
        return {}
    raw = json.loads(blocks_json_path.read_text(encoding="utf-8"))
    id_to_name: dict[int, str] = {}
    for block_name, info in raw.items():
        for st in info.get("states", []):
            sid = int(st["id"])
            props = st.get("properties")
            if props:
                prop_str = ",".join(f"{k}={props[k]}" for k in sorted(props.keys()))
                id_to_name[sid] = f"{block_name}[{prop_str}]"
            else:
                id_to_name[sid] = block_name
    return id_to_name


def format_state_id(sid: int, state_map: dict[int, str]) -> str:
    return state_map.get(sid, f"state#{sid}")


# ---------------------------------------------------------------------------
# Protocol 777 (Java 26.3) LevelChunkWithLight (CB 0x2E) Decoder
# ---------------------------------------------------------------------------
def _decode_paletted_container(
    buf: bytes,
    pos: int,
    entry_count: int,
    max_indirect_bits: int,
    direct_bits_fallback: int,
) -> tuple[list[int], int]:
    """Decode a Java 26.3 PalettedContainer (no data-array length prefix)."""
    if pos >= len(buf):
        raise EOFError("Truncated PalettedContainer bpe")
    bpe = buf[pos]
    pos += 1

    if bpe == 0:
        val, pos = decode_varint_from_buf(buf, pos)
        return [val] * entry_count, pos

    palette: list[int] | None = None
    if bpe <= max_indirect_bits:
        pal_len, pos = decode_varint_from_buf(buf, pos)
        if pal_len <= 0:
            raise ValueError(f"Invalid PalettedContainer indirect palette length: {pal_len} (bpe={bpe})")
        palette = []
        for _ in range(pal_len):
            v, pos = decode_varint_from_buf(buf, pos)
            palette.append(v)
    else:
        if bpe > 64:
            raise ValueError(f"Invalid PalettedContainer bits-per-entry: {bpe}")

    per_long = 64 // bpe
    num_longs = (entry_count + per_long - 1) // per_long
    need_bytes = num_longs * 8
    if pos + need_bytes > len(buf):
        raise EOFError(
            f"Truncated PalettedContainer longs: need {need_bytes}, have {len(buf) - pos} (bpe={bpe})"
        )
    longs = struct.unpack_from(f">{num_longs}Q", buf, pos)
    pos += need_bytes

    mask = (1 << bpe) - 1
    out = [0] * entry_count
    idx = 0
    if palette is not None:
        pal_len = len(palette)
        for lv in longs:
            for j in range(per_long):
                if idx >= entry_count:
                    break
                pi = (lv >> (j * bpe)) & mask
                if pi >= pal_len:
                    raise ValueError(
                        f"Out-of-bounds PalettedContainer palette index {pi} >= palette length {pal_len} "
                        f"at entry {idx} (bpe={bpe})"
                    )
                out[idx] = palette[pi]
                idx += 1
    else:
        for lv in longs:
            for j in range(per_long):
                if idx >= entry_count:
                    break
                out[idx] = (lv >> (j * bpe)) & mask
                idx += 1

    return out, pos


def _decode_heightmap_9bit(longs: tuple[int, ...]) -> list[int]:
    """Decode 256 9-bit heightmap values packed 7 per u64 (37 longs for 384-block world)."""
    out: list[int] = []
    for lv in longs:
        for j in range(7):
            if len(out) >= 256:
                break
            out.append((lv >> (j * 9)) & 0x1FF)
    while len(out) < 256:
        out.append(0)
    return out


def decode_level_chunk_with_light(data: bytes) -> dict[str, Any]:
    """Decode Java 26.3 (Protocol 777) CB 0x2E LevelChunkWithLight payload."""
    if len(data) < 8:
        raise ValueError(f"Chunk packet too short: {len(data)} bytes")
    cx, cz = struct.unpack_from(">ii", data, 0)
    pos = 8

    # Protocol 777 heightmaps array: VarInt count, then (VarInt type, VarInt num_longs, long[])
    hm_count, pos = decode_varint_from_buf(data, pos)
    heightmaps: dict[int, list[int]] = {}
    for _ in range(hm_count):
        hm_type, pos = decode_varint_from_buf(data, pos)
        num_longs, pos = decode_varint_from_buf(data, pos)
        longs = struct.unpack_from(f">{num_longs}Q", data, pos)
        pos += num_longs * 8
        heightmaps[hm_type] = _decode_heightmap_9bit(longs)

    sec_data_len, pos = decode_varint_from_buf(data, pos)
    sec_buf = data[pos : pos + sec_data_len]
    if len(sec_buf) < sec_data_len:
        raise EOFError(f"Truncated section data: expected {sec_data_len}, got {len(sec_buf)}")

    spos = 0
    blocks: list[int] = []
    biomes: list[int] = []
    non_air_counts: list[int] = []
    fluid_counts: list[int] = []

    for _sec in range(SECTIONS_COUNT):
        if spos + 4 > len(sec_buf):
            raise EOFError(f"Truncated section header at section {_sec}/{SECTIONS_COUNT}")
        non_air, fluid_cnt = struct.unpack_from(">hh", sec_buf, spos)
        spos += 4
        non_air_counts.append(non_air)
        fluid_counts.append(fluid_cnt)

        sec_blocks, spos = _decode_paletted_container(
            sec_buf, spos, BLOCKS_PER_SECTION, max_indirect_bits=8, direct_bits_fallback=16
        )
        sec_biomes, spos = _decode_paletted_container(
            sec_buf, spos, BIOMES_PER_SECTION, max_indirect_bits=3, direct_bits_fallback=7
        )
        blocks.extend(sec_blocks)
        biomes.extend(sec_biomes)

    return {
        "cx": cx,
        "cz": cz,
        "heightmaps": heightmaps,
        "non_air_counts": non_air_counts,
        "fluid_counts": fluid_counts,
        "blocks": blocks,
        "biomes": biomes,
        "sec_bytes_used": spos,
        "sec_bytes_total": sec_data_len,
    }


# ---------------------------------------------------------------------------
# Chunk-Capturing Headless Java 26.3 Bot
# ---------------------------------------------------------------------------
class ChunkCaptureBot(Java263Bot):
    """Extends Java263Bot to capture biome registry IDs and decode LevelChunkWithLight."""

    def __init__(self, host: str, port: int, username: str = "DiffBot", view_dist: int = 8, timeout: float = 45.0):
        super().__init__(host, port, username=username, timeout=timeout)
        self.view_dist = view_dist
        self.chunks: dict[tuple[int, int], dict[str, Any]] = {}
        self.chunk_decode_errors: list[str] = []
        self.biome_registry: list[str] = []

    def login(self) -> bool:
        import uuid

        hs = (
            encode_varint(JAVA_PROTOCOL)
            + encode_string(self.host)
            + struct.pack(">H", self.port)
            + encode_varint(2)
        )
        self.send_packet(0x00, hs)
        self.state = "login"

        u = uuid.uuid3(uuid.NAMESPACE_DNS, f"OfflinePlayer:{self.username}")
        self.send_packet(0x00, encode_string(self.username) + u.bytes)

        deadline = time.time() + 45.0
        while self.state == "login" and time.time() < deadline:
            pid, data = self.recv_packet()
            if pid == 0x00:
                self.disconnected_reason = data.decode("utf-8", "ignore")
                return False
            elif pid == 0x03:
                self.compression_threshold, _ = decode_varint_from_buf(data, 0)
            elif pid == 0x02:
                self.send_packet(0x03, b"")
                self.state = "config"
                ci = (
                    encode_string("en_us")
                    + struct.pack(">b", max(2, min(32, self.view_dist)))
                    + encode_varint(0)
                    + b"\x01\x7f"
                    + encode_varint(1)
                    + b"\x00\x01"
                    + encode_varint(0)
                )
                self.send_packet(0x00, ci)

        while self.state == "config" and time.time() < deadline:
            pid, data = self.recv_packet()
            if pid == 0x02:
                self.disconnected_reason = data.decode("utf-8", "ignore")
                return False
            elif pid == 0x04:
                self.send_packet(0x04, data)
            elif pid == 0x05:
                self.send_packet(0x05, data)
            elif pid == 0x07:  # RegistryData (Config CB 0x07)
                self._maybe_capture_biome_registry(data)
            elif pid == 0x0F:
                self.send_packet(0x07, encode_varint(0))
            elif pid == 0x03:
                self.send_packet(0x03, b"")
                self.state = "play"

        return self.state == "play"

    def _maybe_capture_biome_registry(self, data: bytes) -> None:
        try:
            reg_id, pos = decode_string(data, 0)
            if reg_id != "minecraft:worldgen/biome":
                return
            count, pos = decode_varint_from_buf(data, pos)
            entries: list[str] = []
            # Each entry is: string entry_id + bool has_nbt (+ network NBT if true)
            # We only need entry_id; if has_nbt is true we skip via minimal NBT skip.
            for _ in range(count):
                eid, pos = decode_string(data, pos)
                entries.append(eid)
                has_nbt = data[pos]
                pos += 1
                if has_nbt:
                    pos = _skip_network_nbt(data, pos)
            self.biome_registry = entries
        except Exception as exc:
            self.chunk_decode_errors.append(f"Biome registry decode error: {exc}")

    def _handle_play_packet(self, pid: int, data: bytes):
        if pid == 0x2E:  # LevelChunkWithLight (46)
            self.packet_counts[str(pid)] = self.packet_counts.get(str(pid), 0) + 1
            self.chunks_received += 1
            try:
                decoded = decode_level_chunk_with_light(data)
                self.chunks[(decoded["cx"], decoded["cz"])] = decoded
            except Exception as exc:
                self.chunk_decode_errors.append(str(exc))
            return
        super()._handle_play_packet(pid, data)

    def wait_for_chunks(self, target_coords: set[tuple[int, int]], timeout_s: float = 25.0) -> int:
        deadline = time.time() + timeout_s
        while time.time() < deadline and self.state == "play":
            if target_coords.issubset(self.chunks.keys()):
                break
            self.pump(0.15)
        return len(target_coords.intersection(self.chunks.keys()))


def _skip_nbt_payload(buf: bytes, pos: int, tag: int) -> int:
    if tag == 1:
        return pos + 1
    if tag == 2:
        return pos + 2
    if tag == 3 or tag == 5:
        return pos + 4
    if tag == 4 or tag == 6:
        return pos + 8
    if tag == 7:
        n = struct.unpack_from(">i", buf, pos)[0]
        return pos + 4 + n
    if tag == 8:
        n = struct.unpack_from(">H", buf, pos)[0]
        return pos + 2 + n
    if tag == 9:
        et = buf[pos]
        n = struct.unpack_from(">i", buf, pos + 1)[0]
        pos += 5
        for _ in range(max(0, n)):
            pos = _skip_nbt_payload(buf, pos, et)
        return pos
    if tag == 10:
        while True:
            t = buf[pos]
            pos += 1
            if t == 0:
                return pos
            n = struct.unpack_from(">H", buf, pos)[0]
            pos += 2 + n
            pos = _skip_nbt_payload(buf, pos, t)
    if tag == 11:
        n = struct.unpack_from(">i", buf, pos)[0]
        return pos + 4 + 4 * n
    if tag == 12:
        n = struct.unpack_from(">i", buf, pos)[0]
        return pos + 4 + 8 * n
    raise ValueError(f"Unknown NBT tag {tag}")


def _skip_network_nbt(buf: bytes, pos: int) -> int:
    """Skip nameless root NBT tag (1.20.2+ network NBT)."""
    tag = buf[pos]
    pos += 1
    if tag == 0:
        return pos
    return _skip_nbt_payload(buf, pos, tag)


# ---------------------------------------------------------------------------
# Isolated LivingWorld Overworld Server Launcher
# ---------------------------------------------------------------------------
def _wait_tcp_open(host: str, port: int, timeout_s: float = 20.0) -> bool:
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.4):
                return True
        except OSError:
            time.sleep(0.15)
    return False


def _prepare_lw_overworld_dir(
    seed: int,
    port: int,
    view_dist: int,
    steel_dll: Path | None,
) -> str:
    workdir = tempfile.mkdtemp(prefix=f"lw_wgdiff_{seed}_")
    cfg_dir = os.path.join(workdir, "config")
    os.makedirs(cfg_dir, exist_ok=True)
    with open(os.path.join(cfg_dir, "ops.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("DiffBot\n")

    cfg_yml = f"""serverName: LivingWorld Worldgen Diff
motd: LivingWorld Worldgen Diff
pluginsDir: ""
defaultGamemode: 1
ops:
  - DiffBot
world:
  type: overworld
  seed: {seed}
  spawn:
    x: 0
    y: 120
    z: 0
    yaw: 0
    pitch: 0
  persistence: false
  directory: worlds
  autosaveSeconds: 0
  difficulty: peaceful
  spawnMobs: false
  spawnMode: java
  dayNightCycle: false
  alwaysDay: true
  weatherCycle: false
  locatorBar: false
java:
  bind: 127.0.0.1
  port: {port}
  onlineMode: false
  maxPlayers: 4
  viewDistance: {view_dist}
  simulationDistance: {view_dist}
  mineSkinAPIKey: ""
  skinSource: none
  bedrockHDSkins: false
bedrock:
  bind: 127.0.0.1
  port: 0
  authDisabled: true
  maxPlayers: 2
  viewDistance: 4
"""
    with open(os.path.join(cfg_dir, "config.yml"), "w", encoding="utf-8", newline="\n") as f:
        f.write(cfg_yml)

    if steel_dll and steel_dll.is_file():
        dst = os.path.join(workdir, steel_dll.name)
        try:
            os.link(str(steel_dll), dst)
        except OSError:
            shutil.copy2(str(steel_dll), dst)

    return workdir


def capture_livingworld_chunks(
    lw_bin: Path,
    seed: int,
    port: int,
    target_coords: set[tuple[int, int]],
    view_dist: int,
    steel_dll: Path | None,
    timeout_s: float = 30.0,
) -> tuple[dict[tuple[int, int], dict[str, Any]], list[str], list[str], float]:
    t0 = time.time()
    workdir = _prepare_lw_overworld_dir(seed, port, view_dist, steel_dll)
    proc: subprocess.Popen[bytes] | None = None
    try:
        proc = subprocess.Popen(
            [str(lw_bin.resolve()), "--port", str(port), "--offline"],
            cwd=workdir,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if not _wait_tcp_open("127.0.0.1", port, timeout_s=15.0):
            raise RuntimeError(f"LivingWorld failed to listen on port {port}")

        bot = ChunkCaptureBot("127.0.0.1", port, username="DiffBot", view_dist=view_dist)
        try:
            if not bot.login():
                raise RuntimeError(f"LivingWorld login failed: {bot.disconnected_reason}")
            bot.pump(0.4)
            bot.send_command("tp 0.5 120 0.5")
            bot.wait_for_chunks(target_coords, timeout_s=timeout_s)
            return bot.chunks, bot.biome_registry, bot.chunk_decode_errors, round(time.time() - t0, 2)
        finally:
            bot.close()
    finally:
        if proc is not None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    pass
        for _ in range(5):
            try:
                shutil.rmtree(workdir)
                break
            except OSError:
                time.sleep(0.1)
        else:
            shutil.rmtree(workdir, ignore_errors=True)


def capture_vanilla_chunks(
    jar_path: Path,
    seed: int,
    port: int,
    target_coords: set[tuple[int, int]],
    view_dist: int,
    timeout_s: float = 35.0,
) -> tuple[dict[tuple[int, int], dict[str, Any]], list[str], list[str], float]:
    t0 = time.time()
    with JavaOracleServer(
        jar_path=str(jar_path),
        seed=seed,
        port=port,
        level_type="minecraft:normal",
        gamemode="creative",
        difficulty="peaceful",
        memory="1G",
    ) as oracle:
        oracle.send_command("gamerule spawn_mobs false")
        oracle.send_command("gamerule advance_time false")
        oracle.send_command("gamerule advance_weather false")
        oracle.send_command("gamerule random_tick_speed 0")
        oracle.send_command("op DiffBot")

        bot = ChunkCaptureBot("127.0.0.1", port, username="DiffBot", view_dist=view_dist)
        try:
            if not bot.login():
                raise RuntimeError(f"Vanilla 26.3 login failed: {bot.disconnected_reason}")
            bot.pump(0.5)
            oracle.send_command("tp DiffBot 0.5 120 0.5")
            bot.wait_for_chunks(target_coords, timeout_s=timeout_s)
            return bot.chunks, bot.biome_registry, bot.chunk_decode_errors, round(time.time() - t0, 2)
        finally:
            bot.close()


# ---------------------------------------------------------------------------
# Chunk Comparison & Metrics
# ---------------------------------------------------------------------------
def hash_u32_array(vals: list[int]) -> str:
    h = hashlib.sha256()
    h.update(struct.pack(f"<{len(vals)}I", *vals))
    return h.hexdigest()


def y_band(y: int) -> str:
    if y < 0:
        return "deep(-64..-1)"
    if y < 60:
        return "underground(0..59)"
    if y < 128:
        return "surface(60..127)"
    return "sky(128..319)"


def compare_seed_chunks(
    seed: int,
    target_coords: list[tuple[int, int]],
    v_chunks: dict[tuple[int, int], dict[str, Any]],
    lw_chunks: dict[tuple[int, int], dict[str, Any]],
    v_biomes_reg: list[str],
    lw_biomes_reg: list[str],
    state_map: dict[int, str],
) -> dict[str, Any]:
    common = [c for c in target_coords if c in v_chunks and c in lw_chunks]

    exact_hash_matches = 0
    total_blocks = 0
    matching_blocks = 0
    cave_air_norm_matching = 0
    non_air_total = 0
    non_air_match = 0

    cave_air_ids = {sid for sid, name in state_map.items() if name in ("minecraft:cave_air", "minecraft:void_air")}
    air_like_ids = {0} | cave_air_ids

    total_biomes = 0
    matching_biomes = 0

    ws_total = 0
    ws_match = 0
    ws_abs_err = 0
    mb_total = 0
    mb_match = 0
    mb_abs_err = 0

    non_air_sec_total = 0
    non_air_sec_match = 0
    fluid_sec_total = 0
    fluid_sec_match = 0

    diff_pairs: collections.Counter[tuple[int, int]] = collections.Counter()
    biome_diff_pairs: collections.Counter[tuple[str, str]] = collections.Counter()
    y_band_diffs: collections.Counter[str] = collections.Counter()
    per_chunk_rows: list[dict[str, Any]] = []

    def biome_name(reg: list[str], bid: int) -> str:
        if 0 <= bid < len(reg):
            return reg[bid]
        return f"biome#{bid}"

    for cx, cz in common:
        vc = v_chunks[(cx, cz)]
        lc = lw_chunks[(cx, cz)]
        vb = vc["blocks"]
        lb = lc["blocks"]

        v_hash = hash_u32_array(vb)
        l_hash = hash_u32_array(lb)
        chunk_block_matches = 0
        if v_hash == l_hash:
            exact_hash_matches += 1
            chunk_block_matches = BLOCKS_PER_CHUNK
            matching_blocks += BLOCKS_PER_CHUNK
            cave_air_norm_matching += BLOCKS_PER_CHUNK
            for s in vb:
                if s not in air_like_ids:
                    non_air_total += 1
                    non_air_match += 1
        else:
            for idx, (vs, ls) in enumerate(zip(vb, lb)):
                if vs == ls:
                    chunk_block_matches += 1
                    matching_blocks += 1
                    cave_air_norm_matching += 1
                    if vs not in air_like_ids:
                        non_air_total += 1
                        non_air_match += 1
                else:
                    if vs in air_like_ids and ls in air_like_ids:
                        cave_air_norm_matching += 1
                    if vs not in air_like_ids or ls not in air_like_ids:
                        non_air_total += 1
                    diff_pairs[(vs, ls)] += 1
                    sec = idx >> 12
                    dy = (idx >> 8) & 0xF
                    y = MIN_Y + sec * 16 + dy
                    y_band_diffs[y_band(y)] += 1
        total_blocks += BLOCKS_PER_CHUNK

        # 3D biomes
        v_bio = vc["biomes"]
        l_bio = lc["biomes"]
        chunk_bio_matches = 0
        for vbi, lbi in zip(v_bio, l_bio):
            vn = biome_name(v_biomes_reg, vbi)
            ln = biome_name(lw_biomes_reg, lbi)
            if vn == ln:
                chunk_bio_matches += 1
                matching_biomes += 1
            else:
                biome_diff_pairs[(vn, ln)] += 1
        total_biomes += BIOMES_PER_CHUNK

        # Heightmaps: WORLD_SURFACE (1) and MOTION_BLOCKING (4)
        v_ws = vc["heightmaps"].get(1)
        l_ws = lc["heightmaps"].get(1)
        if v_ws and l_ws:
            for a, b in zip(v_ws, l_ws):
                ws_total += 1
                if a == b:
                    ws_match += 1
                else:
                    ws_abs_err += abs(a - b)
        v_mb = vc["heightmaps"].get(4)
        l_mb = lc["heightmaps"].get(4)
        if v_mb and l_mb:
            for a, b in zip(v_mb, l_mb):
                mb_total += 1
                if a == b:
                    mb_match += 1
                else:
                    mb_abs_err += abs(a - b)

        # Section non-air & fluid header counts
        for a, b in zip(vc["non_air_counts"], lc["non_air_counts"]):
            non_air_sec_total += 1
            if a == b:
                non_air_sec_match += 1
        for a, b in zip(vc["fluid_counts"], lc["fluid_counts"]):
            fluid_sec_total += 1
            if a == b:
                fluid_sec_match += 1

        per_chunk_rows.append(
            {
                "cx": cx,
                "cz": cz,
                "exact_hash": v_hash == l_hash,
                "block_match_pct": round(100.0 * chunk_block_matches / BLOCKS_PER_CHUNK, 4),
                "biome_match_pct": round(100.0 * chunk_bio_matches / BIOMES_PER_CHUNK, 4),
            }
        )

    return {
        "seed": seed,
        "target_chunks": len(target_coords),
        "vanilla_captured": len([c for c in target_coords if c in v_chunks]),
        "lw_captured": len([c for c in target_coords if c in lw_chunks]),
        "common_chunks": len(common),
        "exact_hash_matches": exact_hash_matches,
        "chunk_hash_match_pct": round(100.0 * exact_hash_matches / max(1, len(common)), 4),
        "matching_blocks": matching_blocks,
        "cave_air_norm_matching": cave_air_norm_matching,
        "total_blocks": total_blocks,
        "block_match_pct": round(100.0 * matching_blocks / max(1, total_blocks), 4),
        "cave_air_norm_match_pct": round(100.0 * cave_air_norm_matching / max(1, total_blocks), 4),
        "non_air_match_pct": round(100.0 * non_air_match / max(1, non_air_total), 4),
        "matching_biomes": matching_biomes,
        "total_biomes": total_biomes,
        "biome_match_pct": round(100.0 * matching_biomes / max(1, total_biomes), 4),
        "ws_heightmap_match_pct": round(100.0 * ws_match / max(1, ws_total), 4),
        "ws_heightmap_mae": round(ws_abs_err / max(1, ws_total), 4),
        "mb_heightmap_match_pct": round(100.0 * mb_match / max(1, mb_total), 4),
        "mb_heightmap_mae": round(mb_abs_err / max(1, mb_total), 4),
        "section_non_air_match_pct": round(100.0 * non_air_sec_match / max(1, non_air_sec_total), 4),
        "section_fluid_match_pct": round(100.0 * fluid_sec_match / max(1, fluid_sec_total), 4),
        "y_band_diffs": dict(y_band_diffs),
        "top_block_diffs": [
            {
                "vanilla_id": vs,
                "lw_id": ls,
                "vanilla": format_state_id(vs, state_map),
                "lw": format_state_id(ls, state_map),
                "count": cnt,
            }
            for (vs, ls), cnt in diff_pairs.most_common(10)
        ],
        "top_biome_diffs": [
            {"vanilla": vn, "lw": ln, "count": cnt}
            for (vn, ln), cnt in biome_diff_pairs.most_common(10)
        ],
        "per_chunk": per_chunk_rows,
    }


def render_markdown_report(report: dict[str, Any], cmd_str: str) -> str:
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = [
        "# LivingWorld-New Live Worldgen Parity Diff Report (Java 26.3 / Protocol 777)",
        "",
        f"- **Generated (UTC):** {now}",
        f"- **Protocol:** Java 26.3 (Protocol `{JAVA_PROTOCOL}`, live `LevelChunkWithLight` CB `0x2E` wire capture)",
        f"- **Oracle Server:** Official Vanilla Java `26.3` (`{report['jar']}`, `level-type=minecraft:normal`)",
        f"- **Candidate Server:** `{report['lw_bin']}` (`world.type=overworld`, `steel_bridge.dll`)",
        f"- **Grid:** `{report['seeds_tested']}` seeds × `{report['target_chunks_per_seed']}` chunks (`cx, cz in -{report['radius']}..{report['radius']}`) = `{report['total_common_chunks']}` compared chunks",
        f"- **Elapsed:** `{report['elapsed_s']:.2f}s`",
        "",
        "## Reproduction Command",
        "",
        "```bash",
        cmd_str,
        "```",
        "",
        "## Aggregate Parity Summary",
        "",
        "| Metric | Value |",
        "| :--- | ---: |",
        f"| Compared Chunks (`Vanilla ∩ LivingWorld`) | `{report['total_common_chunks']}` / `{report['total_target_chunks']}` |",
        f"| Exact SHA-256 Block-State Chunk Matches | `{report['exact_hash_matches']}` / `{report['total_common_chunks']}` (`{report['chunk_hash_match_pct']:.4f}%`) |",
        f"| Block-State Agreement (exact, all 98,304 blocks/chunk) | `{report['matching_blocks']:,}` / `{report['total_blocks']:,}` (`{report['block_match_pct']:.4f}%`) |",
        f"| Block-State Agreement (`cave_air`/`void_air` normalized) | `{report['cave_air_norm_matching']:,}` / `{report['total_blocks']:,}` (`{report['cave_air_norm_match_pct']:.4f}%`) |",
        f"| 3D Biome Agreement (1,536 cells/chunk) | `{report['matching_biomes']:,}` / `{report['total_biomes']:,}` (`{report['biome_match_pct']:.4f}%`) |",
        f"| `WORLD_SURFACE` Heightmap Exact Match | `{report['ws_heightmap_match_pct']:.4f}%` (MAE `{report['ws_heightmap_mae']:.4f}` blocks) |",
        f"| `MOTION_BLOCKING` Heightmap Exact Match | `{report['mb_heightmap_match_pct']:.4f}%` (MAE `{report['mb_heightmap_mae']:.4f}` blocks) |",
        f"| Section `non_air` Header Count Match | `{report['section_non_air_match_pct']:.4f}%` |",
        f"| Section `fluid_count` Header Match | `{report['section_fluid_match_pct']:.4f}%` |",
        f"| Wire Packet Decode Errors (Vanilla / LW) | `{report['vanilla_decode_errors']}` / `{report['lw_decode_errors']}` |",
        "",
        "## Per-Seed Breakdown",
        "",
        "| Seed | Chunks (V / LW / Common) | Exact Hash | Block Match % | Non-Air Match % | 3D Biome Match % | `WORLD_SURFACE` Match % | `MOTION_BLOCKING` Match % |",
        "| ---: | :---: | :---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for s in report["per_seed"]:
        lines.append(
            f"| `{s['seed']}` | `{s['vanilla_captured']}` / `{s['lw_captured']}` / `{s['common_chunks']}` "
            f"| `{s['exact_hash_matches']}/{s['common_chunks']}` "
            f"| `{s['block_match_pct']:.4f}%` "
            f"| `{s['non_air_match_pct']:.4f}%` "
            f"| `{s['biome_match_pct']:.4f}%` "
            f"| `{s['ws_heightmap_match_pct']:.4f}%` "
            f"| `{s['mb_heightmap_match_pct']:.4f}%` |"
        )

    if report["y_band_diffs"]:
        lines.extend(
            [
                "",
                "## Block-State Diff Distribution by Y-Band",
                "",
                "| Y-Band | Differing Blocks | Share of Diffs |",
                "| :--- | ---: | ---: |",
            ]
        )
        total_diffs = max(1, report["total_blocks"] - report["matching_blocks"])
        for band in ["deep(-64..-1)", "underground(0..59)", "surface(60..127)", "sky(128..319)"]:
            cnt = report["y_band_diffs"].get(band, 0)
            lines.append(f"| `{band}` | `{cnt:,}` | `{100.0 * cnt / total_diffs:.2f}%` |")

    if report["top_block_diffs"]:
        lines.extend(
            [
                "",
                "## Top Block-State Differences (Vanilla 26.3 vs LivingWorld)",
                "",
                "| Count | Vanilla 26.3 State | LivingWorld State |",
                "| ---: | :--- | :--- |",
            ]
        )
        for d in report["top_block_diffs"][:15]:
            lines.append(f"| `{d['count']:,}` | `{d['vanilla']}` (`{d['vanilla_id']}`) | `{d['lw']}` (`{d['lw_id']}`) |")

    if report["top_biome_diffs"]:
        lines.extend(
            [
                "",
                "## Top 3D Biome Differences (Vanilla 26.3 vs LivingWorld)",
                "",
                "| Count | Vanilla 26.3 Biome | LivingWorld Biome |",
                "| ---: | :--- | :--- |",
            ]
        )
        for d in report["top_biome_diffs"][:10]:
            lines.append(f"| `{d['count']:,}` | `{d['vanilla']}` | `{d['lw']}` |")
    else:
        lines.extend(["", "## 3D Biome Differences", "", "Zero 3D biome differences across all compared chunks."])

    lines.append("")
    return "\n".join(lines)


def evaluate_parity_gate(
    report: dict[str, Any],
    min_parity: float = DEFAULT_MIN_PARITY,
) -> tuple[bool, list[str]]:
    """Fail-closed parity gate over aggregate worldgen diff metrics."""
    failures: list[str] = []
    if not (0.0 < min_parity <= 100.0):
        failures.append(f"Invalid min_parity threshold: {min_parity} (must be in (0, 100])")
        return False, failures

    total_target = int(report.get("total_target_chunks", 0))
    total_common = int(report.get("total_common_chunks", 0))
    if total_target <= 0 or total_common <= 0:
        failures.append(f"No chunks compared (common={total_common}, target={total_target})")
    elif total_common != total_target:
        failures.append(f"Incomplete chunk capture: compared {total_common}/{total_target} target chunks")

    v_errs = int(report.get("vanilla_decode_errors", 0))
    lw_errs = int(report.get("lw_decode_errors", 0))
    if v_errs > 0:
        failures.append(f"Vanilla chunk decode errors: {v_errs}")
    if lw_errs > 0:
        failures.append(f"LivingWorld chunk decode errors: {lw_errs}")

    for key, label in (
        ("block_match_pct", "Block-state parity"),
        ("biome_match_pct", "3D Biome parity"),
        ("ws_heightmap_match_pct", "WORLD_SURFACE heightmap parity"),
        ("mb_heightmap_match_pct", "MOTION_BLOCKING heightmap parity"),
    ):
        val = float(report.get(key, 0.0))
        if val <= 0.0 or val < min_parity:
            failures.append(f"{label} {val:.4f}% < min_parity {min_parity:.4f}%")

    return len(failures) == 0, failures


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Live Java 26.3 (Protocol 777) Worldgen Parity Diff Tool vs Vanilla server.jar"
    )
    ap.add_argument("--seeds", type=int, nargs="+", default=DEFAULT_SEEDS, help="World seeds to compare")
    ap.add_argument("--radius", type=int, default=2, help="Chunk radius around (0,0) (default: 2 => 5x5=25 chunks)")
    ap.add_argument("--lw-bin", type=Path, default=Path("./livingworld.exe"), help="Path to LivingWorld binary")
    ap.add_argument("--jar", type=Path, default=Path(DEFAULT_ORACLE_JAR), help="Path to Vanilla 26.3 server.jar")
    ap.add_argument(
        "--steel-dll",
        type=Path,
        default=Path("src/native/steel_bridge.dll"),
        help="Path to steel_bridge.dll/.so copied into isolated LW workdir",
    )
    ap.add_argument(
        "--blocks-json",
        type=Path,
        default=Path(".cache/mc-26.3/generated/reports/blocks.json"),
        help="Path to Minecraft 26.3 blocks.json for human-readable state names",
    )
    ap.add_argument("--lw-port", type=int, default=25801, help="Base TCP port for LivingWorld")
    ap.add_argument("--vanilla-port", type=int, default=25802, help="Base TCP port for Vanilla 26.3")
    ap.add_argument("--timeout", type=float, default=35.0, help="Chunk capture timeout per server (seconds)")
    ap.add_argument(
        "--min-parity",
        type=float,
        default=DEFAULT_MIN_PARITY,
        help=f"Minimum required block/biome/heightmap parity %% in (0, 100] (default: {DEFAULT_MIN_PARITY})",
    )
    ap.add_argument("--json-out", type=Path, default=None, help="Optional JSON report output path")
    ap.add_argument("--md-out", type=Path, default=None, help="Optional Markdown report output path")
    args = ap.parse_args(argv)

    if not (0.0 < args.min_parity <= 100.0):
        print(f"[ERROR] --min-parity must be in (0, 100], got: {args.min_parity}", file=sys.stderr)
        return 2

    if not args.jar.is_file():
        print(f"[ERROR] Vanilla 26.3 server.jar not found: {args.jar}", file=sys.stderr)
        return 2
    if not args.lw_bin.is_file():
        print(f"[ERROR] LivingWorld binary not found: {args.lw_bin}", file=sys.stderr)
        return 2

    state_map = load_block_state_map(args.blocks_json)
    target_coords_list = [
        (cx, cz) for cz in range(-args.radius, args.radius + 1) for cx in range(-args.radius, args.radius + 1)
    ]
    target_coords_set = set(target_coords_list)
    view_dist = max(6, args.radius + 3)

    t_start = time.time()
    print(
        f"=== LivingWorld Live Wire-Protocol Worldgen Parity Diff vs Vanilla 26.3 ===\n"
        f"Oracle:  {args.jar}\n"
        f"LW Bin:  {args.lw_bin}\n"
        f"Seeds:   {args.seeds} ({len(args.seeds)} seeds x {len(target_coords_list)} chunks = "
        f"{len(args.seeds) * len(target_coords_list)} chunks, view_dist={view_dist})",
        flush=True,
    )

    per_seed: list[dict[str, Any]] = []
    agg_block_diffs: collections.Counter[tuple[int, int]] = collections.Counter()
    agg_biome_diffs: collections.Counter[tuple[str, str]] = collections.Counter()
    agg_y_bands: collections.Counter[str] = collections.Counter()
    v_decode_errs = 0
    lw_decode_errs = 0

    for idx, seed in enumerate(args.seeds):
        lw_port = args.lw_port + idx * 2
        v_port = args.vanilla_port + idx * 2

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pair_ex:
            v_fut = pair_ex.submit(
                capture_vanilla_chunks, args.jar, seed, v_port, target_coords_set, view_dist, args.timeout
            )
            lw_fut = pair_ex.submit(
                capture_livingworld_chunks,
                args.lw_bin,
                seed,
                lw_port,
                target_coords_set,
                view_dist,
                args.steel_dll,
                args.timeout,
            )
            v_chunks, v_biomes_reg, v_errs, v_sec = v_fut.result()
            lw_chunks, lw_biomes_reg, lw_errs, lw_sec = lw_fut.result()
        v_decode_errs += len(v_errs)
        lw_decode_errs += len(lw_errs)

        res = compare_seed_chunks(
            seed, target_coords_list, v_chunks, lw_chunks, v_biomes_reg, lw_biomes_reg, state_map
        )
        res["vanilla_elapsed_s"] = v_sec
        res["lw_elapsed_s"] = lw_sec
        res["vanilla_decode_errors"] = v_errs[:5]
        res["lw_decode_errors"] = lw_errs[:5]
        per_seed.append(res)

        for d in res["top_block_diffs"]:
            agg_block_diffs[(d["vanilla_id"], d["lw_id"])] += d["count"]
        for d in res["top_biome_diffs"]:
            agg_biome_diffs[(d["vanilla"], d["lw"])] += d["count"]
        for band, cnt in res["y_band_diffs"].items():
            agg_y_bands[band] += cnt

        print(
            f"  seed={seed:>10d} | chunks={res['common_chunks']:2d}/{res['target_chunks']:2d} "
            f"| hash={res['exact_hash_matches']:2d}/{res['common_chunks']:2d} "
            f"| blocks={res['block_match_pct']:7.4f}% "
            f"| biomes={res['biome_match_pct']:7.4f}% "
            f"| ws_hm={res['ws_heightmap_match_pct']:6.2f}% "
            f"| (V:{v_sec:.1f}s LW:{lw_sec:.1f}s)",
            flush=True,
        )

    total_common = sum(s["common_chunks"] for s in per_seed)
    total_target = sum(s["target_chunks"] for s in per_seed)
    exact_matches = sum(s["exact_hash_matches"] for s in per_seed)
    matching_blocks = sum(s["matching_blocks"] for s in per_seed)
    cave_air_norm_matching = sum(s["cave_air_norm_matching"] for s in per_seed)
    total_blocks = sum(s["total_blocks"] for s in per_seed)
    matching_biomes = sum(s["matching_biomes"] for s in per_seed)
    total_biomes = sum(s["total_biomes"] for s in per_seed)

    ws_pct = round(sum(s["ws_heightmap_match_pct"] for s in per_seed) / max(1, len(per_seed)), 4)
    ws_mae = round(sum(s["ws_heightmap_mae"] for s in per_seed) / max(1, len(per_seed)), 4)
    mb_pct = round(sum(s["mb_heightmap_match_pct"] for s in per_seed) / max(1, len(per_seed)), 4)
    mb_mae = round(sum(s["mb_heightmap_mae"] for s in per_seed) / max(1, len(per_seed)), 4)
    sec_na_pct = round(sum(s["section_non_air_match_pct"] for s in per_seed) / max(1, len(per_seed)), 4)
    sec_fl_pct = round(sum(s["section_fluid_match_pct"] for s in per_seed) / max(1, len(per_seed)), 4)

    elapsed = round(time.time() - t_start, 2)
    report = {
        "jar": str(args.jar),
        "lw_bin": str(args.lw_bin),
        "seeds": args.seeds,
        "seeds_tested": len(args.seeds),
        "radius": args.radius,
        "target_chunks_per_seed": len(target_coords_list),
        "total_target_chunks": total_target,
        "total_common_chunks": total_common,
        "exact_hash_matches": exact_matches,
        "chunk_hash_match_pct": round(100.0 * exact_matches / max(1, total_common), 4),
        "matching_blocks": matching_blocks,
        "cave_air_norm_matching": cave_air_norm_matching,
        "total_blocks": total_blocks,
        "block_match_pct": round(100.0 * matching_blocks / max(1, total_blocks), 4),
        "cave_air_norm_match_pct": round(100.0 * cave_air_norm_matching / max(1, total_blocks), 4),
        "matching_biomes": matching_biomes,
        "total_biomes": total_biomes,
        "biome_match_pct": round(100.0 * matching_biomes / max(1, total_biomes), 4),
        "ws_heightmap_match_pct": ws_pct,
        "ws_heightmap_mae": ws_mae,
        "mb_heightmap_match_pct": mb_pct,
        "mb_heightmap_mae": mb_mae,
        "section_non_air_match_pct": sec_na_pct,
        "section_fluid_match_pct": sec_fl_pct,
        "vanilla_decode_errors": v_decode_errs,
        "lw_decode_errors": lw_decode_errs,
        "elapsed_s": elapsed,
        "y_band_diffs": dict(agg_y_bands),
        "top_block_diffs": [
            {
                "vanilla_id": vs,
                "lw_id": ls,
                "vanilla": format_state_id(vs, state_map),
                "lw": format_state_id(ls, state_map),
                "count": cnt,
            }
            for (vs, ls), cnt in agg_block_diffs.most_common(15)
        ],
        "top_biome_diffs": [
            {"vanilla": vn, "lw": ln, "count": cnt}
            for (vn, ln), cnt in agg_biome_diffs.most_common(10)
        ],
        "per_seed": per_seed,
    }

    print("\n=== SUMMARY ===")
    print(f"Compared chunks:        {total_common}/{total_target}")
    print(f"Exact SHA-256 matches:  {exact_matches}/{total_common} ({report['chunk_hash_match_pct']:.4f}%)")
    print(f"Block-state agreement:  {matching_blocks:,}/{total_blocks:,} ({report['block_match_pct']:.4f}%)")
    print(f"3D Biome agreement:     {matching_biomes:,}/{total_biomes:,} ({report['biome_match_pct']:.4f}%)")
    print(f"WORLD_SURFACE HM match: {ws_pct:.4f}% (MAE={ws_mae:.4f})")
    print(f"MOTION_BLOCKING HM:     {mb_pct:.4f}% (MAE={mb_mae:.4f})")
    print(f"Section non_air match:  {sec_na_pct:.4f}%")
    print(f"Decode errors (V / LW): {v_decode_errs} / {lw_decode_errs}")
    print(f"Elapsed:                {elapsed:.2f}s")
    if report["top_block_diffs"]:
        print("Top block-state diffs:")
        for d in report["top_block_diffs"][:5]:
            print(f"  {d['count']:>8,d}x  vanilla={d['vanilla']}  vs  lw={d['lw']}")

    gate_ok, gate_failures = evaluate_parity_gate(report, min_parity=args.min_parity)
    report["min_parity_pct"] = args.min_parity
    report["parity_passed"] = gate_ok
    report["parity_failures"] = gate_failures

    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(f"Wrote JSON report: {args.json_out}")

    if args.md_out:
        args.md_out.parent.mkdir(parents=True, exist_ok=True)
        cmd_str = "python " + " ".join(sys.argv)
        args.md_out.write_text(render_markdown_report(report, cmd_str), encoding="utf-8")
        print(f"Wrote Markdown report: {args.md_out}")

    if not gate_ok:
        for reason in gate_failures:
            print(f"[PARITY FAIL] {reason}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
