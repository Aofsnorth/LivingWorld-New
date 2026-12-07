#!/usr/bin/env python3
"""Enforce the LivingWorld-New layered acyclic dependency graph (docs/standards/02-architecture-and-code-design.md (§8)).

Checks:
  1. Hard layer DAG across src/**/*.goose:
     - src/core/*                -> no cross-layer internal src/* imports
     - src/plugin/*              -> zero-cross-layer-import leaf layer (std + intra-layer plugin.* only)
     - src/gameplay/*            -> core
     - src/world/*               -> core, gameplay
     - src/entity/*              -> core, gameplay, world
     - src/command/*             -> core, plugin, gameplay, world, entity
     - src/protocol/*            -> core, plugin, gameplay, world, entity, command
     - src/server/*              -> all layers above
     (Intra-layer imports are allowed unless they form a cycle.)
  2. Edition-isolation rule: domain layers (core, plugin, gameplay, world, entity,
     command) must never import src/protocol/*.
  3. Full DFS cycle detection across all internal imports (intra-layer and cross-layer).
  4. Native C boundary: src/lw.build must not contain "../" or "..\\" path escapes.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path

ALLOWED_CROSS_LAYER_DEPS: dict[str, frozenset[str]] = {
    "core": frozenset(),
    "plugin": frozenset(),
    "gameplay": frozenset({"core"}),
    "world": frozenset({"core", "gameplay"}),
    "entity": frozenset({"core", "gameplay", "world"}),
    "command": frozenset({"core", "plugin", "gameplay", "world", "entity"}),
    "protocol": frozenset({"core", "plugin", "gameplay", "world", "entity", "command"}),
    "server": frozenset(
        {"core", "plugin", "gameplay", "world", "entity", "command", "protocol"}
    ),
}

DOMAIN_LAYERS: frozenset[str] = frozenset(
    {"core", "plugin", "gameplay", "world", "entity", "command"}
)

IMPORT_RE = re.compile(
    r"^\s*(?:pub\s+)?import\s+([A-Za-z_][A-Za-z0-9_.]*)"
    r"(?:\s+as\s+[A-Za-z_][A-Za-z0-9_]*)?\s*;"
)
STRING_LITERAL_RE = re.compile(r'"((?:[^"\\]|\\.)*)"')


@dataclass(frozen=True)
class ImportRef:
    module: str
    line: int


@dataclass(frozen=True)
class Violation:
    kind: str  # "layer_violation" | "edition_isolation" | "lw_build_escape"
    file: str
    line: int
    source_layer: str
    target_module: str
    target_layer: str
    message: str


@dataclass(frozen=True)
class Cycle:
    scope: str  # "intra-layer" | "cross-layer"
    layers: list[str]
    nodes: list[str]  # closed cycle: [a, b, ..., a]


@dataclass
class CheckReport:
    root: str
    files_scanned: int = 0
    internal_edges: int = 0
    violations: list[Violation] = field(default_factory=list)
    cycles: list[Cycle] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.violations and not self.cycles


def strip_comments_preserve_lines(text: str) -> str:
    """Remove // and /* ... */ comments while preserving newline positions."""
    out: list[str] = []
    i = 0
    n = len(text)
    in_string = False
    in_char = False
    while i < n:
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if in_char:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == "'" or ch == "\n":
                in_char = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == "'":
            in_char = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i < n:
                if text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                    i += 2
                    break
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def parse_imports(text: str) -> list[ImportRef]:
    """Extract all active import statements and their 1-based line numbers."""
    cleaned = strip_comments_preserve_lines(text)
    refs: list[ImportRef] = []
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        match = IMPORT_RE.match(line)
        if match:
            refs.append(ImportRef(module=match.group(1), line=lineno))
    return refs


def file_to_module(rel_posix: str) -> str:
    """Convert a src-relative POSIX path like 'core/config/env.goose' to 'core.config.env'."""
    if rel_posix.endswith(".goose"):
        rel_posix = rel_posix[:-6]
    return rel_posix.replace("/", ".")


def layer_of_rel_path(rel_posix: str) -> str | None:
    """Return the top-level layer name for a src-relative path, or None for src/ root files."""
    parts = rel_posix.split("/")
    if len(parts) <= 1:
        return None
    return parts[0]


def layer_of_module(module: str) -> str:
    return module.split(".", 1)[0]


def find_cycles(graph: dict[str, list[str]]) -> list[Cycle]:
    """Detect import cycles via deterministic 3-color DFS across all nodes."""
    # 0 = unvisited, 1 = on stack (visiting), 2 = finished
    color: dict[str, int] = {node: 0 for node in graph}
    stack: list[str] = []
    stack_pos: dict[str, int] = {}
    seen_canonical: set[tuple[str, ...]] = set()
    cycles: list[Cycle] = []

    def record_cycle(raw_nodes: list[str]) -> None:
        min_idx = min(range(len(raw_nodes)), key=lambda idx: raw_nodes[idx])
        rotated = tuple(raw_nodes[min_idx:] + raw_nodes[:min_idx])
        if rotated in seen_canonical:
            return
        seen_canonical.add(rotated)
        closed = list(rotated) + [rotated[0]]
        layers = sorted({layer_of_module(node) for node in rotated})
        scope = "intra-layer" if len(layers) == 1 else "cross-layer"
        cycles.append(Cycle(scope=scope, layers=layers, nodes=closed))

    def dfs(node: str) -> None:
        color[node] = 1
        stack_pos[node] = len(stack)
        stack.append(node)

        for nxt in sorted(graph.get(node, [])):
            if nxt not in color:
                continue
            state = color[nxt]
            if state == 1:
                record_cycle(stack[stack_pos[nxt] :])
            elif state == 0:
                dfs(nxt)

        stack.pop()
        del stack_pos[node]
        color[node] = 2

    for node in sorted(graph):
        if color[node] == 0:
            dfs(node)

    cycles.sort(key=lambda c: (c.scope, c.nodes))
    return cycles


def check_lw_build(src_dir: Path) -> list[Violation]:
    """Verify src/lw.build has no path escapes and stays bijective with src/native/**/*.c."""
    build_file = src_dir / "lw.build"
    if not build_file.is_file():
        return []

    violations: list[Violation] = []
    text = build_file.read_text(encoding="utf-8")
    cleaned = strip_comments_preserve_lines(text)
    declared_c_sources: dict[str, int] = {}
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        for match in STRING_LITERAL_RE.finditer(line):
            raw = match.group(1)
            normalized = raw.replace("\\", "/")
            parts = normalized.split("/")
            is_abs = normalized.startswith("/") or bool(re.match(r"^[A-Za-z]:/", normalized))
            if ".." in parts or "../" in normalized or "..\\" in raw or is_abs:
                violations.append(
                    Violation(
                        kind="lw_build_escape",
                        file="src/lw.build",
                        line=lineno,
                        source_layer="build",
                        target_module=raw,
                        target_layer="native",
                        message=(
                            f"src/lw.build:{lineno}: path escape {raw!r} is forbidden "
                            "(native C sources must be package-relative with no '../' or absolute paths)"
                        ),
                    )
                )
            elif normalized.endswith(".c"):
                while normalized.startswith("./"):
                    normalized = normalized[2:]
                declared_c_sources[normalized] = lineno

    native_dir = src_dir / "native"
    if native_dir.is_dir():
        for rel_c, lineno in sorted(declared_c_sources.items()):
            if not (src_dir / rel_c).is_file():
                violations.append(
                    Violation(
                        kind="lw_build_missing_c",
                        file="src/lw.build",
                        line=lineno,
                        source_layer="build",
                        target_module=rel_c,
                        target_layer="native",
                        message=(
                            f"src/lw.build:{lineno}: c_sources entry {rel_c!r} does not exist "
                            f"at src/{rel_c}"
                        ),
                    )
                )
        for disk_c in sorted(native_dir.rglob("*.c")):
            rel_c = disk_c.relative_to(src_dir).as_posix()
            if rel_c not in declared_c_sources:
                violations.append(
                    Violation(
                        kind="lw_build_unregistered_c",
                        file=f"src/{rel_c}",
                        line=0,
                        source_layer="native",
                        target_module=rel_c,
                        target_layer="build",
                        message=(
                            f"src/{rel_c}: native C file is not listed in src/lw.build c_sources"
                        ),
                    )
                )
    return violations


def check_empty_dirs(src_dir: Path) -> list[Violation]:
    """Detect empty directories under src/ that indicate incomplete cleanups or dead stubs."""
    violations: list[Violation] = []
    for path in sorted(p for p in src_dir.rglob("*") if p.is_dir()):
        if not any(child.is_file() for child in path.rglob("*")):
            rel_posix = path.relative_to(src_dir).as_posix()
            violations.append(
                Violation(
                    kind="empty_dir",
                    file=f"src/{rel_posix}",
                    line=0,
                    source_layer="structure",
                    target_module="",
                    target_layer="structure",
                    message=f"src/{rel_posix}: empty directory under src/ (remove dead stub)",
                )
            )
    return violations


def check_repository(root: Path) -> CheckReport:
    """Run all DAG, edition-isolation, cycle, and lw.build checks on a repository root."""
    src_dir = root / "src"
    if not src_dir.is_dir():
        raise FileNotFoundError(f"src directory not found under {root}")

    goose_files = sorted(src_dir.rglob("*.goose"))
    report = CheckReport(root=str(root), files_scanned=len(goose_files))

    known_modules: set[str] = set()
    file_entries: list[tuple[Path, str, str, str | None]] = []
    for path in goose_files:
        rel_posix = path.relative_to(src_dir).as_posix()
        mod_name = file_to_module(rel_posix)
        layer = layer_of_rel_path(rel_posix)
        known_modules.add(mod_name)
        file_entries.append((path, rel_posix, mod_name, layer))

    internal_layers = set(ALLOWED_CROSS_LAYER_DEPS.keys())
    graph: dict[str, list[str]] = {mod: [] for _, _, mod, _ in file_entries}

    for path, rel_posix, mod_name, src_layer in file_entries:
        if src_layer is not None and src_layer not in ALLOWED_CROSS_LAYER_DEPS:
            report.violations.append(
                Violation(
                    kind="unknown_layer",
                    file=f"src/{rel_posix}",
                    line=1,
                    source_layer=src_layer,
                    target_module="",
                    target_layer="",
                    message=(
                        f"src/{rel_posix}: top-level directory '{src_layer}' is not a "
                        f"registered Goose layer (allowed: {', '.join(sorted(ALLOWED_CROSS_LAYER_DEPS))})"
                    ),
                )
            )
        imports = parse_imports(path.read_text(encoding="utf-8"))
        for imp in imports:
            target_layer = layer_of_module(imp.module)
            is_internal = (target_layer in internal_layers) or (imp.module in known_modules)
            if not is_internal:
                continue

            report.internal_edges += 1
            if imp.module in graph:
                graph[mod_name].append(imp.module)

            if src_layer is None:
                # Package root file (e.g. src/lw.goose) is outside layer subdirs.
                continue

            if src_layer not in ALLOWED_CROSS_LAYER_DEPS:
                continue

            # Edition-isolation check (domain layers must never import protocol)
            if src_layer in DOMAIN_LAYERS and target_layer == "protocol":
                report.violations.append(
                    Violation(
                        kind="edition_isolation",
                        file=f"src/{rel_posix}",
                        line=imp.line,
                        source_layer=src_layer,
                        target_module=imp.module,
                        target_layer=target_layer,
                        message=(
                            f"src/{rel_posix}:{imp.line}: edition-isolation violation: "
                            f"domain layer '{src_layer}' must never import '{imp.module}' "
                            f"(layer 'protocol')"
                        ),
                    )
                )
                continue

            # Cross-layer DAG check (intra-layer imports are allowed if acyclic)
            if target_layer != src_layer and target_layer not in ALLOWED_CROSS_LAYER_DEPS[src_layer]:
                allowed = sorted(ALLOWED_CROSS_LAYER_DEPS[src_layer])
                allowed_desc = ", ".join(allowed) if allowed else "none"
                report.violations.append(
                    Violation(
                        kind="layer_violation",
                        file=f"src/{rel_posix}",
                        line=imp.line,
                        source_layer=src_layer,
                        target_module=imp.module,
                        target_layer=target_layer,
                        message=(
                            f"src/{rel_posix}:{imp.line}: layer '{src_layer}' cannot import "
                            f"'{imp.module}' (layer '{target_layer}'; allowed cross-layer "
                            f"imports: {allowed_desc})"
                        ),
                    )
                )

    report.cycles = find_cycles(graph)
    report.violations.extend(check_lw_build(src_dir))
    report.violations.extend(check_empty_dirs(src_dir))
    return report


def format_report(report: CheckReport) -> str:
    lines = [
        f"LivingWorld DAG Check: scanned {report.files_scanned} .goose files "
        f"({report.internal_edges} internal import edges)",
    ]
    if report.violations:
        lines.append(f"\nViolations ({len(report.violations)}):")
        for v in report.violations:
            lines.append(f"  [{v.kind}] {v.message}")
    if report.cycles:
        lines.append(f"\nImport Cycles ({len(report.cycles)}):")
        for c in report.cycles:
            chain = " -> ".join(c.nodes)
            lines.append(f"  [{c.scope}] {chain}")
    if report.ok:
        lines.append("PASS: 0 layer/edition/lw.build violations, 0 import cycles.")
    else:
        lines.append(
            f"\nFAIL: {len(report.violations)} violation(s), {len(report.cycles)} cycle(s)."
        )
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--root",
        type=Path,
        default=None,
        help="Repository root containing src/ (defaults to current directory or script repo root).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON output.",
    )
    args = parser.parse_args(argv)

    root = args.root
    if root is None:
        cwd = Path.cwd()
        if (cwd / "src").is_dir():
            root = cwd
        else:
            root = Path(__file__).resolve().parents[2]

    try:
        report = check_repository(root)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    if args.json:
        payload = {
            "ok": report.ok,
            "root": report.root,
            "files_scanned": report.files_scanned,
            "internal_edges": report.internal_edges,
            "violations": [asdict(v) for v in report.violations],
            "cycles": [asdict(c) for c in report.cycles],
        }
        print(json.dumps(payload, indent=2))
    else:
        print(format_report(report))

    return 0 if report.ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
