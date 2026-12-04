# LivingWorld-New Architecture Decision Records (`docs/adr/`)

Every significant architectural decision in LivingWorld-New is recorded as an immutable, traceable ADR linked to `docs/ARCHITECTURE.md` and `docs/DECISIONS.md`.

| ADR | Title | Status | Commit / Evidence |
| --- | --- | --- | --- |
| [ADR-0001](ADR-0001-layered-acyclic-dag.md) | Layered Acyclic Module DAG & Generated Indexes | **Accepted & Enforced in CI** | `tools/cli/check_deps.py` (`395` files, `0` cycles), `tools/codegen/gen_indexes.py` |
| [ADR-0002](ADR-0002-dual-edition-single-simulation.md) | Single Authoritative Simulation for Java `26.3` & Bedrock `26.66` | **Accepted & Verified** | `docs/ARCHITECTURE.md`, `W15-P04` (`crossplay_e2e` PASS) |
| [ADR-0003](ADR-0003-paletted-chunks-and-nonloading-reads.md) | Paletted Chunk Sections, Lighting Budget Caps & Non-Loading Hot-Path Reads | **Accepted & Benchmarked** | `W13B-12`, `e0b2bc8`, `ca6951b` (`chunkgen` `1.43 ms` mean, `0` ticks `>50 ms`) |
| [ADR-0004](ADR-0004-bedrock-nethernet-transport.md) | Bedrock `1.26.66` NetherNet-First Transport Architecture | **Accepted (Live BDS Auth Blocked Externally)** | `docs/BEDROCK_LOGIN_EVIDENCE.md`, `W15-P04` (`nethernet_smoke` PASS) |
| [ADR-0005](ADR-0005-oracle-first-parity-evidence.md) | Oracle-First Differential Verification & Strict Normalization Whitelist | **Accepted & Active** | `tools/difftest/`, `W15-P01`, `W15-P02`, `W15-P03` |
| [ADR-0006](ADR-0006-modular-subsystem-decomposition-and-quality-gates.md) | Modular Subsystem Decomposition & Automated Architecture Quality Gates | **Accepted & Active** | `refactor/modular-architecture`, `tools/cli/check_deps.py`, `tools/cli/run_ci.py` |
