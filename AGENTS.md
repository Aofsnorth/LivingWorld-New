# LivingWorld-New — Engineering Constitution V2 (`AGENTS.md`)

> Executive Engineering Constitution & Agent Routing Index for **LivingWorld-New** (native cross-edition Minecraft dedicated server in Goose + isolated C/FFI).
> Full normative specifications (§§ 0–58) live in [`docs/standards/`](docs/standards/) and MUST be read on demand before modifying the corresponding subsystem.

---

## 1. Hybrid Engineering Philosophy

LivingWorld-New combines four mutually reinforcing disciplines: **Rule-Driven** (hard invariants enforced by CI/guardrails), **Principle-Driven** (adapted from `pingdotgg/t3code/AGENTS.md`), **Evidence-Driven** (authoritative vanilla oracle/bytecode/differential proof), and **Research-Driven** (verify before guessing).

### Eight Guiding Principles
1. **Understand before changing** — Read callers, invariants, tests, and contracts; fix root causes, not symptoms.
2. **Prefer the smallest correct solution** — Pick the least complex design that satisfies real requirements.
3. **Complexity must earn its place** — Every abstraction, layer, cache, or dependency requires concrete justification.
4. **Measure twice, implement once** — Establish constraints and acceptance criteria with evidence, not confidence.
5. **Local reasoning over hidden coupling** — Keep state ownership, mutations, and side effects explicit.
6. **Optimize for reality** — Profile real workloads; never optimize hypothetical bottlenecks or sacrifice correctness.
7. **Design for change without designing imaginary futures** — Support known contracts; reject speculative infrastructure.
8. **Respect the developer's intent** — Solve what is actually needed; never expand scope into unrelated rewrites or revert unrelated contributor changes.

### Normative Language & Enforcement Status Legend
- `MUST` / `MUST NOT`: mandatory · `SHOULD` / `SHOULD NOT`: justified default · `MAY`: optional.
- **Precedence**: Platform/security/legal > Explicit owner instructions > Root `AGENTS.md` > `docs/standards/*.md` & scoped `AGENTS.md` > ADRs/contracts > Existing conventions.
- **Enforcement Status**: **`[ENFORCED]`** automatically enforced in CI/guardrails · **`[MANUAL]`** mandatory via code review/audit · **`[RECOMMENDED]`** justified engineering default · **`[OPTIONAL]`** selective workflow (`MAY`) · **`[PROPOSED]`** future proposal, not yet active/binding.

---

## 2. Priority Hierarchy & Exclusive Minecraft Targets

Every contribution MUST follow this priority order:
1. **Exact vanilla behavioral parity** (highest product-engineering priority).
2. **Measured performance & bounded resource consumption** (second priority; `<= 5%` regression threshold).
3. **Architecture, maintainability, and code quality** (third priority).
4. **Security, memory safety, data integrity, correctness, and legal compliance** constrain every priority above.

LivingWorld-New targets **exclusively** one Java version and one Bedrock version at a time (no snapshots, prereleases, previews, or legacy multi-version branches) `[ENFORCED]`:

| Edition | Version | Protocol | Key Metadata | Authoritative Reference |
|---|---|---|---|---|
| **Java Edition** | `26.3` (*Wilderness Bound*) | `777` | DataVersion `5023`, Data Pack `121.0`, Resource Pack `97.1` | Official Java `26.3` server & extracted registries/JAR |
| **Bedrock Edition** | `26.66` (`1.26.66`) | `2225` | Official BDS `1.26.66.1` | [`Mojang/bedrock-protocol-docs`](https://github.com/Mojang/bedrock-protocol-docs) (`v1.26.66`) |

- Canonical version constants live in `src/core/version.goose` and generated manifests—never duplicate version literals.

---

## 3. Architecture, File Geometry & Anti-AI-Slop Guardrails

### Reconciled 9-Layer Hard Acyclic DAG `[ENFORCED]`
Verified verbatim by `tools/cli/check_deps.py` (cross-layer rules + full intra/cross-layer DFS cycle check + `src/lw.build` native manifest):
- **Leaf layers (zero cross-layer imports):** `core` (`frozenset()`), `plugin` (`frozenset()`).
- **Domain layers (MUST NEVER import `src/protocol/*`):**
  - `gameplay` -> `{core}`
  - `world` -> `{core, gameplay}`
  - `entity` -> `{core, gameplay, world}`
  - `command` -> `{core, plugin, gameplay, world, entity}` (`src/command/ext_commands.goose` is the `command -> plugin` boundary)
- **Adapters & orchestration:** `protocol` -> `{core, plugin, gameplay, world, entity, command}` (`java`, `bedrock`, `crossplay` isolated); `server` -> all preceding layers.
- **Native C/FFI leaf (`src/native/`):** Bijective `src/lw.build` manifest; no `../` or `..\` escapes; no parallel gameplay logic.

### Core Invariants & Quality Rules
- **One authoritative simulation `[MANUAL]`:** Shared gameplay rules live in domain layers; never diverge Java vs. Bedrock simulation or leak wire formats into domain modules.
- **Product-surface completeness `[MANUAL]`:** A fix is incomplete if it only works on one edition, one command path, or one synthetic fixture.
- **2,000-line hard cap `[ENFORCED]`:** Handwritten `.goose`/`.c`/`.h` files under `src/` MUST NOT exceed **2,000 physical lines** (`<= 500` preferred, `501–800` review cohesion, `801–2,000` assess decomposition; scoped exception only for generated LUTs under `src/native/data/`). Oversized tests/tools MUST NOT grow without decomposition assessment.
- **Anti-AI-Slop Policy `[MANUAL]`:** Reject boilerplate pass-through wrappers, speculative abstractions, `TODO`/no-op stubs, dead fallbacks, unverified parity/test claims, and comment bloat restating obvious syntax.
- **Operational safety `[MANUAL]`:** Never run destructive commands against user worlds or unrelated worktrees; isolate ports/scratch dirs/processes; keep temporary artifacts and binaries out of tracked Git state.

---

## 4. Mandatory Verification Gates

Run the full pre-commit gate (including `py -X utf8 -u tools/cli/run_ci.py` with no skip flags) before any verified commit or release; `--skip-standalone-tests` is allowed only during fast intermediate iteration (never weaken assertions or claim verification on an altered tree):

```bash
# Fast intermediate iteration only (NOT a final pre-commit/release gate)
py -u tools/cli/check_governance.py
py -u tools/cli/check_deps.py --root .
py -X utf8 -u tools/cli/run_ci.py --skip-standalone-tests

# Full pre-commit gate (Goose format, check, tests, build, full CI, indexes, ownership)
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
goose build -o livingworld.exe livingworld.goose   # or `-o livingworld` on Linux/macOS
python -X utf8 tools/cli/run_ci.py
python tools/codegen/gen_indexes.py --check
python -X utf8 tools/cli/wp_status.py --check-ownership
```

---

## 5. On-Demand Documentation Routing

**Context discipline**: Load **only** the standard(s) and scoped `AGENTS.md` relevant to the files you are touching.

### Core Engineering Standards (`docs/standards/`)

| When Working On | Standard Document | Scope |
|---|---|---|
| Governance, priorities, version migration, research/evidence rules, agent lifecycle | [`docs/standards/01-governance-and-agent-contract.md`](docs/standards/01-governance-and-agent-contract.md) | §§ 0–7 |
| 9-layer DAG, edition isolation, SOLID/Clean Code, Anti-AI-Slop, 2,000-line cap, SSoT | [`docs/standards/02-architecture-and-code-design.md`](docs/standards/02-architecture-and-code-design.md) | §§ 8–14 |
| Goose compiler rules, memory ownership, native C / FFI safety, concurrency | [`docs/standards/03-goose-memory-and-ffi.md`](docs/standards/03-goose-memory-and-ffi.md) | §§ 15–17, 26 |
| Tick loop, deterministic simulation, worldgen/RNG, gameplay parity, persistence | [`docs/standards/04-simulation-gameplay-and-persistence.md`](docs/standards/04-simulation-gameplay-and-persistence.md) | §§ 18–20, 25 |
| Java/Bedrock packets, NetherNet/auth, resource packs, security & trust boundaries | [`docs/standards/05-protocol-bedrock-and-security.md`](docs/standards/05-protocol-bedrock-and-security.md) | §§ 21–24 |
| Vanilla oracle, differential testing, test strategy, registries, performance & soak | [`docs/standards/06-testing-oracle-and-performance.md`](docs/standards/06-testing-oracle-and-performance.md) | §§ 27–33 |
| Codegen, dependencies, Python tools, CI security, ownership, multi-agent & Git | [`docs/standards/07-tooling-ci-and-git-workflow.md`](docs/standards/07-tooling-ci-and-git-workflow.md) | §§ 34–45 |
| Observability, docs sync, code review, risk/audit, Task/Project DoD, prohibitions | [`docs/standards/08-docs-review-dod-and-references.md`](docs/standards/08-docs-review-dod-and-references.md) | §§ 46–58 |
| Requirement migration audit & V1 -> V2 traceability map | [`docs/standards/MIGRATION_MAP.md`](docs/standards/MIGRATION_MAP.md) | V2 Audit |

### High-Hazard Subsystem `AGENTS.md`

| Subsystem | Scoped Rules | Primary Hazards |
|---|---|---|
| Native C / FFI | [`src/native/AGENTS.md`](src/native/AGENTS.md) | Memory ownership, `lw.build` bijective manifest, generated LUTs |
| Protocol & Crossplay | [`src/protocol/AGENTS.md`](src/protocol/AGENTS.md) | Java/Bedrock isolation, untrusted wire parsing, codec bounds |
| Plugin Contracts | [`src/plugin/AGENTS.md`](src/plugin/AGENTS.md) | Zero-cross-layer leaf invariant, authoritative validation boundary |
| Commands | [`src/command/AGENTS.md`](src/command/AGENTS.md) | `ext_commands.goose` plugin boundary, no wire leaks, permission checks |
| Server Orchestration | [`src/server/AGENTS.md`](src/server/AGENTS.md) | 20 Hz tick ordering, no alternate gameplay logic, graceful shutdown |

---

## 6. Strictly Prohibited Practices (Quick Check)

- Fabricating test results, oracle evidence, parity claims, or benchmark numbers.
- Bypassing verification gates, disabling guardrails, or deleting failing tests to turn CI green.
- Adding unsupported Minecraft versions, legacy shims, or speculative multi-version abstractions.
- Splitting authoritative gameplay rules into divergent Java vs. Bedrock implementations.
- Introducing unsafe C/FFI memory ownership, unchecked network parsing, or unvalidated trust boundaries.
- Destructively resetting or discarding unrelated user/contributor working-tree changes.
- Claiming a task is complete while mandatory checks, builds, docs sync, or acceptance criteria remain unresolved.
