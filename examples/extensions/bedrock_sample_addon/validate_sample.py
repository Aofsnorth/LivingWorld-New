#!/usr/bin/env python3
"""Validate the LivingWorld M4 Bedrock Add-On reference sample (BP + RP)."""
from __future__ import annotations

import json, re, sys
from pathlib import Path
from typing import Any

UUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.IGNORECASE)
SEMVER_STR_RE = re.compile(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$")


def _check_uuid(val: Any, label: str, errs: list[str]) -> str:
    if not isinstance(val, str) or not UUID_RE.match(val):
        errs.append(f"{label}: invalid UUID {val!r}")
        return ""
    return val.lower()


def _check_semver_tuple(val: Any, label: str, errs: list[str]) -> list[int]:
    if not isinstance(val, list) or len(val) != 3 or not all(isinstance(x, int) and not isinstance(x, bool) and x >= 0 for x in val):
        errs.append(f"{label}: expected [major, minor, patch], got {val!r}")
        return []
    return val


def _load_manifest(path: Path, label: str, errs: list[str]) -> dict[str, Any]:
    if not path.is_file():
        errs.append(f"{label}: missing file {path}")
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        errs.append(f"{label}: JSON parse failed ({exc})")
        return {}
    if not isinstance(data, dict):
        errs.append(f"{label}: root must be a JSON object")
        return {}
    return data


def _validate_common(data: dict[str, Any], label: str, seen: set[str], errs: list[str]) -> tuple[str, list[int]]:
    if data.get("format_version") not in (1, 2):
        errs.append(f"{label}: format_version must be 1 or 2")
    hdr = data.get("header")
    if not isinstance(hdr, dict):
        errs.append(f"{label}: missing header object")
        return "", []
    if not isinstance(hdr.get("name"), str) or not (1 <= len(hdr["name"]) <= 64):
        errs.append(f"{label}: header.name must be 1..64 chars")
    uid = _check_uuid(hdr.get("uuid"), f"{label}.header.uuid", errs)
    if uid:
        if uid in seen: errs.append(f"{label}: duplicate UUID {uid}")
        seen.add(uid)
    ver = _check_semver_tuple(hdr.get("version"), f"{label}.header.version", errs)
    _check_semver_tuple(hdr.get("min_engine_version"), f"{label}.header.min_engine_version", errs)
    mods = data.get("modules")
    if not isinstance(mods, list) or not mods:
        errs.append(f"{label}: modules must be a non-empty list")
    else:
        for i, m in enumerate(mods):
            if not isinstance(m, dict):
                errs.append(f"{label}.modules[{i}]: expected object"); continue
            muid = _check_uuid(m.get("uuid"), f"{label}.modules[{i}].uuid", errs)
            if muid:
                if muid in seen: errs.append(f"{label}.modules[{i}]: duplicate UUID {muid}")
                seen.add(muid)
            _check_semver_tuple(m.get("version"), f"{label}.modules[{i}].version", errs)
    return uid, ver


def validate_sample(root: Path) -> list[str]:
    errs: list[str] = []
    seen: set[str] = set()
    bp = _load_manifest(root / "behavior_pack" / "manifest.json", "bp", errs)
    rp = _load_manifest(root / "resource_pack" / "manifest.json", "rp", errs)
    if not bp or not rp:
        return errs
    bp_uuid, _ = _validate_common(bp, "bp", seen, errs)
    rp_uuid, rp_ver = _validate_common(rp, "rp", seen, errs)
    if bp_uuid and rp_uuid and bp_uuid == rp_uuid:
        errs.append("bp/rp: header UUIDs must be distinct")

    bp_mods = bp.get("modules", []) if isinstance(bp.get("modules"), list) else []
    rp_mods = rp.get("modules", []) if isinstance(rp.get("modules"), list) else []
    if not any(isinstance(m, dict) and m.get("type") == "data" for m in bp_mods):
        errs.append("bp: missing 'data' module")
    smods = [m for m in bp_mods if isinstance(m, dict) and m.get("type") == "script"]
    if not smods:
        errs.append("bp: missing 'script' module")
    else:
        if smods[0].get("language") != "javascript":
            errs.append(f"bp.script: expected language='javascript', got {smods[0].get('language')!r}")
        entry = smods[0].get("entry")
        if not isinstance(entry, str) or not entry.endswith(".js") or len(entry) > 128:
            errs.append(f"bp.script: invalid entry {entry!r}")
    if not any(isinstance(m, dict) and m.get("type") == "resources" for m in rp_mods):
        errs.append("rp: missing 'resources' module")

    deps = bp.get("dependencies")
    if not isinstance(deps, list):
        errs.append("bp: missing dependencies list")
        return errs
    if not any(isinstance(d, dict) and isinstance(d.get("uuid"), str) and d["uuid"].lower() == rp_uuid and d.get("version") == rp_ver for d in deps):
        errs.append(f"bp.dependencies: missing RP UUID/version link ({rp_uuid}, {rp_ver})")
    mc = [d for d in deps if isinstance(d, dict) and d.get("module_name") == "@minecraft/server"]
    if not mc:
        errs.append("bp.dependencies: missing @minecraft/server dependency")
    elif not isinstance(mc[0].get("version"), str) or not SEMVER_STR_RE.match(mc[0]["version"]) or mc[0]["version"] != "2.0.0":
        errs.append(f"bp.dependencies: @minecraft/server version must be '2.0.0', got {mc[0].get('version')!r}")
    return errs


def main() -> int:
    errs = validate_sample(Path(__file__).resolve().parent)
    if errs:
        for e in errs: print(f"FAIL: {e}", file=sys.stderr)
        return 1
    print("PASS: bedrock_sample_addon (BP/RP manifests, UUID pairing, semver, @minecraft/server 2.0.0)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
