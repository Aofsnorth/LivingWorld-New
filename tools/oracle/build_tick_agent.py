"""Build the optional passive tick/packet enqueue agent with the oracle's JDK."""
from pathlib import Path
import subprocess


def build_tick_agent(cache=Path(".cache/java-tick-agent")):
    cache = Path(cache).resolve()
    cache.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().parent / "java/LivingWorldTraceAgent.java"
    manifest = cache / "manifest.mf"
    manifest.write_text("Premain-Class: LivingWorldTraceAgent\n", encoding="ascii")
    subprocess.run(["javac", "-d", str(cache), str(source), str(source.with_name("LivingWorldTraceSink.java"))], check=True)
    jar = cache / "tick-agent.jar"
    classes = [p.name for p in sorted(cache.glob("LivingWorldTraceAgent*.class"))]
    subprocess.run(["jar", "cfm", str(jar), str(manifest), *classes], cwd=cache, check=True)
    subprocess.run(["jar", "cf", str(cache / "tick-sink.jar"), "LivingWorldTraceSink.class"], cwd=cache, check=True)
    return jar


if __name__ == "__main__":
    print(build_tick_agent())
