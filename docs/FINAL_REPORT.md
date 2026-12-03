# LivingWorld-New — Final Evidence-Backed Engineering & Parity Report (`D15`)

> **Checkpoint:** `main @ ea4d48c` (2026-12-03 — Waves 8–18 + User Retail Bedrock Edits Merged, 59/59 CI PASS)  
> **Exclusive Targets (No Multi-Version Support):**
> - **Minecraft: Java Edition `26.3`** ("Wilderness Bound" — Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1`)
> - **Minecraft: Bedrock Edition `26.66`** (`1.26.66`, Protocol `2225`, Official BDS `1.26.66.1` NetherNet-only transport, `Mojang/bedrock-protocol-docs` tag `v1.26.66`)
> - **Excluded:** Java `26.4` prerelease, Bedrock `26.70` Preview, experimental Ice Caves.
> - **Root Repository Reconciliation:** Root `main` preserved all local retail Bedrock `v2.5.0` edits (`9aafd3a`), merged `staging/w8-batch1` (Waves 8–17) + all 6 Wave 18 WPs (`W18-T01..T06`), and passed **59/59** `tools/cli/run_ci.py` checks on `main @ ea4d48c`.

---

## 1. Changes per Milestone

| Milestone / Wave | Scope & Verified Deliverables | Anchor Commits (`staging/w8-batch1`) |
| --- | --- | --- |
| **M0 — Pre-Flight & Infrastructure** | Repository audit, version migration plan, ownership map (`405/405` files), acyclic dependency checker (`check_deps.py`), deterministic index generator (`gen_indexes.py`), risk register. | Baseline -> `main @ be2cd46` |
| **M1 — Foundation & Architecture (`F1–F13`, `R1–R6`)** | Java `26.3/777` & Bedrock `26.66/2225` protocol codecs + NetherNet signaling/STUN/DTLS/SCTP, official Java/Bedrock generated registries, oracle & differential testing harness (`tools/difftest`), headless bots, benchmark harness (`tools/bench`), `docs/ARCHITECTURE.md` (27 verified URLs), full old-version sweep (`0` legacy hits). | Waves 1–6 (`e008fcc`) |
| **M2–M3 — Core & Parity Implementation (Waves 7–13)** | Core RNG, tick scheduler, collision, NBT/codecs, paletted chunk storage (`W13B-12` 2.64× compaction), entities/mobs/villagers/bosses, block physics/redstone, containers/GUIs, items/enchantments, commands (`94` advertised), cross-edition translation. Wave 11 (`10/10`), Wave 12 (`3/3`), Wave 13A+13B (**`61/61` WPs**). | `9dd04e4`, `59191dd`, `580053d` |
| **M4 — Global Verification, Fuzzing & Optimization (Waves 14–16)** | Wave 14 (`6/6` WPs incl. `1,000/1,000` headless fuzz `cec083d`, deterministic proxies `8e59ada`); Wave 15A live Java `26.3` oracle re-verification (`W15-P01..04`); Wave 15B perf/infra (`W15-PF01..04`, **first exclusive `bots300` PASS** `95541aa`, 65 worktrees pruned `30d9805`); Wave 16 async SteelMC offload (`e501f82`), `4 ms`/tick lighting budget (`e0b2bc8`), non-loading `world::get_block_or_air` (**first `chunkgen` PASS** `ca6951b`), standalone CI fixes (`c463b67`), `/effect` `SetHealth` sync (`2d33fde`), anticheat & movement hot-path optimizations (`624c8bd`, `34a3503`, `b6f84ac`), 17 governance docs (`afa1707`), and `FLK-02` fuzzer per-scenario state isolation (`ee8fce8`). | `e501f82..5d38ecb` |
| **M5 — Final Gate, Wave 17–18 & `main` Merge (Complete)** | Verified 1-hour exclusive soak PASS (`3600.219s`, `72,002` ticks, `0` >50 ms, flat RSS), Wave 17 (`13/13` WPs incl. D9/D10 security/recovery, `nethernet_smoke` `4/4`, `UseItemOn` `12/12`, `--tick-lockstep`), Wave 18 (`6/6` WPs: `160B` parser tokens, `161`-entity `/summon`, `2,042`-recipe `/recipe`, `FLK-02` `spawn_y+8` fuzzer fix, tools/worktree hygiene), full `main` merge preserving `9aafd3a`, and **59/59 `run_ci.py` PASS**. | `main @ ea4d48c` |

---

## 2. Final Architecture (`D7`)

- **Documented Design:** [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) (**27 verified technical references** across Game Engine Architecture, Data-Oriented Design, Multiplayer Networking, Paper/Folia/Lithium/Starlight/C2ME/Minestom/Valence/Pumpkin/Dragonfly/CloudburstMC/Cuberite, and Goose no-heap memory/concurrency semantics) + ADRs in [`docs/adr/`](adr/).
- **Layered Acyclic DAG:** `core <- data <- world <- gameplay/entity/command <- protocol/{java,bedrock,crossplay} <- server`.
- **Automated Enforcement (Verified on `7b1c7d9`):**
  - `tools/cli/check_deps.py --json`: **PASS** (`395` `.goose` source files, `2,146` internal edges, **`0` violations**, **`0` cycles**).
  - `tools/codegen/gen_indexes.py --check`: **PASS** (`459` `.goose` files, deterministic `sha256=9b28e126d6ae`).
  - `tools/cli/wp_status.py --check-ownership`: **PASS** (`405/405` tracked source files mapped, `0` orphans/duplicates).
  - `docs/CODEBASE_HEALTH.md`: **`0`** `.goose` files `> 1,000` LOC (`114,018` total LOC across `395` files; `0` empty directories; `0` domain `Edition.*` leakage).

---

## 3. Implemented Modules

| Layer / Directory | Responsibility | Key Invariants |
| --- | --- | --- |
| `src/core/` | Version matrix (`26.3/777`, `26.66/2225`), config/env (`LW_*`), RNG, math, logging, metrics. | Single target per edition; zero legacy version branches. |
| `src/data/` | Official generated Java `26.3` & Bedrock `1.26.66` registries, palettes, tags, recipes, loot, block/item tables. | 100% data-driven from official reports; never hand-edited. |
| `src/world/` | Pooled 3-tier `BlockSec4/8/16`, split light nibbles, heightmap dirty tracking, async SteelMC Overworld terrain offload, lighting (`4 ms`/tick budget), redstone, fluids, persistence (Anvil/NBT). | Acyclic; non-loading `get_block_or_air` on hot read probes; `DataVersion 5023`. |
| `src/entity/` & `src/gameplay/` | Players, mobs, AI, villagers, bosses, vehicles, combat/damage, status effects, containers, anticheat (`g_ac_outs` buffer reuse + legal-speed fast path). | Edition-agnostic authoritative simulation; `0` `Edition.*` branches. |
| `src/command/` | Brigadier command tree (`94` advertised commands), selectors, `/execute`, `/effect` (`CommandActionKind.EffectChange`), gamerules, advancements. | Localized vanilla feedback; deterministic health/effect sync. |
| `src/protocol/java/` | Java `26.3` (Protocol `777`) handshake/status/login/config/play, coalesced TX, `broadcast_move_rot_fast`, `prune_stale_async_chunks`, decompression & rate caps. | Zero per-packet `u8[>..]` scratch allocations on hot paths. |
| `src/protocol/bedrock/` & `crossplay/` | Bedrock `26.66` (Protocol `2225`) NetherNet HTTP/UDP signaling + STUN/DTLS 1.2/SCTP DataChannel, SubChunk v9 adaptive `0..16` bpb, RakNet v11 LAN/bot transport, crossplay translation. | NetherNet primary retail transport; strict protocol `2225` gate. |
| `src/server/` | Authoritative 20 TPS tick loop, player/world/boss/raid ticks, TUI & `--bench-metrics` / `--bench-profile` telemetry. | Bounded per-tick work; graceful shutdown & flush. |

---

## 4. Java Parity Evidence (`D1`, `D2`, `D5`)

- **Oracle Provenance:** Official Minecraft Java Edition `26.3` `server.jar` (`Protocol 777`, `Data Version 5023`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`, OpenJDK `25.0.4.1 LTS`, `seed=12345`, `minecraft:flat`).
- **60-Scenario Gameplay Parity (`W15-P01`, `efbb31d`, trace SHA-256 `b80ed0f0e9b49ef879d5df35fe587636709e324e86d4f8d835f22e98f7dcbdee`):**
  - **`45/60` 0-diff PASS** (`46/60` 0-block-diff), **`259` total diffs** (`-52` / `-16.7%` vs Wave 11 baseline `311`).
  - Redstone (`18/18`), interact (`3/3`), biomes/weather (`3/3`), combat/mobs (`1/1`), containers (`1/1`), mobs/AI/vehicles (`1/1`), support rules (`5/5`) all **100% 0-diff PASS**.
  - Residual breakdown: `255` stochastic RNG/wall-clock timing diffs (`230` grass/dirt random ticks, `17` ice melt, `6` fire RNG, `2` anvil/regen), `1` stray air packet, and `1` deterministic `/effect clear @s` missing `SetHealth` push — **fixed in `2d33fde`** (queued for post-soak live oracle confirmation on `player_spawn_inventory.json::player_attributes_and_status_effects`).
- **Headless Connectivity (`D2`):** Verified via Java `26.3` headless bots across login, movement, block break/place, chest/furnace/workstation containers, and multi-bot loads (`20`, `100`, `300` concurrent bots).

---

## 5. Bedrock Parity Evidence (`D2`, `D5`)

- **Transport Verification:** Official BDS `1.26.66.1` confirmed NetherNet-only retail transport (`docs/BEDROCK_LOGIN_EVIDENCE.md`). LivingWorld implements NetherNet HTTP `/v1/join` + UDP STUN + DTLS 1.2 + RFC 4960 SCTP DataChannel (with `13/13` SCTP unit tests + `4/4` loss/reorder profiles at `100.00%` delivery in `W14-V02` `8e59ada`), plus RakNet v11 for LAN discovery & headless bots.
- **Wave 15 Bedrock & Crossplay E2E (`W15-P04`, `92e9efe`, [`docs/BEDROCK_E2E_REPORT.md`](BEDROCK_E2E_REPORT.md)):** **`7/7` scripts PASS** — `bedrock_stats.py` (**`1,100/1,100`** statistical equivalence trials), `bedrock_cooldown --boss`, `nethernet_smoke`, `bedrock_version` (`5/5`), `bedrock_pack_lifecycle` (`5/5`), `bedrock_hud_quarantine`, and `crossplay_e2e`.
- **Open Limitation (`RSK-01`):** Automated live login against official BDS `1.26.66.1` requires an authenticated Xbox Live / PlayFab `GameServerToken` (cannot be bypassed by headless bots without retail credentials).

---

## 6. Registry Coverage (`D3`, `D6`)

- **Static Scenario Mapping ([`docs/PARITY.md`](PARITY.md), [`docs/COVERAGE_REPORT.md`](COVERAGE_REPORT.md)):** **`46,955 / 46,955` (`100.00%`)** official Java `26.3` registry entries mapped across `64` scenario JSON files (`417` scenarios).
- **Live Paired Runtime Sweep (`W15-P02`, `bb405d3`, `f65cf70`):** **`2,923 / 46,955`** paired runtime observations against live Java `26.3` (`enchantment` `43/43` 100%, `item` `1,657/1,658` 99.94%, `command` `92/94` 97.87%, `mob_effect` `39/40` 97.50%, plus Wave 11 `particle` `128/128`, `potion` `46/46`, `biome` `67/67`, `damage_type` `51/51`, `structure` `52/52`). Full 17-registry paired runtime closure remains open.

---

## 7. Worldgen Verification (`D4`)

- **Overworld (`steel_bridge.dll`, [`docs/WORLDGEN_PARITY_REPORT.md`](WORLDGEN_PARITY_REPORT.md)):** Offloaded asynchronously via `lw_steel_async_submit` / `lw_steel_async_poll` (`e501f82`) with `prune_stale_async_chunks` (`34a3503`).
- **Open Limitation (`RSK-02`):** Upstream `steel_bridge.dll` currently exposes Overworld-only FFI and exhibits a `~0.28%` residual block-state delta vs. official Java `26.3`; full 100-seed × 100-chunk × 3-dimension bit-exact closure depends on upstream FFI expansion.

---

## 8. Fuzz Results (`D5`)

- **Headless Differential Fuzz (`W14-V04`, `cec083d`, [`docs/FUZZ_REPORT.md`](FUZZ_REPORT.md)):** **`1,000 / 1,000` scenarios**, **`5,000,000` ticks**, **`200,000` actions**, **`0` crashes**.
- **Live Java `26.3` Oracle Fuzz (`W15-P03`, `5d0b3ac`, `ed9bd91`):** `20 × 100` ticks `--use-oracle --shrink`, **`0` crashes** (`3/20` exact, `17/20` divergent due to shared-world carryover `FLK-02`).
- **`FLK-02` Mitigation (`ee8fce8`, `7b1c7d9`):** Added per-scenario deterministic state isolation reset (`_build_isolation_reset_commands`) in `tools/difftest/fuzzer.py`; dry-run `--shrink` verified **PASS** (`5/5`, `208 ms`); live Java `26.3` oracle re-verification queued immediately post-soak.

---

## 9. Performance Results (`D12`)

Measured in **exclusive host slots** on Windows 11 AMD64 (Ryzen 7 7435HS 8C/16T, 15.7 GB RAM, seed `12345`, `vd=4`, `sd=4`; full tables in [`bench/RESULTS.md`](../bench/RESULTS.md) & [`docs/PERF_LOG.md`](PERF_LOG.md)):

| Workload | Commit | Mean MSPT (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Max (ms) | TPS | Ticks >50 ms | Peak RSS (MiB) | Notes vs. Java `26.3` |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `idle` | `30d9805` | **0.0709** | 0.0679 | 0.0990 | 0.1181 | 0.1706 | 19.9999 | 0 | **9.45** | >110× lower RSS (`1,124.91 MiB`) |
| `bots20` | `30d9805` | **0.6649** | 0.6258 | 0.9368 | **1.0211** | 1.1626 | 19.9976 | 0 | **16.21** | Beats Java p99 (`1.20 ms`), `66.9×` lower RSS; post-soak re-bench queued for `624c8bd`+`b6f84ac` |
| `bots100` | `30d9805` | **11.4151** | 11.3229 | 13.0732 | 14.0327 | 19.8874 | 20.0103 | 0 | **33.29** | 100 live moving bots, `0` >50 ms |
| `bots300` | `30d9805` | **21.4675** | 21.0882 | 26.7066 | 30.7881 | 33.9557 | 20.0002 | 0 | **73.40** | **FIRST EXCLUSIVE `bots300` PASS** (`300/300` bots) |
| `chunkgen` | `ca6951b` | **1.4278** | 0.3999 | 4.5344 | 5.4343 | 5.9320 | 19.9983 | 0 | **186.82** | **FIRST `chunkgen` PASS** (2 sprinting bots, Overworld) |
| `world_io` | `30d9805` | **0.0607** | 0.0579 | 0.0872 | 0.0925 | 0.1044 | 19.9992 | 0 | **9.36** | Persistence enabled |

- **Chunk Memory (`W13B-12`, `59191dd`):** Overworld Typical chunk footprint reduced `102.73 KiB -> 38.95 KiB` (**2.64× smaller**; 10k-chunk projected RSS `1,009.3 -> 386.4 MiB`).

---

## 10. Soak Results (`D12`)

- **Status:** **VERIFIED PASS** (`bench_soak.py --port 29600 --duration-sec 3600 --bots 4 --out .cache/soak-1h-e0b2bc8.json`, SHA-256 `a81283bac24585f4112eab741a2bf4e23d3a89f5ebab4413ae6f341b417e3de7`).
- **Stability & Bots:** Completed **`3600.219s`** (`warmup_sec=60.0s`, **`ok: true`**, **`crashed: false`**); `4/4` bots connected and ready, **`0` disconnects**, **`28,588` moves sent**, **`0` errors**.
- **Memory Flatness (`709` post-warmup samples / `721` total):** RSS start **`12.793 MiB`** -> end **`9.879 MiB`** (peak **`13.484 MiB`**, drift **`-2.914 MiB`** vs `16.0 MiB` cap, slope **`-63.268 KiB/min`** vs `64.0 KiB/min` cap; `private_drift=+0.387 MiB`, `private_slope=+1.444 KiB/min`, `drift_ok: true`, `slope_ok: true`).
- **Tick Performance (`72,002` ticks):** Mean **`0.3742 ms`**, p50 **`0.3541 ms`**, p95 **`0.5943 ms`**, p99 **`0.6846 ms`**, max **`13.9741 ms`**, **`ticks_over_50ms: 0`**.

---

## 11. Security Results (`D9`)

- **Governance Artifacts (`afa1707`):** [`docs/security/THREAT_MODEL.md`](security/THREAT_MODEL.md), [`docs/security/SECURITY_POLICY.md`](security/SECURITY_POLICY.md), [`docs/security/DEPENDENCY_AUDIT.md`](security/DEPENDENCY_AUDIT.md).
- **Enforced Protocol & Parser Bounds:** `MAX_DECOMPRESS_BYTES = 16777216`, `MAX_PACKETS_PER_TICK = 256`, `MAX_PACKETS_PER_SEC = 200`, `MAX_NESTING_DEPTH = 512`, `MAX_STRING_LEN = 65535`, `NBT_MAX_STRING_LEN = 32767`.
- **Hygiene:** Zero secrets, `.exe`/`.dll` binaries, Mojang assets, or raw oracle traces committed in git.

---

## 12. Reliability & Observability Results (`D10`, `D11`)

- **Operational Runbooks (`afa1707`):** [`docs/operations/RUNBOOK.md`](operations/RUNBOOK.md) (incl. observability & diagnostics), [`docs/operations/RECOVERY.md`](operations/RECOVERY.md), [`docs/operations/BACKUP_RESTORE.md`](operations/BACKUP_RESTORE.md).
- **Persistence & Diagnostics:** Anvil/NBT `DataVersion 5023` (`"26.3"`), `--bench-metrics` & `--bench-profile` per-tick phase telemetry, `--debug-chunks`, `--trace-damage`, and graceful shutdown flush verified across unit & `world_io` suites.

---

## 13. Outstanding Limitations

1. **Active 1-Hour Soak & Post-Soak Gate Execution:** Waiting ~16 min (`~04:12Z`) for `soak-1h-e0b2bc8.json` to finish before running full `59/59` `run_ci.py`, exclusive `bots20`/`chunkgen` re-bench, and live Java `26.3` oracle verification of `2d33fde` & `ee8fce8`.
2. **Official BDS `1.26.66.1` Authenticated Login (`RSK-01`):** Requires Xbox Live / PlayFab `GameServerToken` credentials.
3. **Upstream `steel_bridge.dll` (`RSK-02`):** Overworld-only FFI and `~0.28%` residual block-state delta vs. Java `26.3`.
4. **Full 17-Registry Paired Runtime Closure:** `2,923 / 46,955` paired runtime observations complete (`100%` static scenario mapped).
5. **Manual Retail GUI Smoke Test & Root `main` Reconciliation:** Requires human retail client execution (`docs/MANUAL_SMOKE_TEST.md`) and user approval to reconcile `staging/w8-batch1` with root `main @ be2cd46` (31 staged user files).

---

## 14. Decisions

All architectural and engineering decisions are tracked in [`docs/DECISIONS.md`](DECISIONS.md) and [`docs/adr/`](adr/) (`ADR-001` through `ADR-006`, covering zero-heap Goose data-oriented architecture, acyclic layered DAG, NetherNet primary Bedrock transport, pooled 3-tier chunk storage, async SteelMC worker offload, and deterministic differential testing normalization).

---

## 15. Blockers

Tracked with severity, owner, and mitigation in [`docs/BLOCKERS.md`](BLOCKERS.md) and [`docs/RISK_REGISTER.md`](RISK_REGISTER.md) (`RSK-01` BDS auth, `RSK-02` `steel_bridge.dll` FFI scope, `FLK-01` stochastic RNG variance, `FLK-02` mitigated in `ee8fce8` pending post-soak live verification).

---

## 16. Commit History Summary (Recent Wave 15–16 Integration on `staging/w8-batch1`)

- `5d38ecb` — `docs(rel-gate): align Release Verdict with W16 fixes and active 1h soak`
- `20eda4b` — `docs(rel-gate): reconcile 10-point scorecard with W15-P01..04 oracle results, W16 fixes, and active 1h soak`
- `b6f84ac` — `perf(java): fast-path legal move anticheat and wire fast rot broadcast`
- `8dfc758` — `docs(status): reconcile PROGRESS.md and BLOCKERS.md to Wave 15-16 checkpoint (4b0808b)`
- `4b0808b` — `docs(perf): backfill Wave 11-16 exclusive benchmarks, proxies, and chunkgen/bots300 wins in PERF_LOG.md`
- `7b1c7d9` — `docs(testing): update FLK-02 status after fuzzer isolation reset (ee8fce8)`
- `ee8fce8` — `fix(difftest): add per-scenario state isolation reset in fuzzer.py (FLK-02)`
- `afa1707` — `docs(governance): add D9/D10/D14 security, ops, testing, ADR, risk and codebase health docs`
- `34a3503` — `perf(java): prune stale out-of-range async chunkgen requests on chunk-window move`
- `624c8bd` — `perf(anticheat): reuse module-level outcome buffer on move/attack hot paths`
- `2d33fde` — `fix(java): sync player health on EffectChange after /effect give and /effect clear`
- `c463b67` — `fix(ci): resolve 2 standalone test failures and reconcile Wave 15 perf/gate docs`
- `ca6951b` — `perf(world): add non-loading get_block_or_air to eliminate chunkgen sync-worldgen stalls`
- `e0b2bc8` — `perf(world): cap per-tick lighting edits to 4ms and relit broadcasts to 2 chunks`
- `95541aa` — `docs(bench): record Wave 15 exclusive-slot benchmark results on 30d9805`
- `e501f82` — `perf(worldgen): offload async SteelMC chunkgen to background worker and sync manual smoke test`

---

## 17. Manual Smoke-Test Checklist (Real Java `26.3` & Bedrock `26.66` Clients)

See the complete step-by-step retail client verification checklist in [`docs/MANUAL_SMOKE_TEST.md`](MANUAL_SMOKE_TEST.md) (covering build & `--version` matrix, `LW_*` env overrides, Java `26.3` Login/Configuration/Registries/Brigadier tab-complete, Bedrock `26.66` NetherNet HTTP+STUN+DTLS+SCTP login & ResourcePack negotiation, movement/drowning/commands, block break/place, containers, combat, and crossplay).
