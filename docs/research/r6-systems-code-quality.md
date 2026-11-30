# Research Cluster R6: Code-Quality Practice for Large Systems Codebases

> Date Opened: `2026-12-01`. Ideas only; zero code copied.

## Opened Primary Sources

1. **TigerStyle — TigerBeetle Coding Style & Systems Design Guide**
   - **URL**: [https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md](https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md)
   - **Date Opened**: `2026-12-01`
   - **License**: `Apache 2.0` (concepts/practices only; zero code copied)
   - **Key Findings & Decisions Supported**:
     - **Design priority order**: Safety -> Performance -> Developer Experience.
     - **Bounded loops, queues, and static memory**: Put explicit upper bounds on every loop and queue; allocate all working memory statically at startup/init (directly aligned with Goose's zero-heap data-stack model and `slot_pool<T>`).
     - **Assertion density & paired assertions**: Assert preconditions, postconditions, and invariants (both positive and negative space); pair assertions across write/read and serialize/deserialize boundaries.
     - **Function & control-flow geometry**: Keep functions focused (`<= ~70` lines where practical), centralize control flow in parent functions ("push `if`s up and `for`s down"), keep leaf functions pure, and extract hot loops into standalone functions with primitive arguments.
     - **Explicitly-sized types & big-endian naming**: Use fixed-width integer types (`u8`, `u16`, `u32`, `i64`), `snake_case`, and unit suffixes (`latency_ms_max`).
     - **Zero-dependency discipline & unified tooling**: Keep external dependencies minimal and enforce style/invariants mechanically in CI.

## Inaccessible / Not Opened (Explicitly Noted)
- `llvm.org/docs/CodingStandards.html` and `google.github.io/styleguide/cppguide.html` were not returned by the browse tool in this session, and John Ousterhout's *A Philosophy of Software Design* is a commercial book (not opened online). Only directly opened primary sources are cited above.
