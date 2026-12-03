#!/usr/bin/env python3
"""
LivingWorld-New Live D9 Security Resilience & D10 Reliability/Backup-Restore Verifier.

Tests a live `livingworld.exe` binary (Java 26.3 / Protocol 777 + Bedrock 26.66 / Protocol 2225)
strictly on localhost (default ports 25860-25865, within 25860-25879, no JVM required):

  (D9) Security Resilience:
    - D9.1 Malformed Java handshake, VarInt length overflow, negative/zero lengths, garbage
    - D9.2 Oversized packet > MAX_DECOMPRESS_BYTES (16 MiB): uncompressed length header &
           live zlib decompression bomb (>16 MiB uncompressed payload)
    - D9.3 Rate-limit burst (>256 pkt/tick; 400 rapid Play packets in a single burst)
    - D9.4 Malformed Bedrock UDP datagrams & NetherNet HTTP payloads (+ TLS fast-reject)
    -> Verifies server survives every attack without crashing and a valid client joins immediately after.

  (D10) Reliability / Backup-Restore & Abrupt Kill Recovery:
    - D10.1 World persistence round-trip: place 6 sentinel blocks, verify live, /save-all,
            graceful shutdown (/stop), verify DataVersion 5023 in level.json, backup world dir,
            corrupt & wipe active world, restore from backup, restart server, verify 100% (6/6)
            restored blocks & DataVersion 5023 match.
    - D10.2 Interrupted / abrupt kill recovery: place sentinel blocks, /save-all, issue in-flight
            write, abruptly kill server (TerminateProcess/SIGKILL), restart server on same world dir,
            verify clean boot, valid DataVersion 5023 metadata, and 100% intact sentinel blocks.

Usage:
  python tools/difftest/security_recovery_verify.py --lw-bin ./livingworld.exe
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from pathlib import Path
from typing import Any

_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)

from difftest import (  # noqa: E402
    JAVA_PROTOCOL,
    Java263Bot,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
    encode_string,
    encode_varint,
)

MAX_DECOMPRESS_BYTES = 16 * 1024 * 1024  # 16,777,216 bytes (src/core/net.goose)
MAX_PACKETS_PER_TICK = 256               # src/protocol/java/poll.goose
EXPECTED_DATA_VERSION = 5023             # Java Edition 26.3
EXPECTED_BEDROCK_PROTOCOL = 2225         # Bedrock 26.66 NetherNet

CB_PLAY_SYSTEM_CHAT = 124
SB_PLAY_SET_HELD = 54


class VerifyJavaBot(Java263Bot):
    """Java 26.3 bot that captures raw System Chat packets for live /execute verification."""

    def __init__(self, host: str, port: int, username: str = "VerifyBot", timeout: float = 10.0):
        super().__init__(host, port, username=username, timeout=timeout)
        self.system_chat_raw: list[bytes] = []

    def _handle_play_packet(self, pid: int, data: bytes):
        if pid == CB_PLAY_SYSTEM_CHAT:
            self.system_chat_raw.append(data)
        super()._handle_play_packet(pid, data)

    def has_chat_marker(self, marker: str) -> bool:
        needle = marker.encode("utf-8")
        return any(needle in raw for raw in self.system_chat_raw)

    def verify_blocks_live(
        self, blocks: list[tuple[int, int, int, str]], prefix: str
    ) -> tuple[int, int, list[dict[str, Any]]]:
        matched = 0
        details: list[dict[str, Any]] = []
        for idx, (x, y, z, block_id) in enumerate(blocks):
            marker = f"{prefix}_{idx}"
            self.send_command(f"execute if block {x} {y} {z} {block_id} run say {marker}")
            deadline = time.monotonic() + 1.5
            ok = False
            while time.monotonic() < deadline:
                self.pump(0.15)
                if self.has_chat_marker(marker):
                    ok = True
                    break
            if ok:
                matched += 1
            details.append({"pos": [x, y, z], "block": block_id, "marker": marker, "matched": ok})
        return matched, len(blocks), details


def _start_lw_server(
    lw_bin: str,
    work_dir: str,
    host: str,
    java_port: int,
    log_name: str = "server.log",
) -> tuple[subprocess.Popen, Any]:
    log_path = os.path.join(work_dir, log_name)
    log_file = open(log_path, "wb")
    proc = subprocess.Popen(
        [os.path.abspath(lw_bin), "--no-tui"],
        cwd=work_dir,
        stdin=subprocess.PIPE,
        stdout=log_file,
        stderr=subprocess.STDOUT,
    )
    if not _wait_for_tcp_port(host, java_port, timeout=20.0):
        proc.kill()
        proc.wait(timeout=5)
        log_file.close()
        tail = Path(log_path).read_text(encoding="utf-8", errors="replace")[-1000:]
        raise RuntimeError(f"livingworld.exe did not listen on {host}:{java_port}\n{tail}")
    return proc, log_file


def _graceful_shutdown(proc: subprocess.Popen, log_file: Any, host: str, java_port: int, op_user: str = "DiffBot") -> int:
    """Stop LivingWorld gracefully via /stop from an op bot (fallback stdin 'stop\\n')."""
    try:
        bot = VerifyJavaBot(host, java_port, username=op_user, timeout=5.0)
        if bot.login():
            bot.pump(0.2)
            bot.send_command("stop")
            bot.pump(0.2)
        bot.close()
    except Exception:
        pass
    try:
        if proc.stdin and proc.poll() is None:
            proc.stdin.write(b"stop\n")
            proc.stdin.flush()
    except Exception:
        pass
    try:
        rc = proc.wait(timeout=15.0)
    except subprocess.TimeoutExpired:
        proc.terminate()
        rc = proc.wait(timeout=5.0)
    finally:
        try:
            log_file.close()
        except Exception:
            pass
    return int(rc)


def _check_valid_client_join(host: str, java_port: int, username: str) -> tuple[bool, str]:
    """Verify a fresh legitimate Java 26.3 client can connect, login, and receive chunks."""
    bot = VerifyJavaBot(host, java_port, username=username, timeout=8.0)
    try:
        if not bot.login():
            return False, f"login failed (reason={bot.disconnected_reason})"
        bot.pump(0.6)
        snap = bot.snapshot()
        ok = bool(snap.get("logged_in")) and bool(snap.get("chunks_received_gt0"))
        detail = f"logged_in={snap.get('logged_in')}, chunks={bot.chunks_received}, pos={snap.get('pos')}"
        return ok, detail
    except Exception as exc:
        return False, f"exception: {exc}"
    finally:
        bot.close()


def _send_raw_tcp(host: str, port: int, payload: bytes, read_timeout: float = 0.6) -> tuple[bool, bytes]:
    """Send raw bytes over TCP and return (peer_closed_or_reset, response_bytes)."""
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(2.0)
    try:
        s.connect((host, port))
        s.sendall(payload)
        s.settimeout(read_timeout)
        chunks: list[bytes] = []
        closed = False
        try:
            while True:
                data = s.recv(4096)
                if not data:
                    closed = True
                    break
                chunks.append(data)
        except (ConnectionResetError, BrokenPipeError):
            closed = True
        except socket.timeout:
            closed = False
        return closed, b"".join(chunks)
    except (ConnectionResetError, BrokenPipeError):
        return True, b""
    finally:
        try:
            s.close()
        except OSError:
            pass


def _find_level_json(worlds_dir: Path) -> Path | None:
    for p in sorted(worlds_dir.rglob("level.json")):
        return p
    return None


def run_d9_security_suite(lw_bin: str, host: str, java_port: int, bedrock_port: int) -> dict[str, Any]:
    """Execute all D9 security resilience probes against a live livingworld.exe instance."""
    work_dir = _prepare_lw_workdir(
        seed=90901,
        host=host,
        lw_port=java_port,
        bedrock_port=bedrock_port,
        level_type="minecraft:flat",
        gamemode="creative",
        extra_ops=["SecProbe", "BurstBot", "BombBot", "HealthCheck1", "HealthCheck2", "HealthCheck3", "HealthCheck4"],
    )
    proc, log_file = _start_lw_server(lw_bin, work_dir, host, java_port, "d9_server.log")
    results: dict[str, Any] = {"ports": {"java": java_port, "bedrock": bedrock_port}, "tests": {}}

    try:
        # ------------------------------------------------------------------
        # D9.1: Malformed Java handshake & VarInt overflow
        # ------------------------------------------------------------------
        d91_cases: list[dict[str, Any]] = []
        # 1. VarInt length overflow (>5 continuation bytes)
        closed, _ = _send_raw_tcp(host, java_port, b"\xff\xff\xff\xff\xff\xff\xff\x01")
        d91_cases.append({"case": "varint_overflow_7bytes", "closed": closed})

        # 2. Zero-length packet
        closed, _ = _send_raw_tcp(host, java_port, b"\x00\x00\x00\x00")
        d91_cases.append({"case": "zero_length_packet", "closed": closed})

        # 3. Negative VarInt length (-1 encoded as 5 bytes: ff ff ff ff 0f)
        closed, _ = _send_raw_tcp(host, java_port, b"\xff\xff\xff\xff\x0f\x00")
        d91_cases.append({"case": "negative_varint_length", "closed": closed})

        # 4. Truncated handshake with huge string length (32767) and only 4 bytes following
        bad_hs_inner = encode_varint(0x00) + encode_varint(JAVA_PROTOCOL) + encode_varint(32767) + b"ABCD"
        bad_hs_frame = encode_varint(len(bad_hs_inner)) + bad_hs_inner
        closed, _ = _send_raw_tcp(host, java_port, bad_hs_frame)
        d91_cases.append({"case": "truncated_handshake_string", "closed": closed})

        # 5. Handshake with invalid next_state=99 and protocol=-1
        inv_hs_inner = (
            encode_varint(0x00)
            + encode_varint(-1)
            + encode_string("localhost")
            + struct.pack(">H", java_port)
            + encode_varint(99)
        )
        closed, _ = _send_raw_tcp(host, java_port, encode_varint(len(inv_hs_inner)) + inv_hs_inner)
        d91_cases.append({"case": "invalid_handshake_next_state_99", "closed": closed})

        # 6. Random garbage stream
        closed, _ = _send_raw_tcp(host, java_port, bytes([(i * 73 + 19) & 0xFF for i in range(512)]))
        d91_cases.append({"case": "random_garbage_512b", "closed": closed})

        alive_1 = proc.poll() is None
        join_ok_1, join_detail_1 = _check_valid_client_join(host, java_port, "HealthCheck1")
        results["tests"]["D9.1_malformed_java_handshake_varint_overflow"] = {
            "pass": bool(alive_1 and join_ok_1),
            "server_alive": alive_1,
            "valid_client_join": join_ok_1,
            "valid_client_detail": join_detail_1,
            "probes": d91_cases,
        }

        # ------------------------------------------------------------------
        # D9.2: Oversized packet > MAX_DECOMPRESS_BYTES (16 MiB)
        # ------------------------------------------------------------------
        d92_probes: list[dict[str, Any]] = []
        # Sub-case A: Uncompressed packet length header > 16 MiB (16,777,217 bytes)
        oversized_hdr = encode_varint(MAX_DECOMPRESS_BYTES + 1) + b"\x00" * 64
        closed_a, _ = _send_raw_tcp(host, java_port, oversized_hdr)
        d92_probes.append({"case": "uncompressed_len_gt_16mib", "declared_bytes": MAX_DECOMPRESS_BYTES + 1, "closed": closed_a})

        # Sub-case B: Live compressed zlib decompression bomb (> 16 MiB uncompressed)
        bomb_bot = VerifyJavaBot(host, java_port, username="BombBot", timeout=8.0)
        bomb_sent = False
        bomb_comp_threshold = -1
        bomb_wire_len = 0
        bomb_uncomp_len = MAX_DECOMPRESS_BYTES + 65536  # 16,842,752 bytes (> 16 MiB)
        try:
            if bomb_bot.login():
                bomb_bot.pump(0.2)
                bomb_comp_threshold = bomb_bot.compression_threshold
                # 16 MiB + 64 KiB of zeros compresses to ~16.4 KiB (< RX_BUF_CAP=32768)
                bomb_zlib = zlib.compress(b"\x00" * bomb_uncomp_len, level=9)
                if bomb_comp_threshold >= 0:
                    frame_body = encode_varint(bomb_uncomp_len) + bomb_zlib
                else:
                    # Even if compression disabled, send oversized varint length frame
                    frame_body = encode_varint(bomb_uncomp_len) + bomb_zlib[:128]
                wire = encode_varint(len(frame_body)) + frame_body
                bomb_wire_len = len(wire)
                try:
                    bomb_bot.sock.sendall(wire)
                    bomb_sent = True
                except OSError:
                    bomb_sent = True
                # Also send corrupt zlib with bogus 20 MiB data_len
                corrupt_body = encode_varint(20_000_000) + b"\x78\x9c\xff\xff\xde\xad\xbe\xef"
                try:
                    bomb_bot.sock.sendall(encode_varint(len(corrupt_body)) + corrupt_body)
                except OSError:
                    pass
                time.sleep(0.4)
        finally:
            bomb_bot.close()

        d92_probes.append(
            {
                "case": "zlib_decompression_bomb_gt_16mib",
                "compression_threshold": bomb_comp_threshold,
                "uncompressed_bytes": bomb_uncomp_len,
                "wire_bytes": bomb_wire_len,
                "sent": bomb_sent,
            }
        )

        alive_2 = proc.poll() is None
        join_ok_2, join_detail_2 = _check_valid_client_join(host, java_port, "HealthCheck2")
        results["tests"]["D9.2_oversized_packet_gt_max_decompress_bytes"] = {
            "pass": bool(alive_2 and join_ok_2 and bomb_sent),
            "server_alive": alive_2,
            "valid_client_join": join_ok_2,
            "valid_client_detail": join_detail_2,
            "probes": d92_probes,
        }

        # ------------------------------------------------------------------
        # D9.3: Rate-limit burst (>256 pkt/tick)
        # ------------------------------------------------------------------
        burst_count = 400  # > MAX_PACKETS_PER_TICK (256) and > MAX_PACKETS_PER_SEC (200)
        burst_sent = 0
        burst_err: str | None = None
        burst_bot = VerifyJavaBot(host, java_port, username="BurstBot", timeout=8.0)
        t0 = time.monotonic()
        try:
            if not burst_bot.login():
                raise RuntimeError(f"BurstBot login failed: {burst_bot.disconnected_reason}")
            burst_bot.pump(0.2)
            t0 = time.monotonic()
            for i in range(burst_count):
                try:
                    burst_bot.send_packet(SB_PLAY_SET_HELD, struct.pack(">h", i % 9))
                    burst_sent += 1
                except OSError as exc:
                    burst_err = f"socket closed at pkt {i}: {exc}"
                    break
            burst_elapsed_ms = round((time.monotonic() - t0) * 1000.0, 2)
            time.sleep(0.35)
        finally:
            burst_bot.close()

        alive_3 = proc.poll() is None
        join_ok_3, join_detail_3 = _check_valid_client_join(host, java_port, "HealthCheck3")
        results["tests"]["D9.3_rate_limit_burst_gt_256_pkt_tick"] = {
            "pass": bool(alive_3 and join_ok_3 and burst_sent >= MAX_PACKETS_PER_TICK),
            "server_alive": alive_3,
            "burst_target": burst_count,
            "burst_sent": burst_sent,
            "burst_elapsed_ms": burst_elapsed_ms,
            "burst_disconnect_note": burst_err,
            "valid_client_join": join_ok_3,
            "valid_client_detail": join_detail_3,
        }

        # ------------------------------------------------------------------
        # D9.4: Malformed Bedrock UDP & NetherNet HTTP payloads
        # ------------------------------------------------------------------
        udp_payloads = [
            ("udp_1byte", b"\x00"),
            ("udp_truncated_stun", b"\x00\x01\x00\xff"),
            ("udp_bad_stun_cookie", struct.pack(">HHI12s", 0x0001, 0, 0xDEADBEEF, b"\x11" * 12)),
            ("udp_oversized_4096b", b"\xff" * 4096),
            ("udp_malformed_raknet", b"\x01\x00\x00\x00\x00\x00\xff\xff\x00\xfe\xfe\xfe\xfe\xfd\xfd\xfd\xfd"),
            ("udp_bogus_dtls_sctp", b"\x16\xfe\xfd" + bytes(range(256))),
        ]
        udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp_sent = 0
        try:
            for _, p in udp_payloads:
                udp_sock.sendto(p, (host, bedrock_port))
                udp_sent += 1
        finally:
            udp_sock.close()

        http_payloads = [
            ("http_invalid_verb", b"GARBAGE / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
            ("http_path_traversal", b"GET /../../../etc/passwd HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
            ("http_oversized_header_8k", b"GET /v1/join HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Junk: " + b"A" * 8192 + b"\r\n\r\n"),
            (
                "http_bad_sdp_huge_cl",
                b"POST /v1/join/not-a-valid-id HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                b"Content-Type: application/sdp\r\nContent-Length: 99999999\r\n\r\nv=bad\r\n",
            ),
            ("tcp_tls_client_hello", b"\x16\x03\x01\x00\x05\x01\x00\x00\x01\x00"),
        ]
        http_results: list[dict[str, Any]] = []
        for name, raw_req in http_payloads:
            closed_h, resp_h = _send_raw_tcp(host, bedrock_port, raw_req, read_timeout=0.5)
            first_line = resp_h.split(b"\r\n", 1)[0].decode("latin1", errors="replace") if resp_h else ""
            http_results.append({"case": name, "closed": closed_h, "status_line": first_line})

        # Verify NetherNet GET /v1/join still responds HTTP 200 with protocol 2225
        _, join_resp = _send_raw_tcp(
            host,
            bedrock_port,
            f"GET /v1/join HTTP/1.1\r\nHost: {host}:{bedrock_port}\r\nConnection: close\r\n\r\n".encode("ascii"),
            read_timeout=1.5,
        )
        nethernet_http_ok = False
        nethernet_protocol = None
        if b"\r\n\r\n" in join_resp:
            hdr_part, body_part = join_resp.split(b"\r\n\r\n", 1)
            if b"200" in hdr_part:
                try:
                    jdata = json.loads(body_part.decode("utf-8", errors="replace"))
                    nethernet_protocol = jdata.get("protocol")
                    nethernet_http_ok = nethernet_protocol == EXPECTED_BEDROCK_PROTOCOL
                except Exception:
                    pass

        alive_4 = proc.poll() is None
        join_ok_4, join_detail_4 = _check_valid_client_join(host, java_port, "HealthCheck4")
        results["tests"]["D9.4_malformed_bedrock_udp_nethernet_http"] = {
            "pass": bool(alive_4 and join_ok_4 and nethernet_http_ok),
            "server_alive": alive_4,
            "udp_malformed_sent": udp_sent,
            "http_probes": http_results,
            "nethernet_v1_join_http_200": nethernet_http_ok,
            "nethernet_protocol": nethernet_protocol,
            "valid_client_join": join_ok_4,
            "valid_client_detail": join_detail_4,
        }

    finally:
        rc = _graceful_shutdown(proc, log_file, host, java_port, op_user="SecProbe")
        results["shutdown_exit_code"] = rc
        shutil.rmtree(work_dir, ignore_errors=True)

    results["all_pass"] = all(t["pass"] for t in results["tests"].values())
    return results


def run_d10_backup_restore_test(lw_bin: str, host: str, java_port: int, bedrock_port: int) -> dict[str, Any]:
    """D10.1: Place blocks -> graceful shutdown -> backup -> corrupt/wipe -> restore -> restart -> verify 100% + DataVersion 5023."""
    work_dir = _prepare_lw_workdir(
        seed=10101,
        host=host,
        lw_port=java_port,
        bedrock_port=bedrock_port,
        level_type="minecraft:flat",
        gamemode="creative",
        extra_ops=["PersistBot", "RestoreBot"],
    )
    sentinel_blocks = [
        (4, 65, 4, "minecraft:gold_block"),
        (5, 65, 4, "minecraft:diamond_block"),
        (6, 65, 4, "minecraft:emerald_block"),
        (7, 65, 4, "minecraft:obsidian"),
        (8, 65, 4, "minecraft:redstone_block"),
        (9, 65, 4, "minecraft:lapis_block"),
    ]
    out: dict[str, Any] = {"ports": {"java": java_port, "bedrock": bedrock_port}, "sentinel_count": len(sentinel_blocks)}
    backup_dir = os.path.join(work_dir, "worlds_backup")

    try:
        # Phase 1: Boot, place blocks, verify live, save-all, graceful shutdown
        proc1, log1 = _start_lw_server(lw_bin, work_dir, host, java_port, "d10_run1.log")
        bot1 = VerifyJavaBot(host, java_port, username="PersistBot", timeout=10.0)
        try:
            if not bot1.login():
                raise RuntimeError(f"PersistBot login failed: {bot1.disconnected_reason}")
            bot1.pump(0.5)
            for x, y, z, block_id in sentinel_blocks:
                bot1.send_command(f"setblock {x} {y} {z} {block_id}")
                bot1.pump(0.12)
            pre_ok, pre_total, pre_details = bot1.verify_blocks_live(sentinel_blocks, "PRE_OK")
            bot1.send_command("save-all")
            bot1.pump(0.6)
        finally:
            bot1.close()

        rc1 = _graceful_shutdown(proc1, log1, host, java_port, op_user="PersistBot")
        out["phase1_pre_verify"] = {"matched": pre_ok, "total": pre_total, "details": pre_details}
        out["phase1_shutdown_exit_code"] = rc1

        # Phase 2: Verify DataVersion 5023 on disk, copy backup, corrupt & wipe active world, restore from backup
        worlds_dir = Path(work_dir) / "worlds"
        level_json_path = _find_level_json(worlds_dir)
        if level_json_path is None:
            raise RuntimeError(f"level.json not found under {worlds_dir}")
        meta_pre = json.loads(level_json_path.read_text(encoding="utf-8"))
        dv_pre = meta_pre.get("dataVersion")
        saved_files = [str(p.relative_to(worlds_dir)) for p in sorted(worlds_dir.rglob("*")) if p.is_file()]
        out["pre_backup_data_version"] = dv_pre
        out["pre_backup_file_count"] = len(saved_files)

        # Backup
        shutil.copytree(worlds_dir, backup_dir)

        # Corrupt then wipe active world directory
        level_json_path.write_text("{CORRUPT_TRUNCATED_LEVEL_JSON", encoding="utf-8")
        for p in list(worlds_dir.rglob("*")):
            if p.is_file() and p != level_json_path:
                p.write_bytes(b"\x00\xde\xad\xbe\xef")
        shutil.rmtree(worlds_dir)
        active_wiped = not worlds_dir.exists()

        # Restore from backup
        shutil.copytree(backup_dir, worlds_dir)
        out["corrupt_wipe_restore"] = {"active_wiped": active_wiped, "restored": worlds_dir.exists()}

        # Phase 3: Restart server on restored world, verify 100% blocks + DataVersion 5023
        proc2, log2 = _start_lw_server(lw_bin, work_dir, host, java_port, "d10_run2.log")
        bot2 = VerifyJavaBot(host, java_port, username="RestoreBot", timeout=10.0)
        try:
            if not bot2.login():
                raise RuntimeError(f"RestoreBot login failed: {bot2.disconnected_reason}")
            bot2.pump(0.6)
            post_ok, post_total, post_details = bot2.verify_blocks_live(sentinel_blocks, "POST_OK")
        finally:
            bot2.close()

        rc2 = _graceful_shutdown(proc2, log2, host, java_port, op_user="RestoreBot")
        level_json_post = _find_level_json(worlds_dir)
        meta_post = json.loads(level_json_post.read_text(encoding="utf-8")) if level_json_post else {}
        dv_post = meta_post.get("dataVersion")

        out["phase3_post_verify"] = {"matched": post_ok, "total": post_total, "details": post_details}
        out["phase3_shutdown_exit_code"] = rc2
        out["post_restore_data_version"] = dv_post
        out["pass"] = bool(
            pre_ok == len(sentinel_blocks)
            and post_ok == len(sentinel_blocks)
            and dv_pre == EXPECTED_DATA_VERSION
            and dv_post == EXPECTED_DATA_VERSION
            and active_wiped
            and rc1 == 0
            and rc2 == 0
        )
    finally:
        shutil.rmtree(work_dir, ignore_errors=True)

    return out


def run_d10_abrupt_kill_test(lw_bin: str, host: str, java_port: int, bedrock_port: int) -> dict[str, Any]:
    """D10.2: Abrupt kill (SIGKILL/TerminateProcess) recovery verification."""
    work_dir = _prepare_lw_workdir(
        seed=10202,
        host=host,
        lw_port=java_port,
        bedrock_port=bedrock_port,
        level_type="minecraft:flat",
        gamemode="creative",
        extra_ops=["KillBot", "RecoverBot"],
    )
    flushed_blocks = [
        (2, 65, 6, "minecraft:iron_block"),
        (3, 65, 6, "minecraft:copper_block"),
        (4, 65, 6, "minecraft:amethyst_block"),
    ]
    out: dict[str, Any] = {"ports": {"java": java_port, "bedrock": bedrock_port}, "flushed_count": len(flushed_blocks)}

    try:
        # Phase 1: Establish committed baseline (place blocks -> graceful shutdown flushes dirty chunks)
        proc0, log0 = _start_lw_server(lw_bin, work_dir, host, java_port, "d10_kill_run0.log")
        bot0 = VerifyJavaBot(host, java_port, username="KillBot", timeout=10.0)
        try:
            if not bot0.login():
                raise RuntimeError(f"KillBot login failed: {bot0.disconnected_reason}")
            bot0.pump(0.5)
            for x, y, z, block_id in flushed_blocks:
                bot0.send_command(f"setblock {x} {y} {z} {block_id}")
                bot0.pump(0.12)
            pre_ok, pre_total, _ = bot0.verify_blocks_live(flushed_blocks, "KILL_PRE")
        finally:
            bot0.close()
        rc0 = _graceful_shutdown(proc0, log0, host, java_port, op_user="KillBot")
        out["baseline_shutdown_exit_code"] = rc0

        # Phase 2: Restart, issue live in-flight mutations, then abruptly kill (TerminateProcess/SIGKILL)
        proc1, log1 = _start_lw_server(lw_bin, work_dir, host, java_port, "d10_kill_run1.log")
        bot1 = VerifyJavaBot(host, java_port, username="KillBot", timeout=10.0)
        try:
            if not bot1.login():
                raise RuntimeError(f"KillBot phase2 login failed: {bot1.disconnected_reason}")
            bot1.pump(0.4)
            bot1.send_command("setblock 5 65 6 minecraft:coal_block")
            bot1.send_command("setblock 6 65 6 minecraft:stone")
            bot1.send_command("save-all")
            time.sleep(0.05)
            proc1.kill()
            kill_rc = proc1.wait(timeout=10.0)
        finally:
            bot1.close()
            try:
                log1.close()
            except Exception:
                pass

        out["pre_kill_matched"] = pre_ok
        out["abrupt_kill_exit_code"] = int(kill_rc)

        # Verify level.json survived abrupt kill cleanly (atomic write)
        worlds_dir = Path(work_dir) / "worlds"
        level_json_path = _find_level_json(worlds_dir)
        meta_after_kill = json.loads(level_json_path.read_text(encoding="utf-8")) if level_json_path else {}
        dv_after_kill = meta_after_kill.get("dataVersion")
        out["data_version_after_kill"] = dv_after_kill

        # Phase 2: Restart on same world dir, verify clean boot + 100% flushed blocks intact
        proc2, log2 = _start_lw_server(lw_bin, work_dir, host, java_port, "d10_kill_run2.log")
        bot2 = VerifyJavaBot(host, java_port, username="RecoverBot", timeout=10.0)
        try:
            if not bot2.login():
                raise RuntimeError(f"RecoverBot login failed: {bot2.disconnected_reason}")
            bot2.pump(0.6)
            post_ok, post_total, post_details = bot2.verify_blocks_live(flushed_blocks, "KILL_POST")
        finally:
            bot2.close()

        rc2 = _graceful_shutdown(proc2, log2, host, java_port, op_user="RecoverBot")
        out["post_recovery_verify"] = {"matched": post_ok, "total": post_total, "details": post_details}
        out["recovery_shutdown_exit_code"] = rc2
        out["pass"] = bool(
            pre_ok == len(flushed_blocks)
            and post_ok == len(flushed_blocks)
            and kill_rc != 0
            and dv_after_kill == EXPECTED_DATA_VERSION
            and rc2 == 0
        )
    finally:
        shutil.rmtree(work_dir, ignore_errors=True)

    return out


def main() -> int:
    ap = argparse.ArgumentParser(description="LivingWorld-New D9 Security & D10 Recovery Live Verifier")
    ap.add_argument("--lw-bin", default="./livingworld.exe", help="Path to livingworld.exe binary")
    ap.add_argument("--host", default="127.0.0.1", help="Bind/target localhost address")
    ap.add_argument("--port-base", type=int, default=25860, help="Base port (uses 6 consecutive ports in 25860-25879)")
    ap.add_argument("--json-out", default="", help="Optional path to write full JSON evidence report")
    args = ap.parse_args()

    if not os.path.isfile(args.lw_bin):
        print(f"ERROR: livingworld binary not found: {args.lw_bin}", file=sys.stderr)
        return 2

    t_start = time.monotonic()
    report: dict[str, Any] = {
        "binary": os.path.abspath(args.lw_bin),
        "host": args.host,
        "port_base": args.port_base,
    }

    print("=== [D9] Security Resilience Verification ===")
    d9 = run_d9_security_suite(args.lw_bin, args.host, args.port_base, args.port_base + 1)
    report["D9_security"] = d9
    for k, v in d9["tests"].items():
        print(f"  [{'PASS' if v['pass'] else 'FAIL'}] {k} (alive={v['server_alive']}, join={v['valid_client_join']})")

    print("=== [D10.1] World Persistence Backup/Restore Round-Trip ===")
    d10_1 = run_d10_backup_restore_test(args.lw_bin, args.host, args.port_base + 2, args.port_base + 3)
    report["D10_1_backup_restore"] = d10_1
    print(
        f"  [{'PASS' if d10_1['pass'] else 'FAIL'}] D10.1_backup_restore "
        f"(pre={d10_1['phase1_pre_verify']['matched']}/{d10_1['phase1_pre_verify']['total']}, "
        f"post={d10_1['phase3_post_verify']['matched']}/{d10_1['phase3_post_verify']['total']}, "
        f"DataVersion={d10_1['pre_backup_data_version']}->{d10_1['post_restore_data_version']})"
    )

    print("=== [D10.2] Interrupted / Abrupt Kill Recovery ===")
    d10_2 = run_d10_abrupt_kill_test(args.lw_bin, args.host, args.port_base + 4, args.port_base + 5)
    report["D10_2_abrupt_kill"] = d10_2
    print(
        f"  [{'PASS' if d10_2['pass'] else 'FAIL'}] D10.2_abrupt_kill_recovery "
        f"(kill_rc={d10_2['abrupt_kill_exit_code']}, "
        f"recovered={d10_2['post_recovery_verify']['matched']}/{d10_2['post_recovery_verify']['total']}, "
        f"DataVersion={d10_2['data_version_after_kill']})"
    )

    all_pass = bool(d9["all_pass"] and d10_1["pass"] and d10_2["pass"])
    report["all_pass"] = all_pass
    report["duration_sec"] = round(time.monotonic() - t_start, 2)

    if args.json_out:
        Path(args.json_out).write_text(json.dumps(report, indent=2), encoding="utf-8")

    print(f"\nOVERALL: {'PASS' if all_pass else 'FAIL'} ({report['duration_sec']}s)")
    return 0 if all_pass else 1


if __name__ == "__main__":
    sys.exit(main())
