# LivingWorld-New Engineering Standards — Generated Code, Tooling, Pre-Commit Gate, CI & Git Workflow

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md). Sections 34–45: Generated code reproducibility, dependencies/supply-chain, Python tooling, mandatory pre-commit verification gate, CI/CI security, quality-gate expansion, ownership registry, multi-agent isolation, Git workflow, commit standard, release lifecycle, and artifact discipline.

---

## 34. Generated Code and Registry Reproducibility

### 34.1 Canonical generation

Use authoritative target-version inputs.

Maintain generator provenance.

Do not manually edit generated tables.

### 34.2 Registry generator

The established primary registry generator is:

`tools/codegen/gen_registries.py`

Use it for applicable official Java and Bedrock registry output.

### 34.3 Existing native tables

Relevant generated source includes:

- `src/native/data/lw_block_table_26_3.c`
- `src/native/data/lw_java_26_3_sync.c`
- `src/native/data/lw_bedrock_26_66_data.c`

These are distinct from temporary compiler-generated C.

### 34.4 Deterministic generation

Generated output SHOULD be reproducible from identical inputs.

Avoid unexplained:

- Timestamps.
- Random ordering.
- Absolute machine paths.
- Environment-dependent values.
- Unstable formatting.

### 34.5 Generator contract

A generator SHOULD document:

- Inputs.
- Input versions.
- Expected hashes where available.
- Output paths.
- Output formats.
- Ordering.
- Generation procedure.
- Verification procedure.
- Licensing constraints.

### 34.6 Generated index

Maintain:

`tools/codegen/generated_module_index.json`

Verify using:

```bash
python tools/codegen/gen_indexes.py --check
```

Do not manually repair the generated index when the generator or source inventory requires correction.

### 34.7 Review generated changes

Review generated diffs for:

- Unexpected removals.
- Incorrect version identities.
- Unexpected mappings.
- Ordering changes.
- Missing entries.
- Unexplained size growth.

A generated change is not automatically correct.

### 34.8 Reproducibility checks

Add or strengthen deterministic regeneration checks where applicable.

Do not claim reproducible generation is fully enforced before verifying the actual gate.

---

## 35. Dependency and Supply-Chain Engineering

### 35.1 Dependency selection

Prefer:

1. Existing appropriate repository functionality.
2. Official Goose standard-library functionality.
3. Small justified native integrations.
4. Appropriate external dependencies.

Do not add a dependency for trivial functionality already available.

### 35.2 Dependency review

Before introducing a dependency, evaluate:

- Necessity.
- License.
- Maintenance status.
- Security.
- Performance.
- Memory footprint.
- Platform support.
- Build requirements.
- Supply-chain risk.
- Reproducibility.
- Replacement cost.

### 35.3 Toolchain pinning

Use the pinned Goose toolchain defined by current repository CI and build configuration.

Do not duplicate changing toolchain values in unrelated files.

Do not adopt arbitrary latest releases.

### 35.4 Artifact verification

Verify downloaded toolchains and relevant artifacts using trusted hashes or signatures where available.

Preserve existing platform-specific SHA-256 verification.

### 35.5 CI dependencies

Pin external GitHub Actions to appropriate immutable commit identities.

Do not silently replace immutable references with mutable tags.

Review action updates and their permissions.

### 35.6 Licenses

Verify dependency and source-license compatibility.

Preserve required notices.

Do not assume that public source code is unrestricted.

### 35.7 Vulnerability review

Review applicable known dependency vulnerabilities.

Distinguish:

- Confirmed exposure.
- Potential exposure.
- Unaffected dependency usage.
- Unresolved uncertainty.

Do not claim the absence of vulnerabilities merely because an automated scanner reports none.

---

## 36. Python Tooling Quality

### 36.1 General requirements

Python engineering utilities MUST be:

- Maintainable.
- Reproducible.
- Testable.
- Portable where required.
- Appropriately typed.
- Explicit about failures.

### 36.2 Appropriate standard-library usage

Prefer suitable standard-library facilities for:

- Paths.
- Subprocesses.
- Structured data.
- Temporary directories.
- Statistics.
- Logging.
- Argument parsing.
- Testing.

Avoid unnecessary dependencies.

### 36.3 Paths

Prefer `pathlib` or equivalent safe path handling.

Avoid machine-specific absolute paths.

Resolve relevant paths before destructive operations.

### 36.4 Process management

Use:

- Explicit arguments.
- Appropriate timeouts.
- Controlled environments.
- Exit-code handling.
- Process ownership.
- Reliable cleanup.

Avoid unsafe shell interpolation.

Do not accidentally terminate unrelated processes.

### 36.5 Error handling

Do not use broad exception suppression to hide tooling defects.

Preserve meaningful diagnostics.

Distinguish expected failures from internal tool errors.

### 36.6 Structured output

Prefer machine-readable output for:

- Benchmark results.
- Differential results.
- Coverage.
- Verification gates.
- Ownership reports.

Do not rely entirely on fragile human-readable output parsing when structured contracts are available.

### 36.7 Tests

Python scripts MUST pass syntax compilation and applicable unit tests.

Maintain existing automated discovery and registration.

### 36.8 Cross-platform behavior

Consider:

- Windows paths.
- POSIX paths.
- Executable extensions.
- Process termination.
- Shell behavior.
- Encoding.
- Temporary directories.
- File locking.

Use explicit UTF-8 handling where appropriate.

---

## 37. Mandatory Pre-Commit Verification Gate

### 37.1 Full gate

Before every normal verified commit, execute all mandatory Goose commands and the unified CI runner.

All required checks MUST finish with zero unresolved errors and zero applicable compiler or verification warnings.

Run:

```bash
goose format --check src tests tools livingworld.goose
goose check livingworld.goose
goose check tests/run_tests.goose
goose run tests/run_tests.goose
```

Windows build:

```bash
goose build -o livingworld.exe livingworld.goose
```

Linux or macOS build:

```bash
goose build -o livingworld livingworld.goose
```

Unified local verification:

```bash
python -X utf8 tools/cli/run_ci.py
```

### 37.2 Architecture verification

Preserve:

```bash
python tools/cli/check_deps.py
```

### 37.3 Generated index verification

Preserve:

```bash
python tools/codegen/gen_indexes.py --check
```

### 37.4 Ownership verification

Preserve:

```bash
python -X utf8 tools/cli/wp_status.py --check-ownership
```

The unified runner may already execute individual checks.

Do not remove coverage merely to avoid redundant execution.

### 37.5 Exact intended revision

Verification MUST cover the intended commit contents.

When unrelated changes exist:

- Use an appropriate isolated snapshot.
- Preserve user changes.
- Ensure the tested contents correspond to the intended implementation.

Do not claim a staged change was verified when only a materially different working tree was tested.

### 37.6 Formatting

Use the official Goose formatter.

Do not manually compress code to bypass line limits.

Do not unexpectedly format unrelated user-owned changes.

### 37.7 Focused diagnostics

Focused or partial tests MAY be used during development.

Examples include:

- One standalone test.
- One differential scenario.
- One parser reproduction.
- One benchmark workload.

Focused diagnostics do not substitute for final mandatory gates.

### 37.8 Verification bypasses

Do not use skip flags or weakened policies to obtain an accepted result.

Forbidden acceptance bypasses include:

- Skipping Python tests.
- Skipping standalone Goose tests.
- Skipping ownership verification.
- Ignoring obsolete active versions.
- Raising source limits merely to hide violations.
- Disabling architecture checks.
- Suppressing meaningful warnings.
- Removing failing tests.

### 37.9 Unverified checkpoints

An exceptional checkpoint requires explicit authorization.

Clearly identify it as unverified.

Do not merge or publish it as an accepted implementation.

### 37.10 Failure reporting

Report:

- Failed command.
- Exit code.
- Relevant error.
- Affected scope.
- Whether the failure existed in the baseline.
- Remaining verification requirements.

Never state that the gate passed when any mandatory step remains unresolved.

---

## 38. Continuous Integration and CI Security

### 38.1 Existing infrastructure

Maintain:

- `.github/workflows/ci.yml`
- `tools/cli/run_ci.py`
- Relevant associated test suites.

Preserve the applicable CI categories:

- Workflow security.
- Code quality.
- Architecture.
- Static type checking.
- Protocol scenario validation.
- Windows build and testing.
- Linux build and testing.
- macOS build and testing.

Do not hardcode the number of jobs into unrelated tooling.

### 38.2 Existing guardrails

Preserve enforcement of:

- Source line limits.
- Dependency graph.
- Edition isolation.
- Generated module-index consistency.
- Obsolete-version detection.
- Scenario structure.
- Python syntax.
- Registered standalone tests.
- Ownership checks.
- Applicable artifact hygiene.

### 38.3 CI correctness

Required CI failures MUST block verified integration.

Do not:

- Add blanket `continue-on-error`.
- Mark failing jobs optional.
- Remove assertions.
- Delete failing platform coverage.
- Disable security checks.
- Ignore failed standalone suites.

### 38.4 CI status provenance

CI results apply to their actual revision and run.

Do not report a historical 7/7 result as the status of a newer commit.

Check the intended revision's actual workflow result.

A running workflow is not a passing workflow.

### 38.5 Platform failure investigation

Investigate platform-specific failures using actual job diagnostics.

The audited predecessor revision contained a macOS standalone Goose test failure.

Determine whether the current revision still has that failure before reporting or addressing it.

Do not permanently encode a historical transient failure as a current repository fact.

### 38.6 Least privilege

Maintain least-privilege workflow permissions.

Grant write permissions only to jobs that require them.

### 38.7 Immutable actions

Use verified immutable GitHub Actions references.

Preserve appropriate checkout credential restrictions.

### 38.8 Untrusted contributions

Do not execute untrusted pull-request content with privileged credentials.

Validate security boundaries around:

- Workflow inputs.
- Pull-request metadata.
- Shell commands.
- Artifact processing.
- Cache usage.

### 38.9 Timeouts and concurrency

Use appropriate job timeouts and workflow concurrency controls.

Do not allow stalled jobs to run indefinitely.

Preserve required verification across supported platforms.

### 38.10 Local and remote consistency

Local and remote gates SHOULD enforce equivalent applicable contracts.

Investigate discrepancies rather than choosing whichever gate passes.

### 38.11 Enforcement changes

Changes to verification infrastructure require:

- Defined purpose.
- Review.
- Regression tests.
- Appropriate negative controls.
- Documented exceptions.
- Evidence of actual operation.

Never modify a policy solely to make a non-compliant implementation appear compliant.

---

## 39. Automated Quality-Gate Expansion

### 39.1 Existing versus proposed enforcement

Clearly distinguish:

- Existing implemented checks.
- Existing partially implemented checks.
- Documented mandatory manual policies.
- Proposed automation.
- Newly implemented checks awaiting validation.

Never claim a gate exists merely because AGENTS.md describes it.

### 39.2 Recommended additional enforcement

Where not already implemented, evaluate suitable automation for:

- Expanded handwritten source geometry.
- Function complexity.
- Dead code.
- Unused imports.
- Duplicate code.
- Standalone test registration.
- Generated-data reproducibility.
- Registry coverage.
- Strict differential evidence.
- Native sanitizers.
- Parser fuzzing.
- Secret scanning.
- Documentation consistency.
- Broken internal links.
- Obsolete configuration.
- Commit-message conventions.
- Performance regression.
- Evidence provenance.

### 39.3 Proportionate implementation

Do not introduce unreliable static checks merely to claim more automation.

A gate MUST distinguish legitimate exceptions and false positives.

Do not require a tool that cannot correctly analyze Goose without evaluating its limitations.

### 39.4 Gate testing

Each important automated gate SHOULD include:

- Passing fixtures.
- Failing fixtures.
- Boundary cases.
- Relevant exemptions.
- Error-handling tests.
- Documentation.

### 39.5 Fail-closed behavior

A required verification tool SHOULD fail when it cannot inspect mandatory evidence.

Do not silently treat inaccessible required files as compliant.

### 39.6 Technical debt rollout

For newly enforced policies affecting existing debt:

- Establish current baseline.
- Identify violations.
- Define incremental remediation.
- Prevent unjustified new violations.
- Review exceptions.
- Preserve existing verified behavior.

Do not introduce a repository-wide destructive cleanup merely to make a new checker pass.

---

## 40. Ownership Registry and Work-Package Governance

### 40.1 Canonical ownership

Follow the existing ownership infrastructure:

- `docs/OWNERSHIP.md`
- `docs/ORCHESTRATOR_SQUADS.md`
- `docs/SUBAGENT_RULES.md`
- `docs/work/`
- `tools/cli/wp_status.py`

### 40.2 Ownership invariant

Every applicable owned source file MUST map to exactly one appropriate owner.

Prevent:

- Orphaned source.
- Duplicate ownership.
- Stale ownership entries.
- Invalid ownership assignments.

### 40.3 Ownership updates

When adding, moving, or removing owned source:

- Update applicable ownership records.
- Preserve subsystem responsibility.
- Verify ownership.

### 40.4 Work-package scope

A work package MUST identify:

- Objective.
- Owned files or directories.
- Acceptance criteria.
- Shared interfaces.
- Dependencies.
- Relevant evidence.
- Remaining blockers.

### 40.5 Shared changes

Do not modify another active work package's owned files without coordination.

Use the established interface-change request mechanism where applicable.

Document shared changes in the corresponding work-package records.

### 40.6 Generated files

Coordinate generated-source updates.

Do not allow multiple workers to overwrite shared generated artifacts independently.

---

## 41. Multi-Agent Development and Isolation

### 41.1 Worker isolation

For parallel work, prefer isolated:

- Git branches.
- Git worktrees.
- Build directories.
- Toolchain environments where necessary.
- Temporary directories.
- Server ports.
- World saves.
- Capture directories.
- Benchmark outputs.

### 41.2 Port assignments

Follow assigned work-package port ranges.

Use the established port-allocation policy where applicable.

Do not reuse another active worker's port range without coordination.

### 41.3 Resource protection

Limit concurrent work according to actual host resources.

Do not exhaust RAM or CPU merely to maximize the number of agents.

Coordinate expensive:

- Builds.
- Oracle runs.
- Fuzzing.
- Benchmarks.
- Generation.
- Soak tests.

### 41.4 No overlapping writes

Workers MUST NOT overwrite unrelated work.

Avoid concurrent edits to shared hotspots.

Coordinate interface contracts before implementing dependent changes.

### 41.5 Prime-agent responsibilities

The integrating agent MUST:

- Understand worker scopes.
- Inspect worker diffs.
- Verify evidence.
- Reconcile overlapping decisions.
- Resolve conflicts deliberately.
- Validate integrated behavior.
- Run final gates.
- Preserve unrelated work.

A worker's success report is not proof of integrated correctness.

### 41.6 Exclusive benchmark slots

Reserve appropriate exclusive measurement slots.

Other workers MUST NOT run competing workloads during the reserved measurement.

### 41.7 Worker reporting

Reports SHOULD identify:

- Changed files.
- Actual implementation.
- Verification.
- Evidence paths.
- Remaining limitations.
- Required integration.

Keep orchestration summaries concise.

Place detailed records in the appropriate work-package document.

### 41.8 Failure escalation

Do not repeatedly assign the same failed approach to additional workers without new evidence.

Coordinate hypotheses and avoid duplicate experiments.

---

## 42. Git Workflow and Preservation of Work

### 42.1 Git safety

Never overwrite, discard, or revert unrelated changes.

Inspect the actual repository state before destructive or history-changing operations.

### 42.2 Forbidden destructive operations

Without explicit authorization, do not use:

- `git reset --hard`
- Broad `git clean`
- Destructive checkout.
- Destructive restore.
- History rewriting.
- Branch deletion.
- Force-push.

Do not use destructive commands to resolve ordinary merge conflicts.

### 42.3 Dirty working trees

A dirty tree is not permission to clean the repository.

Identify existing user and contributor changes.

Preserve them.

### 42.4 Explicit staging

Stage reviewed paths.

Avoid indiscriminate `git add .` in dirty or multi-agent workspaces.

Before committing:

```bash
git diff --cached --stat
git diff --cached
git diff --cached --check
```

Ensure the staged diff contains only the intended logical work.

### 42.5 Atomic commits

Every normal commit MUST represent one coherent logical change.

Appropriate examples include:

- A gameplay correction and its regression.
- A protocol correction.
- A focused refactor.
- A measured optimization.
- A generator correction.
- A tooling improvement.
- A documentation synchronization.

Do not combine unrelated work merely because it was performed in one session.

### 42.6 Small batches

Prefer independently reviewable increments.

Do not delay recording a verified logical improvement until an entire multi-week feature is complete.

Do not create meaningless commits to increase activity metrics.

### 42.7 Commit authorization

Create commits only within the authorized repository workflow.

Routine verified commits MAY proceed autonomously when the owner has already authorized that workflow.

Do not repeatedly request identical authorization.

---

## 43. Commit Message Standard

### 43.1 Required format

Use Conventional Commits 1.0.0:

```text
<type>(<scope>): <imperative summary>
```

### 43.2 Allowed types

- `feat`
- `fix`
- `perf`
- `refactor`
- `test`
- `docs`
- `build`
- `ci`
- `chore`
- `revert`

### 43.3 Subject

Keep the subject within approximately 72 characters.

Use an imperative, specific summary.

Choose a meaningful subsystem scope.

### 43.4 Good examples

```text
fix(java): synchronize cactus damage feedback
fix(bedrock): validate resource pack negotiation
fix(world): preserve scheduled block tick ordering
perf(entity): avoid redundant spatial queries
perf(world): reuse chunk serialization buffers
refactor(player): isolate vitals state transitions
refactor(bench): separate workload capture and reporting
test(protocol): cover malformed packet length boundaries
test(worldgen): verify negative-coordinate chunk generation
docs(parity): record verified drowning behavior
docs(readme): synchronize resource pack capabilities
ci(security): add native sanitizer verification
```

### 43.5 Bad examples

```text
update
fix bug
changes
wip
final fix
more fixes
improve code
ai update
```

### 43.6 Commit bodies

For substantial changes, explain:

- Why the change is necessary.
- Root cause.
- Relevant design decision.
- Important behavior changes.
- Verification.
- Oracle results where applicable.
- Performance impact.
- Known limitations.

Do not claim unexecuted verification.

### 43.7 Breaking changes

Document actual breaking changes and migration requirements.

Do not hide a configuration or persistence compatibility break inside an ordinary refactor.

---

## 44. Commit, Push, Merge, and Release Lifecycle

### 44.1 When to commit

Commit when:

- The logical change is complete.
- Relevant behavior is verified.
- Regression tests are registered.
- Applicable differential checks pass.
- Applicable performance requirements are satisfied.
- Relevant cleanup is complete.
- Documentation is synchronized.
- Mandatory local verification passes.
- The staged diff is reviewed.

### 44.2 Branch strategy

Prefer short-lived focused branches and appropriate isolated worktrees.

Follow the repository owner's established branch strategy.

Direct main changes require applicable authorization and verification.

### 44.3 Merge queue

Use the existing merge-queue tooling where applicable:

`tools/cli/merge_queue.py`

Inspect its actual supported commands before use.

Do not invent merge-queue operations.

### 44.4 When to push

Push authorized verified batches after:

- Confirming the intended branch.
- Confirming the intended remote.
- Reviewing commits.
- Passing local verification.
- Checking for prohibited artifacts and secrets.

Push in appropriately small batches for timely remote feedback.

Do not push every unfinished intermediate edit.

### 44.5 Remote CI

After authorized publication, inspect relevant CI results.

Distinguish:

- Queued.
- Running.
- Passed.
- Failed.
- Cancelled.
- Skipped.

Do not claim remote verification before completion.

### 44.6 When to merge

Merge only when:

- Required CI passes.
- Review requirements are satisfied.
- The integrated revision is verified.
- Relevant parity evidence is valid.
- Performance acceptance is satisfied.
- Conflicts are resolved correctly.
- The target branch is correct.

### 44.7 Branch protection

Use appropriate branch protection and required checks when supported by repository administration.

Do not claim branch protection exists without inspecting the relevant settings.

### 44.8 Rebase and conflicts

Inspect upstream changes before integration.

Do not choose one side of a conflict blindly.

Preserve intentional behavior from both sides where required.

Re-run relevant verification after resolving conflicts.

### 44.9 Reverts

Prefer safe, explicit reverts over destructive history rewriting when correcting published changes.

Verify the resulting behavior.

### 44.10 Releases

Do not publish releases, create release tags, or deploy servers without authorization.

Release readiness requires applicable:

- Correct version metadata.
- Passing required gates.
- Reproducible build.
- Artifact integrity.
- Documented limitations.
- Appropriate migration instructions.
- Security review.

### 44.11 Release workflow

Preserve applicable release infrastructure, including:

`.github/workflows/release.yml`

Do not modify release permissions or artifact publication behavior casually.

---

## 45. Repository Artifact Discipline

### 45.1 Prohibited tracked artifacts

Do not commit:

- `livingworld`
- `livingworld.exe`
- Object files.
- Temporary native libraries.
- Temporary compiler-generated C.
- Debug binaries.
- Temporary build outputs.
- User world saves.
- Private captures.
- `.cache/` data.
- Official Minecraft binaries.
- Unauthorized official assets.
- Private keys.
- Credentials.
- Authentication tokens.
- Machine-specific overrides.
- Unrelated benchmark outputs.
- Sensitive crash dumps.

### 45.2 Generated source exception

Required reproducible generated native registry source MAY remain tracked.

Do not confuse:

- Required generated source.

with:

- Temporary compiler output.

The existing generated LUTs under `src/native/data/` are governed by the registry-generation policy.

### 45.3 Resource-pack archives

Do not commit restricted generated archives without appropriate authorization.

Preserve lawful generators and metadata.

### 45.4 Configuration files

Do not commit unrelated local overrides in:

`config/config.yml`

Preserve intentional tracked configuration templates and schema changes.

### 45.5 Ignore rules

Maintain accurate `.gitignore` rules.

Do not hide required:

- Source.
- Tests.
- Generators.
- Fixtures.
- Configuration templates.

through overly broad ignore patterns.

### 45.6 Temporary resources

Use appropriate isolated temporary locations.

Clean up resources owned by the current task when no longer needed.

Do not delete evidence needed for unresolved verification.
