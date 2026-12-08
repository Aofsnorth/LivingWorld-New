#!/usr/bin/env python3
"""Enforce LivingWorld-New governance documentation and tooling invariants.

Checks:
  1. Required governance files exist:
     - AGENTS.md
     - docs/standards/01-governance-and-agent-contract.md .. 08-docs-review-dod-and-references.md
     - docs/standards/MIGRATION_MAP.md
  2. Zero broken relative markdown links (including #heading anchors) across
     AGENTS.md, docs/standards/*.md, docs/adr/*.md, and src/**/AGENTS.md.
  3. Zero stale ``AGENTS.md Section <N>`` references across AGENTS.md,
     docs/standards/*.md, docs/adr/*.md, tools/cli/check_deps.py, and
     src/**/AGENTS.md (exempting historical migration table/quoted entries in
     docs/standards/MIGRATION_MAP.md).
  4. Root AGENTS.md anti-bloat (<= 180 lines) and scoped src/**/AGENTS.md
     anti-bloat (<= 150 lines and link back to root AGENTS.md).
  5. tools/cli/check_deps.py docstring consistency: documents ``plugin`` under
     ``src/command/*`` and documents ``src/plugin/*`` as a leaf layer, matching
     ``ALLOWED_CROSS_LAYER_DEPS``.
"""
from __future__ import annotations

import argparse
import ast
import json
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from urllib.parse import unquote

REQUIRED_FILES: tuple[str, ...] = (
    "AGENTS.md",
    "docs/standards/01-governance-and-agent-contract.md",
    "docs/standards/02-architecture-and-code-design.md",
    "docs/standards/03-goose-memory-and-ffi.md",
    "docs/standards/04-simulation-gameplay-and-persistence.md",
    "docs/standards/05-protocol-bedrock-and-security.md",
    "docs/standards/06-testing-oracle-and-performance.md",
    "docs/standards/07-tooling-ci-and-git-workflow.md",
    "docs/standards/08-docs-review-dod-and-references.md",
    "docs/standards/MIGRATION_MAP.md",
)

ROOT_AGENTS_MAX_LINES: int = 180
SCOPED_AGENTS_MAX_LINES: int = 150
STALE_SECTION_RE = re.compile(r"AGENTS\.md\s+Section\s+\d+")
QUOTED_STALE_RE = re.compile(r"([`\"'])[^`\"'\n]*AGENTS\.md\s+Section\s+\d+[^`\"'\n]*\1")
MD_LINK_RE = re.compile(r"\[[^\]]*\]\(([^)\n]+)\)")
MD_HEADING_RE = re.compile(r"^\s{0,3}#{1,6}\s+(.+?)\s*#*\s*$")
INLINE_CODE_RE = re.compile(r"`[^`\n]*`")
FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
EXTERNAL_SCHEME_PREFIXES: tuple[str, ...] = ("http://", "https://", "mailto:")
RESERVED_HTML_ANCHORS: frozenset[str] = frozenset({"top"})


@dataclass(frozen=True)
class Violation:
    kind: str
    file: str
    line: int
    message: str


@dataclass
class GovernanceReport:
    root: str
    files_scanned: int = 0
    links_checked: int = 0
    scoped_agents_checked: int = 0
    violations: list[Violation] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.violations


def _rel_posix(path: Path, root: Path) -> str:
    try:
        return path.resolve().relative_to(root.resolve()).as_posix()
    except ValueError:
        return path.as_posix()


def _collect_markdown_files(root: Path) -> list[Path]:
    """Collect AGENTS.md, docs/standards/*.md, docs/adr/*.md, and src/**/AGENTS.md."""
    found: list[Path] = []
    seen: set[Path] = set()

    def _add(p: Path) -> None:
        if p.is_file():
            rp = p.resolve()
            if rp not in seen:
                seen.add(rp)
                found.append(p)

    _add(root / "AGENTS.md")

    standards_dir = root / "docs" / "standards"
    if standards_dir.is_dir():
        for p in sorted(standards_dir.glob("*.md")):
            _add(p)

    adr_dir = root / "docs" / "adr"
    if adr_dir.is_dir():
        for p in sorted(adr_dir.glob("*.md")):
            _add(p)

    src_dir = root / "src"
    if src_dir.is_dir():
        for p in sorted(src_dir.rglob("AGENTS.md")):
            _add(p)

    return found


def _slugify_heading(heading_text: str) -> str:
    """Compute a GitHub-style markdown heading anchor slug."""
    cleaned = re.sub(r"`([^`]*)`", r"\1", heading_text)
    cleaned = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", cleaned)
    cleaned = cleaned.strip().lower()
    cleaned = re.sub(r"[^\w\s-]", "", cleaned, flags=re.UNICODE)
    cleaned = re.sub(r"\s+", "-", cleaned)
    return cleaned


def _extract_markdown_anchors(text: str) -> set[str]:
    """Extract GitHub-style heading anchors (with duplicate -1/-2 suffixes) outside fences."""
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    in_fence = False
    fence_marker = ""
    for line in text.splitlines():
        fence_match = FENCE_RE.match(line)
        if fence_match:
            marker = fence_match.group(1)
            trailing = line[fence_match.end() :]
            if not in_fence:
                in_fence = True
                fence_marker = marker
                continue
            if (
                marker[0] == fence_marker[0]
                and len(marker) >= len(fence_marker)
                and not trailing.strip()
            ):
                in_fence = False
                fence_marker = ""
                continue
        if in_fence:
            continue

        hm = MD_HEADING_RE.match(line)
        if not hm:
            continue
        base = _slugify_heading(hm.group(1))
        if not base:
            continue
        idx = counts.get(base, 0)
        counts[base] = idx + 1
        anchors.add(base if idx == 0 else f"{base}-{idx}")
    return anchors


def _parse_link_target_and_anchor(raw_target: str) -> tuple[str, str]:
    """Normalize a markdown link into (relative_path, anchor_fragment)."""
    target = raw_target.strip()
    if not target:
        return "", ""
    if target.startswith("<") and ">" in target:
        target = target[1 : target.index(">")].strip()
    else:
        # Strip optional title: e.g. path/to/file.md "Title"
        target = target.split()[0].strip()

    lower = target.lower()
    if lower.startswith(EXTERNAL_SCHEME_PREFIXES):
        return "", ""

    anchor = ""
    if "#" in target:
        path_part, anchor = target.split("#", 1)
        anchor = unquote(anchor.strip()).lower()
    else:
        path_part = target

    path_part = path_part.split("?", 1)[0].strip()
    return unquote(path_part), anchor


def _iter_markdown_links_with_anchors(text: str) -> list[tuple[int, str, str]]:
    """Yield (1-based line_no, relative_path, anchor) outside fenced/inline code."""
    results: list[tuple[int, str, str]] = []
    in_fence = False
    fence_marker = ""
    for line_no, line in enumerate(text.splitlines(), start=1):
        fence_match = FENCE_RE.match(line)
        if fence_match:
            marker = fence_match.group(1)
            trailing = line[fence_match.end() :]
            if not in_fence:
                in_fence = True
                fence_marker = marker
                continue
            if (
                marker[0] == fence_marker[0]
                and len(marker) >= len(fence_marker)
                and not trailing.strip()
            ):
                in_fence = False
                fence_marker = ""
                continue
        if in_fence:
            continue

        stripped = INLINE_CODE_RE.sub("", line)
        for match in MD_LINK_RE.finditer(stripped):
            rel_path, anchor = _parse_link_target_and_anchor(match.group(1))
            if rel_path or anchor:
                results.append((line_no, rel_path, anchor))
    return results


def _iter_markdown_links(text: str) -> list[tuple[int, str]]:
    """Yield (1-based line_no, normalized_relative_target) outside fenced/inline code."""
    return [
        (line_no, rel_path)
        for line_no, rel_path, _ in _iter_markdown_links_with_anchors(text)
        if rel_path
    ]


def _check_required_files(root: Path, report: GovernanceReport) -> None:
    for rel in REQUIRED_FILES:
        target = root / Path(*rel.split("/"))
        if not target.is_file():
            report.violations.append(
                Violation(
                    kind="missing_required_file",
                    file=rel,
                    line=0,
                    message=f"Required governance file is missing: {rel}",
                )
            )


def _check_markdown_links(
    root: Path, md_files: list[Path], report: GovernanceReport
) -> None:
    anchor_cache: dict[Path, set[str]] = {}

    def _get_anchors(target_path: Path) -> set[str]:
        rp = target_path.resolve()
        if rp not in anchor_cache:
            anchor_cache[rp] = _extract_markdown_anchors(
                rp.read_text(encoding="utf-8")
            )
        return anchor_cache[rp]

    for md_path in md_files:
        text = md_path.read_text(encoding="utf-8")
        anchor_cache[md_path.resolve()] = _extract_markdown_anchors(text)
        rel_file = _rel_posix(md_path, root)
        for line_no, target, anchor in _iter_markdown_links_with_anchors(text):
            report.links_checked += 1
            if target:
                resolved = (md_path.parent / target).resolve()
                if not resolved.exists():
                    report.violations.append(
                        Violation(
                            kind="broken_link",
                            file=rel_file,
                            line=line_no,
                            message=f"Broken relative markdown link: '{target}'",
                        )
                    )
                    continue
            else:
                resolved = md_path.resolve()

            if anchor and anchor not in RESERVED_HTML_ANCHORS and resolved.is_file() and resolved.suffix.lower() == ".md":
                anchors = _get_anchors(resolved)
                if anchor not in anchors:
                    ref_display = f"{target}#{anchor}" if target else f"#{anchor}"
                    report.violations.append(
                        Violation(
                            kind="broken_anchor",
                            file=rel_file,
                            line=line_no,
                            message=f"Broken markdown heading anchor: '{ref_display}'",
                        )
                    )


def _is_exempt_migration_line(line: str) -> bool:
    """Return True if a line in MIGRATION_MAP.md is a historical table/quoted row."""
    stripped = line.strip()
    if stripped.startswith("|"):
        return True
    # Also allow explicitly quoted historical references on non-table lines.
    scrubbed = QUOTED_STALE_RE.sub("", line)
    return not STALE_SECTION_RE.search(scrubbed)


def _check_stale_section_refs(
    root: Path, md_files: list[Path], report: GovernanceReport
) -> None:
    targets: list[Path] = list(md_files)
    check_deps_path = root / "tools" / "cli" / "check_deps.py"
    if check_deps_path.is_file():
        targets.append(check_deps_path)

    for path in targets:
        rel_file = _rel_posix(path, root)
        is_migration_map = rel_file == "docs/standards/MIGRATION_MAP.md"
        text = path.read_text(encoding="utf-8")
        for line_no, line in enumerate(text.splitlines(), start=1):
            if not STALE_SECTION_RE.search(line):
                continue
            if is_migration_map and _is_exempt_migration_line(line):
                continue
            report.violations.append(
                Violation(
                    kind="stale_section_ref",
                    file=rel_file,
                    line=line_no,
                    message=(
                        "Stale 'AGENTS.md Section <N>' reference found; "
                        "cite the canonical docs/standards/*.md file instead."
                    ),
                )
            )


def _check_root_agents(root: Path, report: GovernanceReport) -> None:
    root_agents = root / "AGENTS.md"
    if not root_agents.is_file():
        return
    text = root_agents.read_text(encoding="utf-8")
    line_count = len(text.splitlines())
    if line_count > ROOT_AGENTS_MAX_LINES:
        report.violations.append(
            Violation(
                kind="root_agents_bloat",
                file="AGENTS.md",
                line=line_count,
                message=(
                    f"Root AGENTS.md has {line_count} lines "
                    f"(exceeds max {ROOT_AGENTS_MAX_LINES})."
                ),
            )
        )

    linked_targets = {
        (root_agents.parent / target).resolve()
        for _, target in _iter_markdown_links(text)
    }

    for rel in REQUIRED_FILES:
        if rel == "AGENTS.md":
            continue
        req_path = (root / Path(*rel.split("/"))).resolve()
        if req_path.is_file() and req_path not in linked_targets:
            report.violations.append(
                Violation(
                    kind="root_agents_missing_route",
                    file="AGENTS.md",
                    line=1,
                    message=f"Root AGENTS.md must route to required governance document '{rel}'.",
                )
            )

    src_dir = root / "src"
    if src_dir.is_dir():
        for scoped in sorted(src_dir.rglob("AGENTS.md")):
            if not scoped.is_file():
                continue
            if scoped.resolve() not in linked_targets:
                rel_scoped = _rel_posix(scoped, root)
                report.violations.append(
                    Violation(
                        kind="root_agents_missing_scoped_route",
                        file="AGENTS.md",
                        line=1,
                        message=(
                            f"Root AGENTS.md must link to scoped subsystem guide '{rel_scoped}' "
                            "for discoverability."
                        ),
                    )
                )


def _check_scoped_agents(root: Path, report: GovernanceReport) -> None:
    src_dir = root / "src"
    if not src_dir.is_dir():
        return
    root_agents_resolved = (root / "AGENTS.md").resolve()
    for path in sorted(src_dir.rglob("AGENTS.md")):
        if not path.is_file():
            continue
        report.scoped_agents_checked += 1
        rel_file = _rel_posix(path, root)
        text = path.read_text(encoding="utf-8")
        line_count = len(text.splitlines())
        if line_count > SCOPED_AGENTS_MAX_LINES:
            report.violations.append(
                Violation(
                    kind="scoped_agents_bloat",
                    file=rel_file,
                    line=line_count,
                    message=(
                        f"Scoped AGENTS.md has {line_count} lines "
                        f"(exceeds max {SCOPED_AGENTS_MAX_LINES})."
                    ),
                )
            )

        links = _iter_markdown_links(text)
        links_to_root = any(
            (path.parent / target).resolve() == root_agents_resolved
            for _, target in links
        )
        if not links_to_root:
            report.violations.append(
                Violation(
                    kind="scoped_agents_missing_root_link",
                    file=rel_file,
                    line=1,
                    message="Scoped AGENTS.md must contain a relative link back to root AGENTS.md.",
                )
            )


def _extract_allowed_cross_layer_deps(
    tree: ast.Module,
) -> dict[str, set[str]] | None:
    """Extract ALLOWED_CROSS_LAYER_DEPS dict literal from check_deps.py AST."""
    for node in tree.body:
        target_name: str | None = None
        value_node: ast.expr | None = None
        if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
            target_name = node.target.id
            value_node = node.value
        elif isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(
            node.targets[0], ast.Name
        ):
            target_name = node.targets[0].id
            value_node = node.value

        if target_name != "ALLOWED_CROSS_LAYER_DEPS" or not isinstance(
            value_node, ast.Dict
        ):
            continue

        parsed: dict[str, set[str]] = {}
        for k_node, v_node in zip(value_node.keys, value_node.values):
            if not isinstance(k_node, ast.Constant) or not isinstance(
                k_node.value, str
            ):
                continue
            deps: set[str] = set()
            if (
                isinstance(v_node, ast.Call)
                and isinstance(v_node.func, ast.Name)
                and v_node.func.id in {"frozenset", "set"}
            ):
                if v_node.args and isinstance(
                    v_node.args[0], (ast.Set, ast.List, ast.Tuple)
                ):
                    for elt in v_node.args[0].elts:
                        if isinstance(elt, ast.Constant) and isinstance(elt.value, str):
                            deps.add(elt.value)
            elif isinstance(v_node, (ast.Set, ast.List, ast.Tuple)):
                for elt in v_node.elts:
                    if isinstance(elt, ast.Constant) and isinstance(elt.value, str):
                        deps.add(elt.value)
            parsed[k_node.value] = deps
        return parsed
    return None


def _check_deps_docstring(root: Path, report: GovernanceReport) -> None:
    check_deps_path = root / "tools" / "cli" / "check_deps.py"
    rel_file = "tools/cli/check_deps.py"
    if not check_deps_path.is_file():
        report.violations.append(
            Violation(
                kind="check_deps_missing",
                file=rel_file,
                line=0,
                message="tools/cli/check_deps.py is missing.",
            )
        )
        return

    text = check_deps_path.read_text(encoding="utf-8")
    try:
        tree = ast.parse(text, filename=rel_file)
    except SyntaxError as exc:
        report.violations.append(
            Violation(
                kind="check_deps_parse_error",
                file=rel_file,
                line=exc.lineno or 1,
                message=f"Failed to parse tools/cli/check_deps.py: {exc.msg}",
            )
        )
        return

    docstring = ast.get_docstring(tree) or ""
    allowed = _extract_allowed_cross_layer_deps(tree)
    if allowed is None:
        report.violations.append(
            Violation(
                kind="check_deps_docstring_mismatch",
                file=rel_file,
                line=1,
                message="ALLOWED_CROSS_LAYER_DEPS definition not found in check_deps.py.",
            )
        )
        return

    doc_lines = docstring.splitlines()
    plugin_doc_line = next(
        (line for line in doc_lines if re.search(r"src/plugin/\*", line)), ""
    )
    command_doc_line = next(
        (line for line in doc_lines if re.search(r"src/command/\*", line)), ""
    )

    plugin_allowed = allowed.get("plugin")
    command_allowed = allowed.get("command")

    if plugin_allowed != set():
        report.violations.append(
            Violation(
                kind="check_deps_docstring_mismatch",
                file=rel_file,
                line=1,
                message=(
                    "ALLOWED_CROSS_LAYER_DEPS['plugin'] must be empty (leaf layer), "
                    f"got {sorted(plugin_allowed) if plugin_allowed is not None else None}."
                ),
            )
        )

    if not plugin_doc_line or "leaf" not in plugin_doc_line.lower():
        report.violations.append(
            Violation(
                kind="check_deps_docstring_mismatch",
                file=rel_file,
                line=1,
                message=(
                    "check_deps.py docstring must document src/plugin/* as a leaf layer "
                    "matching ALLOWED_CROSS_LAYER_DEPS['plugin']."
                ),
            )
        )

    if command_allowed is None or "plugin" not in command_allowed:
        report.violations.append(
            Violation(
                kind="check_deps_docstring_mismatch",
                file=rel_file,
                line=1,
                message="ALLOWED_CROSS_LAYER_DEPS['command'] must include 'plugin'.",
            )
        )

    if not command_doc_line or not re.search(
        r"->.*\bplugin\b", command_doc_line
    ):
        report.violations.append(
            Violation(
                kind="check_deps_docstring_mismatch",
                file=rel_file,
                line=1,
                message=(
                    "check_deps.py docstring must mention 'plugin' under src/command/* "
                    "matching ALLOWED_CROSS_LAYER_DEPS['command']."
                ),
            )
        )

    # Also verify docstring consistency for every other layer present in both
    # ALLOWED_CROSS_LAYER_DEPS and the check_deps.py module docstring.
    for layer_name, deps in sorted(allowed.items()):
        if layer_name in {"plugin", "command"}:
            continue
        layer_doc_line = next(
            (
                line
                for line in doc_lines
                if re.search(rf"src/{re.escape(layer_name)}/\*", line)
            ),
            "",
        )
        if not layer_doc_line:
            continue
        rhs = layer_doc_line.split("->", 1)[1] if "->" in layer_doc_line else ""
        if not deps:
            if not any(tok in rhs.lower() for tok in ("no cross-layer", "leaf", "none")):
                report.violations.append(
                    Violation(
                        kind="check_deps_docstring_mismatch",
                        file=rel_file,
                        line=1,
                        message=(
                            f"check_deps.py docstring for src/{layer_name}/* must document "
                            "zero cross-layer dependencies matching ALLOWED_CROSS_LAYER_DEPS."
                        ),
                    )
                )
        elif layer_name == "server" and "all layers above" in rhs.lower():
            continue
        else:
            missing_deps = [
                dep for dep in sorted(deps) if not re.search(rf"\b{re.escape(dep)}\b", rhs)
            ]
            if missing_deps:
                report.violations.append(
                    Violation(
                        kind="check_deps_docstring_mismatch",
                        file=rel_file,
                        line=1,
                        message=(
                            f"check_deps.py docstring for src/{layer_name}/* is missing "
                            f"allowed dependencies {missing_deps} from ALLOWED_CROSS_LAYER_DEPS."
                        ),
                    )
                )


def _parse_arch_table_deps(arch_text: str) -> dict[str, set[str]]:
    """Parse layer -> allowed cross-layer deps from the §8.2 Markdown table in 02-architecture."""
    parsed: dict[str, set[str]] = {}
    in_table = False
    for line in arch_text.splitlines():
        stripped = line.strip()
        if not stripped.startswith("|"):
            if in_table and parsed:
                break
            continue
        cells = [c.strip() for c in stripped.strip("|").split("|")]
        if len(cells) < 2:
            continue
        first_lower = cells[0].lower()
        if first_lower.startswith("layer") or set(cells[0].replace("-", "").replace(":", "").strip()) == set():
            if first_lower.startswith("layer"):
                in_table = True
            continue
        if not in_table:
            continue
        m_layer = re.match(r"^`([a-z_]+)`$", cells[0])
        if not m_layer:
            continue
        layer = m_layer.group(1)
        deps_cell = cells[1]
        if "frozenset()" in deps_cell or "(none)" in deps_cell.lower():
            parsed[layer] = set()
        else:
            parsed[layer] = set(re.findall(r"`([a-z_]+)`", deps_cell))
    return parsed


def _check_architecture_matrix(root: Path, report: GovernanceReport) -> None:
    check_deps_path = root / "tools" / "cli" / "check_deps.py"
    arch_path = root / "docs" / "standards" / "02-architecture-and-code-design.md"
    if not check_deps_path.is_file() or not arch_path.is_file():
        return
    try:
        tree = ast.parse(check_deps_path.read_text(encoding="utf-8"), filename="tools/cli/check_deps.py")
    except SyntaxError:
        return
    allowed = _extract_allowed_cross_layer_deps(tree)
    if allowed is None:
        return

    documented = _parse_arch_table_deps(arch_path.read_text(encoding="utf-8"))
    if not documented:
        report.violations.append(
            Violation(
                kind="architecture_matrix_mismatch",
                file="docs/standards/02-architecture-and-code-design.md",
                line=1,
                message="Could not locate the §8.2 Layer dependency table to verify against ALLOWED_CROSS_LAYER_DEPS.",
            )
        )
        return

    for layer, expected_deps in sorted(allowed.items()):
        if layer not in documented:
            report.violations.append(
                Violation(
                    kind="architecture_matrix_mismatch",
                    file="docs/standards/02-architecture-and-code-design.md",
                    line=1,
                    message=f"Layer '{layer}' from ALLOWED_CROSS_LAYER_DEPS is missing from §8.2 table.",
                )
            )
            continue
        doc_deps = documented[layer]
        if doc_deps != expected_deps:
            report.violations.append(
                Violation(
                    kind="architecture_matrix_mismatch",
                    file="docs/standards/02-architecture-and-code-design.md",
                    line=1,
                    message=(
                        f"Layer '{layer}' deps in §8.2 table ({sorted(doc_deps)}) "
                        f"do not match ALLOWED_CROSS_LAYER_DEPS ({sorted(expected_deps)})."
                    ),
                )
            )


def check_governance(root: Path) -> GovernanceReport:
    root = root.resolve()
    report = GovernanceReport(root=str(root))

    _check_required_files(root, report)
    md_files = _collect_markdown_files(root)
    report.files_scanned = len(md_files) + (
        1 if (root / "tools" / "cli" / "check_deps.py").is_file() else 0
    )

    _check_markdown_links(root, md_files, report)
    _check_stale_section_refs(root, md_files, report)
    _check_root_agents(root, report)
    _check_scoped_agents(root, report)
    _check_deps_docstring(root, report)
    _check_architecture_matrix(root, report)
    return report


def format_report(report: GovernanceReport) -> str:
    lines: list[str] = []
    if report.ok:
        lines.append(
            f"GOVERNANCE CHECK PASSED: {report.files_scanned} files scanned, "
            f"{report.links_checked} relative links verified, "
            f"{report.scoped_agents_checked} scoped AGENTS.md checked, "
            "0 violations."
        )
        return "\n".join(lines)

    lines.append(
        f"GOVERNANCE CHECK FAILED: {len(report.violations)} violation(s) "
        f"across {report.files_scanned} files ({report.links_checked} links checked)."
    )
    for v in report.violations:
        loc = f"{v.file}:{v.line}" if v.line > 0 else v.file
        lines.append(f"  - [{v.kind}] {loc}: {v.message}")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Enforce LivingWorld-New governance documentation invariants."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="Repository root directory (defaults to LivingWorld-New root).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON report.",
    )
    args = parser.parse_args(argv)
    report = check_governance(args.root)
    if args.json:
        payload = asdict(report)
        payload["ok"] = report.ok
        print(json.dumps(payload, indent=2))
    else:
        print(format_report(report))
    return 0 if report.ok else 1


if __name__ == "__main__":
    sys.exit(main())
