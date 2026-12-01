#!/usr/bin/env python3
"""Inspect plugin package types before moving them to LivingWorld."""
from __future__ import annotations

import argparse
import json
import re
from dataclasses import asdict, dataclass
from pathlib import Path
from zipfile import BadZipFile, ZipFile

MAX_METADATA_BYTES = 256 * 1024
MAIN_CLASS = re.compile(r"^main:\s*['\"]?([A-Za-z_$][\w.$]*)", re.MULTILINE)


@dataclass(frozen=True)
class PluginReport:
    path: str
    platform: str
    status: str
    prerequisite: str


def read_member(archive: ZipFile, name: str) -> bytes:
    with archive.open(name) as member:
        return member.read(MAX_METADATA_BYTES)


def classify_jar(path: Path) -> tuple[str, str]:
    with ZipFile(path) as archive:
        names = set(archive.namelist())
        if "paper-plugin.yml" in names:
            return "Paper", "Paper JVM API, loader, and declared plugin dependencies"
        if "nukkit.yml" in names:
            return "Nukkit", "matching Nukkit JVM API and loader"
        if "velocity-plugin.json" in names or "bungee.yml" in names:
            return "Proxy plugin", "matching Velocity or BungeeCord proxy runtime"
        if "plugin.yml" not in names:
            return "Unknown JAR", "a recognized server-plugin descriptor"

        manifest = read_member(archive, "plugin.yml").decode("utf-8-sig", errors="replace")
        entrypoint = MAIN_CLASS.search(manifest)
        if entrypoint:
            class_path = entrypoint.group(1).replace(".", "/") + ".class"
            if class_path in names:
                main = read_member(archive, class_path)
                if b"cn/nukkit/" in main:
                    return "Nukkit", "matching Nukkit JVM API and loader"
                if b"io/papermc/" in main or b"org/bukkit/" in main:
                    return "Bukkit/Paper", "matching Bukkit/Paper JVM APIs and plugin dependencies"
        return "JVM plugin (ambiguous)", "identify the API required by its main class and dependencies"


def inspect_path(path: Path) -> PluginReport | None:
    suffix = path.suffix.lower()
    try:
        if path.is_dir():
            go_mod = path / "go.mod"
            if go_mod.is_file():
                with go_mod.open("rb") as stream:
                    module = stream.read(MAX_METADATA_BYTES)
                if b"github.com/df-mc/dragonfly" in module:
                    return PluginReport(str(path), "Dragonfly Go source", "adapter-required",
                                        "rebuild against a Dragonfly-compatible Go host")
            manifest = path / "plugin.yml"
            if manifest.is_file() and any((path / "src").glob("**/*.php")):
                return PluginReport(str(path), "PocketMine-MP source", "adapter-required",
                                    "matching PocketMine-MP API and PHP runtime")
            return None
        if suffix == ".jar":
            platform, prerequisite = classify_jar(path)
            status = "unidentified" if platform in ("Unknown JAR", "JVM plugin (ambiguous)") else "adapter-required"
            return PluginReport(str(path), platform, status, prerequisite)
        if suffix == ".phar":
            return PluginReport(str(path), "PHP PHAR (verify PocketMine-MP)", "adapter-required",
                                "matching PocketMine-MP API, PHP runtime, and extensions")
        if suffix in (".so", ".dll", ".dylib"):
            return PluginReport(str(path), "Native library", "unidentified",
                                "identify its host API, operating system, and ABI")
    except (BadZipFile, OSError, RuntimeError, NotImplementedError) as exc:
        return PluginReport(str(path), "Unreadable package", "invalid", str(exc))
    return None


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", nargs="?", type=Path, default=Path("plugins"))
    args = parser.parse_args()
    if not args.directory.is_dir():
        parser.error(f"plugin directory does not exist: {args.directory}")
    reports = [
        result
        for path in sorted(args.directory.iterdir(), key=lambda item: item.name.casefold())
        if (result := inspect_path(path)) is not None
    ]
    print(json.dumps([asdict(report) for report in reports], indent=2))


if __name__ == "__main__":
    main()
