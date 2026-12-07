#!/usr/bin/env python3
"""
Pooled Java 26.3 oracle lifecycle management for LivingWorld-New.

Features:
  - Strict caller-specified port-range allocation (`port_min..port_max`, e.g., 20400-20499)
    with active TCP bind probing to avoid collisions with external processes.
  - Pooled `JavaOracleServer` acquisition/release with health verification and reuse.
  - Process-tree termination and `atexit` orphan cleanup on Windows and POSIX.
  - Strict Java 26.3 / protocol 777 / data version 5023 verification enabled by default.
"""
from __future__ import annotations

import atexit
import contextlib
import os
import signal
import socket
import subprocess
import threading
import weakref
from dataclasses import dataclass
from typing import Any, Callable, Iterator

try:
    from java_version import (
        EXPECTED_DATA_VERSION,
        EXPECTED_JAVA_VERSION,
        EXPECTED_PROTOCOL_VERSION,
        JarVersionInfo,
        resolve_default_jar,
        verify_java_jar,
    )
except ImportError:
    from tools.oracle.java_version import (
        EXPECTED_DATA_VERSION,
        EXPECTED_JAVA_VERSION,
        EXPECTED_PROTOCOL_VERSION,
        JarVersionInfo,
        resolve_default_jar,
        verify_java_jar,
    )


class PortExhaustedError(RuntimeError):
    """Raised when no free TCP ports are available in the configured port range."""


def is_tcp_port_free(port: int, host: str = "127.0.0.1") -> bool:
    """Probe whether `host:port` can be bound for TCP listening."""
    if port <= 0 or port > 65535:
        return False
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        if os.name != "nt":
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind((host, int(port)))
        return True
    except OSError:
        return False
    finally:
        try:
            s.close()
        except OSError:
            pass


def kill_process_tree(pid: int) -> None:
    """Forcefully terminate a process and all its descendants (Windows and POSIX)."""
    if pid <= 0:
        return
    if os.name == "nt":
        try:
            subprocess.run(
                ["taskkill", "/F", "/T", "/PID", str(pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=10.0,
                check=False,
            )
        except Exception:
            pass
    else:
        try:
            os.killpg(os.getpgid(pid), signal.SIGKILL)
        except Exception:
            try:
                os.kill(pid, signal.SIGKILL)
            except Exception:
                pass


class PortAllocator:
    """Thread-safe TCP port allocator restricted strictly to `[port_min, port_max]`."""

    def __init__(
        self,
        port_min: int,
        port_max: int,
        *,
        host: str = "127.0.0.1",
        probe_fn: Callable[[int, str], bool] = is_tcp_port_free,
    ) -> None:
        if port_min <= 0 or port_max > 65535 or port_min > port_max:
            raise ValueError(f"Invalid port range: {port_min}..{port_max}")
        self.port_min = int(port_min)
        self.port_max = int(port_max)
        self.host = host
        self._probe_fn = probe_fn
        self._lock = threading.Lock()
        self._leased: set[int] = set()
        self._cursor = self.port_min

    @property
    def leased_ports(self) -> frozenset[int]:
        with self._lock:
            return frozenset(self._leased)

    @property
    def capacity(self) -> int:
        return self.port_max - self.port_min + 1

    def allocate(self, count: int = 1) -> list[int]:
        """Allocate `count` distinct free ports within `[port_min, port_max]`."""
        if count <= 0:
            raise ValueError(f"count must be positive, got {count}")
        with self._lock:
            span = self.capacity
            allocated: list[int] = []
            checked = 0
            port = self._cursor
            while len(allocated) < count and checked < span:
                if port not in self._leased and port not in allocated:
                    if self._probe_fn(port, self.host):
                        allocated.append(port)
                port += 1
                if port > self.port_max:
                    port = self.port_min
                checked += 1

            if len(allocated) < count:
                raise PortExhaustedError(
                    f"Unable to allocate {count} free port(s) in range {self.port_min}-{self.port_max} "
                    f"(currently leased: {len(self._leased)}/{span})"
                )

            self._leased.update(allocated)
            self._cursor = port
            return allocated

    def allocate_one(self) -> int:
        return self.allocate(1)[0]

    def release(self, *ports: int) -> None:
        with self._lock:
            for p in ports:
                self._leased.discard(int(p))


def normalize_level_type(level_type: str) -> str:
    """Normalize common level-type aliases to Vanilla Java 26.3 preset IDs.

    - 'flat' / 'superflat' / 'minecraft:flat' -> 'minecraft:flat' (Classic Flat: surface Y=-61, spawn Y=-60)
    - 'default' / 'normal' / 'overworld' / 'minecraft:normal' -> 'minecraft:normal' (Overworld: spawn Y>=64)
    - Other explicit Vanilla presets are preserved verbatim.
    """
    raw = str(level_type).strip()
    low = raw.lower()
    if low in ("flat", "superflat", "minecraft:flat"):
        return "minecraft:flat"
    if low in ("default", "normal", "overworld", "minecraft:normal"):
        return "minecraft:normal"
    return raw


@dataclass(frozen=True)
class PoolConfigKey:
    seed: str
    level_type: str
    gamemode: str
    difficulty: str
    enable_rcon: bool
    rcon_password: str
    memory: str
    jvm_args: tuple[str, ...]


_ACTIVE_POOLS: list[weakref.ReferenceType["JavaOraclePool"]] = []
_ACTIVE_POOLS_LOCK = threading.Lock()


def _cleanup_all_pools() -> None:
    with _ACTIVE_POOLS_LOCK:
        refs = list(_ACTIVE_POOLS)
    for ref in refs:
        pool = ref()
        if pool is not None:
            try:
                pool.shutdown_all()
            except Exception:
                pass


atexit.register(_cleanup_all_pools)


class JavaOraclePool:
    """
    Manages a bounded pool of isolated Java 26.3 oracle server instances with
    strict port-range allocation, readiness/version checks, and guaranteed cleanup.
    """

    def __init__(
        self,
        *,
        jar_path: str | None = None,
        port_range: tuple[int, int] = (20400, 20499),
        port_min: int | None = None,
        port_max: int | None = None,
        max_instances: int = 4,
        java_bin: str = "java",
        boot_timeout: float = 90.0,
        shutdown_timeout: float = 20.0,
        verify_version: bool = True,
        verify_status_ping: bool = True,
        echo_logs: bool = False,
        server_factory: Callable[..., Any] | None = None,
        probe_fn: Callable[[int, str], bool] = is_tcp_port_free,
    ) -> None:
        if max_instances <= 0:
            raise ValueError(f"max_instances must be positive, got {max_instances}")
        if (port_min is None) != (port_max is None):
            raise ValueError("port_min and port_max must be provided together")
        if port_min is not None and port_max is not None:
            resolved_range = (int(port_min), int(port_max))
        else:
            resolved_range = (int(port_range[0]), int(port_range[1]))
        self.jar_path = os.path.abspath(jar_path) if jar_path else resolve_default_jar()
        self.port_allocator = PortAllocator(resolved_range[0], resolved_range[1], probe_fn=probe_fn)
        self.max_instances = int(max_instances)
        self.java_bin = java_bin
        self.boot_timeout = float(boot_timeout)
        self.shutdown_timeout = float(shutdown_timeout)
        self.verify_version = bool(verify_version)
        self.verify_status_ping = bool(verify_status_ping)
        self.echo_logs = bool(echo_logs)
        self._server_factory = server_factory

        self._jar_info: JarVersionInfo | None = None
        self._lock = threading.Lock()
        self._closed = False
        self._booting = 0
        self._idle: list[tuple[PoolConfigKey, Any]] = []
        self._in_use: dict[int, tuple[PoolConfigKey, Any]] = {}  # id(server) -> (key, server)

        with _ACTIVE_POOLS_LOCK:
            _ACTIVE_POOLS[:] = [ref for ref in _ACTIVE_POOLS if ref() is not None]
            _ACTIVE_POOLS.append(weakref.ref(self))

    @property
    def jar_info(self) -> JarVersionInfo | None:
        return self._jar_info

    def verify_jar(self) -> JarVersionInfo:
        """Verify and cache the configured server.jar metadata (Java 26.3 / 777 / 5023)."""
        if self._jar_info is None:
            self._jar_info = verify_java_jar(
                self.jar_path,
                expected_version=EXPECTED_JAVA_VERSION,
                expected_protocol=EXPECTED_PROTOCOL_VERSION,
                expected_data_version=EXPECTED_DATA_VERSION,
            )
        return self._jar_info

    def _default_factory(self) -> Callable[..., Any]:
        if self._server_factory is not None:
            return self._server_factory
        try:
            from run_java_oracle import JavaOracleServer
        except ImportError:
            from tools.oracle.run_java_oracle import JavaOracleServer
        return JavaOracleServer

    @staticmethod
    def _is_healthy(server: Any) -> bool:
        if hasattr(server, "is_alive"):
            try:
                return bool(server.is_alive())
            except Exception:
                return False
        proc = getattr(server, "proc", None)
        return proc is not None and proc.poll() is None

    def _stop_and_release_ports(self, server: Any) -> None:
        port = getattr(server, "port", 0)
        rcon_port = getattr(server, "rcon_port", 0)
        try:
            server.stop(timeout=self.shutdown_timeout)
        except TypeError:
            try:
                server.stop()
            except Exception:
                pass
        except Exception:
            pass
        finally:
            ports_to_free = [p for p in (port, rcon_port) if p and p > 0]
            if ports_to_free:
                self.port_allocator.release(*ports_to_free)

    def acquire(
        self,
        *,
        seed: str | int = 12345,
        level_type: str = "minecraft:flat",
        gamemode: str = "creative",
        difficulty: str = "normal",
        enable_rcon: bool = False,
        rcon_password: str = "oracle",
        memory: str = "1G",
        jvm_args: list[str] | None = None,
        fresh: bool = False,
    ) -> Any:
        """
        Acquire a ready Java 26.3 oracle server instance from the pool (or boot a new one).
        Caller must call `release(server)` or use `with pool.lease(...) as server:`.
        """
        norm_level_type = normalize_level_type(level_type)
        cfg_key = PoolConfigKey(
            seed=str(seed),
            level_type=norm_level_type,
            gamemode=gamemode,
            difficulty=difficulty,
            enable_rcon=bool(enable_rcon),
            rcon_password=rcon_password if enable_rcon else "",
            memory=memory,
            jvm_args=tuple(jvm_args or ()),
        )

        evicted: list[Any] = []
        with self._lock:
            if self._closed:
                raise RuntimeError("JavaOraclePool has been shut down")

            if not fresh:
                for idx in range(len(self._idle) - 1, -1, -1):
                    key, srv = self._idle[idx]
                    if key == cfg_key:
                        self._idle.pop(idx)
                        if self._is_healthy(srv):
                            self._in_use[id(srv)] = (cfg_key, srv)
                            return srv
                        evicted.append(srv)

            # Enforce max_instances (including concurrently booting instances) by evicting oldest idle instance
            while len(self._in_use) + len(self._idle) + self._booting >= self.max_instances:
                if self._idle:
                    _, old_srv = self._idle.pop(0)
                    evicted.append(old_srv)
                else:
                    raise RuntimeError(
                        f"JavaOraclePool exhausted: all {self.max_instances} slot(s) are currently in use"
                    )
            self._booting += 1

        ports: list[int] = []
        server: Any = None
        booting_reserved = True
        try:
            for srv in evicted:
                self._stop_and_release_ports(srv)

            if self.verify_version and self._server_factory is None:
                self.verify_jar()

            ports = self.port_allocator.allocate(2 if enable_rcon else 1)
            server_port = ports[0]
            rcon_port = ports[1] if enable_rcon else 0

            factory = self._default_factory()
            server = factory(
                jar_path=self.jar_path,
                seed=seed,
                port=server_port,
                level_type=norm_level_type,
                gamemode=gamemode,
                difficulty=difficulty,
                rcon_port=rcon_port,
                rcon_password=rcon_password,
                memory=memory,
                java_bin=self.java_bin,
                boot_timeout=self.boot_timeout,
                echo_logs=self.echo_logs,
                jvm_args=list(jvm_args or ()),
                verify_version=self.verify_version,
                verify_status_ping=self.verify_status_ping,
            )
            server.start()

            with self._lock:
                self._booting -= 1
                booting_reserved = False
                if not self._closed:
                    self._in_use[id(server)] = (cfg_key, server)
                    return server

            self._stop_and_release_ports(server)
            raise RuntimeError("JavaOraclePool was shut down while booting an instance")
        except Exception:
            if booting_reserved:
                with self._lock:
                    self._booting -= 1
            if server is not None:
                self._stop_and_release_ports(server)
            elif ports:
                self.port_allocator.release(*ports)
            raise

    def release(self, server: Any, *, reuse: bool = True) -> None:
        """Return a leased oracle server to the pool (or stop and dispose it if reuse=False)."""
        with self._lock:
            item = self._in_use.pop(id(server), None)
            if item is None:
                return
            cfg_key, srv = item
            if reuse and not self._closed and self._is_healthy(srv):
                self._idle.append((cfg_key, srv))
                return

        self._stop_and_release_ports(srv)

    @contextlib.contextmanager
    def lease(self, *, reuse: bool = False, **kwargs: Any) -> Iterator[Any]:
        """Context manager that acquires an oracle instance and guarantees release/cleanup."""
        srv = self.acquire(**kwargs)
        try:
            yield srv
        except Exception:
            self.release(srv, reuse=False)
            raise
        else:
            self.release(srv, reuse=reuse)

    def shutdown_all(self) -> None:
        """Stop all active and idle oracle instances and release all ports."""
        to_stop: list[Any] = []
        with self._lock:
            self._closed = True
            for _, srv in self._idle:
                to_stop.append(srv)
            self._idle.clear()
            for _, srv in self._in_use.values():
                to_stop.append(srv)
            self._in_use.clear()

        for srv in to_stop:
            self._stop_and_release_ports(srv)

    def stats(self) -> dict[str, Any]:
        with self._lock:
            return {
                "closed": self._closed,
                "max_instances": self.max_instances,
                "in_use": len(self._in_use),
                "idle": len(self._idle),
                "booting": self._booting,
                "leased_ports": sorted(self.port_allocator.leased_ports),
                "port_range": [self.port_allocator.port_min, self.port_allocator.port_max],
            }

    def __enter__(self) -> "JavaOraclePool":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        self.shutdown_all()
