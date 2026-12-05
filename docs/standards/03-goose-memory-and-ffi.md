# LivingWorld-New Engineering Standards — Goose Language, Memory Ownership, Native C/FFI & Concurrency (V2)

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md) (Engineering Constitution V2). Sections 15–17, 26: Goose compiler requirements, zero-heap memory model vs. native C99/DLL allocator boundaries, native C & FFI safety, bijective `src/lw.build` registration, concurrency/asynchronous processing, and enforcement classification.
> Related standards: [Architecture & Code Design](02-architecture-and-code-design.md) · [Protocol, Bedrock & Security](05-protocol-bedrock-and-security.md) · [Testing, Oracle & Performance](06-testing-oracle-and-performance.md) · [Tooling, CI & Git Workflow](07-tooling-ci-and-git-workflow.md)

---

## 15. Goose Language and Compiler Requirements

### 15.1 Compiler authority

Goose is the primary implementation language.

Use:

- The pinned project toolchain.
- Official Goose documentation.
- Verified repository conventions.
- Actual compiler diagnostics.
- Minimal executable experiments.

Official documentation:

https://aardappel.github.io/goose/

Do not invent language features based on familiarity with Rust, C++, Go, or other languages.

### 15.2 Local compiler documentation

Consult the applicable Goose tutorial, reference, standard-library documentation, and limitations documentation.

Use locally available documentation when appropriate.

Do not hardcode developer-specific documentation paths into portable tooling.

### 15.3 Unsupported integer suffixes

Do not use unsupported suffixes such as:

- `1u64`
- `0xFFu32`

Do not assume `usize` or `isize` exist.

Use supported Goose types and verified conversions.

### 15.4 Indexing and lengths

Use supported `i64` or `u64` index and length semantics as appropriate.

Validate externally influenced indexes.

Do not assume a signed index is valid merely because its upper bound was checked.

### 15.5 Assignment and copying

Understand Goose fixed-size value-copy behavior.

Ordinary assignment and value iteration may copy data.

Use verified reference-based access where appropriate.

For example, use `for &x in xs` when in-place mutation and reference iteration are required.

Do not introduce large accidental copies.

### 15.6 Reference binding

Use `.=` according to actual Goose reference-binding and rebinding semantics.

Do not assume pointer or reference behavior from other languages.

Verify lifetimes when retaining references.

### 15.7 Numeric conversions

Goose does not implicitly promote every integer-width combination.

Use supported conversions.

Use checked `as` conversions where appropriate.

Use unchecked `as!` conversions only after establishing valid range invariants.

Do not use unchecked conversions simply to remove compiler errors.

### 15.8 Arithmetic

Account for:

- Signed-overflow behavior.
- Debug-mode checks.
- Numeric widths.
- Euclidean remainder.
- Rounding.
- Precision.
- Division edge cases.

Preserve the established Euclidean remainder semantics.

Do not accidentally substitute C or Java remainder behavior when the target operation requires another definition.

### 15.9 Slice syntax

Caret syntax is valid only in supported slice-bound contexts.

For example:

```text
s[..^1]
```

Use explicit last-element indexing when appropriate.

Do not access the last element of an empty slice without validation.

### 15.10 Printing

Goose print arguments do not automatically insert spaces.

Supply explicit separators when required.

### 15.11 Compiler upgrades

When the toolchain changes:

- Verify existing language idioms.
- Review compiler changes.
- Re-run architecture and build gates.
- Re-run relevant native integration tests.
- Inspect generated output where relevant.

Do not silently adopt a new toolchain version.

---

## 16. Goose Memory Model and Resource Ownership

### 16.1 Programming model

Respect Goose's zero-heap, non-GC programming model.

Goose uses call-stack, static, and compiler-managed data-stack storage according to its language model.

Do not assume the existence of ordinary garbage-collected allocation behavior or unsupported destructor mechanisms.

### 16.2 Appropriate storage

Use appropriate:

- Fixed-size arrays.
- Fixed-capacity inline arrays.
- Growable data-stack arrays.
- Root structures.
- Slot pools.
- Slice pools.
- Stable indexes.
- Reusable scratch storage.

Select storage according to the actual lifetime and capacity requirements.

### 16.3 Inline capacity

Inline storage is not free.

Excessive capacities can increase:

- Entity size.
- Stack requirements.
- Working-set size.
- Cache pressure.
- Copying costs.

Measure important capacity choices.

Do not choose large capacities merely to avoid implementing correct bounds handling.

### 16.4 Root structures

Use `root struct` where appropriate for subsystems owning multiple growable arrays.

Preserve lifetime and ownership invariants.

Avoid retaining references into storage that may relocate or expire.

### 16.5 Stable-index storage

Use stable-index pools where the subsystem requires stable identities.

Verify:

- Allocation.
- Removal.
- Reuse.
- Invalid index handling.
- Stale reference handling.
- Entity lifecycle.
- Capacity behavior.

Do not assume an index remains valid after its owner is removed.

### 16.6 Scratch storage

Reuse bounded scratch buffers where safe.

Clear or reset per-tick and per-packet storage appropriately.

Do not retain temporary slices across invalid lifetime boundaries.

### 16.7 Hot-path requirements

The following SHOULD remain free of unnecessary allocation and buffer growth:

- Server tick.
- Entity movement.
- Collision.
- Spatial queries.
- Pathfinding.
- Lighting.
- Chunk processing.
- Redstone.
- Fluid simulation.
- Packet codecs.
- Network fan-out.

Avoid unnecessary:

- Copies.
- Reinitialization.
- Full-array clearing.
- Dynamic growth.
- Repeated serialization.
- Temporary object construction.

### 16.8 Unbounded growth

Unbounded data-stack or native-resource growth is forbidden.

Every growing structure MUST have:

- A justified maximum.
- A lifecycle.
- Cleanup.
- Backpressure or rejection behavior where applicable.

### 16.9 Memory claims and Goose vs. Native C99/DLL allocator boundaries

Do not claim an entire process uses zero heap allocation merely because the Goose language model avoids ordinary heap allocation.

Native libraries, platform services, and external components have distinct allocation behavior that MUST be modeled and audited separately from Goose core simulation hotpaths:

| Execution Domain | Primary Storage & Allocator Model | Ownership & Lifetime Rule |
|---|---|---|
| **Goose core simulation hotpaths** (`src/world/`, `src/entity/`, `src/gameplay/`, `src/server/` tick loop) | Zero-heap Goose model: call stack, static storage, fixed-capacity inline arrays, `root struct` data-stack pools, and reusable scratch buffers. | MUST remain free of dynamic heap allocation and unbounded data-stack growth during steady-state ticks. |
| **Native C99 sidecars** (`src/native/lw_*.c`, `src/native/*.h`) | C99 stack frames, static tables, and OS/CRT handles (`ws2_32`, `pthread`, `dl`, sockets, TLS/DTLS contexts). | Prefer caller-provided Goose scratch buffers (`ptr + cap`) over C-side `malloc`. Any C-side allocation MUST be paired with an explicit, deterministic release function in the same C translation unit. |
| **Dynamic bridge DLL / shared library** (`src/native/steel_bridge.dll` via `src/native/lw_steel_bridge.c`) | Foreign runtime allocator (Rust/C ABI behind `LoadLibrary` / `dlopen`). | Strictly isolated behind opaque handles and flat C-ABI structs; MUST NOT share allocator heaps with Goose or C99 CRT. Memory allocated by `steel_bridge.dll` MUST be freed only by `steel_bridge.dll`'s own exported release entrypoint. |
| **Generated static C LUTs** (`src/native/data/*.c`) | Read-only static `.rodata` tables compiled into the binary. | Zero runtime allocation; immutable after process startup; never hand-edited. |

Cross-allocator deallocation (for example, freeing a `steel_bridge.dll` buffer with C `free()`, or mutating Goose-owned stack/data-stack memory after the FFI call returns) is strictly forbidden.

Measure process-level resource usage (RSS, virtual memory, handle counts, and native allocator retention) independently of Goose data-stack metrics.

---

## 17. Native C and FFI Safety

### 17.1 Permitted native integration

Native C is permitted for justified:

- Operating-system functionality.
- Networking.
- Cryptographic integration.
- DTLS.
- External interoperability.
- SteelMC integration.
- Generated static tables.
- Measured low-level operations.

### 17.2 Native boundaries and bijective `src/lw.build` registration

Declare all native C99 sources through the established package-relative build configuration in `src/lw.build` (`c_sources`, `c_libs_windows`, `c_libs_linux`).

Bijective registration invariants (automatically enforced by `tools/cli/check_deps.py` and the CI `dag_check` gate):

- Every path in `src/lw.build` `c_sources` MUST be package-relative under `src/` with zero `../` or `..\` parent-directory escapes.
- Every entry declared in `src/lw.build` `c_sources` MUST exist on disk under `src/`.
- Every `.c` file under `src/native/**/*.c` (both hand-written sidecars and generated static LUTs under `src/native/data/`) MUST be listed in `src/lw.build` `c_sources`; orphan or shadow `.c` files on disk are forbidden.
- Prebuilt dynamic bridge binaries (such as `src/native/steel_bridge.dll`) MUST be loaded only through their dedicated C99 bridge wrapper (`src/native/lw_steel_bridge.c`) with explicit symbol-lookup null checks and graceful fallback when absent.

Keep build behavior portable across supported platforms (Windows `ws2_32`, Linux `m`/`pthread`/`dl`).

### 17.3 Pointer validation, lifetime, and aliasing across FFI

Every FFI entrypoint in `src/native/` MUST validate before dereferencing:

- Nullability (reject `NULL` pointers when `len > 0` or output is required).
- Buffer size and capacity (`cap >= required_len`, `len <= cap`).
- Bounds (index and slice range checks before every read/write).
- Alignment (use `memcpy` for unaligned wire reads/writes rather than unaligned typed pointer casts).
- Lifetime (caller-owned Goose slices and scratch buffers are valid ONLY for the synchronous duration of the FFI call; native C MUST NOT stash borrowed Goose pointers across calls or pass them to background threads).
- Ownership (document and enforce whether caller or callee owns every buffer/handle; never transfer ownership implicitly).
- Element counts (validate count * element_size against `size_t` / `i64` overflow before indexing).
- Mutability (`const` pointers for read-only inputs; never cast away `const` to mutate Goose-owned data).
- Aliasing assumptions (never pass overlapping source/destination buffers to `memcpy` or `restrict`-qualified parameters; use `memmove` when overlap is possible).

Do not expose raw pointers to ordinary gameplay APIs. Keep all FFI pointer marshaling encapsulated inside `src/core/` or `src/protocol/` boundary wrappers.

### 17.4 Integer safety

Validate arithmetic involving:

- Buffer sizes.
- Packet lengths.
- Element counts.
- Offsets.
- Allocation sizes.
- Multiplication.
- Signedness.
- Narrowing.
- Pointer arithmetic.

Check before potentially overflowing arithmetic.

### 17.5 Undefined behavior

Native C MUST avoid:

- Out-of-bounds access.
- Use-after-free.
- Dangling pointers.
- Invalid shifts.
- Signed overflow where undefined.
- Misaligned access.
- Invalid pointer arithmetic.
- Uninitialized reads.
- Data races.
- Incorrect ownership transfer.

### 17.6 External return codes and deterministic native error handling

Check all relevant platform, OS, and library return codes across every FFI call.

Deterministic error-handling contract across native boundaries:

- Native C functions MUST return explicit, deterministic status/error codes (for example, `0` / non-negative byte count on success, negative sentinel codes on error) rather than relying on ambiguous global state or silent truncation.
- Map platform-specific errors (`WSAGetLastError()`, `errno`, `GetLastError()`, `dlerror()`) into explicit bounded status codes at the C99 boundary before returning to Goose.
- On error, native functions MUST leave caller-visible output state deterministic (do not leave partial uninitialized output lengths or half-mutated handles without explicit rollback/zeroing).
- Native code MUST NOT call `abort()`, `exit()`, or `longjmp()` in response to malformed network input, invalid packet lengths, or missing optional DLLs.
- Preserve meaningful failures up to the Goose caller; do not swallow errors or assume success merely because a function returned a non-null value.

### 17.7 Networking boundary

Validate network-buffer lengths at the appropriate `src/core/net.goose` and native boundaries.

Do not rely on downstream callers to detect every malformed buffer.

### 17.8 Native verification

Use applicable supported tools:

- AddressSanitizer.
- UndefinedBehaviorSanitizer.
- ThreadSanitizer.
- Compiler warning gates.
- Static analysis.
- Fuzzing.
- Platform-specific runtime tests.

If a tool cannot operate with the current toolchain:

- Record the exact limitation.
- Use an appropriate alternative.
- Do not claim the unavailable check passed.

### 17.9 Compiler-generated C

Temporary compiler-generated C is a build artifact unless explicitly established otherwise.

Do not manually edit temporary compiler output to fix source-level behavior.

Correct the Goose source, generator, or approved native integration.

---

## 26. Concurrency and Asynchronous Processing

### 26.1 Purpose

Introduce concurrency only when it provides a demonstrated correctness, responsiveness, isolation, or performance benefit.

Do not add threads solely to claim greater performance.

### 26.2 Goose concurrency model

Preserve verified Goose share-nothing and typed-queue semantics.

Do not assume shared-memory thread behavior from another language.

### 26.3 Authoritative simulation

Authoritative gameplay transitions MUST preserve required deterministic ordering.

Do not parallelize state mutation without a verified ownership and ordering model.

### 26.4 Appropriate offloading

Potential offloading targets include applicable:

- Chunk generation.
- Packet encoding.
- Compression.
- Disk I/O.
- Serialization.
- External network operations.

Offload only when resulting behavior remains correct.

### 26.5 Queues

Queues MUST have:

- Ownership.
- Capacity.
- Ordering semantics.
- Backpressure.
- Failure behavior.
- Shutdown behavior.

Avoid unbounded work accumulation.

### 26.6 Cancellation

Long-running background operations SHOULD support appropriate cancellation.

Do not continue mutating invalid or removed state after cancellation.

### 26.7 Verification

Concurrent implementations require applicable:

- Race analysis.
- Ordering tests.
- Stress tests.
- Shutdown tests.
- Resource-bound checks.
- Differential verification.

Parallelization MUST NOT be accepted when it introduces unexplained oracle differences.

---

## Enforcement Status Matrix (§§ 15–17, 26)

Every requirement in this standard falls into one of three explicit enforcement tiers (do not claim a rule is automatically enforced unless a live CI/CLI gate checks it):

| Rule / Requirement | Section | Enforcement Tier | Verification Mechanism |
|---|---|---|---|
| Goose syntax, type safety, checked `as` conversions, slice/index typing, no unsupported suffixes | §§ 15.1–15.10 | **Automatically Enforced** | `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose build` (`run_ci.py`) |
| Goose formatting consistency | § 15 | **Automatically Enforced** | `goose format --check` (`run_ci.py:goose_format`) |
| Bijective `src/lw.build` `c_sources` <-> `src/native/**/*.c` & zero `../` path escapes | § 17.2 | **Automatically Enforced** | `tools/cli/check_deps.py` (`run_ci.py:dag_check`) |
| Hand-written `.goose`/`.c`/`.h` file line cap (exempting generated `src/native/data/` LUTs) | §§ 16.9, 17.2 | **Automatically Enforced** | `run_ci.py:line_cap_check` |
| Native C99 compilation & linking against platform libs (`ws2_32`, `m`, `pthread`, `dl`) | §§ 17.1–17.2 | **Automatically Enforced** | `goose build` (`run_ci.py:goose_build`) |
| Goose runtime bounds, unit tests, and native boundary smoke tests | §§ 15.4, 16.5, 17.7 | **Automatically Enforced** | `goose run tests/run_tests.goose` (`run_ci.py:goose_test_suite`) |
| Zero-heap steady-state simulation hotpaths & bounded growth caps | §§ 16.1–16.8 | **Manually Verified** | Code review, process RSS / soak measurement, capacity audits |
| Goose vs. C99 vs. `steel_bridge.dll` allocator isolation (no cross-allocator free) | § 16.9 | **Manually Verified** | FFI code review, native boundary tests, ASan/UBSan when supported by toolchain |
| Pointer null/bounds/alignment/lifetime/aliasing checks & UB avoidance in C99 | §§ 17.3–17.5 | **Manually Verified** | Code review, compiler warnings, ASan/UBSan/fuzzing (§ 17.8) |
| Deterministic native error-code mapping & no `abort()`/`exit()` on untrusted input | §§ 17.6–17.7 | **Manually Verified** | Code review, IPC/network fuzzing (`py_ipc_framing_fuzz`), malformed-input tests |
| Concurrency ordering, bounded queues, race freedom & zero oracle divergence | §§ 26.1–26.7 | **Manually Verified** | Race/stress/shutdown tests, paired Vanilla oracle differential tests |
| Steady-state hotpath copy/scratch minimization & background cancellation ergonomics | §§ 16.6–16.7, 26.6 | **Recommended** | Profiling-guided review (`SHOULD` guidance; not a hard CI failure gate) |
