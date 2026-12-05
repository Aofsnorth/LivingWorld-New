# `src/plugin/` — Scoped Engineering Instructions

> Subsystem scope for `src/plugin/` (plugin host, IPC bridge, compatibility adapters, datapack/add-on loaders, lifecycle, and security).
> Global constitution and mandatory gates live in [`../../AGENTS.md`](../../AGENTS.md).
> Architecture DAG rules live in [`../../docs/standards/02-architecture-and-code-design.md`](../../docs/standards/02-architecture-and-code-design.md).
> Authoritative ecosystem status lives in [`../../docs/COMPATIBILITY_MATRIX.md`](../../docs/COMPATIBILITY_MATRIX.md).
> Do not duplicate root rules here; only high-hazard local invariants apply below.

---

## 1. Zero-Cross-Layer-Import Leaf Layer

- `tools/cli/check_deps.py` enforces `"plugin": frozenset()`.
- Modules in `src/plugin/` **MAY** import only `std` and intra-layer `plugin.*` modules.
- Modules in `src/plugin/` **MUST NOT** import `core`, `gameplay`, `world`, `entity`, `command`, `protocol`, or `server`.
- Expose hooks, traits, and host callbacks via `types.goose`, `event_bus.goose`, and `bridge.goose`; wire server-side bindings from `src/server/` rather than pulling runtime layers into `src/plugin/`.

## 2. IPC Framing & Boundary Hardening

- Treat every IPC, sidecar, manifest, datapack, and resource-pack input as untrusted.
- Every IPC/sidecar frame **MUST** validate framing markers, header/payload bounds, length ceilings, version/opcode validity, and caller permissions before dispatch.
- Fail closed on truncated, oversized, malformed, or out-of-order frames; never panic or leak host memory across IPC boundaries.
- Keep `tools/difftest/test_ipc_framing_fuzz.py` (`274/274`) passing on every change touching framing, `bridge.goose`, or `security.goose`.

## 3. Honest 9-Level Extension Compatibility Taxonomy

- Classify every ecosystem adapter (`bukkit_compat.goose`, `fabric_quilt_compat.goose`, `forge_neoforge_compat.goose`, `sponge_folia_compat.goose`, `pmmp_compat.goose`, `nukkit_compat.goose`, `bedrock_hosts_compat.goose`, `bedrock_addon.goose`, `datapack_loader.goose`) strictly under the 9-level taxonomy in [`../../docs/COMPATIBILITY_MATRIX.md`](../../docs/COMPATIBILITY_MATRIX.md).
- **NEVER** overclaim unmodified foreign `.jar`, `.phar`, or `.dll` bytecode/native binary execution where only bridge, manifest, API-surface, or data-driven support exists.
- Whenever adapter capabilities or statuses change, update [`../../docs/COMPATIBILITY_MATRIX.md`](../../docs/COMPATIBILITY_MATRIX.md) in the same change so `compatibility_matrix_drift_check` stays green.

## 4. Safe Reload, Lifecycle, Security & Telemetry Invariants

- **Lifecycle (`lifecycle.goose`, `resolver.goose`, `registry.goose`)**: Enforce valid state transitions (`load -> enable -> disable -> unload`), deterministic dependency ordering, and complete teardown of event listeners, scheduled tasks, and registry entries on disable/unload.
- **Reload (`reload_manager.goose`)**: Reloads **MUST** validate manifests/dependencies before committing state and roll back cleanly on failure so no dangling hooks, orphaned scheduler jobs, or half-applied registries survive.
- **Security (`security.goose`)**: Enforce deny-by-default capability/permission checks, reject path traversal in pack/datapack/script paths, and isolate sidecar/script execution (`bedrock_script_runtime.goose`, `datapack_runtime.goose`).
- **Telemetry (`telemetry.goose`)**: Keep plugin metrics bounded and non-blocking; never log secrets/tokens or introduce unbounded per-tick allocations.

## 5. Local Verification Commands

Run from the repository root after editing `src/plugin/`:

```bash
python tools/cli/check_deps.py
python -X utf8 tools/difftest/test_ipc_framing_fuzz.py
python -X utf8 tools/cli/run_ci.py
```

- `check_deps.py` verifies `"plugin": frozenset()` has zero forbidden cross-layer imports.
- `test_ipc_framing_fuzz.py` verifies all `274/274` IPC framing and boundary hardening cases pass.
- `run_ci.py` executes the full CI suite including `compatibility_matrix_drift_check` and Goose formatting/type checks.
