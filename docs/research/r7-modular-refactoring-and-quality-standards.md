# Research Cluster R7: Modular Refactoring, Quality Standards, C Safety & Rigorous Verification

> Date Opened: `2026-12-04`. Foundational software-engineering standards and peer-reviewed papers informing the `refactor/modular-architecture` program (`ADR-0006`). Concepts and principles only; zero external code copied.

## Primary Engineering & Standards Sources

1. **ISO/IEC 25010:2023 — Systems and Software Quality Requirements and Evaluation (SQuaRE)**
   - **Reference**: ISO/IEC 25010 (Product Quality Model — Maintainability: Modularity, Reusability, Analyzability, Modifiability, Testability; Performance Efficiency; Security)
   - **Applied to LivingWorld-New**: Guides the decomposition of monolithic modules (`src/command/` 38 flat files, oversized `src/world/`, `src/entity/`, `src/protocol/`, and `src/native/*.c` files) into cohesive, single-responsibility units with explicit facades and mechanical CI analyzability gates.

2. **NIST SP 800-218 (Rev. 1.1) — Secure Software Development Framework (SSDF)**
   - **Reference**: National Institute of Standards and Technology, *Secure Software Development Framework (SSDF) Version 1.1* (`PO.3`, `PW.4`, `PW.7`, `PW.8`, `RV.1`)
   - **Applied to LivingWorld-New**: Drives build-manifest bijectivity (`src/lw.build`), generated-file provenance headers (`src/native/data/`), external dependency/library allowlists, and automated pre-commit security/architecture checks in `tools/cli/run_ci.py` and `tools/cli/check_deps.py`.

3. **SEI CERT C Coding Standard (Carnegie Mellon University)**
   - **Reference**: Software Engineering Institute, *SEI CERT C Coding Standard* (`MEM`, `CON`, `MSC`, `EXP`, `INT`, `STR`)
   - **Applied to LivingWorld-New**: Directly informs the `src/native/` C FFI audit and modular split (`lw_net_transport.c`, `lw_dtls_crypto.c`, `lw_steel_bridge.c`, `lw_net.c`, `lw_crypto_asym.c`): separating cryptographic primitives from transport/compression, tightening bounds checks, guarding lazy global initialization, and documenting constant-time and secret-zeroization hardening requirements.

4. **McCabe, T. J. (1976) — A Complexity Measure**
   - **Reference**: Thomas J. McCabe, *IEEE Transactions on Software Engineering*, Vol. SE-2, No. 4, pp. 308–320 (1976)
   - **Applied to LivingWorld-New**: Establishes quantitative complexity awareness for oversized, deeply nested functions (e.g., `handle_play_use_item_on_inner` 465 LOC, `match_grid` 422 LOC, `handle_java_chat_cmd` 354 LOC, `can_survive_dim` 257 LOC) and motivates extracting focused decision helpers to lower cyclomatic complexity and nesting depth without hurting hot-path performance.

5. **Claessen, K., & Hughes, J. (2000) — QuickCheck: A Lightweight Tool for Random Testing of Haskell Programs**
   - **Reference**: Koen Claessen & John Hughes, *ICFP 2000*, pp. 268–279
   - **Applied to LivingWorld-New**: Reinforces property-based and invariant-driven testing alongside unit tests (e.g., round-trip serialization properties for chunks/containers/packets, deterministic PRNG invariants, and shrinkable counterexamples).

6. **McKeeman, W. M. (1998) — Differential Testing for Software**
   - **Reference**: William M. McKeeman, *Digital Technical Journal*, Vol. 10, No. 1, pp. 100–107 (1998)
   - **Applied to LivingWorld-New**: Complements `ADR-0005` (Oracle-First Differential Verification) by treating official Java `26.3` `server.jar` and Bedrock `1.26.66` BDS as ground-truth oracles; refactoring must preserve observable wire and simulation parity with zero behavioral regression.

7. **Kalibera, T., & Jones, R. (2013) — Rigorous Benchmarking in Reasonable Time**
   - **Reference**: Tomas Kalibera & Richard Jones, *ISMM 2013*, pp. 63–74
   - **Applied to LivingWorld-New**: Governs benchmark discipline for `tools/bench/` (`bench_mspt.py`, `bench_net_codec.py`): run repeated iterations with warmups, report confidence/variance rather than single-run noise, and never introduce hot-path heap allocations during modularization.

8. **Mytkowicz, T., Diwan, A., Hauswirth, M., & Sweeney, P. F. (2009) — Producing Wrong Data Without Doing Anything Obviously Wrong!**
   - **Reference**: Todd Mytkowicz et al., *ASPLOS 2009*, pp. 265–276
   - **Applied to LivingWorld-New**: Warns against measurement bias (environment layout, background load, link order) when evaluating refactoring impact on MSPT and packet throughput; ensures benchmarks run on an idle host and compare against recorded baselines honestly.

## Mapping to Refactoring Phases
- **Phase 1 (ADRs & Migration Map)**: Codified in `docs/adr/ADR-0006-modular-subsystem-decomposition-and-quality-gates.md`.
- **Phase 2 (`src/command/`)**: ISO/IEC 25010 modularity + Goose nested-directory facade pattern.
- **Phase 3 (Repo-wide `.goose` & `.c`)**: ISO/IEC 25010 + McCabe + SEI CERT C + TigerStyle (`R6`).
- **Phase 4–5 (Cleanup & CI Gates)**: NIST SP 800-218 SSDF + mechanical enforcement in `check_deps.py` / `run_ci.py`.
- **Phase 6 (Verification & Benchmarks)**: McKeeman + Claessen & Hughes + Kalibera & Jones + Mytkowicz et al.
