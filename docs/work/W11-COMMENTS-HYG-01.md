---
wp: W11-COMMENTS-HYG-01
title: Stale Version & Protocol Comment Cleanup (ICR-HYG-2)
branch: wp/w11-comments-hyg-01
wave: 11
ports: 29800-29819
status: complete
owned_paths:
  - src/command/cmd_player_meta.goose
  - src/entity/mob/hostile_b.goose
  - src/entity/raid_rewards.goose
  - src/protocol/nbt/dom.goose
  - tools/difftest/worldgen_diff.py
  - tools/oracle/verify_worldgen_parity.py
  - docs/work/W11-COMMENTS-HYG-01.md
---

# W11-COMMENTS-HYG-01 — Stale Version & Protocol Comment Cleanup (ICR-HYG-2)

- **Worktree**: `D:\LivingWorld-New\.cache\wt_w11\W11-COMMENTS-HYG-01` (`wp/w11-comments-hyg-01`)
- **Objective**: Close **ICR-HYG-2 (P3)** from `docs/work/W10-HYGIENE-AUDIT-01.md` by removing all stale pre-26.3 Java / pre-26.66 Bedrock version and protocol comments in active `src/` and `tools/` files while preserving intentional negative tests (`tools/oracle/test_java_oracle.py`).

## 1. Comment-Only Edits (Zero Functional Changes)

| File:Line | Before | After |
| :--- | :--- | :--- |
| `src/command/cmd_player_meta.goose:144` | `Bedrock 26.10:` | `Bedrock 26.66:` |
| `src/entity/mob/hostile_b.goose:90` | `// --- Breeze (1.21+ / 26.3) ---` | `// --- Breeze (Java 26.3) ---` |
| `src/entity/raid_rewards.goose:247` | `// Vanilla 1.21+ / 26.3 raid/patrol captain death loot...` | `// Vanilla 26.3 raid/patrol captain death loot...` |
| `src/protocol/nbt/dom.goose:184` | `// Java 1.21.5+/26.3 heterogeneous list wrapper predicate...` | `// Java 26.3 heterogeneous list wrapper predicate...` |
| `tools/difftest/worldgen_diff.py:98` | `"""Decode a Minecraft 1.21.5+ / 26.3 PalettedContainer ..."""` | `"""Decode a Java 26.3 PalettedContainer ..."""` |
| `tools/difftest/worldgen_diff.py:172` | `# Protocol 774+ heightmaps array: ...` | `# Protocol 777 heightmaps array: ...` |
| `tools/oracle/verify_worldgen_parity.py:176` | `# Java 26.3 (1.21.5+ NBT) encodes default-property states...` | `# Java 26.3 NBT encodes default-property states...` |

## 2. Verification Gates

| Gate | Command | Result |
| :--- | :--- | :---: |
| Goose Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| Goose Check (Server) | `goose check livingworld.goose` | **PASS** |
| Goose Check (Tests) | `goose check tests/run_tests.goose` | **PASS** |
| Goose Test Suite | `goose run tests/run_tests.goose` | **PASS** (all 9 suites passed) |
| Python Compile | `py -m py_compile tools/difftest/worldgen_diff.py tools/oracle/verify_worldgen_parity.py` | **PASS** |
| Dependency DAG | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2,191` edges, `0` violations, `0` cycles) |

## 3. Post-Edit Stale Version/Protocol Re-Scan

Re-scanned `src/` and `tools/` for `1.21*`, `26.10`, `26.20`, `26.1`, `26.2`, and legacy protocols (`766..776`, `800..944`):

- **`src/`**: **0 stale version/protocol comments** remain. Only remaining match is `src/protocol/java/play_actions_combat.goose:313` (`1.21 HP iron sword` — damage constant false positive).
- **`tools/`**: **0 stale version/protocol comments** remain. Only remaining matches are `tools/oracle/test_java_oracle.py:128,157,175,456` (intentional negative tests verifying legacy versions/protocols are rejected — untouched per scope).
