#!/usr/bin/env python3
"""
End-to-end live smoke test for LivingWorld pure-Goose Bedrock 26.66 (Protocol 2225) NetherNet:
  1. GET /v1/join returns HTTP 200 JSON with protocol: 2225 and version: "1.26.66"
  2. TLS ClientHello (0x16 0x03 0x01 ...) on TCP Bedrock port is fast-rejected in < 100ms
  3. POST /v1/join/{networkId} with SDP offer returns HTTP 200 application/sdp with
     RFC 8827 a=identity ES384 JWT + detached JWS cryptographically matching a=fingerprint:sha-256
  4. UDP STUN Binding Request (0x0001) receives valid Binding Success Response (0x0101)
     with XOR-MAPPED-ADDRESS (+ MESSAGE-INTEGRITY and FINGERPRINT verification)

Usage:
  python tools/difftest/nethernet_smoke.py
  python tools/difftest/nethernet_smoke.py --no-boot --host 127.0.0.1 --port 19132
"""
import argparse
import base64
import hashlib
import hmac
import json
import os
import secrets
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

EXPECTED_PROTOCOL = 2225
EXPECTED_VERSION = "1.26.66"
STUN_MAGIC_COOKIE = 0x2112A442
STUN_FINGERPRINT_XOR = 0x5354554E

# NIST P-384 (secp384r1) curve parameters for pure-Python ES384 verification
_P384_P = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFFFF0000000000000000FFFFFFFF
_P384_A = _P384_P - 3
_P384_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFC7634D81F4372DDF581A0DB248B0A77AECEC196ACCC52973
_P384_GX = 0xAA87CA22BE8B05378EB1C71EF320AD746E1D3B628BA79B9859F741E082542A385502F25DBF55296C3A545E3872760AB7
_P384_GY = 0x3617DE4A96262C6F5D9E98BF9292DC29F8F41DBD289A147CE9DA3113B5F0B8C00A60B1CE1D7E819D7A431D7C90EA0E5F


def _ec_add(p1, p2):
    if p1 is None:
        return p2
    if p2 is None:
        return p1
    x1, y1 = p1
    x2, y2 = p2
    if x1 == x2:
        if (y1 + y2) % _P384_P == 0:
            return None
        lam = ((3 * x1 * x1 + _P384_A) * pow(2 * y1, -1, _P384_P)) % _P384_P
    else:
        lam = ((y2 - y1) * pow(x2 - x1, -1, _P384_P)) % _P384_P
    x3 = (lam * lam - x1 - x2) % _P384_P
    y3 = (lam * (x1 - x3) - y1) % _P384_P
    return (x3, y3)


def _ec_mul(k: int, pt):
    res = None
    addend = pt
    while k > 0:
        if k & 1:
            res = _ec_add(res, addend)
        addend = _ec_add(addend, addend)
        k >>= 1
    return res


def verify_es384(pub_x: bytes, pub_y: bytes, signing_input: bytes, raw_sig: bytes) -> bool:
    """Verify an ES384 (ECDSA P-384 + SHA-384) JWS signature (96-byte raw r||s)."""
    if len(pub_x) != 48 or len(pub_y) != 48 or len(raw_sig) != 96:
        return False
    r = int.from_bytes(raw_sig[:48], "big")
    s = int.from_bytes(raw_sig[48:], "big")
    if not (1 <= r < _P384_N and 1 <= s < _P384_N):
        return False
    qx = int.from_bytes(pub_x, "big")
    qy = int.from_bytes(pub_y, "big")
    e = int.from_bytes(hashlib.sha384(signing_input).digest(), "big")
    w = pow(s, -1, _P384_N)
    u1 = (e * w) % _P384_N
    u2 = (r * w) % _P384_N
    pt = _ec_add(_ec_mul(u1, (_P384_GX, _P384_GY)), _ec_mul(u2, (qx, qy)))
    if pt is None:
        return False
    return (pt[0] % _P384_N) == r


def b64url_decode(s: str) -> bytes:
    pad = "=" * ((4 - len(s) % 4) % 4)
    return base64.urlsafe_b64decode(s + pad)


def b64url_encode(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode("ascii")


def find_free_port_tcp_udp(host: str = "127.0.0.1") -> int:
    """Find a local port free on both TCP and UDP."""
    for _ in range(64):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as st:
            st.bind((host, 0))
            port = st.getsockname()[1]
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as su:
            try:
                su.bind((host, port))
                return port
            except OSError:
                continue
    raise RuntimeError("Could not allocate a free TCP+UDP port")


def http_raw_request(host: str, port: int, req_bytes: bytes, timeout: float = 3.0) -> tuple[int, dict[str, str], bytes]:
    with socket.create_connection((host, port), timeout=timeout) as sock:
        sock.settimeout(timeout)
        sock.sendall(req_bytes)
        chunks = []
        while True:
            try:
                data = sock.recv(65536)
            except socket.timeout:
                break
            if not data:
                break
            chunks.append(data)
    raw = b"".join(chunks)
    sep = raw.find(b"\r\n\r\n")
    if sep < 0:
        raise RuntimeError(f"Malformed HTTP response ({len(raw)} bytes): {raw[:120]!r}")
    hdr_text = raw[:sep].decode("iso-8859-1")
    body = raw[sep + 4:]
    lines = hdr_text.split("\r\n")
    parts = lines[0].split(" ", 2)
    status = int(parts[1]) if len(parts) >= 2 and parts[1].isdigit() else 0
    headers: dict[str, str] = {}
    for line in lines[1:]:
        if ":" in line:
            k, v = line.split(":", 1)
            headers[k.strip().lower()] = v.strip()
    return status, headers, body


def check_get_v1_join(host: str, port: int) -> dict:
    req = (
        f"GET /v1/join HTTP/1.1\r\n"
        f"Host: {host}:{port}\r\n"
        f"Connection: close\r\n"
        f"\r\n"
    ).encode("ascii")
    status, headers, body = http_raw_request(host, port, req)
    payload = json.loads(body.decode("utf-8"))
    ok = (
        status == 200
        and "application/json" in headers.get("content-type", "").lower()
        and payload.get("protocol") == EXPECTED_PROTOCOL
        and payload.get("version") == EXPECTED_VERSION
    )
    return {
        "ok": ok,
        "status": status,
        "content_type": headers.get("content-type", ""),
        "body": payload,
    }


def check_tls_clienthello_fast_reject(host: str, port: int, max_ms: float = 100.0) -> dict:
    # Minimal TLS ClientHello record starting with 0x16 0x03 0x01 ...
    client_hello = bytes([
        0x16, 0x03, 0x01, 0x00, 0x2F,
        0x01, 0x00, 0x00, 0x2B,
        0x03, 0x03,
    ]) + (b"\x00" * 32) + bytes([0x00, 0x00, 0x02, 0x13, 0x01, 0x01, 0x00])

    with socket.create_connection((host, port), timeout=2.0) as sock:
        sock.settimeout(1.0)
        t0 = time.perf_counter()
        sock.sendall(client_hello)
        rejected_via = ""
        received = b""
        try:
            received = sock.recv(1024)
            if received == b"":
                rejected_via = "eof"
            else:
                rejected_via = f"unexpected_data({len(received)}B)"
        except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError, OSError) as exc:
            rejected_via = f"reset({type(exc).__name__})"
        elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 2)

    ok = (rejected_via == "eof" or rejected_via.startswith("reset(")) and elapsed_ms < max_ms
    return {
        "ok": ok,
        "elapsed_ms": elapsed_ms,
        "max_ms": max_ms,
        "rejected_via": rejected_via,
    }


def check_post_v1_join_sdp(host: str, port: int, network_id: str = "9876543210123456") -> dict:
    sdp_offer = (
        "v=0\r\n"
        "o=- 123456789 2 IN IP4 127.0.0.1\r\n"
        "s=-\r\n"
        "t=0 0\r\n"
        "a=group:BUNDLE 0\r\n"
        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
        "c=IN IP4 0.0.0.0\r\n"
        "a=ice-ufrag:smokefrag\r\n"
        "a=ice-pwd:smoketesticepassword0123456789\r\n"
        "a=fingerprint:sha-256 00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF\r\n"
        "a=setup:actpass\r\n"
        "a=mid:0\r\n"
        "a=sctp-port:5000\r\n"
    ).encode("utf-8")

    req = (
        f"POST /v1/join/{network_id} HTTP/1.1\r\n"
        f"Host: {host}:{port}\r\n"
        f"Content-Type: application/sdp\r\n"
        f"Content-Length: {len(sdp_offer)}\r\n"
        f"Connection: close\r\n"
        f"\r\n"
    ).encode("ascii") + sdp_offer

    status, headers, body = http_raw_request(host, port, req)
    sdp_text = body.decode("utf-8", "replace")
    sdp_lines = [ln.strip() for ln in sdp_text.splitlines() if ln.strip()]

    fp_val = ""
    ident_b64 = ""
    ice_ufrag = ""
    ice_pwd = ""
    candidate = ""
    for ln in sdp_lines:
        if ln.startswith("a=fingerprint:sha-256 "):
            fp_val = ln.split(" ", 1)[1].strip()
        elif ln.startswith("a=identity:"):
            ident_b64 = ln[len("a=identity:"):].strip()
        elif ln.startswith("a=ice-ufrag:"):
            ice_ufrag = ln[len("a=ice-ufrag:"):].strip()
        elif ln.startswith("a=ice-pwd:"):
            ice_pwd = ln[len("a=ice-pwd:"):].strip()
        elif ln.startswith("a=candidate:"):
            candidate = ln[len("a=candidate:"):].strip()

    # Decode RFC 8827 a=identity outer envelope -> inner assertion -> ES384 JWT + detached JWS
    envelope = json.loads(base64.b64decode(ident_b64).decode("utf-8"))
    assertion = json.loads(envelope["assertion"])
    token = assertion["token"]
    fp_jws = assertion["fingerprints"]

    t_hdr_b64, t_pay_b64, t_sig_b64 = token.split(".")
    t_hdr = json.loads(b64url_decode(t_hdr_b64).decode("utf-8"))
    t_pay = json.loads(b64url_decode(t_pay_b64).decode("utf-8"))
    t_sig = b64url_decode(t_sig_b64)

    cpk = t_pay.get("cpk", {})
    pub_x = b64url_decode(cpk["x"])
    pub_y = b64url_decode(cpk["y"])

    jwt_sig_valid = verify_es384(pub_x, pub_y, f"{t_hdr_b64}.{t_pay_b64}".encode("ascii"), t_sig)

    # Detached JWS over canonical RFC 8827 / Mojang fingerprint JSON bound to SDP a=fingerprint:sha-256
    j_hdr_b64, j_empty, j_sig_b64 = fp_jws.split(".")
    j_hdr = json.loads(b64url_decode(j_hdr_b64).decode("utf-8"))
    j_sig = b64url_decode(j_sig_b64)
    canonical_fp_json = json.dumps(
        {"fingerprint": [{"algorithm": "sha-256", "digest": fp_val}]},
        separators=(",", ":"),
    ).encode("utf-8")
    detached_input = f"{j_hdr_b64}.{b64url_encode(canonical_fp_json)}".encode("ascii")
    fp_jws_matches_sdp = (j_empty == "") and verify_es384(pub_x, pub_y, detached_input, j_sig)

    ok = (
        status == 200
        and "application/sdp" in headers.get("content-type", "").lower()
        and bool(fp_val)
        and t_hdr.get("alg") == "ES384"
        and t_hdr.get("typ") == "JWT"
        and cpk.get("kty") == "EC"
        and cpk.get("crv") == "P-384"
        and j_hdr.get("alg") == "ES384"
        and jwt_sig_valid
        and fp_jws_matches_sdp
    )
    return {
        "ok": ok,
        "status": status,
        "content_type": headers.get("content-type", ""),
        "fingerprint_sha256": fp_val,
        "jwt_header": t_hdr,
        "jwt_iss": t_pay.get("iss"),
        "jwt_crv": cpk.get("crv"),
        "jwt_es384_signature_valid": jwt_sig_valid,
        "detached_jws_matches_sdp_fingerprint": fp_jws_matches_sdp,
        "ice_ufrag": ice_ufrag,
        "ice_pwd": ice_pwd,
        "candidate": candidate,
    }


def check_udp_stun_binding(host: str, port: int, ice_pwd: str = "") -> dict:
    tx_id = secrets.token_bytes(12)
    req = struct.pack(">HHI", 0x0001, 0, STUN_MAGIC_COOKIE) + tx_id

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        local_port = sock.getsockname()[1]
        sock.settimeout(2.0)
        sock.sendto(req, (host, port))
        resp, _ = sock.recvfrom(2048)

    if len(resp) < 20:
        return {"ok": False, "error": f"STUN response too short ({len(resp)} bytes)"}

    msg_type, msg_len, magic = struct.unpack_from(">HHI", resp, 0)
    resp_tx = resp[8:20]

    xor_mapped_ip = None
    xor_mapped_port = None
    mi_ok = None
    fp_ok = None

    off = 20
    end = min(len(resp), 20 + msg_len)
    while off + 4 <= end:
        atype, alen = struct.unpack_from(">HH", resp, off)
        val_start = off + 4
        val_end = val_start + alen
        if val_end > len(resp):
            break
        val = resp[val_start:val_end]
        if atype == 0x0020 and alen == 8 and val[1] == 0x01:
            xport = struct.unpack_from(">H", val, 2)[0]
            xor_mapped_port = xport ^ (STUN_MAGIC_COOKIE >> 16)
            mc_bytes = struct.pack(">I", STUN_MAGIC_COOKIE)
            xor_mapped_ip = ".".join(str(val[4 + i] ^ mc_bytes[i]) for i in range(4))
        elif atype == 0x0008 and alen == 20 and ice_pwd:
            # RFC 5389 MESSAGE-INTEGRITY: length in header covers up through MESSAGE-INTEGRITY
            mi_len = (off + 4 + alen) - 20
            mi_buf = resp[:2] + struct.pack(">H", mi_len) + resp[4:off]
            expected_mac = hmac.new(ice_pwd.encode("utf-8"), mi_buf, hashlib.sha1).digest()
            mi_ok = hmac.compare_digest(val, expected_mac)
        elif atype == 0x8028 and alen == 4:
            got_fp = struct.unpack_from(">I", val, 0)[0]
            expected_fp = (zlib.crc32(resp[:off]) & 0xFFFFFFFF) ^ STUN_FINGERPRINT_XOR
            fp_ok = (got_fp == expected_fp)
        # STUN attributes are padded to 4-byte boundaries
        off = val_end + ((4 - (alen % 4)) % 4)

    ok = (
        msg_type == 0x0101
        and magic == STUN_MAGIC_COOKIE
        and resp_tx == tx_id
        and xor_mapped_ip == "127.0.0.1"
        and xor_mapped_port == local_port
        and (mi_ok is not False)
        and (fp_ok is not False)
    )
    return {
        "ok": ok,
        "msg_type": f"0x{msg_type:04x}",
        "magic_cookie_ok": magic == STUN_MAGIC_COOKIE,
        "tx_id_match": resp_tx == tx_id,
        "xor_mapped_address": f"{xor_mapped_ip}:{xor_mapped_port}" if xor_mapped_ip else None,
        "expected_local_port": local_port,
        "message_integrity_ok": mi_ok,
        "fingerprint_ok": fp_ok,
    }


def wait_for_tcp(host: str, port: int, timeout: float = 10.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection((host, port), timeout=0.25):
                return True
        except OSError:
            time.sleep(0.1)
    return False


def run_nethernet_smoke(host: str, port: int) -> dict:
    r_join = check_get_v1_join(host, port)
    r_tls = check_tls_clienthello_fast_reject(host, port)
    r_sdp = check_post_v1_join_sdp(host, port)
    r_stun = check_udp_stun_binding(host, port, ice_pwd=r_sdp.get("ice_pwd", ""))

    ok = all(r["ok"] for r in (r_join, r_tls, r_sdp, r_stun))
    return {
        "ok": ok,
        "host": host,
        "port": port,
        "checks": {
            "get_v1_join": r_join,
            "tls_clienthello_fast_reject": r_tls,
            "post_v1_join_sdp_identity": r_sdp,
            "udp_stun_binding": r_stun,
        },
    }


def main():
    ap = argparse.ArgumentParser(description="Live pure-Goose NetherNet smoke test for LivingWorld")
    ap.add_argument("--bin", default="./livingworld.exe", help="Path to livingworld.exe binary")
    ap.add_argument("--host", default="127.0.0.1", help="Host to bind/connect")
    ap.add_argument("--port", type=int, default=0, help="Bedrock TCP/UDP port (0 = auto free port when booting)")
    ap.add_argument("--no-boot", action="store_true", help="Connect to an already-running instance instead of booting --bin")
    ap.add_argument("--out", default="", help="Optional path to write JSON report")
    args = ap.parse_args()

    proc = None
    tmp_ctx = None
    try:
        if args.no_boot:
            port = args.port or 19132
        else:
            port = args.port or find_free_port_tcp_udp(args.host)
            java_port = find_free_port_tcp_udp(args.host)
            while java_port == port:
                java_port = find_free_port_tcp_udp(args.host)
            tmp_ctx = tempfile.TemporaryDirectory(prefix="lw_nethernet_smoke_")
            td = tmp_ctx.name
            cfg_path = os.path.join(td, "config.yml")
            world_dir = os.path.join(td, "worlds").replace("\\", "/")
            with open(cfg_path, "w", encoding="utf-8", newline="\n") as f:
                f.write(
                    f"serverName: NetherNetSmoke\n"
                    f"motd: NetherNetSmoke\n"
                    f"defaultGamemode: 1\n"
                    f"ops:\n"
                    f"  - BedrockSmoke\n"
                    f"world:\n"
                    f"  type: superflat\n"
                    f"  seed: 12345\n"
                    f"  spawn:\n"
                    f"    x: 0\n"
                    f"    y: 4\n"
                    f"    z: 0\n"
                    f"  persistence: false\n"
                    f"  directory: {world_dir}\n"
                    f"  difficulty: peaceful\n"
                    f"  spawnMobs: false\n"
                    f"java:\n"
                    f"  bind: {args.host}\n"
                    f"  port: {java_port}\n"
                    f"  onlineMode: false\n"
                    f"  maxPlayers: 4\n"
                    f"bedrock:\n"
                    f"  bind: {args.host}\n"
                    f"  port: {port}\n"
                    f"  authDisabled: true\n"
                    f"  maxPlayers: 4\n"
                )
            proc = subprocess.Popen(
                [args.bin, "--no-tui", "--config", cfg_path],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
            if not wait_for_tcp(args.host, port, timeout=10.0):
                raise RuntimeError(f"Timed out waiting for {args.bin} NetherNet TCP on {args.host}:{port}")

        report = run_nethernet_smoke(args.host, port)
    finally:
        if proc is not None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=3)
        if tmp_ctx is not None:
            tmp_ctx.cleanup()

    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))
    sys.exit(0 if report.get("ok", False) else 1)


if __name__ == "__main__":
    main()
