"""Build the optional passive tick/packet enqueue agent with the oracle's JDK."""
from __future__ import annotations

import argparse
import hashlib
import subprocess
import sys
from pathlib import Path

_THIS_DIR = str(Path(__file__).resolve().parent)
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)

from trace_cache import verify_cache_dir_safe  # noqa: E402


def _source_fingerprint(sources: list[Path]) -> str:
    h = hashlib.sha256()
    for src in sources:
        h.update(src.name.encode("utf-8"))
        h.update(b"\x00")
        h.update(src.read_bytes())
        h.update(b"\x00")
    return h.hexdigest()


def build_tick_agent(cache: str | Path = Path(".cache/java-tick-agent"), *, force: bool = False) -> Path:
    cache_path = verify_cache_dir_safe(Path(cache), allow_temp_dir=True)
    cache_path.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().parent / "java" / "LivingWorldTraceAgent.java"
    sink_source = source.with_name("LivingWorldTraceSink.java")
    jar = cache_path / "tick-agent.jar"
    sink_jar = cache_path / "tick-sink.jar"
    stamp = cache_path / ".build_sha256"

    fingerprint = _source_fingerprint([source, sink_source])
    if (
        not force
        and jar.is_file()
        and sink_jar.is_file()
        and stamp.is_file()
        and stamp.read_text(encoding="ascii").strip() == fingerprint
    ):
        return jar

    manifest = cache_path / "manifest.mf"
    manifest.write_text("Premain-Class: LivingWorldTraceAgent\n", encoding="ascii")
    subprocess.run(["javac", "-d", str(cache_path), str(source), str(sink_source)], check=True)
    classes = [p.name for p in sorted(cache_path.glob("LivingWorldTraceAgent*.class"))]
    subprocess.run(["jar", "cfm", str(jar), str(manifest), *classes], cwd=cache_path, check=True)
    subprocess.run(["jar", "cf", str(sink_jar), "LivingWorldTraceSink.class"], cwd=cache_path, check=True)
    stamp.write_text(fingerprint + "\n", encoding="ascii")
    return jar


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build the optional passive Java tick/packet trace agent.")
    parser.add_argument("--cache", type=Path, default=Path(".cache/java-tick-agent"), help="Agent build cache dir")
    parser.add_argument("--force", action="store_true", help="Rebuild even if source fingerprint matches")
    args = parser.parse_args(argv)
    print(build_tick_agent(cache=args.cache, force=args.force))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
