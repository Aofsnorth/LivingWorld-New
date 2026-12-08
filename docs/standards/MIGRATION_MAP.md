# LivingWorld-New Engineering Constitution V2 — Requirement Migration Map

> Part of the [LivingWorld-New Engineering Constitution V2](../../AGENTS.md). Created per `plan/Add-Agents.md` Phase 2 (Strict Superset & Zero-Loss Migration) to provide a complete, auditable trace from V1 governance (`AGENTS.md` + `docs/standards/01..08`, §§0–58) to V2 locations, reconcile §1.4 architectural debt, and inventory all V2 additions.

---

## 1. Governance Metadata & Audit Scope

| Field | Value |
|---|---|
| **Document Role** | Authoritative V1 → V2 Strict-Superset & Zero-Loss Requirement Migration Map |
| **Migration Standard** | `plan/Add-Agents.md` Phase 1 (§1.4 Architecture Reconciliation) & Phase 2 (§2.1 Strict Superset, §2.2 Eliminate Governance Debt) |
| **Source Baseline (V1)** | Root [`AGENTS.md`](../../AGENTS.md) (§§1–6) and modular standards `docs/standards/01..08` (§§0–58) — immutable Git baselines: monolithic V1 `c7cd3e3`, modularized V1 `be4614c` |
| **Target Constitution (V2)** | Root [`AGENTS.md`](../../AGENTS.md), [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) through [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md), scoped high-hazard `AGENTS.md` files, and `tools/cli/check_governance.py` — V2 upgrade commit `2cb2b6b` |
| **Reconciliation Date** | `2026-12-05` (V2.1 immutable SHA & matrix check hardened `2026-12-08`) |
| **Zero-Loss Invariant** | 100% of valid V1 requirements (§§0–58 + root `AGENTS.md` §§1–6) remain discoverable and enforceable in V2; zero silent deletions. |

---

## 2. Classification Legend

Every V1 normative section and reconciled governance discrepancy is classified under one of eight mutually exclusive Phase 2 statuses:

| Classification | Definition |
|---|---|
| **`Preserved unchanged`** | Normative meaning, scope, and enforcement expectations remain identical in V2 at the same location. |
| **`Clarified`** | Normative intent is unchanged, but wording, enforcement status (`Automatically Enforced` / `Manually Verified` / `Recommended` / `Optional` / `Future Proposal`), or boundaries are made explicit to remove ambiguity. |
| **`Strengthened`** | All V1 invariants are retained verbatim or semantically intact, and V2 adds stricter concrete requirements, taxonomies, or automated gates. |
| **`Relocated`** | Normative content moved to a more authoritative section or file without loss of meaning, with cross-links updated. |
| **`Consolidated without semantic loss`** | Duplicate or fragmented V1 rules merged into a single authoritative source of truth (SSoT) while preserving every distinct constraint. |
| **`Superseded (justified)`** | Replaced by a stronger, more accurate V2 requirement with explicit rationale documented in this map. |
| **`Obsolete (with evidence)`** | Retired because the underlying artifact, version, or assumption no longer exists in the repository (backed by concrete codebase evidence). |
| **`Conflicting (resolved)`** | V1 documentation, ADRs, and automated enforcement disagreed; resolved via an evidence-backed decision synced across code and docs. |

---

## 3. Root `AGENTS.md` Migration Map

| V1 Source | V2 Destination | Classification | Justification & Notes |
|---|---|---|---|
| `AGENTS.md` §1 (Priority Hierarchy & Non-Negotiable Contract) | [`../../AGENTS.md`](../../AGENTS.md) §§1–2 & [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §§0, 1.3, 1.6, 1.7, 3.2 | `Strengthened` | Preserves the 3-tier priority hierarchy (`1. Exact vanilla behavioral parity > 2. Measured performance & bounded resource consumption > 3. Architecture, maintainability, and code quality`), all constrained by security, memory safety, data integrity, correctness, authorization, and legal compliance (in `AGENTS.md` §2 & `01` §3.2), plus instruction precedence; adds V2 Hybrid Philosophy + 8 T3 principles (`AGENTS.md` §1 & `01` §1.6) and 9-step decision procedure (`01` §1.7). |
| `AGENTS.md` §2 (Exclusive Supported Minecraft Versions) | [`../../AGENTS.md`](../../AGENTS.md) §2 & [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §4 | `Preserved unchanged` | Retains Java Edition `26.3` (Protocol `777`) and Bedrock Edition `26.66` (Protocol `2225`) as exclusive targets with zero legacy version shims. |
| `AGENTS.md` §3 (Architecture & File Geometry Guardrails) | [`../../AGENTS.md`](../../AGENTS.md) §3 & [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §§8, 9, 12 | `Conflicting (resolved)` | Reconciles `src/plugin/*` zero-cross-layer leaf layer (`frozenset()`) and `src/command/*` → `plugin` (`src/command/ext_commands.goose`) with `tools/cli/check_deps.py`; preserves edition isolation and 2,000-line hard cap. |
| `AGENTS.md` §4 (Mandatory Pre-Commit Verification Gate) | [`../../AGENTS.md`](../../AGENTS.md) §4 & [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §37 | `Strengthened` | Preserves full mandatory gate (`goose format --check`, `goose check`, `goose run tests/run_tests.goose`, `goose build`, `run_ci.py`, `check_deps.py`, `gen_indexes.py --check`, `wp_status.py --check-ownership`) and adds `tools/cli/check_governance.py` in §37.4/§37.11. |
| `AGENTS.md` §5 (On-Demand Standards Routing) | [`../../AGENTS.md`](../../AGENTS.md) §5 & [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §2.1 | `Clarified` | Maintains progressive-disclosure routing table across `docs/standards/01..08` with zero broken relative links and updated V2 section coverage descriptions. |
| `AGENTS.md` §6 (Strictly Prohibited Practices Quick Check) | [`../../AGENTS.md`](../../AGENTS.md) §6 & [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §57 | `Preserved unchanged` | Keeps concise high-signal quick check synced with the exhaustive §57 prohibition list. |

---

## 4. Complete Section-by-Section Migration Map (`docs/standards/01..08`, §§0–58)

### 4.1 [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) (§§0–7)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§0** Mandatory Executive Contract | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §0 | `Preserved unchanged` | Retains top-level binding execution contract for all contributors and autonomous agents. |
| **§1** Scope, Authority, and Normative Language | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §1 (§§1.1–1.7) | `Strengthened` | Preserves §§1.1–1.5 verbatim; adds §1.2 5-level Enforcement Status Taxonomy (`Automatically Enforced`, `Manually Verified`, `Recommended`, `Optional`, `Future Proposal`), §1.6 Hybrid Engineering Philosophy (8 T3 principles), and §1.7 9-Step Engineering Decision Procedure. |
| **§2** Agent Context Management and Instruction Discovery | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §2 (§§2.1–2.5) | `Clarified` | Clarifies progressive disclosure across root `AGENTS.md`, scoped nested `AGENTS.md`, standards, and evidence files; preserves handoff/context-recovery rules. |
| **§3** Product Constitution, Mission, and Engineering Priorities | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §3 (§§3.1–3.7) | `Strengthened` | Separates product mission/goals from verified reality (§3.1) and adds §3.7 Product-Surface Completeness Matrix (`serverMode`, editions, player lifecycle, state/presentation, platform). |
| **§4** Exclusive Supported Minecraft Versions | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §4 (§§4.1–4.6) | `Preserved unchanged` | Retains Java `26.3`/`777` and Bedrock `26.66`/`2225` exclusivity, canonical version metadata, and migration requirements. |
| **§5** Autonomous Agent Engineering Contract | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §5 (§§5.1–5.7) | `Preserved unchanged` | Retains mandatory lifecycle, autonomous progress, scope discipline, task decomposition, failure recovery, blocker docs, and no-false-completion rules. |
| **§6** Initial Repository Inspection and Baseline Establishment | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §6 (§§6.1–6.4) | `Preserved unchanged` | Retains git inspection, baseline verification, baseline failure handling, and evidence invalidation rules. |
| **§7** Research and Evidence-Based Engineering | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §7 (§§7.1–7.7) | `Preserved unchanged` | Retains evidence hierarchy, research triggers/procedures, reference implementation rules, and IP boundaries; complemented by the V2 7-Tier Parity Reference Hierarchy in [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §27.7 and the Research & Citation Standard in [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §55.29. |

### 4.2 [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) (§§8–14)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§8** Repository Architecture and Dependency Rules | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §8 (§§8.1–8.14) | `Conflicting (resolved)` | Reconciles 9-Layer Acyclic DAG (`core` & `plugin` as `frozenset()` leaf layers; `command` permitted to import `plugin` via `src/command/ext_commands.goose`; `src/native/` C/FFI boundary) verbatim with `tools/cli/check_deps.py`, `ADR-0001`, `ADR-extension-architecture.md`, and `docs/ARCHITECTURE.md`. |
| **§9** Edition Isolation and Authoritative State | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §9 (§§9.1–9.5) | `Clarified` | Preserves single authoritative simulation and zero `src/protocol/*` leakage into domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`); clarifies edition-adapter isolation (§9.2). |
| **§10** SOLID, Clean Code, and Software Design | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §10 (§§10.1–10.16) | `Strengthened` | Preserves §§10.1–10.15 (SOLID, DRY/KISS/YAGNI, DOD, naming, error handling) and adds §10.16 Anti-AI-Slop Policy (banning speculative abstractions, decorative wrappers, and boilerplate churn). |
| **§11** Automatic Refactoring and Technical Debt Management | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §11 (§§11.1–11.8) | `Preserved unchanged` | Retains continuous hygiene inspection, safe cleanup, behavior-preserving refactoring, debt classification, and prohibited refactoring practices. |
| **§12** File Geometry and Complexity Governance | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §12 (§§12.1–12.10) | `Preserved unchanged` | Retains target size guidelines, 2,000-line hard cap (`line_cap_check`), generated-source exceptions, and anti-artificial-splitting rule. |
| **§13** Repository and Directory Hygiene | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §13 (§§13.1–13.5) | `Preserved unchanged` | Retains continuous hygiene, empty-directory cleanup, user-owned data protection, and tool organization. |
| **§14** Anti-Hardcoding and Single Source of Truth | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §14 (§§14.1–14.7) | `Preserved unchanged` | Retains forbidden hardcoding, canonical namespaces, legitimate constants, config discipline, and anti-fixture-hardcoding. |

### 4.3 [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md) (§§15–17, 26)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§15** Goose Language and Compiler Requirements | [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md) §15 (§§15.1–15.11) | `Clarified` | Preserves all 11 compiler rules (no integer suffixes, indexing/lengths, reference binding, conversions, slices, printing, upgrades) and classifies enforcement in the V2 Enforcement Status Matrix. |
| **§16** Goose Memory Model and Resource Ownership | [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md) §16 (§§16.1–16.9) | `Strengthened` | Preserves §§16.1–16.8; expands §16.9 with an explicit execution-domain allocator table separating zero-heap Goose core simulation hotpaths from native C99 sidecars (`src/native/lw_*.c`), `steel_bridge.dll`, and `.rodata` LUTs, banning cross-allocator `free()`. |
| **§17** Native C and FFI Safety | [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md) §17 (§§17.1–17.9) | `Strengthened` | Preserves all 9 subsections; strengthens §17.2 with bijective `src/lw.build` `c_sources` ↔ `src/native/**/*.c` registration enforced by `check_deps.py`, §17.3 with pointer nullability/bounds/alignment/aliasing/lifetime checks, and §17.6 with deterministic native error handling. |
| **§26** Concurrency and Asynchronous Processing | [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md) §26 (§§26.1–26.7) | `Clarified` | Preserves Goose concurrency model, single-threaded authoritative simulation, offloading, bounded queues, cancellation, and verification; mapped in the document's 12-row Enforcement Status Matrix. |

### 4.4 [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) (§§18–20, 25)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§18** Deterministic Simulation and Tick Engineering | [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) §18 (§§18.1–18.8) | `Strengthened` | Preserves 20 TPS tick rate, deterministic ordering, wall-clock/catch-up/replay/numerical determinism; adds explicit enforcement tags per subsection and §18.8 single authoritative simulation & cross-edition observer parity. |
| **§19** World Generation and RNG Exactness | [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) §19 (§§19.1–19.7) | `Clarified` | Preserves exact worldgen, RNG parity discipline, chunk order, final workload, and anti-normalization rules with explicit `Manually Verified` status tags. |
| **§20** Gameplay Correctness | [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) §20 (§§20.1–20.13) | `Strengthened` | Preserves §§20.1–20.12 (movement, physics, damage, containers, commands, mobs/AI, redstone) with enforcement tags and adds §20.13 Cross-Edition Observer Parity, Product Surfaces & Honest Coverage. |
| **§25** Persistence and Data Integrity | [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) §25 (§§25.1–25.6) | `Clarified` | Preserves storage contract, round-trip invariants, corrupted-input handling, migration, crash consistency, and user-world safety with explicit enforcement tags. |

### 4.5 [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) (§§21–24)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§21** Protocol Engineering | [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) §21 (§§21.1–21.8) | `Clarified` | Preserves exclusive target wire discipline (`777`/`2225`), packet lifecycle/absence, recipient correctness, state machines, registry negotiation, codec symmetry, and numeric wire behavior; adds `[CI-Gated]`/`[Manual Review]` tags. |
| **§22** Bedrock, NetherNet, and Authentication | [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) §22 (§§22.1–22.9) | `Clarified` | Preserves official BDS reference, RakNet/NetherNet signaling, transport boundaries, auth, BDS blocker tracking, ResourcePackStack, mushroom mappings (`[Auto-Enforced]`), and statistical verification. |
| **§23** Resource Packs and Client Presentation | [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) §23 (§§23.1–23.7) | `Clarified` | Preserves canonical resource-pack metadata, BossEvent cooldown pack, version discrepancy prevention, quarantined/optional packs, visual parity, and asset licensing with `[Manual Review]` tags. |
| **§24** Security Engineering, Cryptography, Trust Boundaries & Extension Honesty | [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) §24 (§§24.1–24.16) | `Strengthened` | Preserves §§24.1–24.15 (NIST SSDF/OWASP/CWE, untrusted inputs, parser bounds, constant-time crypto, secrets, fuzzing); adds §24.16 Extension Ecosystem Trust Boundaries & 9-Level Compatibility Taxonomy. |

### 4.6 [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) (§§27–33)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§27** Vanilla Oracle Infrastructure | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §27 (§§27.1–27.7) | `Strengthened` | Preserves §§27.1–27.6 (reference binaries, Java/Bedrock control, environment isolation, oracle assets) and adds §27.7 7-Tier Parity Reference Hierarchy. |
| **§28** Differential Testing and Evidence Integrity | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §28 (§§28.1–28.14) | `Preserved unchanged` | Retains harness, state/wire comparison, normalization whitelist & forbidden normalization, anti-test manipulation, negative controls, provenance, and closure rule. |
| **§29** Comprehensive Testing Strategy | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §29 (§§29.1–29.15) | `Strengthened` | Preserves §§29.1–29.14 (testing layers, regression, property/fuzz/differential fuzzing, master/standalone runners, flaky tests) and adds §29.15 Risk-Based Testing & Mandatory Verification Gates. |
| **§30** Registry Coverage and Traceability | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §30 (§§30.1–30.7) | `Strengthened` | Preserves §§30.1–30.6 (coverage categories, mapping, semantics, runtime coverage, tooling, acceptance) and adds §30.7 10-Level Honest Coverage Taxonomy. |
| **§31** Performance Engineering Principles | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §31 (§§31.1–31.10) | `Strengthened` | Preserves §§31.1–31.8 (objectives, profile-first, complexity, locality, caching, network efficiency) and adds §31.9 Zero-Allocation Hotpath Verification and §31.10 Risk-Based Performance Verification. |
| **§32** Rigorous Benchmark Methodology | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §32 (§§32.1–32.16) | `Strengthened` | Preserves §§32.1–32.15 (workload equivalence, isolation, balanced order, warmup, uncertainty, regression thresholds) and adds §32.16 Canonical MSPT/TPS/RSS Baseline Harness (`tools/bench/bench_mspt.py`). |
| **§33** Soak Testing and Operational Stability | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §33 (§§33.1–33.5) | `Preserved unchanged` | Retains final soak requirements, soak workloads, stability metrics, shutdown verification, and failure handling. |

### 4.7 [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) (§§34–45)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§34** Generated Code and Registry Reproducibility | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §34 (§§34.1–34.8) | `Preserved unchanged` | Retains canonical generation, registry generator, native LUT tables, determinism, generated index checks, and reproducibility. |
| **§35** Dependency and Supply-Chain Engineering | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §35 (§§35.1–35.7) | `Preserved unchanged` | Retains dependency selection/review, toolchain pinning, artifact verification, CI dependencies, licenses, and vulnerability review. |
| **§36** Python Tooling Quality | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §36 (§§36.1–36.8) | `Preserved unchanged` | Retains stdlib preference, pathlib safety, subprocess discipline, error handling, structured output, tests, and cross-platform rules. |
| **§37** Mandatory Pre-Commit Verification Gate | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §37 (§§37.1–37.11) | `Strengthened` | Preserves §§37.1–37.10; strengthens §37.4 with `tools/cli/check_governance.py` and adds §37.11 Automated Gate Catalog (`tools/cli/run_ci.py`). |
| **§38** Continuous Integration and CI Security | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §38 (§§38.1–38.11) | `Strengthened` | Preserves all 11 subsections; updates §38.2 guardrails to include `governance_check` (`tools/cli/check_governance.py`). |
| **§39** Automated Quality-Gate Expansion | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §39 (§§39.1–39.6) | `Preserved unchanged` | Retains existing-vs-proposed honesty rule, proportionate gate criteria, fail-closed design, and debt rollout rules. |
| **§40** Ownership Registry and Work-Package Governance | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §40 (§§40.1–40.6) | `Preserved unchanged` | Retains canonical ownership (`tools/cli/wp_status.py`), invariants, updates, WP scope, shared changes, and generated files. |
| **§41** Multi-Agent Development and Isolation | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §41 (§§41.1–41.10) | `Strengthened` | Preserves §§41.1–41.8 (worker isolation, port/temp isolation, binary-build serialization, disjoint write scopes, escalation) and adds §41.9 Agent Operational Safety & Untrusted Content and §41.10 Context Compaction & Handoff Discipline. |
| **§42** Git Workflow and Preservation of Work | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §42 (§§42.1–42.7) | `Clarified` | Preserves git safety, forbidden destructive commands, dirty-tree preservation, explicit staging, atomic commits, and commit authorization; clarifies untracked artifact safety (§42.4). |
| **§43** Commit Message Standard | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §43 (§§43.1–43.7) | `Preserved unchanged` | Retains Conventional Commits format, allowed types, subject/body rules, examples, and breaking-change notation. |
| **§44** Commit, Push, Merge, and Release Lifecycle | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §44 (§§44.1–44.11) | `Clarified` | Preserves commit/branch/merge/push/CI/revert/release lifecycle; clarifies branch/push safety in §44.4. |
| **§45** Repository Artifact Discipline | [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §45 (§§45.1–45.6) | `Preserved unchanged` | Retains prohibited tracked artifacts, generated-source exception, resource-pack archives, config files, ignore rules, and temp resources. |

### 4.8 [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) (§§46–58)

| V1 Section | V2 Location | Classification | Justification & Notes |
|---|---|---|---|
| **§46** Observability and Diagnostics | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §46 (§§46.1–46.5) | `Preserved unchanged` | Retains logging, sensitive-data scrubbing, hot-path overhead limits, metrics, and crash handling. |
| **§47** Automatic README and Documentation Synchronization | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §47 (§§47.1–47.11) | `Preserved unchanged` | Retains automatic doc sync triggers, README responsibilities, same-commit updates, evidence-based status, and DoD integration. |
| **§48** Documentation Architecture and Evidence Records | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §48 (§§48.1–48.8) | `Strengthened` | Preserves §§48.1–48.7 (status categories, large-report handling, ADRs, historical docs, contradiction resolution, link integrity, doc ownership) and adds §48.8 Scoped `AGENTS.md` Anti-Bloat Policy (`<= 150` lines, high-hazard subsystems only, no root rule duplication) & progressive disclosure. |
| **§49** Code Review Requirements | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §49 (§§49.1–49.11) | `Strengthened` | Preserves §§49.1–49.10 (mandatory self-review, independent review, checklists, finding format, approval standard) and adds §49.11 Adversarial Review & Governance Audit Standards (100-point weighted rubric, hard veto rules, `MIGRATION_MAP.md` & `tools/cli/check_governance.py` checks). |
| **§50** Risk Management | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §50 (§§50.1–50.4) | `Preserved unchanged` | Retains risk register, categories, records, and acceptance criteria. |
| **§51** Audit-Based Repository Maintenance Requirements | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §51 (§§51.1–51.10) | `Preserved unchanged` | Retains version-registration, resource-pack, generated-C, geometry, parity-report, CI, ownership, verification-debt, and tool-debt maintenance rules. |
| **§52** Task-Level Definition of Done | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §52 (§§52.1–52.8) | `Preserved unchanged` | Retains complete task-level acceptance gates across implementation, correctness, architecture, quality, memory/security, performance, docs, and repository hygiene. |
| **§53** Project-Wide Definition of Done | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §53 (§§53.1–53.10) | `Preserved unchanged` | Retains project-wide acceptance gates across version, connectivity, gameplay, registry, differential fuzzing, worldgen, architecture, performance, security, and final verification. |
| **§54** Agent Communication and Reporting | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §54 (§§54.1–54.6) | `Preserved unchanged` | Retains concise factual reporting, progress updates, no filler, final report schema, explicit limitations, and handoff requirements. |
| **§55** Foundational Research and Engineering References | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §55 (§§55.1–55.29) | `Strengthened` | Preserves §§55.1–55.28; updates §55.17 (NIST SSDF, OWASP, CWE), §55.26 (Official MC Java `26.3` / BDS `1.26.66.1`), and §55.27 (`pingdotgg/t3code/AGENTS.md`), and adds §55.29 Research & Citation Standard (primary-source hierarchy, reproducibility, observed facts vs. hypotheses). |
| **§56** Continuous Engineering Improvement | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §56 (§§56.1–56.6) | `Clarified` | Preserves §§56.1–56.6; updates §56.5 Zero-loss policy updates to require updating `docs/standards/MIGRATION_MAP.md` and validating via `python tools/cli/check_governance.py`. |
| **§57** Strictly Prohibited Practices | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §57 | `Preserved unchanged` | Retains the exhaustive list of non-negotiable engineering prohibitions. |
| **§58** Mandatory Final Engineering Directive | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §58 | `Preserved unchanged` | Retains the closing binding directive for all repository work. |

---

## 5. §1.4 Architecture & Governance Debt Reconciliation

Per `plan/Add-Agents.md` §1.4 and §2.2, the following repository discrepancies between documentation, ADRs, and automated enforcement were reproduced against HEAD and resolved through evidence-backed alignment:

| ID | Discrepancy Found (V1 State) | Authoritative Evidence | Resolution Applied (V2 State) | Classification |
|---|---|---|---|---|
| **ARCH-01** | [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py) line 2 docstring referenced stale `AGENTS.md Section 2` (which in modularized V1/V2 covers *Exclusive Supported Minecraft Versions*, not the dependency DAG). | `AGENTS.md` §2 defines Minecraft targets (`26.3`/`777`, `26.66`/`2225`); the layered DAG is defined in [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §8. | Updated [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py) line 2 to reference `docs/standards/02-architecture-and-code-design.md (§8)`. Verified zero remaining stale `AGENTS.md Section <N>` references across `docs/standards/01..08`. | `Conflicting (resolved)` |
| **ARCH-02** | Documentation disagreed on `src/command/*` → `plugin` and `src/plugin/*` dependencies: older prose omitted `plugin` from `command`'s allowed imports or described `plugin` inconsistently relative to `ALLOWED_CROSS_LAYER_DEPS` in [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py). | Concrete implementation `src/command/ext_commands.goose` imports `plugin.{types,lifecycle,telemetry}` for read-only `/extensions` inspection; `check_deps.py` lines 29–44 enforce `"core": frozenset()`, `"plugin": frozenset()`, and `"command": frozenset({"core", "plugin", "gameplay", "world", "entity"})` with `DOMAIN_LAYERS` excluding `protocol`. | Reconciled all five canonical artifacts to match implementation and enforcement verbatim: (1) [`tools/cli/check_deps.py`](../../tools/cli/check_deps.py) (`ALLOWED_CROSS_LAYER_DEPS`), (2) [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §8.2, (3) [`docs/adr/ADR-0001-layered-acyclic-dag.md`](../adr/ADR-0001-layered-acyclic-dag.md), (4) [`docs/adr/ADR-extension-architecture.md`](../adr/ADR-extension-architecture.md) §2, and (5) [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md). | `Conflicting (resolved)` |
| **DEBT-01** | V1 standards stated mandatory rules without uniformly distinguishing machine-enforced CI gates from manual review checklists or advisory recommendations, risking implied automation where none existed. | `plan/Add-Agents.md` §2.2 & Phase 15 prohibit implying automated enforcement until implemented and tested. | Added the 5-level Enforcement Status Taxonomy (`Automatically Enforced`, `Manually Verified`, `Recommended`, `Optional`, `Future Proposal`) in [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §1.2 and propagated explicit status tables/tags across [`03-goose-memory-and-ffi.md`](03-goose-memory-and-ffi.md), [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md), [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md), and [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §37.11. | `Consolidated without semantic loss` |

---

## 6. Summary of Engineering Constitution V2 Additions

All V2 additions are strictly additive (zero loss of V1 invariants) and are anchored to single authoritative locations to prevent documentation fragmentation:

| V2 Addition | Authoritative Location | Purpose & Key Capabilities |
|---|---|---|
| **Hybrid Engineering Philosophy + 8 T3 Principles** | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §1.6 | Combines Rule-Driven Engineering (hard invariants & CI gates) with 8 Principle-Driven Engineering heuristics adapted from `pingdotgg/t3code/AGENTS.md` (*Understand before changing*, *Prefer the smallest correct solution*, *Complexity must earn its place*, *Measure twice, implement once*, *Local reasoning over hidden coupling*, *Optimize for reality*, *Design for change without imaginary futures*, *Respect the developer's intent*). |
| **9-Step Engineering Decision Procedure** | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §1.7 | Deterministic conflict-resolution and design workflow from problem scoping and evidence lookup through smallest-correct implementation and gate verification. |
| **Product-Surface Completeness Matrix** | [`01-governance-and-agent-contract.md`](01-governance-and-agent-contract.md) §3.7 (cross-referenced in [`04-simulation-gameplay-and-persistence.md`](04-simulation-gameplay-and-persistence.md) §20.13) | Requires end-to-end verification across all 5 product surfaces: `serverMode` (`java` / `bedrock` / `crossplay`), edition behavior, player lifecycle, authoritative state & presentation, and environment/platform parity. |
| **Anti-AI-Slop Policy** | [`02-architecture-and-code-design.md`](02-architecture-and-code-design.md) §10.16 | Explicitly prohibits speculative abstractions, decorative wrapper layers, redundant boilerplate, shallow comment noise, and artificial file fragmentation. |
| **9-Level Extension Compatibility Taxonomy** | [`05-protocol-bedrock-and-security.md`](05-protocol-bedrock-and-security.md) §24.16 | Enforces honest capability and compatibility reporting across native data-driven packs and supervised IPC sidecars (from `Unsupported` through `Verified Full Compatibility`), prohibiting inflated plugin claims. |
| **7-Tier Parity Reference Hierarchy** | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §27.7 | Ranks authoritative parity evidence from live vanilla Java `26.3` / BDS `26.66` oracle captures down to decompiled/documented references so lower-tier heuristics never override live oracle truth. |
| **10-Level Honest Coverage Taxonomy** | [`06-testing-oracle-and-performance.md`](06-testing-oracle-and-performance.md) §30.7 | Distinguishes registry-level coverage states (from `Unimplemented` and `Stubbed` to `Oracle-Differential Verified` and `Fuzz/Soak Hardened`) to prevent misleading "100% covered" claims. |
| **5 High-Hazard Scoped `AGENTS.md` Files** | Active on disk & routed from [`../../AGENTS.md`](../../AGENTS.md) §5: [`src/native/AGENTS.md`](../../src/native/AGENTS.md), [`src/protocol/AGENTS.md`](../../src/protocol/AGENTS.md), [`src/plugin/AGENTS.md`](../../src/plugin/AGENTS.md), [`src/command/AGENTS.md`](../../src/command/AGENTS.md), [`src/server/AGENTS.md`](../../src/server/AGENTS.md) (governed by [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §48.8) | Targeted local operational-hazard and verification playbooks (`<= 150` lines each) for the 5 highest-risk subsystems without duplicating global policy or weakening root `AGENTS.md`; verified automatically by `tools/cli/check_governance.py`. |
| **Adversarial Governance Audit & Research/Citation Standards** | [`08-docs-review-dod-and-references.md`](08-docs-review-dod-and-references.md) §§49.11, 55.29, 56.5 | Adds the 100-point weighted governance acceptance rubric, hard veto rules, `MIGRATION_MAP.md` / `check_governance.py` audit gates, and primary-source Research & Citation Standard. |
| **Automated Governance Verification (`tools/cli/check_governance.py`)** | Specified in [`07-tooling-ci-and-git-workflow.md`](07-tooling-ci-and-git-workflow.md) §§37.4, 37.11, 38.2 | Machine-verifiable `governance_check` gate validating root `AGENTS.md` & `docs/standards/*` link/routing integrity, zero stale `AGENTS.md Section <N>` references, scoped `AGENTS.md` hygiene, `MIGRATION_MAP.md` presence, and `check_deps.py` docstring/code consistency. |
