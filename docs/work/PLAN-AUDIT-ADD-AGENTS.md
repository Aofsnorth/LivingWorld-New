# Plan Completion Audit: `plan/Add-Agents.md` (Engineering Constitution V2.1)

- **Agent:** W3-01 (`sub_21`, read-only code audit)
- **Plan Audited:** `plan/Add-Agents.md` (Engineering Constitution V2.1 — Final Governance Hardening, 10 required improvements)
- **Repository Baseline:** Constitution V2 landed in commit `2cb2b6b` (`docs(governance): upgrade Engineering Constitution to V2 with automated governance checks`), after V1 modularization in `be4614c`.
- **Execution Note:** Read-only static audit per mission rules (`goose build/run/test`, `run_ci.py`, `server.jar`, and `git commit/push` were NOT executed).
- **Date:** 2026-12-06

---

## 1. Executive Verdict

**Status: PARTIAL — V2 Delivered, V2.1 Hardening Incomplete (Hard Veto Active for V2.1 Acceptance).**

Constitution V2 (`2cb2b6b`) established strong foundations: concise root `AGENTS.md` (`131` lines), 5 lean scoped `src/*/AGENTS.md` files (`49–57` lines each), reconciled 9-layer DAG docs, `tools/cli/check_governance.py` wired into `.github/workflows/ci.yml`, and the 5-level Enforcement Status Taxonomy. However, **6 of the 10 V2.1 hardening requirements in `plan/Add-Agents.md` have concrete unresolved gaps** — most critically:
1. `tools/cli/run_ci.py:243` is **fail-open** (`if check_governance_script.is_file():`) with no negative fail-closed test.
2. `tools/cli/check_governance.py:130-135` strips and ignores all `#heading-anchor` fragments and does not verify `root -> scoped AGENTS.md` discoverability.
3. `docs/standards/MIGRATION_MAP.md:8-16` lacks immutable Git commit SHAs (baseline and target).
4. Zero real agent evaluation harness or scenario run records exist in the repository.
5. `docs/standards/08-docs-review-dod-and-references.md:262` overclaims `Automatically Enforced` for a root `AGENTS.md` size cap and standards routing checks that `check_governance.py` does not implement.

---

## 2. Deliverable-by-Deliverable Audit (`plan/Add-Agents.md` Items 1–10)

| # | V2.1 Requirement | Status | Concrete Evidence (`file:line`) | Gaps / Follow-Up |
|---:|---|---|---|---|
| 1 | **CI enforcement** | **PASS** | `.github/workflows/ci.yml:183` runs `python3 -X utf8 tools/cli/check_governance.py --root .` on the live repo checkout; `:189` runs `tools/cli/run_ci.py --only-py-tests` (executing `tools/cli/test_check_governance.py`). | None. |
| 2 | **Fail-closed governance** | **FAIL** | `tools/cli/run_ci.py:243-250` wraps `governance_check` in `if check_governance_script.is_file():`; `tools/cli/test_check_governance.py:207-235` only tests the positive present-file case. | Remove the `is_file()` skip guard (match `dag_check` at `run_ci.py:238-241` so a missing checker fails closed) and add negative regression tests in `test_check_governance.py` for missing/failing `check_governance.py`. |
| 3 | **Documentation integrity** | **PARTIAL** | `tools/cli/check_governance.py:35-46` (10 required files), `:178-195` (relative file links), `:211-238` (zero stale `AGENTS.md Section <N>`), `:241-281` (scoped `<= 150` lines + link to root). | (a) `_parse_link_target` (`check_governance.py:130-135`) skips `#anchor` links and strips `#fragment` without verifying heading anchors exist; (b) `_check_scoped_agents` checks `scoped -> root`, not `root -> scoped` discoverability required by `08:362`; (c) root `AGENTS.md` routing to all 8 `docs/standards/01..08` is not verified. |
| 4 | **Architecture consistency** | **PASS** | `ALLOWED_CROSS_LAYER_DEPS` (`tools/cli/check_deps.py:29-40`) matches verbatim across `check_deps.py:5-14`, `AGENTS.md:45-56`, `docs/standards/02-architecture-and-code-design.md:29-45`, `docs/adr/ADR-0001-layered-acyclic-dag.md:14-20`, `docs/adr/ADR-extension-architecture.md:22-45`, and `docs/ARCHITECTURE.md:72-84`. `check_governance.py:328-466` AST-checks `check_deps.py`'s docstring against `ALLOWED_CROSS_LAYER_DEPS`. | Optional low-priority hardening: verify `AGENTS.md` / `02-architecture-and-code-design.md` layer rows against `ALLOWED_CROSS_LAYER_DEPS`. |
| 5 | **Context efficiency** | **PARTIAL** | Root `AGENTS.md` is `131` lines with routing table (`:95-118`); all 5 scoped `src/*/AGENTS.md` files are `49–57` lines (`command`: 49, `plugin`: 50, `protocol`: 54, `native`: 56, `server`: 57). | `docs/standards/01..08` total `7,448` lines (`02`: 1,049; `06`: 1,095; `07`: 1,212; `08`: 1,637) with no top-of-file section TOC/index and repeated enforcement legend blocks (`AGENTS.md:25`, `07:9`, `08:9`). Trim repetition and add compact section TOCs to >500-line standards. |
| 6 | **Immutable migration traceability** | **FAIL** | `docs/standards/MIGRATION_MAP.md` (`180` lines) maps root `AGENTS.md` §§1–6 and standards §§0–58 with classifications (`Preserved unchanged`, `Clarified`, `Strengthened`, `Conflicting (resolved)`). | `MIGRATION_MAP.md:8-16` has **no Git commit SHAs** (missing V1 baseline SHA e.g. `be4614c` / `678be9b`, V2 SHA `2cb2b6b`, and V2.1 target SHA). Add immutable commit hashes and verify semantic diff against `be4614c`. |
| 7 | **Real agent evaluations** | **FAIL** | `docs/standards/08-docs-review-dod-and-references.md:534` defines scenario-based validation in prose; `tools/cli/test_check_governance.py` only tests synthetic CLI fixtures. | No agent eval harness, scenario runner, or recorded agent evaluation runs exist anywhere in the repo. Add a minimal scenario set + recorded evaluation results covering architecture, vanilla parity, FFI, security, performance, Git safety, and scope control. |
| 8 | **Enforcement honesty** | **PARTIAL** | `AGENTS.md:25` and `docs/standards/01-governance-and-agent-contract.md` §1.2 define the 5-level Enforcement Status Taxonomy; `07-tooling-ci-and-git-workflow.md:430` accurately describes `governance_check`. | **Overclaim at `docs/standards/08-docs-review-dod-and-references.md:262`**: claims `root AGENTS.md size cap` and `standards routing` are `Automatically Enforced` via `tools/cli/check_governance.py`, but neither check exists in `check_governance.py`. Either implement both checks or downgrade the claim to `Manually Verified`. |
| 9 | **Product-surface completeness** | **PASS** | `docs/standards/01-governance-and-agent-contract.md:405-419` (§3.7) enumerates all 5 surface dimensions and explicitly states (`:419`): *"Do not test unrelated surfaces mechanically. For each task, explicitly document which surfaces were tested and why any omitted surface was deemed not applicable."* | None. |
| 10 | **Final acceptance** | **FAIL (Unverified for V2.1)** | V2 (`2cb2b6b`) is committed, but V2.1 hardening items (2, 3, 5, 6, 7, 8) are not yet implemented or verified via the full `run_ci.py` gate / remote CI. | Close gaps 2, 3, 5, 6, 7, 8, then run full `run_ci.py` gate and verify remote CI under Prime Orchestrator ownership. |

---

## 3. 100-Point Governance Acceptance Rubric (`08-docs-review-dod-and-references.md:513-526`)

| Dimension | Weight | Score | Evidence & Deduction Rationale |
|---|---:|---:|---|
| Repository-specific accuracy | 15 | **14** | Exact MC `26.3`/`777` & `26.66`/`2225` targets (`AGENTS.md:36-39`), accurate 9-layer DAG and 5 high-hazard `src/*/AGENTS.md` files; `-1` for `08:262` overclaim vs actual `check_governance.py` code. |
| Preservation of existing valid requirements | 15 | **13** | Full §§0–58 map in `docs/standards/MIGRATION_MAP.md`; `-2` because baseline/target Git SHAs are absent (`MIGRATION_MAP.md:8-16`), preventing immutable commit-level audit. |
| Architectural and code-quality guidance | 10 | **10** | Full alignment across `check_deps.py`, `AGENTS.md`, `02-architecture-and-code-design.md`, `ADR-0001`, `ADR-extension-architecture.md`, and `docs/ARCHITECTURE.md`; Anti-AI-Slop policy in `02` §10.16. |
| Principle-driven engineering judgment | 10 | **9** | Eight T3-adapted guiding principles (`AGENTS.md:10-19`) and 9-step decision procedure (`01` §1.7); `-1` because real agent adherence has not been evaluated (Item 7). |
| Evidence and verification integrity | 10 | **7** | Strong 7-tier parity reference hierarchy (`06` §27.7) and 10-level coverage taxonomy (`06` §30.7); `-3` for missing agent eval evidence and unexecuted V2.1 final gate. |
| Security and operational safety | 10 | **9** | Strong scoped `src/native/AGENTS.md` / `src/protocol/AGENTS.md` and prohibition guardrails (`AGENTS.md:122-131`); `-1` for fail-open `governance_check` in `run_ci.py:243`. |
| Context efficiency and discoverability | 10 | **7** | Lean root `AGENTS.md` (`131` lines) and scoped `AGENTS.md` (`49–57` lines); `-3` for 7,448-line standards corpus lacking section TOCs and unverified `root -> scoped` discoverability. |
| Automated enforcement quality | 10 | **6** | `check_governance.py` runs in `.github/workflows/ci.yml:183` and verifies files/links/stale refs/scoped line cap/`check_deps.py` docstring; `-4` for fail-open `run_ci.py:243`, unvalidated `#anchor` links (`check_governance.py:130-135`), missing root-size/routing checks, and missing negative fail-closed tests. |
| Multi-agent and Git workflow | 5 | **5** | Clear isolation, ownership (`wp_status.py`), dirty-tree preservation, and Conventional Commits (`07` §§40–44). |
| Documentation maintainability | 5 | **4** | Clean 8-doc modular layout and zero broken relative file links; `-1` for duplicated enforcement legends and missing `MIGRATION_MAP.md` commit SHAs. |
| **Total** | **100** | **84 / 100** | **Hard Veto: ACTIVE** (fail-open mandatory gate at `run_ci.py:243` + enforcement overclaim at `08:262` block V2.1 sign-off until resolved). |

---

## 4. Prioritized Follow-Up Action List (To Reach V2.1 Green)

1. **[P0 — Fail-Closed Gate]** `tools/cli/run_ci.py:243`: Unconditionally register `governance_check` (remove `if check_governance_script.is_file():` skip) so a missing/corrupted `check_governance.py` fails the gate; add negative fail-closed unit tests in `tools/cli/test_check_governance.py`.
2. **[P0 — Enforcement Honesty & Doc Integrity]** `tools/cli/check_governance.py`:
   - Validate Markdown `#heading-anchor` targets (using standard GitHub-style heading slugging, no heavy external library).
   - Verify root `AGENTS.md` links to all 8 `docs/standards/01..08` files and every active `src/**/AGENTS.md` file (`root -> scoped` discoverability).
   - Enforce root `AGENTS.md` line cap (e.g., `<= 200` lines) OR update `docs/standards/08-docs-review-dod-and-references.md:262` to match actual automated checks.
3. **[P1 — Immutable Traceability]** `docs/standards/MIGRATION_MAP.md:8-16`: Record exact Git commit SHAs (`be4614c` V1 modularization baseline, `2cb2b6b` V2 release, and the V2.1 hardening commit).
4. **[P1 — Real Agent Evaluations]** Add a compact, maintainable scenario evaluation suite (e.g., `docs/work/GOVERNANCE_EVAL_V2_1.md` + minimal scenario prompts) and record actual independent agent runs across architecture, vanilla parity, FFI, security, performance, Git safety, and scope control.
5. **[P2 — Context Efficiency]** Add compact section TOCs to `docs/standards/02`, `06`, `07`, and `08` (>1,000 lines each) and deduplicate repeated enforcement legend blocks into a single link to `01` §1.2.
6. **[P0 — Final Acceptance]** After P0/P1 fixes land, run the full `python -X utf8 tools/cli/run_ci.py` gate (zero skip flags), commit under Conventional Commits, and verify remote GitHub Actions CI.
