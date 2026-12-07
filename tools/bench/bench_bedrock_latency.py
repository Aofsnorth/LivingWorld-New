#!/usr/bin/env python3
"""Bedrock 26.66 (Protocol 2225) latency, chunk streaming & queue-pacing verifier.

Supports two execution modes:
  1. Offline deterministic self-test (`--self-test`):
     Verifies latency percentile calculations (p50/p95/p99), Protocol 2225 / NetherNet
     wire framing codecs, chunk-streaming queue pacing & batch-splitting invariants, and
     static alignment with LivingWorld-New's Bedrock 26.66 / NetherNet implementation.
     Requires zero external Mojang binaries or live sockets.
  2. Live server benchmark (`--binary <path>`):
     Spawns a LivingWorld-New server on `--port` (default 23000; Java on port+1),
     connects a headless Bedrock 26.66 (Protocol 2225) client, streams initial and
     movement chunks, and reports join latency, chunk delivery latency (p50/p95/p99),
     chunk throughput, queue pacing, and server MSPT from `--bench-metrics`.

Usage:
  python -X utf8 tools/bench/bench_bedrock_latency.py --self-test
  python -X utf8 tools/bench/bench_bedrock_latency.py --self-test --json --out .cache/tmp/W13-BL10/self_test.json
  python -X utf8 tools/bench/bench_bedrock_latency.py --binary livingworld.exe --port 23000 --ticks 200 --json
"""

from __future__ import annotations

import argparse
from collections import deque
from dataclasses import asdict, dataclass
import json
import math
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile
import time
from typing import Any
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bench_mspt import EXECUTION_SLOTS, build_provenance, compute_dispersion  # noqa: E402


# ---------------------------------------------------------------------------
# Bedrock 26.66 (Protocol 2225) & NetherNet Constants
# ---------------------------------------------------------------------------
BEDROCK_PROTOCOL = 2225
BEDROCK_WIRE_GAME_VERSION = "1.26.66"
DEFAULT_PORT = 23000
TICK_INTERVAL_MS = 50.0
DEFAULT_PUMP_BUDGET_NS = 8_000_000
DEFAULT_MAX_NEW_CHUNKS_PER_BATCH = 2
DEFAULT_DTLS_SCTP_SEG_MAX = 1100
NETHERNET_MAX_SEGMENTS = 256
NETHERNET_SILENT_DROP_BYTES = DEFAULT_DTLS_SCTP_SEG_MAX * NETHERNET_MAX_SEGMENTS  # 281,600 B
TARGET_SUBCHUNK_BATCH_CAP_BYTES = 65_536

# Protocol 2225 packet IDs relevant to handshake, chunk streaming, and subchunks
PK_LOGIN = 0x01
PK_PLAY_STATUS = 0x02
PK_RESOURCE_PACKS_INFO = 0x06
PK_RESOURCE_PACK_STACK = 0x07
PK_START_GAME = 0x0B
PK_LEVEL_CHUNK = 0x3A
PK_REQUEST_CHUNK_RADIUS = 0x45
PK_CHUNK_RADIUS_UPDATED = 0x46
PK_NET_CHUNK_PUBLISHER_UPDATE = 0x79
PK_NETWORK_SETTINGS = 0x8F
PK_PLAYER_AUTH_INPUT = 0x90
PK_SUB_CHUNK = 0xAE
PK_SUB_CHUNK_REQUEST = 0xAF
PK_REQUEST_NETWORK_SETTINGS = 0xC1

TICK_METRIC_RE = re.compile(
    r"(?:LW_BENCH|BENCH_TICK)\s+tick=(\d+)\s+work_(ns|us)=(\d+)"
)


# ---------------------------------------------------------------------------
# Deterministic Statistics Helpers
# ---------------------------------------------------------------------------
def percentile(values: list[float], pct: float) -> float:
    """Compute linear-interpolated percentile (0..100) deterministically."""
    if not values:
        return 0.0
    ordered = sorted(float(v) for v in values)
    if len(ordered) == 1:
        return ordered[0]
    rank = (max(0.0, min(100.0, pct)) / 100.0) * (len(ordered) - 1)
    lo = int(math.floor(rank))
    hi = int(math.ceil(rank))
    if lo == hi:
        return ordered[lo]
    frac = rank - lo
    return ordered[lo] + (ordered[hi] - ordered[lo]) * frac


def summarize_latencies_ms(samples_ms: list[float]) -> dict[str, Any]:
    """Return deterministic latency distribution metrics in milliseconds."""
    if not samples_ms:
        return {
            "count": 0,
            "min_ms": 0.0,
            "p25_ms": 0.0,
            "p50_ms": 0.0,
            "p75_ms": 0.0,
            "p95_ms": 0.0,
            "p99_ms": 0.0,
            "max_ms": 0.0,
            "mean_ms": 0.0,
            "stdev_ms": 0.0,
            "iqr_ms": 0.0,
            "cv": 0.0,
        }
    ordered = sorted(float(v) for v in samples_ms)
    disp = compute_dispersion(ordered, digits=3)
    return {
        "count": len(ordered),
        "min_ms": round(ordered[0], 3),
        "p25_ms": disp["p25"],
        "p50_ms": round(percentile(ordered, 50.0), 3),
        "p75_ms": disp["p75"],
        "p95_ms": round(percentile(ordered, 95.0), 3),
        "p99_ms": round(percentile(ordered, 99.0), 3),
        "max_ms": round(ordered[-1], 3),
        "mean_ms": round(statistics.fmean(ordered), 3),
        "stdev_ms": disp["stdev"],
        "iqr_ms": disp["iqr"],
        "cv": disp["cv"],
    }


# ---------------------------------------------------------------------------
# Bedrock 26.66 / NetherNet Wire Framing Codecs (Pure Python, Offline-Safe)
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
    while pos < len(buf) and shift < 35:
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            return val, pos
        shift += 7
    raise ValueError("Truncated or overflowing VarUInt32")


def encode_zigzag32(val: int) -> bytes:
    zz = ((val << 1) ^ (val >> 31)) & 0xFFFFFFFF
    return encode_varuint32(zz)


def decode_zigzag32(buf: bytes, pos: int = 0) -> tuple[int, int]:
    zz, pos = decode_varuint32(buf, pos)
    return (zz >> 1) ^ -(zz & 1), pos


def pack_nethernet_batch(
    packets: list[tuple[int, bytes]],
    compression_threshold: int = 256,
    seg_max: int = DEFAULT_DTLS_SCTP_SEG_MAX,
) -> list[bytes]:
    """Pack Protocol 2225 packets into NetherNet reliable segments (no RakNet 0xFE)."""
    raw = bytearray()
    for pid, body in packets:
        frame = encode_varuint32(pid) + body
        raw.extend(encode_varuint32(len(frame)))
        raw.extend(frame)
    raw_bytes = bytes(raw)
    if compression_threshold > 0 and len(raw_bytes) >= compression_threshold:
        comp = zlib.compressobj(level=1, wbits=-15)
        wire = b"\x00" + comp.compress(raw_bytes) + comp.flush()
    else:
        wire = b"\xff" + raw_bytes

    payload_max = max(1, seg_max - 1)  # 1 byte reserved for fragment countdown
    total_segs = max(1, math.ceil(len(wire) / payload_max))
    if total_segs > NETHERNET_MAX_SEGMENTS:
        raise ValueError(
            f"NetherNet batch requires {total_segs} segments (> {NETHERNET_MAX_SEGMENTS})"
        )
    segments: list[bytes] = []
    for idx in range(total_segs):
        rem = total_segs - 1 - idx
        chunk = wire[idx * payload_max : (idx + 1) * payload_max]
        segments.append(bytes([rem]) + chunk)
    return segments


def unpack_nethernet_batch(segments: list[bytes]) -> list[tuple[int, bytes]]:
    """Reassemble NetherNet descending-countdown segments and decode Protocol 2225 batch."""
    if not segments:
        raise ValueError("Empty NetherNet segment list")
    reasm = bytearray()
    expected_rem = segments[0][0]
    for seg in segments:
        if not seg:
            raise ValueError("Empty NetherNet segment")
        rem = seg[0]
        if rem != expected_rem:
            raise ValueError(f"Fragment countdown mismatch: got {rem}, expected {expected_rem}")
        reasm.extend(seg[1:])
        expected_rem -= 1
    if expected_rem != -1:
        raise ValueError("Incomplete NetherNet fragment sequence")

    wire = bytes(reasm)
    if not wire:
        raise ValueError("Empty NetherNet batch payload")
    algo, body = wire[0], wire[1:]
    if algo == 0x00:
        batch = zlib.decompress(body, wbits=-15)
    elif algo == 0xFF:
        batch = body
    else:
        raise ValueError(f"Unsupported Bedrock batch compression algorithm: {algo}")

    packets: list[tuple[int, bytes]] = []
    pos = 0
    while pos < len(batch):
        pkt_len, pos = decode_varuint32(batch, pos)
        if pkt_len <= 0 or pos + pkt_len > len(batch):
            raise ValueError("Invalid Bedrock packet frame length")
        frame = batch[pos : pos + pkt_len]
        pos += pkt_len
        pid, body_pos = decode_varuint32(frame, 0)
        packets.append((pid, frame[body_pos:]))
    return packets


# ---------------------------------------------------------------------------
# Deterministic Chunk Streaming & Queue Pacing Simulator
# ---------------------------------------------------------------------------
@dataclass(frozen=True)
class PacingConfig:
    view_distance: int = 8
    pump_budget_ns: int = DEFAULT_PUMP_BUDGET_NS
    max_new_chunks_per_batch: int = DEFAULT_MAX_NEW_CHUNKS_PER_BATCH
    max_send_per_tick: int = 16
    queue_capacity: int = 1024
    subchunks_per_chunk: int = 10
    subchunk_batch_limit: int = 16
    avg_subchunk_bytes: int = 1480
    cached_chunk_encode_us: int = 180
    new_chunk_gen_us: int = 2400
    subchunk_encode_us: int = 85
    base_network_rtt_ms: float = 4.0
    movement_steps: int = 8


def spiral_chunks(center_cx: int, center_cz: int, radius: int) -> list[tuple[int, int]]:
    """Generate deterministic distance-ordered (cx, cz) coordinates within [-radius, radius]."""
    coords = [
        (center_cx + dx, center_cz + dz)
        for dx in range(-radius, radius + 1)
        for dz in range(-radius, radius + 1)
    ]
    coords.sort(key=lambda c: ((c[0] - center_cx) ** 2 + (c[1] - center_cz) ** 2, c[0], c[1]))
    return coords


def simulate_chunk_streaming(cfg: PacingConfig) -> dict[str, Any]:
    """Run a deterministic offline simulation of Bedrock 26.66 chunk & subchunk streaming."""
    queue: deque[tuple[int, int, int]] = deque()
    queued_set: set[tuple[int, int]] = set()
    loaded_world: set[tuple[int, int]] = set()
    sent_chunks: set[tuple[int, int]] = set()

    # Pre-warm a 3x3 spawn area (cached chunks)
    for cx, cz in spiral_chunks(0, 0, 1):
        loaded_world.add((cx, cz))

    chunks_enqueued = 0
    chunks_deduped = 0
    chunks_dropped = 0
    chunks_pruned = 0
    queue_high_water = 0

    def enqueue(cx: int, cz: int, tick: int) -> None:
        nonlocal chunks_enqueued, chunks_deduped, chunks_dropped, queue_high_water
        coord = (cx, cz)
        if coord in sent_chunks or coord in queued_set:
            chunks_deduped += 1
            return
        if len(queue) >= cfg.queue_capacity:
            chunks_dropped += 1
            return
        queue.append((cx, cz, tick))
        queued_set.add(coord)
        chunks_enqueued += 1
        if len(queue) > queue_high_water:
            queue_high_water = len(queue)

    def prune_out_of_range(center_cx: int, center_cz: int) -> None:
        nonlocal chunks_pruned
        kept: deque[tuple[int, int, int]] = deque()
        while queue:
            cx, cz, enq_tick = queue.popleft()
            if abs(cx - center_cx) <= cfg.view_distance and abs(cz - center_cz) <= cfg.view_distance:
                kept.append((cx, cz, enq_tick))
            else:
                queued_set.discard((cx, cz))
                chunks_pruned += 1
        queue.extend(kept)

    # Initial join spiral at (0, 0)
    center_cx, center_cz = 0, 0
    for cx, cz in spiral_chunks(center_cx, center_cz, cfg.view_distance):
        enqueue(cx, cz, 0)

    tick_work_ms: list[float] = []
    chunk_delivery_ms: list[float] = []
    subchunk_rtt_ms: list[float] = []
    chunks_per_tick_series: list[int] = []

    ticks_throttled = 0
    total_chunks_sent = 0
    total_subchunks_sent = 0
    total_subchunk_batches = 0
    total_bytes_sent = 0
    max_subchunk_batch_bytes = 0
    oversize_drops = 0
    tick = 0
    moves_done = 0

    # Run until queue drains after all deterministic movement steps (hard safety cap)
    while (queue or moves_done < cfg.movement_steps) and tick < 2000:
        # Advance player by 1 chunk every 10 ticks to test movement border streaming & dedup
        if tick > 0 and tick % 10 == 0 and moves_done < cfg.movement_steps:
            center_cx += 1
            moves_done += 1
            prune_out_of_range(center_cx, center_cz)
            for cx, cz in spiral_chunks(center_cx, center_cz, cfg.view_distance):
                enqueue(cx, cz, tick)

        work_ns = 0
        sent_this_tick = 0
        new_gen_this_tick = 0
        throttled = False

        while sent_this_tick < cfg.max_send_per_tick and queue:
            if sent_this_tick > 0 and work_ns >= cfg.pump_budget_ns:
                throttled = True
                break
            cx, cz, enq_tick = queue[0]
            already_loaded = (cx, cz) in loaded_world
            if not already_loaded and new_gen_this_tick >= cfg.max_new_chunks_per_batch and sent_this_tick > 0:
                throttled = True
                break

            queue.popleft()
            queued_set.discard((cx, cz))
            if already_loaded:
                chunk_us = cfg.cached_chunk_encode_us
            else:
                chunk_us = cfg.new_chunk_gen_us + cfg.cached_chunk_encode_us
                loaded_world.add((cx, cz))
                new_gen_this_tick += 1

            work_ns += chunk_us * 1000
            sent_chunks.add((cx, cz))
            sent_this_tick += 1
            total_chunks_sent += 1

            # LevelChunk skeleton (~380 B) + split PK_SUB_CHUNK responses
            total_bytes_sent += 380
            wait_ticks = tick - enq_tick
            delivery_ms = wait_ticks * TICK_INTERVAL_MS + (work_ns / 1_000_000.0) + cfg.base_network_rtt_ms
            chunk_delivery_ms.append(delivery_ms)

            # Split subchunks into bounded PK_SUB_CHUNK batches
            rem_sub = cfg.subchunks_per_chunk
            while rem_sub > 0:
                batch_cnt = min(rem_sub, cfg.subchunk_batch_limit)
                rem_sub -= batch_cnt
                batch_bytes = batch_cnt * cfg.avg_subchunk_bytes
                total_subchunk_batches += 1
                total_subchunks_sent += batch_cnt
                total_bytes_sent += batch_bytes
                if batch_bytes > max_subchunk_batch_bytes:
                    max_subchunk_batch_bytes = batch_bytes
                if batch_bytes > NETHERNET_SILENT_DROP_BYTES:
                    oversize_drops += 1
                sub_encode_ms = (batch_cnt * cfg.subchunk_encode_us) / 1000.0
                work_ns += int(sub_encode_ms * 1_000_000)
                subchunk_rtt_ms.append(cfg.base_network_rtt_ms + sub_encode_ms)

        if throttled:
            ticks_throttled += 1
        tick_work_ms.append(work_ns / 1_000_000.0)
        chunks_per_tick_series.append(sent_this_tick)
        tick += 1

    elapsed_sec = max(0.001, (tick * TICK_INTERVAL_MS) / 1000.0)
    tick_overruns_50ms = sum(1 for ms in tick_work_ms if ms > TICK_INTERVAL_MS)
    mean_chunks_per_tick = (
        sum(chunks_per_tick_series) / len(chunks_per_tick_series)
        if chunks_per_tick_series
        else 0.0
    )
    max_chunks_per_tick = max(chunks_per_tick_series) if chunks_per_tick_series else 0
    burst_ratio = (
        round(max_chunks_per_tick / mean_chunks_per_tick, 3)
        if mean_chunks_per_tick > 0
        else 0.0
    )

    return {
        "config": asdict(cfg),
        "ticks_simulated": tick,
        "simulated_duration_sec": round(elapsed_sec, 3),
        "chunk_streaming": {
            "chunks_enqueued": chunks_enqueued,
            "chunks_sent": total_chunks_sent,
            "chunks_deduped": chunks_deduped,
            "chunks_pruned": chunks_pruned,
            "chunks_dropped": chunks_dropped,
            "queue_high_water": queue_high_water,
            "queue_capacity": cfg.queue_capacity,
            "subchunks_sent": total_subchunks_sent,
            "subchunk_batches": total_subchunk_batches,
            "max_subchunk_batch_bytes": max_subchunk_batch_bytes,
            "oversize_drops": oversize_drops,
            "chunks_per_sec": round(total_chunks_sent / elapsed_sec, 2),
            "subchunks_per_sec": round(total_subchunks_sent / elapsed_sec, 2),
            "throughput_kib_per_sec": round((total_bytes_sent / 1024.0) / elapsed_sec, 2),
        },
        "queue_pacing": {
            "budget_ns": cfg.pump_budget_ns,
            "max_new_chunks_per_batch": cfg.max_new_chunks_per_batch,
            "ticks_throttled": ticks_throttled,
            "max_chunks_per_tick": max_chunks_per_tick,
            "mean_chunks_per_tick": round(mean_chunks_per_tick, 3),
            "burst_ratio": burst_ratio,
            "tick_overruns_50ms": tick_overruns_50ms,
        },
        "latency_ms": {
            "tick_work": summarize_latencies_ms(tick_work_ms),
            "chunk_delivery": summarize_latencies_ms(chunk_delivery_ms),
            "subchunk_rtt": summarize_latencies_ms(subchunk_rtt_ms),
        },
    }


# ---------------------------------------------------------------------------
# Static Protocol 2225 & NetherNet Alignment Auditor
# ---------------------------------------------------------------------------
def _search_int(text: str, pattern: str) -> int | None:
    m = re.search(pattern, text)
    return int(m.group(1), 0) if m else None


def audit_protocol_alignment(root: Path) -> dict[str, Any]:
    """Verify Bedrock 26.66 (Protocol 2225) & NetherNet invariants in the repo."""
    checks: dict[str, bool] = {}
    constants_found: dict[str, Any] = {}

    const_path = root / "src/protocol/bedrock_packets/constants.goose"
    if const_path.exists():
        txt = const_path.read_text(encoding="utf-8")
        proto = _search_int(txt, r"const\s+BEDROCK_PROTOCOL_VERSION:\s*i32\s*=\s*(\d+)")
        m_ver = re.search(r'const\s+BEDROCK_WIRE_GAME_VERSION\s*=\s*"([^"]+)"', txt)
        wire_ver = m_ver.group(1) if m_ver else None
        constants_found["protocol_version"] = proto
        constants_found["wire_game_version"] = wire_ver
        checks["protocol_2225"] = proto == BEDROCK_PROTOCOL
        checks["wire_version_1_26_66"] = wire_ver == BEDROCK_WIRE_GAME_VERSION

        expected_ids = {
            "PK_LEVEL_CHUNK": PK_LEVEL_CHUNK,
            "PK_REQUEST_CHUNK_RADIUS": PK_REQUEST_CHUNK_RADIUS,
            "PK_CHUNK_RADIUS_UPDATED": PK_CHUNK_RADIUS_UPDATED,
            "PK_NET_CHUNK_PUBLISHER_UPDATE": PK_NET_CHUNK_PUBLISHER_UPDATE,
            "PK_SUB_CHUNK": PK_SUB_CHUNK,
            "PK_SUB_CHUNK_REQUEST": PK_SUB_CHUNK_REQUEST,
            "PK_NETWORK_SETTINGS": PK_NETWORK_SETTINGS,
            "PK_REQUEST_NETWORK_SETTINGS": PK_REQUEST_NETWORK_SETTINGS,
        }
        id_ok = True
        for name, expected in expected_ids.items():
            val = _search_int(txt, rf"const\s+{name}:\s*i32\s*=\s*(0x[0-9A-Fa-f]+|\d+)")
            constants_found[name] = val
            if val != expected:
                id_ok = False
        checks["chunk_packet_ids_2225"] = id_ok
    else:
        checks["protocol_2225"] = False
        checks["wire_version_1_26_66"] = False
        checks["chunk_packet_ids_2225"] = False

    sess_path = root / "src/protocol/bedrock/session.goose"
    if sess_path.exists():
        stxt = sess_path.read_text(encoding="utf-8")
        budget_ns = _search_int(stxt, r"const\s+BEDROCK_CHUNK_PUMP_BUDGET_NS:\s*i64\s*=\s*(\d+)")
        max_new = _search_int(stxt, r"const\s+BEDROCK_MAX_NEW_CHUNKS_PER_BATCH:\s*i32\s*=\s*(\d+)")
        constants_found["BEDROCK_CHUNK_PUMP_BUDGET_NS"] = budget_ns
        constants_found["BEDROCK_MAX_NEW_CHUNKS_PER_BATCH"] = max_new
        checks["chunk_pump_budget_defined"] = budget_ns is not None and 0 < budget_ns <= 20_000_000
        checks["max_new_chunks_cap_defined"] = max_new is not None and 1 <= max_new <= 8
    else:
        checks["chunk_pump_budget_defined"] = False
        checks["max_new_chunks_cap_defined"] = False

    poll_path = root / "src/protocol/bedrock/poll.goose"
    if poll_path.exists():
        ptxt = poll_path.read_text(encoding="utf-8")
        udp_cap = _search_int(ptxt, r"const\s+MAX_UDP_DATAGRAMS_PER_TICK:\s*i32\s*=\s*(\d+)")
        constants_found["MAX_UDP_DATAGRAMS_PER_TICK"] = udp_cap
        checks["udp_drain_cap_defined"] = udp_cap is not None and udp_cap > 0
    else:
        checks["udp_drain_cap_defined"] = False

    dtls_path = root / "src/protocol/bedrock/nethernet/dtls.goose"
    if dtls_path.exists():
        dtxt = dtls_path.read_text(encoding="utf-8")
        seg_max = _search_int(dtxt, r"const\s+DTLS_SCTP_SEG_MAX:\s*i64\s*=\s*(\d+)")
        constants_found["DTLS_SCTP_SEG_MAX"] = seg_max
        checks["nethernet_dtls_seg_max_defined"] = seg_max is not None and 512 <= seg_max <= 1400
    else:
        checks["nethernet_dtls_seg_max_defined"] = False

    sig_path = root / "src/protocol/bedrock/nethernet/signaling.goose"
    if sig_path.exists():
        sig_txt = sig_path.read_text(encoding="utf-8")
        checks["nethernet_sdp_identity_self"] = (
            "a=identity:" in sig_txt
            and ('\\"domain\\":\\"self\\"' in sig_txt or '"domain":"self"' in sig_txt)
        )
    else:
        checks["nethernet_sdp_identity_self"] = False

    hl_path = root / "src/protocol/bedrock_packets/handshake_login.goose"
    if hl_path.exists():
        hl_txt = hl_path.read_text(encoding="utf-8")
        checks["resource_pack_stack_no_synthetic_d34cfa4b"] = "d34cfa4b" not in hl_txt
    else:
        checks["resource_pack_stack_no_synthetic_d34cfa4b"] = False

    all_passed = all(checks.values())
    return {
        "passed": all_passed,
        "checks": checks,
        "constants": constants_found,
    }


# ---------------------------------------------------------------------------
# Offline Self-Test Runner
# ---------------------------------------------------------------------------
def run_self_test(root: Path, port: int, view_distance: int) -> dict[str, Any]:
    """Execute deterministic offline verification without Mojang binaries."""
    assertions: dict[str, bool] = {}

    # 1. Percentile & summary math verification
    sample = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0]
    lat = summarize_latencies_ms(sample)
    assertions["percentile_p50_exact"] = math.isclose(lat["p50_ms"], 5.5, abs_tol=1e-6)
    assertions["percentile_p95_exact"] = math.isclose(lat["p95_ms"], 9.55, abs_tol=1e-6)
    assertions["percentile_p99_exact"] = math.isclose(lat["p99_ms"], 9.91, abs_tol=1e-6)
    assertions["percentile_empty_safe"] = summarize_latencies_ms([])["count"] == 0

    # 2. Protocol 2225 VarUInt32 / ZigZag32 / NetherNet batch framing round-trip
    zz_ok = True
    for v in (0, 1, -1, 63, -64, 2225, -2225, 32767, -32768):
        dec, _ = decode_zigzag32(encode_zigzag32(v), 0)
        if dec != v:
            zz_ok = False
            break
    assertions["zigzag32_roundtrip"] = zz_ok

    # Uncompressed (<256 B) and raw-DEFLATE compressed (>=256 B, multi-segment) NetherNet batches
    small_pkts = [
        (PK_REQUEST_CHUNK_RADIUS, encode_zigzag32(view_distance)),
        (PK_CHUNK_RADIUS_UPDATED, encode_zigzag32(view_distance)),
    ]
    small_segs = pack_nethernet_batch(small_pkts, compression_threshold=256)
    assertions["nethernet_uncompressed_roundtrip"] = (
        len(small_segs) == 1 and unpack_nethernet_batch(small_segs) == small_pkts
    )

    # Deterministic incompressible LCG payload so raw-DEFLATE still spans >= 2 NetherNet segments
    lcg = 0x12345678
    lcg_bytes = bytearray(4096)
    for idx in range(4096):
        lcg = (1103515245 * lcg + 12345) & 0x7FFFFFFF
        lcg_bytes[idx] = (lcg >> 16) & 0xFF
    large_payload = bytes(lcg_bytes)
    large_pkts = [
        (PK_LEVEL_CHUNK, encode_zigzag32(0) + encode_zigzag32(0) + large_payload),
        (PK_SUB_CHUNK, b"\x00" + large_payload[:1024]),
    ]
    large_segs = pack_nethernet_batch(large_pkts, compression_threshold=256, seg_max=1100)
    assertions["nethernet_compressed_multiseg_roundtrip"] = (
        len(large_segs) >= 2 and unpack_nethernet_batch(large_segs) == large_pkts
    )

    # 3. Deterministic chunk streaming & queue pacing simulation
    sim_cfg = PacingConfig(view_distance=view_distance)
    sim = simulate_chunk_streaming(sim_cfg)
    cs = sim["chunk_streaming"]
    qp = sim["queue_pacing"]
    assertions["sim_zero_chunk_drops"] = cs["chunks_dropped"] == 0
    assertions["sim_zero_oversize_drops"] = cs["oversize_drops"] == 0
    assertions["sim_subchunk_batch_within_cap"] = (
        cs["max_subchunk_batch_bytes"] <= TARGET_SUBCHUNK_BATCH_CAP_BYTES
    )
    assertions["sim_zero_50ms_tick_overruns"] = qp["tick_overruns_50ms"] == 0
    assertions["sim_dedup_active"] = cs["chunks_deduped"] > 0
    assertions["sim_pacing_throttled"] = qp["ticks_throttled"] > 0
    assertions["sim_positive_throughput"] = cs["chunks_per_sec"] > 0 and cs["subchunks_per_sec"] > 0

    # 4. Static repository alignment with Bedrock 26.66 / Protocol 2225 / NetherNet
    alignment = audit_protocol_alignment(root)
    assertions["repo_protocol_2225_alignment"] = alignment["passed"]

    # 5. Warmup tick exclusion & dispersion checks
    sample_log = (
        "LW_BENCH tick=1 work_ns=5000000 online=1 end_ns=1000\n"
        "LW_BENCH tick=2 work_ns=4000000 online=1 end_ns=2000\n"
        "LW_BENCH tick=3 work_ns=500000 online=1 end_ns=3000\n"
        "LW_BENCH tick=4 work_ns=700000 online=1 end_ns=4000\n"
    )
    post_ticks, excl = parse_tick_work_ms(sample_log, warmup_ticks=2)
    assertions["warmup_tick_exclusion"] = (post_ticks == [0.5, 0.7] and excl == 2)
    tw_sim = sim["latency_ms"]["tick_work"]
    assertions["dispersion_fields_present"] = (
        "stdev_ms" in tw_sim and "iqr_ms" in tw_sim and "cv" in tw_sim
    )

    passed = all(assertions.values())
    return {
        "mode": "self-test",
        "passed": passed,
        "provenance": build_provenance("livingworld", execution_slot="shared_load_proxy", cwd=root),
        "port": port,
        "protocol": BEDROCK_PROTOCOL,
        "wire_game_version": BEDROCK_WIRE_GAME_VERSION,
        "assertions": assertions,
        "assertions_passed": sum(1 for v in assertions.values() if v),
        "assertions_total": len(assertions),
        "simulation": sim,
        "protocol_alignment": alignment,
    }


# ---------------------------------------------------------------------------
# Live Server Benchmark Mode
# ---------------------------------------------------------------------------
def parse_tick_work_ms(log_text: str, warmup_ticks: int = 0) -> tuple[list[float], int]:
    all_samples: list[float] = []
    post_samples: list[float] = []
    excluded = 0
    for line in log_text.splitlines():
        m = TICK_METRIC_RE.search(line)
        if not m:
            continue
        tick_num = int(m.group(1))
        unit = m.group(2)
        val = int(m.group(3))
        ms = val / 1_000_000.0 if unit == "ns" else val / 1_000.0
        all_samples.append(ms)
        if tick_num <= warmup_ticks:
            excluded += 1
        else:
            post_samples.append(ms)
    if post_samples:
        return post_samples, excluded
    return all_samples, 0


def run_live_benchmark(
    binary: Path,
    port: int,
    ticks: int,
    view_distance: int,
    root: Path,
    warmup_ticks: int = 100,
    execution_slot: str = "exclusive",
) -> dict[str, Any]:
    """Run live Bedrock latency & chunk streaming benchmark against a compiled binary."""
    difftest_dir = root / "tools" / "difftest"
    if str(difftest_dir) not in sys.path:
        sys.path.insert(0, str(difftest_dir))
    from bedrock_bot import BedrockBot  # type: ignore

    java_port = port + 1
    with tempfile.TemporaryDirectory(prefix="lw-bedrock-lat-") as tmp:
        work = Path(tmp)
        (work / "config").mkdir()
        (work / "packs").mkdir()
        (work / "config" / "config.yml").write_text(
            "world:\n  type: superflat\n  seed: 12345\n  persistence: false\n"
            f"java:\n  bind: 127.0.0.1\n  port: {java_port}\n  skinSource: none\n  onlineMode: false\n"
            f"bedrock:\n  bind: 127.0.0.1\n  port: {port}\n  authDisabled: true\n  viewDistance: {view_distance}\n",
            encoding="utf-8",
        )
        log_path = work / "server.log"
        with log_path.open("wb") as log_fh:
            proc = subprocess.Popen(
                [str(binary.resolve()), "--no-tui", "--bench-metrics", "--ticks", str(ticks + max(0, warmup_ticks) + 200)],
                cwd=work,
                stdout=log_fh,
                stderr=subprocess.STDOUT,
            )
            bot = BedrockBot("127.0.0.1", port, username="LatBench")
            try:
                time.sleep(0.5)
                t_join0 = time.perf_counter()
                bot.connect()
                bot.login()
                join_ms = (time.perf_counter() - t_join0) * 1000.0

                chunk_intervals_ms: list[float] = []
                last_t = time.perf_counter()
                t_stream0 = last_t
                deadline = t_stream0 + max(3.0, (ticks + max(0, warmup_ticks)) * 0.05)
                chunks_seen = 0
                while time.perf_counter() < deadline and proc.poll() is None:
                    prev_chunks = getattr(bot, "chunks_received", chunks_seen)
                    bot.pump(0.01)
                    cur_chunks = getattr(bot, "chunks_received", prev_chunks)
                    now = time.perf_counter()
                    if cur_chunks > prev_chunks:
                        delta_cnt = cur_chunks - prev_chunks
                        per_chunk_ms = ((now - last_t) * 1000.0) / delta_cnt
                        for _ in range(delta_cnt):
                            chunk_intervals_ms.append(per_chunk_ms)
                        chunks_seen = cur_chunks
                        last_t = now
                stream_sec = max(0.001, time.perf_counter() - t_stream0)
            finally:
                bot.close()
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=10)

        log_text = log_path.read_text(encoding="utf-8", errors="replace")
        tick_ms, warmup_excluded = parse_tick_work_ms(log_text, warmup_ticks=max(0, warmup_ticks))

    return {
        "mode": "live",
        "passed": chunks_seen > 0 and len(tick_ms) > 0,
        "provenance": build_provenance("livingworld", binary=str(binary), execution_slot=execution_slot, cwd=root),
        "port": port,
        "java_port": java_port,
        "protocol": BEDROCK_PROTOCOL,
        "wire_game_version": BEDROCK_WIRE_GAME_VERSION,
        "warmup_ticks": max(0, warmup_ticks),
        "warmup_ticks_excluded": warmup_excluded,
        "join_latency_ms": round(join_ms, 3),
        "chunks_received": chunks_seen,
        "chunks_per_sec": round(chunks_seen / stream_sec, 2),
        "chunk_inter_arrival_ms": summarize_latencies_ms(chunk_intervals_ms),
        "server_tick_work_ms": summarize_latencies_ms(tick_ms),
        "protocol_alignment": audit_protocol_alignment(root),
    }


def _format_markdown_summary(report: dict[str, Any]) -> str:
    mode = report["mode"]
    status = "PASS" if report["passed"] else "FAIL"
    tw = report["simulation"]["latency_ms"]["tick_work"] if mode == "self-test" else report["server_tick_work_ms"]
    cd = report["simulation"]["latency_ms"]["chunk_delivery"] if mode == "self-test" else report["chunk_inter_arrival_ms"]
    lines = [
        f"### Bedrock 26.66 Latency Summary ({mode}: {status})",
        "",
        "| Series | Count | Min | Mean | Stdev | IQR | p50 | p95 | p99 | Max |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
        f"| Tick Work (ms) | {tw['count']} | {tw['min_ms']} | {tw['mean_ms']} | {tw['stdev_ms']} | {tw['iqr_ms']} | {tw['p50_ms']} | {tw['p95_ms']} | {tw['p99_ms']} | {tw['max_ms']} |",
        f"| Chunk Delta (ms) | {cd['count']} | {cd['min_ms']} | {cd['mean_ms']} | {cd['stdev_ms']} | {cd['iqr_ms']} | {cd['p50_ms']} | {cd['p95_ms']} | {cd['p99_ms']} | {cd['max_ms']} |",
    ]
    return "\n".join(lines)


def _print_human_summary(report: dict[str, Any]) -> None:
    mode = report["mode"]
    status = "PASS" if report["passed"] else "FAIL"
    print(
        f"=== Bedrock 26.66 (Protocol {report['protocol']}) Latency & Chunk Streaming [{mode}: {status}] ==="
    )
    if mode == "self-test":
        print(
            f"  Assertions : {report['assertions_passed']}/{report['assertions_total']} passed "
            f"(port={report['port']})"
        )
        cs = report["simulation"]["chunk_streaming"]
        qp = report["simulation"]["queue_pacing"]
        lat = report["simulation"]["latency_ms"]
        print(
            f"  Streaming  : chunks_sent={cs['chunks_sent']} ({cs['chunks_per_sec']}/s), "
            f"subchunks={cs['subchunks_sent']} ({cs['subchunks_per_sec']}/s), "
            f"dropped={cs['chunks_dropped']}, deduped={cs['chunks_deduped']}, "
            f"max_batch={cs['max_subchunk_batch_bytes']} B"
        )
        print(
            f"  Pacing     : budget={qp['budget_ns'] / 1_000_000:.1f}ms, "
            f"max_new={qp['max_new_chunks_per_batch']}, throttled_ticks={qp['ticks_throttled']}, "
            f"overruns_50ms={qp['tick_overruns_50ms']}, burst_ratio={qp['burst_ratio']}"
        )
        tw = lat["tick_work"]
        cd = lat["chunk_delivery"]
        sr = lat["subchunk_rtt"]
        print(
            f"  Tick Work  : p50={tw['p50_ms']}ms p95={tw['p95_ms']}ms "
            f"p99={tw['p99_ms']}ms max={tw['max_ms']}ms stdev={tw['stdev_ms']}ms iqr={tw['iqr_ms']}ms"
        )
        print(
            f"  Chunk Deliv: p50={cd['p50_ms']}ms p95={cd['p95_ms']}ms "
            f"p99={cd['p99_ms']}ms max={cd['max_ms']}ms stdev={cd['stdev_ms']}ms iqr={cd['iqr_ms']}ms"
        )
        print(
            f"  SubChunkRTT: p50={sr['p50_ms']}ms p95={sr['p95_ms']}ms "
            f"p99={sr['p99_ms']}ms max={sr['max_ms']}ms stdev={sr['stdev_ms']}ms iqr={sr['iqr_ms']}ms"
        )
    else:
        tw = report["server_tick_work_ms"]
        ci = report["chunk_inter_arrival_ms"]
        print(
            f"  Live Bench : port={report['port']}, join={report['join_latency_ms']}ms, "
            f"chunks={report['chunks_received']} ({report['chunks_per_sec']}/s), "
            f"warmup_excluded={report.get('warmup_ticks_excluded', 0)}"
        )
        print(
            f"  Tick Work  : p50={tw['p50_ms']}ms p95={tw['p95_ms']}ms "
            f"p99={tw['p99_ms']}ms max={tw['max_ms']}ms stdev={tw['stdev_ms']}ms iqr={tw['iqr_ms']}ms"
        )
        print(
            f"  Chunk Delta: p50={ci['p50_ms']}ms p95={ci['p95_ms']}ms "
            f"p99={ci['p99_ms']}ms max={ci['max_ms']}ms stdev={ci['stdev_ms']}ms iqr={ci['iqr_ms']}ms"
        )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Bedrock 26.66 (Protocol 2225) latency, chunk streaming & queue-pacing verifier"
    )
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2], help="Repo root")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="Bedrock UDP port (default: 23000)")
    parser.add_argument("--view-distance", type=int, default=8, help="Bedrock chunk view distance")
    parser.add_argument("--ticks", type=int, default=200, help="Measured ticks in live mode")
    parser.add_argument("--warmup-ticks", type=int, default=100, help="Warmup ticks excluded in live mode (default: 100)")
    parser.add_argument("--execution-slot", choices=EXECUTION_SLOTS, default="exclusive", help="Provenance execution slot tag")
    parser.add_argument("--binary", type=Path, default=None, help="Compiled LivingWorld binary for live mode")
    parser.add_argument("--self-test", action="store_true", help="Run offline deterministic self-test")
    parser.add_argument("--json", action="store_true", help="Emit JSON report to stdout")
    parser.add_argument("--markdown", action="store_true", help="Emit Markdown table summary to stdout")
    parser.add_argument("--out", type=Path, default=None, help="Optional path to write JSON report")
    args = parser.parse_args()

    if args.self_test:
        report = run_self_test(args.root.resolve(), args.port, args.view_distance)
    elif args.binary is not None:
        report = run_live_benchmark(
            args.binary,
            args.port,
            args.ticks,
            args.view_distance,
            args.root.resolve(),
            warmup_ticks=args.warmup_ticks,
            execution_slot=args.execution_slot,
        )
    else:
        parser.error("Either --self-test or --binary <path> is required")
        return 2

    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    if args.json:
        print(json.dumps(report, indent=2))
    elif args.markdown:
        print(_format_markdown_summary(report))
    else:
        _print_human_summary(report)

    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
