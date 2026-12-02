---
wp: W10-HYGIENE-AUDIT-01
title: Code, Folder & Version Hygiene Audit (Priority #3 & DONE WHEN #10/#11)
branch: wp/w10-hygiene-audit-01
wave: 10
ports: 29680-29699
status: complete
owned_paths:
  - docs/work/W10-HYGIENE-AUDIT-01.md
---

# W10-HYGIENE-AUDIT-01 — Code, Folder & Version Hygiene Audit

- **Worktree**: `D:\LivingWorld-New\.cache\wt_w10\W10-HYGIENE-AUDIT-01` (`wp/w10-hygiene-audit-01 @ 5717692`)
- **Scope**: Priority #3 & DONE WHEN #10/#11 — LOC ceilings, stale pre-26.3 Java / pre-26.66 Bedrock version & protocol audit, `AGENTS.md` size, dependency DAG, generated indexes, and file ownership coverage.

## 1. Automated Hygiene Gate Summary

| Gate | Command / Check | Result | Exact Measurement |
| :--- | :--- | :---: | :--- |
| `AGENTS.md` size | `< 13,500` bytes | **PASS** | **`11,793` bytes** (`1,707` bytes headroom) |
| `.goose` LOC ceiling | `src/**/*.goose` `<= 2,000` LOC | **PASS** | **`0` / `383`** exceed `2,000` LOC (`0` `>= 1,400` LOC; max is `661` LOC) |
| `.c` LOC ceiling | `src/**/*.c` `<= 2,000` LOC | **WARN** | `4` / `7` exceed `2,000` LOC: `3` generated data tables + **`1` hand-written (`src/native/lw_net.c`, `2,296` LOC)** |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `383` `.goose` files, `2,181` edges — **`0` violations, `0` cycles** |
| Generated Indexes | `python -X utf8 tools/codegen/gen_indexes.py --check` | **PASS** | Up-to-date (`434` `.goose` files, `sha256=e08400771f14`) |
| Ownership Map | `python -X utf8 tools/cli/wp_status.py --check-ownership` | **PASS** | `391` / `391` mapped — **`0` orphans, `0` duplicates, `0` stale, `0` missing** |

## 2. Source File Line-Count Audit (`src/**/*.goose` & `src/**/*.c`)

- **Scanned**: `390` source files (`383` `.goose` + `7` `.c`), **`159,401` total LOC**.
- **`src/**/*.goose` (`383` files)**:
  - Files `> 2,000` LOC: **`0`**
  - Files `>= 1,400` LOC: **`0`**
  - Largest `.goose` files: `src/world/world/support.goose` (`661`), `src/world/persistence/chunks.goose` (`620`), `src/command/cmd_world.goose` (`608`), `src/protocol/java/play_actions_slots.goose` (`599`).
- **`src/**/*.c` (`7` files) — Files `>= 1,400` LOC (`5` total)**:

| LOC | File | Classification | Action |
| ---: | :--- | :--- | :--- |
| `36,991` | `src/native/data/lw_block_table_26_3.c` | Generated 26.3 block/item table | Exempt (codegen output) |
| `12,693` | `src/native/data/lw_bedrock_26_66_data.c` | Generated 26.66 Bedrock data table | Exempt (codegen output) |
| `2,885` | `src/native/data/lw_java_26_3_sync.c` | Generated 26.3 sync data table | Exempt (codegen output) |
| **`2,296`** | **`src/native/lw_net.c`** | **Hand-written C (`> 2,000` LOC)** | **P1 refactoring candidate** — split TCP/UDP/NetherNet/HTTP transport modules |
| **`1,640`** | **`src/native/lw_crypto.c`** | **Hand-written C (`>= 1,400` LOC)** | **P2 refactoring candidate** — split AES-CFB8/JWT/ECDH helpers |

*(Next largest hand-written C file: `src/native/lw_dtls_crypto.c` at `1,158` LOC.)*

## 3. Stale / Legacy Version & Protocol Reference Audit

Scanned `src/` (`.goose`, `.c`, `.h`), `tools/` (`.py`, `.goose`, `.md`, `.sh`, `.ps1`), `docs/` (excluding `docs/work/` historical logs), and root active docs (`AGENTS.md`, `ARCHITECTURE.md`, `PARITY.md`, `PROGRESS.md`, `BLOCKERS.md`) for pre-26.3 Java (`1.21`, `26.1`, `26.2`, protocols `769..776`) and pre-26.66 Bedrock (`1.21`, `26.10`, `26.20`, protocols `766..944`).

### A. Active Code Findings (`src/` — 0 runtime bugs, 1 stale Bedrock version comment, 3 historical `1.21+` comments)

| File:Line | Matched Token | Line Snippet | Verdict |
| :--- | :--- | :--- | :--- |
| `src/command/cmd_player_meta.goose:144` | `26.10` | `// Java 26.3: "/effect give ..." \| Bedrock 26.10: "/effect ..."` | **Stale comment** — update `Bedrock 26.10` -> `Bedrock 26.66` |
| `src/entity/mob/hostile_b.goose:90` | `1.21` | `// --- Breeze (1.21+ / 26.3) ---` | Minor historical comment (`1.21+`) |
| `src/entity/raid_rewards.goose:247` | `1.21` | `// Vanilla 1.21+ / 26.3 raid/patrol captain death loot...` | Minor historical comment (`1.21+`) |
| `src/protocol/nbt/dom.goose:184` | `1.21.5` | `// Java 1.21.5+/26.3 heterogeneous list wrapper predicate...` | Minor historical comment (`1.21.5+`) |
| `src/protocol/java/play_actions_combat.goose:313` | `1.21` | `// ... (0.21 HP bare hand, 1.21 HP iron sword).` | **False positive** (HP damage value, not MC version) |

### B. Active Tooling Findings (`tools/` — 3 minor historical comments, 5 intentional negative tests)

| File:Line | Matched Token | Verdict |
| :--- | :--- | :--- |
| `tools/difftest/worldgen_diff.py:98` | `1.21.5` | Minor historical comment (`Minecraft 1.21.5+ / 26.3 PalettedContainer`) |
| `tools/difftest/worldgen_diff.py:172` | `proto:774` | Minor historical comment (`Protocol 774+ heightmaps array`) |
| `tools/oracle/verify_worldgen_parity.py:176` | `1.21.5` | Minor historical comment (`Java 26.3 (1.21.5+ NBT)`) |
| `tools/oracle/test_java_oracle.py:128,129,157,175,456` | `26.2`, `776`, `1.21.4`, `769` | **Intentional negative tests** verifying legacy versions/protocols are rejected (KEEP) |

### C. Active Docs (`AGENTS.md`, `docs/` excluding `docs/work/`)

- `AGENTS.md`: **0 hits** (clean).
- `docs/ARCHITECTURE.md`: **0 hits** (clean).
- `docs/PARITY.md:22`: Intentional legacy rejection specification (`Java <= 776 ... explicitly rejected`).
- `docs/PROGRESS.md:139,151`: **False positives** (`1.21 HP` iron sword damage values).
- `docs/BLOCKERS.md:23`: Active blocker reference to F13 stale comment cleanup.
- `docs/DECISIONS.md:88`, `docs/VERSION_MIGRATION.md:25,78,82`, `docs/changes/java-26.{1,2,3}.md` (`34` hits): Intentional migration/decision/changelog archives.

## 4. Recommended Follow-Up ICRs

1. **ICR-HYG-1 (P1)**: Refactor `src/native/lw_net.c` (`2,296` LOC) below the `2,000` LOC ceiling (and optionally split `src/native/lw_crypto.c` at `1,640` LOC).
2. **ICR-HYG-2 (P3)**: Update `src/command/cmd_player_meta.goose:144` (`Bedrock 26.10` -> `Bedrock 26.66`) and strip remaining `1.21+`/`1.21.5+`/`Protocol 774+` historical comment prefixes in `src/` and `tools/`.
