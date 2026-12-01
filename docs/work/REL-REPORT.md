# REL-REPORT — LivingWorld-New Wave 4–5 Release Readiness & Retail Smoke-Test Checklist

> Targets: **Minecraft: Java Edition `26.3`** (Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`) and **Minecraft: Bedrock Edition `26.66`** (`1.26.66`, Protocol `2225`).

## 1. Executive Release Readiness Summary
Squad 10 completed all 10 Wave 4–5 work packages (`F10`, `PERF-PROF`, `PERF-TICK`, `PERF-SPATIAL`, `PERF-NET`, `PERF-CHUNK`, `PERF-SOAK`, `REL-MQ`, `REL-GATE`, `REL-REPORT`).
- **Verified Wins Ready for Merge**:
  - `wp/s10-perf-spatial` (`bba6d32`): Contiguous CSR spatial hash grid + `checkfree fn` — **60.5x–69.5x player push speedup** (`164.29 ms -> 2.36 ms`), **1.45x mob push speedup**, **0 kept BCE checks**, **0 self-collisions**, **0.0 oracle error**, 5/5 Goose gate PASS.
  - `wp/s10-perf-tick` (`62b6269`): Zero-copy player counting, guarded explosion/sound/projectile/HUD/locator passes, deduplicated random-tick chunk centers — 5/5 Goose gate PASS.
  - `wp/s10-f10` (`1a5c429061e7`): Hardened `tools/bench/bench_mspt.py` (7/7 unit tests + self-test PASS) covering idle, 2/20/100/300 bots, chunkgen, join, world load/save, RSS/chunk/entity, net bytes/pps, and startup.
  - `tools/bench/bench_soak.py`: 1-hour soak & RSS/PrivateBytes slope flatness verifier (self-test PASS; 12s live smoke RSS flat `8.60 -> 8.45 MiB`).
  - Profiling & Cross-Squad Blueprints: `PERF-PROF` (`8,971` BCE checks audited, `2,898` kept ranked), `PERF-NET` (5 ICRs for Squad 8, `codec.goose` BCE `5 -> 0`, `_Thread_local` deflate saves `393 KiB/call` heap churn), `PERF-CHUNK` (3 ICRs for Squad 2/7, chunk memory `102.73 -> 38.95 KiB`, 10k-chunk RSS `1,009.3 -> 386.4 MiB`, beating BDS `784.8 MiB` & Java `2,275.5 MiB`).
- **Honest Release Gate Status (`docs/work/REL-GATE.md`)**: **HOLD** pending:
  1. Removal of last old-version string (`src/protocol/bedrock_packets/handshake_login.goose:107` `"1.26.40"`).
  2. Wave 1–4 merge queue integration (`docs/work/REL-MQ.md`) & fix of `tools/cli/run_ci.py` unittest discovery path.
  3. Exclusive idle-window `main` A/B/B/A MSPT runs (`bench/RESULTS.md`) and full 1-hour (`3600s`) soak run (`docs/work/PERF-SOAK.md`).
  4. Squad 9 fuzzing/registry coverage (`24 / 46,955` runtime observed) and live retail smoke below.

## 2. Performance Log & Benchmark Cross-Reference
- Detailed historical A/B/B/A runs and telemetry limitations remain recorded in `bench/RESULTS.md` and `docs/PERF_LOG.md`.
- No shared-load swarm MSPT numbers have been falsely claimed as exclusive `main` baselines (per `docs/SUBAGENT_RULES.md` §3). Once `wp/s10-perf-spatial`, `wp/s10-perf-tick`, and Squad 2/7/8 ICRs land on `main`, execute the exclusive bench slot and append final A/B/B/A + 1-hour soak tables to `bench/RESULTS.md` and `docs/PERF_LOG.md`.

## 3. Manual Smoke-Test Checklist — Real Retail Clients

### A. Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- [ ] **Startup & Connection**: Launch `livingworld.exe`; connect from retail Java `26.3` client (`127.0.0.1:25565`); verify MOTD, `KnownPacks` negotiation, clean spawn without disconnect or log errors.
- [ ] **Dimensions & Terrain**: Explore Overworld chunks, enter Nether portal (`8:1` scaling, 5 biomes, lava ocean Y=31), enter End portal (obsidian pillars, exit fountain).
- [ ] **Combat, Damage & Vitals**: Test unarmed & iron sword melee (cooldown sweep particles, knockback, damage sounds), 3m/5m/9m/25m fall damage & fatal fall death/respawn, cactus/magma/lava/fire contact + Fire Resistance, drowning air bubbles & recovery, Absorption shield grant/deplete.
- [ ] **Containers & World Interaction**: Open/use chest, furnace, crafting table, anvil, enchanting table, doors/trapdoors/dripleaf; verify shift-click quick-move sync.
- [ ] **Commands & Advancements**: Run `/gamerule random_tick_speed 0` & `3`, `/effect give`, `/tp`, `/gamemode`; verify locator bar waypoint teardown/restore on death & respawn.
- [ ] **Resource Pack & Persistence**: Verify optional Java HTTP resource pack download (SHA-1) when configured; stop server cleanly, restart, and confirm world/inventory persistence (`LWR2 v6` + `DataVersion 5023`).

### B. Minecraft: Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- [ ] **Windows Loopback Prerequisite**: If testing on the same Windows host, run as Administrator:
  `CheckNetIsolation LoopbackExempt -a -n="Microsoft.MinecraftUWP_8wekyb3d8bbwe"`
- [ ] **Transport & Handshake**: Connect from retail Bedrock `26.66` (`127.0.0.1:19132`); verify RakNet v11 and/or NetherNet signaling handshake, exact protocol `2225` admission, Cereal `ResourcePackClientResponse`, `StartGame`, `CreativeContent`, `LevelChunks`, and spawn.
- [ ] **Cooldown HUD Visual Check (Optional Pack `v2.0.1` BossEvent `0x4A`)**:
  - Confirm `packs/` is empty by default (no unwanted pack offers; legacy `v1.0.4`/`v1.0.5` quarantined).
  - If testing opt-in `livingworld_bedrock_boss_cooldown.mcpack`, verify `crosshair` & `hotbar` (`18x18`) subpacks side-by-side against Java `26.3`: no controller-button glyphs, smooth `LWCD:00..13` -> remove on swing, GUI scale 1x–4x, first-/third-person, touch vs keyboard/mouse, and mount/block-occlusion behavior.
- [ ] **Cross-Edition Java `26.3` <-> Bedrock `26.66` Parity**:
  - Connect both retail clients simultaneously; verify mutual player visibility, skins (`SkinBridge`), chat, block break/place sync, combat knockback/damage, and clean disconnect/reconnect without ghost entities.
