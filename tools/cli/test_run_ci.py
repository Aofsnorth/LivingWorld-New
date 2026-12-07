#!/usr/bin/env python3
"""Unit tests for tools/cli/run_ci.py (no mutation of the real repository)."""

from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_ci  # noqa: E402


def write_tree(root: Path, files: dict[str, str]) -> None:
    for rel, content in files.items():
        target = root / Path(*rel.split("/"))
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


class RunCiTests(unittest.TestCase):
    def test_resolve_out_bin_defaults_to_temp_dir(self) -> None:
        with tempfile.TemporaryDirectory() as wt_tmp, tempfile.TemporaryDirectory() as scratch_tmp:
            wt = Path(wt_tmp).resolve()
            scratch = Path(scratch_tmp).resolve()

            win_bin, is_temp = run_ci.resolve_out_bin(wt, "", temp_dir=scratch, os_name="nt")
            self.assertTrue(is_temp)
            self.assertEqual(win_bin.name, "livingworld.exe")
            self.assertTrue(win_bin.is_relative_to(scratch))
            self.assertFalse(win_bin.is_relative_to(wt))

            posix_bin, is_temp_posix = run_ci.resolve_out_bin(wt, "", temp_dir=scratch, os_name="posix")
            self.assertTrue(is_temp_posix)
            self.assertEqual(posix_bin.name, "livingworld")

            explicit_rel, is_temp_rel = run_ci.resolve_out_bin(wt, "out/custom.exe", temp_dir=scratch)
            self.assertFalse(is_temp_rel)
            self.assertEqual(explicit_rel, (wt / "out" / "custom.exe").resolve())

            explicit_abs_target = scratch / "explicit.exe"
            explicit_abs, is_temp_abs = run_ci.resolve_out_bin(wt, str(explicit_abs_target))
            self.assertFalse(is_temp_abs)
            self.assertEqual(explicit_abs, explicit_abs_target.resolve())

    def test_discover_py_test_dirs_all_four_roots(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "tools/cli/test_a.py": "",
                    "tools/cli/helper.py": "",
                    "tools/codegen/test_b.py": "",
                    "tools/difftest/test_c.py": "",
                    "tools/oracle/test_d.py": "",
                    "tools/bench/test_ignored.py": "",
                },
            )
            discovered = run_ci.discover_py_test_dirs(root)
            rel_dirs = [rel for rel, _ in discovered]
            self.assertEqual(
                rel_dirs,
                ["tools/cli", "tools/codegen", "tools/difftest", "tools/oracle"],
            )
            for _, files in discovered:
                self.assertEqual(len(files), 1)
                self.assertTrue(files[0].name.startswith("test_"))

    def test_assemble_ci_steps_includes_all_gates_and_optional_gen_indexes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            out_bin = root / ".scratch" / "livingworld.exe"
            write_tree(
                root,
                {
                    "tools/cli/check_deps.py": "",
                    "tools/cli/test_cli.py": "",
                    "tools/codegen/gen_indexes.py": "",
                    "tools/codegen/generated_module_index.json": "{}",
                    "tools/codegen/test_codegen.py": "",
                    "tools/difftest/test_diff.py": "",
                    "tools/oracle/test_oracle.py": "",
                },
            )

            steps = run_ci.assemble_ci_steps(root, out_bin, python_exe="python3", skip_py_tests=False)
            names = [s.name for s in steps]
            self.assertEqual(
                names,
                [
                    "goose_format",
                    "goose_check_main",
                    "goose_check_tests",
                    "dag_check",
                    "governance_check",
                    "goose_test_suite",
                    "goose_build",
                    "gen_indexes_check",
                    "py_tests:tools/cli",
                    "py_tests:tools/codegen",
                    "py_tests:tools/difftest",
                    "py_tests:tools/oracle",
                ],
            )
            by_name = {s.name: s for s in steps}
            self.assertEqual(by_name["goose_build"].cmd, ["goose", "build", "-o", str(out_bin), "livingworld.goose"])
            self.assertIn("--root", by_name["dag_check"].cmd)
            self.assertIn(str(root), by_name["dag_check"].cmd)

            # Skipping Python tests omits all py_tests:* steps.
            steps_no_py = run_ci.assemble_ci_steps(root, out_bin, python_exe="python3", skip_py_tests=True)
            self.assertFalse(any(s.name.startswith("py_tests:") for s in steps_no_py))

            # Removing generated_module_index.json omits gen_indexes_check.
            (root / "tools" / "codegen" / "generated_module_index.json").unlink()
            steps_no_idx = run_ci.assemble_ci_steps(root, out_bin, python_exe="python3", skip_py_tests=True)
            self.assertNotIn("gen_indexes_check", [s.name for s in steps_no_idx])

    def test_governance_check_fails_closed_when_script_missing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            out_bin = root / ".scratch" / "livingworld.exe"
            write_tree(root, {"tools/cli/check_deps.py": ""})
            self.assertFalse((root / "tools" / "cli" / "check_governance.py").exists())

            steps = run_ci.assemble_ci_steps(root, out_bin, python_exe=sys.executable, skip_py_tests=True)
            gov_steps = [s for s in steps if s.name == "governance_check"]
            self.assertEqual(len(gov_steps), 1)
            res = run_ci.run_step(gov_steps[0].name, gov_steps[0].cmd, root, {})
            self.assertFalse(res["ok"])
            self.assertNotEqual(res["returncode"], 0)

    def test_check_old_versions_posix_paths_and_detection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "livingworld.goose": "const VER = 26.3;\n",
                    "src/core/ok.goose": "const PROTO = 777;\n",
                },
            )
            clean = run_ci.check_old_versions(root)
            self.assertTrue(clean["ok"])
            self.assertEqual(clean["hits"], [])

            write_tree(root, {"src/core/bad.goose": "const ok = 1;\nconst legacy = 26.50;\n"})
            dirty = run_ci.check_old_versions(root)
            self.assertFalse(dirty["ok"])
            self.assertEqual(len(dirty["hits"]), 1)
            self.assertTrue(dirty["hits"][0].startswith("src/core/bad.goose:2:"))

    def test_run_step_handles_missing_binary_and_timeout(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cwd = Path(tmp)
            res = run_ci.run_step("missing_tool", ["__definitely_nonexistent_binary_xyz__"], cwd, {})
            self.assertFalse(res["ok"])
            self.assertEqual(res["returncode"], -1)
            self.assertIn("OSERROR", res["output_tail"])

            timeout_res = run_ci.run_step(
                "slow_step",
                [sys.executable, "-c", "import time; time.sleep(5)"],
                cwd,
                {},
                timeout=1,
            )
            self.assertFalse(timeout_res["ok"])
            self.assertEqual(timeout_res["returncode"], -1)
            self.assertIn("TIMEOUT", timeout_res["output_tail"])

    def test_main_uses_temp_out_bin_and_propagates_status(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            write_tree(
                root,
                {
                    "livingworld.goose": "const VER = 26.3;\n",
                    "src/core/version.goose": "const PROTO = 777;\n",
                    "tools/cli/test_dummy.py": "",
                },
            )
            recorded_cmds: list[tuple[str, list[str]]] = []

            def fake_run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
                recorded_cmds.append((name, cmd))
                return {
                    "name": name,
                    "ok": True,
                    "returncode": 0,
                    "duration_s": 0.01,
                    "output_tail": "",
                }

            buf = io.StringIO()
            with mock.patch.object(run_ci, "run_step", side_effect=fake_run_step):
                with contextlib.redirect_stdout(buf):
                    rc = run_ci.main(["--cwd", str(root), "--json"])

            self.assertEqual(rc, 0)
            summary = json.loads(buf.getvalue())
            self.assertTrue(summary["ok"])
            self.assertTrue(summary["temp_out_bin"])
            out_bin_path = Path(summary["out_bin"]).resolve()
            self.assertFalse(out_bin_path.is_relative_to(root))
            self.assertIn("py_tests:tools/cli", [name for name, _ in recorded_cmds])

            # Confirm failure propagation when any step fails.
            def failing_run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
                ok = name != "dag_check"
                return {
                    "name": name,
                    "ok": ok,
                    "returncode": 0 if ok else 1,
                    "duration_s": 0.01,
                    "output_tail": "" if ok else "DAG failure",
                }

            buf2 = io.StringIO()
            with mock.patch.object(run_ci, "run_step", side_effect=failing_run_step):
                with contextlib.redirect_stdout(buf2):
                    rc2 = run_ci.main(["--cwd", str(root), "--json"])
            self.assertEqual(rc2, 1)
            self.assertFalse(json.loads(buf2.getvalue())["ok"])

    def test_assemble_ci_steps_includes_ownership_check_when_present(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            out_bin = root / ".scratch" / "livingworld.exe"
            write_tree(
                root,
                {
                    "tools/cli/check_deps.py": "",
                    "tools/cli/wp_status.py": "",
                },
            )
            steps = run_ci.assemble_ci_steps(root, out_bin, python_exe="python3", skip_py_tests=True)
            by_name = {s.name: s for s in steps}
            self.assertIn("ownership_check", by_name)
            self.assertEqual(
                by_name["ownership_check"].cmd,
                ["python3", str(root / "tools" / "cli" / "wp_status.py"), "--check-ownership"],
            )

            # Skipping ownership check omits the step.
            steps_skipped = run_ci.assemble_ci_steps(
                root,
                out_bin,
                python_exe="python3",
                skip_py_tests=True,
                skip_ownership_check=True,
            )
            self.assertNotIn("ownership_check", [s.name for s in steps_skipped])

            # Removing wp_status.py gracefully omits the step.
            (root / "tools" / "cli" / "wp_status.py").unlink()
            steps_absent = run_ci.assemble_ci_steps(root, out_bin, python_exe="python3", skip_py_tests=True)
            self.assertNotIn("ownership_check", [s.name for s in steps_absent])

    def test_check_line_caps_boundary_and_generated_lut_exemption(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/exact.goose": "x\n" * 2000,
                    "src/native/shim.c": "int a = 0;\n" * 1500,
                    "src/native/shim.h": "#define X 1\n" * 500,
                    "src/native/data/lw_generated_lut.c": "0,\n" * 5000,
                    "src/README.md": "doc\n" * 3000,
                },
            )
            res = run_ci.check_line_caps(root)
            self.assertTrue(res["ok"])
            self.assertEqual(res["returncode"], 0)
            self.assertEqual(res["checked_files"], 3)
            self.assertEqual(res["exempt_files"], 1)
            self.assertEqual(res["max_seen_lines"], 2000)
            self.assertEqual(res["max_seen_file"], "src/core/exact.goose")
            self.assertEqual(res["hits"], [])

    def test_check_line_caps_detects_oversized_goose_c_and_h_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "src/core/too_big.goose": "x\n" * 2001,
                    "src/native/too_big.c": "int a;\n" * 2005,
                    "src/native/too_big.h": "#define Y 2\n" * 2010,
                    "src/native/data/lw_generated_lut.c": "0,\n" * 4000,
                },
            )
            res = run_ci.check_line_caps(root)
            self.assertFalse(res["ok"])
            self.assertEqual(res["returncode"], 1)
            self.assertEqual(res["checked_files"], 3)
            self.assertEqual(res["exempt_files"], 1)
            self.assertEqual(len(res["hits"]), 3)
            joined = "\n".join(res["hits"])
            self.assertIn("src/core/too_big.goose: 2001 lines", joined)
            self.assertIn("src/native/too_big.c: 2005 lines", joined)
            self.assertIn("src/native/too_big.h: 2010 lines", joined)
            self.assertNotIn("lw_generated_lut.c", joined)

    def test_main_enforces_line_cap_and_allow_override(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            write_tree(
                root,
                {
                    "livingworld.goose": "const VER = 26.3;\n",
                    "src/core/oversized.goose": "x\n" * 15,
                    "src/native/data/lut.c": "0,\n" * 100,
                },
            )

            def passing_run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
                return {
                    "name": name,
                    "ok": True,
                    "returncode": 0,
                    "duration_s": 0.01,
                    "output_tail": "",
                }

            buf_fail = io.StringIO()
            with mock.patch.object(run_ci, "run_step", side_effect=passing_run_step):
                with contextlib.redirect_stdout(buf_fail):
                    rc_fail = run_ci.main(["--cwd", str(root), "--max-lines", "10", "--json"])
            self.assertEqual(rc_fail, 1)
            summary_fail = json.loads(buf_fail.getvalue())
            self.assertFalse(summary_fail["ok"])
            cap_step = next(s for s in summary_fail["steps"] if s["name"] == "line_cap_check")
            self.assertFalse(cap_step["ok"])
            self.assertEqual(len(cap_step["hits"]), 1)

            buf_allow = io.StringIO()
            with mock.patch.object(run_ci, "run_step", side_effect=passing_run_step):
                with contextlib.redirect_stdout(buf_allow):
                    rc_allow = run_ci.main(
                        ["--cwd", str(root), "--max-lines", "10", "--allow-line-cap", "--json"]
                    )
            self.assertEqual(rc_allow, 0)
            summary_allow = json.loads(buf_allow.getvalue())
            self.assertTrue(summary_allow["ok"])

    def test_ownership_check_subprocess_fixture_pass_and_fail(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            write_tree(
                root,
                {
                    "tools/cli/wp_status.py": (
                        "import sys\n"
                        "if '--check-ownership' not in sys.argv:\n"
                        "    sys.exit(2)\n"
                        "print('PASS: fixture ownership ok')\n"
                        "sys.exit(0)\n"
                    ),
                },
            )
            steps = run_ci.assemble_ci_steps(root, root / "out.exe", python_exe=sys.executable, skip_py_tests=True)
            own_spec = next(s for s in steps if s.name == "ownership_check")
            res_ok = run_ci.run_step(own_spec.name, own_spec.cmd, root, {})
            self.assertTrue(res_ok["ok"])
            self.assertIn("PASS: fixture ownership ok", res_ok["output_tail"])

            write_tree(
                root,
                {
                    "tools/cli/wp_status.py": (
                        "import sys\n"
                        "print('ERROR: orphan file', file=sys.stderr)\n"
                        "sys.exit(1)\n"
                    ),
                },
            )
            res_fail = run_ci.run_step(own_spec.name, own_spec.cmd, root, {})
            self.assertFalse(res_fail["ok"])
            self.assertEqual(res_fail["returncode"], 1)
            self.assertIn("orphan file", res_fail["output_tail"])

    def test_only_subset_modes_for_remote_ci(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            write_tree(
                root,
                {
                    "tests/test_door_parity.goose": "fn main() {}\n",
                    "tests/test_vitals_combat.goose": "fn main() {}\n",
                    "tools/cli/test_a.py": "",
                    "tools/codegen/test_b.py": "",
                    "tools/difftest/test_c.py": "",
                    "tools/oracle/test_d.py": "",
                },
            )
            recorded: list[tuple[str, list[str]]] = []

            def fake_run_step(name: str, cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 300) -> dict:
                recorded.append((name, cmd))
                return {
                    "name": name,
                    "ok": True,
                    "returncode": 0,
                    "duration_s": 0.01,
                    "output_tail": "",
                }

            with mock.patch.object(run_ci, "run_step", side_effect=fake_run_step):
                buf_run = io.StringIO()
                with contextlib.redirect_stdout(buf_run):
                    rc_run = run_ci.main(["--cwd", str(root), "--only-standalone-tests", "--json"])
                self.assertEqual(rc_run, 0)
                run_names = [s["name"] for s in json.loads(buf_run.getvalue())["steps"]]
                self.assertEqual(
                    run_names,
                    [
                        "goose_standalone:test_door_parity",
                        "goose_standalone:test_vitals_combat",
                    ],
                )
                self.assertEqual(recorded[0][1], ["goose", "run", "tests/test_door_parity.goose"])

                recorded.clear()
                buf_chk = io.StringIO()
                with contextlib.redirect_stdout(buf_chk):
                    rc_chk = run_ci.main(["--cwd", str(root), "--only-check-standalone-tests", "--json"])
                self.assertEqual(rc_chk, 0)
                chk_names = [s["name"] for s in json.loads(buf_chk.getvalue())["steps"]]
                self.assertEqual(
                    chk_names,
                    [
                        "goose_check_standalone:test_door_parity",
                        "goose_check_standalone:test_vitals_combat",
                    ],
                )
                self.assertEqual(recorded[0][1], ["goose", "check", "tests/test_door_parity.goose"])

                recorded.clear()
                buf_py = io.StringIO()
                with contextlib.redirect_stdout(buf_py):
                    rc_py = run_ci.main(["--cwd", str(root), "--only-py-tests", "--json"])
                self.assertEqual(rc_py, 0)
                py_names = [s["name"] for s in json.loads(buf_py.getvalue())["steps"]]
                self.assertEqual(
                    py_names,
                    [
                        "py_tests:tools/cli",
                        "py_tests:tools/codegen",
                        "py_tests:tools/difftest",
                        "py_tests:tools/oracle",
                    ],
                )

            # Empty directory must fail closed in subset mode.
            with tempfile.TemporaryDirectory() as empty_tmp:
                buf_empty = io.StringIO()
                with contextlib.redirect_stdout(buf_empty):
                    rc_empty = run_ci.main(["--cwd", empty_tmp, "--only-standalone-tests", "--json"])
                self.assertEqual(rc_empty, 1)
                self.assertFalse(json.loads(buf_empty.getvalue())["ok"])

    def test_all_repo_standalone_goose_tests_are_wired(self) -> None:
        repo_root = run_ci.ROOT
        tests_dir = repo_root / "tests"
        on_disk_standalone = sorted(
            p.relative_to(repo_root).as_posix()
            for p in tests_dir.glob("test_*.goose")
            if "\nfn main(" in ("\n" + p.read_text(encoding="utf-8", errors="ignore"))
        )
        wired = list(run_ci.STANDALONE_GOOSE_TESTS)
        self.assertEqual(wired, on_disk_standalone)

    def test_github_actions_ci_wires_d4_d5_and_preserves_seven_jobs(self) -> None:
        ci_yml = (run_ci.ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        for job_key in (
            "workflow-security-check:",
            "code-quality-architecture:",
            "static-typecheck:",
            "protocol-parity-check:",
            "build-and-test:",
        ):
            self.assertIn(job_key, ci_yml)
        self.assertIn("os: [ubuntu-latest, windows-latest, macos-latest]", ci_yml)
        self.assertIn("tools/cli/run_ci.py --only-py-tests", ci_yml)
        self.assertIn("tools/cli/run_ci.py --only-check-standalone-tests", ci_yml)
        self.assertIn("tools/cli/run_ci.py --only-standalone-tests", ci_yml)

    def test_run_step_native_fallback_on_posix_signal(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd, **_kwargs):
            calls.append(list(cmd))
            if len(calls) == 1:
                return mock.Mock(returncode=-11, stdout="", stderr="")
            if len(calls) == 2:
                return mock.Mock(returncode=0, stdout="built", stderr="")
            return mock.Mock(returncode=0, stdout="[PASS] native", stderr="")

        with mock.patch.object(run_ci.subprocess, "run", side_effect=fake_run):
            res = run_ci.run_step(
                "test_area03_worldgen",
                ["goose", "run", "tests/test_area03_worldgen.goose"],
                run_ci.ROOT,
                {},
            )
        self.assertTrue(res["ok"])
        self.assertEqual(res["returncode"], 0)
        self.assertEqual(len(calls), 3)
        self.assertEqual(calls[1][:2], ["goose", "build"])
        self.assertEqual(calls[1][-1], "tests/test_area03_worldgen.goose")

    def test_run_step_does_not_fallback_on_normal_failure(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd, **_kwargs):
            calls.append(list(cmd))
            return mock.Mock(returncode=1, stdout="ASSERT FAILED", stderr="")

        with mock.patch.object(run_ci.subprocess, "run", side_effect=fake_run):
            res = run_ci.run_step(
                "test_area10_player",
                ["goose", "run", "tests/test_area10_player.goose"],
                run_ci.ROOT,
                {},
            )
        self.assertFalse(res["ok"])
        self.assertEqual(res["returncode"], 1)
        self.assertEqual(len(calls), 1)

    def test_assemble_py_test_steps_includes_ipc_framing_fuzz_when_present(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            write_tree(
                root,
                {
                    "tools/difftest/test_ipc_framing_fuzz.py": "print('PASS')\n",
                },
            )
            steps = run_ci.assemble_py_test_steps(root, python_exe="python3")
            by_name = {s.name: s for s in steps}
            self.assertIn("py_ipc_framing_fuzz", by_name)
            self.assertEqual(
                by_name["py_ipc_framing_fuzz"].cmd,
                ["python3", str(root / "tools" / "difftest" / "test_ipc_framing_fuzz.py")],
            )

        # Real repository wires py_ipc_framing_fuzz in --only-py-tests.
        repo_steps = run_ci.assemble_py_test_steps(run_ci.ROOT, python_exe="python3")
        self.assertIn("py_ipc_framing_fuzz", [s.name for s in repo_steps])

    def test_check_compatibility_matrix_drift_pass_and_fail(self) -> None:
        # Real repository docs/COMPATIBILITY_MATRIX.md must pass cleanly.
        real_res = run_ci.check_compatibility_matrix_drift(run_ci.ROOT)
        self.assertTrue(real_res["checked"])
        self.assertTrue(real_res["ok"], f"Unexpected drift hits: {real_res['hits']}")

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            all_milestones = "\n".join(f"| **{m}** | ok |" for m in ("M0", "M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "M9", "M10"))
            write_tree(root, {"docs/COMPATIBILITY_MATRIX.md": all_milestones + "\n"})
            clean = run_ci.check_compatibility_matrix_drift(root)
            self.assertTrue(clean["ok"])

            # Legacy protocol drift must fail.
            write_tree(root, {"docs/COMPATIBILITY_MATRIX.md": all_milestones + "\nLegacy 1.26.50\n"})
            drifted = run_ci.check_compatibility_matrix_drift(root)
            self.assertFalse(drifted["ok"])
            self.assertEqual(len(drifted["hits"]), 1)

            # Missing milestone row must fail.
            write_tree(root, {"docs/COMPATIBILITY_MATRIX.md": "| **M0** | ok |\n"})
            missing = run_ci.check_compatibility_matrix_drift(root)
            self.assertFalse(missing["ok"])
            self.assertIn("missing milestone row **M9**", "\n".join(missing["hits"]))

    def test_check_test_registration_and_generated_provenance(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_tree(
                root,
                {
                    "tests/run_tests.goose": "import test_wired;\n",
                    "tests/test_wired.goose": "fn run_all() {}\n",
                    "tests/test_orphan.goose": "fn main() {}\n",
                    "src/native/data/lw_good.c": "/* Auto-generated by tools/codegen */\nint a = 1;\n",
                    "src/native/data/lw_bad_header.c": "/* Hand edited */\nint b = 2;\n",
                    "src/native/data/lw_bad_path.c": "/* Auto-generated from D:\\LocalRepo */\nint c = 3;\n",
                },
            )
            reg = run_ci.check_test_registration(root)
            self.assertFalse(reg["ok"])
            self.assertEqual(reg["checked_files"], 2)
            self.assertEqual(len(reg["hits"]), 1)
            self.assertIn("tests/test_orphan.goose", reg["hits"][0])

            prov = run_ci.check_generated_provenance(root)
            self.assertFalse(prov["ok"])
            self.assertEqual(prov["checked_files"], 3)
            self.assertEqual(len(prov["hits"]), 2)
            joined = "\n".join(prov["hits"])
            self.assertIn("lw_bad_header.c", joined)
            self.assertIn("lw_bad_path.c", joined)


if __name__ == "__main__":
    unittest.main(verbosity=2)
