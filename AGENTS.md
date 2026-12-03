# LivingWorld-New — AGENTS.md

> Executive Engineering Constitution & Agent Routing Index for **LivingWorld-New** (native cross-edition Minecraft server in Goose).
> Full normative specifications (Sections 0–58) live in modular documents under [`docs/standards/`](docs/standards/) and MUST be read on demand before modifying the corresponding subsystem.

---

## 1. Priority Hierarchy & Non-Negotiable Contract

Every human and AI-assisted contribution MUST follow this priority order:

1. **Exact vanilla behavioral parity** (highest product-engineering priority).
2. **Performance & bounded resource consumption** (second priority).
3. **Architecture, maintainability, and code quality** (third priority).
4. **Security, memory safety, data integrity, correctness, and legal compliance** constrain every priority above.

### Mandatory Rules

- **Normative language**: `MUST`/`MUST NOT` are mandatory; `SHOULD`/`SHOULD NOT` require technical justification to depart; `MAY` is optional.
- **Instruction precedence**: Platform/security/legal constraints > Explicit repository owner instructions > Root `AGENTS.md` > Applicable `docs/standards/*.md` & subsystem rules > ADRs/contracts > Existing conventions.
- **Evidence over assumptions**: Vanilla parity MUST be backed by authoritative reference evidence (official server/BDS/oracle bytecode, registries, packet schemas, or differential tests). Never fabricate, weaken, or selectively omit verification evidence.
- **One authoritative simulation**: Gameplay logic lives in shared simulation modules—never split gameplay rules per edition or leak wire formats into simulation.
- **Preserve the acyclic DAG**: Respect layered dependencies and edition isolation (`python tools/cli/check_deps.py`).
- **No unnecessary hardcoding or speculative compatibility**: Use single sources of truth (`src/core/version.goose`, generated registries/manifests). Never add legacy-version branches or speculative abstractions.
- **Clean Code & justified refactoring**: Apply SOLID, DRY, KISS, YAGNI, information hiding, and data-oriented design. Refactor within authorized scope when justified; never allow unjustified monolithic handwritten files.
- **Preserve unrelated changes**: Never revert, overwrite, or format unrelated user/contributor edits.
- **Verified atomic commits**: Production code MUST compile and pass all mandatory verification gates before commit. Never mark incomplete, blocked, or unverified work as done.
- **Targeted documentation sync**: Synchronize `README.md` and affected docs automatically when behavior, architecture, contracts, commands, or parity status change (do not churn unrelated docs on trivial internal bugfixes).

---

## 2. Exclusive Supported Minecraft Versions

LivingWorld-New targets **exclusively** one Java version and one Bedrock version at a time. No snapshots, prereleases, previews, or legacy multi-version branches are permitted.

| Edition | Version | Protocol | Key Metadata | Authoritative Reference |
|---|---|---|---|---|
| **Java Edition** | `26.3` (*Wilderness Bound*) | `777` | DataVersion `5023`, Data Pack `121.0`, Resource Pack `97.1` | Official Java `26.3` server & extracted registries/JAR |
| **Bedrock Edition** | `26.66` (`1.26.66`) | `2225` | Official BDS `1.26.66.1` | [`Mojang/bedrock-protocol-docs`](https://github.com/Mojang/bedrock-protocol-docs) (`v1.26.66` revision) |

- Canonical version constants live in `src/core/version.goose` and generated manifests—do not duplicate version literals across unrelated modules.
- Excluded targets include Java `26.4` prereleases, Bedrock `26.70` Preview, Experimental Ice Caves, snapshots, and obsolete protocols.

---

## 3. Architecture & File Geometry Guardrails

- **Hard 2,000-line cap**: Handwritten `.goose`, `.c`, and `.h` files under `src/` MUST NOT exceed **2,000 physical lines** (enforced by CI).
  - Preferred cohesive band: `<= 500` lines; `501–800` review cohesion; `801–2,000` requires decomposition assessment.
  - Existing oversized test/tooling files (e.g., `tools/bench/bench_mspt.py`, `tests/test_crossplay.goose`) MUST NOT grow further without decomposition assessment.
  - Scoped exception: genuinely generated LUTs under `src/native/data/` (never hand-edit generated files).
- **Function complexity**: Review functions exceeding ~50–80 substantive lines or >3–4 nesting levels.
- **Repository hygiene**: Keep temporary artifacts, scratch outputs, and binaries out of tracked Git state unless explicitly authorized.

---

## 4. Mandatory Pre-Commit Verification Gate

Before any normal verified commit, ALL applicable checks MUST pass with zero errors and zero unresolved warnings:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
```

Build native binary (platform-appropriate):

```bash
# Windows
goose build -o livingworld.exe livingworld.goose

# Linux / macOS
goose build -o livingworld livingworld.goose
```

Unified CI & guardrail checks:

```bash
python -X utf8 tools/cli/run_ci.py
python tools/cli/check_deps.py
python tools/codegen/gen_indexes.py --check
python -X utf8 tools/cli/wp_status.py --check-ownership
```

- Focused tests MAY be used during iteration, but NEVER substitute for the full gate.
- Never use skip flags, raise limits to hide violations, remove failing tests, or claim verification on a working tree materially different from the staged commit.

---

## 5. On-Demand Standards Routing (`docs/standards/`)

**Context discipline**: Read **only** the standard document(s) relevant to the files/subsystems you are touching—do not load unrelated standards into context.

| When Working On | Read Standard | Covered Sections |
|---|---|---|
| Governance, priorities, version migration, research/evidence rules, agent lifecycle | [`docs/standards/01-governance-and-agent-contract.md`](docs/standards/01-governance-and-agent-contract.md) | §§ 0–7 |
| Layered DAG, edition isolation, SOLID/Clean Code, refactoring, file caps, SSoT | [`docs/standards/02-architecture-and-code-design.md`](docs/standards/02-architecture-and-code-design.md) | §§ 8–14 |
| Goose compiler rules, memory ownership, native C / FFI safety, concurrency | [`docs/standards/03-goose-memory-and-ffi.md`](docs/standards/03-goose-memory-and-ffi.md) | §§ 15–17, 26 |
| Tick loop, deterministic simulation, worldgen/RNG, gameplay parity, persistence | [`docs/standards/04-simulation-gameplay-and-persistence.md`](docs/standards/04-simulation-gameplay-and-persistence.md) | §§ 18–20, 25 |
| Java/Bedrock packets, NetherNet/auth, resource packs, security & trust boundaries | [`docs/standards/05-protocol-bedrock-and-security.md`](docs/standards/05-protocol-bedrock-and-security.md) | §§ 21–24 |
| Vanilla oracle, differential testing, test strategy, registries, performance/benchmarks/soak | [`docs/standards/06-testing-oracle-and-performance.md`](docs/standards/06-testing-oracle-and-performance.md) | §§ 27–33 |
| Codegen, dependencies, Python tools, pre-commit gate, CI security, ownership, multi-agent & Git workflow | [`docs/standards/07-tooling-ci-and-git-workflow.md`](docs/standards/07-tooling-ci-and-git-workflow.md) | §§ 34–45 |
| Observability, docs sync, code review, risk/audit maintenance, Task/Project DoD, prohibitions & references | [`docs/standards/08-docs-review-dod-and-references.md`](docs/standards/08-docs-review-dod-and-references.md) | §§ 46–58 |

---

## 6. Strictly Prohibited Practices (Quick Check)

- Fabricating test results, oracle evidence, parity claims, or benchmark numbers.
- Bypassing verification gates, disabling guardrails, or deleting failing tests to turn CI green.
- Adding unsupported Minecraft versions, legacy compatibility shims, or speculative multi-version abstractions.
- Splitting authoritative gameplay rules into divergent Java vs. Bedrock implementations.
- Introducing unsafe C/FFI memory ownership, unchecked network input parsing, or unvalidated trust boundaries.
- Destructively resetting or discarding unrelated user/contributor working-tree changes.
- Claiming a task is complete while mandatory checks, builds, or acceptance criteria remain unresolved.
