#!/usr/bin/env python3
"""Compile and execute standalone C99 native cryptographic test & fuzz harnesses."""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
NATIVE_DIR = REPO_ROOT / "src" / "native"
TESTS_C_DIR = REPO_ROOT / "tests" / "c"

GOOSE_H_SHIM = """\
#ifndef GOOSE_H_TEST_SHIM
#define GOOSE_H_TEST_SHIM
#include <stddef.h>
typedef void *gs_rref;
void gs_bld_append(gs_rref out, const void *data, size_t len);
#endif
"""

CRYPTO_ALL_SOURCES = (
    "lw_crypto.c",
    "lw_crypto_asym.c",
    "lw_dtls_crypto.c",
    "lw_dtls_x509.c",
)

RSA_SOURCES = (
    "lw_crypto.c",
    "lw_crypto_asym.c",
)


def _find_c_compiler() -> str | None:
    for candidate in ("gcc", "clang"):
        found = shutil.which(candidate)
        if found:
            return found
    return None


class NativeCryptoTests(unittest.TestCase):
    compiler: str | None = None

    @classmethod
    def setUpClass(cls) -> None:
        cls.compiler = _find_c_compiler()
        if cls.compiler is None:
            ci_env = os.environ.get("CI", "").strip().lower()
            if ci_env and ci_env not in ("0", "false", "no"):
                raise AssertionError(
                    "No C99 compiler (gcc or clang) found on PATH in CI environment; "
                    "refusing to skip native C99 crypto harnesses."
                )
            raise unittest.SkipTest(
                "No C99 compiler (gcc or clang) found on PATH; skipping native C99 crypto harnesses."
            )

    def _compile_and_run(
        self,
        harness_name: str,
        native_sources: tuple[str, ...],
        timeout_sec: int = 120,
    ) -> subprocess.CompletedProcess[str]:
        assert self.compiler is not None
        harness_path = TESTS_C_DIR / harness_name
        self.assertTrue(harness_path.is_file(), f"Missing C test harness: {harness_path}")

        with tempfile.TemporaryDirectory(prefix="lw_crypto_native_") as tmp:
            tmp_dir = Path(tmp)
            (tmp_dir / "goose.h").write_text(GOOSE_H_SHIM, encoding="utf-8")
            exe_name = f"{harness_path.stem}.exe" if os.name == "nt" else harness_path.stem
            exe_path = tmp_dir / exe_name

            cmd = [
                self.compiler,
                "-std=c99",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-O2",
                f"-I{NATIVE_DIR}",
                f"-I{tmp_dir}",
                str(harness_path),
                *[str(NATIVE_DIR / src) for src in native_sources],
                "-o",
                str(exe_path),
            ]
            if os.name == "nt":
                cmd.append("-lbcrypt")

            build = subprocess.run(
                cmd,
                cwd=str(REPO_ROOT),
                capture_output=True,
                text=True,
                timeout=timeout_sec,
            )
            self.assertEqual(
                build.returncode,
                0,
                f"Compile failed for {harness_name} (rc={build.returncode}):\n"
                f"CMD: {' '.join(cmd)}\nSTDOUT:\n{build.stdout}\nSTDERR:\n{build.stderr}",
            )

            run = subprocess.run(
                [str(exe_path)],
                cwd=str(tmp_dir),
                capture_output=True,
                text=True,
                timeout=timeout_sec,
            )
            return run

    def test_lw_crypto_kat(self) -> None:
        res = self._compile_and_run("test_lw_crypto_kat.c", CRYPTO_ALL_SOURCES)
        self.assertEqual(
            res.returncode,
            0,
            f"test_lw_crypto_kat failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )
        self.assertIn("0 failed", res.stdout)

    def test_rsa_blinding(self) -> None:
        res = self._compile_and_run("test_rsa_blinding.c", RSA_SOURCES)
        self.assertEqual(
            res.returncode,
            0,
            f"test_rsa_blinding failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )
        self.assertIn("0 failed", res.stdout)

    def test_fuzz_crypto_parsers(self) -> None:
        res = self._compile_and_run("fuzz_crypto_parsers.c", CRYPTO_ALL_SOURCES)
        self.assertEqual(
            res.returncode,
            0,
            f"fuzz_crypto_parsers failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )


if __name__ == "__main__":
    unittest.main()
