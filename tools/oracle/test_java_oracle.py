#!/usr/bin/env python3
"""
Unit and live smoke tests for LivingWorld-New Java 26.3 oracle infrastructure:
  - tools/oracle/java_version.py (jar inspection, protocol 777 / data version 5023 verification, SLP ping)
  - tools/oracle/trace_cache.py (deterministic hashing, invalidation, integrity, .cache/.gitignore guards)
  - tools/oracle/java_pool.py (port-range isolation, pooling, eviction, failure cleanup, shutdown)
  - tools/oracle/run_java_oracle.py (CLI flags, error handling, RCON length guards)
  - tools/oracle/build_tick_agent.py (.cache/ guard)
"""
from __future__ import annotations

import io
import json
import os
import socket
import struct
import sys
import tempfile
import threading
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from typing import Any

_ORACLE_DIR = Path(__file__).resolve().parent
if str(_ORACLE_DIR) not in sys.path:
    sys.path.insert(0, str(_ORACLE_DIR))

from build_tick_agent import build_tick_agent  # noqa: E402
from java_pool import JavaOraclePool, PortAllocator, PortExhaustedError  # noqa: E402
from java_version import (  # noqa: E402
    EXPECTED_DATA_VERSION,
    EXPECTED_JAVA_VERSION,
    EXPECTED_PROTOCOL_VERSION,
    OracleVersionError,
    _encode_varint,
    _frame_packet,
    compute_file_sha256,
    resolve_default_jar,
    verify_java_jar,
    verify_runtime_status,
    verify_runtime_version_log,
)
from run_java_oracle import (  # noqa: E402
    RconClient,
    RconError,
    main as cli_main,
    parse_port_range,
)
from trace_cache import (  # noqa: E402
    CACHE_SCHEMA_VERSION,
    CacheGuardError,
    TraceCache,
    compute_config_hash,
    compute_scenario_hash,
    compute_trace_cache_key,
    find_repo_root,
    verify_cache_dir_safe,
    verify_gitignore_coverage,
)


def _make_mock_jar(path: Path, version_json: dict[str, Any] | None) -> Path:
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\n")
        if version_json is not None:
            zf.writestr("version.json", json.dumps(version_json))
    return path


def _start_mock_slp_server(port: int, payload_obj: dict[str, Any]) -> tuple[socket.socket, threading.Thread]:
    """Spin up a one-shot loopback TCP server replying with a Minecraft Java SLP Status Response."""
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(1)
    srv.settimeout(5.0)

    def _serve() -> None:
        try:
            conn, _ = srv.accept()
            with conn:
                conn.settimeout(2.0)
                try:
                    conn.recv(4096)
                except OSError:
                    pass
                raw = json.dumps(payload_obj).encode("utf-8")
                body = _encode_varint(len(raw)) + raw
                conn.sendall(_frame_packet(0x00, body))
        except OSError:
            pass
        finally:
            try:
                srv.close()
            except OSError:
                pass

    t = threading.Thread(target=_serve, daemon=True)
    t.start()
    return srv, t


class TestJavaVersionVerification(unittest.TestCase):
    def test_valid_jar_passes_strict_verification(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            jar = _make_mock_jar(
                Path(tmp) / "server.jar",
                {
                    "id": "26.3",
                    "name": "26.3",
                    "protocol_version": 777,
                    "world_version": 5023,
                    "java_version": 25,
                    "stable": True,
                },
            )
            info = verify_java_jar(jar)
            self.assertEqual(info.version_id, EXPECTED_JAVA_VERSION)
            self.assertEqual(info.protocol_version, EXPECTED_PROTOCOL_VERSION)
            self.assertEqual(info.data_version, EXPECTED_DATA_VERSION)
            self.assertEqual(info.java_version, 25)
            self.assertEqual(info.sha256, compute_file_sha256(jar))
            self.assertEqual(len(info.sha256), 64)

    def test_wrong_version_protocol_or_data_version_rejected(self) -> None:
        cases = [
            {"id": "26.2", "protocol_version": 777, "world_version": 5023},
            {"id": "26.3", "protocol_version": 776, "world_version": 5023},
            {"id": "26.3", "protocol_version": 777, "world_version": 5022},
            None,  # missing version.json
        ]
        with tempfile.TemporaryDirectory() as tmp:
            for idx, payload in enumerate(cases):
                jar = _make_mock_jar(Path(tmp) / f"bad_{idx}.jar", payload)
                with self.assertRaises(OracleVersionError):
                    verify_java_jar(jar)

    def test_corrupt_jar_and_missing_jar(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            corrupt = Path(tmp) / "corrupt.jar"
            corrupt.write_bytes(b"not a zip archive")
            with self.assertRaises(OracleVersionError):
                verify_java_jar(corrupt)
            with self.assertRaises(FileNotFoundError):
                verify_java_jar(Path(tmp) / "missing.jar")

    def test_runtime_log_version_verification(self) -> None:
        ok_logs = [
            "[01:00:00] [ServerMain/INFO]: Environment: Environment[...]",
            "[01:00:01] [Server thread/INFO]: Starting minecraft server version 26.3",
            '[01:00:05] [Server thread/INFO]: Done (3.456s)! For help, type "help"',
        ]
        self.assertEqual(verify_runtime_version_log(ok_logs), "26.3")

        with self.assertRaises(OracleVersionError):
            verify_runtime_version_log(["Starting minecraft server version 26.2"])
        with self.assertRaises(OracleVersionError):
            verify_runtime_version_log(["Done (1.0s)! For help, type \"help\""])

    def test_live_slp_status_verification(self) -> None:
        alloc = PortAllocator(20400, 20499)
        port_ok, port_bad = alloc.allocate(2)
        try:
            _, t1 = _start_mock_slp_server(
                port_ok,
                {"version": {"name": "26.3", "protocol": 777}, "players": {"max": 16, "online": 0}},
            )
            status = verify_runtime_status("127.0.0.1", port_ok, timeout=3.0)
            self.assertEqual(status["version"]["protocol"], 777)
            t1.join(timeout=2.0)

            _, t2 = _start_mock_slp_server(
                port_bad,
                {"version": {"name": "26.2", "protocol": 776}},
            )
            with self.assertRaises(OracleVersionError):
                verify_runtime_status("127.0.0.1", port_bad, timeout=3.0)
            t2.join(timeout=2.0)
        finally:
            alloc.release(port_ok, port_bad)


class TestTraceCache(unittest.TestCase):
    JAR_SHA_A = "a" * 64
    JAR_SHA_B = "b" * 64

    def test_cache_key_determinism_and_sensitivity(self) -> None:
        k1 = compute_trace_cache_key(
            scenario={"name": "cactus_damage", "steps": [1, 2, 3]},
            seed=12345,
            jar_sha256=self.JAR_SHA_A,
            oracle_config={"gamemode": "survival", "level_type": "minecraft:flat"},
        )
        # Reordered dict keys must produce identical hash
        k2 = compute_trace_cache_key(
            scenario={"steps": [1, 2, 3], "name": "cactus_damage"},
            seed="12345",
            jar_sha256=self.JAR_SHA_A.upper(),
            oracle_config={"level_type": "minecraft:flat", "gamemode": "survival"},
        )
        self.assertEqual(k1, k2)
        self.assertEqual(len(k1), 64)

        # Changing any single input dimension must invalidate the key
        k_seed = compute_trace_cache_key(
            scenario={"name": "cactus_damage", "steps": [1, 2, 3]},
            seed=99999,
            jar_sha256=self.JAR_SHA_A,
            oracle_config={"gamemode": "survival", "level_type": "minecraft:flat"},
        )
        k_jar = compute_trace_cache_key(
            scenario={"name": "cactus_damage", "steps": [1, 2, 3]},
            seed=12345,
            jar_sha256=self.JAR_SHA_B,
            oracle_config={"gamemode": "survival", "level_type": "minecraft:flat"},
        )
        k_cfg = compute_trace_cache_key(
            scenario={"name": "cactus_damage", "steps": [1, 2, 3]},
            seed=12345,
            jar_sha256=self.JAR_SHA_A,
            oracle_config={"gamemode": "creative", "level_type": "minecraft:flat"},
        )
        k_scen = compute_trace_cache_key(
            scenario={"name": "lava_damage", "steps": [1, 2, 3]},
            seed=12345,
            jar_sha256=self.JAR_SHA_A,
            oracle_config={"gamemode": "survival", "level_type": "minecraft:flat"},
        )
        k_schema = compute_trace_cache_key(
            scenario={"name": "cactus_damage", "steps": [1, 2, 3]},
            seed=12345,
            jar_sha256=self.JAR_SHA_A,
            oracle_config={"gamemode": "survival", "level_type": "minecraft:flat"},
            schema_version=CACHE_SCHEMA_VERSION + 1,
        )
        self.assertEqual(len({k1, k_seed, k_jar, k_cfg, k_scen, k_schema}), 6)
        self.assertNotEqual(compute_scenario_hash("a"), compute_scenario_hash("b"))
        self.assertNotEqual(compute_config_hash({"a": 1}), compute_config_hash({"a": 2}))

    def test_invalid_jar_sha_rejected(self) -> None:
        with self.assertRaises(ValueError):
            compute_trace_cache_key(scenario="x", seed=1, jar_sha256="not-a-sha256")

    def test_put_get_corruption_and_invalidation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cache_dir = Path(tmp) / ".cache" / "oracle-traces"
            cache = TraceCache(cache_dir)

            key_a = compute_trace_cache_key(
                scenario="smoke_a", seed=1, jar_sha256=self.JAR_SHA_A, oracle_config={"ticks": 5}
            )
            key_b = compute_trace_cache_key(
                scenario="smoke_b", seed=2, jar_sha256=self.JAR_SHA_B, oracle_config={"ticks": 5}
            )
            self.assertIsNone(cache.get(key_a))

            entry_dir = cache.put(
                key_a,
                {"ticks": 5, "packets": ["minecraft:set_health"]},
                metadata={"jar_sha256": self.JAR_SHA_A, "seed": "1"},
                aux_files={"trace.tsv": "1\tBot\tminecraft:set_health\thealth=18\n"},
            )
            self.assertTrue((entry_dir / "trace.tsv").is_file())
            hit = cache.get(key_a)
            self.assertIsNotNone(hit)
            assert hit is not None
            self.assertEqual(hit["trace"]["packets"], ["minecraft:set_health"])
            self.assertEqual(hit["meta"]["jar_sha256"], self.JAR_SHA_A)

            # Corrupt trace.json -> must be treated as cache miss
            (entry_dir / "trace.json").write_text('{"tampered": true}', encoding="utf-8")
            self.assertIsNone(cache.get(key_a))

            # Re-store both entries and test jar-specific invalidation
            cache.put(key_a, {"ok": 1}, metadata={"jar_sha256": self.JAR_SHA_A})
            cache.put(key_b, {"ok": 2}, metadata={"jar_sha256": self.JAR_SHA_B})
            self.assertEqual(cache.stats()["entries"], 2)

            removed = cache.invalidate_for_jar(self.JAR_SHA_A)
            self.assertEqual(removed, 1)
            self.assertIsNone(cache.get(key_a))
            self.assertIsNotNone(cache.get(key_b))

            self.assertTrue(cache.invalidate(key_b))
            self.assertFalse(cache.invalidate(key_b))
            self.assertEqual(cache.stats()["entries"], 0)

    def test_cache_directory_and_gitignore_guards(self) -> None:
        repo_root = find_repo_root(_ORACLE_DIR)
        self.assertIsNotNone(repo_root)
        assert repo_root is not None
        self.assertTrue(verify_gitignore_coverage(repo_root))

        # Refuses tracked path inside repo
        with self.assertRaises(CacheGuardError):
            verify_cache_dir_safe(repo_root / "tools" / "oracle" / "raw-traces", repo_root=repo_root)

        # Accepts .cache path inside repo
        ok_path = verify_cache_dir_safe(repo_root / ".cache" / "oracle-traces", repo_root=repo_root)
        self.assertIn(".cache", ok_path.parts)

        # Refuses repo whose .gitignore does not ignore .cache/
        with tempfile.TemporaryDirectory() as tmp:
            fake_repo = Path(tmp) / "repo"
            fake_repo.mkdir()
            (fake_repo / ".gitignore").write_text("*.pyc\n", encoding="utf-8")
            self.assertFalse(verify_gitignore_coverage(fake_repo))
            with self.assertRaises(CacheGuardError):
                verify_cache_dir_safe(fake_repo / ".cache" / "oracle-traces", repo_root=fake_repo)

        # Refuses aux_files path traversal
        with tempfile.TemporaryDirectory() as tmp:
            cache = TraceCache(Path(tmp) / ".cache" / "traces")
            key = compute_trace_cache_key(scenario="x", seed=1, jar_sha256=self.JAR_SHA_A)
            with self.assertRaises(CacheGuardError):
                cache.put(key, {"ok": True}, aux_files={"../escape.txt": "bad"})


class _FakeOracleServer:
    """In-memory stand-in for JavaOracleServer to test pool lifecycle & port isolation."""

    created: list["_FakeOracleServer"] = []

    def __init__(self, **kwargs: Any) -> None:
        self.kwargs = kwargs
        self.port = int(kwargs["port"])
        self.rcon_port = int(kwargs.get("rcon_port", 0))
        self.alive = False
        self.started = False
        self.stopped = False
        self.fail_on_start = bool(kwargs.get("jvm_args") and "--fail-start" in kwargs["jvm_args"])
        _FakeOracleServer.created.append(self)

    def start(self) -> float:
        if self.fail_on_start:
            raise TimeoutError("Simulated boot timeout")
        self.started = True
        self.alive = True
        return 0.01

    def is_alive(self) -> bool:
        return self.alive

    def stop(self, timeout: float = 20.0) -> int:
        self.alive = False
        self.stopped = True
        return 0


class TestJavaOraclePool(unittest.TestCase):
    def setUp(self) -> None:
        _FakeOracleServer.created.clear()

    def test_port_allocator_range_and_busy_port_skip(self) -> None:
        # Occupy one real TCP port in 20480..20483 and ensure allocator skips it
        busy = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        busy.bind(("127.0.0.1", 20481))
        busy.listen(1)
        try:
            alloc = PortAllocator(20480, 20483)
            ports = alloc.allocate(3)
            self.assertEqual(len(ports), 3)
            self.assertNotIn(20481, ports)
            for p in ports:
                self.assertGreaterEqual(p, 20480)
                self.assertLessEqual(p, 20483)

            with self.assertRaises(PortExhaustedError):
                alloc.allocate_one()

            alloc.release(ports[0])
            reused = alloc.allocate_one()
            self.assertEqual(reused, ports[0])
        finally:
            busy.close()

    def test_pool_reuse_eviction_and_port_isolation(self) -> None:
        with JavaOraclePool(
            jar_path="dummy.jar",
            port_range=(20410, 20419),
            max_instances=2,
            verify_version=False,
            server_factory=_FakeOracleServer,
        ) as pool:
            s1 = pool.acquire(seed=1, enable_rcon=True)
            self.assertTrue(20410 <= s1.port <= 20419)
            self.assertTrue(20410 <= s1.rcon_port <= 20419)
            self.assertNotEqual(s1.port, s1.rcon_port)
            pool.release(s1, reuse=True)

            # Matching config reuses s1 without allocating new ports
            s1_again = pool.acquire(seed=1, enable_rcon=True)
            self.assertIs(s1_again, s1)
            pool.release(s1_again, reuse=True)

            # Simulate crash of idle s1 -> pool must evict it, free its ports, and spawn fresh
            old_ports = {s1.port, s1.rcon_port}
            s1.alive = False
            s2 = pool.acquire(seed=1, enable_rcon=True)
            self.assertIsNot(s2, s1)
            self.assertTrue(s1.stopped)
            self.assertFalse(old_ports.issubset(pool.port_allocator.leased_ports - {s2.port, s2.rcon_port}))

            # Fill second slot -> third acquire must fail while both are in use
            s3 = pool.acquire(seed=2)
            with self.assertRaises(RuntimeError):
                pool.acquire(seed=3)

            pool.release(s2, reuse=False)
            pool.release(s3, reuse=False)

        self.assertEqual(pool.stats()["in_use"], 0)
        self.assertEqual(pool.stats()["idle"], 0)
        self.assertEqual(pool.stats()["leased_ports"], [])

    def test_pool_start_failure_cleans_up_and_releases_port(self) -> None:
        with JavaOraclePool(
            jar_path="dummy.jar",
            port_range=(20420, 20425),
            max_instances=1,
            verify_version=False,
            server_factory=_FakeOracleServer,
        ) as pool:
            with self.assertRaises(TimeoutError):
                pool.acquire(seed=42, jvm_args=["--fail-start"])
            self.assertEqual(pool.stats()["in_use"], 0)
            self.assertEqual(pool.stats()["leased_ports"], [])
            self.assertTrue(_FakeOracleServer.created[-1].stopped)


class TestCliAndGuards(unittest.TestCase):
    def test_parse_port_range(self) -> None:
        self.assertEqual(parse_port_range("20400-20499"), (20400, 20499))
        for bad in ("20400", "20500-20400", "0-100", "100-70000", "abc-def"):
            with self.assertRaises(ValueError):
                parse_port_range(bad)

    def test_cli_check_jar_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            good_jar = _make_mock_jar(
                Path(tmp) / "good.jar",
                {"id": "26.3", "name": "26.3", "protocol_version": 777, "world_version": 5023},
            )
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = cli_main(["--check-jar-only", "--jar", str(good_jar)])
            self.assertEqual(rc, 0)
            out = json.loads(buf.getvalue())
            self.assertTrue(out["ok"])
            self.assertEqual(out["protocol_version"], 777)
            self.assertEqual(out["data_version"], 5023)

            bad_jar = _make_mock_jar(
                Path(tmp) / "bad.jar",
                {"id": "1.21.4", "name": "1.21.4", "protocol_version": 769, "world_version": 4189},
            )
            buf2 = io.StringIO()
            with redirect_stdout(buf2):
                rc2 = cli_main(["--check-jar-only", "--jar", str(bad_jar)])
            self.assertEqual(rc2, 1)
            out2 = json.loads(buf2.getvalue())
            self.assertFalse(out2["ok"])

    def test_rcon_invalid_packet_length_rejected(self) -> None:
        s_srv, s_cli = socket.socketpair()
        try:
            client = RconClient("127.0.0.1", 0, "pw", timeout=2.0)
            client._sock = s_cli
            s_srv.sendall(struct.pack("<i", 4))  # < 10 bytes is invalid
            with self.assertRaises(RconError):
                client._recv_packet()
        finally:
            s_srv.close()
            s_cli.close()

    def test_build_tick_agent_rejects_tracked_dir(self) -> None:
        repo_root = find_repo_root(_ORACLE_DIR)
        assert repo_root is not None
        with self.assertRaises(CacheGuardError):
            build_tick_agent(repo_root / "tools" / "oracle" / "not-cache")


class TestLiveJava263OracleSmoke(unittest.TestCase):
    """Live smoke test against official Java 26.3 server.jar (skipped if jar is unavailable)."""

    def test_live_boot_version_slp_tick_and_trace_cache(self) -> None:
        jar_path = Path(resolve_default_jar())
        if not jar_path.is_file():
            self.skipTest(f"Official Java 26.3 server.jar not present at {jar_path}")

        info = verify_java_jar(jar_path)
        self.assertEqual(info.version_id, "26.3")
        self.assertEqual(info.protocol_version, 777)
        self.assertEqual(info.data_version, 5023)

        with tempfile.TemporaryDirectory() as tmp:
            cache = TraceCache(Path(tmp) / ".cache" / "oracle-traces")
            with JavaOraclePool(
                jar_path=str(jar_path),
                port_range=(20400, 20499),
                max_instances=1,
                boot_timeout=90.0,
                verify_version=True,
                verify_status_ping=True,
            ) as pool:
                with pool.lease(seed=26301, level_type="minecraft:flat", reuse=False) as srv:
                    self.assertTrue(20400 <= srv.port <= 20499)
                    self.assertEqual(srv.runtime_version, "26.3")
                    self.assertIsNotNone(srv.status_response)
                    assert srv.status_response is not None
                    self.assertEqual(srv.status_response["version"]["protocol"], 777)
                    self.assertIn("26.3", srv.status_response["version"]["name"])

                    freeze_out = srv.tick_freeze()
                    self.assertIn("frozen", freeze_out.lower())
                    step_out = srv.tick_step(2)
                    self.assertTrue(len(step_out) > 0)

                    key = compute_trace_cache_key(
                        scenario={"name": "f5_live_smoke", "ticks": 2},
                        seed=srv.seed,
                        jar_sha256=info.sha256,
                        oracle_config=srv.oracle_config_dict(),
                    )
                    cache.put(
                        key,
                        {
                            "boot_seconds": srv.boot_seconds,
                            "runtime_version": srv.runtime_version,
                            "status_version": srv.status_response["version"],
                            "freeze_output": freeze_out,
                            "step_output": step_out,
                        },
                        metadata={"jar_sha256": info.sha256, "seed": srv.seed},
                    )
                    hit = cache.get(key)
                    self.assertIsNotNone(hit)
                    assert hit is not None
                    self.assertEqual(hit["trace"]["status_version"]["protocol"], 777)

            self.assertEqual(pool.stats()["in_use"], 0)
            self.assertEqual(pool.stats()["idle"], 0)
            self.assertEqual(pool.stats()["leased_ports"], [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
