#!/usr/bin/env python3
"""Compile and execute standalone C99 native cryptographic test & fuzz harnesses."""
from __future__ import annotations

import hashlib
import hmac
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
        extra_cflags: tuple[str, ...] = (),
        extra_libs: tuple[str, ...] = (),
        harness_override_src: str | None = None,
        stdin_bytes: bytes | None = None,
    ) -> subprocess.CompletedProcess[str]:
        assert self.compiler is not None
        if harness_override_src is None:
            harness_path = TESTS_C_DIR / harness_name
            self.assertTrue(harness_path.is_file(), f"Missing C test harness: {harness_path}")
        else:
            harness_path = Path(harness_name)

        with tempfile.TemporaryDirectory(prefix="lw_crypto_native_") as tmp:
            tmp_dir = Path(tmp)
            (tmp_dir / "goose.h").write_text(GOOSE_H_SHIM, encoding="utf-8")
            if harness_override_src is not None:
                harness_path = tmp_dir / harness_name
                harness_path.write_text(harness_override_src, encoding="utf-8")
            exe_name = f"{harness_path.stem}.exe" if os.name == "nt" else harness_path.stem
            exe_path = tmp_dir / exe_name

            cmd = [
                self.compiler,
                "-std=c99",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-O2",
                *extra_cflags,
                f"-I{NATIVE_DIR}",
                f"-I{tmp_dir}",
                str(harness_path),
                *[str(NATIVE_DIR / src) for src in native_sources],
                "-o",
                str(exe_path),
                *extra_libs,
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
                input=stdin_bytes.decode("utf-8") if stdin_bytes is not None else None,
                capture_output=True,
                text=True,
                timeout=timeout_sec,
            )
            return run

    def _supports_asan_ubsan(self) -> bool:
        assert self.compiler is not None
        with tempfile.TemporaryDirectory(prefix="lw_asan_probe_") as tmp:
            tmp_dir = Path(tmp)
            src = tmp_dir / "probe.c"
            exe = tmp_dir / ("probe.exe" if os.name == "nt" else "probe")
            src.write_text("int main(void) { return 0; }\n", encoding="utf-8")
            probe = subprocess.run(
                [self.compiler, "-std=c99", "-fsanitize=address,undefined", str(src), "-o", str(exe)],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if probe.returncode != 0:
                return False
            run = subprocess.run([str(exe)], capture_output=True, text=True, timeout=30)
            return run.returncode == 0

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

    def test_bench_crypto_timing(self) -> None:
        libs = () if os.name == "nt" else ("-lm",)
        res = self._compile_and_run(
            "bench_crypto_timing.c",
            ("lw_crypto.c", "lw_crypto_asym.c", "lw_dtls_crypto.c"),
            extra_libs=libs,
        )
        self.assertEqual(
            res.returncode,
            0,
            f"bench_crypto_timing failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )
        self.assertIn("[PASS] bench_crypto_timing completed", res.stdout)

    def test_python_hashlib_differential_kat(self) -> None:
        driver_src = """\
#include "goose.h"
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct { const uint8_t *data; int64_t len; } lw_csl_u8;
typedef struct { uint8_t buf[256]; size_t len; } tbuf;
void gs_bld_append(gs_rref out, const void *src, size_t n) {
    tbuf *b = (tbuf *)out;
    if (b->len + n <= sizeof(b->buf)) {
        memcpy(b->buf + b->len, src, n);
        b->len += n;
    }
}
extern void lw_md5(lw_csl_u8 data, gs_rref out);
extern void lw_sha1_hex(lw_csl_u8 data, gs_rref out);
extern void lw_sha256_raw(lw_csl_u8 data, gs_rref out);
extern void lw_sha384_raw(lw_csl_u8 data, gs_rref out);
extern void lw_hmac_sha256(lw_csl_u8 key, lw_csl_u8 data, gs_rref out);

static void print_hex(const uint8_t *p, size_t n) {
    for (size_t i = 0; i < n; i++) printf("%02x", p[i]);
}

int main(void) {
    static const int lens[] = {0, 1, 31, 32, 55, 56, 63, 64, 65, 111, 112, 127, 128, 129, 255, 1024};
    static const int klens[] = {0, 16, 64, 65, 100};
    uint8_t msg[1024];
    uint8_t key[100];
    for (int i = 0; i < 1024; i++) msg[i] = (uint8_t)((i * 37 + 13) & 0xFF);
    for (int i = 0; i < 100; i++) key[i] = (uint8_t)((i * 73 + 5) & 0xFF);

    for (size_t li = 0; li < sizeof(lens) / sizeof(lens[0]); li++) {
        int n = lens[li];
        lw_csl_u8 sl = { msg, n };
        tbuf b;

        b.len = 0; lw_md5(sl, &b);
        printf("MD5 %d ", n); print_hex(b.buf, b.len); printf("\\n");

        b.len = 0; lw_sha1_hex(sl, &b);
        printf("SHA1 %d %.*s\\n", n, (int)b.len, (const char *)b.buf);

        b.len = 0; lw_sha256_raw(sl, &b);
        printf("SHA256 %d ", n); print_hex(b.buf, b.len); printf("\\n");

        b.len = 0; lw_sha384_raw(sl, &b);
        printf("SHA384 %d ", n); print_hex(b.buf, b.len); printf("\\n");
    }
    for (size_t ki = 0; ki < sizeof(klens) / sizeof(klens[0]); ki++) {
        int kn = klens[ki];
        lw_csl_u8 ksl = { key, kn };
        for (size_t li = 0; li < sizeof(lens) / sizeof(lens[0]); li++) {
            int n = lens[li];
            lw_csl_u8 sl = { msg, n };
            tbuf b;
            b.len = 0; lw_hmac_sha256(ksl, sl, &b);
            printf("HMAC %d %d ", kn, n); print_hex(b.buf, b.len); printf("\\n");
        }
    }
    return 0;
}
"""
        res = self._compile_and_run(
            "diff_hashlib_kat.c",
            ("lw_crypto.c", "lw_dtls_crypto.c"),
            harness_override_src=driver_src,
        )
        self.assertEqual(
            res.returncode,
            0,
            f"diff_hashlib_kat failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )
        msg = bytes((i * 37 + 13) & 0xFF for i in range(1024))
        key = bytes((i * 73 + 5) & 0xFF for i in range(100))
        checked = 0
        for line in res.stdout.splitlines():
            parts = line.strip().split()
            if not parts:
                continue
            alg = parts[0]
            if alg == "MD5":
                n, got = int(parts[1]), parts[2]
                self.assertEqual(got, hashlib.md5(msg[:n]).hexdigest(), f"MD5 mismatch len={n}")
            elif alg == "SHA1":
                n, got = int(parts[1]), parts[2]
                self.assertEqual(got, hashlib.sha1(msg[:n]).hexdigest(), f"SHA1 mismatch len={n}")
            elif alg == "SHA256":
                n, got = int(parts[1]), parts[2]
                self.assertEqual(got, hashlib.sha256(msg[:n]).hexdigest(), f"SHA256 mismatch len={n}")
            elif alg == "SHA384":
                n, got = int(parts[1]), parts[2]
                self.assertEqual(got, hashlib.sha384(msg[:n]).hexdigest(), f"SHA384 mismatch len={n}")
            elif alg == "HMAC":
                kn, n, got = int(parts[1]), int(parts[2]), parts[3]
                exp = hmac.new(key[:kn], msg[:n], hashlib.sha256).hexdigest()
                self.assertEqual(got, exp, f"HMAC-SHA256 mismatch key_len={kn} len={n}")
            checked += 1
        self.assertEqual(checked, 16 * 4 + 5 * 16)

    def test_crypto_sanitizers_when_supported(self) -> None:
        if not self._supports_asan_ubsan():
            self.skipTest("Compiler does not support -fsanitize=address,undefined on this host")
        flags = ("-fno-omit-frame-pointer", "-fsanitize=address,undefined")
        for harness in ("test_lw_crypto_kat.c", "fuzz_crypto_parsers.c"):
            res = self._compile_and_run(harness, CRYPTO_ALL_SOURCES, extra_cflags=flags)
            self.assertEqual(
                res.returncode,
                0,
                f"ASan/UBSan failed for {harness} (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
            )


if __name__ == "__main__":
    unittest.main()
