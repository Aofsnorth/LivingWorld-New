# LivingWorld-New Engineering Standards — Observability, Documentation, Code Review, DoD & References

> Part of the [LivingWorld-New Engineering Constitution V2](../../AGENTS.md). Sections 46–58: Observability, README/doc synchronization, doc architecture & scoped `AGENTS.md` anti-bloat policy, code review & adversarial governance audit standards, risk management, audit maintenance, task/project Definition of Done, communication, foundational references & research/citation standard, continuous improvement, prohibited practices, and final directive.

### Enforcement Status Legend

Per [§1.2 Normative terminology and enforcement status taxonomy](01-governance-and-agent-contract.md#12-normative-terminology-and-enforcement-status-taxonomy), every section in this standard is tagged with its active enforcement status (do not claim a rule is automatically enforced unless a live CI/CLI gate checks it):

- **`Automatically Enforced`**: Verified mechanically by CI, compiler, linter, dependency checker, or test gate (`tools/cli/run_ci.py`, `tools/cli/check_deps.py`, `tools/cli/check_governance.py`, `tools/cli/wp_status.py`, `tools/codegen/gen_indexes.py`, `tests/run_tests.goose`, `.github/workflows/ci.yml`).
- **`Manually Verified`**: Mandatory requirement enforced through code review, oracle inspection, diff audit, or documented evidence when no mechanical gate yet exists.
- **`Recommended`**: Justified engineering default (`SHOULD` / `SHOULD NOT`) followed unless a documented technical reason justifies a better alternative.
- **`Optional`**: Technique or workflow (`MAY`) applied selectively where it adds concrete value.
- **`Future Proposal`**: Planned or candidate governance/tooling improvement not yet active or binding; MUST NOT be treated as a current gate or claimed as implemented.

---

## 46. Observability and Diagnostics

> **Enforcement:** `Manually Verified` (proportionate structured logging, no credential/key/token leakage, bounded metric overhead, crash-handling separation of invariants vs. untrusted input); `Recommended` (diagnostic flags and rate-limited hot-path logging).

### 46.1 Logging

Logs MUST be useful and proportionate.

Include relevant context such as:

- Subsystem.
- Operation.
- Error category.
- Connection.
- Tick.
- Entity identity where appropriate.
- State transition.

### 46.2 Sensitive information

Do not log:

- Credentials.
- Private keys.
- Session tokens.
- Unnecessary personal information.
- Unrestricted sensitive packet payloads.

### 46.3 Hot-path overhead

Avoid excessive logging in performance-critical paths.

Use suitable:

- Log levels.
- Sampling.
- Rate limits.
- Diagnostic flags.
- Bounded buffers.

Do not confuse diagnostic-instrumented performance with ordinary production performance.

### 46.4 Metrics

Expose useful metrics where appropriate:

- Tick duration.
- Connected clients.
- Loaded chunks.
- Entity counts.
- Queue depth.
- Network activity.
- Errors.
- Resource use.

Metric collection MUST have bounded overhead.

### 46.5 Crash handling

Preserve actionable failure information.

Distinguish:

- Internal invariants.
- Malformed external input.
- Operational failure.
- Resource exhaustion.
- Platform failure.

Do not hide corrupted authoritative state behind broad crash suppression.

---

## 47. Automatic README and Documentation Synchronization

> **Enforcement:** `Manually Verified` (proactive `README.md` and affected documentation synchronization, evidence-based status claims, CI revision provenance, pre-commit doc review); `Recommended` (same-commit doc updates and canonical generated summaries); `Automatically Enforced` (root and standards link/routing integrity via `tools/cli/check_governance.py`).

### 47.1 Mandatory automatic updates

Agents MUST proactively inspect and update README.md and all affected documentation without waiting for the repository owner to request it.

Documentation synchronization is a mandatory implementation responsibility.

It is not an optional follow-up task.

### 47.2 Update triggers

Automatically review documentation when modifying:

- Supported features.
- Gameplay behavior.
- Implementation status.
- Minecraft targets.
- Protocol support.
- Transport support.
- Authentication.
- Registry data.
- World generation.
- Resource packs.
- Persistence.
- CLI flags.
- Commands.
- Configuration.
- Default values.
- Installation.
- Build requirements.
- Dependencies.
- Toolchains.
- Architecture.
- Repository structure.
- Testing.
- Verification.
- Benchmarks.
- Performance.
- Security.
- Known limitations.
- Blockers.
- Ownership.
- Work-package status.
- CI workflows.

### 47.3 README responsibilities

README.md MUST accurately represent:

- What the project is.
- Supported targets.
- Actual implemented functionality.
- Actual verified functionality.
- Installation.
- Build instructions.
- Usage.
- Configuration.
- Development workflow.
- Architecture overview.
- Verification status.
- Known limitations.
- Relevant documentation.

Do not confuse planned features with working features.

### 47.4 Required documentation relationships

Synchronize applicable:

- `README.md`
- `docs/PARITY.md`
- `docs/DECISIONS.md`
- `docs/BLOCKERS.md`
- `docs/ARCHITECTURE.md`
- `docs/PROGRESS.md`
- `docs/CODEBASE_HEALTH.md`
- `docs/COVERAGE_REPORT.md`
- `docs/OWNERSHIP.md`
- `docs/RISK_REGISTER.md`
- `docs/VERSION_MIGRATION.md`
- Relevant oracle reports.
- Relevant Bedrock reports.
- Relevant benchmark reports.
- Relevant research documents.
- Relevant ADRs.
- Relevant work-package documents.
- `tools/README.md` where maintained.

Create missing documentation only when it serves a meaningful need.

Do not invent the existence of a document.

### 47.5 Same logical commit

Directly related documentation updates SHOULD accompany the corresponding implementation in the same logical commit.

Do not postpone necessary documentation synchronization until an unrelated future task.

### 47.6 Evidence-based status

Every reported verification result MUST identify the applicable evidence or tested revision.

Do not invent:

- Coverage percentages.
- Benchmark values.
- CI results.
- Parity claims.
- Feature completion.
- Client support.
- Security guarantees.

### 47.7 CI status synchronization

Distinguish current CI from historical CI.

Prefer dynamic badges or revision-specific statements.

Do not retain a hardcoded successful CI status when it is misleading for the current revision.

### 47.8 Canonical data

Where practical, generate machine-verifiable documentation from canonical sources.

Examples include:

- Version matrices.
- Registry statistics.
- Feature inventories.
- Configuration references.
- Test registration.
- Ownership summaries.
- Benchmark tables.

Avoid duplicate manually maintained sources of truth.

### 47.9 No meaningless updates

Do not change README.md merely to satisfy an activity requirement.

If the task does not affect documented information, record that documentation review found no necessary change.

Do not invent changes for the sake of an automatic-update policy.

### 47.10 Documentation review before commit

Before each verified commit, ask:

- Does the change alter a documented behavior?
- Does it introduce or remove a feature?
- Does it affect setup or usage?
- Does it change a limitation?
- Does it invalidate a benchmark?
- Does it change verification status?
- Does it move a documented file?
- Does it alter ownership?
- Does it change configuration?
- Does it change version metadata?

Update affected documentation accordingly.

### 47.11 Definition of Done integration

A task is not complete if its documentation remains materially incorrect, misleading, or outdated.

---

## 48. Documentation Architecture and Evidence Records

> **Enforcement:** `Automatically Enforced` (required governance files, relative link & `#anchor` integrity, root `AGENTS.md` <= 180-line cap, scoped `AGENTS.md` hygiene, and `check_deps.py` docstring alignment via `tools/cli/check_governance.py`); `Manually Verified` (standards routing completeness, precise status taxonomy, ADR recording, contradiction resolution, historical doc labeling); `Recommended` (machine-generated large reports).

### 48.1 Status categories

Use precise status terminology:

| Status | Meaning |
|---|---|
| Unimplemented | Required functionality is absent |
| Implemented | Code exists but complete verification is absent |
| Experimental | Functionality is intentionally under evaluation |
| Partial | Some requirements pass while others remain |
| Blocked | A documented prerequisite prevents completion |
| Verified | Applicable acceptance evidence demonstrates correctness |
| Unsupported | Outside the authorized product scope |

Do not use verified for source existence alone.

### 48.2 Large reports

Large reports such as `docs/PARITY.md` and `docs/COVERAGE_REPORT.md` SHOULD remain queryable and maintainable.

Use:

- Structured source data.
- Generated summaries.
- Stable identifiers.
- Subsystem filtering.
- Reproducible generation.
- Clear evidence references.

Do not discard existing evidence merely to reduce document size.

### 48.3 Architecture Decision Records

Significant architectural changes require an appropriate ADR or decision record.

Include:

- Context.
- Problem.
- Requirements.
- Constraints.
- Alternatives.
- Decision.
- Rationale.
- Consequences.
- Verification.
- Reconsideration conditions.

### 48.4 Historical documentation

Historical reports SHOULD remain clearly identified as historical.

Do not continuously rewrite past measurements as though they represented the current revision.

### 48.5 Contradiction resolution

When code and documentation disagree:

1. Identify the actual implementation.
2. Identify the applicable policy.
3. Identify the authoritative evidence.
4. Determine which document is stale.
5. Correct the discrepancy.

Do not automatically prefer stale README descriptions over verified source and target evidence.

### 48.6 Documentation links

Maintain valid internal references.

When moving files:

- Update links.
- Update tooling paths.
- Update ownership records.
- Update relevant instructions.

### 48.7 Document ownership

Avoid competing documents defining the same mutable policy.

Maintain clear canonical responsibility.

### 48.8 Scoped `AGENTS.md` anti-bloat policy and progressive disclosure

Root `AGENTS.md` is the concise authoritative entry point; `docs/standards/` houses the modular engineering constitution.

**Scoped `AGENTS.md` Anti-Bloat Policy**:

- Do **NOT** create an `AGENTS.md` in every directory mechanically.
- Create a nested/scoped `AGENTS.md` **only** for high-hazard subsystems with genuine local invariants, FFI/security boundaries, or specialized workflows that are not adequately communicated by root `AGENTS.md` and `docs/standards/` (for example: `src/native/`, `src/protocol/`, `src/gameplay/`, `tests/`, or `tools/` when justified).
- Every scoped `AGENTS.md` **MUST** stay concise (`<= 150` lines).
- Every scoped `AGENTS.md` **MUST**:
  - Identify its exact applicable directory/subsystem scope.
  - Reference the authoritative `docs/standards/` document(s) rather than copying global rules.
  - Document only subsystem-specific invariants, local operational hazards, and local verification commands.
  - **NEVER** duplicate root `AGENTS.md` rules or global policies.
  - **NEVER** silently weaken mandatory project-wide requirements.
- Because agent runtimes differ in whether they automatically discover nested instruction files, every active scoped `AGENTS.md` **MUST** also be routed explicitly from root `AGENTS.md`.

**Progressive Disclosure & Single Source of Truth**:

- Agents SHOULD load instructions progressively: (1) Root `AGENTS.md`, (2) applicable scoped `AGENTS.md`, (3) relevant `docs/standards/` file(s), (4) relevant ADRs, tests, and evidence, and (5) additional context only when needed.
- Assign each major contract one authoritative location; other files MUST reference it rather than copying it.
- Do **NOT** embed volatile file counts, test counts, benchmark numbers, or historical commit statuses into permanent normative instructions—keep durable policy separate from living status reports.

---

## 49. Code Review Requirements

> **Enforcement:** `Manually Verified` (mandatory self-review, independent review for high-risk/parity changes, correctness/architecture/security/performance/test/doc checklists, adversarial governance audits); `Automatically Enforced` (mechanical pre-checks via `tools/cli/check_governance.py`, `tools/cli/check_deps.py`, and `tools/cli/run_ci.py`).

### 49.1 Mandatory self-review

Every meaningful change requires self-review.

Inspect the complete diff.

Do not review only the newly written functions.

### 49.2 Independent review

High-risk changes SHOULD receive independent review when available.

Relevant areas include:

- Authentication.
- Cryptography.
- Native memory handling.
- Persistence.
- Protocol parsers.
- Concurrency.
- World generation.
- Registry generation.
- Authoritative state.
- Verification policy.
- Test normalization.
- Release workflow.

### 49.3 Correctness review

Verify:

- Actual requested behavior.
- Preconditions.
- Postconditions.
- State invariants.
- Boundary conditions.
- Error semantics.
- Tick ordering.
- Numerical behavior.
- Reference evidence.

### 49.4 Architecture review

Verify:

- Dependency direction.
- Edition isolation.
- State ownership.
- Module responsibilities.
- Appropriate abstraction.
- File geometry.
- Generated-source boundaries.

### 49.5 Security review

Verify:

- External input validation.
- Buffer bounds.
- Numeric conversion.
- Authorization.
- Resource limits.
- Credential handling.
- Native ownership.
- Failure behavior.

### 49.6 Performance review

Verify:

- Algorithmic implications.
- Hot-path allocations.
- Unnecessary copying.
- Queue behavior.
- Cache correctness.
- Relevant benchmark results.

### 49.7 Test review

Verify:

- Meaningful assertions.
- Test registration.
- Regression coverage.
- Reference evidence.
- Negative controls.
- Isolation.
- Reproducibility.
- No weakened acceptance.

### 49.8 Documentation review

Verify:

- README synchronization.
- Updated configuration documentation.
- Accurate feature status.
- Correct evidence references.
- No fabricated claims.
- Correct file paths.

### 49.9 Review finding format

A meaningful review finding SHOULD identify:

- Location.
- Problem.
- Evidence.
- Severity.
- Impact.
- Recommended correction.

Prioritize correctness and security over cosmetic preferences.

### 49.10 Approval standard

Do not approve a change merely because:

- Formatting is clean.
- The implementation appears plausible.
- Tests were added.
- The agent claims it works.
- The diff is small.

Approval requires applicable verified evidence.

### 49.11 Adversarial review and governance audit standards

Substantial changes to `AGENTS.md`, `docs/standards/`, scoped `AGENTS.md` files, or governance enforcement tooling (`tools/cli/check_governance.py`, `tools/cli/check_deps.py`, `tools/cli/run_ci.py`) MUST undergo an adversarial governance audit before acceptance.

**Mandatory Governance Audit Artifacts & Checks**:

- Verify semantic preservation and requirement traceability against `docs/standards/MIGRATION_MAP.md` (every valid existing mandatory requirement MUST remain discoverable and enforceable with zero silent loss).
- Run `python tools/cli/check_governance.py` (alongside `python tools/cli/check_deps.py` and `python -X utf8 tools/cli/run_ci.py`) to verify link integrity, zero stale `AGENTS.md Section N` references, scoped `AGENTS.md` bounds, and architecture/enforcement alignment.

**Weighted 100-Point Governance Acceptance Rubric**:

| Dimension | Weight |
|---|---:|
| Repository-specific accuracy | 15 |
| Preservation of existing valid requirements | 15 |
| Architectural and code-quality guidance | 10 |
| Principle-driven engineering judgment | 10 |
| Evidence and verification integrity | 10 |
| Security and operational safety | 10 |
| Context efficiency and discoverability | 10 |
| Automated enforcement quality | 10 |
| Multi-agent and Git workflow | 5 |
| Documentation maintainability | 5 |
| **Total** | **100** |

**Adversarial Scoring & Veto Rules**:

- Provide concrete repository evidence for every dimension and explicitly list unresolved deficiencies.
- Do NOT award points merely because keywords appear or a document is long.
- **Hard veto**: Any critical unresolved governance contradiction, lost mandatory requirement, unsafe operational instruction, or broken mandatory gate blocks acceptance regardless of the numerical score.
- **Scenario-based validation**: Validate governance usability against representative engineering scenarios (e.g., missing Java damage feedback, edition-specific protocol mismatch, adding a command within the DAG, refactoring a monolithic file, native crypto validation fix, performance regression, Java-only/Bedrock-only/Crossplay mode checks, dirty working tree handling, failing CI gate). Always distinguish an actual independent agent run from a manual scenario walkthrough.

---

## 50. Risk Management

> **Enforcement:** `Manually Verified` (maintaining `docs/RISK_REGISTER.md`, explicit risk acceptance and mitigation tracking); `Recommended` (standardized risk record structure).

### 50.1 Risk register

Maintain relevant risks using:

`docs/RISK_REGISTER.md`

Do not create conflicting risk inventories unnecessarily.

### 50.2 Risk categories

Consider:

- Correctness.
- Vanilla parity.
- Security.
- Performance.
- Memory.
- Persistence.
- Architecture.
- External dependencies.
- Cross-platform compatibility.
- Verification reliability.
- User data.
- Release integrity.

### 50.3 Risk records

A significant risk SHOULD identify:

- Description.
- Affected subsystem.
- Likelihood.
- Impact.
- Evidence.
- Mitigation.
- Owner.
- Remaining uncertainty.
- Review condition.

### 50.4 Risk acceptance

Do not silently accept critical risks.

An authorized exception does not eliminate the underlying technical limitation.

Document accepted risk explicitly.

---

## 51. Audit-Based Repository Maintenance Requirements

> **Enforcement:** `Automatically Enforced` (old-version grep, 2,000-line file cap, bijective `src/lw.build` C manifest, empty-directory check, and generated C provenance via `tools/cli/run_ci.py`); `Manually Verified` (version-registration review, resource-pack consistency, and periodic maintenance audits).

### 51.1 Purpose

Maintain the repository using actual evidence rather than assumptions about historical implementation.

The audit baseline informing this policy included the public main revision:

`9aa44e2ad05afebf6e62e48ba2137e9a5f437e76`

Historical findings in this section are maintenance targets and examples, not permanent claims about every future revision.

Reverify current state before acting.

### 51.2 Version-registration review

Review existing dynamic version-registration facilities against the exclusive-target policy.

Determine:

- Actual callers.
- Runtime purpose.
- Existing tests.
- Public contracts.
- Whether multiple registered versions are required.
- Whether obsolete compatibility behavior exists.

Do not remove the API solely because its capacity exceeds one.

Remove unnecessary multi-version functionality only when the evidence supports that conclusion.

### 51.3 Resource-pack consistency

Review discrepancies among:

- README.
- AGENTS.md.
- Generator.
- Manifest.
- Runtime metadata.
- Expected hashes.

Establish a canonical metadata contract.

### 51.4 Generated C policy

Maintain explicit distinction between:

- Tracked deterministic generated registry source.
- Temporary compiler-generated C.
- Handwritten native C.

Do not apply contradictory blanket rules.

### 51.5 Source geometry

Continue maintaining handwritten source caps.

Assess oversized existing tests and tools incrementally.

Do not ignore large files merely because they fall outside the original source-only checker.

### 51.6 Large parity reports

Maintain scalable, queryable evidence management.

Avoid duplicated exhaustive handwritten report content.

Preserve traceability and historical evidence.

### 51.7 CI reconciliation

Inspect actual CI status at the intended revision.

Investigate platform-specific failures.

Avoid historical static green-status claims.

### 51.8 Ownership and orchestration

Integrate engineering policy with existing ownership and merge-queue tooling.

Do not create redundant alternative governance systems without justification.

### 51.9 Verification debt

Track unresolved:

- Authenticated BDS oracle access.
- Strict Java packet and tick differences.
- World-generation differences.
- Runtime registry coverage.
- Performance regressions.
- Soak verification.
- Manual retail-client visual verification.

Reconcile the list with actual current reports.

Do not preserve already resolved items as permanent blockers.

### 51.10 Tool enforcement debt

Review missing or partial automated enforcement.

Prioritize:

- Comparator integrity.
- Runtime evidence.
- Security.
- Reproducibility.
- Documentation consistency.
- Performance acceptance.
- Source maintainability.

Implement new gates incrementally and verify them.

---

## 52. Task-Level Definition of Done

> **Enforcement:** `Automatically Enforced` (applicable mechanical build, format, lint, DAG, governance, ownership, and test gates in `tools/cli/run_ci.py`); `Manually Verified` (behavioral parity evidence, doc sync, clean diff, and honest reporting of blockers).

A task is complete only when every applicable requirement below is satisfied.

### 52.1 Implementation

- [ ] Requested functionality is implemented.
- [ ] The actual root cause is understood.
- [ ] Required behavior is complete.
- [ ] No unsupported production placeholders remain.
- [ ] No unrelated feature expansion is included.
- [ ] Canonical state ownership is preserved.
- [ ] Error behavior is appropriate.

### 52.2 Correctness

- [ ] Relevant unit tests pass.
- [ ] Relevant integration tests pass.
- [ ] Regression tests are present.
- [ ] Regression failure before correction is demonstrated where practical.
- [ ] Applicable oracle comparisons pass.
- [ ] Required packet and observer behavior is verified.
- [ ] No unexplained differences are concealed.

### 52.3 Architecture

- [ ] Dependency direction is valid.
- [ ] Edition isolation is preserved.
- [ ] Responsibilities are cohesive.
- [ ] State ownership is explicit.
- [ ] No unnecessary abstractions were introduced.
- [ ] Ownership records remain valid.

### 52.4 Code quality

- [ ] Code is valid.
- [ ] Formatting passes.
- [ ] Naming is meaningful.
- [ ] Comments are accurate.
- [ ] No unjustified hardcoding exists.
- [ ] No unnecessary duplication exists.
- [ ] No new dead code exists.
- [ ] Relevant refactoring is complete.
- [ ] Source geometry remains compliant.

### 52.5 Memory and security

- [ ] Relevant input validation exists.
- [ ] Bounds are safe.
- [ ] Numeric conversions are safe.
- [ ] Ownership and lifetimes are correct.
- [ ] Resource growth is bounded.
- [ ] Authorization remains intact.
- [ ] Secrets are not exposed.
- [ ] Applicable security tests pass.

### 52.6 Performance

- [ ] Relevant performance baseline exists.
- [ ] Relevant benchmark workload was actually executed.
- [ ] Benchmark conditions are comparable.
- [ ] No unacceptable regression remains.
- [ ] Any exception is explicitly authorized and documented.
- [ ] Performance claims match measured results.

### 52.7 Documentation

- [ ] README.md was proactively reviewed.
- [ ] Required README changes were made.
- [ ] Affected documentation is synchronized.
- [ ] Parity status is accurate.
- [ ] Relevant decisions are recorded.
- [ ] Remaining blockers are documented.
- [ ] Published evidence identifies the tested revision.

### 52.8 Repository

- [ ] Unrelated changes are preserved.
- [ ] Applicable generated data is synchronized.
- [ ] Ownership verification passes.
- [ ] Mandatory local gate passes.
- [ ] Staged changes are reviewed.
- [ ] Commit is appropriately scoped.
- [ ] Publication is authorized.
- [ ] Remote verification status is reported accurately.

If any applicable mandatory requirement remains unresolved, report the task as partial, blocked, or unverified.

---

## 53. Project-Wide Definition of Done

> **Enforcement:** `Automatically Enforced` (CI matrix, DAG/ownership/governance/line-cap gates, and automated test suites); `Manually Verified` (vanilla oracle parity certification, worldgen/soak/security sign-off, and full release readiness).

LivingWorld-New MUST NOT be declared fully complete until all applicable project-wide acceptance requirements are satisfied.

### 53.1 Version acceptance

- [ ] Only authorized target versions remain active.
- [ ] Obsolete active protocol support is removed.
- [ ] Canonical version metadata is consistent.
- [ ] Java registry data is exact.
- [ ] Bedrock palette data is exact.
- [ ] Relevant resource-pack metadata is correct.

### 53.2 Connectivity acceptance

Both official target-edition comparison workflows verify:

- [ ] Authentication.
- [ ] Login.
- [ ] World entry.
- [ ] Movement.
- [ ] Chunk streaming.
- [ ] Block placement.
- [ ] Block breaking.
- [ ] Chest interaction.
- [ ] Furnace interaction.
- [ ] Disconnection.
- [ ] Reconnection.

A Java success does not substitute for Bedrock verification.

A retail-client connection does not substitute for authenticated BDS oracle comparison.

### 53.3 Gameplay acceptance

Verify applicable:

- Movement.
- Physics.
- Damage.
- Combat.
- Health.
- Absorption.
- Hunger.
- Effects.
- Experience.
- Enchantments.
- Crafting.
- Containers.
- Mobs.
- Block mechanics.
- Redstone.
- Fluids.
- Commands.
- Advancements.
- Entity synchronization.
- Sounds.
- Particles.
- Animation.
- Persistence.

### 53.4 Registry acceptance

- [ ] 100% applicable registry-to-scenario traceability.
- [ ] Meaningful executable coverage.
- [ ] Required runtime observations.
- [ ] Required strict differential evidence.
- [ ] Zero unexplained accepted-scope differences.

### 53.5 Differential fuzzing acceptance

- [ ] At least 1,000 scenarios.
- [ ] At least 5,000 ticks per scenario.
- [ ] Reproducible seeds.
- [ ] Recorded provenance.
- [ ] Zero unexplained Java mismatches.

Bedrock limitations MUST remain explicitly identified.

### 53.6 World-generation acceptance

- [ ] At least 100 distinct seeds.
- [ ] At least 100 chunks per seed per supported dimension.
- [ ] Applicable biome coverage.
- [ ] Applicable structure coverage.
- [ ] Multiple generation orders.
- [ ] Zero unexplained raw block-state mismatches.

### 53.7 Architecture acceptance

- [ ] Zero forbidden dependency cycles.
- [ ] Zero forbidden edition-boundary violations.
- [ ] Zero unapproved source-cap violations.
- [ ] Complete applicable ownership.
- [ ] Research-backed architecture decisions.
- [ ] At least ten genuinely relevant inspected architecture references.
- [ ] Explicit state ownership.
- [ ] Maintainable subsystem decomposition.

### 53.8 Performance acceptance

- [ ] Representative verified workloads.
- [ ] Performance objectives satisfied.
- [ ] No unapproved regressions.
- [ ] Reproducible benchmark evidence.
- [ ] At least one hour of representative soak testing.
- [ ] No unresolved unbounded memory growth.

### 53.9 Security acceptance

- [ ] No known unresolved critical security defects in accepted scope.
- [ ] Appropriate trust-boundary validation.
- [ ] Applicable parser verification.
- [ ] Applicable native memory-safety verification.
- [ ] No committed secrets.
- [ ] Documented security limitations.

### 53.10 Final verification

- [ ] Mandatory local gate passes.
- [ ] Required cross-platform CI passes.
- [ ] Oracle evidence is reproducible.
- [ ] Parity records are accurate.
- [ ] Architecture decisions are documented.
- [ ] README is synchronized.
- [ ] Remaining limitations are disclosed.

Do not claim full completion when these requirements remain materially unresolved.

---

## 54. Agent Communication and Reporting

> **Enforcement:** `Manually Verified` (truthful evidence-backed reporting, explicit separation of verified vs. blocked items, zero fabrication); `Recommended` (concise structured summaries).

### 54.1 Communication quality

Provide concise, factual, evidence-based updates.

Use the repository owner's preferred communication language.

For Indonesian conversations, communicate naturally in Indonesian.

Keep code identifiers, technical documentation, and commit messages consistent with repository conventions.

### 54.2 Progress updates

For substantial tasks, communicate meaningful progress:

- Confirmed root cause.
- Important research result.
- Implementation milestone.
- Test result.
- Differential difference.
- Performance result.
- Newly identified blocker.

Do not fabricate progress.

### 54.3 Avoid filler

Do not provide repetitive generic updates that contain no technical information.

Do not claim to be completing work that has not actually been performed.

### 54.4 Final report

A completed work report SHOULD include:

1. Implemented changes.
2. Root cause or engineering rationale.
3. Relevant files.
4. Actual test results.
5. Oracle results.
6. Performance results where applicable.
7. Documentation changes.
8. Commit identifiers where applicable.
9. Remote CI status where applicable.
10. Remaining limitations.
11. Recommended next action.

### 54.5 Explicit limitations

Distinguish:

- Executed.
- Inspected.
- Inferred.
- Proposed.
- Unverified.
- Blocked.

Do not present an inference as an observed fact.

### 54.6 Handoff requirements

A handoff MUST preserve:

- Original user requirements.
- Current branch.
- Current commit.
- Dirty working-tree state.
- Completed changes.
- Unfinished changes.
- Owned files.
- Relevant authorization.
- Running processes.
- Test results.
- Benchmark results.
- Evidence locations.
- Known blockers.
- Exact next actions.
- Actions that must not be repeated.
- Changes that must not be overwritten.

The receiving agent MUST inspect current state before continuing.

---

## 55. Foundational Research and Engineering References

> **Enforcement:** `Manually Verified` (primary-source citation accuracy and no fabricated references or version attributions); `Recommended` (consulting listed domain references for architecture/protocol decisions); `Optional` (comparative study of external reference servers where useful).

### 55.1 Interpretation

The following sources provide a methodological foundation.

They do not automatically prove the correctness of any LivingWorld-New implementation.

Inspect applicable sources before relying on their detailed technical claims.

### 55.2 Modularity

David L. Parnas, 1972.

*On the Criteria To Be Used in Decomposing Systems into Modules.*

Communications of the ACM.

https://doi.org/10.1145/361598.361623

Application:

- Information hiding.
- Responsibility-based decomposition.
- Change isolation.
- Maintainable module boundaries.

### 55.3 Ports and adapters

Alistair Cockburn.

*Hexagonal Architecture.*

https://alistair.cockburn.us/hexagonal-architecture/

Application:

- Domain isolation.
- External adapters.
- Testable boundaries.

### 55.4 SOLID

Robert C. Martin.

*Design Principles and Design Patterns.*

Application:

- Cohesive responsibilities.
- Dependency direction.
- Substitutable contracts.
- Narrow interfaces.

Apply pragmatically to Goose.

Do not force object-oriented implementation patterns.

### 55.5 Refactoring

Martin Fowler.

*Refactoring: Improving the Design of Existing Code*, Second Edition.

https://martinfowler.com/books/refactoring.html

Application:

- Incremental improvement.
- Behavior preservation.
- Tests supporting structural changes.

### 55.6 Code review

Google Engineering Practices.

https://google.github.io/eng-practices/

Application:

- Design quality.
- Functionality.
- Complexity.
- Testing.
- Naming.
- Documentation.
- Reviewable changes.

### 55.7 Differential testing

William M. McKeeman, 1998.

*Differential Testing for Software.*

Digital Technical Journal.

Application:

- Independent implementation comparison.
- Equivalent inputs.
- Observable discrepancies.
- Systematic failure investigation.

### 55.8 Industrial differential testing

*Perception and Practices of Differential Testing*, 2019.

https://ieeexplore.ieee.org/document/8804465

Application:

- Industrial testing methodology.
- Differential comparison practices.
- Relevant implementation and adoption considerations.

Inspect the actual publication before relying on specific conclusions.

### 55.9 Property-based testing

Koen Claessen and John Hughes, 2000.

*QuickCheck: A Lightweight Tool for Random Testing of Haskell Programs.*

https://doi.org/10.1145/351240.351266

Application:

- Generated test inputs.
- Properties.
- Reproducible counterexamples.
- Invariant verification.

### 55.10 Rigorous benchmarking

Tomas Kalibera and Richard Jones, 2013.

*Rigorous Benchmarking in Reasonable Time.*

https://kar.kent.ac.uk/33611/

Application:

- Repeated measurements.
- Experimental design.
- Uncertainty.
- Statistically meaningful comparison.

### 55.11 Experimental bias

Todd Mytkowicz and colleagues, 2009.

*Producing Wrong Data Without Doing Anything Obviously Wrong!*

https://doi.org/10.1145/1508244.1508275

Application:

- Measurement bias.
- Experimental environment effects.
- Benchmark reproducibility.

### 55.12 Systems performance

Brendan Gregg.

*Systems Performance*, Second Edition.

https://www.brendangregg.com/systems-performance-2nd-edition-book.html

Application:

- Profiling.
- Bottleneck investigation.
- Resource utilization.
- Systematic performance analysis.

### 55.13 Pathfinding

Peter E. Hart, Nils J. Nilsson, and Bertram Raphael, 1968.

*A Formal Basis for the Heuristic Determination of Minimum Cost Paths.*

https://doi.org/10.1109/TSSC.1968.300136

Application:

- A* foundations.
- Heuristic search.
- Pathfinding correctness.

Conventional A* alone does not establish Minecraft pathfinding parity.

Verify target-specific neighbor expansion, costs, heuristics, ordering, and termination.

### 55.14 Data-oriented design

Use applicable established references such as:

- Richard Fabian, Data-Oriented Design.
- Robert Nystrom, Game Programming Patterns, Data Locality.
- Mike Acton, Data-Oriented Design and C++.

Application:

- Data locality.
- Memory layout.
- Workload-oriented design.
- Avoidance of unnecessary resource cost.

Validate decisions under actual Goose and LivingWorld-New workloads.

### 55.15 Fixed timestep

Glenn Fiedler.

*Fix Your Timestep!*

https://gafferongames.com/post/fix_your_timestep/

Application:

- Fixed simulation timesteps.
- Scheduling.
- Bounded catch-up.

Minecraft-specific ordering still requires vanilla verification.

### 55.16 Multiplayer networking

Gabriel Gambetta.

*Fast-Paced Multiplayer.*

https://www.gabrielgambetta.com/client-server-game-architecture.html

Application:

- Server authority.
- Networked state.
- Client/server synchronization.

Do not assume generic networking techniques reproduce Minecraft behavior without verification.

### 55.17 Secure software development

NIST SP 800-218 — *Secure Software Development Framework (NIST SSDF)*:

https://csrc.nist.gov/pubs/sp/800/218/final

OWASP (Open Worldwide Application Security Project) — Application Security Guidance & Verification Standards:

https://owasp.org/

MITRE CWE (Common Weakness Enumeration):

https://cwe.mitre.org/

Application:

- Secure development lifecycle and vulnerability prevention (NIST SSDF).
- Input validation, authentication, cryptography, and trust-boundary threat modeling (OWASP).
- Precise weakness classification for native memory safety, integer overflow, parsing, and injection flaws (CWE).
- Supply-chain integrity, risk management, and remediation.

Inspect current applicable revisions and distinguish final publications from drafts.

### 55.18 Native secure coding

SEI CERT C Coding Standard.

https://wiki.sei.cmu.edu/confluence/display/c

Application:

- C correctness.
- Memory safety.
- Integer handling.
- Undefined-behavior prevention.

### 55.19 Fuzz testing

Google OSS-Fuzz.

https://github.com/google/oss-fuzz

Application:

- Continuous fuzzing.
- Parser defects.
- Native memory errors.

### 55.20 Sanitizers

LLVM AddressSanitizer:

https://clang.llvm.org/docs/AddressSanitizer.html

LLVM UndefinedBehaviorSanitizer:

https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html

Application:

- Applicable dynamic memory-safety verification.
- Undefined-behavior detection.

### 55.21 Continuous integration

DORA Research.

https://dora.dev/capabilities/continuous-integration/

Application:

- Small batches.
- Frequent integration.
- Automated feedback.
- Reliable development workflows.

### 55.22 Conventional Commits

https://www.conventionalcommits.org/en/v1.0.0/

Application:

- Consistent commit-message structure.

The project's subject-length policy is a local engineering convention.

### 55.23 Git

https://git-scm.com/docs

Application:

- Correct version-control operations.
- History preservation.
- Integration.

### 55.24 GitHub Actions security

https://docs.github.com/en/actions/security-for-github-actions

Application:

- Least privilege.
- Immutable action pinning.
- Credential isolation.
- Workflow security.

### 55.25 Goose

https://aardappel.github.io/goose/

Application:

- Actual language syntax.
- Memory semantics.
- Compiler behavior.
- Standard-library usage.

### 55.26 Official Minecraft references

Official Minecraft Java Edition `26.3` (*Wilderness Bound* — Protocol `777`, DataVersion `5023`, Data Pack `121.0`, Resource Pack `97.1`) server:

https://www.minecraft.net/en-us/download/server

Official Minecraft Bedrock Dedicated Server (`BDS 1.26.66.1` — Bedrock Edition `26.66` / `1.26.66`, Protocol `2225`):

https://www.minecraft.net/en-us/download/server/bedrock

Official Bedrock protocol documentation (`v1.26.66` target revision):

https://github.com/Mojang/bedrock-protocol-docs

Use exact authorized target versions verified against `src/core/version.goose`.

### 55.27 Agent instructions

AGENTS.md open specification:

https://agents.md/

Principle-driven agent governance and product-surface completeness reference (`pingdotgg/t3code/AGENTS.md`):

https://github.com/pingdotgg/t3code/blob/main/AGENTS.md

Use appropriate agent-specific official documentation for instruction discovery and context limits.

### 55.28 Research honesty

Do not describe every listed reference as a peer-reviewed journal.

Distinguish:

- Peer-reviewed papers.
- Technical standards.
- Books.
- Engineering articles.
- Industrial research.
- Official specifications.
- Reference implementations.
- Project-specific policies.

File-size thresholds, regression limits, trial counts, and workload sizes defined in this constitution are explicit LivingWorld-New engineering policies.

### 55.29 Research and citation standard

Every technical claim, architectural rationale, or parity citation MUST follow this **Research and Citation Standard**:

1. **Primary-Source Hierarchy**:
   - *For vanilla Minecraft behavior*: (1) Actual official target-server behavior (Java `26.3` / BDS `1.26.66.1`), (2) actual official target-client behavior, (3) official target data and machine-readable schemas (`Mojang/bedrock-protocol-docs` `v1.26.66`, vanilla data reports), (4) official technical specifications, (5) reproducible independent investigations.
   - *For systems & software engineering*: (1) Official language/compiler docs (Goose, C/ABI), (2) formal technical standards (ISO/IEC 25010, ISO/IEC/IEEE 42010, NIST SP 800-218 SSDF, OWASP, CWE, IETF RFCs), (3) peer-reviewed research (e.g., Dijkstra, Parnas, Liskov & Wing, McCabe, Parnas & Clements), (4) established engineering literature (Data-Oriented Design, Game Programming Patterns, fixed-timestep simulation), (5) mature open-source reference implementations, (6) controlled local experiments.
2. **Reproducibility & Primary Inspection**:
   - Open and inspect the actual primary source before citing it.
   - Record exact source identity, revision/version or publication date, stable URL or DOI, inspected section, assumptions, limitations, and LivingWorld-New adaptation.
   - **NEVER** invent papers, authors, DOIs, publication dates, quotes, benchmark results, or standards requirements.
3. **Observed Facts vs. Hypotheses**:
   - Explicitly label and separate **verified observed facts** (directly reproduced from official binaries, tests, or inspected sources), **inferences/hypotheses** (plausible explanations not yet experimentally confirmed), **industry conventions**, and **LivingWorld-New local policies**.
   - Do NOT claim that SOLID, Clean Code, or arbitrary file-length limits are universally proven scientific laws.
4. **Proportionality**:
   - Match research depth to uncertainty, risk, and novelty. Do NOT demand a literature review for a spelling correction or trivial bug fix, and avoid citation padding—research is valuable only when it informs a real engineering decision.

---

## 56. Continuous Engineering Improvement

> **Enforcement:** `Recommended` (iterative post-incident hardening, refactoring within scope, and tooling refinement); `Optional` (exploratory profiling and benchmark experiments); `Future Proposal` (candidate process or automation enhancements not yet adopted as gates).

### 56.1 Evidence-driven evolution

Engineering standards SHOULD evolve when credible evidence supports a better approach.

### 56.2 Improvement requirements

A proposed improvement MUST:

- Solve a real problem.
- Respect project priorities.
- Preserve correctness.
- Preserve security.
- Respect architecture.
- Improve or preserve maintainability.
- Include suitable verification.
- Remain proportionate.

### 56.3 No trend-driven rewrites

Do not adopt technologies, patterns, or dependencies solely because they are fashionable.

Do not replace simple verified functionality with speculative architecture.

### 56.4 Policy maintenance

Changes to this constitution require deliberate review.

Do not weaken:

- Oracle requirements.
- Normalization restrictions.
- Source geometry.
- Verification gates.
- Security requirements.
- Performance thresholds.
- Ownership rules.

merely to make current work appear compliant.

### 56.5 Zero-loss policy updates

When revising `AGENTS.md` or `docs/standards/`:

- Preserve all still-valid mandatory requirements.
- Preserve important technical details.
- Resolve contradictions explicitly.
- Remove obsolete facts only when superseded by evidence.
- Do not remove safeguards merely to reduce document length.
- Identify intentional changes and update `docs/standards/MIGRATION_MAP.md` to prove zero-loss semantic preservation.
- Preserve compatibility with actual repository tooling and validate with `python tools/cli/check_governance.py`.
- Maintain clear instruction discovery.

### 56.6 Repository health

The repository SHOULD become more:

- Correct.
- Secure.
- Efficient.
- Testable.
- Understandable.
- Reproducible.
- Maintainable.

with each meaningful contribution.

---

## 57. Strictly Prohibited Practices

> **Enforcement:** `Manually Verified` (zero-tolerance rule enforced across all code reviews, audits, and agent contracts; supplemented where mechanically detectable by `Automatically Enforced` CI gates such as `dag_check`, `governance_check`, and `old_version_grep`).

The following are forbidden:

- Fabricating implementation results.
- Fabricating research.
- Fabricating citations.
- Fabricating oracle output.
- Fabricating benchmark results.
- Fabricating coverage.
- Fabricating CI status.
- Fabricating feature completion.
- Hardcoding fixture outcomes.
- Introducing hidden test-specific behavior.
- Changing expected values without evidence.
- Removing tests to hide defects.
- Weakening assertions.
- Deleting required packets from comparison.
- Ignoring unexpected packets.
- Silently expanding normalization.
- Silently increasing tolerances.
- Treating missing evidence as success.
- Claiming exactness without reference evidence.
- Claiming statistical agreement as bit-exact equality.
- Claiming login proves complete gameplay parity.
- Introducing unauthorized multi-version support.
- Adding speculative compatibility layers.
- Creating unjustified monolithic source files.
- Hiding complexity through arbitrary file splitting.
- Introducing circular dependencies.
- Bypassing ownership.
- Mixing wire logic into domain modules.
- Duplicating authoritative gameplay state.
- Manually editing generated registry tables.
- Ignoring buffer bounds.
- Ignoring native memory safety.
- Disabling authentication.
- Disabling certificate verification for convenience.
- Silently swallowing errors.
- Returning fabricated success.
- Shipping incomplete placeholders as finished behavior.
- Suppressing meaningful warnings.
- Bypassing mandatory CI.
- Hiding platform-specific failures.
- Reporting stale CI as current CI.
- Publishing misleading benchmark comparisons.
- Optimizing by skipping required gameplay.
- Benchmarking incomplete workloads as complete workloads.
- Overwriting unrelated user changes.
- Overwriting another worker's modifications.
- Performing unauthorized destructive cleanup.
- Force-pushing.
- Committing secrets.
- Committing prohibited artifacts.
- Copying proprietary Minecraft implementation code.
- Publishing unauthorized releases.
- Leaving materially inaccurate documentation.
- Marking blocked work as complete.

Temporary diagnostic experiments MAY contain isolated incomplete implementations.

They MUST remain clearly identified and MUST NOT be presented as accepted production behavior.

---

## 58. Mandatory Final Engineering Directive

> **Enforcement:** `Manually Verified` (binding constitution-wide directive governing all human and AI-assisted contributions alongside all `Automatically Enforced` repository gates).

Every contribution MUST strive to be:

- Valid.
- Correct.
- Secure.
- Memory-safe.
- Deterministic where required.
- Evidence-backed.
- Testable.
- Reproducible.
- Efficient.
- Cohesive.
- Maintainable.
- Portable.
- Reviewable.
- Properly documented.

The standard is not whether code looks convincing.

The standard is whether the implementation satisfies the actual requirements through execution, authoritative reference comparison, meaningful tests, rigorous review, and reproducible measurements.

Never trade truth for apparent progress.

Never hide a defect behind a workaround, weakened test, fabricated metric, inaccurate documentation, or misleading status report.

Implement the actual requested behavior.

Verify it.

Improve the affected code.

Preserve unrelated work.

Synchronize README.md and all affected documentation automatically.

Record reproducible evidence.

Commit verified logical changes under the authorized workflow.

Preserve one authoritative simulation.

Protect user data.

Maintain engineering integrity.

**Exactness first. Performance second. Engineering excellence always.**
