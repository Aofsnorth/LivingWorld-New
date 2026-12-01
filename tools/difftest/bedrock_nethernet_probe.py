#!/usr/bin/env python3
"""Run an isolated BDS NetherNet signaling and WebRTC oracle probe.

Requires aiortc (install in an isolated virtual environment). A transport
connection alone is deliberately not counted as gameplay parity.
"""
import argparse
import asyncio
import base64
import json
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import uuid

from aiortc import RTCConfiguration, RTCPeerConnection, RTCSessionDescription
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils
from bedrock_nethernet_game import gameplay, login_payload


def compact_json(value):
    return json.dumps(value, separators=(",", ":"), sort_keys=True).encode()


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def jws(key, claims, header, detached=False):
    h, p = b64url(compact_json(header)), b64url(compact_json(claims))
    der = key.sign(f"{h}.{p}".encode(), ec.ECDSA(hashes.SHA384()))
    r, s = utils.decode_dss_signature(der)
    return f"{h}.{'' if detached else p}.{b64url(r.to_bytes(48, 'big') + s.to_bytes(48, 'big'))}"


def signed_offer(sdp, username):
    """Local offline identity (not an Xbox or service-issued account)."""
    key = ec.generate_private_key(ec.SECP384R1())
    cpk = base64.b64encode(key.public_key().public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)).decode()
    now = int(time.time())
    identity = str(uuid.uuid5(uuid.NAMESPACE_DNS, f"LivingWorldOracle:{username}"))
    # Offline token shape used by JSPrismarine OfflineAuthProvider 0.27.0;
    # the installed BDS also contains the cpk/xid/xname/leguuid claim names.
    # An offline identity has no XUID, PlayFab identity or service issuer.
    token = jws(key, {"cpk": cpk, "xname": username, "xid": "", "leguuid": identity,
                     "mid": "", "tid": "", "ipt": "",
                     "aud": "api://auth-minecraft-services/multiplayer", "iat": now,
                     "nbf": now - 21600, "exp": now + 21600}, {"alg": "ES384", "x5u": cpk})
    lines = [line for line in sdp.splitlines() if not line.startswith("a=fingerprint:")
             or line.startswith("a=fingerprint:sha-256 ")]
    fingerprints = [{"algorithm": line.split(":", 1)[1].split()[0],
                     "digest": line.split()[1]} for line in lines if line.startswith("a=fingerprint:")]
    signature = jws(key, {"fingerprint": fingerprints}, {"alg": "ES384"}, detached=True)
    envelope = {"idp": {"domain": "self", "protocol": "default"},
                "assertion": compact_json({"token": token, "fingerprints": signature}).decode()}
    index = next(i for i, line in enumerate(lines) if line.startswith("m="))
    lines.insert(index, "a=identity:" + base64.b64encode(compact_json(envelope)).decode())
    return "\r\n".join(lines) + "\r\n", key, token, identity, cpk


def request(url, offer=None):
    req = urllib.request.Request(url, data=offer, headers={
        "Content-Type": "application/sdp",
    } if offer is not None else {})
    try:
        response = urllib.request.urlopen(req, timeout=10)
    except urllib.error.HTTPError as exc:
        response = exc
    with response:
        return response.status, response.read().decode("utf-8", "replace"), dict(response.headers)


def raw_http(port, path, offer=None):
    body = offer or b""
    method = "POST" if offer is not None else "GET"
    headers = (f"{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
               f"Connection: close\r\nContent-Length: {len(body)}\r\n"
               + ("Content-Type: application/sdp\r\n" if offer is not None else "") + "\r\n")
    with socket.create_connection(("127.0.0.1", port), timeout=3) as conn:
        conn.sendall(headers.encode("ascii") + body)
        chunks = []
        while True:
            try:
                chunk = conn.recv(65536)
            except socket.timeout:
                break
            if not chunk:
                break
            chunks.append(chunk)
    return b"".join(chunks).decode("utf-8", "replace")


async def probe(port, report, unsigned=False):
    base = f"http://127.0.0.1:{port}/v1/join"
    status, body, headers = await asyncio.to_thread(request, base)
    report["capability"] = {"status": status, "body": body, "headers": headers}
    if not body:
        report["capability_raw"] = await asyncio.to_thread(raw_http, port, "/v1/join")
    if status != 200:
        raise RuntimeError(f"Capability HTTP {status}")
    pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
    try:
        reliable = pc.createDataChannel("ReliableDataChannel", ordered=True)
        unreliable = pc.createDataChannel("UnreliableDataChannel", ordered=False, maxRetransmits=0)
        offer = await pc.createOffer()
        await pc.setLocalDescription(offer)
        sdp = pc.localDescription.sdp
        username = f"OracleBot{report['attempt']}"
        if not unsigned:
            sdp, key, token, identity, cpk = signed_offer(sdp, username)
        report["offer_candidates"] = [line for line in pc.localDescription.sdp.splitlines()
                                      if line.startswith("a=candidate:")]
        network_id = str(uuid.uuid4().int & ((1 << 64) - 1))
        status, body, headers = await asyncio.to_thread(request, base + "/" + network_id,
                                               sdp.encode())
        report["answer"] = {"status": status, "body": body, "headers": headers}
        if status != 200 or not body.startswith("v=0"):
            report["answer_raw"] = await asyncio.to_thread(raw_http, port, "/v1/join/" + network_id,
                                                           sdp.encode())
            raise RuntimeError(f"No SDP answer: HTTP {status}, body {body[:80]!r}")
        answer = "\r\n".join(line for line in body.splitlines()
                              if not line.startswith("a=identity:")) + "\r\n"
        await pc.setRemoteDescription(RTCSessionDescription(sdp=answer, type="answer"))
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if reliable.readyState == unreliable.readyState == "open":
                break
            if pc.connectionState == "failed":
                break
            await asyncio.sleep(.1)
        report["transport"] = {"connection": pc.connectionState, "ice": pc.iceConnectionState,
                               "reliable": reliable.readyState, "unreliable": unreliable.readyState}
        if reliable.readyState != "open" or unreliable.readyState != "open":
            raise RuntimeError("Data channels did not open")
        if not unsigned:
            await gameplay(reliable, unreliable, report,
                           login_payload(username, port, identity, cpk, key, token, jws))
    finally:
        try:
            await asyncio.wait_for(pc.close(), timeout=5)
        except TimeoutError:
            report["close_timeout"] = True


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--distribution", default=".cache/bds-1.26.66.1")
    ap.add_argument("--port", type=int, default=39760)
    ap.add_argument("--out", required=True)
    ap.add_argument("--unsigned", action="store_true", help="Reproduce missing-identity rejection")
    args = ap.parse_args()
    if not 39760 <= args.port < 65535:
        ap.error("use an isolated port >= 39760")
    report = {"ok": False, "attempts": []}
    with tempfile.TemporaryDirectory(prefix="lw-bds-nethernet-") as tmp:
        root = Path(tmp) / "server"
        shutil.copytree(Path(args.distribution).resolve(strict=True), root)
        properties = root / "server.properties"
        overrides = {"server-port": str(args.port), "server-portv6": str(args.port + 1),
                     "server-ip": "127.0.0.1", "server-udp-ports": str(args.port),
                     "online-mode": "false", "allow-list": "false", "allow-cheats": "true",
                     "gamemode": "creative", "level-name": "oracle_nethernet", "level-seed": "12345",
                     "level-type": "FLAT", "enable-lan-visibility": "false", "transport": "nethernet"}
        lines = [line for line in properties.read_text(encoding="utf-8-sig").splitlines()
                 if line.partition("=")[0] not in overrides]
        properties.write_text("\n".join(lines + [f"{k}={v}" for k, v in overrides.items()]) + "\n", encoding="utf-8")
        exe = root / ("bedrock_server.exe" if (root / "bedrock_server.exe").exists() else "bedrock_server")
        log_path = Path(tmp) / "server.log"
        with log_path.open("wb") as log:
            proc = subprocess.Popen([str(exe)], cwd=root, stdin=subprocess.PIPE,
                                    stdout=log, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 60
                while time.monotonic() < deadline and proc.poll() is None:
                    if "Server started" in log_path.read_text(encoding="utf-8", errors="replace"):
                        break
                    time.sleep(.25)
                for number in range(1, 4):
                    attempt = {"attempt": number, "ok": False}
                    try:
                        asyncio.run(probe(args.port, attempt, args.unsigned))
                    except Exception as exc:
                        attempt["error"] = repr(exc)
                    report["attempts"].append(attempt)
                    print(json.dumps({k: v for k, v in attempt.items() if k != "answer"}), flush=True)
                    if attempt["ok"]:
                        break
            finally:
                if proc.poll() is None:
                    proc.stdin.write(b"stop\n")
                    proc.stdin.flush()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
        report["server_log"] = log_path.read_text(encoding="utf-8", errors="replace")
    report["ok"] = any(attempt["ok"] for attempt in report["attempts"])
    Path(args.out).write_text(json.dumps(report, indent=2), encoding="utf-8")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
