# ADR-0001: Layered Acyclic Module DAG & Generated Indexes

- **Status:** Accepted & Enforced in CI (`tools/cli/check_deps.py`, `tools/codegen/gen_indexes.py`)
- **Date:** `2026-12-03` (reconciled `2026-12-05` with `tools/cli/check_deps.py`, [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md), and [`docs/standards/02-architecture-and-code-design.md`](../standards/02-architecture-and-code-design.md) §8)

## Context & Problem
A multi-agent codebase with Goose modules across `core`, `plugin`, `gameplay`, `world`, `entity`, `command`, `protocol`, and `server` layers will quickly accumulate circular imports, shared-file merge conflicts, and edition leakage into domain simulation if module boundaries are only enforced by manual review.

## Options Considered
1. **Unconstrained flat package imports**: Fast initially, but causes cyclic dependencies, high merge contention, and Bedrock/Java protocol leakage into gameplay/world logic.
2. **Strict layered acyclic DAG + directory-generated indexes (Selected)**: Enforce directional layering (`core` and `plugin` as zero-cross-layer-import leaf layers; `gameplay -> world -> entity -> command -> protocol -> server`) via automated CI (`tools/cli/check_deps.py`) and deterministic directory-driven index generation (`tools/codegen/gen_indexes.py`).

## Decision & Justification
Adopt the strict acyclic layered DAG enforced by `tools/cli/check_deps.py` (see [`docs/standards/02-architecture-and-code-design.md`](../standards/02-architecture-and-code-design.md) §8) and deterministic index generation (`tools/codegen/gen_indexes.py --check`):
- `src/core/*` and `src/plugin/*` are **zero-cross-layer-import leaf layers** (`"core": frozenset()`, `"plugin": frozenset()` — only `std` and intra-layer imports are permitted).
- `src/gameplay/*` may import `{core}`; `src/world/*` may import `{core, gameplay}`; `src/entity/*` may import `{core, gameplay, world}`.
- `src/command/*` may import `{core, plugin, gameplay, world, entity}` (specifically `src/command/ext_commands.goose` imports `plugin.{types,lifecycle,telemetry}`).
- `src/protocol/*` may import `{core, plugin, gameplay, world, entity, command}`; `src/server/*` may import all preceding layers.
- Domain layers (`core`, `plugin`, `gameplay`, `world`, `entity`, `command`) MUST NEVER import `src/protocol/*`.

This eliminates central registration hotspots for parallel WPs and guarantees clean separation of concerns.

## Consequences & Performance Implications
- **Positive**: Zero cyclic imports, zero domain-layer edition leakage, parallel WP development with minimal merge conflicts, and deterministic builds.
- **Trade-offs**: Shared cross-layer contract changes require an explicit Interface Change Request (ICR) rather than ad-hoc back-imports.
- **Performance**: Zero runtime overhead; enables tighter compiler analysis and cleaner data-oriented module ownership.

## Verification Status
- **Verified**: `tools/cli/check_deps.py --json` PASS (`0` violations, `0` cycles) and `tools/codegen/gen_indexes.py --check` PASS on `staging/w8-batch1 @ 2d33fde`.
