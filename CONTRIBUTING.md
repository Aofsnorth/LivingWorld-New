# Contributing to LivingWorld

Thank you for your interest in contributing to **LivingWorld**.

## Project Targets & Hard Rules

Before opening a pull request, read [`AGENTS.md`](AGENTS.md) and the engineering standards under `docs/standards/`. Key invariants:

- **Exclusive protocol targets (zero legacy shims):**
  - Java Edition **`26.3`** (protocol `777`, data version `5023`, data pack `121.0`)
  - Bedrock Edition **`26.66`** (`1.26.66`, protocol `2225`)
- **Language & Compiler:** **Goose `v2026.5`** with hand-written C99 runtime shims under `src/native/`.
- **Strict 9-Layer DAG:** Enforced by `python tools/cli/check_deps.py` (`0` upward violations, `0` cycles, bijective `src/lw.build` C manifest).
- **File Size Cap:** Max **2,000 lines** per `.goose`, `.c`, or `.h` source file (excluding generated lookup tables in `src/native/data/`).
- **Zero Compiler Warnings:** Avoid redundant casts or dead code; `goose build` must compile cleanly.
- **Formatting:** Always run `goose format` before committing (`goose format --check` is gated in CI).
- **No Unverified Claims:** Include exact commands run and observed test results in your PR description.

## Development Workflow

1. Fork the repository and create a topic branch from `main`.
2. Keep changes focused and minimal — avoid mixing unrelated refactors with bug fixes.
3. Add or update deterministic regression tests under `tests/` (and `tests/c/test_lw_crypto_kat.c` if modifying any cryptographic C primitive in `src/native/`).
4. Run the verification suite locally:
   ```bash
   goose format --check
   python tools/cli/check_deps.py
   python tools/cli/check_governance.py
   python tools/cli/run_ci.py --out-bin .cache/tmp/livingworld_ci.exe
   ```
5. Use clear Conventional Commit titles (e.g., `fix(protocol): ...`, `feat(world): ...`, `docs(readme): ...`).
6. Open a pull request using the repository PR template.

## Community Standards

Participation in this project is governed by our [Code of Conduct](CODE_OF_CONDUCT.md).
