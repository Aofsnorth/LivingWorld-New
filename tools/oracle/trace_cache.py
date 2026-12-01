#!/usr/bin/env python3
"""
Hash-keyed trace cache for LivingWorld-New Java 26.3 oracle runs.

Keyed deterministically by:
  - scenario hash (normalized scenario spec/payload)
  - world seed
  - server.jar SHA-256
  - oracle configuration (level_type, gamemode, difficulty, ticks, jvm_args, etc.)
  - cache schema version

Safety guarantees:
  - Cache storage is strictly confined to `.cache/` (refuses git-tracked repo directories).
  - Verifies `.gitignore` covers `.cache/` so Mojang jars, assets, and raw traces are never committed.
  - Uses atomic temp-file + `os.replace` writes and SHA-256 payload verification on reads.
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

CACHE_SCHEMA_VERSION = 1
DEFAULT_TRACE_CACHE_SUBDIR = os.path.join(".cache", "oracle-traces")


class CacheGuardError(ValueError):
    """Raised when a cache path or gitignore policy violates `.cache/` isolation rules."""


def _canonical_json(obj: Any) -> str:
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def compute_scenario_hash(scenario: Any) -> str:
    """Compute a deterministic SHA-256 hex digest for a scenario definition."""
    if isinstance(scenario, bytes):
        return hashlib.sha256(scenario).hexdigest()
    if isinstance(scenario, Path):
        if scenario.is_file():
            return hashlib.sha256(scenario.read_bytes()).hexdigest()
        return hashlib.sha256(str(scenario).encode("utf-8")).hexdigest()
    if isinstance(scenario, str):
        return hashlib.sha256(scenario.encode("utf-8")).hexdigest()
    return hashlib.sha256(_canonical_json(scenario).encode("utf-8")).hexdigest()


def compute_config_hash(oracle_config: dict[str, Any] | None) -> str:
    """Compute a deterministic SHA-256 hex digest for oracle configuration."""
    normalized = oracle_config if oracle_config is not None else {}
    return hashlib.sha256(_canonical_json(normalized).encode("utf-8")).hexdigest()


def compute_trace_cache_key(
    *,
    scenario: Any = None,
    scenario_hash: str | None = None,
    seed: str | int,
    jar_sha256: str,
    oracle_config: dict[str, Any] | None = None,
    schema_version: int = CACHE_SCHEMA_VERSION,
) -> str:
    """Compute the composite SHA-256 trace cache key."""
    if scenario_hash is None:
        if scenario is None:
            raise ValueError("Either 'scenario' or 'scenario_hash' must be provided")
        s_hash = compute_scenario_hash(scenario)
    else:
        s_hash = str(scenario_hash).strip().lower()
        if not s_hash:
            raise ValueError("scenario_hash cannot be empty")

    jar_hex = str(jar_sha256).strip().lower()
    if len(jar_hex) != 64 or any(c not in "0123456789abcdef" for c in jar_hex):
        raise ValueError(f"jar_sha256 must be a 64-char hex SHA-256 digest, got {jar_sha256!r}")

    payload = {
        "schema_version": int(schema_version),
        "scenario_hash": s_hash,
        "seed": str(seed),
        "jar_sha256": jar_hex,
        "oracle_config": oracle_config if oracle_config is not None else {},
    }
    return hashlib.sha256(_canonical_json(payload).encode("utf-8")).hexdigest()


def find_repo_root(start: str | os.PathLike[str] | None = None) -> Path | None:
    """Walk upward from start (or this file) to locate the nearest git repository root."""
    cur = Path(start).resolve() if start is not None else Path(__file__).resolve()
    if cur.is_file():
        cur = cur.parent
    for candidate in (cur, *cur.parents):
        if (candidate / ".git").exists():
            return candidate
    return None


def verify_gitignore_coverage(repo_root: str | os.PathLike[str]) -> bool:
    """Verify that `<repo_root>/.gitignore` explicitly ignores `.cache/`."""
    gitignore = Path(repo_root) / ".gitignore"
    if not gitignore.is_file():
        return False
    lines = gitignore.read_text(encoding="utf-8", errors="replace").splitlines()
    for raw in lines:
        entry = raw.strip()
        if not entry or entry.startswith("#"):
            continue
        if entry in (".cache", ".cache/", "/.cache", "/.cache/", "**/.cache", "**/.cache/"):
            return True
    return False


def _is_relative_to(path: Path, parent: Path) -> bool:
    try:
        path.relative_to(parent)
        return True
    except ValueError:
        return False


def verify_cache_dir_safe(
    cache_dir: str | os.PathLike[str],
    *,
    repo_root: str | os.PathLike[str] | None = None,
    allow_temp_dir: bool = False,
) -> Path:
    """
    Validate that `cache_dir` is strictly under a `.cache` directory (and never a tracked repo dir).
    Raises CacheGuardError if the path violates isolation or `.gitignore` lacks `.cache/` coverage.
    """
    resolved = Path(cache_dir).resolve()
    root = Path(repo_root).resolve() if repo_root is not None else find_repo_root()

    has_cache_segment = any(part == ".cache" for part in resolved.parts)
    in_temp_dir = _is_relative_to(resolved, Path(tempfile.gettempdir()).resolve())

    if root is not None:
        if not verify_gitignore_coverage(root):
            raise CacheGuardError(
                f"Repository .gitignore at {root / '.gitignore'} does not ignore '.cache/'; "
                "refusing to write oracle traces."
            )
        if _is_relative_to(resolved, root):
            rel_parts = resolved.relative_to(root).parts
            if not rel_parts or rel_parts[0] != ".cache":
                raise CacheGuardError(
                    f"Refusing to store oracle cache inside git repository outside '.cache/': {resolved}"
                )
            return resolved

    if has_cache_segment:
        return resolved
    if allow_temp_dir and in_temp_dir:
        return resolved

    raise CacheGuardError(
        f"Oracle cache directory must live under a '.cache/' directory (got: {resolved})"
    )


def resolve_default_cache_dir(start_dir: str | os.PathLike[str] | None = None) -> Path:
    """Resolve the default `.cache/oracle-traces` directory (env override supported)."""
    env_dir = os.environ.get("LW_JAVA_ORACLE_CACHE_DIR", "").strip()
    if env_dir:
        return Path(env_dir).resolve()
    root = find_repo_root(start_dir)
    if root is not None:
        return (root / ".cache" / "oracle-traces").resolve()
    return (Path.cwd() / ".cache" / "oracle-traces").resolve()


class TraceCache:
    """
    Content-addressed, atomic, thread-safe on-disk trace cache stored strictly under `.cache/`.
    """

    def __init__(
        self,
        cache_dir: str | os.PathLike[str] | None = None,
        *,
        repo_root: str | os.PathLike[str] | None = None,
        allow_temp_dir: bool = False,
    ) -> None:
        target = Path(cache_dir) if cache_dir is not None else resolve_default_cache_dir()
        self.root = verify_cache_dir_safe(target, repo_root=repo_root, allow_temp_dir=allow_temp_dir)
        self.root.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()

    def _entry_dir(self, key: str) -> Path:
        clean = key.strip().lower()
        if len(clean) != 64 or any(c not in "0123456789abcdef" for c in clean):
            raise ValueError(f"Invalid cache key (expected 64-char hex SHA-256): {key!r}")
        return self.root / clean[:2] / clean

    @staticmethod
    def _atomic_write_bytes(dest: Path, data: bytes) -> None:
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp_name = f".{dest.name}.tmp.{os.getpid()}.{threading.get_ident()}"
        tmp_path = dest.parent / tmp_name
        try:
            with open(tmp_path, "wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp_path, dest)
        finally:
            if tmp_path.exists():
                try:
                    tmp_path.unlink()
                except OSError:
                    pass

    def get(self, key: str) -> dict[str, Any] | None:
        """Return cached trace payload dict on verified hit, or None on miss/corruption."""
        entry = self._entry_dir(key)
        meta_path = entry / "meta.json"
        trace_path = entry / "trace.json"
        if not meta_path.is_file() or not trace_path.is_file():
            return None

        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            if not isinstance(meta, dict):
                return None
            if meta.get("schema_version") != CACHE_SCHEMA_VERSION:
                return None
            if meta.get("key") != key.strip().lower():
                return None
            raw_trace = trace_path.read_bytes()
            actual_sha = hashlib.sha256(raw_trace).hexdigest()
            if meta.get("trace_sha256") != actual_sha:
                return None
            payload = json.loads(raw_trace.decode("utf-8"))
            return {
                "key": meta["key"],
                "meta": meta,
                "trace": payload,
                "entry_dir": str(entry),
            }
        except Exception:
            return None

    def put(
        self,
        key: str,
        trace: Any,
        *,
        metadata: dict[str, Any] | None = None,
        aux_files: dict[str, bytes | str] | None = None,
    ) -> Path:
        """Atomically store a trace payload + metadata under `key`."""
        entry = self._entry_dir(key)
        raw_trace = json.dumps(trace, indent=2, sort_keys=True, ensure_ascii=False).encode("utf-8")
        trace_sha = hashlib.sha256(raw_trace).hexdigest()

        meta = dict(metadata or {})
        meta.update(
            {
                "key": key.strip().lower(),
                "schema_version": CACHE_SCHEMA_VERSION,
                "trace_sha256": trace_sha,
                "trace_bytes": len(raw_trace),
                "stored_at_unix": round(time.time(), 3),
            }
        )
        raw_meta = json.dumps(meta, indent=2, sort_keys=True, ensure_ascii=False).encode("utf-8")

        with self._lock:
            entry.mkdir(parents=True, exist_ok=True)
            if aux_files:
                for rel_name, content in aux_files.items():
                    if os.path.isabs(rel_name) or ".." in Path(rel_name).parts:
                        raise CacheGuardError(f"Unsafe aux file name: {rel_name!r}")
                    data = content.encode("utf-8") if isinstance(content, str) else content
                    self._atomic_write_bytes(entry / rel_name, data)
            self._atomic_write_bytes(entry / "trace.json", raw_trace)
            self._atomic_write_bytes(entry / "meta.json", raw_meta)
        return entry

    def invalidate(self, key: str) -> bool:
        """Remove a single cache entry by key. Returns True if an entry was removed."""
        entry = self._entry_dir(key)
        with self._lock:
            if not entry.exists():
                return False
            shutil.rmtree(entry, ignore_errors=True)
            return True

    def invalidate_for_jar(self, jar_sha256: str) -> int:
        """Remove all cached entries associated with a specific server.jar SHA-256."""
        target = jar_sha256.strip().lower()
        removed = 0
        with self._lock:
            if not self.root.is_dir():
                return 0
            for meta_path in list(self.root.glob("*/*/meta.json")):
                try:
                    meta = json.loads(meta_path.read_text(encoding="utf-8"))
                    if str(meta.get("jar_sha256", "")).lower() == target:
                        shutil.rmtree(meta_path.parent, ignore_errors=True)
                        removed += 1
                except Exception:
                    continue
        return removed

    def clear(self) -> int:
        """Remove all cached entries under this cache root."""
        removed = 0
        with self._lock:
            if not self.root.is_dir():
                return 0
            for bucket in list(self.root.iterdir()):
                if bucket.is_dir() and len(bucket.name) == 2:
                    for entry in list(bucket.iterdir()):
                        if entry.is_dir():
                            shutil.rmtree(entry, ignore_errors=True)
                            removed += 1
        return removed

    def stats(self) -> dict[str, Any]:
        """Return entry count and total bytes stored in this cache."""
        entries = 0
        total_bytes = 0
        if self.root.is_dir():
            for meta_path in self.root.glob("*/*/meta.json"):
                entries += 1
                for f in meta_path.parent.rglob("*"):
                    if f.is_file():
                        total_bytes += f.stat().st_size
        return {
            "cache_dir": str(self.root),
            "schema_version": CACHE_SCHEMA_VERSION,
            "entries": entries,
            "total_bytes": total_bytes,
        }
