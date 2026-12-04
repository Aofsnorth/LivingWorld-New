#!/usr/bin/env python3
"""Validator for the LivingWorld Java 26.3 sample data pack (pack_format 121)."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

EXPECTED_PACK_FORMAT = 121
MAX_DESC_BYTES = 128
MAX_MCFUNC_LINES = 64
MAX_MCFUNC_LINE_LEN = 128

RESLOC_RE = re.compile(r"^[a-z0-9_.-]+:[a-z0-9_./-]+$")
CMD_TOKEN_RE = re.compile(r"^[a-z][a-z0-9_]*$")
REQUIRED_TAGS = (
    "data/minecraft/tags/function/load.json",
    "data/minecraft/tags/function/tick.json",
)


def validate_pack_mcmeta(root: Path, errors: list[str]) -> None:
    mcmeta_path = root / "pack.mcmeta"
    if not mcmeta_path.is_file():
        errors.append("missing pack.mcmeta")
        return
    try:
        data = json.loads(mcmeta_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"invalid pack.mcmeta JSON: {exc}")
        return
    pack = data.get("pack")
    if not isinstance(pack, dict):
        errors.append("pack.mcmeta missing 'pack' object")
        return
    if pack.get("pack_format") != EXPECTED_PACK_FORMAT:
        errors.append(
            f"pack_format must be {EXPECTED_PACK_FORMAT}, got {pack.get('pack_format')!r}"
        )
    desc = pack.get("description")
    if not isinstance(desc, str) or not desc.strip():
        errors.append("pack.description must be a non-empty string")
    elif len(desc.encode("utf-8")) > MAX_DESC_BYTES:
        errors.append(f"pack.description exceeds {MAX_DESC_BYTES} bytes")


def resolve_function_path(root: Path, resloc: str) -> Path:
    namespace, rel = resloc.split(":", 1)
    return root / "data" / namespace / "function" / f"{rel}.mcfunction"


def validate_tags(root: Path, errors: list[str]) -> list[Path]:
    referenced: list[Path] = []
    for rel_tag in REQUIRED_TAGS:
        tag_path = root / rel_tag
        if not tag_path.is_file():
            errors.append(f"missing tag file: {rel_tag}")
            continue
        try:
            data = json.loads(tag_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            errors.append(f"invalid JSON in {rel_tag}: {exc}")
            continue
        if not isinstance(data, dict):
            errors.append(f"{rel_tag} root must be a JSON object")
            continue
        if "replace" in data and not isinstance(data["replace"], bool):
            errors.append(f"{rel_tag} 'replace' must be boolean")
        values = data.get("values")
        if not isinstance(values, list) or not values:
            errors.append(f"{rel_tag} 'values' must be a non-empty list")
            continue
        for entry in values:
            if not isinstance(entry, str) or not RESLOC_RE.match(entry):
                errors.append(f"{rel_tag} invalid resource location: {entry!r}")
                continue
            fn_path = resolve_function_path(root, entry)
            if not fn_path.is_file():
                errors.append(f"{rel_tag} references missing function: {entry}")
            else:
                referenced.append(fn_path)
    return referenced


def validate_mcfunction(fn_path: Path, root: Path, errors: list[str]) -> None:
    rel = fn_path.relative_to(root).as_posix()
    try:
        raw_lines = fn_path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        errors.append(f"cannot read {rel}: {exc}")
        return
    cmd_count = 0
    for idx, raw in enumerate(raw_lines, start=1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("/"):
            errors.append(f"{rel}:{idx}: command must not start with '/'")
            continue
        if len(line.encode("utf-8")) > MAX_MCFUNC_LINE_LEN:
            errors.append(f"{rel}:{idx}: exceeds {MAX_MCFUNC_LINE_LEN} bytes")
        token = line.split()[0]
        if not CMD_TOKEN_RE.match(token):
            errors.append(f"{rel}:{idx}: invalid command token {token!r}")
        cmd_count += 1
    if cmd_count == 0:
        errors.append(f"{rel}: must contain at least one command")
    elif cmd_count > MAX_MCFUNC_LINES:
        errors.append(f"{rel}: {cmd_count} commands exceeds {MAX_MCFUNC_LINES}")


def main() -> int:
    root = Path(__file__).resolve().parent
    errors: list[str] = []
    validate_pack_mcmeta(root, errors)
    referenced = validate_tags(root, errors)
    mcfuncs = sorted(set(referenced) | set(root.glob("data/*/function/*.mcfunction")))
    if not mcfuncs:
        errors.append("no .mcfunction files found")
    for fn_path in mcfuncs:
        validate_mcfunction(fn_path, root, errors)
    if errors:
        for err in errors:
            print(f"[FAIL] {err}", file=sys.stderr)
        return 1
    print(
        f"[PASS] java_sample_datapack valid (pack_format={EXPECTED_PACK_FORMAT}, "
        f"tags={len(REQUIRED_TAGS)}, functions={len(mcfuncs)})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
