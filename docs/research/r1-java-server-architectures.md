# Research Cluster R1: Modern Java Minecraft Server Architectures & Tick Loops

> Date Opened: `2026-12-01`. Ideas and architectural principles only; zero code copied.

## Opened Primary Sources

1. **CaffeineMC Lithium — Vanilla-Preserving Minecraft Optimization**
   - **URL**: [https://github.com/CaffeineMC/lithium](https://github.com/CaffeineMC/lithium)
   - **Date Opened**: `2026-12-01`
   - **License**: `GNU LGPLv3`
   - **Key Findings**:
     - Lithium (`0.26.4` for Minecraft `26.3.x`) improves server and client performance without altering vanilla game mechanics, visuals, or behavior.
     - Optimizations are decomposed into independent, toggleable subsystems with minimal cross-dependencies so regressions can be isolated and verified against vanilla.
   - **Decision Supported**: LivingWorld-New's optimization gate requires **zero observable difftest divergences** against Java `26.3` (`server.jar`); every hot-path optimization (random-tick inert-block skip, spatial CSR grid, zero-copy iteration) must preserve exact vanilla semantics.

2. **Valence — Rust ECS Framework for Minecraft: Java Edition Servers**
   - **URL**: [https://github.com/valence-rs/valence](https://github.com/valence-rs/valence)
   - **Date Opened**: `2026-12-01`
   - **License**: `MIT`
   - **Key Findings**:
     - Targets a single latest stable Minecraft version rather than multi-version compatibility layers (explicitly delegating legacy client support to external proxies if ever desired).
     - Generates static code/tables directly from official game data dumps into JSON and build-time codegen, uses a dedicated fast NBT library (`valence_nbt`), and uses spatial bounding volume hierarchies for fast entity queries.
   - **Decision Supported**: Reinforces LivingWorld-New's **single-target policy** (Java `26.3/777` & Bedrock `26.66/2225` only, zero compat layers), build-time official data codegen (`tools/codegen/gen_registries.py`), and contiguous spatial indexing (`src/entity/spatial.goose`).

3. **Minestom Documentation & Thread Architecture**
   - **URL**: [https://github.com/Minestom/wiki](https://github.com/Minestom/wiki)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Clean-room Minecraft server rewrite with zero Mojang code, explicitly separating world/instance management, feature modules, and thread architecture from wire framing.
   - **Decision Supported**: Confirms LivingWorld-New's strict clean-room layered DAG (`core -> gameplay -> world -> entity -> command -> protocol -> server`) with zero Mojang code and strict edition isolation.

4. **Fix Your Timestep! — Glenn Fiedler (Gaffer On Games)**
   - **URL**: [https://gafferongames.com/post/fix_your_timestep/](https://gafferongames.com/post/fix_your_timestep/)
   - **Date Opened**: `2026-12-01`
   - **Key Findings**:
     - Variable `dt` breaks physics determinism and causes tunneling/instability; fixed-timestep accumulator loops (`while accumulator >= dt`) guarantee exact reproducibility across runs.
     - Clamping frame time (`max steps per frame`) prevents the "spiral of death" when temporary CPU spikes exceed the tick budget.
   - **Decision Supported**: LivingWorld-New's authoritative 20 Hz simulation loop (`dt = 50 ms`) in `src/server/server_loop.goose` uses a fixed-timestep accumulator with bounded catch-up so tick-to-tick physics, combat, and redstone remain deterministic.
