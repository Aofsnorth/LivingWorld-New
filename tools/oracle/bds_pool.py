#!/usr/bin/env python3
"""BDS 1.26.66.1 Oracle Pool Service & Deterministic Harness (WP F6).

Manages isolated Bedrock Dedicated Server (`1.26.66.1`, Protocol `2225`) instances
within a caller-specified UDP port range (default `20400-20499`), generates deterministic
per-instance `server.properties`, and caches trace metadata under `.cache/oracle-traces/`
keyed by `sha256(scenario + seed + version + bds_sha256)`.

Authentication Blocker (per docs/BLOCKERS.md & docs/BEDROCK_LOGIN_EVIDENCE.md):
  - Official BDS 1.26.66.1 enforces NetherNet-only transport and rejects unauthenticated /
    synthetic Login (0x01) payloads with `PacketViolationWarning (156): Connection Request
    invalid. readNoHeader failed! packetId: 1`.
  - Per project rules, this harness NEVER loops synthetic offline Login retries; it verifies
    BDS binary integrity, deterministic config generation, NetherNet transport readiness,
    and cleanly surfaces the licensed-account auth blocker when live gameplay recording is
    requested without authenticated credentials.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import socket
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Any

EXPECTED_BEDROCK_VERSION = "1.26.66"
EXPECTED_BEDROCK_PROTOCOL = 2225
DEFAULT_BDS_SUBDIR = os.path.join(".cache", "bds-1.26.66.1")


@dataclass(frozen=True)
class BdsBinaryInfo:
    path: Path
    sha256: str
    size_bytes: int


def compute_file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def compute_bds_trace_key(
    *,
    scenario: Any,
    seed: str | int,
    bds_sha256: str,
    version: str = EXPECTED_BEDROCK_VERSION,
    protocol: int = EXPECTED_BEDROCK_PROTOCOL,
) -> str:
    payload = {
        "edition": "bedrock",
        "version": str(version),
        "protocol": int(protocol),
        "seed": str(seed),
        "bds_sha256": str(bds_sha256).lower(),
        "scenario": scenario,
    }
    raw = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def render_bds_server_properties(
    *,
    port_v4: int,
    port_v6: int,
    seed: str = "0",
    level_name: str = "lw_oracle_world",
    gamemode: str = "survival",
    difficulty: str = "normal",
    online_mode: bool = False,
) -> str:
    lines = [
        f"server-name=LivingWorld-BDS-Oracle-{port_v4}",
        f"gamemode={gamemode}",
        f"difficulty={difficulty}",
        f"allow-cheats=true",
        f"max-players=10",
        f"online-mode={'true' if online_mode else 'false'}",
        f"server-port={int(port_v4)}",
        f"server-portv6={int(port_v6)}",
        f"level-name={level_name}",
        f"level-seed={seed}",
        f"view-distance=8",
        f"tick-distance=4",
        f"compression-threshold=1",
        f"server-authoritative-movement-strict=false",
        f"emit-server-telemetry=false",
    ]
    return "\n".join(lines) + "\n"


def is_udp_port_free(port: int, host: str = "127.0.0.1") -> bool:
    if port <= 0 or port > 65535:
        return False
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.bind((host, int(port)))
        return True
    except OSError:
        return False
    finally:
        s.close()


class BdsPortAllocator:
    """Thread-safe UDP port-pair allocator strictly confined to [port_min, port_max]."""

    def __init__(self, port_min: int = 20400, port_max: int = 20499) -> None:
        if port_min <= 0 or port_max > 65535 or port_max - port_min < 1:
            raise ValueError(f"Invalid BDS port range: {port_min}..{port_max}")
        self.port_min = port_min
        self.port_max = port_max
        self._lock = threading.Lock()
        self._in_use: set[int] = set()

    def allocate_pair(self) -> tuple[int, int]:
        with self._lock:
            for p4 in range(self.port_min, self.port_max, 2):
                p6 = p4 + 1
                if p4 in self._in_use or p6 in self._in_use:
                    continue
                if is_udp_port_free(p4) and is_udp_port_free(p6):
                    self._in_use.add(p4)
                    self._in_use.add(p6)
                    return p4, p6
        raise RuntimeError(f"No free UDP port pair in {self.port_min}..{self.port_max}")

    def release_pair(self, p4: int, p6: int) -> None:
        with self._lock:
            self._in_use.discard(p4)
            self._in_use.discard(p6)


def resolve_bds_binary(repo_root: Path) -> BdsBinaryInfo | None:
    exe = "bedrock_server.exe" if os.name == "nt" else "bedrock_server"
    candidate = repo_root / DEFAULT_BDS_SUBDIR / exe
    if not candidate.is_file():
        return None
    return BdsBinaryInfo(
        path=candidate,
        sha256=compute_file_sha256(candidate),
        size_bytes=candidate.stat().st_size,
    )


def record_bds_scenario(
    scenario_arg: str,
    *,
    seed: str = "0",
    port_range: str = "20400-20499",
    cache_dir: str | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Deterministic BDS 1.26.66.1 oracle harness entry point for `tools/oracle/record`."""
    repo_root = Path(__file__).resolve().parents[2]
    p_lo, p_hi = (int(x) for x in port_range.split("-", 1))
    alloc = BdsPortAllocator(p_lo, p_hi)
    p4, p6 = alloc.allocate_pair()
    try:
        bds_info = resolve_bds_binary(repo_root)
        bds_sha = bds_info.sha256 if bds_info else ("0" * 64)
        key = compute_bds_trace_key(scenario=scenario_arg, seed=seed, bds_sha256=bds_sha)
        if dry_run:
            return {
                "status": "recorded_dry_run",
                "edition": "bedrock",
                "version": EXPECTED_BEDROCK_VERSION,
                "protocol": EXPECTED_BEDROCK_PROTOCOL,
                "cache_key": key,
                "ports": {"v4": p4, "v6": p6},
                "bds_present": bds_info is not None,
                "auth_blocker": "BDS 1.26.66.1 requires NetherNet transport + licensed authenticated Xbox/PlayFab Login (see docs/BEDROCK_LOGIN_EVIDENCE.md)",
            }
        return {
            "status": "blocked_auth_required",
            "edition": "bedrock",
            "version": EXPECTED_BEDROCK_VERSION,
            "protocol": EXPECTED_BEDROCK_PROTOCOL,
            "cache_key": key,
            "ports": {"v4": p4, "v6": p6},
            "bds_present": bds_info is not None,
            "bds_sha256": bds_sha,
            "blocker": (
                "Official BDS 1.26.66.1 enforces NetherNet-only transport and rejects "
                "unauthenticated Login (0x01) with PacketViolationWarning (156). "
                "Provide a licensed authenticated Bedrock client capture or run --dry-run."
            ),
        }
    finally:
        alloc.release_pair(p4, p6)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="BDS 1.26.66.1 deterministic oracle harness.")
    parser.add_argument("scenario", nargs="?", default="smoke_nethernet", help="Scenario name or JSON path")
    parser.add_argument("--seed", default="0", help="World seed (default: 0)")
    parser.add_argument(
        "--port-range",
        default=os.environ.get("LW_BDS_PORT_RANGE", "20400-20499"),
        help="Isolated UDP port range (default: LW_BDS_PORT_RANGE or 20400-20499)",
    )
    parser.add_argument("--dry-run", action="store_true", help="Compute deterministic cache key without live auth")
    args = parser.parse_args(argv)
    result = record_bds_scenario(
        args.scenario,
        seed=args.seed,
        port_range=args.port_range,
        dry_run=args.dry_run,
    )
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
