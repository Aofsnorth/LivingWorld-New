#!/usr/bin/env python3
"""Boot an official BDS 1.26.66.1 distribution in an isolated temporary copy and probe Protocol 2225 spawn parity."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
from typing import Any

from bedrock_bot import (
    BEDROCK_PROTOCOL,
    BEDROCK_VERSION,
    Bedrock2666Bot,
    PK_LEVEL_CHUNK,
    PK_NETWORK_SETTINGS,
    PK_PLAY_STATUS,
    PK_START_GAME,
)

EXPECTED_BDS_VERSION = "1.26.66.1"


def classify_server_log(server_log: str) -> dict[str, Any]:
    """Extract BDS 1.26.66.1 transport and authentication diagnostics from server.log."""
    lower = server_log.lower()
    return {
        "server_started": "server started" in lower,
        "nethernet_only_detected": (
            "nethernet" in lower
            and ("only supported" in lower or "transport" in lower or "raknet" in lower)
        ),
        "auth_violation_detected": (
            "packetviolationwarning" in lower
            or "readnoheader failed" in lower
            or "connection request invalid" in lower
        ),
    }


def evaluate_attempt_parity(motd: dict[str, Any], bot: Bedrock2666Bot) -> dict[str, Any]:
    """Evaluate Protocol 2225 (1.26.66) parity milestones for a single probe attempt."""
    counts = bot.packet_counts
    milestones = {
        "motd_protocol_match": motd.get("protocol") == BEDROCK_PROTOCOL,
        "motd_version_match": motd.get("version") == BEDROCK_VERSION,
        "transport_connected": bool(bot.connected),
        "network_settings_seen": str(PK_NETWORK_SETTINGS) in counts,
        "play_status_seen": str(PK_PLAY_STATUS) in counts,
        "start_game_seen": str(PK_START_GAME) in counts,
        "level_chunk_seen": str(PK_LEVEL_CHUNK) in counts or bot.chunks_received > 0,
        "spawned": bool(bot.spawned),
        "no_disconnect_reason": not bot.disconnected_reason,
    }
    ok = (
        milestones["motd_protocol_match"]
        and milestones["spawned"]
        and milestones["start_game_seen"]
        and bot.chunks_received > 0
        and milestones["no_disconnect_reason"]
    )
    return {"ok": ok, "milestones": milestones}


def stop_bds_process(proc: subprocess.Popen[bytes], shutdown_timeout: float) -> None:
    """Gracefully stop BDS with safe stdin handling and bounded kill fallback."""
    try:
        if proc.poll() is None and proc.stdin is not None:
            try:
                proc.stdin.write(b"stop\n")
                proc.stdin.flush()
            except (BrokenPipeError, OSError):
                pass
    finally:
        if proc.stdin is not None:
            try:
                proc.stdin.close()
            except OSError:
                pass
    if proc.poll() is None:
        try:
            proc.wait(timeout=shutdown_timeout)
        except subprocess.TimeoutExpired:
            proc.kill()
            try:
                proc.wait(timeout=5.0)
            except subprocess.TimeoutExpired:
                pass


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--distribution", default=".cache/bds-1.26.66.1")
    parser.add_argument("--port", type=int, default=39687)
    parser.add_argument("--out", required=True)
    parser.add_argument(
        "--transport",
        choices=("raknet", "nethernet"),
        default="raknet",
        help="Transport setting written to server.properties (default: raknet; official BDS 1.26.66.1 enforces NetherNet)",
    )
    parser.add_argument(
        "--attempts",
        type=int,
        default=1,
        help="Maximum probe attempts (default: 1 to avoid synthetic offline Login retry loops)",
    )
    parser.add_argument("--startup-timeout", type=float, default=60.0)
    parser.add_argument("--bot-timeout", type=float, default=2.0)
    parser.add_argument("--pump-seconds", type=float, default=1.0)
    parser.add_argument("--shutdown-timeout", type=float, default=15.0)
    args = parser.parse_args(argv)

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    result: dict[str, Any] = {
        "expected_protocol": BEDROCK_PROTOCOL,
        "expected_version": BEDROCK_VERSION,
        "expected_bds_version": EXPECTED_BDS_VERSION,
        "transport_requested": args.transport,
        "attempts": [],
        "started": False,
        "startup_error": None,
        "ok": False,
    }

    dist_path = Path(args.distribution)
    if not dist_path.exists():
        result["startup_error"] = f"BDS distribution directory not found: {dist_path}"
        out_path.write_text(json.dumps(result, indent=2), encoding="utf-8")
        return 1
    distribution = dist_path.resolve()

    with tempfile.TemporaryDirectory(prefix="lw-bds-oracle-") as tmp:
        root = Path(tmp) / "server"
        shutil.copytree(distribution, root)
        properties = root / "server.properties"
        overrides = {
            "server-port": str(args.port),
            "server-portv6": str(args.port + 1),
            "online-mode": "false",
            "allow-list": "false",
            "allow-cheats": "true",
            "gamemode": "creative",
            "level-name": "oracle_damage",
            "level-seed": "12345",
            "level-type": "FLAT",
            "enable-lan-visibility": "false",
            "transport": args.transport,
        }
        existing_lines = (
            properties.read_text(encoding="utf-8-sig").splitlines()
            if properties.is_file()
            else []
        )
        lines = [line for line in existing_lines if line.partition("=")[0] not in overrides]
        lines.extend(f"{key}={value}" for key, value in overrides.items())
        properties.write_text("\n".join(lines) + "\n", encoding="utf-8")

        exe = root / ("bedrock_server.exe" if (root / "bedrock_server.exe").exists() else "bedrock_server")
        if not exe.is_file():
            result["startup_error"] = f"BDS executable not found in {root}"
            out_path.write_text(json.dumps(result, indent=2), encoding="utf-8")
            return 1

        log_path = Path(tmp) / "server.log"
        with log_path.open("wb") as log:
            proc = subprocess.Popen(
                [str(exe)],
                cwd=root,
                stdin=subprocess.PIPE,
                stdout=log,
                stderr=subprocess.STDOUT,
            )
            try:
                t0 = time.monotonic()
                deadline = t0 + max(0.1, args.startup_timeout)
                started = False
                while time.monotonic() < deadline and proc.poll() is None:
                    if "Server started" in log_path.read_text(encoding="utf-8", errors="replace"):
                        started = True
                        break
                    time.sleep(0.25)
                result["startup_elapsed_s"] = round(time.monotonic() - t0, 3)
                result["started"] = started
                if not started:
                    if proc.poll() is not None:
                        result["startup_error"] = f"BDS exited early with code {proc.returncode}"
                    else:
                        result["startup_error"] = (
                            f"BDS startup timed out after {args.startup_timeout}s without 'Server started'"
                        )
                else:
                    max_attempts = max(1, args.attempts)
                    for attempt in range(1, max_attempts + 1):
                        bot = Bedrock2666Bot(
                            port=args.port,
                            username=f"OracleBot{attempt}",
                            timeout=args.bot_timeout,
                        )
                        bot.strict_transport = True
                        try:
                            motd = bot.ping()
                            bot.login()
                            bot.pump(args.pump_seconds)
                            parity = evaluate_attempt_parity(motd, bot)
                            entry = {
                                "attempt": attempt,
                                "motd": motd,
                                "snapshot": bot.snapshot(),
                                "packets": bot.packet_counts,
                                "transport_connected": bot.connected,
                                "milestones": parity["milestones"],
                                "ok": parity["ok"],
                            }
                        except Exception as exc:
                            entry = {
                                "attempt": attempt,
                                "ok": False,
                                "error": repr(exc),
                                "snapshot": bot.snapshot(),
                                "packets": bot.packet_counts,
                            }
                        finally:
                            bot.close()
                        result["attempts"].append(entry)
                        print(json.dumps(entry), flush=True)
                        if entry["ok"]:
                            break
            finally:
                stop_bds_process(proc, shutdown_timeout=max(1.0, args.shutdown_timeout))

        server_log = log_path.read_text(encoding="utf-8", errors="replace")
        result["server_log"] = server_log
        result["diagnostics"] = classify_server_log(server_log)
        result["ok"] = any(a["ok"] for a in result["attempts"])

    out_path.write_text(json.dumps(result, indent=2), encoding="utf-8")
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
