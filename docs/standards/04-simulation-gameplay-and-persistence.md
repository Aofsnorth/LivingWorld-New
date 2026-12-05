# LivingWorld-New Engineering Standards — Deterministic Simulation, World Generation, Gameplay & Persistence

> **Engineering Constitution V2** — Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md).
> Covers **Sections 18–20, 25**: Deterministic tick engineering, single-authoritative simulation & cross-edition observer parity, world generation & RNG exactness, gameplay correctness, and persistence/chunk durability invariants.
> Related standards: [Governance & Agent Contract](01-governance-and-agent-contract.md) | [Architecture & Code Design](02-architecture-and-code-design.md) | [Protocol, Bedrock & Security](05-protocol-bedrock-and-security.md) | [Testing, Oracle & Performance](06-testing-oracle-and-performance.md)

### Enforcement Status Legend

Every requirement group in this standard is tagged with its current enforcement status:

- **`Automatically Enforced`**: Verified automatically by CI/pre-commit scripts (e.g., `goose run tests/run_tests.goose`, `python tools/cli/check_deps.py`, `python -X utf8 tools/cli/run_ci.py`).
- **`Manually Verified`**: Mandatory normative rule verified via code review, targeted differential/oracle fixtures, or fault-injection tests rather than a single unconditional CI script.
- **`Recommended`**: Strong engineering default (`SHOULD`/`MAY`) where justified, documented deviations are permitted.

---

## 18. Deterministic Simulation and Tick Engineering

> **Enforcement:** `Manually Verified` (authoritative tick semantics, phase ordering, catch-up bounds, numerical determinism); `Automatically Enforced` (simulation-to-protocol layer isolation via `python tools/cli/check_deps.py` and unit/integration suites via `goose run tests/run_tests.goose`); `Recommended` (replay capture breadth where practical).

### 18.1 Authoritative tick rate (`Manually Verified`)

- Preserve the authoritative **20 Hz** simulation model.
- One normal simulation tick corresponds to the established **50 ms** scheduling target.
- Do **not** derive gameplay correctness directly from variable wall-clock execution duration.

### 18.2 Deterministic tick ordering (`Manually Verified`)

Every simulation tick MUST execute its canonical phase pipeline in deterministic order. Verify all relevant phases:

1. Tick phase boundaries and world-time advancement.
2. Scheduled block ticks.
3. Random ticks.
4. Neighbor updates.
5. Entity updates.
6. Block-entity updates.
7. Motion and physics integration.
8. Damage resolution.
9. Effect expiration.
10. Hunger and exhaustion.
11. Fluid propagation.
12. Redstone propagation.
13. Entity and chunk tracking.
14. Deferred state synchronization and edition fan-out.

- Do **not** reorder tick phases without authoritative target-version evidence (official Java `26.3` / BDS `1.26.66.1` server behavior or differential capture).
- Do **not** introduce nondeterministic map/set iteration orders into tick updates, neighbor notifications, or broadcast emission.

### 18.3 Wall-clock time (`Manually Verified`)

Use wall-clock time **only** for appropriate operational concerns such as:

- Connection timeouts.
- Performance measurement (MSPT, TPS, latency histograms).
- External-service deadlines.

Use authoritative simulation time (tick counters) for all gameplay rules that depend on ticks.

### 18.4 Catch-up behavior (`Manually Verified`)

- Bound server catch-up behavior appropriately.
- Do **not** allow unlimited deferred work to create uncontrolled latency spikes or unbounded resource growth.
- Changes to catch-up scheduling MUST preserve relevant observable gameplay semantics.

### 18.5 Event ordering (`Manually Verified`)

- Treat event order as an observable contract wherever ordering affects gameplay state or client-visible presentation.
- Do **not** sort, coalesce, or batch events merely to simplify implementation when ordering affects behavior.

### 18.6 Deterministic replay (`Recommended` / `Manually Verified` for bug reproductions)

Where practical, capture enough information to replay a scenario deterministically:

- Initial state.
- Seed.
- Inputs (client actions and commands).
- Tick schedule.
- External responses.
- Relevant random decisions.

Deterministic replay SHOULD reproduce the relevant defect without flakiness.

### 18.7 Numerical determinism (`Manually Verified`)

Respect target-specific numerical semantics:

- Float (`f32`) and double (`f64`) precision.
- Operation order.
- Rounding.
- Integer overflow semantics.
- Coordinate conversion.
- Quantization.
- Truncation.
- Floor and ceiling behavior.

Do **not** assume mathematically equivalent algebraic expressions produce identical floating-point outcomes.

### 18.8 Single authoritative simulation and cross-edition observer parity (`Automatically Enforced` layer boundary; `Manually Verified` runtime parity)

- **One authoritative simulation**: All gameplay rules MUST execute in shared simulation modules—never split gameplay rules into divergent Java vs. Bedrock implementations, and never leak wire protocol formats into simulation code (`Automatically Enforced` via `python tools/cli/check_deps.py`).
- **Single-tick cross-edition consistency**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`) and Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`) observers MUST see consistent world, block-state, entity, movement, combat, damage, health, inventory, animation, sound, particle/FX, and metadata state emitted from the **same** authoritative simulation tick.
- **Explicit edition-difference policy**: Where genuine, evidence-verified Java vs. Bedrock protocol or client-side incompatibilities exist, follow an explicit documented mechanics policy rather than ad-hoc silent divergence. Verify genuine edition differences against official target-version references instead of assuming identical semantics.

---

## 19. World Generation and RNG Exactness

> **Enforcement:** `Manually Verified` (bit-exact oracle parity, RNG discipline, 100-seed workload, raw diff acceptance); `Automatically Enforced` (unit/regression worldgen tests in `goose run tests/run_tests.goose`).

### 19.1 World-generation architecture (`Manually Verified`)

- Preserve established native SteelMC Overworld integration and relevant Nether/End generators.
- Significant architecture changes require empirical evidence and an approved architectural decision.

### 19.2 Exact world-generation requirements (`Manually Verified`)

Verify exact target-version fidelity across:

- Random-number algorithms.
- Seed derivation.
- RNG call order.
- RNG call count.
- Noise functions.
- Biome selection.
- Terrain density.
- Surface rules.
- Aquifers.
- Carvers.
- Ores.
- Vegetation.
- Structures.
- Features.
- Jigsaw placement.
- Block-state placement.
- Dimension behavior.
- Chunk boundaries.

### 19.3 No approximation claims (`Manually Verified`)

- A visually similar world is **not** bit-exact world generation.
- Do **not** treat approximate biome distributions or terrain shapes as exact parity.

### 19.4 RNG consumption and parity discipline (`Manually Verified`)

**Never replace vanilla RNG mechanics with ad-hoc approximations, simplified PRNGs, or heuristics without authoritative oracle proof.**

For every world-generation and gameplay feature requiring deterministic equality, match:

- Random source (e.g., Legacy/LCG vs. Xoroshiro128++ where vanilla specifies each).
- Initial seed.
- Seed mixing and positional hashing.
- Call sequence.
- Call count.
- Distribution and rejection sampling behavior.
- Numeric conversion.
- Feature ordering.

Changing even one random call can cascade into observable divergence across later features or ticks.

### 19.5 Chunk generation order (`Manually Verified`)

Verify that generation remains identical and correct when chunks are requested in different orders. Test:

- Adjacent chunks.
- Negative coordinates.
- Dimension boundaries.
- Structure intersections.
- Cross-chunk features.
- Deferred generation.
- Relevant asynchronous generation paths.

### 19.6 Mandatory final workload (`Manually Verified`)

Final world-generation acceptance requires at least:

- **100** distinct seeds.
- **100** chunks per seed per supported dimension.
- Relevant coverage of every supported biome.
- Relevant coverage of every supported structure.
- Multiple generation orders.
- **Zero** unexplained block-state mismatches.

This numeric workload is a minimum floor; it does **not** substitute for targeted coverage of rare structures or features.

### 19.7 No unauthorized normalization (`Manually Verified`)

- Do **not** normalize away meaningful block-state differences.
- For example, raw differences between distinct air-related states MUST remain visible unless an explicitly authorized policy establishes a different comparison contract.
- A normalized diagnostic report MUST NOT replace the strict raw acceptance result.
- Never expand normalization or suppress differences merely to make comparison reports pass.

---

## 20. Gameplay Correctness

> **Enforcement:** `Manually Verified` (official Java `26.3` / BDS `1.26.66.1` oracle & differential parity, physical-mechanic testing, cross-edition observer checks); `Automatically Enforced` (deterministic gameplay & crossplay test suites in `goose run tests/run_tests.goose` and `python -X utf8 tools/cli/run_ci.py`).

### 20.1 General principle and evidence hierarchy (`Manually Verified`)

Gameplay rules MUST originate from authoritative target-version behavior. Do **not** derive vanilla behavior solely from community descriptions, wiki summaries, or nearby Minecraft versions.

Follow the evidence reference hierarchy (see [Testing, Oracle & Performance](06-testing-oracle-and-performance.md)):

1. Official target-version server behavior (Java `26.3` server / BDS `1.26.66.1`).
2. Official target-version registries and protocol schemas.
3. Reproducible differential captures (controlled seeds, configs, tick schedules, client actions).
4. Legally permissible source or bytecode research.
5. Verified technical documentation.
6. Peer-reviewed research and established engineering literature.
7. Mature open-source implementations as secondary references only.

Never substitute another third-party server's behavior for official vanilla behavior without documenting the limitation.

### 20.2 Player movement (`Manually Verified` / `Automatically Enforced` via regression tests)

Verify applicable:

- Walking.
- Sprinting.
- Sneaking.
- Jumping.
- Falling.
- Swimming.
- Climbing.
- Flying.
- Elytra movement.
- Vehicle movement.
- Collision.
- Ground contact.
- Step behavior.
- Relevant movement attributes.
- Teleportation.
- Position correction.

Preserve the correct interaction between authoritative server movement and client synchronization.

### 20.3 Collision and physics (`Manually Verified`)

Validate:

- Collision shapes.
- Coordinate boundaries.
- Axis resolution.
- Contact detection.
- Movement order.
- Velocity changes.
- Block effects.
- Entity collision.
- Fluid effects.
- Numerical precision.

Do **not** substitute arbitrary bounding boxes where exact target shapes are required.

### 20.4 Damage sources (`Manually Verified`)

Verify applicable:

- Cactus contact.
- Magma contact.
- Falling.
- Physical fire.
- Residual burning.
- Lava.
- Drowning.
- Starvation.
- Poison.
- Wither.
- Suffocation.
- Environmental hazards.
- Mob attacks.
- Player combat.
- Projectiles.
- Explosions.
- Command-induced damage.

### 20.5 Damage eligibility (`Manually Verified`)

Distinguish:

- Damage attempts.
- Accepted damage.
- Rejected damage.
- Invulnerability.
- Immunity.
- Resistance.
- Armor.
- Enchantment effects.
- Absorption.
- Fatal damage.
- Non-fatal damage.

Do **not** infer damage acceptance solely from a health difference.

### 20.6 Damage feedback (`Manually Verified`)

Verify:

- Health synchronization.
- Damage event.
- Sound.
- Hurt animation.
- Entity metadata.
- Motion.
- Knockback.
- Fire flags.
- Air supply.
- Absorption.
- Death presentation.
- Observer feedback (across both Java `26.3` and Bedrock `26.66` observers).

Health equality without corresponding observable feedback is incomplete parity.

### 20.7 Physical versus artificial scenarios (`Manually Verified`)

- Physical gameplay verification MUST exercise the actual physical mechanic.
- Do **not** replace cactus contact, lava contact, physical fire, drowning, or collision scenarios with `/damage` merely because the final health value appears similar.
- Command-induced damage requires its own dedicated scenarios.

### 20.8 Overlapping conditions (`Manually Verified`)

Test relevant interactions such as:

- Simultaneous environmental hazards.
- Water and fire.
- Lava and immunity.
- Damage during invulnerability.
- Damage during movement.
- Fatal versus non-fatal transitions.
- Effects applied during damage.
- Multiple observers (same-edition and cross-edition).
- Entity removal during synchronization.

Do **not** generalize a rule from one isolated fixture without evidence.

### 20.9 Containers and inventories (`Manually Verified`)

Verify:

- Slot identities.
- Stack sizes.
- Item metadata.
- Transaction validation.
- Click semantics.
- Drag behavior.
- Quick movement.
- Container synchronization.
- Crafting.
- Fuel consumption.
- Furnace output.
- Hopper movement.
- Enchantment operations.
- Invalid transactions.

Client-provided inventory state is **never** authoritative.

### 20.10 Commands (`Manually Verified` / `Automatically Enforced` via command tests)

- Verify command parsing, permissions, execution, feedback, and state transitions.
- Do **not** claim command parity based solely on command-tree advertisement.

### 20.11 Mobs and AI (`Manually Verified`)

Verify:

- Spawn eligibility.
- Despawn behavior.
- Pathfinding.
- Target selection.
- Movement.
- Combat.
- Brain state.
- Relevant random decisions (matching vanilla RNG discipline under §19.4).
- Attributes.
- Entity metadata.
- Drops.
- Experience.
- Boss and raid behavior.

Do **not** claim behavioral mob coverage merely because an entity can spawn.

### 20.12 Redstone and block mechanics (`Manually Verified`)

Verify applicable:

- Update ordering.
- Signal propagation.
- Scheduled delays.
- Neighbor notifications.
- Piston movement.
- Block interactions.
- Device state.
- Cross-chunk behavior.

Avoid approximate redstone algorithms that match only simple examples.

### 20.13 Cross-edition observer parity, product surfaces, and honest coverage (`Manually Verified`)

Whenever gameplay, entity, combat, world, or FX behavior changes, evaluate all applicable product surfaces and document why each relevant surface was tested or deemed not applicable (do not test unrelated surfaces mechanically):

- **Edition interactions**: Java `26.3` clients, Bedrock `26.66` clients, Java observing Bedrock entities, Bedrock observing Java entities, same-edition interactions, and cross-edition interactions.
- **Player lifecycle**: Login/authentication, spawn, respawn, reconnect, disconnect, death, dimension changes, teleportation, persistence/reload, and error/timeout paths.
- **State and presentation**: Authoritative server state, client-visible state, packet ordering, packet timing, recipient selection, sounds, particles/FX, animations, entity metadata, health/inventory synchronization, and observer feedback.
- **Honest coverage reporting**: Classify parity claims strictly using the 10-level taxonomy (`Not implemented`, `Implemented but untested`, `Unit-tested`, `Integration-tested`, `Oracle-observed`, `Differentially verified`, `Partially verified`, `Known mismatch`, `Blocked`, `Fully verified within a defined scope`). Never report 100% vanilla parity based on registry coverage, unit tests, successful login, or isolated gameplay scenarios.

---

## 25. Persistence and Data Integrity

> **Enforcement:** `Manually Verified` (crash-consistency fault injection, migration review, cross-platform durability analysis); `Automatically Enforced` (serialization/round-trip and corruption unit tests in `goose run tests/run_tests.goose`).

### 25.1 Existing storage contract (`Manually Verified`)

Preserve the established storage contract:

- **LWR2 v6** paletted persistence.
- **Java DataVersion `5023`**.
- Relevant **Anvil** conversion behavior.

Always inspect and verify the actual current on-disk format before modifying it.

### 25.2 Persistence correctness and round-trip invariants (`Automatically Enforced` unit tests; `Manually Verified` full-world saves)

Validate lossless round-trip equality across save/reload cycles for:

- Serialization and deserialization.
- Round-trip equality (in-memory state -> persisted bytes -> reloaded state).
- Chunk state (sections, palettes, heightmaps, lighting/biomes where persisted).
- Block entities.
- Entities.
- Player data.
- Inventory.
- Scheduled state (block/fluid ticks) where applicable.
- Version metadata.
- Dimension identity.

### 25.3 Corrupted input (`Automatically Enforced` negative tests; `Manually Verified` fuzz/fault coverage)

Fail closed—reject or safely isolate:

- Invalid lengths.
- Invalid offsets.
- Unsupported versions.
- Truncated records.
- Invalid compressed data.
- Invalid palette references.
- Inconsistent metadata.

Do **not** silently replace corrupted authoritative data with fabricated defaults.

### 25.4 Migration (`Manually Verified`)

Any persistence format migration MUST include:

- Explicit justification.
- Compatibility analysis.
- Backup strategy.
- Recovery strategy.
- Migration tests.
- Round-trip verification.
- Failure handling.
- Platform-specific analysis (Windows, Linux, macOS) where applicable.

### 25.5 Chunk durability and crash consistency (`Manually Verified`)

- Use atomic or appropriately crash-consistent write protocols wherever supported: write complete payload to a staging/temporary file, flush buffers to stable storage (`fsync`/OS equivalent where supported), and atomically replace the target file/record.
- Ensure a crash or power loss mid-write MUST leave either the prior valid committed chunk/world record intact or the complete new record—never a torn, half-written authoritative region or metadata file.
- Test:
  - Interrupted writes.
  - Partial writes.
  - Failed replacement (e.g., Windows file-lock contention or permission failure).
  - Recovery from leftover temporary files.
  - Unexpected shutdown and warm/clean restart behavior.
- Explicitly document platform-specific durability limitations (Windows vs. Linux vs. macOS).

### 25.6 User worlds (`Manually Verified`)

- Never perform destructive tests against user-owned world saves.
- Always use isolated fixtures and temporary copies.
- Do **not** delete actual world data to make a failing migration appear successful.
