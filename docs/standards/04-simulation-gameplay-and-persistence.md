# LivingWorld-New Engineering Standards — Deterministic Simulation, World Generation, Gameplay & Persistence

> Part of the [LivingWorld-New Engineering Constitution](../../AGENTS.md). Sections 18–20, 25: Tick engineering, world generation & RNG exactness, gameplay correctness, and persistence/data integrity.

---

## 18. Deterministic Simulation and Tick Engineering

### 18.1 Authoritative tick rate

Preserve the authoritative 20 Hz simulation model.

One normal simulation tick corresponds to the established 50 ms scheduling target.

Do not derive gameplay correctness directly from variable wall-clock execution duration.

### 18.2 Tick ordering

Verify relevant:

- Tick phases.
- Scheduled block ticks.
- Random ticks.
- Neighbor updates.
- Entity updates.
- Block-entity updates.
- Motion.
- Damage.
- Effect expiration.
- Hunger.
- Fluid propagation.
- Redstone propagation.
- Tracking.
- Deferred synchronization.

Do not reorder phases without authoritative evidence.

### 18.3 Wall-clock time

Use wall-clock time for appropriate operational concerns such as:

- Connection timeouts.
- Performance measurement.
- External-service deadlines.

Use simulation time for gameplay rules that depend on ticks.

### 18.4 Catch-up behavior

Bound server catch-up behavior appropriately.

Do not allow unlimited deferred work to create uncontrolled latency or resource growth.

Changes to catch-up scheduling MUST preserve relevant observable semantics.

### 18.5 Event ordering

Treat event order as an observable contract where applicable.

Do not sort or batch events merely to simplify implementation when ordering affects behavior.

### 18.6 Deterministic replay

Where practical, capture enough information to replay:

- Initial state.
- Seed.
- Inputs.
- Tick schedule.
- External responses.
- Relevant random decisions.

Deterministic replay SHOULD reproduce the relevant defect.

### 18.7 Numerical determinism

Respect target-specific:

- Float and double precision.
- Operation order.
- Rounding.
- Integer overflow semantics.
- Coordinate conversion.
- Quantization.
- Truncation.
- Floor and ceiling behavior.

Do not assume mathematically equivalent expressions produce identical floating-point outcomes.

---

## 19. World Generation and RNG Exactness

### 19.1 World-generation architecture

Preserve established native SteelMC Overworld integration and relevant Nether/End generators.

Significant architecture changes require evidence and an approved decision.

### 19.2 Exact world-generation requirements

Verify:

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

### 19.3 No approximation claims

A visually similar world is not bit-exact world generation.

Do not treat approximate biome distributions or terrain shapes as exact parity.

### 19.4 RNG consumption

For features requiring deterministic equality, match:

- Random source.
- Initial seed.
- Seed mixing.
- Call sequence.
- Call count.
- Distribution.
- Numeric conversion.
- Feature ordering.

Changing one random call can affect later observable behavior.

### 19.5 Chunk generation order

Verify that generation remains correct when chunks are requested in different orders.

Test:

- Adjacent chunks.
- Negative coordinates.
- Dimension boundaries.
- Structure intersections.
- Cross-chunk features.
- Deferred generation.
- Relevant asynchronous generation paths.

### 19.6 Mandatory final workload

Final world-generation acceptance requires at least:

- 100 distinct seeds.
- 100 chunks per seed per supported dimension.
- Relevant coverage of every supported biome.
- Relevant coverage of every supported structure.
- Multiple generation orders.
- Zero unexplained block-state mismatches.

The numeric workload is a minimum.

It does not substitute for targeted coverage of rare structures or features.

### 19.7 No unauthorized normalization

Do not normalize away meaningful block-state differences.

For example, raw differences between distinct air-related states MUST remain visible unless an explicitly authorized policy establishes a different comparison contract.

A normalized diagnostic report MUST NOT replace the strict raw acceptance result.

---

## 20. Gameplay Correctness

### 20.1 General principle

Gameplay rules MUST originate from authoritative target behavior.

Do not derive vanilla behavior solely from community descriptions or nearby versions.

### 20.2 Player movement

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

Preserve the correct interaction between authoritative movement and client synchronization.

### 20.3 Collision and physics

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

Do not substitute arbitrary bounding boxes where exact target shapes are required.

### 20.4 Damage sources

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

### 20.5 Damage eligibility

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

Do not infer damage acceptance solely from a health difference.

### 20.6 Damage feedback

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
- Observer feedback.

Health equality without corresponding observable feedback is incomplete parity.

### 20.7 Physical versus artificial scenarios

Physical gameplay verification MUST exercise the actual physical mechanic.

Do not replace cactus contact, lava contact, physical fire, drowning, or collision scenarios with `/damage` merely because the final health value appears similar.

Command-induced damage requires its own scenarios.

### 20.8 Overlapping conditions

Test relevant interactions such as:

- Simultaneous environmental hazards.
- Water and fire.
- Lava and immunity.
- Damage during invulnerability.
- Damage during movement.
- Fatal versus non-fatal transitions.
- Effects applied during damage.
- Multiple observers.
- Entity removal during synchronization.

Do not generalize a rule from one isolated fixture without evidence.

### 20.9 Containers and inventories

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

Client-provided inventory state is not authoritative.

### 20.10 Commands

Verify command parsing, permissions, execution, feedback, and state transitions.

Do not claim command parity based solely on command-tree advertisement.

### 20.11 Mobs and AI

Verify:

- Spawn eligibility.
- Despawn behavior.
- Pathfinding.
- Target selection.
- Movement.
- Combat.
- Brain state.
- Relevant random decisions.
- Attributes.
- Entity metadata.
- Drops.
- Experience.
- Boss and raid behavior.

Do not claim behavioral mob coverage merely because an entity can spawn.

### 20.12 Redstone and block mechanics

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

---

## 25. Persistence and Data Integrity

### 25.1 Existing storage contract

Preserve the established:

- LWR2 v6 paletted persistence.
- Java DataVersion 5023.
- Relevant Anvil conversion behavior.

Verify the actual current format before modifying it.

### 25.2 Persistence correctness

Validate:

- Serialization.
- Deserialization.
- Round-trip equality.
- Chunk state.
- Block entities.
- Entities.
- Player data.
- Inventory.
- Scheduled state where applicable.
- Version metadata.
- Dimension identity.

### 25.3 Corrupted input

Reject or safely handle:

- Invalid lengths.
- Invalid offsets.
- Unsupported versions.
- Truncated records.
- Invalid compressed data.
- Invalid palette references.
- Inconsistent metadata.

Do not silently replace corrupted authoritative data with fabricated defaults.

### 25.4 Migration

Persistence migrations require:

- Explicit justification.
- Compatibility analysis.
- Backup strategy.
- Recovery strategy.
- Migration tests.
- Round-trip verification.
- Failure handling.
- Platform-specific analysis where applicable.

### 25.5 Crash consistency

Use atomic or appropriately crash-consistent operations where supported.

Test:

- Interrupted writes.
- Partial writes.
- Failed replacement.
- Recovery from temporary files.
- Unexpected shutdown.

Document platform limitations.

### 25.6 User worlds

Never perform destructive tests against user-owned world saves.

Use isolated fixtures and copies.

Do not delete actual world data to make a failing migration appear successful.
