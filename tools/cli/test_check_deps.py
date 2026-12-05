#!/usr/bin/env python3
"""Unit tests for tools/cli/check_deps.py."""
from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_deps  # noqa: E402


def write_tree(root: Path, files: dict[str, str]) -> None:
    for rel, content in files.items():
        target = root / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


class CheckDepsTests(unittest.TestCase):
    def test_valid_layered_dag_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/lw.build": 'c_sources = ["native/lw_net.c", "native/data/table.c"];\n',
                    "src/lw.goose": "namespace lw;\nimport core.version;\nimport entity.player;\n",
                    "src/core/version.goose": "namespace version;\nimport std;\n",
                    "src/core/config.goose": (
                        "namespace config;\n"
                        "import core.version;\n"
                        "// import protocol.java;\n"
                        "/* import server.server; */\n"
                    ),
                    "src/plugin/plugin.goose": "namespace plugin;\nimport std;\n",
                    "src/gameplay/item.goose": "namespace item;\nimport core.version;\n",
                    "src/gameplay/combat.goose": "namespace combat;\nimport gameplay.item;\n",
                    "src/world/chunk.goose": "namespace chunk;\nimport core.config;\nimport gameplay.item;\n",
                    "src/entity/player.goose": (
                        "namespace player;\nimport core.config;\nimport gameplay.combat;\nimport world.chunk;\n"
                    ),
                    "src/command/dispatch.goose": (
                        "namespace command;\nimport core.config;\nimport gameplay.combat;\n"
                        "import world.chunk;\nimport entity.player;\n"
                    ),
                    "src/protocol/java.goose": (
                        "namespace java_proto;\nimport core.config;\nimport plugin.plugin;\n"
                        "import gameplay.combat;\nimport world.chunk;\nimport entity.player;\n"
                        "import command.dispatch;\n"
                    ),
                    "src/server/server.goose": (
                        "namespace server;\nimport core.config;\nimport plugin.plugin;\n"
                        "import gameplay.combat;\nimport world.chunk;\nimport entity.player;\n"
                        "import command.dispatch;\nimport protocol.java;\n"
                    ),
                },
            )
            report = check_deps.check_repository(root)
            self.assertTrue(report.ok, msg=check_deps.format_report(report))
            self.assertEqual(report.violations, [])
            self.assertEqual(report.cycles, [])
            self.assertEqual(report.files_scanned, 11)

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = check_deps.main(["--root", str(root), "--json"])
            self.assertEqual(rc, 0)
            payload = json.loads(buf.getvalue())
            self.assertTrue(payload["ok"])

    def test_layer_violations_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/a.goose": "import gameplay.b;\n",
                    "src/plugin/p.goose": "import core.a;\n",
                    "src/gameplay/b.goose": "import world.c;\nimport plugin.p;\n",
                    "src/world/c.goose": "import entity.d;\n",
                    "src/entity/d.goose": "import command.e;\n",
                    "src/command/e.goose": "import server.s;\n",
                    "src/protocol/pr.goose": "import server.s;\n",
                    "src/server/s.goose": "import std;\n",
                },
            )
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            kinds = [v.kind for v in report.violations]
            self.assertEqual(len(report.violations), 8)
            self.assertTrue(all(k == "layer_violation" for k in kinds))

    def test_edition_isolation_violation_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/c.goose": "import protocol.java;\n",
                    "src/plugin/p.goose": "import protocol.bedrock;\n",
                    "src/gameplay/g.goose": "import protocol.codec;\n",
                    "src/world/w.goose": "import protocol.nbt;\n",
                    "src/entity/e.goose": "import protocol.java;\n",
                    "src/command/cmd.goose": "import protocol.java;\n",
                    "src/protocol/java.goose": "import std;\n",
                },
            )
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            self.assertEqual(len(report.violations), 6)
            self.assertTrue(all(v.kind == "edition_isolation" for v in report.violations))

    def test_intra_layer_cycle_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/world/a.goose": "import world.b;\n",
                    "src/world/b.goose": "import world.c;\n",
                    "src/world/c.goose": "import world.a;\n",
                    "src/core/self_loop.goose": "import core.self_loop;\n",
                },
            )
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            self.assertEqual(report.violations, [])
            self.assertEqual(len(report.cycles), 2)
            self.assertTrue(all(c.scope == "intra-layer" for c in report.cycles))
            chains = [c.nodes for c in report.cycles]
            self.assertIn(["world.a", "world.b", "world.c", "world.a"], chains)
            self.assertIn(["core.self_loop", "core.self_loop"], chains)

    def test_cross_layer_cycle_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/gameplay/g.goose": "import world.w;\n",
                    "src/world/w.goose": "import gameplay.g;\n",
                },
            )
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            self.assertEqual(len(report.violations), 1)
            self.assertEqual(report.violations[0].kind, "layer_violation")
            self.assertEqual(len(report.cycles), 1)
            self.assertEqual(report.cycles[0].scope, "cross-layer")
            self.assertEqual(report.cycles[0].nodes, ["gameplay.g", "world.w", "gameplay.g"])

    def test_lw_build_escape_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/a.goose": "import std;\n",
                    "src/lw.build": (
                        '// "../commented_escape.c"\n'
                        'c_sources = [\n'
                        '    "native/ok.c",\n'
                        '    "../outside.c",\n'
                        '    "native/..\\\\win_escape.c"\n'
                        '];\n'
                    ),
                },
            )
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            self.assertEqual(len(report.violations), 2)
            self.assertTrue(all(v.kind == "lw_build_escape" for v in report.violations))

            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = check_deps.main(["--root", str(root)])
            self.assertEqual(rc, 1)

    def test_lw_build_bijective_c_sources_and_empty_dir_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/a.goose": "import std;\n",
                    "src/native/present.c": "int x = 1;\n",
                    "src/native/unregistered.c": "int y = 2;\n",
                    "src/lw.build": (
                        'c_sources = [\n'
                        '    "native/present.c",\n'
                        '    "native/missing.c"\n'
                        '];\n'
                    ),
                },
            )
            (root / "src" / "dead_stub").mkdir(parents=True, exist_ok=True)
            report = check_deps.check_repository(root)
            self.assertFalse(report.ok)
            kinds = [v.kind for v in report.violations]
            self.assertIn("lw_build_missing_c", kinds)
            self.assertIn("lw_build_unregistered_c", kinds)
            self.assertIn("empty_dir", kinds)

    def test_docstring_matches_standards_and_layer_rules(self) -> None:
        src_text = Path(check_deps.__file__).read_text(encoding="utf-8")
        doc = check_deps.__doc__ or ""
        self.assertNotIn("AGENTS.md Section", src_text)
        self.assertIn("docs/standards/02-architecture-and-code-design.md (§8)", doc)

        self.assertIn("plugin", check_deps.ALLOWED_CROSS_LAYER_DEPS["command"])
        cmd_lines = [ln for ln in doc.splitlines() if "src/command/*" in ln]
        self.assertEqual(len(cmd_lines), 1)
        self.assertIn("plugin", cmd_lines[0])

        self.assertEqual(check_deps.ALLOWED_CROSS_LAYER_DEPS["plugin"], frozenset())
        plugin_lines = [ln for ln in doc.splitlines() if "src/plugin/*" in ln]
        self.assertEqual(len(plugin_lines), 1)
        self.assertIn("leaf", plugin_lines[0])
        self.assertIn("plugin.*", plugin_lines[0])


if __name__ == "__main__":
    unittest.main(verbosity=2)
