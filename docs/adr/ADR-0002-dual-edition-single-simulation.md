# ADR-0002: Single Authoritative Simulation for Java 26.3 & Bedrock 26.66

- **Status:** Accepted & Verified (`W15-P04` `crossplay_e2e` PASS)
- **Date:** `2026-12-03`

## Context & Problem
LivingWorld-New targets both Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`) and Bedrock Edition `26.66` / `1.26.66` (Protocol `2225`) with crossplay support. Maintaining two independent simulation engines would double bug surface, drift world state between editions, and violate DRY.

## Options Considered
1. **Dual independent simulation engines**: High duplication, divergent world/entity state, impossible crossplay consistency.
2. **Single server-authoritative simulation + isolated edition protocol adapters (Selected)**: Keep authoritative world, block, entity, container, combat, and command state in shared domain layers (`src/world`, `src/gameplay`, `src/entity`, `src/command`) and isolate wire framing, palette translation, and edition-specific HUD/UI in `src/protocol/java`, `src/protocol/bedrock`, and `src/protocol/crossplay`.

## Decision & Justification
Use one authoritative shared simulation with explicit edition adapters (`java_proto`, `bedrock_proto`, `crossplay`) and zero multi-version legacy compatibility branches (exclusive replacement targets only).

## Consequences & Performance Implications
- **Positive**: Consistent Java↔Bedrock crossplay (`crossplay_e2e` PASS), single source of truth for gameplay/world state, lower memory footprint (`16.21 MiB` RSS for `bots20` vs `1,083.79 MiB` Vanilla Java).
- **Trade-offs**: Subtle edition-specific mechanics (e.g., combat cooldowns, fire ticks, subchunk encoding) must be explicitly parameterized at documented boundaries (`combat::is_bedrock_mechanics()`) without leaking protocol types into domain modules.

## Verification Status
- **Verified**: `W15-P04` (`7/7` Bedrock & Crossplay E2E suites PASS) and `check_deps.py` (`0` domain edition leakage violations).
