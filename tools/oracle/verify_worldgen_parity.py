#!/usr/bin/env python3
"""Verify LivingWorld (SteelMC) Overworld chunk-hash parity against Java 26.3 server.jar.

Generates >= 20 seeds x 25 chunks (cx in -2..2, cz in -2..2 = 500 chunks by default)
on both the official Java Edition 26.3 server.jar and LivingWorld's native SteelMC
worldgen library (`steel_bridge.dll` / `libsteel_bridge.so`), computes per-chunk
SHA-256 hashes over all 98,304 canonical block state strings (Y=-64..319), and
reports exact chunk-hash matches, mismatches, and per-block agreement rates.
"""

from __future__ import annotations

import argparse
import collections
import concurrent.futures
import ctypes
import gzip
import hashlib
import json
import os
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib
from pathlib import Path
from typing import Any

DEFAULT_SEEDS = [
    1,
    42,
    1337,
    12345,
    987654321,
    -1,
    -42,
    -123456789,
    20260326,
    2630001,
    2630002,
    2630003,
    2630004,
    2630005,
    2630006,
    2630007,
    2630008,
    2630009,
    2630010,
    2630011,
]

CHUNK_COORDS = [(cx, cz) for cz in range(-2, 3) for cx in range(-2, 3)]  # 25 chunks


# ---------------------------------------------------------------------------
# Minimal zero-dependency NBT & Anvil (.mca) reader
# ---------------------------------------------------------------------------
class NBTReader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def _unpack(self, fmt: str) -> tuple[Any, ...]:
        sz = struct.calcsize(fmt)
        out = struct.unpack_from(fmt, self.data, self.pos)
        self.pos += sz
        return out

    def read_u8(self) -> int:
        v = self.data[self.pos]
        self.pos += 1
        return v

    def read_i8(self) -> int:
        return self._unpack(">b")[0]

    def read_i16(self) -> int:
        return self._unpack(">h")[0]

    def read_i32(self) -> int:
        return self._unpack(">i")[0]

    def read_i64(self) -> int:
        return self._unpack(">q")[0]

    def read_f32(self) -> float:
        return self._unpack(">f")[0]

    def read_f64(self) -> float:
        return self._unpack(">d")[0]

    def read_str(self) -> str:
        n = self._unpack(">H")[0]
        s = self.data[self.pos : self.pos + n].decode("utf-8", errors="replace")
        self.pos += n
        return s

    def read_payload(self, tag: int) -> Any:
        if tag == 1:
            return self.read_i8()
        if tag == 2:
            return self.read_i16()
        if tag == 3:
            return self.read_i32()
        if tag == 4:
            return self.read_i64()
        if tag == 5:
            return self.read_f32()
        if tag == 6:
            return self.read_f64()
        if tag == 7:
            n = self.read_i32()
            b = self.data[self.pos : self.pos + n]
            self.pos += n
            return b
        if tag == 8:
            return self.read_str()
        if tag == 9:
            elem_tag = self.read_u8()
            n = self.read_i32()
            if n <= 0:
                return []
            return [self.read_payload(elem_tag) for _ in range(n)]
        if tag == 10:
            d: dict[str, Any] = {}
            while True:
                t = self.read_u8()
                if t == 0:
                    break
                name = self.read_str()
                d[name] = self.read_payload(t)
            return d
        if tag == 11:
            n = self.read_i32()
            arr = struct.unpack_from(f">{n}i", self.data, self.pos)
            self.pos += 4 * n
            return arr
        if tag == 12:
            n = self.read_i32()
            arr = struct.unpack_from(f">{n}Q", self.data, self.pos)
            self.pos += 8 * n
            return arr
        raise ValueError(f"Unknown NBT tag {tag} at offset {self.pos}")

    def read_root(self) -> dict[str, Any]:
        t = self.read_u8()
        if t != 10:
            raise ValueError(f"Expected root TAG_Compound (10), got {t}")
        _name = self.read_str()
        return self.read_payload(10)


def parse_state_str(s: str) -> tuple[str, dict[str, str]]:
    if "[" not in s:
        return s, {}
    name, rest = s.split("[", 1)
    rest = rest.rstrip("]")
    props: dict[str, str] = {}
    if rest:
        for kv in rest.split(","):
            k, v = kv.split("=", 1)
            props[k] = v
    return name, props


def format_canonical_state(name: str, props: dict[str, str]) -> str:
    if not props:
        return name
    parts = [f"{k}={props[k]}" for k in sorted(props.keys())]
    return f"{name}[{','.join(parts)}]"


def format_java_state(entry: Any, defaults: dict[str, dict[str, str]] | None = None) -> str:
    # Java 26.3 (1.21.5+ NBT) encodes default-property states as bare strings,
    # or wrapped in {'': 'minecraft:...'} inside heterogeneous TAG_List compounds.
    if isinstance(entry, str):
        name = entry
        props: dict[str, str] = {}
    elif isinstance(entry, dict) and "" in entry and isinstance(entry[""], str):
        name = entry[""]
        props = {}
    else:
        name = entry.get("Name", "minecraft:air")
        raw_props = entry.get("Properties")
        props = {str(k): str(v) for k, v in raw_props.items()} if raw_props else {}

    if defaults and name in defaults:
        merged = dict(defaults[name])
        merged.update(props)
        props = merged
    return format_canonical_state(name, props)


def decode_java_mca_chunk(
    region_dir: Path, cx: int, cz: int, defaults: dict[str, dict[str, str]] | None = None
) -> tuple[list[str], str]:
    rx = cx >> 5
    rz = cz >> 5
    mca_path = region_dir / f"r.{rx}.{rz}.mca"
    if not mca_path.is_file():
        raise FileNotFoundError(f"Missing region file {mca_path} for chunk ({cx}, {cz})")

    with mca_path.open("rb") as f:
        loc_idx = (cx & 31) + (cz & 31) * 32
        f.seek(loc_idx * 4)
        entry = struct.unpack(">I", f.read(4))[0]
        sector_offset = entry >> 8
        sector_count = entry & 0xFF
        if sector_offset == 0 or sector_count == 0:
            raise KeyError(f"Chunk ({cx}, {cz}) not present in {mca_path}")
        f.seek(sector_offset * 4096)
        length, comp = struct.unpack(">IB", f.read(5))
        payload = f.read(length - 1)

    if comp == 1:
        raw_nbt = gzip.decompress(payload)
    elif comp == 2:
        raw_nbt = zlib.decompress(payload)
    elif comp == 3:
        raw_nbt = payload
    else:
        raise ValueError(f"Unsupported MCA compression type {comp}")

    root = NBTReader(raw_nbt).read_root()
    status = str(root.get("Status", ""))
    sections_by_y: dict[int, dict[str, Any]] = {}
    for sec in root.get("sections", []):
        if "Y" in sec:
            sections_by_y[int(sec["Y"])] = sec

    blocks: list[str] = ["minecraft:air"] * 98304
    for sec_idx in range(24):
        sec_y = sec_idx - 4  # Overworld Y=-64..319 => section Y=-4..19
        sec = sections_by_y.get(sec_y)
        if not sec or "block_states" not in sec:
            continue
        bs = sec["block_states"]
        pal_raw = bs.get("palette", [])
        if not pal_raw:
            continue
        pal = [format_java_state(p, defaults) for p in pal_raw]
        base = sec_idx * 4096
        if len(pal) == 1:
            st = pal[0]
            if st != "minecraft:air":
                blocks[base : base + 4096] = [st] * 4096
            continue
        data = bs.get("data", ())
        bpe = max(4, (len(pal) - 1).bit_length())
        mask = (1 << bpe) - 1
        per_long = 64 // bpe
        for i in range(4096):
            li = i // per_long
            shift = (i % per_long) * bpe
            idx = (data[li] >> shift) & mask if li < len(data) else 0
            blocks[base + i] = pal[idx] if idx < len(pal) else "minecraft:air"
    return blocks, status


# ---------------------------------------------------------------------------
# SteelMC (`steel_bridge.dll`) ctypes bridge & SWG1 decoder
# ---------------------------------------------------------------------------
class SteelBuffer(ctypes.Structure):
    _fields_ = [
        ("data", ctypes.POINTER(ctypes.c_uint8)),
        ("len", ctypes.c_size_t),
        ("failed", ctypes.c_uint8),
    ]


class SteelBridge:
    def __init__(self, dll_path: Path) -> None:
        self.dll = ctypes.CDLL(str(dll_path))
        self.dll.steel_context_new.argtypes = [
            ctypes.c_int64,
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.c_uint8,
            ctypes.POINTER(SteelBuffer),
        ]
        self.dll.steel_context_new.restype = ctypes.c_void_p
        self.dll.steel_generate_chunk.argtypes = [ctypes.c_void_p, ctypes.c_int32, ctypes.c_int32]
        self.dll.steel_generate_chunk.restype = SteelBuffer
        self.dll.steel_context_free.argtypes = [ctypes.c_void_p]
        self.dll.steel_context_free.restype = None
        self.dll.steel_buffer_free.argtypes = [SteelBuffer]
        self.dll.steel_buffer_free.restype = None

    def generate_chunks(
        self, seed: int, coords: list[tuple[int, int]], deterministic: bool = False
    ) -> tuple[dict[tuple[int, int], list[str]], dict[str, dict[str, str]]]:
        err = SteelBuffer()
        det_flag = 1 if deterministic else 0
        ctx = self.dll.steel_context_new(seed, 4, 128, det_flag, ctypes.byref(err))
        if err.data:
            self.dll.steel_buffer_free(err)
        if not ctx:
            raise RuntimeError(f"steel_context_new failed for seed {seed}")
        out: dict[tuple[int, int], list[str]] = {}
        defaults: dict[str, dict[str, str]] = {}
        try:
            for cx, cz in coords:
                buf = self.dll.steel_generate_chunk(ctx, cx, cz)
                try:
                    if buf.failed or not buf.data or buf.len < 8:
                        raise RuntimeError(f"steel_generate_chunk failed for ({cx}, {cz})")
                    raw = ctypes.string_at(buf.data, buf.len)
                finally:
                    if buf.data:
                        self.dll.steel_buffer_free(buf)
                out[(cx, cz)] = decode_swg1_blocks(raw, defaults)
        finally:
            self.dll.steel_context_free(ctx)
        return out, defaults


def decode_swg1_blocks(raw: bytes, defaults: dict[str, dict[str, str]] | None = None) -> list[str]:
    if raw[:4] != b"SWG1":
        raise ValueError(f"Invalid SWG1 magic: {raw[:4]!r}")
    _min_y, sections = struct.unpack_from("<hH", raw, 4)
    pos = 8
    blocks: list[str] = ["minecraft:air"] * 98304
    for sec in range(sections):
        (pal_len,) = struct.unpack_from("<H", raw, pos)
        pos += 2
        pal: list[str] = []
        for _ in range(pal_len):
            (sn,) = struct.unpack_from("<H", raw, pos)
            pos += 2
            s = raw[pos : pos + sn].decode("utf-8")
            pos += sn
            (dn,) = struct.unpack_from("<H", raw, pos)
            pos += 2
            d_str = raw[pos : pos + dn].decode("utf-8")
            pos += dn + 1  # def_str + flags
            if defaults is not None:
                d_name, d_props = parse_state_str(d_str)
                if d_name not in defaults:
                    defaults[d_name] = d_props
            pal.append(s)
        if sec < 24:
            idxs = struct.unpack_from("<4096H", raw, pos)
            base = sec * 4096
            for i, idx in enumerate(idxs):
                blocks[base + i] = pal[idx] if idx < pal_len else "minecraft:air"
        pos += 4096 * 2
        (bpal_len,) = struct.unpack_from("<H", raw, pos)
        pos += 2
        for _ in range(bpal_len):
            (bn,) = struct.unpack_from("<H", raw, pos)
            pos += 2 + bn
        pos += 64 * 2
    return blocks


def hash_block_states(blocks: list[str]) -> str:
    h = hashlib.sha256()
    h.update("\n".join(blocks).encode("utf-8"))
    return h.hexdigest()


# ---------------------------------------------------------------------------
# Java 26.3 server.jar runner per seed
# ---------------------------------------------------------------------------
def _kill_java_proc_tree(proc: subprocess.Popen[str]) -> None:
    try:
        from java_pool import kill_process_tree
    except ImportError:
        from tools.oracle.java_pool import kill_process_tree
    if proc.poll() is None:
        try:
            proc.terminate()
            proc.wait(timeout=5.0)
        except Exception:
            kill_process_tree(proc.pid)
            try:
                proc.kill()
                proc.wait(timeout=5.0)
            except Exception:
                pass


def run_java_seed(
    jar_path: Path,
    seed: int,
    coords: list[tuple[int, int]],
    defaults: dict[str, dict[str, str]] | None = None,
) -> dict[tuple[int, int], tuple[list[str], str]]:
    with tempfile.TemporaryDirectory(prefix=f"lw_parity_{seed}_") as tmp:
        d = Path(tmp)
        (d / "eula.txt").write_text("eula=true\n", encoding="utf-8")
        (d / "server.properties").write_text(
            f"level-seed={seed}\n"
            "online-mode=false\n"
            "server-port=0\n"
            "spawn-protection=0\n"
            "view-distance=3\n"
            "simulation-distance=3\n"
            "max-players=1\n"
            "enable-rcon=false\n"
            "sync-chunk-writes=true\n"
            "generate-structures=true\n",
            encoding="utf-8",
        )
        popen_kwargs: dict[str, Any] = {
            "cwd": str(d),
            "stdin": subprocess.PIPE,
            "stdout": subprocess.PIPE,
            "stderr": subprocess.STDOUT,
            "text": True,
        }
        if os.name == "nt":
            popen_kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
        else:
            popen_kwargs["start_new_session"] = True
        proc = subprocess.Popen(
            ["java", "-Xms512M", "-Xmx1G", "-jar", str(jar_path), "nogui"],
            **popen_kwargs,
        )
        assert proc.stdin is not None and proc.stdout is not None
        try:
            stage = 0
            for line in proc.stdout:
                if stage == 0 and "Done (" in line:
                    proc.stdin.write("forceload add -32 -32 32 32\nsave-all flush\n")
                    proc.stdin.flush()
                    stage = 1
                elif stage == 1 and "Saved the game" in line:
                    proc.stdin.write("stop\n")
                    proc.stdin.flush()
                    stage = 2
            proc.wait(timeout=120)
            if proc.returncode != 0:
                raise RuntimeError(f"Java server.jar exited with code {proc.returncode} for seed {seed}")
        finally:
            _kill_java_proc_tree(proc)
            for pipe in (proc.stdin, proc.stdout):
                try:
                    pipe.close()
                except Exception:
                    pass

        region_dir = d / "world" / "dimensions" / "minecraft" / "overworld" / "region"
        if not region_dir.is_dir():
            region_dir = d / "world" / "region"

        result: dict[tuple[int, int], tuple[list[str], str]] = {}
        for cx, cz in coords:
            result[(cx, cz)] = decode_java_mca_chunk(region_dir, cx, cz, defaults)
        return result


def resolve_default_jar() -> Path:
    try:
        from java_version import resolve_default_jar as _resolve_jar
    except ImportError:
        from tools.oracle.java_version import resolve_default_jar as _resolve_jar
    return Path(_resolve_jar())


def resolve_default_dll() -> Path:
    repo_root = Path(__file__).resolve().parents[2]
    candidates: list[Path] = []
    env_dll = os.environ.get("LW_STEEL_BRIDGE_DLL")
    if env_dll:
        candidates.append(Path(env_dll))
    candidates.extend([
        repo_root / "src" / "native" / "steel_bridge.dll",
        Path("./src/native/steel_bridge.dll"),
        Path("./steel_bridge.dll"),
    ])
    for p in candidates:
        if p.is_file():
            return p
    return candidates[0]


_STEEL_LOCK = threading.Lock()


def verify_seed(
    seed: int,
    jar_path: Path,
    bridge: SteelBridge,
    coords: list[tuple[int, int]],
    deterministic: bool = False,
) -> dict[str, Any]:
    t0 = time.time()
    with _STEEL_LOCK:
        steel_chunks, defaults = bridge.generate_chunks(seed, coords, deterministic=deterministic)
    java_chunks = run_java_seed(jar_path, seed, coords, defaults)

    exact_matches = 0
    mismatches = 0
    total_blocks = 0
    matching_blocks = 0
    diff_pairs: collections.Counter[tuple[str, str]] = collections.Counter()

    for cx, cz in coords:
        j_blocks, status = java_chunks[(cx, cz)]
        s_blocks = steel_chunks[(cx, cz)]
        j_hash = hash_block_states(j_blocks)
        s_hash = hash_block_states(s_blocks)
        total_blocks += 98304
        if j_hash == s_hash:
            exact_matches += 1
            matching_blocks += 98304
        else:
            mismatches += 1
            for jb, sb in zip(j_blocks, s_blocks):
                if jb == sb:
                    matching_blocks += 1
                else:
                    if len(diff_pairs) < 500 or (jb, sb) in diff_pairs:
                        diff_pairs[(jb, sb)] += 1

    return {
        "seed": seed,
        "chunks": len(coords),
        "exact_hash_matches": exact_matches,
        "exact_hash_mismatches": mismatches,
        "matching_blocks": matching_blocks,
        "total_blocks": total_blocks,
        "block_match_pct": round(100.0 * matching_blocks / total_blocks, 4),
        "elapsed_s": round(time.time() - t0, 2),
        "top_diffs": [(jb, sb, cnt) for (jb, sb), cnt in diff_pairs.most_common(5)],
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify LivingWorld Overworld chunk-hash parity vs Java 26.3 server.jar")
    ap.add_argument("--jar", type=Path, default=resolve_default_jar(), help="Path to Java 26.3 server.jar")
    ap.add_argument("--dll", type=Path, default=resolve_default_dll(), help="Path to steel_bridge.dll/.so")
    ap.add_argument("--seeds", type=int, default=20, help="Number of seeds to test (default: 20)")
    ap.add_argument("--workers", type=int, default=4, help="Parallel Java server.jar workers (default: 4)")
    ap.add_argument("--deterministic", action="store_true", help="Enable SteelMC deterministic=1 mode (slower)")
    ap.add_argument("--json-out", type=Path, default=None, help="Optional JSON report output path")
    args = ap.parse_args()

    if not args.jar.is_file():
        print(f"[ERROR] Java 26.3 server.jar not found: {args.jar}", file=sys.stderr)
        return 2
    _this_dir = str(Path(__file__).resolve().parent)
    if _this_dir not in sys.path:
        sys.path.insert(0, _this_dir)
    from java_version import verify_java_jar

    try:
        jar_info = verify_java_jar(args.jar)
    except Exception as exc:
        print(f"[ERROR] Java 26.3 jar verification failed: {exc}", file=sys.stderr)
        return 2
    if not args.dll.is_file():
        print(f"[ERROR] steel_bridge shared library not found: {args.dll}", file=sys.stderr)
        return 2

    seeds = DEFAULT_SEEDS[: args.seeds]
    if len(seeds) < args.seeds:
        seeds.extend(range(2630100, 2630100 + (args.seeds - len(seeds))))

    t_start = time.time()
    print(
        f"=== LivingWorld Overworld Chunk-Hash Parity vs Java 26.3 ===\n"
        f"JAR: {args.jar} (id={jar_info.version_id}, protocol={jar_info.protocol_version}, "
        f"data_version={jar_info.data_version}, sha256={jar_info.sha256[:12]}...)\n"
        f"DLL: {args.dll}\n"
        f"Grid: {len(seeds)} seeds x {len(CHUNK_COORDS)} chunks = {len(seeds) * len(CHUNK_COORDS)} chunks "
        f"(workers={args.workers})"
    )

    per_seed: list[dict[str, Any]] = []
    agg_diffs: collections.Counter[tuple[str, str]] = collections.Counter()

    bridge = SteelBridge(args.dll)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
        futs = {
            ex.submit(verify_seed, s, args.jar, bridge, CHUNK_COORDS, args.deterministic): s
            for s in seeds
        }
        for fut in concurrent.futures.as_completed(futs):
            res = fut.result()
            per_seed.append(res)
            for jb, sb, cnt in res["top_diffs"]:
                agg_diffs[(jb, sb)] += cnt
            print(
                f"  seed={res['seed']:>11d} | hash_match={res['exact_hash_matches']:2d}/{res['chunks']} "
                f"| block_match={res['block_match_pct']:7.4f}% | {res['elapsed_s']:.1f}s",
                flush=True,
            )

    per_seed.sort(key=lambda r: seeds.index(r["seed"]))
    total_chunks = sum(r["chunks"] for r in per_seed)
    total_exact = sum(r["exact_hash_matches"] for r in per_seed)
    total_mismatch = sum(r["exact_hash_mismatches"] for r in per_seed)
    total_blocks = sum(r["total_blocks"] for r in per_seed)
    total_match_blocks = sum(r["matching_blocks"] for r in per_seed)
    elapsed = round(time.time() - t_start, 2)

    summary = {
        "seeds_tested": len(seeds),
        "chunks_per_seed": len(CHUNK_COORDS),
        "total_chunks": total_chunks,
        "exact_hash_matches": total_exact,
        "exact_hash_mismatches": total_mismatch,
        "chunk_hash_match_pct": round(100.0 * total_exact / total_chunks, 4),
        "matching_blocks": total_match_blocks,
        "total_blocks": total_blocks,
        "block_match_pct": round(100.0 * total_match_blocks / total_blocks, 4),
        "elapsed_s": elapsed,
        "top_block_diffs": [{"java": jb, "steel": sb, "count": cnt} for (jb, sb), cnt in agg_diffs.most_common(10)],
        "per_seed": per_seed,
    }

    print("\n=== SUMMARY ===")
    print(f"Total chunks:          {total_chunks} ({len(seeds)} seeds x {len(CHUNK_COORDS)} chunks)")
    print(f"Exact SHA-256 matches: {total_exact}/{total_chunks} ({summary['chunk_hash_match_pct']:.4f}%)")
    print(f"Exact SHA-256 diffs:   {total_mismatch}/{total_chunks}")
    print(f"Block-state agreement: {total_match_blocks}/{total_blocks} ({summary['block_match_pct']:.4f}%)")
    print(f"Elapsed:               {elapsed:.2f}s")
    if summary["top_block_diffs"]:
        print("Top block-state differences (Java 26.3 vs SteelMC):")
        for d in summary["top_block_diffs"][:5]:
            print(f"  {d['count']:>8d}x  java={d['java']}  vs  steel={d['steel']}")

    if args.json_out:
        args.json_out.write_text(json.dumps(summary, indent=2), encoding="utf-8")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
