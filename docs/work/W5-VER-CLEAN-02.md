# W5-VER-CLEAN-02 — Clean-Checkout Audit (`src/{entity,command,protocol,server}`)

- **Auditor**: `W5-VER-CLEAN-02` (`clean-audit-entity-server`)
- **Baseline**: `main` @ `5cfecc3` (`merge(squad3): integrate wp/s3-block-physics-redstone (daylight_detector, bp8 7/7, bp11 8/8, bp1 0 diffs)`)
- **Worktree / Branch**: `.cache/worktrees/W5-VER-CLEAN-02` / `wp/W5-VER-CLEAN-02`
- **Date**: 2026-12-01
- **Scope**: `src/entity/` (55 files), `src/command/` (15 files), `src/protocol/` (78 files), `src/server/` (3 files) — 151 of 257 total `src/**/*.goose` files, plus repo-wide DAG, `tests/`, `AGENTS.md`, `docs/ARCHITECTURE.md`, and CI/Goose gate checks.

---

## Executive Summary

| Audit Dimension | Verdict | Key Highlights |
| :--- | :--- | :--- |
| **1. Edition Isolation** | **PARTIAL PASS (Import/Wire Clean; Domain Edition Branching Present)** | **0** `src/protocol/*` imports across all domain layers (`core`, `gameplay`, `world`, `entity`, `command`, `plugin`); **0** wire/packet/RakNet/palette code in domain layers (`tools/cli/check_deps.py`: 257 files, 1,394 edges, 0 violations, 0 cycles). **However**, `src/entity/player/*` (12 sites) and `src/command/cmd_player_meta.goose:321` branch directly on `p.edition == version::Edition.Java` (contradicting `docs/ARCHITECTURE.md` §3 Rule 3), and `src/core/logging.goose:120-121` hardcodes `"SkinBridge"` log tag coloring. |
| **2. Tests Mirror `src/`** | **PASS (Zero `src/` Test Entrypoints) / GAP (Flat Layout & 42 Unwired Standalone Tests)** | **0** test entrypoints or `*test*` files inside `src/`. `tests/` is a flat directory of 52 `.goose` files (`tests/run_tests.goose` + 51 test files) rather than mirroring `src/` subdirectories. **42 of 51** test files are standalone `fn main()` files **not wired into `tests/run_tests.goose`**. Consequently, **11 of 55 `src/entity/` modules (20%)** (`boss/*`, `villager/*`, `piglin.goose`, `raid.goose`) are completely outside `tests/run_tests.goose`'s import closure and do not run under CI. |
| **3. `AGENTS.md` & `ARCHITECTURE.md` Compliance** | **PASS WITH FINDINGS** | `old_version_grep`: **0** strict hits. `src/lw.build`: **0** `../` escapes, **0** raw pointers in gameplay/domain layers. `packs/`: **empty** (`0` tracked, `0` on disk). **0** committed binaries/traces/saves. **Findings**: (a) hardcoded Java packet ID `0x00` in `src/protocol/java/play_world.goose:766`, (b) duplicated protocol version `2225` in `src/protocol/bedrock_packets/constants.goose:34` and `src/protocol/bedrock/handshake.goose:35,55,57`, (c) 22 files > 800 LOC and functions up to 365 LOC in target layers, (d) `config/config.yml` & `src/native/data/*.c` tracked in git (intentional defaults/generated LUTs, worth noting against `AGENTS.md` §5 wording). |
| **4. 5 Goose Gates + CI** | **5/5 GOOSE GATES PASS (Warm) / CI COLD-RUN FLAKE + BUILD TIMEOUT** | All 5 Goose gates passed with 0 errors/warnings on warm re-run, plus `dag_check`, `gen_indexes_check`, `old_version_grep`, and all 93 Python unit tests (`tools/{cli,codegen,difftest,oracle}`). Initial cold `run_ci.py` run hit two real operational issues: (1) a transient flake at `tests/test_core.goose:539` (`config/_tmp_cfg_merge`), and (2) `goose build` exceeding `run_ci.py`'s 240s timeout on cold `GOOSE_HOME`. |

---

## 1. Edition Isolation Audit

### 1.1 Hard DAG & Import Boundary (PASS)
- `tools/cli/check_deps.py --root .cache/worktrees/W5-VER-CLEAN-02` scanned **257 `.goose` files (1,394 internal import edges)** and reported **0 layer/edition/`lw.build` violations and 0 import cycles**.
- Independent scan of all `import` statements across `src/core/`, `src/gameplay/`, `src/world/`, `src/entity/`, `src/command/`, and `src/plugin/` confirmed **0 imports of `src/protocol/*`**.
- Independent scan for wire-level primitives (`raknet`, `nethernet`, `varint`, `varlong`, `packet_id`, `java_packets`, `bedrock_packets`, `blockconv`, `bedrock_rid`, `palette_id`, `wire_format`, `cereal`, `ddui`, `sethud`) in domain layers found **0 wire/packet/RakNet/palette implementations** in domain code.
  - Note: `src/world/persistence/chunks.goose:294,300,312` mentions `"paletted"` / `"palette index"` strictly for the on-disk **LWR2 v6** chunk persistence format (not wire protocol).

### 1.2 Findings — Edition-Branching & Protocol-Name Leakage in Domain Layers
1. **Direct `version::Edition.Java` branching in `src/entity/` and `src/command/` (Violates `docs/ARCHITECTURE.md` §3 Rule 3)**:
   `docs/ARCHITECTURE.md` §3 Rule 3 states: *"Gameplay differences between editions ... are governed by `mechanics.mode` (`java` | `bedrock`) inside `src/gameplay/`, never by branching on client connection type inside `world` or `entity`."*
   The following **13 domain code sites** branch directly on `Player.edition == version::Edition.Java`:
   - `src/entity/player/effects.goose:337` — `p.fire_ticks = if p.edition == version::Edition.Java { -20 } else { 0 };`
   - `src/entity/player/effects.goose:342` — `p.motion_y = if p.edition == version::Edition.Java { -0.08 * drag } else { 0.0 };`
   - `src/entity/player/inventory.goose:35` — `if ed == version::Edition.Java {`
   - `src/entity/player/persistence.goose:244` — `p.fire_ticks = if p.edition == version::Edition.Java {`
   - `src/entity/player/vitals.goose:143` — `p.fire_ticks = if p.edition == version::Edition.Java { -20 } else { 0 };`
   - `src/entity/player/vitals.goose:146` — `p.motion_y = if p.edition == version::Edition.Java { java_ground_motion_y() } else { 0.0 };`
   - `src/entity/player/vitals.goose:265` — `if p.edition == version::Edition.Java && p.online && p.alive {`
   - `src/entity/player/vitals.goose:323` — `let cleared_fire_ticks: i32 = if p.edition == version::Edition.Java { -20 } else { 0 };`
   - `src/entity/player/vitals.goose:342` — `if p.edition != version::Edition.Java && p.air_supply == 0 && p.breathing {`
   - `src/entity/player/vitals.goose:435` — `let cleared_fire_ticks: i32 = if p.edition == version::Edition.Java { -20 } else { 0 };`
   - `src/entity/player/vitals.goose:473` — `let in_fire = p.edition == version::Edition.Java && !in_lava && !in_water && !eye_in_water`
   - `src/entity/player/vitals.goose:475` — `if p.edition == version::Edition.Java {`
   - `src/command/cmd_player_meta.goose:321` — `if p.edition == version::Edition.Java && first_lc == "give" && eid == player::EFFECT_INSTANT_HEALTH {`
2. **Minor protocol-name reference in `src/core/logging.goose:116-121`**:
   - `src/core/logging.goose:116-121` hardcodes ANSI color tags for `"Java"`, `"Bedrock"`, and `"SkinBridge"` (`src/core/logging.goose:120-121`). Zero protocol import or wire logic, but couples `core/logging.goose` to a `src/protocol/skinbridge.goose` subsystem name.
3. **Comment coupling in `src/entity/mob/types.goose:128`**:
   - `src/entity/mob/types.goose:128` — `// Legacy 18-variant MobKind preserved verbatim so protocol/java_packets.goose compiles unchanged.` (comment-only, no import).

---

## 2. Tests Mirror `src/` Audit

### 2.1 Zero Test Entrypoints in `src/` (PASS)
- Scanned all **257 `src/**/*.goose`** files:
  - `fn main(` matches inside `src/`: **0**
  - Files containing `test` in filename inside `src/`: **0**

### 2.2 Layout Comparison (`src/` vs `tests/`)
- `src/` is hierarchically organized across 8 layers (`core`: 13, `plugin`: 1, `gameplay`: 30, `world`: 61, `entity`: 55, `command`: 15, `protocol`: 78, `server`: 3, plus `src/lw.goose`).
- `tests/` is a **flat directory of 52 `.goose` files** (`tests/run_tests.goose` + 51 `tests/test_*.goose` files) with **no subdirectories mirroring `src/`**.

### 2.3 Reachability & Module Coverage Summary (CRITICAL GAP)
Only **9** of the 51 test files are imported and executed by `tests/run_tests.goose`:
`test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`.

The remaining **42 test files** (`test_area02_bedrock_protocol.goose`, `test_area03..14*.goose`, `test_bp*.goose`, `test_door_parity.goose`, `test_fluid_parity.goose`) are standalone programs with their own `fn main()` and are **NOT executed by `goose run tests/run_tests.goose` or `tools/cli/run_ci.py`**.

| `src/` Layer | Total `.goose` Files | Direct Imports in `run_tests` | Direct Imports in Standalone Tests Only | In `run_tests` Transitive Closure | In All 52 Tests Transitive Closure | Missing from `run_tests` Closure |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `src/core/` | 13 | 6 | 0 | 13 / 13 | 13 / 13 | 0 |
| `src/plugin/` | 1 | 1 | 0 | 1 / 1 | 1 / 1 | 0 |
| `src/gameplay/` | 30 | 10 | 0 | 30 / 30 | 30 / 30 | 0 |
| `src/world/` | 61 | 14 | 15 | 56 / 61 | 61 / 61 | **5** |
| **`src/entity/`** | **55** | **12** | **4** | **44 / 55** | **55 / 55** | **11** |
| **`src/command/`** | **15** | **4** | **2** | **15 / 15** | **15 / 15** | **0** |
| **`src/protocol/`** | **78** | **13** | **7** | **78 / 78** | **78 / 78** | **0** |
| **`src/server/`** | **3** | **1** | **1** | **3 / 3** | **3 / 3** | **0** |

#### Uncovered / Unwired Modules in Target Layers
1. **11 `src/entity/` modules completely absent from `tests/run_tests.goose` execution** (covered only by unwired standalone `tests/test_area09_villagers_bosses.goose`):
   - `src/entity/boss.goose`, `src/entity/boss/dragon.goose`, `src/entity/boss/end_mobs.goose`, `src/entity/boss/wither.goose`
   - `src/entity/piglin.goose`
   - `src/entity/raid.goose`
   - `src/entity/villager.goose`, `src/entity/villager/lifecycle.goose`, `src/entity/villager/offers.goose`, `src/entity/villager/trading.goose`, `src/entity/villager/types.goose`
2. **Unwired area test suites for target layers**:
   - `tests/test_area02_bedrock_protocol.goose` (Bedrock 26.66 / 2225 protocol suite)
   - `tests/test_area08_mobs.goose`, `tests/test_area09_villagers_bosses.goose`, `tests/test_area10_player.goose` (entity suites)
   - `tests/test_area11_commands.goose` (command suite)
   - `tests/test_area13_fx1_sounds.goose`, `tests/test_area13_fx2_particles.goose`, `tests/test_area13_fx3_anim_meta.goose`, `tests/test_area13_sounds_hud.goose` (sound/particle/HUD suites)
   - `tests/test_area14_crossplay.goose` (crossplay suite)
3. **Indirect-only coverage in `src/server/`**:
   - `src/server/server_loop.goose` and `src/server/tui.goose` are pulled in transitively via `src/server/server.goose` in `tests/test_server.goose`; `server_loop.goose` has no direct test import anywhere in `tests/`.

---

## 3. `AGENTS.md` & `docs/ARCHITECTURE.md` Compliance Audit

### 3.1 Old-Version Strings
- **Strict CI check (`2193|26.50|26.51|26.52|26_50|1.26.40|1.26.50|lw_br2193|v26-B`)**: **PASS (0 hits)**.
- **Broader historical version references (comments only, 0 code logic hits)**:
  - `src/entity/mob/brain.goose:435` (`1.20.2+ (26.3)`)
  - `src/entity/mob/passive_taming.goose:26` (`Java 1.20.5+ / 26.3`)
  - `src/protocol/bedrock/nethernet.goose:1` (`Bedrock 26.60+`)
  - `src/protocol/java_packets/entities.goose:436` (`Java 26.1+`)
  - `src/protocol/java_packets/play_state.goose:142` (`MC 26.1+`)
  - `src/protocol/nbt.goose:26,44,290` (`1.20.2+/26.3`, `1.21.5+/26.3`)
  - All 9 are explanatory vanilla-history comments (no legacy multi-version compatibility code).

### 3.2 Hardcoded Packet / Protocol / Block / Item IDs (`AGENTS.md` §4)
1. **Hardcoded Java packet ID (`MEDIUM`)**:
   - `src/protocol/java/play_world.goose:766` — `if pid == 0x00 {` handles `minecraft:accept_teleportation` using raw literal `0x00` instead of a named `java_packets::SB_PLAY_ACCEPT_TELEPORTATION` constant (no such constant exists in `src/protocol/java_packets/constants.goose`).
2. **Duplicated Bedrock protocol version literal (`LOW`)**:
   - `src/protocol/bedrock_packets/constants.goose:34` — `const BEDROCK_PROTOCOL_VERSION: i32 = 2225;` duplicates `core::version::current().bedrock_protocol`.
   - `src/protocol/bedrock/handshake.goose:35,55,57` — hardcodes `"Unsupported Bedrock protocol version (requires 26.66 / protocol 2225)"` in disconnect strings instead of formatting from `version::current()`.
3. **Block / item IDs**: **PASS** — 0 hardcoded raw block state IDs or item IDs found in `src/{entity,command,protocol,server}` logic. (Flagged `src/protocol/java/transport.goose:299` `45` was verified to be the Java player inventory window offhand slot index, not an item/block ID.)

### 3.3 Native C Boundary (`AGENTS.md` §2 & `docs/ARCHITECTURE.md` §2.2)
- `src/lw.build:1-13`: **PASS** — all 7 C sources use package-relative paths (`native/lw_net.c`, `native/lw_crypto.c`, `native/lw_dtls_crypto.c`, `native/lw_steel_bridge.c`, `native/data/lw_java_26_3_sync.c`, `native/data/lw_block_table_26_3.c`, `native/data/lw_bedrock_26_66_data.c`); **0 `../` path escapes**.
- **Raw pointers**: **PASS** — **0** raw pointer types or unsafe pointer operations across all 257 `.goose` files.
- `extern fn` declarations appear in `src/core/{net,auth/crypto,auth/dtls_crypto}.goose`, `src/gameplay/{blocks,item,loot}.goose`, and `src/protocol/{blockconv,java_registries}.goose` (132 total), where `gameplay/*` and `protocol/*` exclusively bind read-only static LUT accessors (`const` tables in `src/native/data/*.c`) taking/returning scalar IDs and `u8[>..]&` buffers.

### 3.4 File & Function Geometry (`AGENTS.md` §4 & `docs/ARCHITECTURE.md` §7 Priority 5)
Across the 151 audited files in `src/{entity,command,protocol,server}`:
- **51 files > 500 LOC**, **22 files > 800 LOC**, **10 files > 1,000 LOC** (largest):
  - `src/protocol/nbt.goose` — **1,610 LOC**
  - `src/command/advancement_data.goose` — **1,439 LOC** (static data table)
  - `src/protocol/crossplay/sync.goose` — **1,261 LOC**
  - `src/protocol/java/transport.goose` — **1,260 LOC**
  - `src/protocol/bedrock/play_blocks.goose` — **1,241 LOC**
  - `src/command/parser.goose` — **1,134 LOC**
  - `src/command/cmd_player_meta.goose` — **1,058 LOC**
  - `src/protocol/resourcepack.goose` — **1,047 LOC**
  - `src/protocol/crossplay/chat_commands.goose` — **1,035 LOC**
  - `src/protocol/bedrock_packets/handshake.goose` — **1,006 LOC**
- **Longest functions (> 250 LOC)**:
  - `jcmd_attach_spec_tree` (`src/protocol/java_packets/play_state.goose:552-916`, **365 LOC**)
  - `write_avail_cmd_spec` (`src/protocol/bedrock_packets/handshake.goose:308-661`, **354 LOC**)
  - `adv_spec_husbandry` (`src/command/advancement_data.goose:1095-1429`, **335 LOC**)
  - `encode_chunk_data_with_light` (`src/protocol/java_packets/chunks.goose:97-403`, **307 LOC**)
  - `decode_player_auth_input` (`src/protocol/bedrock_packets/entities_motion.goose:196-498`, **303 LOC**)
  - `send_spawn_bootstrap` (`src/protocol/bedrock/session.goose:68-346`, **279 LOC**)
- **Lines > 120 chars**: Present in **94 of 151** target files (top: `src/command/registry.goose` 60 lines, `src/protocol/java/play_actions_containers.goose` 43 lines, `src/protocol/java/play_actions.goose` 41 lines). All still pass `goose format --check`.

### 3.5 Repository Hygiene (`packs/`, Committed Binaries/Traces)
- **`packs/`**: **PASS** — empty (`git ls-files packs`: 0 files; filesystem: 0 files).
- **Committed binaries/traces/saves**: **PASS** — 0 `.exe`, `.dll`, `.so`, `.o`, `.obj`, `.bin`, `.pcap`, `.trace`, `.log`, `.jar`, `.zip`, `.mcpack`, `worlds/*`, or `.cache/*` files tracked in git.
- **Note on tracked files vs. `AGENTS.md` §5**:
  - `src/native/data/{lw_bedrock_26_66_data,lw_block_table_26_3,lw_java_26_3_sync}.c` are committed generated C LUTs (required for offline builds without Mojang jars; `AGENTS.md` §5 "generated `*.c`" refers to Goose compiler output, though wording could be clarified).
  - `config/config.yml` and `config/ops.txt` are tracked defaults (`ops: [Aofsnorth]`); `AGENTS.md` §5 prohibits committing *local overrides* in `config/config.yml`.

---

## 4. Verification Gates & CI Results

### 4.1 Unified CI Run (`tools/cli/run_ci.py`, Cold `GOOSE_HOME`)
**Command**:
```cmd
python tools/cli/run_ci.py --cwd D:\LivingWorld-New\.cache\worktrees\W5-VER-CLEAN-02 --goose-home D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\goose_home --out-bin D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\livingworld.exe --json
```

| Step | Result | Duration | Notes |
| :--- | :---: | :---: | :--- |
| `goose_format` | **PASS** | 5.924s | 0 errors, 0 warnings |
| `goose_check_main` | **PASS** | 20.316s | 0 errors, 0 warnings |
| `goose_check_tests` | **PASS** | 24.041s | 0 errors, 0 warnings |
| `dag_check` | **PASS** | 3.246s | 257 `.goose` files, 1,394 edges, 0 violations, 0 cycles |
| `goose_test_suite` | **FAIL (Flake)** | 76.365s | `goose runtime error: assert failed (tests/test_core.goose:539)` — left `config/_tmp_cfg_merge/ops.txt` without `config.yml` |
| `goose_build` | **FAIL (Timeout)** | 240.416s | Exceeded `run_ci.py` 240s timeout on cold `GOOSE_HOME` |
| `gen_indexes_check` | **PASS** | 0.653s | 308 `.goose` files, `sha256=95989e27ca15` |
| `py_tests:tools/cli` | **PASS** | 15.927s | 21 / 21 tests OK |
| `py_tests:tools/codegen` | **PASS** | 10.512s | 7 / 7 tests OK |
| `py_tests:tools/difftest` | **PASS** | 1.075s | 42 / 42 tests OK |
| `py_tests:tools/oracle` | **PASS** | 34.375s | 23 / 23 tests OK |
| `old_version_grep` | **PASS** | 0.791s | 0 hits |

### 4.2 Direct Re-Run of Gates 4 & 5 (Warm `GOOSE_HOME`, Cleaned `config/_tmp_cfg_merge`)
**Command**:
```cmd
rmdir /S /Q config\_tmp_cfg_merge 2>NUL & set "GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\goose_home" && goose run tests/run_tests.goose && goose build -o D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\livingworld.exe livingworld.goose
```

| Gate | Command | Result | Details |
| :---: | :--- | :---: | :--- |
| **1** | `goose format --check src tests tools livingworld.goose` | **PASS** | Exit 0 (via `run_ci.py`, 5.924s) |
| **2** | `goose check livingworld.goose` | **PASS** | Exit 0 (via `run_ci.py`, 20.316s) |
| **3** | `goose check tests/run_tests.goose` | **PASS** | Exit 0 (via `run_ci.py`, 24.041s) |
| **4** | `goose run tests/run_tests.goose` | **PASS** | Exit 0 — all 9 wired suites passed (`test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, `test_server`, `test_area01_java_protocol`, `test_vanilla_parity`) |
| **5** | `goose build -o D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\livingworld.exe livingworld.goose` | **PASS** | Exit 0 — built `D:\LivingWorld-New\.cache\tmp\W5-VER-CLEAN-02\livingworld.exe` |

---

## 5. Recommended Follow-Ups (Prioritized)

1. **Wire standalone `tests/test_area*.goose` / `tests/test_bp*.goose` into CI or `tests/run_tests.goose`** — especially `test_area09_villagers_bosses.goose` (sole coverage for 11 `src/entity/` modules), `test_area02_bedrock_protocol.goose`, `test_area11_commands.goose`, and `test_area14_crossplay.goose`.
2. **Harden `tests/test_core.goose:534-543`** — clean up `config/_tmp_cfg_merge` before `make_dir` and investigate the intermittent Windows `write_file_atomic` failure at line 536/539; also consider raising `run_ci.py`'s `goose_build` timeout from `240s` to `360s` for cold `GOOSE_HOME` builds on Windows.
3. **Replace hardcoded `0x00` in `src/protocol/java/play_world.goose:766`** with a named constant `java_packets::SB_PLAY_ACCEPT_TELEPORTATION` in `src/protocol/java_packets/constants.goose`, and deduplicate `2225` in `src/protocol/bedrock_packets/constants.goose:34` and `src/protocol/bedrock/handshake.goose:35,55,57`.
4. **Resolve `p.edition == version::Edition.Java` branching in `src/entity/player/*` (12 sites) and `src/command/cmd_player_meta.goose:321`** — either move edition-specific wire presentation/adaptation into `src/protocol/` or update `docs/ARCHITECTURE.md` §3 Rule 3 if per-player edition physics/vitals quirks are intentionally retained in `entity`.
5. **Continue modularizing oversized protocol/command files** (`src/protocol/nbt.goose`, `src/protocol/crossplay/sync.goose`, `src/protocol/java/transport.goose`, `src/protocol/bedrock/play_blocks.goose`, `src/command/parser.goose`) per `docs/ARCHITECTURE.md` §7 Priority 5.
