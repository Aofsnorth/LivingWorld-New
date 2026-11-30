# Research Cluster R2: Bedrock Edition Servers, Protocol Schemas & Cross-Edition Translation

> Date Opened: `2026-12-01`. Ideas and architectural principles only; zero code copied.

## Opened Primary Sources

1. **Mojang/bedrock-protocol-docs — Official Bedrock Network Protocol Schemas**
   - **URL**: [https://github.com/Mojang/bedrock-protocol-docs/blob/main/README.md](https://github.com/Mojang/bedrock-protocol-docs/blob/main/README.md)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Official Mojang repository publishing machine-readable `json/` schemas for Bedrock packets, types, and enums per release tag (e.g., `v1.26.66`, Protocol `2225`).
     - Explicitly notes that the Bedrock protocol changes release-over-release and release metadata is anchored to GitHub Releases.
   - **Decision Supported**: LivingWorld-New pins Bedrock exclusively to **`v1.26.66` (Protocol `2225`)** and generates `src/native/data/lw_bedrock_26_66_data.c` directly from official schema/data artifacts via `tools/codegen/gen_registries.py` (verified in WP F4).

2. **Dragonfly (`df-mc/dragonfly`) — Asynchronous Go Server for Minecraft: Bedrock Edition**
   - **URL**: [https://github.com/df-mc/dragonfly/blob/master/README.md](https://github.com/df-mc/dragonfly/blob/master/README.md)
   - **Date Opened**: `2026-12-01`
   - **License**: `MIT`
   - **Key Findings**:
     - Heavily asynchronous Bedrock Edition server written in Go, designed around clean subpackage separation, library-first modularity, and avoiding blocking the world tick on network I/O.
   - **Decision Supported**: Supports decoupling Bedrock transport I/O (`src/protocol/bedrock/{raknet,nethernet/*}.goose`) from the authoritative 20 Hz world tick and keeping protocol state strictly confined to `src/protocol/`.

3. **GeyserMC Ecosystem (`Geyser`, `mappings`, `mappings-generator`, `PackConverter`)**
   - **URL**: [https://github.com/GeyserMC](https://github.com/GeyserMC)
   - **Date Opened**: `2026-12-01`
   - **License**: `MIT`
   - **Key Findings**:
     - Demonstrates that Java↔Bedrock interoperability requires explicit, generated data mappings (`mappings-generator` / `mappings`) for blocks, items, entities, and inventories, plus dedicated resource pack conversion (`PackConverter`).
     - As a proxy, Geyser must reconstruct world/entity state on the wire; a native dual-edition server avoids proxy state-desync overhead by translating directly at the protocol boundary.
   - **Decision Supported**: LivingWorld-New uses a **single authoritative simulation** in canonical Java `26.3` state space with compiled O(1) Java↔Bedrock LUTs (`src/protocol/blockconv.goose`, `lw_bedrock_26_66_data.c`), cross-edition relay (`src/protocol/crossplay/*`), and Unified Resource Pack conversion (`src/protocol/resourcepack*.goose`).
