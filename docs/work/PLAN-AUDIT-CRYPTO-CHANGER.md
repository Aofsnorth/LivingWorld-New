# Audit Rencana: `plan/Crypto-Changer.md` vs Kondisi Aktual Repositori

- **ID Dokumen:** `PLAN-AUDIT-CRYPTO-CHANGER`
- **Misi / Wave:** `LivingWorld-New Vanilla Parity (VP-WAVE-2)` — Squad `VP-W2-T03-PlanAudit` (`agent_4`)
- **Auditor:** Subagent **S22** (`S22-Audit-CryptoChanger`, read-only audit)
- **Tanggal Audit:** `2026-12-06` (`Asia/Jakarta`, UTC+7)
- **Branch / HEAD Commit:** `main` @ `3fee7e941a60ae4be3fcb2c3d3bb164863729e3b` (`3fee7e9`, `2026-12-06T18:18:05+07:00`, `docs(readme): sync wave 104i status`)
- **Status Working Tree Saat Audit:** `clean: false` (`staged: []`, `conflicted: []`). Seluruh file inti kripto native (`src/native/lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`, `lw_crypto_ct.h`, `lw_crypto_backend.h`) **tidak dimodifikasi** dari HEAD `3fee7e9`. File berdekatan yang sedang termodifikasi di working tree Wave 2 mencakup `.github/workflows/ci.yml`, `src/protocol/bedrock/nethernet/dtls_dispatch.goose`, `src/protocol/bedrock/nethernet/dtls_handshake.goose`, `src/native/lw_steel_bridge.c`, dan `src/native/lw_net_transport.c` (lihat catatan `PF08-04` di §9).
- **Dokumen Sumber Utama:** `plan/Crypto-Changer.md` (1.194 baris, 34.445 byte, hash `479bc61b`)
- **Mode Audit:** **Read-only ketat** (0 perintah build/kompilasi/test dijalankan).

---

## 1. Ringkasan Eksekutif & Verdict Penyelesaian

**Verdict Utama:** **`40.6%` selesai** berdasarkan bobot setara 8 fase migrasi `plan/Crypto-Changer.md` §8 (`Phase 0–7`), yang konsisten dengan **`41.9%`** pada checklist berbobot Strict Definition of Done §15 (**43 item**; hanya **`14.0%`** bila dihitung biner `DONE`-only) dan **`45.8%`** granular (**`50.0%`** diskrit) pada 6 temuan audit **`CRYPTO-01..06`**.

Secara substansi, pekerjaan kripto berhenti di **hardening parsial in-tree C99 + dokumentasi awal** (commit Wave 40 pada `2026-12-05`: `c0a55c8`, `06766fb`, `055f5f3`, `e454291`). **Migrasi library ke mbed TLS belum dimulai (`0%`)**, **`third_party/mbedtls/` tidak ada**, **kontrak header `src/native/lw_crypto_backend.h` tidak pernah di-`#include` di satu pun file `.c`**, **0 sanitizer (`ASan`/`UBSan`/`TSan`/`MSan`) dan 0 libFuzzer/AFL** di repositori maupun CI, serta temuan High **`PF08-03`** (branching berbasis eksponen rahasia pada RSA `bn_mod_exp` & `bn_mod_2n`) masih **OPEN** di `src/native/lw_crypto_asym.c`. Selain itu, pengecekan *production caller* mengungkap bahwa **enkripsi/auth Java online-mode (`rsa1024_*`, `aes128_cfb8_*`, `mc_server_hash`, `verify_mojang_has_joined`) dan enkripsi/MAC Bedrock (`aes256_ctr_xor*`, `bedrock_mac`, `build_bedrock_handshake_jwt`) memiliki 0 caller di `src/protocol/`** saat ini.

### Catatan Struktural Penting: Asal ID `CRYPTO-01..06`
`plan/Crypto-Changer.md` sendiri **tidak** mendefinisikan ID `CRYPTO-01..06`; dokumen tersebut disusun dalam **Bagian 1–17**, **Phase 0–7 (§8)**, **Testing (§9.1–9.5)**, **Performance (§10)**, **6 Dokumen (§12)**, **Validation Gate (§14)**, dan **43 item Strict DoD (§15)**. ID **`CRYPTO-01` sampai `CRYPTO-06`** berasal dari `docs/security/CRYPTOGRAPHIC_SECURITY_AUDIT.md` dan dilacak lintas dokumen di `docs/security/`. Laporan ini mengaudit **keduanya** secara penuh dan transparan.

---

## 2. Rumus & Breakdown Verdict % Selesai

Tiga rumus independen disajikan untuk mencegah ambiguitas bobot:

| Metodologi Penilaian | Rumus | Perhitungan Eksak | Hasil |
|---|---|---|---:|
| **A. `plan/Crypto-Changer.md` §8 (Phase 0–7) — Headline** | $\frac{1}{8}\sum_{p=0}^{7} \text{Skor}_p$ | $\frac{75 + 85 + 65 + 15 + 0 + 10 + 55 + 20}{8}$ | **`40.6%`** (`40.625%`) |
| **B. §15 Strict DoD Checklist (43 item, berbobot)** | $\frac{1.0 \cdot \text{DONE} + 0.5 \cdot \text{PARTIAL} + 0.0 \cdot (\text{MISSING}+\text{BLOCKED})}{43}$ | $\frac{6(1.0) + 24(0.5) + 13(0.0)}{43} = \frac{18.0}{43}$ | **`41.9%`** (`41.86%`) |
| **B2. §15 Strict DoD Checklist (biner ketat `DONE`-only)** | $\frac{\text{DONE}}{43}$ | $\frac{6}{43}$ | **`14.0%`** (`13.95%`) |
| **C. `CRYPTO-01..06` (granular berbasis bukti)** | $\frac{1}{6}\sum_{i=1}^{6} \text{Skor}_i$ | $\frac{10 + 90 + 35 + 60 + 30 + 50}{6} = \frac{275}{6}$ | **`45.8%`** (`45.83%`) |
| **C2. `CRYPTO-01..06` (diskrit standar: `1.0`/`0.5`/`0.0`)** | $\frac{\text{DONE} + 0.5\cdot\text{PARTIAL}}{6}$ | $\frac{1(1.0) + 4(0.5) + 1(0.0)}{6} = \frac{3.0}{6}$ | **`50.0%`** |

---

## 3. Audit `CRYPTO-01` sampai `CRYPTO-06`

| ID | Fokus Temuan | Status | Skor Granular | Bukti Kode & Dokumen | Commit Terkait |
|---|---|---|---:|---|---|
| **CRYPTO-01** | Kripto C99 in-tree custom vs library teraudit (`mbed TLS`) | **`MISSING`** | 10% | `third_party/` tidak ada; `.gitmodules` tidak ada; 0 file `*mbedtls*`; `src/lw.build` hanya kompilasi 4 file C99 in-tree (`ws2_32` / `m, pthread, dl`). `src/native/lw_crypto_backend.h` (135 LOC) ada namun **0 `#include`**. | `e454291` |
| **CRYPTO-02** | DTLS AES-GCM GHASH berbasis tabel -> *branchless* CT | **`DONE`** | 90% | `src/native/lw_dtls_crypto.c`: tabel `k_dtls_ghash_rem[16]` dihapus; `dtls_ghash_ctx` menjadi `{ uint64_t hh; uint64_t hl; }` (16B); `dtls_ghash_mul` memakai perkalian GF($2^{128}$) bit-serial 128 langkah (NIST SP 800-38D §6.3) dengan mask `0ULL - bit` dan `0ULL - lsb` & `0xE100000000000000ULL`. Minus 10%: belum ada audit assembly (dilacak di `CRYPTO-05`). | `06766fb` |
| **CRYPTO-03** | Duplikasi primitif kriptografi native | **`PARTIAL`** | 35% | `lw_dtls_x509.c` sudah dideduplikasi (783 -> 160 LOC, memanggil `lw_p384_sign_es384_raw` di `L138`; deklarasi mati `extern void lw_sha384_bytes` tersisa di `L21`). **Masih duplikat:** SHA-256 ada **3 salinan** (`lw_crypto.c`, `lw_dtls_crypto.c`, `lw_net_transport.c:1039–1080+`); AES-128 & CT S-box ada **2 salinan** (`lw_crypto.c` vs `lw_dtls_crypto.c`). | `06766fb`, `9e59594` |
| **CRYPTO-04** | Verifikasi rantai JWT ES384 Bedrock & *root SPKI pinning* Mojang | **`PARTIAL`** | 60% | `src/protocol/bedrock/handshake.goose:97,203` memanggil `verify_bedrock_login_auth_es384_with_root(conn_req, MOJANG_ROOT_SPKI_B64)` saat `!s.auth_disabled` (fail-closed). **Gap:** `check_jwt_time_claims` meloloskan JWT tanpa `nbf`/`exp`; `verify_bedrock_certificate_chain_es384` di `src/core/auth/bedrock.goose` mengizinkan bypass saat `trusted_root_spki_b64.len == 0` jika dipanggil langsung; OIDC `Token` (Protocol 2225, `parse_oidc_token_jwt`) hanya validasi struktural (`validate_jwt_sig_encoding` mengembalikan `true` saat `sig_part.len == 0`); `parse_bedrock_login_payload_with_cape` mengabaikan nilai balik `parse_bedrock_client_data_jwt`; default `config/config.yml:72` adalah `authDisabled: true`. | `8197037`, `c0a55c8` |
| **CRYPTO-05** | Sanitizers, libFuzzer, KATs, timing `dudect`, & audit assembly | **`PARTIAL`** | 30% | **Ada & di CI Ubuntu:** `test_lw_crypto_kat.c` (977 LOC), `test_rsa_blinding.c` (284 LOC), `fuzz_crypto_parsers.c` (331 LOC, mutasi deterministik 144 iterasi) via `tools/cli/test_crypto_native.py` (dengan silent `SkipTest` bila GCC/Clang absen). **Ada tapi TIDAK di CI:** `bench_crypto_timing.c` (472 LOC). **Nihil (`0%`):** `-fsanitize=address,undefined` / TSan / MSan, libFuzzer (`LLVMFuzzerTestOneInput`) / AFL, differential tests vs OpenSSL/`cryptography`, audit assembly. | `06766fb`, `055f5f3` |
| **CRYPTO-06** | Hardening RSA-1024 legacy (Java online-mode) | **`PARTIAL`** | 50% | RSA blinding ($c' = c \cdot r^{65537} \bmod n$, $m = m' \cdot r^{-1} \bmod n$) dan PKCS#1 v1.5 unpadding *branchless* (`lw_ct_select_u32`) ada di `lw_crypto_asym.c:1160–1361`. **Digugurkan oleh `PF08-03`:** `bn_mod_exp` (`L195–220`) & `bn_mod_2n` (`L883–898`) masih bercabang rahasia pada `dp`, `dq`, `pm2`, `qm2`, plus loop `while` CRT (`L1264, L1284`). Selain itu `bn_is_probable_prime` (`L938`) hanya memakai **8 basis Miller-Rabin tetap** `{2,3,5,7,11,13,17,19}` (0 witness acak, **0 `lw_secure_zero`**), `lw_rsa1024_pkcs1_decrypt` tidak memvalidasi `p > 2 && q > 2` (risiko underflow `p - 2`), dan tidak ada caller di Java handshake. | `06766fb` |

---

## 4. Audit `plan/Crypto-Changer.md` Phase 0–7 (§8) & Validation Gate (§14)

| Fase / Gate | Baris Plan | Status | Skor | Ringkasan Bukti & Gap |
|---|---|---|---:|---|
| **Phase 0 — Baseline** | `L608` | **`PARTIAL`** | 75% | Baseline source & inventaris dibuat di `c0a55c8`, namun tanpa baseline benchmark terukur, tanpa bukti oracle, dan inventaris kini tertinggal dari Wave 40. |
| **Phase 1 — Security audit** | `L622` | **`PARTIAL`** | 85% | 6 dokumen §12 lengkap (bukan stub) dengan 6 temuan `CRYPTO-01..06`. Terlewat saat audit awal: `PF08-03` (`bn_mod_exp`/`bn_mod_2n`), SHA-256 ke-3 (`lw_net_transport.c:1080`), dan drift antar-dokumen. |
| **Phase 2 — Backend selection** | `L643` | **`PARTIAL`** | 65% | Memilih **mbed TLS 3.x (Apache-2.0)** dan jujur menandai identitas **Sorin** belum terverifikasi (tidak mengarang API, patuh §5/§17). **Gap:** **0 tautan sumber** (melanggar §5.1) & **0 PoC benchmark**. |
| **Phase 3 — Adapter implementation** | `L663` | **`DIVERGED`** | 15% | Plan menyebut `lw_crypto_backend.c` (`L469`) & adaptor backend penuh. Repo hanya membuat `src/native/lw_crypto_backend.h` (135 LOC) yang **tidak di-`#include` di mana pun** (`0` file). `lw_crypto_mbedtls.c`, `lw_mbedtls_config.h`, dan hook allocator `mbedtls_platform_set_calloc_free` tidak ada. |
| **Phase 4 — Incremental migration** | `L680` | **`MISSING`** | 0% | 0 dari seluruh primitif (SHA, AES-CFB8/CTR/GCM, HMAC, TLS PRF, P-384, RSA-1024, X.509) dimigrasikan ke mbed TLS. |
| **Phase 5 — Remove unsafe legacy implementations** | `L711` | **`MISSING`** | 10% | Hanya duplikasi P-384/SHA-384 di `lw_dtls_x509.c` dihapus (783 -> 160 LOC). Seluruh implementasi C99 hand-rolled tetap aktif di `src/lw.build`. |
| **Phase 6 — Security hardening** | `L731` | **`PARTIAL`** | 55% | CT GHASH, CT P-384, CT AES S-box, RSA blinding + branchless unpad, 217 call `lw_secure_zero`, Bedrock ES384 root pinning. Masih terbuka: `PF08-03`, `PF08-07`, `PF08-08`, `PF08-10`, `PF08-12`, 8 basis Miller-Rabin. |
| **Phase 7 — Full validation** | `L747` | **`PARTIAL`** | 20% | KAT/blinding/mutasi deterministik jalan di Ubuntu CI; sanitizer, libFuzzer, differential testing, timing CI, inspeksi ASM, benchmark ±5%, dan oracle live semuanya **absent**. |
| **§14 Mandatory Validation Gate** | `L1027` | **`BLOCKED` / `MISSING`** | — | Syarat *"No obsolete cryptographic implementation remains in production"*, sanitizer builds, security tests, dan interoperabilitas 2 edisi terenkripsi **belum terpenuhi**. (Tidak dieksekusi dalam audit read-only ini.) |

---

## 5. Audit `docs/security/` (9 File) & Kontradiksi Lintas-Dokumen

Seluruh **6 deliverable dokumentasi §12** ada dan berisi konten penuh (bukan stub), ditambah 3 dokumen tata kelola lain (`DEPENDENCY_AUDIT.md`, `SECURITY_POLICY.md`, `THREAT_MODEL.md`). Namun keenam dokumen §12 masih membekukan snapshot **`af2406a` (`2026-12-05`)** dan mengandung **ketidaksinkronan serius serta 1 klaim CI palsu**:

| File (`docs/security/`) | Baris / Byte | Wajib §12? | Status | Temuan Staleness / Kontradiksi |
|---|---:|---|---|---|
| `CRYPTOGRAPHY_INVENTORY.md` | 45 / 8.483 B | Ya | **`PARTIAL` (Stale)** | Memakai LOC pra-Wave-40 (`~3.683` vs aktual `3.257` / `3.392` incl. header): `lw_dtls_x509.c` dicatat `783` (aktual `160`), `lw_crypto_asym.c` `1.155` (aktual `1.364`), `lw_dtls_crypto.c` `834` (aktual `820`), `lw_crypto.c` `691` (aktual `692`), `lw_crypto_ct.h` `220` (aktual `221`), `bedrock.goose` `490` (aktual `665`), `crypto.goose` `239` (aktual `298`), `dtls_crypto.goose` `19` (aktual `20`). Mengklaim `lw_dtls_x509.c` masih menduplikasi SHA-384/P-384 dan memiliki **68** `lw_secure_zero` (aktual: **0**). Tidak mencantumkan `lw_crypto_backend.h`. |
| `CRYPTOGRAPHIC_SECURITY_AUDIT.md` | 30 / 8.667 B | Ya | **`PARTIAL` (Stale)** | Mendefinisikan `CRYPTO-01..06` dan mencatat `157` assertion KAT. Tidak mendeteksi `PF08-03` (`bn_mod_exp`/`bn_mod_2n`) maupun SHA-256 ke-3 di `lw_net_transport.c:1080`. |
| `CRYPTOGRAPHIC_BACKEND_DECISION.md` | 63 / 8.643 B | Ya | **`PARTIAL`** | Merekomendasikan mbed TLS (Apache-2.0) & tidak mengarang Sorin. **Gap:** **0 tautan sumber** (melanggar §5.1), 0 PoC benchmark, masih mencantumkan `~3.683 LOC`. |
| `CRYPTOGRAPHIC_ARCHITECTURE.md` | 62 / 6.026 B | Ya | **`PARTIAL` (Stale)** | §5 (`L57–61`) masih menyebut `CRYPTO-02` (GHASH tabel) & deduplikasi `lw_dtls_x509.c` sebagai *"planned next"*, padahal sudah selesai di `06766fb`. Tidak mencantumkan `lw_crypto_backend.h`. |
| `CRYPTOGRAPHIC_TESTING.md` | 43 / 7.048 B | Ya | **`DIVERGED` (Klaim Palsu)** | **Baris 14 mengklaim secara keliru** bahwa `tools/cli/test_crypto_native.py` mengompilasi & menjalankan `bench_crypto_timing.c` — padahal script aktual (142 LOC) **hanya** menjalankan `test_lw_crypto_kat.c` (`L113`), `test_rsa_blinding.c` (`L122`), dan `fuzz_crypto_parsers.c` (`L131`). Kontradiksi internal: §1 menyebut `fuzz_crypto_parsers.c`, sementara §3 (`L34`) menandai fuzzing `NOT IMPLEMENTED`, dan §4 (`L42`) masih menganggap `CRYPTO-02` belum selesai. |
| `CRYPTOGRAPHIC_THREAT_MODEL.md` | 51 / 6.653 B | Ya | **`PARTIAL` (Stale)** | §5 (`L45–50`) masih menandai `CRYPTO-02` (tabel GHASH `k_dtls_ghash_rem[16]`), `CRYPTO-03` (duplikasi P-384/SHA-384), dan `CRYPTO-04` (parsing struktural saja) sebagai OPEN. |
| `DEPENDENCY_AUDIT.md` | 28 / 2.526 B | Tambahan | **`PARTIAL` (Stale)** | Bertanggal `2026-12-03` (`2d33fde`), mencatat gap provenance `steel_bridge.dll`. |
| `THREAT_MODEL.md` | — | Tambahan | **`PARTIAL` (Stale)** | `L47` masih mengklaim `127` assertion di `test_lw_crypto_kat.c` (tidak sinkron dengan `157` assertion Wave 40 di `CRYPTOGRAPHIC_SECURITY_AUDIT.md`). |
| `SECURITY_POLICY.md` | — | Tambahan | Ada | Kebijakan keamanan umum repositori. |

---

## 6. Audit `src/native/lw_crypto_backend.h`, LOC Aktual & `lw_secure_zero`

### A. Status `src/native/lw_crypto_backend.h` (135 LOC, hash `de4c16b1`)
- **Macro seleksi:** `LW_CRYPTO_BACKEND_MBEDTLS` (default `0`), `LW_CRYPTO_BACKEND_IN_TREE` (default `1`), guard `#error` saling eksklusif (`L41–46`), `LW_CRYPTO_BACKEND_NAME` (`"in-tree-c99"` / `"mbedtls"`), 13 macro kapabilitas `LW_CRYPTO_CAP_*` + `LW_CRYPTO_CAP_ALL_REQUIRED`.
- **Prototipe:** Mendeklarasikan **26** `extern` C function (9 dari `lw_crypto.c`, 6 dari `lw_dtls_crypto.c`, 10 dari `lw_crypto_asym.c`, 1 dari `lw_dtls_x509.c`).
- **Temuan Kritis — *Orphan Header* (`0` `#include`):** Hasil `grep("lw_crypto_backend")` pada 1.344 file mengembalikan 30 match — **tidak ada satu pun `#include "lw_crypto_backend.h"`** di seluruh repo (`lw_crypto.c`, `lw_crypto_asym.c`, `lw_dtls_crypto.c`, `lw_dtls_x509.c`, maupun 4 harness `tests/c/*.c` semuanya mendeklarasikan ulang `lw_csl_u8` dan prototipe `extern` secara manual). Artinya, *signature drift* antara header dan implementasi **tidak pernah dicek kompiler**.
- **Simbol FFI Goose yang tidak tercakup di `lw_crypto_backend.h`:**
  - Dari `src/core/auth/crypto.goose`: `lw_md5`, `lw_base64url_decode`, `lw_base64url_encode`, `lw_base64_std_encode` (4 simbol).
  - Dari `src/core/auth/dtls_crypto.goose`: `lw_random_bytes`, `lw_p384_raw_to_der_sig`, plus checksum non-kripto `lw_crc32c`, `lw_crc32c_sctp_packet` (4 simbol).
  - Dari `src/core/net.goose:89`: `lw_sha256_hex` (`src/native/lw_net_transport.c:1080`, salinan SHA-256 ke-3).
  - Tidak ada API lifecycle (`lw_crypto_init()` / `lw_crypto_cleanup()`) maupun hook allocator (`mbedtls_platform_set_calloc_free`) untuk mbed TLS.
- Juga belum terdaftar di `docs/OWNERSHIP.md` (dicatat di `docs/work/VP-F10.md:47`).

### B. Inventaris Native C99 & Call Site `lw_secure_zero(` (Terverifikasi `grep`, `truncated: false`)

| File | LOC Aktual | LOC di Inventory (Stale) | Jumlah `lw_secure_zero(` | Catatan |
|---|---:|---:|---:|---|
| `src/native/lw_crypto_ct.h` | 221 | 220 | 3 (+1 definisi di `L32`) | Helper CT & OS CSPRNG (`hash 62500098`) |
| `src/native/lw_crypto_backend.h` | 135 | *tidak dicatat* | 0 | **0 `#include`** (`hash de4c16b1`) |
| `src/native/lw_crypto.c` | 692 | 691 | 35 | MD5, SHA-1/256/384, AES-CFB8/CTR, Bedrock MAC, Base64 (`hash d88b9d0a`) |
| `src/native/lw_crypto_asym.c` | 1.364 | 1.155 | 141 | P-384 & RSA-1024; **0 call** di `bn_is_probable_prime` (`L938–985`) (`hash 235e68a7`) |
| `src/native/lw_dtls_crypto.c` | 820 | 834 | 38 | Duplikasi SHA-256 & AES-128 + CT GHASH + GCM + PRF (`hash dca47176`) |
| `src/native/lw_dtls_x509.c` | 160 | **783** | **0** (inventory: **68**) | Sudah dideduplikasi ke `lw_p384_sign_es384_raw` (`hash 332b0783`) |
| **Total Kripto Native (6 file)** | **3.392** (`3.257` tanpa backend.h) | **3.683** | **217 call (+1 def = 218 match)** | — |
| `src/native/lw_net_transport.c` (SHA-256 ke-3) | *bagian `L1039–1080+`* | *tidak dicatat* | **0** | `k_sha256[64]`, `lw_sha256_block`, `lw_sha256_hex` (`hash 7b4bc891`) |

**Wrapper Goose:** `src/core/auth/crypto.goose` = **298** LOC (stale: 239), `src/core/auth/dtls_crypto.goose` = **20** LOC (stale: 19), `src/core/auth/bedrock.goose` = **665** LOC (stale: 490) — total **983** LOC (stale: 748, selisih **+235 LOC**).

---

## 7. Status `third_party/mbedtls` & Konfigurasi Build

- **`third_party/`:** **TIDAK ADA** (`list_files` mengembalikan error `File or directory does not exist: third_party`).
- **`.gitmodules`:** **TIDAK ADA** (`stat_file` -> `exists: false`).
- **File `*mbedtls*` di seluruh repo:** **0 file** (`glob("**/*mbedtls*")`). Tidak ada `lw_crypto_mbedtls.c` maupun `lw_mbedtls_config.h`.
- **`src/lw.build` (19 baris):** Hanya mendaftarkan `native/lw_crypto.c`, `native/lw_crypto_asym.c`, `native/lw_dtls_crypto.c`, `native/lw_dtls_x509.c` (plus modul net/png/steel/ext/data). Link library sistem hanya `c_libs_windows = ["ws2_32"]` dan `c_libs_linux = ["m", "pthread", "dl"]`. **0 library kripto eksternal.**
- **`THIRD_PARTY_NOTICES.md:13`:** Secara eksplisit mengonfirmasi: *"mbedTLS is not currently vendored."*

---

## 8. Pemeriksaan *Production Callers* & Konfigurasi Default

Pencarian `grep` di seluruh `src/` (461 file, `truncated: false`) mengungkap jurang besar antara primitif yang tersedia dan yang benar-benar terpasang di protokol:

| Jalur Protokol | Primitif Terkait | Status Caller di `src/protocol/` | Konfigurasi Default (`config/config.yml`) |
|---|---|---|---|
| **Java 26.3 Online-Mode Auth** | `rsa1024_keygen`, `rsa1024_pkcs1_decrypt`, `rsa1024_pkcs1_encrypt`, `mc_server_hash`, `verify_mojang_has_joined` | **`0` caller** (`SB_LOGIN_HELLO` di `src/protocol/java/handshake.goose` langsung ke kompresi opsional & `CB_LOGIN_FINISHED`) | `java.onlineMode: false` (`L57`) |
| **Java 26.3 Stream Encryption** | `aes128_cfb8_crypt`, `aes128_cfb8_encrypt`, `aes128_cfb8_decrypt` | **`0` caller** di `src/protocol/java/` | `java.onlineMode: false` (`L57`) |
| **Bedrock 26.66 Encryption & MAC** | `aes256_ctr_xor`, `aes256_ctr_xor_at`, `bedrock_mac`, `build_bedrock_handshake_jwt` | **`0` caller** di `src/protocol/bedrock/` | `bedrock.authDisabled: true` (`L72`) |
| **Bedrock 26.66 Chain Auth (ES384)** | `verify_bedrock_login_auth_es384_with_root` -> `p384_verify_es384` | **Aktif** di `src/protocol/bedrock/handshake.goose:203` saat `!s.auth_disabled` (OIDC `Token` 2225 belum diverifikasi tanda tangan) | `bedrock.authDisabled: true` (`L72`) |
| **NetherNet Signaling & DTLS 1.2** | `p384_self_signed_cert_der`, `p384_sign_es384`, `p384_raw_to_der_sig`, `hmac_sha256`, `tls12_prf_sha256`, `aes128_gcm_encrypt/decrypt` | **Aktif** di `signaling.goose:63,161,179`, `dtls_handshake.goose:50,68,392,398`, `dtls_dispatch.goose:111,131`, `dtls.goose:291,341,353,358,367` | Aktif untuk NetherNet |
| **Resource Pack / Skinbridge Hash** | `net::sha256_hex` -> `lw_sha256_hex` (`lw_net_transport.c:1080`) | **Aktif** di `resourcepack/registry.goose:223`, `skinbridge/cache.goose:75`, `skinbridge/mineskin.goose:322,384` (memakai SHA-256 duplikat ke-3!) | Aktif |

---

## 9. Audit KATs, Fuzzing, Timing, Sanitizers & Integrasi CI

### A. Matriks Harness di `tests/c/`

| File | LOC | Cakupan Aktual | Terintegrasi di `test_crypto_native.py`? | Gap terhadap `plan/Crypto-Changer.md` §9 |
|---|---:|---|---|---|
| `tests/c/test_lw_crypto_kat.c` | 977 | `lw_crypto_ct.h`, SHA-1 (+ MC signed-hex), SHA-256 (+ Bedrock MAC), SHA-384, AES-128-CFB8 (SP 800-38A F.3.13/14), AES-256-CTR (+ offset 17, F.5.5/6), AES-128-GCM (SP 800-38D TC1–TC4, GMAC, >1536B, trailing-`0x00`, `0xE1` edge, tamper), DTLS 1.2 record, HMAC-SHA256 (RFC 4231 TC1–TC2), TLS 1.2 PRF (RFC 5246), P-384 ECDH (96/97/120B SPKI + off-curve/zero/`d==n`), P-384 ES384, X.509 v3 DER roundtrip. | **Ya** (`L113`) | Tidak ada RFC 4231 TC3–TC7 (long-key HMAC), tidak ada Wycheproof, tidak ada RSA KAT di file ini (di `test_rsa_blinding.c`), tidak ada X25519/Ed25519/RSA-OAEP (memang tidak dipakai protokol Minecraft), tidak ada differential test vs OpenSSL/`cryptography`. |
| `tests/c/test_rsa_blinding.c` | 284 | Roundtrip (0/1/16/32/117B), 16 dekripsi blinded berulang, prefix Bleichenbacher rusak (`00 01`, `01 02`), PS pendek (7B), separator hilang, ciphertext `0`/`c==n`/`0xFF`. | **Ya** (`L122`) | Hanya pengujian fungsional/error-code; tidak menguji kebocoran timing `dp`/`dq` (`PF08-03`). |
| `tests/c/fuzz_crypto_parsers.c` | 331 | Harness mutasi deterministik `xorshift64` (seed `0x5A17F00D2666263ULL`): **144 iterasi total** (64 GCM/DTLS, 24 P-384, 24 RSA ct, 16 RSA priv, 16 X.509). | **Ya** (`L131`) | **BUKAN** coverage-guided libFuzzer (`LLVMFuzzerTestOneInput`) atau AFL. Tidak mencakup JWT, Base64URL, SHA, AES-CFB8/CTR, atau SPKI-to-pub. |
| `tests/c/bench_crypto_timing.c` | 472 | Welch's t-test gaya `dudect` (`|t| < 4.5`). | **TIDAK** (bertentangan dengan klaim `CRYPTOGRAPHIC_TESTING.md:14`!) | (1) Tidak jalan di CI; (2) sampel terlalu kecil (**80** total / ~40 per kelas untuk P-384 & RSA-1024; 4.000 untuk GHASH); (3) **selalu exit `0`** (hanya mencetak `[NOISY/WARN]` jika `|t| >= 4.5`); (4) kelas RSA membandingkan ciphertext valid vs bad-padding pada **kunci yang sama**, sehingga **buta terhadap `PF08-03`**. |

### B. Sanitizers & CI Pipeline
Hasil `grep("fsanitize|LLVMFuzzerTestOneInput|libFuzzer|AFL_|AddressSanitizer|ThreadSanitizer|MSan|UBSan", include_hidden=true)` pada **17.987 file**: **20 match, 100% berupa teks dokumentasi** (plus 1 false positive nama string JSON `ContainersDontDropItemsAnymore`).
- **`tools/cli/test_crypto_native.py` (142 LOC):** Mengompilasi dengan `-std=c99 -Wall -Wextra -Werror -O2` — **tanpa** `-fsanitize=address,undefined`, tanpa TSan, tanpa MSan. Selain itu melakukan silent `SkipTest` bila `gcc` maupun `clang` tidak ditemukan di `PATH`.
- **`.github/workflows/ci.yml`:** `--only-py-tests` hanya berjalan di `ubuntu-latest` (tidak ada matriks Windows MSVC/MinGW maupun macOS Clang untuk native C99 crypto test).

---

## 10. Penelusuran `PF08-03` & Temuan Terkait `VP-PF08`

`grep("PF08-03")` di seluruh repo mengembalikan **3 match** di 2 file: `docs/work/VP-PF08.md` (`L15, L47`) dan `docs/work/VP-WAVE-2-ROSTER.md` (`L53`).

- **Status `PF08-03`:** **OPEN / BELUM DIPERBAIKI** (baik di HEAD `3fee7e9` maupun working tree; `src/native/lw_crypto_asym.c` hash `235e68a7` terverifikasi langsung).
- **Severity:** **High** (melanggar `src/native/AGENTS.md` §1.3 *"Zero secret-dependent branches"* dan langsung menggugurkan klaim constant-time pada **`CRYPTO-06`**).
- **Penugasan Wave 2:** Subagent **S13** (`docs/work/VP-WAVE-2-ROSTER.md:53`).
- **Bukti Eksak di `src/native/lw_crypto_asym.c`:**
  - `bn_mod_exp` (`L195`): loop `while (bn_cmp(b_red, m, n) >= 0) bn_sub(b_red, b_red, m, n);` (`L206`), loop skip leading-zero `top_limb`/`top_bit`, dan cabang bit eksponen rahasia `if ((exp[i] >> b) & 1u)` (`L220`).
  - `bn_mod_2n` (`L883`): cabang `if (top || bn_cmp(r, m, n) >= 0) { bn_sub(r, r, m, n); }` (`L893`).
  - **Call site rahasia:** `lw_rsa1024_keygen` (`L1078` memakai `pm2` = $p-2$) dan `lw_rsa1024_pkcs1_decrypt` (`L1238–1239`, `L1257–1260` memakai `dp`/`dq`, `L1264` loop `while` pada `m2_mod_p`, `L1268`, `L1280–1281` memakai `pm2`/`qm2`, `L1284` loop `while` pada `rq_inv_mod_p`, `L1287`).
- **Relasi dengan `plan/Crypto-Changer.md`:** Menyerang langsung §4.1 (*Constant-time execution*), §4.4 (*RSA*), dan §15 DoD #3–4. Akan terselesaikan sementara oleh fix S13 (Montgomery ladder / CT conditional subtract) dan terselesaikan permanen setelah migrasi `CRYPTO-01` ke mbed TLS 3.x.

### Temuan Kripto Terkait di `docs/work/VP-PF08.md`
| ID | Severity | Lokasi & Ringkasan | Status Terverifikasi |
|---|---|---|---|
| **PF08-04** | High | `src/native/lw_net_transport.c`: stack underflow `lw_sha256_hex` jika `data.len < 0` | **Guard sudah muncul di working tree** (`L1081`: `if (data.len < 0 \|\| (data.len > 0 && !data.data)) return;`, hash `7b4bc891`, bergeser dari `L1067` ke `L1080` akibat edit paralel Wave 2). Namun **duplikasi SHA-256 ke-3 tetap ada** & 0 `lw_secure_zero`. |
| **PF08-07** | Medium | `src/core/auth/bedrock.goose`: `nbf`/`exp` opsional, empty-root bypass saat dipanggil langsung, OIDC `Token` tanpa verifikasi tanda tangan | **OPEN** (terkait langsung `CRYPTO-04`). |
| **PF08-08** | Medium | `src/native/lw_dtls_crypto.c:30–40, 723–741`: `void lw_random_bytes` silent-fail/clamp & batas `aad.len` GCM (`(1LL<<61)-1`) tidak dicek | **OPEN**. |
| **PF08-10** | Low | `lw_base64url_decode` terlalu permisif terhadap karakter/padding ilegal | **OPEN**. |
| **PF08-12** | Low | Masa berlaku X.509 self-signed statis `2025–2035` & `pub96` tidak dicek on-curve | **OPEN**. |

---

## 11. Audit Checklist Strict Definition of Done (`plan/Crypto-Changer.md` §15 — 43 Item)

*Klasifikasi: `DONE` = 1.0, `PARTIAL` = 0.5, `MISSING`/`BLOCKED` = 0.0.*

| Kategori (§15) | Total Item | `DONE` | `PARTIAL` | `MISSING`/`BLOCKED` | Poin | % Kategori |
|---|---:|---:|---:|---:|---:|---:|
| Security (`L1061`) | 12 | 2 | 9 | 1 | 6.5 / 12 | 54.2% |
| Library migration (`L1076`) | 9 | 3 | 3 | 3 | 4.5 / 9 | 50.0% |
| Protocol compatibility (`L1088`) | 9 | 0 | 5 | 4 | 2.5 / 9 | 27.8% |
| Testing (`L1100`) | 6 | 0 | 3 | 3 | 1.5 / 6 | 25.0% |
| Performance & architecture (`L1109`) | 7 | 1 | 4 | 2 | 3.0 / 7 | 42.9% |
| **Total** | **43** | **6** | **24** | **13** | **18.0 / 43** | **41.9%** |

<details>
<summary>Rincian 43 item §15 Strict DoD</summary>

**Security (12):**
1. Call sites inventoried — `PARTIAL` (stale; minus `lw_crypto_backend.h` & `lw_sha256_hex`)
2. Every primitive audited — `PARTIAL` (`PF08-03` & `lw_sha256_hex` terlewat)
3. All Critical/High remediated/mitigated — `MISSING` (`CRYPTO-01`, `PF08-03` OPEN)
4. Secret-dependent execution addressed — `PARTIAL` (GHASH/P-384 CT, RSA `PF08-03` OPEN)
5. CSPRNG uses platform entropy — `PARTIAL` (`lw_random_bytes` silent-fail `PF08-08`)
6. Key/secret lifecycle documented — `DONE`
7. Secure zeroization implemented — `PARTIAL` (217 call; absen di `bn_is_probable_prime` & `lw_net_transport.c`)
8. Init thread-safe — `PARTIAL` (`lw_call_once` ada, 0 uji TSan)
9. JWT/cert signatures validated — `PARTIAL` (ES384 ada; OIDC `Token` 2225 tanpa sig verify, `PF08-07`)
10. No unauthenticated plaintext exposed — `PARTIAL` (GCM cek tag; belum ada uji sanitizer/oracle)
11. No secret material logged — `DONE`
12. No undocumented weak fallback — `PARTIAL` (`lw_random_bytes` silent-fail & empty sig OIDC)

**Library migration (9):**
13. Sorin evaluated — `PARTIAL` (jujur ambigu, tanpa tautan sumber §5.1)
14. Alternative backends compared — `PARTIAL` (tanpa tautan sumber & PoC benchmark)
15. Chosen backend justified — `DONE` (mbed TLS Apache-2.0)
16. Licensing compatible — `DONE` (Apache-2.0)
17. Cross-platform integration works — `MISSING` (`third_party/mbedtls` absen)
18. Memory constraints preserved — `PARTIAL` (C99 in-tree zero-heap; hook allocator mbed TLS belum ada)
19. Production uses selected backend — `MISSING` (0 primitif)
20. Unnecessary custom code removed — `MISSING` (3x SHA-256, 2x AES-128, semua hand-rolled aktif)
21. Duplicated P-384 eliminated — `DONE` (`lw_dtls_x509.c` 783 -> 160 LOC)

**Protocol compatibility (9):**
22. Java 26.3 online-mode auth — `MISSING` (0 caller di `src/protocol/java/`)
23. Java encrypted connections — `MISSING` (0 caller `aes128_cfb8_*`)
24. Bedrock 26.66 auth — `PARTIAL` (ES384 ada, OIDC tanpa sig verify, `authDisabled: true`)
25. Bedrock encryption & MAC — `MISSING` (0 caller `aes256_ctr_xor*`/`bedrock_mac`)
26. NetherNet signaling — `PARTIAL` (aktif di `signaling.goose`, belum ada uji oracle BDS)
27. DTLS 1.2 handshake — `PARTIAL` (aktif di `dtls_handshake.goose`/`dtls_dispatch.goose`, tanpa oracle)
28. DTLS encrypted records — `PARTIAL` (aktif di `dtls.goose` + KAT, tanpa oracle/differential)
29. Invalid crypto inputs rejected — `PARTIAL` (KAT/blinding ada; gap `PF08-07/08/10/12`, `p>2 && q>2`)
30. No unexplained packet diffs — `BLOCKED` (belum ada uji paket live oracle)

**Testing (6):**
31. Independent KATs pass — `PARTIAL` (`test_lw_crypto_kat.c` + `test_rsa_blinding.c`; minus Wycheproof, RFC 4231 TC3–7, silent `SkipTest`)
32. Differential tests pass — `MISSING` (0 suite OpenSSL/`cryptography`)
33. Fuzzing targets execute — `PARTIAL` (hanya mutasi deterministik 144 iterasi; 0 libFuzzer/AFL)
34. Sanitizer tests pass — `MISSING` (0 ASan/UBSan/TSan/MSan)
35. Side-channel assessment documented — `PARTIAL` (`bench_crypto_timing.c` tidak di CI, 80 sampel, exit `0`, tanpa ASM audit)
36. Official oracle tests pass — `MISSING`

**Performance & architecture (7):**
37. No >5% perf regression — `MISSING` (0 benchmark A/B/B/A)
38. No unbounded memory growth — `PARTIAL` (stack tetap; belum diverifikasi ASan/LSan)
39. No unnecessary per-packet allocations — `DONE`
40. Native modules cohesive — `PARTIAL` (dipecah, tapi 3x SHA-256 & 2x AES-128)
41. FFI contracts consistent — `PARTIAL` (`lw_crypto_backend.h` 0 `#include`, minus 8+1 simbol)
42. Documentation updated — `PARTIAL` (stale `af2406a` + klaim palsu `CRYPTOGRAPHIC_TESTING.md:14`)
43. Full validation gate passes — `MISSING`

</details>

---

## 12. Riwayat Commit Terkait Kripto (Terverifikasi `git_log`)

| Commit (Full / Short) | Tanggal (`+07:00`) | Subjek |
|---|---|---|
| `3fee7e941a60ae4be3fcb2c3d3bb164863729e3b` (`3fee7e9`) | `2026-12-06 18:18:05` | `docs(readme): sync wave 104i status` **(HEAD)** |
| `37be18d459001d72e60e438a76871a4a61a26411` (`37be18d`) | `2026-12-06 18:15:36` | `fix(world,protocol,entity,gameplay,command,core): wave 104i — lwr2 batch/zlib-1 speed, join stall caps, parity & macos ci flake` |
| `6188fc0272cb0eb1115c4c77ec1806022c58eef5` (`6188fc0`) | `2026-12-06 17:39:08` | `fix(auth,protocol,world,entity,gameplay,native): wave 104h — skin url tls upgrade, spawn loading screen, dtls seq bounds, oss docs & parity fixes` |
| `3079648140869c033f98594a830e141286007d8d` (`3079648`) | `2026-12-05 17:20:26` | `chore(toolchain): upgrade Goose compiler from v2026.4 to v2026.5` |
| `e45429146e5f5b2388bd577f089f0c6502c02edd` (`e454291`) | `2026-12-05 11:20:53` | `security(crypto): add C99 mbedTLS backend header contract and update backend decision checklist` |
| `055f5f3e1d3f3866ce3947f9273335d7c25fe19d` (`055f5f3`) | `2026-12-05 11:04:48` | `security(crypto): add dudect Welch t-test timing harness and CI native C99 crypto runner` |
| `06766fbc5a288a3ef3bbdbde44d2040705325773` (`06766fb`) | `2026-12-05 10:41:39` | `security(crypto): harden GHASH, P-384, RSA blinding, and add C99 fuzz/KAT harnesses` |
| `c0a55c8f66fc576ce1aa972420f1635a923553ba` (`c0a55c8`) | `2026-12-05 05:45:19` | `Crossplay, Java 26.3 oracle parity, bots20 perf, and crypto docs` |
| `8197037e9552a43814b535ba8045c549ee259cde` (`8197037`) | `2026-12-04 23:12:26` | `feat: harden native crypto, wire hostile mob AI parity, and add extension platform` |
| `afa170753d9e2dae9e35c3e611bb12e6dea02e06` (`afa1707`) | `2026-12-03 10:40:10` | `docs(governance): add D9/D10/D14 security, ops, testing, ADR, risk and codebase health docs` |
| `9e59594236ab7e8181fc2b66af2ad49e319dd74f` (`9e59594`) | `2026-12-02 17:09:59` | `W12-LWCRYPTO-SPLIT-01: split lw_crypto.c into symmetric and asymmetric shims` |

---

## 13. Gap Tersisa & Risiko Keamanan (P0 / P1 / P2)

### **P0 — Kritis / Blocker Keamanan & Parity**
1. **`PF08-03` — Branching Rahasia RSA (`src/native/lw_crypto_asym.c`):** `bn_mod_exp` (`L195–220`), `bn_mod_2n` (`L883–898`), dan loop `while` CRT (`L1264, L1284`) membocorkan bit `dp`/`dq`/`p`/`q`. *(Owner Wave 2: S13.)*
2. **Enkripsi & Auth Protokol Tidak Terpasang di Jalur Produksi:** 0 caller untuk Java online-mode (`rsa1024_*`, `aes128_cfb8_*`, `mc_server_hash`, `verify_mojang_has_joined`) dan 0 caller untuk Bedrock encryption/MAC (`aes256_ctr_xor*`, `bedrock_mac`, `build_bedrock_handshake_jwt`). Default `config/config.yml` menonaktifkan auth (`onlineMode: false`, `authDisabled: true`).
3. **Nihil Sanitizers & Coverage-Guided Fuzzing (`CRYPTO-05`):** Tidak ada `-fsanitize=address,undefined`, TSan, MSan, maupun libFuzzer/AFL untuk kode parser C99 yang memproses input jaringan tidak tepercaya (DTLS, X.509, DER, RSA, P-384).
4. **OIDC `Token` Bedrock 2225 Tanpa Verifikasi Kriptografi (`CRYPTO-04` / `PF08-07`):** `parse_oidc_token_jwt` hanya mengecek struktur dan `validate_jwt_sig_encoding` meloloskan `sig_part.len == 0`.

### **P1 — Tinggi / Integritas Arsitektur & Migrasi**
5. **`CRYPTO-01` — `third_party/mbedtls/` & `lw_crypto_mbedtls.c` Tidak Ada:** 100% kripto produksi masih hand-rolled C99 (3.257 LOC + SHA-256 ke-3 di `lw_net_transport.c`).
6. **`lw_crypto_backend.h` *Orphan Header* (`0` `#include`):** Tidak ada penegakan ABI saat kompilasi; 8 simbol FFI Goose (`src/core/auth/*.goose`) + `lw_sha256_hex` belum terdaftar; belum ada hook init/allocator.
7. **`PF08-08` — `lw_random_bytes` Silent-Fail & Batas GCM AAD:** Kembalian `void` menyembunyikan kegagalan CSPRNG OS; `aad.len` tidak dibatasi `(1LL<<61)-1`.
8. **Kelemahan RSA Keygen & Guard (`CRYPTO-06`):** `bn_is_probable_prime` (`L938`) hanya memakai 8 basis Miller-Rabin tetap tanpa witness acak & tanpa `lw_secure_zero`; `lw_rsa1024_pkcs1_decrypt` belum mengecek `p > 2 && q > 2`.
9. **Klaim CI Palsu & Blind Spot `bench_crypto_timing.c`:** `CRYPTOGRAPHIC_TESTING.md:14` mengklaim `bench_crypto_timing.c` berjalan di CI padahal tidak; runner memakai silent `SkipTest` jika kompiler C absen & hanya jalan di `ubuntu-latest`.

### **P2 — Sedang / Kebersihan Kode & Dokumentasi**
10. **Duplikasi Primitif Tersisa (`CRYPTO-03`):** SHA-256 masih **3 salinan** (`lw_crypto.c`, `lw_dtls_crypto.c`, `lw_net_transport.c:1080`) dan AES-128 masih **2 salinan** (`lw_crypto.c`, `lw_dtls_crypto.c`); deklarasi mati `lw_sha384_bytes` di `lw_dtls_x509.c:21`.
11. **Staleness 6 Dokumen `docs/security/`:** LOC, jumlah `lw_secure_zero`, status `CRYPTO-02..04`, jumlah assertion KAT (`127` vs `157`), serta 0 tautan sumber di `CRYPTOGRAPHIC_BACKEND_DECISION.md` (melanggar §5.1).
12. **Cakupan KAT & Differential Testing Belum Lengkap:** Belum ada differential test vs OpenSSL/`cryptography`, Wycheproof, RFC 4231 TC3–TC7, benchmark A/B/B/A ±5%, serta fix `PF08-10` (Base64URL permisif) & `PF08-12` (validity X.509 2025–2035 & cek on-curve `pub96`).

---

## 14. Rekomendasi Urutan Eksekusi yang Aman

1. **Selesaikan & verifikasi `PF08-03` (S13)** + tambahkan guard `p > 2 && q > 2`, witness Miller-Rabin acak (≥20 ronde atau FIPS 186-5), dan `lw_secure_zero` di `bn_is_probable_prime`.
2. **Aktifkan `#include "lw_crypto_backend.h"`** di seluruh 4 file `src/native/lw_*crypto*.c` & `lw_dtls_x509.c` serta 4 harness `tests/c/*.c`; lengkapi simbol FFI yang hilang dan tambahkan ABI `lw_crypto_init()` / hook allocator.
3. **Tutup `PF08-08` & `PF08-07`:** ubah `lw_random_bytes` menjadi `-> bool` (fail-closed), batasi `aad.len` GCM, wajibkan `exp`/`nbf` sesuai kebijakan, tolak `trusted_root_spki_b64.len == 0` secara internal, dan pasang verifikasi tanda tangan JWKS/RS256 untuk OIDC `Token` Bedrock 2225 (atau tolak eksplisit saat online auth aktif).
4. **Aktifkan Sanitizer & Fuzzing di CI:** tambahkan kompilasi `-fsanitize=address,undefined -fno-omit-frame-pointer` (plus job TSan terpisah) ke `tools/cli/test_crypto_native.py`, ubah silent `SkipTest` menjadi **fail** di CI Linux/macOS, tambahkan target `LLVMFuzzerTestOneInput` (DER, X.509, GCM, RSA, P-384, JWT, Base64URL), dan tambahkan suite differential Python `cryptography`/OpenSSL.
5. **Deduplikasi internal (`CRYPTO-03`):** konsolidasikan 3 salinan SHA-256 (termasuk `lw_net_transport.c:1080`) dan 2 salinan AES-128 sebelum atau bersamaan dengan vendor mbed TLS; hapus deklarasi mati `lw_dtls_x509.c:21`.
6. **Vendor `third_party/mbedtls` (Apache-2.0 LTS 3.6.x) & implementasi `lw_crypto_mbedtls.c` (`CRYPTO-01`):** mulai dengan flag `-DLW_CRYPTO_BACKEND_MBEDTLS=1`, konfigurasi minimal `lw_mbedtls_config.h` + `mbedtls_platform_set_calloc_free`, lakukan migrasi bertahap (Phase 4) dan uji silang differential in-tree vs mbed TLS serta benchmark A/B/B/A (ambang regresi ≤ 5%).
7. **Pasang jalur produksi Java online-mode & Bedrock encryption/MAC** di `src/protocol/java/` dan `src/protocol/bedrock/`, lalu jalankan uji interoperabilitas live terhadap oracle resmi Java 26.3 & BDS 26.66.
8. **Sinkronkan seluruh `docs/security/`:** perbarui LOC, jumlah `lw_secure_zero`, perbaiki klaim keliru `bench_crypto_timing.c` di `CRYPTOGRAPHIC_TESTING.md:14`, lengkapi tautan sumber §5.1 di `CRYPTOGRAPHIC_BACKEND_DECISION.md`, dan perbarui snapshot commit dari `af2406a` ke HEAD terbaru.
