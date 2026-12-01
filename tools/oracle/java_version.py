#!/usr/bin/env python3
"""
Strict Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
version verification utilities for LivingWorld-New oracle tooling.

Provides:
  - Static server.jar inspection & verification via embedded `version.json`
  - Streaming SHA-256 hashing with (path, size, mtime_ns) memoization
  - Runtime startup log version banner verification
  - Live TCP Server List Ping (SLP) status query verifying protocol 777 & version 26.3
  - Worktree-aware default server.jar resolution
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import socket
import struct
import threading
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

EXPECTED_JAVA_VERSION = "26.3"
EXPECTED_PROTOCOL_VERSION = 777
EXPECTED_DATA_VERSION = 5023
EXPECTED_JAVA_MAJOR = 25

RUNTIME_VERSION_RE = re.compile(r"Starting minecraft server version\s+([^\s]+)")

_SHA256_LOCK = threading.Lock()
_SHA256_CACHE: dict[tuple[str, int, int], str] = {}


class OracleVersionError(RuntimeError):
    """Raised when a Java oracle jar or live server fails version/protocol verification."""


@dataclass(frozen=True)
class JarVersionInfo:
    jar_path: str
    sha256: str
    version_id: str
    version_name: str
    protocol_version: int
    data_version: int
    java_version: int | None
    stable: bool | None
    raw: dict[str, Any]

    def to_dict(self) -> dict[str, Any]:
        return {
            "jar_path": self.jar_path,
            "sha256": self.sha256,
            "version_id": self.version_id,
            "version_name": self.version_name,
            "protocol_version": self.protocol_version,
            "data_version": self.data_version,
            "java_version": self.java_version,
            "stable": self.stable,
        }


def compute_file_sha256(path: str | os.PathLike[str]) -> str:
    """Compute lowercase SHA-256 hex digest of a file with (path, size, mtime_ns) memoization."""
    abs_path = os.path.abspath(os.fspath(path))
    st = os.stat(abs_path)
    cache_key = (abs_path, st.st_size, st.st_mtime_ns)
    with _SHA256_LOCK:
        cached = _SHA256_CACHE.get(cache_key)
    if cached is not None:
        return cached

    h = hashlib.sha256()
    with open(abs_path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    digest = h.hexdigest().lower()
    with _SHA256_LOCK:
        _SHA256_CACHE[cache_key] = digest
    return digest


def resolve_default_jar(start_dir: str | os.PathLike[str] | None = None) -> str:
    """Resolve the official Java 26.3 server.jar path (env, local .cache, or main repo .cache)."""
    env_jar = os.environ.get("LW_JAVA_ORACLE_JAR", "").strip()
    if env_jar and os.path.isfile(env_jar):
        return os.path.abspath(env_jar)

    base = Path(start_dir).resolve() if start_dir else Path.cwd().resolve()
    candidates: list[Path] = [
        base / ".cache" / "mc-26.3" / "server.jar",
        Path(__file__).resolve().parents[2] / ".cache" / "mc-26.3" / "server.jar",
    ]
    # Walk up parent directories (handles git worktrees inside <repo>/.cache/worktrees/<wt>)
    for parent in base.parents:
        candidates.append(parent / ".cache" / "mc-26.3" / "server.jar")
        if parent.name == ".cache":
            candidates.append(parent / "mc-26.3" / "server.jar")

    seen: set[Path] = set()
    for cand in candidates:
        if cand in seen:
            continue
        seen.add(cand)
        if cand.is_file():
            return str(cand)
    return os.path.join(".cache", "mc-26.3", "server.jar")


def inspect_java_jar(jar_path: str | os.PathLike[str]) -> JarVersionInfo:
    """Inspect a Minecraft Java server.jar and extract its version.json metadata + SHA-256."""
    abs_path = os.path.abspath(os.fspath(jar_path))
    if not os.path.isfile(abs_path):
        raise FileNotFoundError(f"Vanilla server.jar not found at: {abs_path}")

    try:
        with zipfile.ZipFile(abs_path, "r") as zf:
            if "version.json" not in zf.namelist():
                raise OracleVersionError(
                    f"server.jar at {abs_path} does not contain version.json; cannot verify version."
                )
            raw_bytes = zf.read("version.json")
    except zipfile.BadZipFile as exc:
        raise OracleVersionError(f"server.jar at {abs_path} is not a valid ZIP/JAR archive: {exc}") from exc

    try:
        meta = json.loads(raw_bytes.decode("utf-8"))
    except Exception as exc:
        raise OracleVersionError(f"Failed to parse version.json in {abs_path}: {exc}") from exc

    if not isinstance(meta, dict):
        raise OracleVersionError(f"version.json in {abs_path} is not a JSON object")

    version_id = str(meta.get("id", "")).strip()
    version_name = str(meta.get("name", version_id)).strip()
    try:
        protocol_version = int(meta["protocol_version"])
    except (KeyError, TypeError, ValueError) as exc:
        raise OracleVersionError(
            f"version.json in {abs_path} is missing valid integer 'protocol_version': {exc}"
        ) from exc

    try:
        data_version = int(meta["world_version"])
    except (KeyError, TypeError, ValueError) as exc:
        raise OracleVersionError(
            f"version.json in {abs_path} is missing valid integer 'world_version': {exc}"
        ) from exc

    java_ver_raw = meta.get("java_version")
    java_version = int(java_ver_raw) if isinstance(java_ver_raw, int) else None
    stable = meta.get("stable") if isinstance(meta.get("stable"), bool) else None
    sha256 = compute_file_sha256(abs_path)

    return JarVersionInfo(
        jar_path=abs_path,
        sha256=sha256,
        version_id=version_id,
        version_name=version_name,
        protocol_version=protocol_version,
        data_version=data_version,
        java_version=java_version,
        stable=stable,
        raw=meta,
    )


def verify_java_jar(
    jar_path: str | os.PathLike[str],
    *,
    expected_version: str = EXPECTED_JAVA_VERSION,
    expected_protocol: int = EXPECTED_PROTOCOL_VERSION,
    expected_data_version: int = EXPECTED_DATA_VERSION,
) -> JarVersionInfo:
    """Strictly verify that server.jar matches Java 26.3 / protocol 777 / data version 5023."""
    info = inspect_java_jar(jar_path)
    mismatches: list[str] = []
    if info.version_id != expected_version:
        mismatches.append(f"id={info.version_id!r} (expected {expected_version!r})")
    if info.protocol_version != expected_protocol:
        mismatches.append(f"protocol_version={info.protocol_version} (expected {expected_protocol})")
    if info.data_version != expected_data_version:
        mismatches.append(f"world_version={info.data_version} (expected {expected_data_version})")
    if mismatches:
        raise OracleVersionError(
            f"Java oracle jar version mismatch for {info.jar_path}: " + "; ".join(mismatches)
        )
    return info


def verify_runtime_version_log(
    logs: Iterable[str],
    *,
    expected_version: str = EXPECTED_JAVA_VERSION,
) -> str:
    """Verify the runtime startup log contains the expected Minecraft server version banner."""
    found: list[str] = []
    for line in logs:
        m = RUNTIME_VERSION_RE.search(line)
        if m:
            ver = m.group(1).strip()
            found.append(ver)
            if ver == expected_version:
                return ver
    if found:
        raise OracleVersionError(
            f"Runtime server reported version {found[-1]!r}, expected {expected_version!r}"
        )
    raise OracleVersionError(
        f"Runtime startup logs did not contain 'Starting minecraft server version {expected_version}'"
    )


# ---------------------------------------------------------------------------
# Minimal zero-dependency Java Server List Ping (SLP) status query
# ---------------------------------------------------------------------------
def _encode_varint(value: int) -> bytes:
    if value < 0:
        value &= 0xFFFFFFFF
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def _read_varint_sock(sock: socket.socket) -> int:
    num_read = 0
    result = 0
    while True:
        chunk = sock.recv(1)
        if not chunk:
            raise EOFError("Socket closed while reading VarInt")
        byte = chunk[0]
        result |= (byte & 0x7F) << (7 * num_read)
        num_read += 1
        if num_read > 5:
            raise ValueError("VarInt exceeds 5 bytes")
        if (byte & 0x80) == 0:
            return result


def _read_varint_bytes(data: bytes, offset: int) -> tuple[int, int]:
    num_read = 0
    result = 0
    while True:
        if offset >= len(data):
            raise EOFError("Unexpected end of buffer while reading VarInt")
        byte = data[offset]
        offset += 1
        result |= (byte & 0x7F) << (7 * num_read)
        num_read += 1
        if num_read > 5:
            raise ValueError("VarInt exceeds 5 bytes")
        if (byte & 0x80) == 0:
            return result, offset


def _recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError("Socket closed before reading expected bytes")
        buf.extend(chunk)
    return bytes(buf)


def _frame_packet(packet_id: int, payload: bytes) -> bytes:
    body = _encode_varint(packet_id) + payload
    return _encode_varint(len(body)) + body


def query_server_status(
    host: str,
    port: int,
    *,
    protocol_version: int = EXPECTED_PROTOCOL_VERSION,
    timeout: float = 5.0,
) -> dict[str, Any]:
    """Perform a Minecraft Java Server List Ping (SLP) status query and return parsed JSON."""
    host_bytes = host.encode("utf-8")
    handshake_payload = (
        _encode_varint(protocol_version)
        + _encode_varint(len(host_bytes))
        + host_bytes
        + struct.pack(">H", int(port))
        + _encode_varint(1)  # next_state = STATUS
    )
    handshake_pkt = _frame_packet(0x00, handshake_payload)
    status_req_pkt = _frame_packet(0x00, b"")

    with socket.create_connection((host, int(port)), timeout=timeout) as sock:
        sock.settimeout(timeout)
        sock.sendall(handshake_pkt + status_req_pkt)

        pkt_len = _read_varint_sock(sock)
        if pkt_len <= 0 or pkt_len > 2 * 1024 * 1024:
            raise OracleVersionError(f"Invalid SLP response packet length: {pkt_len}")
        pkt_body = _recv_exact(sock, pkt_len)

    pkt_id, offset = _read_varint_bytes(pkt_body, 0)
    if pkt_id != 0x00:
        raise OracleVersionError(f"Unexpected SLP response packet ID: {pkt_id:#x}")
    str_len, offset = _read_varint_bytes(pkt_body, offset)
    raw_json = pkt_body[offset : offset + str_len].decode("utf-8")
    status = json.loads(raw_json)
    if not isinstance(status, dict):
        raise OracleVersionError("SLP status response was not a JSON object")
    return status


def verify_runtime_status(
    host: str,
    port: int,
    *,
    expected_version: str = EXPECTED_JAVA_VERSION,
    expected_protocol: int = EXPECTED_PROTOCOL_VERSION,
    timeout: float = 5.0,
) -> dict[str, Any]:
    """Query live server SLP status (with startup retry) and assert Java 26.3 / protocol 777."""
    import time as _time

    deadline = _time.monotonic() + max(0.5, float(timeout))
    last_exc: Exception | None = None
    status: dict[str, Any] | None = None
    while _time.monotonic() < deadline:
        remaining = max(0.2, deadline - _time.monotonic())
        try:
            status = query_server_status(
                host,
                port,
                protocol_version=expected_protocol,
                timeout=min(2.0, remaining),
            )
            break
        except OracleVersionError:
            raise
        except Exception as exc:
            last_exc = exc
            if _time.monotonic() + 0.1 >= deadline:
                break
            _time.sleep(0.1)

    if status is None:
        raise OracleVersionError(
            f"Failed to query live Java oracle status at {host}:{port}: {last_exc}"
        ) from last_exc

    ver = status.get("version")
    if not isinstance(ver, dict):
        raise OracleVersionError(f"SLP response missing 'version' object: {status!r}")
    name = str(ver.get("name", ""))
    protocol = ver.get("protocol")
    if protocol != expected_protocol or expected_version not in name:
        raise OracleVersionError(
            f"Live Java oracle status mismatch at {host}:{port}: "
            f"name={name!r}, protocol={protocol!r} "
            f"(expected version={expected_version!r}, protocol={expected_protocol})"
        )
    return status
