# ADR-0001: Layered Acyclic Module DAG & Generated Indexes

- **Status:** Accepted & Enforced in CI (`tools/cli/check_deps.py`, `tools/codegen/gen_indexes.py`)
- **Date:** `2026-12-03` (codifying frozen M2 architecture from `docs/ARCHITECTURE.md`)

## Context & Problem
A multi-agent codebase with `395` Goose modules across core, world, gameplay, entity, command, protocol, and server layers will quickly accumulate circular imports, shared-file merge conflicts, and edition leakage into domain simulation if module boundaries are only enforced by manual review.

## Options Considered
1. **Unconstrained flat package imports**: Fast initially, but causes cyclic dependencies, high merge contention, and Bedrock/Java protocol leakage into gameplay/world logic.
2. **Strict layered acyclic DAG + directory-generated indexes (Selected)**: Enforce directional layering (`core -> world/gameplay/entity/command -> protocol -> server`) via automated CI (`check_deps.py`) and deterministic directory-driven index generation (`gen_indexes.py`).

## Decision & Justification
Adopt the strict acyclic layered DAG enforced by `tools/cli/check_deps.py` (`395` files, `2,146` edges, `0` violations, `0` cycles) and deterministic index generation (`tools/codegen/gen_indexes.py --check`, `459` files). This eliminates central registration hotspots for parallel WPs and guarantees clean separation of concerns.

## Consequences & Performance Implications
- **Positive**: Zero cyclic imports, zero domain-layer edition leakage, parallel WP development with minimal merge conflicts, and deterministic builds.
- **Trade-offs**: Shared cross-layer contract changes require an explicit Interface Change Request (ICR) rather than ad-hoc back-imports.
- **Performance**: Zero runtime overhead; enables tighter compiler analysis and cleaner data-oriented module ownership.

## Verification Status
- **Verified**: `tools/cli/check_deps.py --json` PASS (`0` violations, `0` cycles) and `tools/codegen/gen_indexes.py --check` PASS on `staging/w8-batch1 @ 2d33fde`.
