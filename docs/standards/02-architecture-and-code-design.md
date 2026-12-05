# LivingWorld-New Engineering Standards — Repository Architecture, Edition Isolation & Code Design

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md) (V2). Sections 8–14: 9-layer acyclic DAG, edition isolation & authoritative state, SOLID/Clean Code & Anti-AI-Slop Policy, refactoring & technical debt, file geometry & 2,000-line cap, repository hygiene, and anti-hardcoding/SSoT.

---

## 8. Repository Architecture and Dependency Rules

### 8.1 Architectural principles

LivingWorld-New follows:

- Information hiding.
- Responsibility-based decomposition.
- High cohesion.
- Low coupling.
- Acyclic dependencies.
- Explicit state ownership.
- Domain isolation.
- Ports-and-adapters boundaries.
- Deterministic simulation.
- Data-oriented design.
- Composition over unnecessary inheritance or abstraction.

Architecture MUST remain appropriate to Goose and native server constraints.

### 8.2 Hard dependency graph (9-Layer Acyclic DAG)

The repository enforces a 9-layer acyclic dependency graph across the 8 Goose source layers (checked verbatim against `ALLOWED_CROSS_LAYER_DEPS` in `tools/cli/check_deps.py`) plus the isolated `src/native/` C/FFI boundary (`src/lw.build`):

| Layer (`src/<layer>/`) | Allowed cross-layer Goose dependencies (`check_deps.py`) | Role / Boundary Notes |
|---|---|---|
| `core` | `frozenset()` (None) | Zero-cross-layer-import leaf layer |
| `plugin` | `frozenset()` (None) | Zero-cross-layer-import leaf layer for plugin contracts & events |
| `gameplay` | `core` | Domain layer (no `protocol` imports) |
| `world` | `core`, `gameplay` | Domain layer (no `protocol` imports) |
| `entity` | `core`, `gameplay`, `world` | Domain layer (no `protocol` imports) |
| `command` | `core`, `plugin`, `gameplay`, `world`, `entity` | Domain layer; `src/command/ext_commands.goose` is the concrete `command -> plugin` boundary |
| `protocol` | `core`, `plugin`, `gameplay`, `world`, `entity`, `command` | Edition adapters (`java`, `bedrock`, `crossplay`) |
| `server` | `core`, `plugin`, `gameplay`, `world`, `entity`, `command`, `protocol` | Top-level runtime orchestration |
| `native` (`src/native/`) | C/FFI leaf boundary (`src/lw.build`) | No `../` or `..\` path escapes; bijective C source manifest |

- Intra-layer imports are permitted only when they do not form a cycle (enforced by full DFS cycle detection across both intra-layer and cross-layer edges).
- Domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) MUST NEVER import `src/protocol/*`.
- The graph MUST remain strictly acyclic; dependencies MUST NOT point upward into higher-level modules.

### 8.3 Automated architecture enforcement

Use the existing checker:

```bash
python tools/cli/check_deps.py
```

Preserve its associated regression tests.

Architecture changes MUST preserve or strengthen its guarantees.

Do not bypass the checker through:

- Hidden imports.
- Renamed namespaces.
- Generated forwarding modules.
- Native shims.
- Dynamic dispatch.
- Indirect dependency tricks.
- Broad exemptions.

### 8.4 Core responsibilities

`src/core/` owns foundational functionality such as:

- Version identity.
- Configuration.
- Logging.
- Access lists.
- Networking primitives.
- Platform abstractions.
- Authentication boundaries.
- Cryptographic integration.

It MUST NOT depend on higher gameplay or protocol layers.

### 8.5 Gameplay responsibilities

`src/gameplay/` owns canonical gameplay rules and definitions, including applicable:

- Block definitions.
- Item definitions.
- Combat policies.
- Experience.
- Enchantments.
- Loot.
- Containers.
- Workstations.
- Crafting.
- Permissions.
- Anti-cheat policy.
- Mechanics configuration.

Use the established `mechanics.mode` distinction for genuine edition-specific behavior.

Do not introduce packet encoding into gameplay modules.

### 8.6 World responsibilities

`src/world/` owns:

- World state.
- Authoritative ticks.
- Chunks.
- Chunk sections.
- Dimensions.
- Biomes.
- World generation.
- Lighting.
- Fluids.
- Random ticks.
- Scheduled ticks.
- Redstone.
- Pistons.
- Block interactions.
- Weather.
- Persistence.
- World conversion.

Preserve the established SteelMC native Overworld integration and applicable Nether/End generators unless changed through an approved architecture decision.

### 8.7 Entity responsibilities

`src/entity/` owns:

- Players.
- Mobs.
- Vehicles.
- Entity lifecycle.
- Movement.
- AI.
- Pathfinding.
- Spatial indexing.
- Combat simulation.
- Damage.
- Item drops.
- Projectiles.
- Falling blocks.
- Explosions.
- Semantic sound and particle events.
- Entity state.

Semantic events may originate in domain modules.

Edition-specific packet construction and delivery belong in protocol adapters.

### 8.8 Command responsibilities

`src/command/` owns:

- Command registration.
- Parsing.
- Selectors.
- Permission-aware execution.
- Dispatch.
- Gamerules.
- Scoreboards.
- Advancements.
- Recipe-book operations.
- Administrative command behavior.

Keep command execution separate from wire representation.

### 8.9 Protocol responsibilities

`src/protocol/` owns:

- Java packet encoding and decoding.
- Bedrock packet encoding and decoding.
- Connection state machines.
- Protocol-specific sessions.
- Wire synchronization.
- Registry negotiation.
- Java–Bedrock mappings.
- Resource-pack negotiation.
- Cross-play relay.
- Client presentation.
- SkinBridge.
- NetherNet.
- Applicable RakNet paths.
- Compression and framing integration.

Do not move canonical simulation into protocol handlers merely to simplify a packet response.

### 8.10 Server responsibilities

`src/server/` owns:

- Runtime orchestration.
- Server lifecycle.
- Connection integration.
- Tick scheduling.
- Runtime coordination.
- Shutdown.
- Server-facing presentation.

Do not allow orchestration to become an alternative gameplay implementation.

### 8.11 Plugin responsibilities

`src/plugin/` owns isolated plugin contracts and event abstractions.

Maintain its dependency restrictions.

Do not introduce an uncontrolled plugin execution mechanism that bypasses authoritative validation.

### 8.12 Native responsibilities

`src/native/` owns justified native integration:

- Operating-system shims.
- Cryptographic boundaries.
- DTLS integration.
- SteelMC integration.
- Required generated native tables.

Native C MUST NOT become a parallel implementation of ordinary gameplay logic.

### 8.13 Tooling responsibilities

Preserve existing subsystem organization:

- `tools/cli/`
- `tools/codegen/`
- `tools/difftest/`
- `tools/bench/`
- `tools/oracle/`
- Existing work-package tooling under `tools/wp/`.

New tooling MUST belong to a coherent subsystem.

Do not introduce loose root-level utilities under `tools/`.

### 8.14 Entrypoints

Preserve:

- `livingworld.goose`
- `src/lw.goose`
- `tests/run_tests.goose`

Test executable entrypoints belong under `tests/`.

Do not place test entrypoints inside production source directories.

---

## 9. Edition Isolation and Authoritative State

### 9.1 One authoritative simulation

LivingWorld-New MUST maintain one authoritative gameplay simulation.

Canonical state MUST have one authoritative owner.

Do not introduce independent Java and Bedrock world states.

### 9.2 Forbidden domain dependencies and edition-adapter isolation

Domain modules (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) MUST NOT import `src/protocol/`.

Within `src/protocol/`, edition adapters MUST preserve strict isolation across `java` (`src/protocol/java/`, `src/protocol/java_packets/`), `bedrock` (`src/protocol/bedrock/`, `src/protocol/bedrock_packets/`), and `crossplay` (`src/protocol/crossplay/`): Java-only and Bedrock-only modules MUST NOT couple directly to each other's wire formats; cross-edition coordination belongs in `src/protocol/crossplay/` over shared domain state and semantic events.

Domain modules MUST NOT contain:

- Java packet IDs.
- Bedrock packet IDs.
- Wire-specific packet structures.
- Runtime palette conversions.
- NetherNet framing.
- RakNet framing.
- Edition-specific serialization.
- Client-specific packet emission workarounds.

### 9.3 Semantic events

Domain modules MAY produce semantic events representing:

- Damage.
- Death.
- Movement.
- Block updates.
- Inventory changes.
- Entity lifecycle.
- Sounds.
- Particles.
- Animations.
- Other gameplay outcomes.

Protocol adapters determine the correct wire representation and recipient behavior.

Semantic events MUST NOT embed unnecessary protocol-specific assumptions.

### 9.4 State ownership

Every mutable subsystem MUST identify:

- The authoritative owner.
- Mutation boundaries.
- Read interfaces.
- Lifecycle.
- Valid transitions.
- Synchronization requirements.
- Persistence responsibility.
- Cache invalidation.

Avoid duplicated authoritative values.

Derived state MUST have a documented derivation and invalidation strategy.

### 9.5 Temporal correctness

Ordering is part of gameplay behavior.

Do not change:

- Damage eligibility order.
- Tick boundaries.
- Neighbor update order.
- Entity tracking order.
- Motion dispatch.
- Scheduled update priorities.
- Synchronization timing.

unless the change is supported by authoritative evidence or a documented approved non-vanilla policy.

---

## 10. SOLID, Clean Code, and Software Design

### 10.1 General quality requirements

All handwritten code MUST be:

- Valid.
- Correct.
- Readable.
- Cohesive.
- Maintainable.
- Testable.
- Reviewable.
- Consistent with the project's architecture.
- Appropriate to the language.
- Supported by relevant verification.

Compilation is necessary but insufficient.

### 10.2 Single Responsibility Principle

A module SHOULD encapsulate one coherent responsibility or design decision.

A module should have a clear reason to change.

Avoid combining:

- Packet decoding.
- Gameplay mutation.
- Persistence.
- Configuration parsing.
- Logging.
- Presentation.

inside a single unrelated implementation unit.

Do not interpret single responsibility as a requirement to create one function per file.

### 10.3 Open/Closed Principle

Use stable extension boundaries for demonstrated variation.

Do not require widespread modifications to unrelated modules when adding an operation within an established extension contract.

Do not introduce extension systems for hypothetical future Minecraft versions.

Avoid speculative generalization.

### 10.4 Liskov Substitution Principle

Replaceable implementations MUST preserve their documented contracts.

This applies to:

- Gameplay policies.
- Adapters.
- Storage implementations.
- Codec implementations.
- Reference interfaces.
- Alternative algorithms.

Preserve:

- Preconditions.
- Postconditions.
- Invariants.
- Error semantics.
- Resource ownership.
- Observable behavior.

Do not claim two implementations are interchangeable when they produce different authoritative outcomes.

### 10.5 Interface Segregation Principle

Expose narrow, task-appropriate contracts.

Consumers SHOULD NOT depend on unrelated functionality.

Avoid giant context structures and general-purpose interfaces that expose unnecessary mutable state.

Use explicit contracts at module boundaries.

### 10.6 Dependency Inversion Principle

High-level policies MUST NOT depend on replaceable external wire details.

Use suitable dependency boundaries.

Do not introduce a dependency-injection framework merely to imitate enterprise architecture.

Prefer explicit dependency passing where Goose and the actual design support it.

### 10.7 DRY

Centralize genuinely shared domain knowledge.

Examples include:

- Canonical registry identities.
- Shared validation.
- Common gameplay invariants.
- Protocol mappings.
- Configuration defaults.
- Reusable mathematical operations.

Do not abstract unrelated code merely because it currently looks similar.

Two operations with different reasons to change may remain separate.

### 10.8 KISS

Prefer the simplest correct solution.

Do not add:

- Unnecessary layers.
- Excessive callbacks.
- Speculative plugin systems.
- Redundant wrappers.
- Unnecessary dynamic dispatch.
- Complex configuration mechanisms.
- Overly generic utilities.

Complexity requires a demonstrated purpose.

### 10.9 YAGNI

Do not implement requirements that do not exist.

This includes:

- Unsupported edition versions.
- Hypothetical future protocols.
- Unrequested extension points.
- Speculative deployment systems.
- Premature abstractions.

Implement real requirements completely before considering hypothetical future work.

### 10.10 Information hiding

Hide unstable implementation details behind appropriate module boundaries.

Expose meaningful operations rather than unrestricted internal representation.

Do not expose internal structures solely for convenient cross-module mutation.

### 10.11 Data-oriented design

Use data-oriented techniques where appropriate to the actual workload.

Evaluate:

- Contiguous data.
- Cache locality.
- Compact representations.
- Stable-index storage.
- Reduced pointer chasing.
- Batched processing.
- Hot/cold field separation.
- Sparse representations.

Do not force every subsystem into an ECS or structure-of-arrays architecture.

Select the layout using correctness requirements and actual measurements.

### 10.12 Naming conventions

Names MUST describe domain intent.

Use consistent Goose and repository conventions.

Avoid:

- Misleading names.
- Unexplained abbreviations.
- Unnecessary type prefixes.
- Ambiguous units.
- Generic names for important domain state.
- Different names for identical concepts.

Express units where relevant:

- `timeout_ms`
- `remaining_ticks`
- `packet_length`
- `distance_squared`
- `velocity_per_tick`
- `max_connections`

Short local names are acceptable within small, obvious mathematical or iteration scopes.

### 10.13 Function design

Functions SHOULD have:

- A coherent purpose.
- Explicit inputs.
- Predictable outputs.
- Clear mutation behavior.
- Appropriate validation.
- Documented non-obvious invariants.
- Consistent errors.

Avoid:

- Excessive nesting.
- Multiple unrelated responsibilities.
- Hidden global mutation.
- Long boolean-flag parameter lists.
- Redundant calculations.
- Difficult-to-follow temporal coupling.

Extract helpers when they improve correctness, clarity, or reuse.

Do not extract trivial functions that obscure an otherwise understandable algorithm.

### 10.14 Comments

Comments SHOULD explain:

- Why a decision exists.
- Why vanilla behavior appears unusual.
- Protocol requirements.
- Ownership.
- Lifetime.
- Numerical precision.
- Tick ordering.
- Mathematical assumptions.
- Performance trade-offs.
- Evidence provenance.

Avoid comments that merely repeat syntax.

Update stale comments when behavior changes.

Do not add excessive decorative comments or AI-generated narration.

### 10.15 Error handling

Handle failures according to their actual recovery semantics.

Expected external errors MUST NOT cause uncontrolled crashes.

Internal invariant violations SHOULD be detected early.

Preserve meaningful diagnostic context.

Do not:

- Ignore return values.
- Swallow errors.
- Return fabricated success.
- Retry indefinitely.
- Introduce silent fallback behavior that hides defects.
- Continue running corrupted authoritative state.

### 10.16 Anti-AI-Slop Policy

All handwritten code, tests, tooling, and documentation MUST reject low-signal, generative boilerplate ("AI slop"). Every added line MUST earn its place through concrete domain, protocol, correctness, or verification value.

The following practices are strictly prohibited:

- **Boilerplate wrappers:** Trivial pass-through functions, redundant adapter layers, or ceremonial helper classes that add indirection without encapsulating a real invariant or boundary.
- **Speculative abstractions:** Unrequested extension hooks, generic plugin frameworks, or multi-version compatibility shims built for hypothetical future Minecraft versions or unstated requirements.
- **Fake placeholders and stubs:** `TODO` stubs, no-op handlers, hardcoded happy-path return values, or mock implementations committed as if a feature were implemented.
- **Dead fallbacks:** Unreachable branches, silent fallback defaults that mask parse/protocol/simulation defects, or legacy compatibility paths left behind after replacement.
- **Unverified claims:** Asserting parity, passing tests, build health, or performance improvements in comments, commit messages, or docs without executed verification evidence.
- **Comment bloat:** Decorative ASCII banners, redundant docblocks, or narrative comments that merely restate obvious code syntax instead of explaining non-obvious invariants, vanilla quirks, or ownership rules.

---

## 11. Automatic Refactoring and Technical Debt Management

### 11.1 Automatic refactoring obligation

Agents MUST proactively inspect affected implementation for maintainability defects.

Do not wait for an explicit refactoring request when a relevant defect can be safely corrected within the authorized task.

### 11.2 Required hygiene inspection

Inspect for:

- Dead code.
- Unreachable branches.
- Unused imports.
- Unused variables.
- Unused functions.
- Obsolete constants.
- Duplicate domain logic.
- Duplicate packet mapping.
- Redundant adapters.
- Redundant forwarding functions.
- Excessive nesting.
- Oversized files.
- Misleading names.
- Obsolete comments.
- Invalid dependency direction.
- Stale configuration.
- Unnecessary allocation.
- Unnecessary copying.
- Superseded compatibility paths.
- Unregistered tests.
- Obsolete fixtures.
- Stale generated source.
- Broken documentation links.
- Missing ownership assignments.

### 11.3 Safe cleanup

Before removing code:

- Identify all callers.
- Inspect indirect registration.
- Inspect generated dispatch.
- Inspect configuration-dependent usage.
- Inspect tests.
- Inspect external contracts.
- Inspect platform-specific usage.

A symbol appearing unused in one configuration does not prove it is globally unused.

### 11.4 Behavior-preserving refactoring

Before substantial refactoring:

1. Establish a baseline.
2. Identify observable contracts.
3. Ensure relevant regression coverage.
4. Record existing performance evidence where relevant.

After refactoring:

1. Run relevant unit and integration tests.
2. Compare observable behavior.
3. Re-run differential scenarios where applicable.
4. Re-measure performance-sensitive paths.
5. Verify ownership and architecture.
6. Synchronize documentation.

### 11.5 Separation of changes

Large moves and renames SHOULD be separated from unrelated logic changes.

Prefer independently reviewable commits when practical.

Do not disguise a behavior change as a refactor.

### 11.6 Technical debt classification

Classify technical debt by impact:

- Correctness.
- Security.
- Performance.
- Architecture.
- Maintainability.
- Tooling.
- Documentation.
- Test coverage.
- Operational reliability.

Prioritize actual risk rather than superficial stylistic preferences.

### 11.7 Technical debt resolution

Correct relevant low-risk debt during ordinary implementation.

For larger unrelated debt:

- Record the affected code.
- Explain the problem.
- Provide evidence.
- Identify a safe refactoring strategy.
- Create an appropriate separate work item when authorized.

Do not introduce repository-wide churn to satisfy a narrow bug fix.

### 11.8 Prohibited refactoring practices

Do not:

- Delete supported functionality to reduce complexity.
- Remove difficult tests.
- Replace real algorithms with placeholders.
- Hide errors behind wrappers.
- Introduce arbitrary file splitting.
- Move all shared logic into a generic `utils` directory.
- Refactor proven hot paths without measuring relevant regressions.
- Rewrite an entire subsystem merely because a different style is preferred.

---

## 12. File Geometry and Complexity Governance

### 12.1 Source file size

Handwritten implementation files MUST remain manageable.

Use the following review bands:

| Physical source lines | Policy |
|---|---|
| Up to 300 | Preferred for naturally small cohesive modules |
| 301–500 | Normal cohesive module |
| 501–800 | Review responsibilities and cohesion |
| 801–1,000 | Explicit refactoring assessment |
| 1,001–1,500 | Evaluate meaningful decomposition |
| 1,501–2,000 | Strong justification and decomposition review |
| Above 2,000 | Prohibited for files covered by the mandatory source cap |

These are project policies, not universal scientific thresholds.

### 12.2 Existing mandatory hard cap

Preserve the existing 2,000-line cap for handwritten:

- `.goose`
- `.c`
- `.h`

files under `src/`.

The existing local CI runner enforces these file categories.

Keep the remote workflow consistent with applicable local policy.

### 12.3 Generated-source exceptions

Genuinely generated artifacts MAY exceed handwritten-source limits when:

- The generator is identifiable.
- Inputs are authoritative.
- Regeneration is reproducible.
- Manual modification is prohibited.
- The exception is explicitly scoped.

Existing generated LUTs under `src/native/data/` are not ordinary handwritten source.

Do not grant broad generated-code exemptions to handwritten implementations.

### 12.4 Tests and tooling

New handwritten test and tooling files SHOULD remain below 2,000 lines.

Existing oversized files require incremental responsibility-based assessment.

Known large-file examples from the audited codebase include:

- `tools/bench/bench_mspt.py`
- `tests/test_crossplay.goose`

These are refactoring candidates, not authorization for destructive rewrites.

Inspect current sizes before acting.

Split large harnesses by coherent responsibilities such as:

- Workload generation.
- Process management.
- Capture.
- Protocol handling.
- Metrics.
- Comparison.
- Reporting.
- Fixture management.

Preserve existing command-line contracts.

### 12.5 No further unjustified growth

Existing oversized files MUST NOT continue growing without an explicit engineering assessment.

Prefer moving new independent responsibilities into coherent modules.

Do not worsen technical debt merely because an existing file already exceeds the preferred size.

### 12.6 Function complexity

Review functions exhibiting:

- Approximately 50–80 or more substantive lines.
- More than three or four meaningful nesting levels.
- Excessive branching.
- Multiple independent responsibilities.
- Excessive mutable local state.
- Difficult-to-follow state transitions.
- Repeated validation.
- Numerous unrelated outputs.

These thresholds trigger review, not mechanical extraction.

### 12.7 Complexity metrics

Where useful, assess:

- Cyclomatic complexity.
- Cognitive complexity.
- Nesting depth.
- Fan-in and fan-out.
- Coupling.
- Cohesion.
- Change frequency.
- Defect history.

Do not optimize metrics while making the code less understandable.

### 12.8 Specialized kernels

Large but naturally cohesive algorithms MAY require specialized organization.

Examples include:

- Protocol state machines.
- Numeric kernels.
- Bit-packing.
- Chunk-section storage.
- Generated lookup data.

Document the justification and preserve the applicable hard cap.

### 12.9 Readability

Keep lines within approximately 120 characters where practical.

Use the official formatter.

Do not compress code formatting to evade line-count policies.

### 12.10 Artificial splitting

The following are prohibited:

- Numbered continuation files without semantic responsibility.
- Arbitrary line-boundary splitting.
- Meaningless forwarding modules.
- Generated wrappers used to conceal handwritten complexity.
- Minification of handwritten source.
- Duplicate implementations introduced to reduce individual file sizes.

---

## 13. Repository and Directory Hygiene

### 13.1 Continuous hygiene

Inspect affected directories for obsolete or unnecessary content.

Maintain a coherent project layout.

Do not leave:

- Temporary scripts.
- Abandoned experiments.
- Duplicate generators.
- Obsolete fixtures.
- Unused placeholder files.
- Unregistered utilities.
- Stale configuration templates.
- Unexplained generated outputs.

### 13.2 Empty directories

Remove empty directories only after verifying they are not required by:

- Runtime operation.
- Build tooling.
- Package discovery.
- Tests.
- Resource-pack loading.
- Generated output.
- Deployment.
- Documentation.
- User workflows.

Intentionally empty runtime directories MAY remain.

The optional `packs/` location SHOULD remain empty by default.

### 13.3 User-owned data

Never delete unrelated:

- World saves.
- User configuration.
- Local assets.
- Diagnostic captures.
- Worker scratch data.
- Private test fixtures.
- Existing uncommitted changes.

### 13.4 Tool organization

Keep scripts inside established tooling subdirectories.

Do not create loose `.goose` or `.py` files directly under `tools/`.

Reuse existing helpers rather than duplicating process, network, fixture, or report infrastructure.

### 13.5 Automated hygiene

Extend automated hygiene checks where justified.

Checks SHOULD distinguish:

- Required source.
- Generated source.
- Build artifacts.
- Intentional placeholders.
- Runtime directories.
- Private local data.

Do not implement deletion automation without safe scope validation and appropriate review.

---

## 14. Anti-Hardcoding and Single Source of Truth

### 14.1 Forbidden hardcoding

Do not embed unexplained:

- Block-state IDs.
- Item IDs.
- Entity IDs.
- Runtime palette IDs.
- Packet IDs.
- Protocol versions.
- Registry indexes.
- Gameplay coefficients.
- Cooldown values.
- Damage intervals.
- Physics constants.
- Timing values.
- Resource-pack metadata.
- Network limits.
- Absolute machine-specific paths.
- Credentials.
- Test outcomes.

### 14.2 Canonical namespaces

Use existing canonical namespaces where applicable:

- `blocks::*`
- `item::*`
- `version::current()`
- `java_packets::*`
- `bedrock_packets::*`
- `blockconv::*`

Do not maintain competing identifier tables.

### 14.3 Legitimate constants

Use named constants for meaningful:

- Protocol invariants.
- Mathematical values.
- Vanilla gameplay rules.
- Resource budgets.
- Configuration defaults.
- Verified engineering thresholds.

A constant MUST have appropriate provenance when its value is not self-evident.

Ordinary structural literals such as zero, one, or simple array indices MAY remain literal.

### 14.4 No configuration overengineering

Do not turn every literal into a runtime configuration option.

Fixed vanilla rules should remain fixed when they are part of the supported behavior.

Configurable product policies MUST be explicit and validated.

### 14.5 Configuration

Runtime configuration MUST have:

- Canonical ownership.
- Centralized defaults.
- Typed representation where supported.
- Input validation.
- Documented valid ranges.
- Explicit incompatible combinations.
- Predictable fallback behavior.
- Accurate documentation.

Do not silently ignore invalid configuration.

### 14.6 Environment configuration

Use appropriate environment variables or approved secret management for credentials.

Do not commit machine-specific absolute paths.

Do not assume the developer's local drive layout is universal.

### 14.7 Anti-fixture-hardcoding

Never implement behavior by matching:

- Test names.
- Known oracle fixture identifiers.
- Specific benchmark player names.
- Specific test seeds.
- Fixture coordinates.
- Expected test output strings.

unless the condition represents a genuine, independently verified product rule.

A correct implementation MUST work beyond the fixture used to discover it.
