# `src/command/` — Scoped Engineering Rules

> Scoped subsystem rules for command parsing, dispatch, execution, and player/world metadata stores.
> Inherits the [Root Engineering Constitution](../../AGENTS.md) and [Architecture & Code Design Standards](../../docs/standards/02-architecture-and-code-design.md) — do not duplicate root rules here.

---

## 1. Enforced Layer DAG & Edition Isolation

- **Allowed cross-layer imports**: `src/command/*` MAY import **only** `{core, plugin, gameplay, world, entity}` (enforced by `tools/cli/check_deps.py`).
- **Forbidden imports**: `src/command/*` MUST NEVER import `src/protocol/*` or `src/server/*`, and MUST NOT introduce intra-layer or cross-layer import cycles.
- **Reconciled `command -> plugin` boundary**: Keep all plugin lifecycle, bridge, and telemetry command queries strictly confined to [`ext_commands.goose`](ext_commands.goose). Do NOT leak `plugin::*` imports or extension coupling into vanilla command handlers (`handlers/`, `engine/`, `state/`, `data/`).

## 2. Command Tree & Dispatch Parity (Java 26.3 / Protocol 777)

- **Brigadier synchronization**: Whenever adding, renaming, or changing command syntax, aliases, literals, or argument parsers in `engine/` or `handlers/`, keep the wire command graph synchronized with Protocol 777 Brigadier builders in:
  - [`src/protocol/java_packets/commands.goose`](../protocol/java_packets/commands.goose)
  - [`src/protocol/java_packets/commands_builders.goose`](../protocol/java_packets/commands_builders.goose)
  - [`src/protocol/java_packets/commands_ext.goose`](../protocol/java_packets/commands_ext.goose)
- **Authoritative reference**: Verify command literals, argument types, and permission levels against the extracted Official Java 26.3 report at `.cache/mc-26.3/generated/reports/commands.json` (when present locally) and live Java 26.3 oracle outputs.
- **Edition neutrality**: Return structured command results and mutate shared simulation/store state only; never embed Java or Bedrock packet framing inside `src/command/`.

## 3. State & Store Invariants (`state/`)

Keep [`state/player_meta_store.goose`](state/player_meta_store.goose) defaults and transitions strictly faithful to Vanilla Java 26.3:

- **Bossbars**: Newly created bossbars MUST default to **zero player subscribers** until explicitly assigned via `/bossbar set <id> players <targets>` — never auto-subscribe online players on creation.
- **Scoreboards**: Newly added scoreboard objectives MUST remain undisplayed (`displaySlot` unset) until explicitly assigned via `/scoreboard objectives setdisplay <slot> <objective>` — never auto-assign to `sidebar`.
- **Selector & coordinate determinism**: Preserve deterministic target-selector ordering, permission gating, and command-feedback semantics across `/execute` chains (`engine/dispatch_execute.goose`, `engine/dispatch_exec_cond.goose`).

## 4. High-Hazard Pitfalls

- Do not widen `ext_commands.goose` plugin access into `handlers/` or `engine/`.
- Do not hardcode obsolete Minecraft versions or legacy command aliases removed before `26.3`.
- Do not bypass `check_deps.py` or `docs/OWNERSHIP.md` when adding or splitting files under `src/command/`.

## 5. Local Verification Commands

Run these targeted checks when modifying `src/command/` (before the full pre-commit gate in [`../../AGENTS.md`](../../AGENTS.md)):

```bash
python tools/cli/check_deps.py
goose format --check src/command tests/test_area11_commands.goose
goose check livingworld.goose
goose run tests/test_area11_commands.goose
python -X utf8 tools/difftest/s7_world_systems_fx_oracle.py --help
```

For live paired oracle parity on bossbar, scoreboard, title, weather, and world-command state, run `tools/difftest/s7_world_systems_fx_oracle.py` with isolated ports against `.cache/mc-26.3/server.jar` and a freshly built `./livingworld.exe` (never build `livingworld.exe` concurrently with a live runner).
