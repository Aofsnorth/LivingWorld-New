#!/usr/bin/env python3
"""Deterministic SCTP packet-loss, burst, reorder, duplication, and MTU truncation harness.

Aligned with LivingWorld-New's pure-Goose RFC 4960 SCTP / NetherNet transport
(`src/protocol/bedrock/nethernet/sctp_chunks.goose` and `sctp.goose`) for
Minecraft Bedrock Edition 26.66 (1.26.66, Protocol 2225).

Zero external dependencies beyond Python stdlib.

Usage:
  python tools/difftest/sctp_loss_harness.py --seed 42 --loss 0.05 --reorder 0.15 --packets 100
  python tools/difftest/sctp_loss_harness.py --seed 7 --burst 0.1 --packets 200 --json
"""
from __future__ import annotations

import argparse
import heapq
import json
import random
import struct
from dataclasses import asdict, dataclass
from typing import Any, Sequence

# --- Constants mirrored from src/protocol/bedrock/nethernet/sctp_chunks.goose ---

SCTP_HEADER_LEN = 12
SCTP_DATA_HDR_LEN = 16
SCTP_INIT_MIN_LEN = 20
SCTP_SACK_LEN = 16
SCTP_A_RWND = 262144
SCTP_NUM_STREAMS = 1024
SCTP_FRAG_BUF_CAP = 262144
SCTP_MAX_SEG_SIZE = 10000
SCTP_CRC32C_POLY = 0x82F63B78

# RFC 4960 Section 3.2 Chunk Types
SCTP_CHUNK_DATA = 0
SCTP_CHUNK_INIT = 1
SCTP_CHUNK_INIT_ACK = 2
SCTP_CHUNK_SACK = 3
SCTP_CHUNK_HEARTBEAT = 4
SCTP_CHUNK_HEARTBEAT_ACK = 5
SCTP_CHUNK_ABORT = 6
SCTP_CHUNK_SHUTDOWN = 7
SCTP_CHUNK_SHUTDOWN_ACK = 8
SCTP_CHUNK_ERROR = 9
SCTP_CHUNK_COOKIE_ECHO = 10
SCTP_CHUNK_COOKIE_ACK = 11
SCTP_CHUNK_SHUTDOWN_COMPLETE = 14
SCTP_CHUNK_FORWARD_TSN = 192

CHUNK_TYPE_NAMES: dict[int, str] = {
    SCTP_CHUNK_DATA: "DATA",
    SCTP_CHUNK_INIT: "INIT",
    SCTP_CHUNK_INIT_ACK: "INIT-ACK",
    SCTP_CHUNK_SACK: "SACK",
    SCTP_CHUNK_HEARTBEAT: "HEARTBEAT",
    SCTP_CHUNK_HEARTBEAT_ACK: "HEARTBEAT-ACK",
    SCTP_CHUNK_ABORT: "ABORT",
    SCTP_CHUNK_SHUTDOWN: "SHUTDOWN",
    SCTP_CHUNK_SHUTDOWN_ACK: "SHUTDOWN-ACK",
    SCTP_CHUNK_ERROR: "ERROR",
    SCTP_CHUNK_COOKIE_ECHO: "COOKIE-ECHO",
    SCTP_CHUNK_COOKIE_ACK: "COOKIE-ACK",
    SCTP_CHUNK_SHUTDOWN_COMPLETE: "SHUTDOWN-COMPLETE",
    SCTP_CHUNK_FORWARD_TSN: "FORWARD-TSN",
}

# RFC 4960 Section 3.3.1 DATA Chunk Flags
SCTP_DATA_FLAG_E = 0x01
SCTP_DATA_FLAG_B = 0x02
SCTP_DATA_FLAG_U = 0x04
SCTP_DATA_FLAG_BE = 0x03
SCTP_DATA_FLAG_UBE = 0x07

# RFC 4960 Section 3.3.3.1 State Cookie & RFC 3758 Forward-TSN-Supported
SCTP_PARAM_STATE_COOKIE = 0x0007
SCTP_PARAM_FORWARD_TSN_SUPPORT = 0xC000

# RFC 8831 / RFC 8832 WebRTC DataChannel PPIDs & DCEP
SCTP_PPID_DCEP = 50
SCTP_PPID_STRING = 51
SCTP_PPID_BINARY = 53
SCTP_PPID_STRING_EMPTY = 56
SCTP_PPID_BINARY_EMPTY = 57

DCEP_MSG_ACK = 0x02
DCEP_MSG_OPEN = 0x03

DEFAULT_SCTP_PORT = 5000
_U32_MASK = 0xFFFFFFFF
_U16_MASK = 0xFFFF


# --- Castagnoli CRC-32C (RFC 4960 Section 6.8 / Appendix B) ---


def _build_crc32c_table() -> tuple[int, ...]:
    table: list[int] = []
    for byte in range(256):
        c = byte
        for _ in range(8):
            if c & 1:
                c = (c >> 1) ^ SCTP_CRC32C_POLY
            else:
                c >>= 1
        table.append(c & _U32_MASK)
    return tuple(table)


_CRC32C_TABLE = _build_crc32c_table()


def sctp_crc32c(data: bytes) -> int:
    """Compute Castagnoli CRC-32C matching `sctp_crc32c` in sctp_chunks.goose."""
    crc = _U32_MASK
    table = _CRC32C_TABLE
    for b in data:
        crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8)
    return (~crc) & _U32_MASK


def sctp_crc32c_packet(pkt: bytes) -> int:
    """Compute CRC-32C over an SCTP packet with bytes [8:12] zeroed."""
    if len(pkt) < SCTP_HEADER_LEN:
        raise ValueError(f"SCTP packet shorter than {SCTP_HEADER_LEN} bytes")
    crc = _U32_MASK
    table = _CRC32C_TABLE
    for b in pkt[:8]:
        crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8)
    for _ in range(4):
        crc = table[crc & 0xFF] ^ (crc >> 8)
    for b in pkt[12:]:
        crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8)
    return (~crc) & _U32_MASK


def verify_sctp_crc32c(pkt: bytes) -> bool:
    """Return True if packet is >= 12 bytes and its little-endian CRC-32C matches."""
    if len(pkt) < SCTP_HEADER_LEN:
        return False
    expected = struct.unpack_from("<I", pkt, 8)[0]
    return sctp_crc32c_packet(pkt) == expected


# --- Wrap-Safe RFC 1982 / RFC 4960 Serial Arithmetic ---


def tsn_inc(tsn: int, delta: int = 1) -> int:
    return (tsn + delta) & _U32_MASK


def ssn_inc(ssn: int, delta: int = 1) -> int:
    return (ssn + delta) & _U16_MASK


def tsn_after(a: int, b: int) -> bool:
    """Return True if TSN `a` is strictly after `b` in 32-bit serial space."""
    a &= _U32_MASK
    b &= _U32_MASK
    if a == b:
        return False
    return ((a - b) & _U32_MASK) < 0x80000000


def tsn_diff(a: int, b: int) -> int:
    """Signed serial difference (a - b) in [-2^31, 2^31 - 1]."""
    diff = (a - b) & _U32_MASK
    if diff >= 0x80000000:
        diff -= 0x100000000
    return diff


# --- SCTP Chunk & Packet Data Models ---


@dataclass(frozen=True)
class SctpChunk:
    chunk_type: int
    flags: int
    value: bytes

    @property
    def type_name(self) -> str:
        return CHUNK_TYPE_NAMES.get(self.chunk_type, f"UNKNOWN({self.chunk_type})")

    @property
    def wire_length(self) -> int:
        return 4 + len(self.value)


@dataclass(frozen=True)
class DataChunk:
    flags: int
    tsn: int
    stream_id: int
    ssn: int
    ppid: int
    payload: bytes

    @property
    def is_begin(self) -> bool:
        return bool(self.flags & SCTP_DATA_FLAG_B)

    @property
    def is_end(self) -> bool:
        return bool(self.flags & SCTP_DATA_FLAG_E)

    @property
    def is_unordered(self) -> bool:
        return bool(self.flags & SCTP_DATA_FLAG_U)

    @property
    def nethernet_segments_remaining(self) -> int | None:
        if self.ppid == SCTP_PPID_BINARY and len(self.payload) >= 1:
            return self.payload[0]
        return None


@dataclass(frozen=True)
class SackChunk:
    cum_tsn_ack: int
    a_rwnd: int
    gap_ack_blocks: tuple[tuple[int, int], ...]
    dup_tsns: tuple[int, ...]

    def acked_tsns_from_gaps(self) -> list[int]:
        acked: list[int] = []
        for start_off, end_off in self.gap_ack_blocks:
            for offset in range(start_off, end_off + 1):
                acked.append(tsn_inc(self.cum_tsn_ack, offset))
        return acked


@dataclass(frozen=True)
class HeartbeatChunk:
    is_ack: bool
    info: bytes


@dataclass(frozen=True)
class InitChunk:
    is_ack: bool
    initiate_tag: int
    a_rwnd: int
    num_outbound_streams: int
    num_inbound_streams: int
    initial_tsn: int
    params: tuple[tuple[int, bytes], ...]


@dataclass(frozen=True)
class ForwardTsnChunk:
    new_cum_tsn: int
    streams: tuple[tuple[int, int], ...]


@dataclass(frozen=True)
class SctpPacket:
    src_port: int
    dst_port: int
    vtag: int
    checksum: int
    crc_valid: bool
    chunks: tuple[SctpChunk, ...]
    truncated: bool = False


# --- SCTP Wire Encoders ---


def _pad4(data: bytes) -> bytes:
    rem = len(data) % 4
    return data if rem == 0 else data + (b"\x00" * (4 - rem))


def encode_chunk(chunk_type: int, flags: int, value: bytes) -> bytes:
    chunk_len = 4 + len(value)
    if chunk_len > 65535:
        raise ValueError(f"SCTP chunk length {chunk_len} exceeds 65535")
    hdr = struct.pack(">BBH", chunk_type & 0xFF, flags & 0xFF, chunk_len)
    return _pad4(hdr + value)


def encode_simple_chunk(chunk_type: int, flags: int = 0) -> bytes:
    return encode_chunk(chunk_type, flags, b"")


def encode_data_chunk(
    tsn: int,
    stream_id: int,
    ssn: int,
    ppid: int,
    payload: bytes,
    flags: int = SCTP_DATA_FLAG_BE,
) -> bytes:
    body = struct.pack(
        ">IHHI",
        tsn & _U32_MASK,
        stream_id & _U16_MASK,
        ssn & _U16_MASK,
        ppid & _U32_MASK,
    ) + payload
    return encode_chunk(SCTP_CHUNK_DATA, flags, body)


def encode_nethernet_data_chunk(
    tsn: int,
    stream_id: int,
    ssn: int,
    segments_remaining: int,
    segment: bytes,
    flags: int = SCTP_DATA_FLAG_BE,
) -> bytes:
    """Encode a NetherNet PPID=53 DATA chunk with 1-byte segments_remaining prefix."""
    payload = bytes([segments_remaining & 0xFF]) + segment
    return encode_data_chunk(tsn, stream_id, ssn, SCTP_PPID_BINARY, payload, flags=flags)


def encode_sack_chunk(
    cum_tsn_ack: int,
    a_rwnd: int = SCTP_A_RWND,
    gap_ack_blocks: Sequence[tuple[int, int]] = (),
    dup_tsns: Sequence[int] = (),
) -> bytes:
    parts = [
        struct.pack(
            ">IIHH",
            cum_tsn_ack & _U32_MASK,
            a_rwnd & _U32_MASK,
            len(gap_ack_blocks) & _U16_MASK,
            len(dup_tsns) & _U16_MASK,
        )
    ]
    for start_off, end_off in gap_ack_blocks:
        parts.append(struct.pack(">HH", start_off & _U16_MASK, end_off & _U16_MASK))
    for dup in dup_tsns:
        parts.append(struct.pack(">I", dup & _U32_MASK))
    return encode_chunk(SCTP_CHUNK_SACK, 0, b"".join(parts))


def encode_heartbeat_chunk(info: bytes, is_ack: bool = False) -> bytes:
    ctype = SCTP_CHUNK_HEARTBEAT_ACK if is_ack else SCTP_CHUNK_HEARTBEAT
    return encode_chunk(ctype, 0, info)


def encode_tlv_param(param_type: int, value: bytes) -> bytes:
    plen = 4 + len(value)
    return _pad4(struct.pack(">HH", param_type & _U16_MASK, plen & _U16_MASK) + value)


def encode_init_chunk(
    initiate_tag: int,
    initial_tsn: int,
    a_rwnd: int = SCTP_A_RWND,
    num_outbound_streams: int = SCTP_NUM_STREAMS,
    num_inbound_streams: int = SCTP_NUM_STREAMS,
    is_ack: bool = False,
    params: Sequence[tuple[int, bytes]] = (),
) -> bytes:
    ctype = SCTP_CHUNK_INIT_ACK if is_ack else SCTP_CHUNK_INIT
    body = struct.pack(
        ">IIHHI",
        initiate_tag & _U32_MASK,
        a_rwnd & _U32_MASK,
        num_outbound_streams & _U16_MASK,
        num_inbound_streams & _U16_MASK,
        initial_tsn & _U32_MASK,
    )
    param_bytes = b"".join(encode_tlv_param(pt, pv) for pt, pv in params)
    return encode_chunk(ctype, 0, body + param_bytes)


def encode_forward_tsn_chunk(
    new_cum_tsn: int,
    streams: Sequence[tuple[int, int]] = (),
) -> bytes:
    parts = [struct.pack(">I", new_cum_tsn & _U32_MASK)]
    for sid, sseq in streams:
        parts.append(struct.pack(">HH", sid & _U16_MASK, sseq & _U16_MASK))
    return encode_chunk(SCTP_CHUNK_FORWARD_TSN, 0, b"".join(parts))


def build_sctp_packet(
    src_port: int,
    dst_port: int,
    vtag: int,
    encoded_chunks: Sequence[bytes],
) -> bytes:
    """Build a complete SCTP packet with finalized little-endian CRC-32C."""
    header = struct.pack(
        ">HHI", src_port & _U16_MASK, dst_port & _U16_MASK, vtag & _U32_MASK
    ) + b"\x00\x00\x00\x00"
    raw_zero_crc = header + b"".join(encoded_chunks)
    crc = sctp_crc32c(raw_zero_crc)
    return raw_zero_crc[:8] + struct.pack("<I", crc) + raw_zero_crc[12:]


# --- SCTP Wire Decoders & Inspection Helpers ---


def parse_sctp_packet(raw: bytes) -> SctpPacket:
    """Parse an SCTP packet and validate its CRC-32C and chunk framing."""
    if len(raw) < SCTP_HEADER_LEN:
        return SctpPacket(
            src_port=0,
            dst_port=0,
            vtag=0,
            checksum=0,
            crc_valid=False,
            chunks=(),
            truncated=True,
        )
    src_port, dst_port, vtag = struct.unpack_from(">HHI", raw, 0)
    checksum = struct.unpack_from("<I", raw, 8)[0]
    crc_valid = sctp_crc32c_packet(raw) == checksum

    chunks: list[SctpChunk] = []
    truncated = False
    off = SCTP_HEADER_LEN
    n = len(raw)
    while off < n:
        if off + 4 > n:
            truncated = True
            break
        ctype, cflags, clen = struct.unpack_from(">BBH", raw, off)
        if clen < 4 or off + clen > n:
            truncated = True
            break
        value = raw[off + 4 : off + clen]
        chunks.append(SctpChunk(chunk_type=ctype, flags=cflags, value=value))
        padded = ((clen + 3) // 4) * 4
        if off + padded > n:
            # Final chunk without trailing padding is permitted by sctp.goose
            off = n
        else:
            off += padded

    return SctpPacket(
        src_port=src_port,
        dst_port=dst_port,
        vtag=vtag,
        checksum=checksum,
        crc_valid=crc_valid,
        chunks=tuple(chunks),
        truncated=truncated,
    )


def decode_data_chunk(chunk: SctpChunk) -> DataChunk:
    if chunk.chunk_type != SCTP_CHUNK_DATA:
        raise ValueError(f"Expected DATA chunk (0), got {chunk.chunk_type}")
    if len(chunk.value) < SCTP_DATA_HDR_LEN - 4:
        raise ValueError("Truncated DATA chunk value")
    tsn, stream_id, ssn, ppid = struct.unpack_from(">IHHI", chunk.value, 0)
    return DataChunk(
        flags=chunk.flags,
        tsn=tsn,
        stream_id=stream_id,
        ssn=ssn,
        ppid=ppid,
        payload=chunk.value[12:],
    )


def decode_sack_chunk(chunk: SctpChunk) -> SackChunk:
    if chunk.chunk_type != SCTP_CHUNK_SACK:
        raise ValueError(f"Expected SACK chunk (3), got {chunk.chunk_type}")
    if len(chunk.value) < SCTP_SACK_LEN - 4:
        raise ValueError("Truncated SACK chunk value")
    cum_tsn_ack, a_rwnd, num_gaps, num_dups = struct.unpack_from(">IIHH", chunk.value, 0)
    expected_len = 12 + (num_gaps * 4) + (num_dups * 4)
    if len(chunk.value) < expected_len:
        raise ValueError("Truncated SACK gap/dup blocks")
    off = 12
    gaps: list[tuple[int, int]] = []
    for _ in range(num_gaps):
        start_off, end_off = struct.unpack_from(">HH", chunk.value, off)
        gaps.append((start_off, end_off))
        off += 4
    dups: list[int] = []
    for _ in range(num_dups):
        (dup_tsn,) = struct.unpack_from(">I", chunk.value, off)
        dups.append(dup_tsn)
        off += 4
    return SackChunk(
        cum_tsn_ack=cum_tsn_ack,
        a_rwnd=a_rwnd,
        gap_ack_blocks=tuple(gaps),
        dup_tsns=tuple(dups),
    )


def decode_heartbeat_chunk(chunk: SctpChunk) -> HeartbeatChunk:
    if chunk.chunk_type not in (SCTP_CHUNK_HEARTBEAT, SCTP_CHUNK_HEARTBEAT_ACK):
        raise ValueError(f"Expected HEARTBEAT/HEARTBEAT-ACK chunk, got {chunk.chunk_type}")
    return HeartbeatChunk(
        is_ack=(chunk.chunk_type == SCTP_CHUNK_HEARTBEAT_ACK),
        info=chunk.value,
    )


def decode_init_chunk(chunk: SctpChunk) -> InitChunk:
    if chunk.chunk_type not in (SCTP_CHUNK_INIT, SCTP_CHUNK_INIT_ACK):
        raise ValueError(f"Expected INIT/INIT-ACK chunk, got {chunk.chunk_type}")
    if len(chunk.value) < SCTP_INIT_MIN_LEN - 4:
        raise ValueError("Truncated INIT/INIT-ACK chunk value")
    init_tag, a_rwnd, out_s, in_s, init_tsn = struct.unpack_from(">IIHHI", chunk.value, 0)
    params: list[tuple[int, bytes]] = []
    off = 16
    n = len(chunk.value)
    while off + 4 <= n:
        ptype, plen = struct.unpack_from(">HH", chunk.value, off)
        if plen < 4 or off + plen > n:
            break
        params.append((ptype, chunk.value[off + 4 : off + plen]))
        padded = ((plen + 3) // 4) * 4
        off = n if off + padded > n else off + padded
    return InitChunk(
        is_ack=(chunk.chunk_type == SCTP_CHUNK_INIT_ACK),
        initiate_tag=init_tag,
        a_rwnd=a_rwnd,
        num_outbound_streams=out_s,
        num_inbound_streams=in_s,
        initial_tsn=init_tsn,
        params=tuple(params),
    )


def decode_forward_tsn_chunk(chunk: SctpChunk) -> ForwardTsnChunk:
    if chunk.chunk_type != SCTP_CHUNK_FORWARD_TSN:
        raise ValueError(f"Expected FORWARD-TSN chunk (192), got {chunk.chunk_type}")
    if len(chunk.value) < 4:
        raise ValueError("Truncated FORWARD-TSN chunk value")
    (new_cum_tsn,) = struct.unpack_from(">I", chunk.value, 0)
    streams: list[tuple[int, int]] = []
    off = 4
    while off + 4 <= len(chunk.value):
        sid, sseq = struct.unpack_from(">HH", chunk.value, off)
        streams.append((sid, sseq))
        off += 4
    return ForwardTsnChunk(new_cum_tsn=new_cum_tsn, streams=tuple(streams))


def inspect_packet(raw: bytes) -> dict[str, Any]:
    """Return a JSON-serializable inspection view of a raw SCTP datagram."""
    pkt = parse_sctp_packet(raw)
    decoded_chunks: list[dict[str, Any]] = []
    for ch in pkt.chunks:
        entry: dict[str, Any] = {
            "type": ch.chunk_type,
            "name": ch.type_name,
            "flags": ch.flags,
            "length": ch.wire_length,
        }
        try:
            if ch.chunk_type == SCTP_CHUNK_DATA:
                d = decode_data_chunk(ch)
                entry.update(
                    {
                        "tsn": d.tsn,
                        "stream_id": d.stream_id,
                        "ssn": d.ssn,
                        "ppid": d.ppid,
                        "payload_len": len(d.payload),
                        "segments_remaining": d.nethernet_segments_remaining,
                    }
                )
            elif ch.chunk_type == SCTP_CHUNK_SACK:
                s = decode_sack_chunk(ch)
                entry.update(
                    {
                        "cum_tsn_ack": s.cum_tsn_ack,
                        "a_rwnd": s.a_rwnd,
                        "gap_ack_blocks": [list(b) for b in s.gap_ack_blocks],
                        "dup_tsns": list(s.dup_tsns),
                    }
                )
            elif ch.chunk_type in (SCTP_CHUNK_HEARTBEAT, SCTP_CHUNK_HEARTBEAT_ACK):
                hb = decode_heartbeat_chunk(ch)
                entry["info_len"] = len(hb.info)
            elif ch.chunk_type in (SCTP_CHUNK_INIT, SCTP_CHUNK_INIT_ACK):
                ini = decode_init_chunk(ch)
                entry.update(
                    {
                        "initiate_tag": ini.initiate_tag,
                        "a_rwnd": ini.a_rwnd,
                        "outbound_streams": ini.num_outbound_streams,
                        "inbound_streams": ini.num_inbound_streams,
                        "initial_tsn": ini.initial_tsn,
                        "param_types": [pt for pt, _ in ini.params],
                    }
                )
            elif ch.chunk_type == SCTP_CHUNK_FORWARD_TSN:
                ft = decode_forward_tsn_chunk(ch)
                entry.update(
                    {
                        "new_cum_tsn": ft.new_cum_tsn,
                        "streams": [list(pair) for pair in ft.streams],
                    }
                )
        except ValueError as exc:
            entry["decode_error"] = str(exc)
        decoded_chunks.append(entry)

    return {
        "length": len(raw),
        "src_port": pkt.src_port,
        "dst_port": pkt.dst_port,
        "vtag": pkt.vtag,
        "checksum": pkt.checksum,
        "crc_valid": pkt.crc_valid,
        "truncated": pkt.truncated,
        "chunks": decoded_chunks,
    }


# --- Deterministic Impaired UDP/SCTP Channel ---


@dataclass(frozen=True)
class ChannelConfig:
    seed: int = 42
    loss_rate: float = 0.0
    burst_prob: float = 0.0
    # Gilbert-Elliott 2-state Markov parameters (override defaults derived from burst_prob if set)
    ge_p_good_to_bad: float | None = None
    ge_p_bad_to_good: float = 0.35
    ge_loss_good: float = 0.0
    ge_loss_bad: float = 0.85
    reorder_rate: float = 0.0
    dup_rate: float = 0.0
    mtu_bytes: int = 0
    base_one_way_ms: int = 15
    max_jitter_ms: int = 45
    dup_delay_ms: int = 5

    def validate(self) -> None:
        for name, val in (
            ("loss_rate", self.loss_rate),
            ("burst_prob", self.burst_prob),
            ("ge_p_bad_to_good", self.ge_p_bad_to_good),
            ("ge_loss_good", self.ge_loss_good),
            ("ge_loss_bad", self.ge_loss_bad),
            ("reorder_rate", self.reorder_rate),
            ("dup_rate", self.dup_rate),
        ):
            if not (0.0 <= val <= 1.0):
                raise ValueError(f"{name} must be in [0.0, 1.0], got {val}")
        if self.ge_p_good_to_bad is not None and not (0.0 <= self.ge_p_good_to_bad <= 1.0):
            raise ValueError(
                f"ge_p_good_to_bad must be in [0.0, 1.0], got {self.ge_p_good_to_bad}"
            )
        if self.mtu_bytes < 0:
            raise ValueError(f"mtu_bytes must be >= 0, got {self.mtu_bytes}")
        if self.base_one_way_ms < 0 or self.max_jitter_ms < 0:
            raise ValueError("delays must be >= 0")


class ImpairedChannel:
    """Deterministic seeded network impairment model for UDP/SCTP datagrams."""

    def __init__(self, config: ChannelConfig) -> None:
        config.validate()
        self.config = config
        self.rng = random.Random(config.seed)
        self.in_bad_state = False
        self._seq = 0
        self._queue: list[tuple[int, int, str, bytes]] = []

        # Counters
        self.datagrams_in = 0
        self.dropped_independent = 0
        self.dropped_burst = 0
        self.reordered = 0
        self.duplicated = 0
        self.truncated = 0

    def _p_g2b(self) -> float:
        if self.config.ge_p_good_to_bad is not None:
            return self.config.ge_p_good_to_bad
        return self.config.burst_prob

    def _gilbert_elliott_drop(self) -> bool:
        p_g2b = self._p_g2b()
        if p_g2b <= 0.0 and self.config.ge_loss_good <= 0.0:
            return False
        if not self.in_bad_state:
            if self.rng.random() < p_g2b:
                self.in_bad_state = True
        else:
            if self.rng.random() < self.config.ge_p_bad_to_good:
                self.in_bad_state = False
        drop_prob = self.config.ge_loss_bad if self.in_bad_state else self.config.ge_loss_good
        return self.rng.random() < drop_prob

    def send(self, now_ms: int, direction: str, datagram: bytes) -> bool:
        """Submit a datagram into the impaired channel. Returns False if dropped."""
        self.datagrams_in += 1

        if self.config.loss_rate > 0.0 and self.rng.random() < self.config.loss_rate:
            self.dropped_independent += 1
            return False

        if self._gilbert_elliott_drop():
            self.dropped_burst += 1
            return False

        wire = datagram
        if self.config.mtu_bytes > 0 and len(wire) > self.config.mtu_bytes:
            wire = wire[: self.config.mtu_bytes]
            self.truncated += 1

        delay = self.config.base_one_way_ms
        if self.config.reorder_rate > 0.0 and self.rng.random() < self.config.reorder_rate:
            jitter = self.rng.randint(1, max(1, self.config.max_jitter_ms))
            delay += jitter
            self.reordered += 1

        self._seq += 1
        heapq.heappush(self._queue, (now_ms + delay, self._seq, direction, wire))

        if self.config.dup_rate > 0.0 and self.rng.random() < self.config.dup_rate:
            self.duplicated += 1
            self._seq += 1
            dup_delay = delay + self.rng.randint(0, max(1, self.config.dup_delay_ms))
            heapq.heappush(self._queue, (now_ms + dup_delay, self._seq, direction, wire))

        return True

    def next_delivery_time(self) -> int | None:
        return self._queue[0][0] if self._queue else None

    def pop_ready(self, now_ms: int) -> list[tuple[str, bytes]]:
        ready: list[tuple[str, bytes]] = []
        while self._queue and self._queue[0][0] <= now_ms:
            _, _, direction, wire = heapq.heappop(self._queue)
            ready.append((direction, wire))
        return ready


# --- SACK Gap-Ack Block Computation ---


def compute_gap_ack_blocks(
    cum_tsn_ack: int,
    ooo_tsns: set[int],
) -> tuple[tuple[int, int], ...]:
    """Compute sorted RFC 4960 SACK Gap Ack Blocks relative to cum_tsn_ack."""
    offsets = sorted(
        diff
        for tsn in ooo_tsns
        if 0 < (diff := tsn_diff(tsn, cum_tsn_ack)) <= 0xFFFF
    )
    if not offsets:
        return ()
    blocks: list[tuple[int, int]] = []
    start = prev = offsets[0]
    for off in offsets[1:]:
        if off == prev + 1:
            prev = off
        else:
            blocks.append((start, prev))
            start = prev = off
    blocks.append((start, prev))
    return tuple(blocks)


# --- Simulated SCTP Endpoints & Metrics ---


@dataclass
class SimulationConfig:
    packets: int = 100
    payload_bytes: int = 128
    send_interval_ms: int = 10
    initial_rto_ms: int = 120
    max_rto_ms: int = 2000
    max_in_flight: int = 32
    fast_rtx_threshold: int = 3
    heartbeat_interval_ms: int = 250
    max_sim_ms: int = 60000
    channel: ChannelConfig = ChannelConfig()


@dataclass
class SimulationMetrics:
    seed: int
    packets_requested: int
    packets_delivered: int
    delivery_rate: float
    handshake_completed: bool
    data_packets_sent_initial: int
    retransmissions: int
    fast_retransmissions: int
    timeout_retransmissions: int
    channel_datagrams_in: int
    channel_dropped_independent: int
    channel_dropped_burst: int
    channel_reordered: int
    channel_duplicated: int
    channel_truncated: int
    crc_failures: int
    duplicate_tsns_received: int
    out_of_order_arrivals: int
    max_reorder_depth: int
    sacks_sent: int
    sack_gap_reports: int
    max_sack_gap_blocks: int
    total_sack_gap_blocks: int
    heartbeats_sent: int
    heartbeat_acks_received: int
    sim_time_ms: int

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class _InFlightEntry:
    tsn: int
    ssn: int
    payload: bytes
    rto_ms: int
    deadline_ms: int
    retransmits: int = 0
    missing_reports: int = 0


def run_simulation(sim_cfg: SimulationConfig) -> SimulationMetrics:
    """Run a deterministic end-to-end SCTP loss/reorder simulation."""
    if sim_cfg.packets < 0:
        raise ValueError("packets must be >= 0")
    if sim_cfg.payload_bytes < 0:
        raise ValueError("payload_bytes must be >= 0")

    channel = ImpairedChannel(sim_cfg.channel)
    src_port = DEFAULT_SCTP_PORT
    dst_port = DEFAULT_SCTP_PORT
    client_tag = 0x11223344
    server_tag = (client_tag ^ 0x5A3C96F1) | 1
    initial_tsn = 0x00001000

    # Handshake state
    handshake_done = False
    handshake_stage = "INIT"  # INIT -> COOKIE_ECHO -> ESTABLISHED
    handshake_next_tx_ms = 0

    # Sender state
    next_send_index = 0
    next_tsn = initial_tsn
    next_ssn = 0
    next_data_tx_ms = 0
    in_flight: dict[int, _InFlightEntry] = {}
    initial_sent = 0
    fast_rtx = 0
    timeout_rtx = 0

    # Heartbeat state
    next_hb_ms = sim_cfg.heartbeat_interval_ms
    heartbeats_sent = 0
    heartbeat_acks_received = 0

    # Receiver state
    rx_has_tsn = False
    rx_cum_tsn = tsn_inc(initial_tsn, -1)
    rx_ooo: set[int] = set()
    rx_delivered: set[int] = set()
    rx_dup_count = 0
    rx_ooo_arrivals = 0
    rx_max_reorder_depth = 0
    crc_failures = 0
    sacks_sent = 0
    sack_gap_reports = 0
    max_sack_gap_blocks = 0
    total_sack_gap_blocks = 0

    now_ms = 0

    def send_data_wire(tsn: int, ssn: int, payload: bytes) -> None:
        chunk = encode_nethernet_data_chunk(
            tsn=tsn,
            stream_id=0,
            ssn=ssn,
            segments_remaining=0,
            segment=payload,
            flags=SCTP_DATA_FLAG_BE,
        )
        pkt = build_sctp_packet(src_port, dst_port, server_tag, [chunk])
        channel.send(now_ms, "c2s", pkt)

    def handle_server_packet(raw: bytes) -> None:
        nonlocal rx_has_tsn, rx_cum_tsn, rx_dup_count, rx_ooo_arrivals
        nonlocal rx_max_reorder_depth, crc_failures
        nonlocal sacks_sent, sack_gap_reports, max_sack_gap_blocks, total_sack_gap_blocks

        pkt = parse_sctp_packet(raw)
        if not pkt.crc_valid or pkt.truncated:
            crc_failures += 1
            return

        reply_chunks: list[bytes] = []
        need_sack = False
        dup_tsns_for_sack: list[int] = []

        for ch in pkt.chunks:
            if ch.chunk_type == SCTP_CHUNK_INIT:
                ini = decode_init_chunk(ch)
                if pkt.vtag != 0 or ini.initiate_tag == 0:
                    return
                cookie_val = struct.pack(
                    ">I", (server_tag ^ ini.initiate_tag ^ 0x4C574E4E) & _U32_MASK
                )
                reply_chunks.append(
                    encode_init_chunk(
                        initiate_tag=server_tag,
                        initial_tsn=(ini.initial_tsn ^ 0x13572468) | 1,
                        is_ack=True,
                        params=[
                            (SCTP_PARAM_STATE_COOKIE, cookie_val),
                            (SCTP_PARAM_FORWARD_TSN_SUPPORT, b""),
                        ],
                    )
                )
            elif ch.chunk_type == SCTP_CHUNK_COOKIE_ECHO:
                reply_chunks.append(encode_simple_chunk(SCTP_CHUNK_COOKIE_ACK))
            elif ch.chunk_type == SCTP_CHUNK_HEARTBEAT:
                hb = decode_heartbeat_chunk(ch)
                reply_chunks.append(encode_heartbeat_chunk(hb.info, is_ack=True))
            elif ch.chunk_type == SCTP_CHUNK_DATA:
                d = decode_data_chunk(ch)
                need_sack = True
                if rx_has_tsn and (not tsn_after(d.tsn, rx_cum_tsn) or d.tsn in rx_ooo):
                    rx_dup_count += 1
                    dup_tsns_for_sack.append(d.tsn)
                else:
                    expected_next = tsn_inc(rx_cum_tsn, 1)
                    if d.tsn == expected_next:
                        rx_cum_tsn = d.tsn
                        rx_has_tsn = True
                        rx_delivered.add(d.tsn)
                        while tsn_inc(rx_cum_tsn, 1) in rx_ooo:
                            nxt = tsn_inc(rx_cum_tsn, 1)
                            rx_ooo.remove(nxt)
                            rx_cum_tsn = nxt
                            rx_delivered.add(nxt)
                    else:
                        rx_ooo.add(d.tsn)
                        rx_ooo_arrivals += 1
                        depth = tsn_diff(d.tsn, expected_next)
                        if depth > rx_max_reorder_depth:
                            rx_max_reorder_depth = depth

        if need_sack:
            gaps = compute_gap_ack_blocks(rx_cum_tsn, rx_ooo)
            sacks_sent += 1
            if gaps:
                sack_gap_reports += 1
                total_sack_gap_blocks += len(gaps)
                if len(gaps) > max_sack_gap_blocks:
                    max_sack_gap_blocks = len(gaps)
            reply_chunks.append(
                encode_sack_chunk(
                    cum_tsn_ack=rx_cum_tsn,
                    a_rwnd=SCTP_A_RWND,
                    gap_ack_blocks=gaps,
                    dup_tsns=dup_tsns_for_sack,
                )
            )

        if reply_chunks:
            reply_pkt = build_sctp_packet(dst_port, src_port, client_tag, reply_chunks)
            channel.send(now_ms, "s2c", reply_pkt)

    def handle_client_packet(raw: bytes) -> None:
        nonlocal handshake_stage, handshake_done, handshake_next_tx_ms
        nonlocal crc_failures, fast_rtx, heartbeat_acks_received

        pkt = parse_sctp_packet(raw)
        if not pkt.crc_valid or pkt.truncated:
            crc_failures += 1
            return

        for ch in pkt.chunks:
            if ch.chunk_type == SCTP_CHUNK_INIT_ACK and handshake_stage == "INIT":
                handshake_stage = "COOKIE_ECHO"
                handshake_next_tx_ms = now_ms
            elif ch.chunk_type == SCTP_CHUNK_COOKIE_ACK and handshake_stage == "COOKIE_ECHO":
                handshake_stage = "ESTABLISHED"
                handshake_done = True
            elif ch.chunk_type == SCTP_CHUNK_HEARTBEAT_ACK:
                heartbeat_acks_received += 1
            elif ch.chunk_type == SCTP_CHUNK_SACK:
                sack = decode_sack_chunk(ch)
                # Remove cumulatively acknowledged TSNs
                acked_cum = [
                    t for t in in_flight if not tsn_after(t, sack.cum_tsn_ack)
                ]
                for t in acked_cum:
                    del in_flight[t]

                # Remove gap-acked TSNs and track highest acked TSN for fast retransmit
                gap_acked = set(sack.acked_tsns_from_gaps())
                for t in gap_acked:
                    in_flight.pop(t, None)

                highest_acked = sack.cum_tsn_ack
                for t in gap_acked:
                    if tsn_after(t, highest_acked):
                        highest_acked = t

                # RFC 4960 Section 7.2.4 Fast Retransmit on missing reports
                if gap_acked:
                    for t, entry in list(in_flight.items()):
                        if tsn_after(highest_acked, t):
                            entry.missing_reports += 1
                            if entry.missing_reports >= sim_cfg.fast_rtx_threshold:
                                entry.missing_reports = 0
                                entry.retransmits += 1
                                entry.deadline_ms = now_ms + entry.rto_ms
                                fast_rtx += 1
                                send_data_wire(entry.tsn, entry.ssn, entry.payload)

    # Event-driven simulation loop
    while now_ms <= sim_cfg.max_sim_ms:
        # 1. Deliver any datagrams due at now_ms
        for direction, wire in channel.pop_ready(now_ms):
            if direction == "c2s":
                handle_server_packet(wire)
            else:
                handle_client_packet(wire)

        # 2. Check completion condition
        if handshake_done and next_send_index >= sim_cfg.packets and not in_flight:
            break

        # 3. Handshake transmission / retry
        if not handshake_done and now_ms >= handshake_next_tx_ms:
            if handshake_stage == "INIT":
                init_chunk = encode_init_chunk(
                    initiate_tag=client_tag,
                    initial_tsn=initial_tsn,
                    is_ack=False,
                    params=[(SCTP_PARAM_FORWARD_TSN_SUPPORT, b"")],
                )
                channel.send(
                    now_ms,
                    "c2s",
                    build_sctp_packet(src_port, dst_port, 0, [init_chunk]),
                )
            elif handshake_stage == "COOKIE_ECHO":
                ce_chunk = encode_chunk(SCTP_CHUNK_COOKIE_ECHO, 0, b"LWNN")
                channel.send(
                    now_ms,
                    "c2s",
                    build_sctp_packet(src_port, dst_port, server_tag, [ce_chunk]),
                )
            handshake_next_tx_ms = now_ms + sim_cfg.initial_rto_ms

        # 4. Established DATA + HEARTBEAT + T3-rtx handling
        if handshake_done:
            # Periodic HEARTBEAT probe while traffic is still being emitted
            if (
                sim_cfg.heartbeat_interval_ms > 0
                and next_send_index < sim_cfg.packets
                and now_ms >= next_hb_ms
            ):
                hb_info = struct.pack(">Q", now_ms)
                hb_pkt = build_sctp_packet(
                    src_port, dst_port, server_tag, [encode_heartbeat_chunk(hb_info)]
                )
                channel.send(now_ms, "c2s", hb_pkt)
                heartbeats_sent += 1
                next_hb_ms = now_ms + sim_cfg.heartbeat_interval_ms

            # T3-rtx timeout retransmissions
            for entry in list(in_flight.values()):
                if now_ms >= entry.deadline_ms:
                    entry.retransmits += 1
                    entry.missing_reports = 0
                    entry.rto_ms = min(sim_cfg.max_rto_ms, entry.rto_ms * 2)
                    entry.deadline_ms = now_ms + entry.rto_ms
                    timeout_rtx += 1
                    send_data_wire(entry.tsn, entry.ssn, entry.payload)

            # Send new DATA chunk if window permits
            while (
                next_send_index < sim_cfg.packets
                and len(in_flight) < sim_cfg.max_in_flight
                and now_ms >= next_data_tx_ms
            ):
                payload = bytes(
                    ((next_send_index + i) & 0xFF) for i in range(sim_cfg.payload_bytes)
                )
                tsn = next_tsn
                ssn = next_ssn
                next_tsn = tsn_inc(next_tsn, 1)
                next_ssn = ssn_inc(next_ssn, 1)
                next_send_index += 1
                initial_sent += 1
                in_flight[tsn] = _InFlightEntry(
                    tsn=tsn,
                    ssn=ssn,
                    payload=payload,
                    rto_ms=sim_cfg.initial_rto_ms,
                    deadline_ms=now_ms + sim_cfg.initial_rto_ms,
                )
                send_data_wire(tsn, ssn, payload)
                next_data_tx_ms = now_ms + sim_cfg.send_interval_ms
                if sim_cfg.send_interval_ms > 0:
                    break

        # 5. Advance simulation clock to next scheduled event
        candidates: list[int] = []
        nxt_chan = channel.next_delivery_time()
        if nxt_chan is not None:
            candidates.append(nxt_chan)
        if not handshake_done:
            candidates.append(handshake_next_tx_ms)
        else:
            if next_send_index < sim_cfg.packets and len(in_flight) < sim_cfg.max_in_flight:
                candidates.append(next_data_tx_ms)
            for entry in in_flight.values():
                candidates.append(entry.deadline_ms)
            if sim_cfg.heartbeat_interval_ms > 0 and next_send_index < sim_cfg.packets:
                candidates.append(next_hb_ms)

        if not candidates:
            break
        next_t = min(candidates)
        now_ms = next_t if next_t > now_ms else now_ms + 1

    delivered = len(rx_delivered)
    delivery_rate = (
        1.0 if sim_cfg.packets == 0 else round(delivered / sim_cfg.packets, 6)
    )

    return SimulationMetrics(
        seed=sim_cfg.channel.seed,
        packets_requested=sim_cfg.packets,
        packets_delivered=delivered,
        delivery_rate=delivery_rate,
        handshake_completed=handshake_done,
        data_packets_sent_initial=initial_sent,
        retransmissions=fast_rtx + timeout_rtx,
        fast_retransmissions=fast_rtx,
        timeout_retransmissions=timeout_rtx,
        channel_datagrams_in=channel.datagrams_in,
        channel_dropped_independent=channel.dropped_independent,
        channel_dropped_burst=channel.dropped_burst,
        channel_reordered=channel.reordered,
        channel_duplicated=channel.duplicated,
        channel_truncated=channel.truncated,
        crc_failures=crc_failures,
        duplicate_tsns_received=rx_dup_count,
        out_of_order_arrivals=rx_ooo_arrivals,
        max_reorder_depth=rx_max_reorder_depth,
        sacks_sent=sacks_sent,
        sack_gap_reports=sack_gap_reports,
        max_sack_gap_blocks=max_sack_gap_blocks,
        total_sack_gap_blocks=total_sack_gap_blocks,
        heartbeats_sent=heartbeats_sent,
        heartbeat_acks_received=heartbeat_acks_received,
        sim_time_ms=min(now_ms, sim_cfg.max_sim_ms),
    )


# --- CLI Entrypoint ---


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(
        description="Deterministic SCTP packet-loss, burst, reorder & MTU simulation harness"
    )
    ap.add_argument("--seed", type=int, default=42, help="Deterministic PRNG seed")
    ap.add_argument(
        "--loss",
        type=float,
        default=0.0,
        help="Independent datagram loss probability in [0.0, 1.0]",
    )
    ap.add_argument(
        "--reorder",
        type=float,
        default=0.0,
        help="Datagram reorder/jitter probability in [0.0, 1.0]",
    )
    ap.add_argument(
        "--burst",
        type=float,
        default=0.0,
        help="Gilbert-Elliott good->bad burst transition probability in [0.0, 1.0]",
    )
    ap.add_argument(
        "--dup",
        type=float,
        default=0.0,
        help="Datagram duplication probability in [0.0, 1.0]",
    )
    ap.add_argument(
        "--mtu",
        type=int,
        default=0,
        help="Optional MTU truncation limit in bytes (0 = disabled)",
    )
    ap.add_argument(
        "--packets",
        type=int,
        default=100,
        help="Number of DATA messages to transmit",
    )
    ap.add_argument(
        "--payload-bytes",
        type=int,
        default=128,
        help="Payload size per DATA message in bytes",
    )
    ap.add_argument(
        "--max-sim-ms",
        type=int,
        default=60000,
        help="Maximum simulated time in milliseconds",
    )
    ap.add_argument("--json", action="store_true", help="Output metrics as JSON")
    ap.add_argument("--out", default="", help="Optional path to write JSON report")
    return ap


def format_metrics_text(metrics: SimulationMetrics) -> str:
    return (
        f"SCTP Loss Harness (seed={metrics.seed})\n"
        f"  handshake_completed : {metrics.handshake_completed}\n"
        f"  delivered           : {metrics.packets_delivered}/{metrics.packets_requested} "
        f"({metrics.delivery_rate * 100.0:.2f}%)\n"
        f"  retransmissions     : {metrics.retransmissions} "
        f"(fast={metrics.fast_retransmissions}, timeout={metrics.timeout_retransmissions})\n"
        f"  channel_impairments : drop_indep={metrics.channel_dropped_independent}, "
        f"drop_burst={metrics.channel_dropped_burst}, reorder={metrics.channel_reordered}, "
        f"dup={metrics.channel_duplicated}, trunc={metrics.channel_truncated}\n"
        f"  receiver_stats      : ooo={metrics.out_of_order_arrivals}, "
        f"max_reorder_depth={metrics.max_reorder_depth}, "
        f"dup_tsns={metrics.duplicate_tsns_received}, crc_fail={metrics.crc_failures}\n"
        f"  sack_stats          : sacks={metrics.sacks_sent}, "
        f"gap_reports={metrics.sack_gap_reports}, "
        f"max_gap_blocks={metrics.max_sack_gap_blocks}, "
        f"total_gap_blocks={metrics.total_sack_gap_blocks}\n"
        f"  heartbeats          : sent={metrics.heartbeats_sent}, acks={metrics.heartbeat_acks_received}\n"
        f"  sim_time_ms         : {metrics.sim_time_ms}"
    )


def main(argv: Sequence[str] | None = None) -> int:
    ap = build_arg_parser()
    args = ap.parse_args(argv)
    chan_cfg = ChannelConfig(
        seed=args.seed,
        loss_rate=args.loss,
        burst_prob=args.burst,
        reorder_rate=args.reorder,
        dup_rate=args.dup,
        mtu_bytes=args.mtu,
    )
    sim_cfg = SimulationConfig(
        packets=args.packets,
        payload_bytes=args.payload_bytes,
        max_sim_ms=args.max_sim_ms,
        channel=chan_cfg,
    )
    metrics = run_simulation(sim_cfg)
    payload = metrics.to_dict()

    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(payload, fh, indent=2)
            fh.write("\n")

    if args.json:
        print(json.dumps(payload, indent=2))
    else:
        print(format_metrics_text(metrics))
    return 0 if metrics.packets_delivered == metrics.packets_requested else 1


if __name__ == "__main__":
    raise SystemExit(main())
