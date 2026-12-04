#!/usr/bin/env python3
"""Stdlib-only validator for Sponge API 11+ sponge_plugins.json manifests."""

from __future__ import annotations

import json
import pathlib
import re
from typing import Any

MANIFEST_PATH = pathlib.Path(__file__).resolve().parent / "sponge_plugins.json"
PLUGIN_ID_RE = re.compile(r"^[a-z][a-z0-9_-]{1,63}$")
ENTRYPOINT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_$]*(\.[A-Za-z_][A-Za-z0-9_$]*)+$")
MAJOR_RE = re.compile(r"(\d+)")
MIN_SPONGE_API_MAJOR = 11


def parse_major_version(ver: str) -> int:
    match = MAJOR_RE.search(ver)
    if not match:
        raise ValueError(f"cannot parse major version from {ver!r}")
    return int(match.group(1))


def validate_manifest(data: dict[str, Any]) -> list[str]:
    """Validate Sponge API 11+ schema, plugin IDs, entrypoints, and version gate."""
    loader = data.get("loader")
    if not isinstance(loader, dict) or not isinstance(loader.get("name"), str) or not loader["name"]:
        raise ValueError("missing or invalid 'loader.name'")
    if not isinstance(loader.get("version"), str) or not loader["version"]:
        raise ValueError("missing or invalid 'loader.version'")

    plugins = data.get("plugins")
    if not isinstance(plugins, list) or not plugins:
        raise ValueError("'plugins' must be a non-empty list")

    validated_ids: list[str] = []
    for plugin in plugins:
        if not isinstance(plugin, dict):
            raise ValueError("each plugin entry must be an object")

        pid = plugin.get("id", "")
        if not isinstance(pid, str) or not PLUGIN_ID_RE.match(pid):
            raise ValueError(f"invalid Sponge plugin id: {pid!r}")

        entrypoint = plugin.get("entrypoint", "")
        if not isinstance(entrypoint, str) or not ENTRYPOINT_RE.match(entrypoint):
            raise ValueError(f"invalid Java entrypoint for {pid!r}: {entrypoint!r}")

        version = plugin.get("version", "")
        if not isinstance(version, str) or not version.strip():
            raise ValueError(f"missing version for {pid!r}")

        deps = plugin.get("dependencies")
        if not isinstance(deps, list) or not deps:
            raise ValueError(f"plugin {pid!r} must declare dependencies including spongeapi")

        sponge_ver: str | None = None
        for dep in deps:
            if not isinstance(dep, dict):
                raise ValueError("dependency entry must be an object")
            dep_id = dep.get("id", "")
            dep_ver = dep.get("version", "")
            if not isinstance(dep_id, str) or not PLUGIN_ID_RE.match(dep_id):
                raise ValueError(f"invalid dependency id: {dep_id!r}")
            if not isinstance(dep_ver, str) or not dep_ver.strip():
                raise ValueError(f"missing dependency version for {dep_id!r}")
            if dep_id == "spongeapi":
                sponge_ver = dep_ver

        if sponge_ver is None:
            raise ValueError(f"plugin {pid!r} missing required 'spongeapi' dependency")
        major = parse_major_version(sponge_ver)
        if major < MIN_SPONGE_API_MAJOR:
            raise ValueError(
                f"plugin {pid!r} requires spongeapi >= {MIN_SPONGE_API_MAJOR}, got {sponge_ver!r}"
            )

        validated_ids.append(pid)

    return validated_ids


def main() -> None:
    raw = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    plugin_ids = validate_manifest(raw)
    assert "lw_sponge_sample" in plugin_ids, "expected lw_sponge_sample plugin"

    # Negative check: ensure spongeapi < 11 is rejected by the version gate.
    bad_manifest = json.loads(json.dumps(raw))
    bad_manifest["plugins"][0]["dependencies"][0]["version"] = "10.0.0"
    try:
        validate_manifest(bad_manifest)
        raise AssertionError("expected spongeapi 10.0.0 to be rejected")
    except ValueError:
        pass

    print(f"PASS: validated Sponge API 11+ manifest ({', '.join(plugin_ids)})")


if __name__ == "__main__":
    main()
