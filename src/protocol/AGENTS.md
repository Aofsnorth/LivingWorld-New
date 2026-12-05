# `src/protocol/` — Scoped Agent Instructions

> **Scope**: `src/protocol/**` (Java & Bedrock wire codecs, session state machines, NBT, crossplay sync, resource packs, and skin bridge).
> **Authoritative Policy**: Inherits all project-wide rules from [`../../AGENTS.md`](../../AGENTS.md) and [`../../docs/standards/05-protocol-bedrock-and-security.md`](../../docs/standards/05-protocol-bedrock-and-security.md) (§§ 21–24). Do not weaken global constraints here.

---

## 1. Local Subsystem Invariants

1. **Exclusive protocol targets**:
   - Target **only** Java `26.3` (Protocol `777`, DataVersion `5023`, DP `121.0`, RP `97.1`) and Bedrock `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`), anchored to [`../core/version.goose`](../core/version.goose).
   - Reference packet IDs, metadata indices, and attribute IDs via canonical constants (`java_packets/constants.goose`, `bedrock_packets/*`); never add legacy protocol branches or duplicate version literals.
2. **Strict edition isolation (`check_deps.py`)**:
   - `src/protocol/java/**` and `src/protocol/java_packets/**` MUST NOT import `bedrock` or `bedrock_packets` (and vice versa).
   - Shared cross-edition translation and fan-out live strictly in `src/protocol/crossplay/**`.
   - Protocol adapters translate wire I/O and presentation only — never duplicate authoritative gameplay simulation from `src/gameplay/`, `src/world/`, or `src/entity/`.
3. **Wire decoder & parser safety**:
   - Validate VarInt/VarLong lengths, string/array counts, packet/compressed/decompressed sizes, buffer offsets, and NBT nesting depth **before** indexing or allocating.
   - Use overflow-safe arithmetic; reject malformed, truncated, or out-of-state frames deterministically without panicking or tearing down unrelated sessions.
4. **Packet absence & cross-edition observer parity**:
   - An unexpected or duplicate packet is a parity bug. Preserve sound/bossbar/scoreboard/particle culling, respawn/health deduplication, and observer visibility checks across Java-observing-Bedrock and Bedrock-observing-Java paths.
   - Verify Java Brigadier `CB_PLAY_COMMANDS` trees against `.cache/mc-26.3/generated/reports/commands.json` when available; never guess command node layouts.
5. **Bedrock transport & resource-pack guards**:
   - Follow [ADR-0004](../../docs/adr/ADR-0004-bedrock-nethernet-transport.md) for NetherNet signaling (`a=identity idp.domain=self`) and `ResourcePackStack` (`BaseGameVersion: *`, no synthetic `d34cfa4b` entry).
   - Preserve quarantine boundaries in [`./resourcepack_cooldown.goose`](./resourcepack_cooldown.goose): never add a production activation path for quarantined `v1.0.4`/`v1.0.5` `livingworld_bedrock_cooldown.mcpack` archives.

---

## 2. Local Operational Hazards

- **Shared-port collisions**: Never run live protocol/difftest captures against ports already in use by another worker or developer server; use isolated ports and temp world directories.
- **Round-trip blind spots**: Symmetric encoder/decoder unit tests can share the same layout bug; corroborate wire changes with official Java `26.3` / BDS `1.26.66.1` oracle captures or generated reports.
- **No broad process kills**: Clean up only server/oracle PIDs spawned by your own task.

---

## 3. Local Verification Commands

Run targeted checks during iteration (the full pre-commit gate in [`../../AGENTS.md`](../../AGENTS.md) remains mandatory before commit):

```bash
# Layer DAG & edition isolation
py -u tools/cli/check_deps.py --root .

# Main check & Goose protocol test suites
# (test_area01_java_protocol.goose is a module imported by tests/run_tests.goose)
goose check livingworld.goose
goose run tests/run_tests.goose
goose run tests/test_area02_bedrock_protocol.goose

# Difftest unit tests & IPC framing fuzz suite
py -u -m unittest discover -s tools/difftest -p "test_*.py"
py -X utf8 tools/difftest/test_ipc_framing_fuzz.py
```
