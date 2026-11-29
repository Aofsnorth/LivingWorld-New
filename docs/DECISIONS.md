# LivingWorld-New Engineering Decisions

## 2026-11-29 — Strict oracle evidence and damage feedback

- The earlier accepted worldgen delta (decision 6 below) is superseded by the strict zero-mismatch acceptance criterion. Existing measurements remain historical evidence of an unresolved gap.
- Use Java damage_event for the victim and observer, positional registered hurt sound only for nearby observers, and health metadata for both, based on actual nonlethal cactus traces. Do not send a second hurt animation or victim sound. Generated damage and sound IDs come from official data and the served registry order. The observer distance and independent sound-seed generation are provisional until exact oracle evidence is available.
- Keep the existing shared simulation and local working-tree changes; no large restructure before the differential safety net is complete.
- Do not label registry entries verified merely because their names occur in tests or scenario declarations. The coverage generator now identifies reference coverage explicitly and includes a gate for missing scenario references. A separate strict runtime proof per entry remains required.
- Separate enqueue tick evidence from socket receive windows. Java nonlethal cactus/magma metadata is queued in the Java adapter and flushed on the next tick; do not invent player velocity for the missing motion packet. Passive instrumentation is opt-in and is not a replacement for raw wire/state comparison.
- Physical lava adds a generic burn sound to both victim and nearby observer in addition to the observer-only hurt-on-fire sound; reuse the same generic burn frame per hit. Continuous lava damage interval is 10 ticks. Sound RNG, mixed-source immunity, exact tracking and fire flags are unresolved; the provisional pitch range is not proof of exact RNG parity.
- Use a required nonlethal health endpoint for the four-hit lava scenario, not an assumed number of wall-clock samples. Endpoint overshoot or post-settlement damage fails the probe. Preserve the earlier fatal capture for a separate death regression; do not reinterpret a death packet stream as nonlethal feedback.
- Use passive state-phase tracing to distinguish burn timer, isOnFire and tracked metadata. In the enclosed lava oracle the visual flag clears two ticks after sustained burn ends even though creative retains fireTicks=1/isOnFire=true. Preserve this internal state difference explicitly; the field-aware gate compares metadata and state-transition-relative latency, not complete state equality. Java fire-only environment metadata uses the existing deferred packet queue with an extra tick of delay; mixed metadata changes retain existing behavior. Only the isolated lava ignition/creative-clear fixture is oracle-verified so far. All-play recipient selection, concurrent flag changes and other transitions require further tracking work; Bedrock metadata scheduling is unchanged.
- For the observed Java instantaneous health command, queue shared domain state in dispatch and execute its explicit phase/outcome from the authoritative server tick; the Java adapter only publishes packets. Preserve direct instant-health application for existing non-command callers. Actual duration-one oracle and candidate traces match the selected T/T+1/T+2 feedback order; the candidate add occurs after dispatch rather than within command execution. The transient state and observed single particle color are a narrow incremental correction, not a general effect scheduler. Do not extrapolate other durations, particle mixtures, freeze, repeated effects or tracking without evidence.

## 2026-11-28 — Phase 0 / Phase 1 Decisions

### 1. Save Format & Old World Upgrade Policy
- **Decision**: Add `dataVersion: 5023`, `minecraftVersion: "26.3"`, and `versionHistory: ["26.3"]` to `level.json` (and `DataVersion: 5023` to Anvil `.mca` chunk NBT metadata). When loading an existing LivingWorld save without `dataVersion` (legacy pre-5023 LWR2 v5 save, which already uses Java 26.3 block state IDs), perform a one-way metadata upgrade to `dataVersion: 5023` and record the upgrade in `versionHistory`. Reject any save claiming an incompatible `dataVersion > 5023` or unknown chunk format version with a clear error message rather than silently corrupting chunks.
- **Rationale**: Existing LWR2 v5 chunks already store canonical 35,723-state Java 26.3 IDs, so upgrading metadata in-place is lossless and safe, while refusing incompatible versions prevents silent corruption.

### 2. Version Label & Clean Replacement Policy
- **Decision**: Replace `LWVersion` in `src/core/version.goose` in-place to target **Java `26.3` (protocol `777`)** and **Bedrock `26.66` (protocol `2225`)** exclusively (`label: "26.3 / 26.66"` or `"26 (C)"`, `java_builds: "26.3"`, `bedrock_builds: "26.66"`). Delete `src/native/data/lw_bedrock_26_50_data.c` and all `2193`/`26.52`/`26.50` constants, FFI symbols (`lw_br2193_*` -> `lw_br2225_*`), and branches. Retain negative protocol-rejection unit tests (asserting old protocols `776` and `2193` are rejected).
- **Rationale**: Matches the strict single-target replacement requirement with zero multi-version compatibility branches.

### 3. Pre-Existing Local Working Tree Changes
- **Decision**: Commit the clean, pre-existing local gameplay/physics feature changes (`src/entity/falling.goose`, `src/world/fluid.goose`, bucket handling, placement collision guard, dt-scaled anticheat, smooth Bedrock entity interpolation, Windows 1ms tick timer, and 682 lines of passing tests) as a baseline commit before branching Phase 1 worktrees, while leaving `config/config.yml` unstaged per `AGENTS.md` §5.
- **Rationale**: All 7 test suites pass with these changes, and git worktrees branch from `HEAD`; committing them prevents losing or conflicting with existing work.

### 4. Bedrock 2225 Reverse LUT Default-State Preference & Waterlogged/Light Bitsets
- **Decision**: When generating `k_br2225_rid_to_java` in `tools/gen_registries.py`, populate canonical Java `26.3` `"default": true` block states first before filling remaining states; mark intrinsically submerged blocks (`seagrass`, `tall_seagrass`, `kelp`, `kelp_plant`, `bubble_column`) in `k_br2225_java_waterlogged`; treat `*_leaves` as skylight-attenuating in `k_br2225_rid_blocks_light`.
- **Rationale**: Ensures every default Java block (such as `grass_block[snowy=false]` state `9` rather than `snowy=true` state `8`) round-trips cleanly `Java -> Bedrock 2225 -> Java` and matches vanilla heightmap/waterlogging semantics.

### 5. Java 26.3 `STOP_DESTROY` Ordinal (`3`) & Bedrock `ClickBlock` Container Opening
- **Decision**: Align all Java `26.3` `PlayerAction` tests to use ordinal `3` (`STOP_DESTROY_BLOCK`, as `1` is `CHANGE_DESTROY_DIR` and `2` is `ABORT_DESTROY_BLOCK` in `26.3`), and pass `container::Store&` into `bedrock_proto::handle_bedrock_click_block` so non-sneaking Bedrock `UseItem/ClickBlock` on `CHEST` or `FURNACE`/`FURNACE_LIT` opens the container and sends `ContainerOpen`.
- **Rationale**: Fixes real cross-edition container interaction parity and matches exact Java `26.3` wire ordinals.

### 6. Accepted Worldgen Delta (`steel_bridge.dll`)
- **Decision**: Accept the `0.2771%` block-state delta (`99.7229%` agreement across `49,152,000` blocks in `500` chunks) from prebuilt `steel_bridge.dll` (`SteelMC 0.16.0+mc26.3`) and deterministic pure-Goose Nether/End generators, logged transparently in `docs/BLOCKERS.md`.
- **Rationale**: Prebuilt native Rust bridge cannot be altered in this repository; terrain heightmaps, biomes (including `dappled_forest`), caves, and core structures match vanilla `26.3` to `99.7229%`.
