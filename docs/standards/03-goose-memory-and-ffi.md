# LivingWorld-New Engineering Standards — Goose Language, Memory Ownership, Native C/FFI & Concurrency

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md). Sections 15–17, 26: Goose compiler requirements, memory model & resource ownership, native C & FFI safety, and concurrency/asynchronous processing.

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

### 16.9 Memory claims

Do not claim an entire process uses zero heap allocation merely because the Goose language model avoids ordinary heap allocation.

Native libraries, platform services, and external components may have distinct allocation behavior.

Measure process-level resource usage independently.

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

### 17.2 Native boundaries

Declare native C sources through the established package-relative build configuration in `src/lw.build`.

Do not introduce parent-directory escapes.

Keep build behavior portable across supported platforms.

### 17.3 Pointer validation

Validate:

- Nullability.
- Buffer size.
- Bounds.
- Alignment.
- Lifetime.
- Ownership.
- Element counts.
- Mutability.
- Aliasing assumptions.

Do not expose raw pointers to ordinary gameplay APIs.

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

### 17.6 External return codes

Check relevant platform and library return codes.

Preserve meaningful failures.

Do not assume success merely because a function returned a non-null value.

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
