# `src/native/` — Scoped High-Hazard Engineering Rules

> Scoped addendum to the [Root Engineering Constitution](../../AGENTS.md) and [Goose, Memory & FFI Standard](../../docs/standards/03-goose-memory-and-ffi.md) (see also [Protocol, Bedrock & Security](../../docs/standards/05-protocol-bedrock-and-security.md)).
> Do **not** duplicate root rules here; this file records only invariants specific to `src/native/`.

---

## 1. Local Invariants

### 1.1 Bijective C Source Registration (`Automatically Enforced`)
- Every `.c` file under `src/native/` (including `src/native/data/`) MUST be registered 1-to-1 in [`src/lw.build`](../lw.build) with **zero** `../` path escapes.
- Enforced by [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py). Never leave unregistered `.c` files on disk or stale paths in `src/lw.build`.

### 1.2 Allocator Ownership Isolation (`Manually Verified`)
Keep the three native memory domains strictly isolated—**never** cross-allocator `free()`:
1. **Zero-heap Goose scratch buffers**: Caller-owned slices/buffers passed across FFI MUST NOT be freed, reallocated, or retained past the call return.
2. **Native C99 allocations**: Heap memory allocated in `src/native/*.c` MUST be paired with an explicit C99 release function in the same allocator domain, with checked lengths, bounds, and integer-overflow guards.
3. **`steel_bridge.dll` opaque-handle allocator**: Handles and buffers returned by `steel_bridge.dll` (via [`lw_steel_bridge.c`](lw_steel_bridge.c)) MUST be released solely via the bridge's paired destroy/free FFI functions.

### 1.3 Constant-Time Crypto Discipline (`Manually Verified` + KAT Gate)
- Cryptographic implementations ([`lw_crypto.c`](lw_crypto.c), [`lw_crypto_asym.c`](lw_crypto_asym.c), [`lw_dtls_crypto.c`](lw_dtls_crypto.c), [`lw_dtls_x509.c`](lw_dtls_x509.c)) MUST use [`lw_crypto_ct.h`](lw_crypto_ct.h) (`lw_ct_memeq`, `lw_secure_zero`, CT masks/selects/swaps, `lw_os_csprng_fill`).
- **Zero** secret-dependent branches and **zero** secret-indexed table lookups are permitted.
- Any modification to crypto primitives or DTLS/TLS helpers MUST pass the Known-Answer Test and negative-input suite in [`tests/c/test_lw_crypto_kat.c`](../../tests/c/test_lw_crypto_kat.c).

### 1.4 Generated LUT Exceptions & File Cap (`Automatically Enforced`)
- The generated-LUT exemption from the 2,000-line file cap applies **strictly** to `src/native/data/*.c`:
  - [`data/lw_bedrock_26_66_data.c`](data/lw_bedrock_26_66_data.c)
  - [`data/lw_block_table_26_3.c`](data/lw_block_table_26_3.c)
  - [`data/lw_java_26_3_sync.c`](data/lw_java_26_3_sync.c)
- Never hand-edit generated LUT files; regenerate via the owning codegen script.
- All handwritten `.c` and `.h` files under `src/native/` MUST obey the hard **2,000-line** cap.

### 1.5 Upstream `steel_bridge.dll` Worldgen Boundary (`RSK-02`, `Manually Verified`)
- `steel_bridge.dll` (`SteelMC 0.16.0+mc26.3`, bridged by [`lw_steel_bridge.c`](lw_steel_bridge.c)) is an upstream binary boundary governing Overworld generation invariants tracked under **`RSK-02`**.
- Do not change FFI ABI layouts, seed/chunk-request contracts, or bridge error-handling semantics without preserving `SteelMC 0.16.0+mc26.3` compatibility and verifying worldgen parity.

---

## 2. Local Verification Commands

Run from the repository root (`<repo-root>`):

```bash
# 1. Bijective src/lw.build registration, zero ../ escapes, DAG & file-cap checks
python tools/cli/check_deps.py

# 2. Standalone C99 Crypto KAT & negative-input gate (required for any crypto/DTLS edit)
#    Provide a temporary goose.h shim dir defining gs_rref & gs_bld_append per test_lw_crypto_kat.c header:
gcc -std=c99 -Wall -Wextra -Isrc/native -I<tmp_shim_dir> \
    tests/c/test_lw_crypto_kat.c src/native/lw_crypto.c \
    src/native/lw_crypto_asym.c src/native/lw_dtls_crypto.c -o <tmp_exe>
#    Run <tmp_exe> and remove temporary shim/binary outside tracked Git state.

# 3. Full unified CI & guardrail gate
python -X utf8 tools/cli/run_ci.py
```
