# LivingWorld-New Engineering Decisions

## 2026-11-30 — Bedrock 26.66 HUD channel verification and pack/cooldown hardening

- Primary-source verification confirms Protocol 2225 DDUI (`ClientboundDataDrivenUIShowScreen` 0x14D / `ClientboundDataStore`) is modal-only (CustomForm/MessageBox in Ore UI, blocking gameplay input) and `SetHud` (0x134) is visibility-only; no independent non-colliding HUD overlay channel exists in Bedrock 26.66/2225. Keep Bedrock cooldown HUD transport fail-closed and historical HUD packs quarantined.
- Bedrock 26.66 (2026-11-18, Protocol 2225) is Android/ChromeOS + BDS 1.26.66.1 only (0 packet changes vs 26.65); Windows retail 1.26.6501.0 is the latest Windows Protocol 2225 client.
- Completed pack lifecycle and server-authoritative cooldown state hardening: fail-closed Disconnect on invalid or out-of-order `ResourcePackClientResponse`, `MAX_PACK_ARCHIVE_BYTES` enforcement, `StartGame.TexturePackRequired` sync, `'_'` pack-version split fix in `resourcepack::find_by_pack_id`, and server-authoritative cooldown fixes across item-change, eat, break, pick, offhand, drop, spectator, respawn, and animate paths.

## 2026-11-30 — Physical ignition, random tick rules and admission

Fire Resistance is damage eligibility, not ignition immunity, for the observed Java physical-fire case. Do not change lava, mixed-source or Bedrock behavior without separate oracle evidence. Official 26.3 Level initializes its level RNG and sound seed generator separately from world seed using unique runtime seeds; existing same-scenario oracle captures differ in their post-ignition timer. Preserve strict comparison and investigate RNG streams with controlled initialization rather than replaying recorded outputs.

Random tick speed is world simulation state; zero consumes no random tick draws, and both edition spellings map to the same supported rule. Direct sampled-state lookup removes redundant world indexing, not random draws or mutations. The existing wall-time budget can defer chunks and now checks exceptionally high speeds within a section; this is an explicit overload approximation, not vanilla scheduling parity.

Admission requires exact canonical protocol IDs and exact NetworkSettings size. Duplicate Bedrock Login cannot create another player or restart pack negotiation. This does not certify authentication, abnormal endpoint reuse, or full Bedrock gameplay parity. Keep historical HUD quarantine intact.

## 2026-11-30 — Supersede shared-text HUD experiments

Quarantine all versions of the historical cooldown UUID, even when renamed or explicitly configured. Neither private-use controller glyphs nor ordinary tip/actionbar channels meet isolation requirements. Protocol 2225 exposes fixed HUD visibility, native item cooldown, and data-driven forms; an independent gameplay overlay binding has not been demonstrated. Preserve the archive as reproducible historical evidence, not a deployable pack. No runtime HUD transport is enabled. Native Java HUD and shared combat simulation remain independent.

Track requested packs and unique chunk indices per connection, not per HUD. Cached acceptance is a protocol acknowledgement, not proof of rendering. Java cooldown is consumed on accepted supported attack dispatch, not unresolved IDs; explicit punch still resets it. Java physical-fire contact resets on dry interruption before ignition; burning contact uses existing level RNG with vanilla increment bounds. Bit-identical RNG remains unverified.

## 2026-11-30 — Java attack indicator on Bedrock

- Generate the Bedrock-exclusive local archive from the pinned official Java 26.3 client (SHA-1 `e877b6a07acd633fb3bb475002175cec036e7b87`). Keep Mojang binaries and generated assets out of Git. Version 1.0.4 actionbar/PUA markers failed in retail as controller glyphs. Supersede them with version 1.0.5 ASCII markers and one native tip factory override, not SetTitle. Native tips still share that channel. Keep the candidate out of active `packs/` until explicit installation; require the matching SHA-256 and stack acknowledgement before emitting markers. No dedicated general HUD data binding was established for 2225.
- Keep cooldown visualization in the Bedrock adapter. The Java HUD's reference geometry is a 16-pixel-wide bar starting nine GUI units below screen center, with widths 0–16 before the separate ready sprite. The visual tick sample is separate from the shared damage strength formula. References checked 2026-11-30: [Java HUD reference](https://minecraft.wiki/w/HUD), [Bedrock JSON UI factory/variables](https://wiki.bedrock.dev/json-ui/json-ui-intro.html), [sprite properties](https://wiki.bedrock.dev/json-ui/json-ui-documentation.html), and [Mojang HUD sample](https://github.com/Mojang/bedrock-samples/blob/main/resource_pack/ui/hud_screen.json). No retail screenshot equivalence claim.

## 2026-11-30 — Resource pack conversion and plugin hosting

- Preserve the native pack archive and use its manifest to select its edition. Translate mapped PNG texture paths into their own ZIP with the destination manifest. Java offers use verified SHA-1 and a bounded read-only HTTP endpoint. Bedrock advertises only packs registered for Bedrock. Explicit entries take precedence over discovery at the same relative path.
- Keep edition-specific assets in their native packs. The local cooldown HUD uses the Bedrock-only override and the Crosshair subpack.
- External plugin compatibility requires a runtime plus an API adapter for each host. Paper/Bukkit plugins rely on Java APIs and may call version-specific Minecraft internals. Nukkit has its own PluginBase and JVM class loader. PocketMine-MP checks API versions and PHP prerequisites. Dragonfly extensions normally compile against its Go library. LivingWorld's event bus alone provides none of those environments. The migration inspector identifies package types without loading code; plugin execution remains open.
- Primary reference pages checked on 2026-11-30. [Paper lifecycle and dependencies](https://docs.papermc.io/paper/dev/getting-started/paper-plugins/), [Paper internals](https://docs.papermc.io/paper/dev/internals/), [Nukkit loader](https://github.com/CloudburstMC/Nukkit/blob/master/src/main/java/cn/nukkit/plugin/JavaPluginLoader.java), [PocketMine-MP manifest and API](https://doc.pmmp.io/en/rtfd/developers/plugin-docs/plugin-manifest.html), and [Dragonfly Go library](https://github.com/df-mc/dragonfly).

## 2026-11-30 — Bedrock HUD resource packs

- An explicitly configured Bedrock archive supplies its own visuals. Preserve the original bytes and advertise the selected subpack in both resource-pack handshake packets. Emit LivingWorld glyphs only for the bundled pack after the client enters Play through its pack stack.

## 2026-11-30 — Physical drowning and differential safety net

- Preserve the measured Java underwater air decrement and 20-tick damage cadence. Physical recovery evidence exposed a separate zero-air sentinel bug: the candidate changed `-4 -> 0 -> 300`, whereas the oracle recovers by four per tick capped at 300. Java treats zero as a real intermediate value; leave the existing Bedrock behavior unchanged pending BDS evidence.
- Publish each changed Java air value at the next tracker tick. For isolated nonfatal 2-HP drowning, use the shared environment outcome, observer-before-owner bubble and damage events, observer-only registered hurt-drown sound, owner HUD, then combined air/health metadata. Retain shared dirty-state signaling for Bedrock observers; do not invent mixed/fatal or exact tracking behavior.
- Distinguish state/packet observation from strict equivalence. A report must bind its actual oracle JAR and candidate binary hashes; do not retrofit provenance to old reports. Per-build paired runtime observations are not verified registry entries. Keep raw strict payloads, including EIDs and seeds.
- Fresh dry/magma/lava captures show stationary internal motion before damage; do not use push or hardcode a hazard-dependent damage impulse. Measure actual input processing and fluid/ground/flight state before modifying the simulation.
- Treat official BDS as NetherNet-only based on startup evidence. A compatible source revision confirms Login length framing but cannot substitute for authenticated admission; stop synthetic retries. See `BEDROCK_LOGIN_EVIDENCE.md`.
- Remove the obsolete ResourcePackClientResponse pre-Cereal list fallback; require selector/name agreement, bounded canonical lengths, exact end of payload and atomic decode. The existing 32-ID/64-byte local bounds are not claimed as BDS limits. Correct local headless smoke completion to the current Cereal variant, explicitly not full pack negotiation. The combined isolated master suite and build pass; real BDS acceptance remains unknown.
- Physical fire contact is independently confirmed missing in the candidate. Preserve separate in_fire/on_fire damage types and distinguish ignition, residual ticking and water extinguish. Do not hardcode the observed four-hit schedule or generalize a timer from one fixed fixture.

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
