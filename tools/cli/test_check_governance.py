#!/usr/bin/env python3
"""Unit tests for tools/cli/check_governance.py and run_ci governance wiring."""

from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_governance  # noqa: E402
import run_ci  # noqa: E402

VALID_CHECK_DEPS = '''#!/usr/bin/env python3
"""Enforce layered DAG (docs/standards/02-architecture-and-code-design.md).

Checks:
  1. Hard layer DAG across src/**/*.goose:
     - src/core/*                -> no cross-layer internal src/* imports
     - src/plugin/*              -> zero-cross-layer-import leaf layer (std + intra-layer plugin.* only)
     - src/command/*             -> core, plugin, gameplay, world, entity
"""
ALLOWED_CROSS_LAYER_DEPS = {
    "core": frozenset(),
    "plugin": frozenset(),
    "command": frozenset({"core", "plugin", "gameplay", "world", "entity"}),
}
'''


def _write_tree(root: Path, files: dict[str, str]) -> None:
    for rel, content in files.items():
        target = root / Path(*rel.split("/"))
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


def _make_valid_fixture(root: Path) -> None:
    std_routes = "\n".join(
        f"- [{Path(rel).name}]({rel})"
        for rel in check_governance.REQUIRED_FILES
        if rel != "AGENTS.md"
    )
    files: dict[str, str] = {
        "AGENTS.md": (
            "# LivingWorld-New Agent Guide\n\n"
            "- [Governance](docs/standards/01-governance-and-agent-contract.md#top)\n"
            f"{std_routes}\n"
            "- [Core Scope](src/core/AGENTS.md)\n"
            "- [External](https://example.com/docs)\n"
            "- [Email](mailto:dev@example.com)\n"
            "- [Self Anchor](#livingworld-new-agent-guide)\n"
            "- Inline code `[ignored](nonexistent.md)` is ignored.\n"
            "```markdown\n"
            "[fenced-ignored](also-missing.md)\n"
            "```\n"
        ),
        "docs/standards/02-architecture-and-code-design.md": (
            "# Architecture\n\n"
            "Back to [AGENTS.md](../../AGENTS.md).\n\n"
            "| Layer (`src/<layer>/`) | Allowed cross-layer Goose dependencies (`check_deps.py`) | Role |\n"
            "|---|---|---|\n"
            "| `core` | `frozenset()` (None) | Leaf |\n"
            "| `plugin` | `frozenset()` (None) | Leaf |\n"
            "| `command` | `core`, `plugin`, `gameplay`, `world`, `entity` | Domain |\n"
        ),
        "docs/standards/MIGRATION_MAP.md": (
            "# Migration Map\n\n"
            "| Old Reference | New Canonical File |\n"
            "| --- | --- |\n"
            "| `AGENTS.md Section 2` | [Architecture](02-architecture-and-code-design.md) |\n"
            "| AGENTS.md Section 3 | [Goose Memory](03-goose-memory-and-ffi.md) |\n\n"
            "Historical note: strings like `AGENTS.md Section 7` are reconciled above.\n"
        ),
        "docs/adr/ADR-0001-example.md": (
            "# ADR-0001\n\n"
            "See [Architecture](../standards/02-architecture-and-code-design.md).\n"
        ),
        "src/core/AGENTS.md": (
            "# Core Scope\n\n"
            "Parent guide: [Root AGENTS.md](../../AGENTS.md).\n"
        ),
        "tools/cli/check_deps.py": VALID_CHECK_DEPS,
    }
    for rel in check_governance.REQUIRED_FILES:
        if rel not in files:
            files[rel] = f"# {Path(rel).stem}\n\nBack to [AGENTS.md](../../AGENTS.md).\n"
    _write_tree(root, files)


class CheckGovernanceTests(unittest.TestCase):
    def test_valid_fixture_passes_and_cli_exits_zero(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)

            report = check_governance.check_governance(root)
            self.assertTrue(report.ok, msg=check_governance.format_report(report))
            self.assertEqual(report.violations, [])
            self.assertEqual(report.scoped_agents_checked, 1)
            self.assertGreaterEqual(report.links_checked, 5)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = check_governance.main(["--root", str(root), "--json"])
            self.assertEqual(rc, 0)
            payload = json.loads(buf.getvalue())
            self.assertTrue(payload["ok"])

    def test_catches_broken_relative_markdown_link(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            _write_tree(
                root,
                {
                    "docs/adr/ADR-0002-broken.md": (
                        "# Broken ADR\n\n"
                        "See [Missing](../standards/does-not-exist.md#sec).\n"
                    )
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            kinds = [v.kind for v in report.violations]
            self.assertIn("broken_link", kinds)
            self.assertTrue(
                any("does-not-exist.md" in v.message for v in report.violations)
            )

    def test_catches_stale_agents_section_reference(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            _write_tree(
                root,
                {
                    "docs/standards/02-architecture-and-code-design.md": (
                        "# Architecture\n\n"
                        "Obey AGENTS.md Section 2 at all times.\n\n"
                        "| Layer (`src/<layer>/`) | Allowed cross-layer Goose dependencies (`check_deps.py`) | Role |\n"
                        "|---|---|---|\n"
                        "| `core` | `frozenset()` (None) | Leaf |\n"
                        "| `plugin` | `frozenset()` (None) | Leaf |\n"
                        "| `command` | `core`, `plugin`, `gameplay`, `world`, `entity` | Domain |\n"
                    )
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            stale = [v for v in report.violations if v.kind == "stale_section_ref"]
            self.assertEqual(len(stale), 1)
            self.assertEqual(
                stale[0].file, "docs/standards/02-architecture-and-code-design.md"
            )
            self.assertEqual(stale[0].line, 3)

    def test_catches_oversized_scoped_agents_and_missing_root_link(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            oversized_body = "\n".join(f"line {i}" for i in range(1, 155)) + "\n"
            _write_tree(root, {"src/world/AGENTS.md": oversized_body})

            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            kinds = {v.kind for v in report.violations}
            self.assertIn("scoped_agents_bloat", kinds)
            self.assertIn("scoped_agents_missing_root_link", kinds)

    def test_catches_missing_migration_map(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            (root / "docs" / "standards" / "MIGRATION_MAP.md").unlink()
            # Also remove link to MIGRATION_MAP.md in AGENTS.md to isolate missing_required_file.
            _write_tree(
                root,
                {
                    "AGENTS.md": (
                        "# LivingWorld-New\n\n"
                        "- [Governance](docs/standards/01-governance-and-agent-contract.md)\n"
                    )
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            missing = [
                v for v in report.violations if v.kind == "missing_required_file"
            ]
            self.assertEqual(len(missing), 1)
            self.assertEqual(missing[0].file, "docs/standards/MIGRATION_MAP.md")

    def test_catches_check_deps_docstring_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            bad_check_deps = '''#!/usr/bin/env python3
"""Enforce layered DAG.

Checks:
  1. Hard layer DAG:
     - src/core/*    -> no cross-layer imports
     - src/plugin/*  -> core
     - src/command/* -> core, gameplay, world, entity
"""
ALLOWED_CROSS_LAYER_DEPS = {
    "core": frozenset(),
    "plugin": frozenset(),
    "command": frozenset({"core", "plugin", "gameplay", "world", "entity"}),
}
'''
            _write_tree(root, {"tools/cli/check_deps.py": bad_check_deps})
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            mismatches = [
                v
                for v in report.violations
                if v.kind == "check_deps_docstring_mismatch"
            ]
            self.assertEqual(len(mismatches), 2)

    def test_catches_broken_markdown_heading_anchor(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            _write_tree(
                root,
                {
                    "docs/adr/ADR-0003-anchor.md": (
                        "# ADR Anchor\n\n"
                        "See [Bad Anchor](../standards/02-architecture-and-code-design.md#nonexistent-heading).\n"
                    )
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            self.assertIn("broken_anchor", {v.kind for v in report.violations})

    def test_catches_missing_root_routes_and_scoped_discoverability(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            _write_tree(
                root,
                {
                    "src/world/AGENTS.md": "# World Scope\n\nBack to [AGENTS.md](../../AGENTS.md).\n",
                    "AGENTS.md": (
                        "# LivingWorld-New\n\n"
                        "- [Governance](docs/standards/01-governance-and-agent-contract.md)\n"
                        "- [Core](src/core/AGENTS.md)\n"
                    ),
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            kinds = {v.kind for v in report.violations}
            self.assertIn("root_agents_missing_route", kinds)
            self.assertIn("root_agents_missing_scoped_route", kinds)

    def test_catches_architecture_matrix_drift_against_check_deps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _make_valid_fixture(root)
            _write_tree(
                root,
                {
                    "docs/standards/02-architecture-and-code-design.md": (
                        "# Architecture\n\n"
                        "Back to [AGENTS.md](../../AGENTS.md).\n\n"
                        "| Layer (`src/<layer>/`) | Allowed cross-layer Goose dependencies (`check_deps.py`) | Role |\n"
                        "|---|---|---|\n"
                        "| `core` | `frozenset()` (None) | Leaf |\n"
                        "| `plugin` | `core` | Wrong! |\n"
                        "| `command` | `core`, `gameplay`, `world`, `entity` | Missing plugin! |\n"
                    )
                },
            )
            report = check_governance.check_governance(root)
            self.assertFalse(report.ok)
            mismatches = [
                v for v in report.violations if v.kind == "architecture_matrix_mismatch"
            ]
            self.assertEqual(len(mismatches), 2)

    def test_live_repository_passes_governance(self) -> None:
        repo_root = Path(__file__).resolve().parents[2]
        report = check_governance.check_governance(repo_root)
        self.assertTrue(report.ok, msg=check_governance.format_report(report))

    def test_run_ci_wires_governance_check_after_dag_check(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            out_bin = root / ".scratch" / "livingworld.exe"
            _write_tree(
                root,
                {
                    "tools/cli/check_deps.py": "",
                    "tools/cli/check_governance.py": "",
                },
            )
            steps = run_ci.assemble_ci_steps(
                root, out_bin, python_exe="python3", skip_py_tests=True
            )
            names = [s.name for s in steps]
            self.assertIn("dag_check", names)
            self.assertIn("governance_check", names)
            self.assertEqual(
                names.index("governance_check"), names.index("dag_check") + 1
            )
            gov_step = next(s for s in steps if s.name == "governance_check")
            self.assertEqual(
                gov_step.cmd,
                [
                    "python3",
                    str(root / "tools" / "cli" / "check_governance.py"),
                    "--root",
                    str(root),
                ],
            )


if __name__ == "__main__":
    unittest.main()
