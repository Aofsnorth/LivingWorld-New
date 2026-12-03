# W11-WT-CLEANUP-01 — Safe Worktree & Merged Branch Pruning Report

- **Worktree**: `D:\LivingWorld-New\.cache\wt_w11\W11-WT-CLEANUP-01`
- **Branch**: `wp/w11-wt-cleanup-01`
- **Merge Target Verified Against**: `staging/w8-batch1` (`INT-STAGE`, commit `f9bc873`)
- **Date**: 2026-12-02

## Summary Counts

| Category | Before | Pruned / Deleted | Skipped | After (Retained) |
|---|---:|---:|---:|---:|
| Git worktrees | 81 | 54 | 0 | 27 |
| Local branches (`refs/heads/*`) | 81 | 54 | 0 | 27 |

### Breakdown by Wave

| Wave / Scope | Worktrees Pruned | Branches Deleted | Dirty / Unmerged Skipped |
|---|---:|---:|---:|
| Wave 8 (`wt_w8`, excl. `INT-STAGE`) | 10 | 10 | 0 |
| Wave 8 Batch 2 (`wt_w8_b2`) | 19 | 19 | 0 |
| Wave 9 (`wt_w9`) | 15 | 15 | 0 |
| Wave 10 (`wt_w10`) | 10 | 10 | 0 |
| **Total** | **54** | **54** | **0** |

## Safety Guardrails Verified

- `D:\LivingWorld-New` main working tree was not touched.
- `D:\LivingWorld-New\.cache\wt_w8\INT-STAGE` and branch `staging/w8-batch1` were preserved.
- All 10 Wave 11 worktrees (`D:\LivingWorld-New\.cache\wt_w11\*`) and `wp/w11-*` branches were preserved.
- Every removed worktree was verified clean (`git status --porcelain` empty, `dirty=0`) and an ancestor of `staging/w8-batch1` before running `git worktree remove` without `--force`, followed by `git worktree prune`.
- Every deleted branch was verified not checked out in any remaining worktree and an ancestor of `staging/w8-batch1`, then deleted strictly with `git -C D:\LivingWorld-New\.cache\wt_w8\INT-STAGE branch -d` (never `-D`).

## Pruned Worktrees (54)

### Wave 8 (`wt_w8`, 10)
- `D:/LivingWorld-New/.cache/wt_w8/W8-BENCH-ORACLE-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-COV-DEC-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-COV-DEC-02`
- `D:/LivingWorld-New/.cache/wt_w8/W8-ICR-BLOCKS-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-ICR-COMBAT-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-ICR-DISCONNECT-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-ICR-INTERACT-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-OWNERSHIP-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-PARITY-ADV-01`
- `D:/LivingWorld-New/.cache/wt_w8/W8-PARITY-BLOCKS-01`

### Wave 8 Batch 2 (`wt_w8_b2`, 19)
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-BEDROCK-SKIN-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-CONSOLE-SYNC-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-COV-DEC-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-COV-DEC-02`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-DIFFTEST-ISO-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-DOCS-AUDIT-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-F13-COMMENTS-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-F13-SWEEP-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-FLUID-WASH-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-FUZZ-VERIFY-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-GAMEPLAY-DIFFS-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-POTION-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-REG-VERIFY-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-SNOWGOLEM-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-SOAK-PREP-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-SOUNDS-DIFFS-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-SUPPORT-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-WIRE-01`
- `D:/LivingWorld-New/.cache/wt_w8_b2/W8-B2-WORLDGEN-AUDIT-01`

### Wave 9 (`wt_w9`, 15)
- `D:/LivingWorld-New/.cache/wt_w9/W9-B2-BLOCKS-ISO-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-B2-COV-RECAP-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-B2-FALLING-CMD-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-B2-FIX-CHUNK-BCE-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-B2-WORLD-CONN-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-COMBAT-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-CROPS-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-FIRE-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-FLUID-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-ISO-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-ISO-02`
- `D:/LivingWorld-New/.cache/wt_w9/W9-PISTON-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-RANDOM-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-REDSTONE-01`
- `D:/LivingWorld-New/.cache/wt_w9/W9-VITALS-01`

### Wave 10 (`wt_w10`, 10)
- `D:/LivingWorld-New/.cache/wt_w10/W10-ADV-WIRE-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-BEDROCK-FALLING-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-BIOME-SOUND-WIRE-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-BRANCH-PRUNE-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-ENCH-POTION-CMD-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-GAMEPLAY-REVERIFY-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-HYGIENE-AUDIT-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-PARTICLE-GEYSER-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-PLACE-CLONE-01`
- `D:/LivingWorld-New/.cache/wt_w10/W10-POTION-SCEN-HYG-01`

## Deleted Local Branches (54)

- **Wave 8 (10)**: `wp/w8-bench-oracle-01`, `wp/w8-cov-dec-01`, `wp/w8-cov-dec-02`, `wp/w8-icr-blocks-01`, `wp/w8-icr-combat-01`, `wp/w8-icr-disconnect-01`, `wp/w8-icr-interact-01`, `wp/w8-ownership-01`, `wp/w8-parity-adv-01`, `wp/w8-parity-blocks-01`
- **Wave 8 Batch 2 (19)**: `wp/w8-b2-bedrock-skin-01`, `wp/w8-b2-console-sync-01`, `wp/w8-b2-cov-dec-01`, `wp/w8-b2-cov-dec-02`, `wp/w8-b2-difftest-iso-01`, `wp/w8-b2-docs-audit-01`, `wp/w8-b2-f13-comments-01`, `wp/w8-b2-f13-sweep-01`, `wp/w8-b2-fluid-wash-01`, `wp/w8-b2-fuzz-verify-01`, `wp/w8-b2-gameplay-diffs-01`, `wp/w8-b2-potion-01`, `wp/w8-b2-reg-verify-01`, `wp/w8-b2-snowgolem-01`, `wp/w8-b2-soak-prep-01`, `wp/w8-b2-sounds-diffs-01`, `wp/w8-b2-support-01`, `wp/w8-b2-wire-01`, `wp/w8-b2-worldgen-audit-01`
- **Wave 9 (15)**: `wp/w9-b2-blocks-iso-01`, `wp/w9-b2-cov-recap-01`, `wp/w9-b2-falling-cmd-01`, `wp/w9-b2-fix-chunk-bce-01`, `wp/w9-b2-world-conn-01`, `wp/w9-combat-01`, `wp/w9-crops-01`, `wp/w9-fire-01`, `wp/w9-fluid-01`, `wp/w9-iso-01`, `wp/w9-iso-02`, `wp/w9-piston-01`, `wp/w9-random-01`, `wp/w9-redstone-01`, `wp/w9-vitals-01`
- **Wave 10 (10)**: `wp/w10-adv-wire-01`, `wp/w10-bedrock-falling-01`, `wp/w10-biome-sound-wire-01`, `wp/w10-branch-prune-01`, `wp/w10-ench-potion-cmd-01`, `wp/w10-gameplay-reverify-01`, `wp/w10-hygiene-audit-01`, `wp/w10-particle-geyser-01`, `wp/w10-place-clone-01`, `wp/w10-potion-scen-hyg-01`

## Retained Worktrees (27)

- **Main & Staging & Diagnostics (3)**:
  - `D:/LivingWorld-New` (`main`)
  - `D:/LivingWorld-New/.cache/wt_w8/INT-STAGE` (`staging/w8-batch1`)
  - `D:/LivingWorld-New/.cache/freeze-diagnostics/build-source` (detached HEAD)
- **Wave 11 Active Worktrees (10)**:
  - `D:/LivingWorld-New/.cache/wt_w11/W11-COMMENTS-HYG-01` (`wp/w11-comments-hyg-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-COPPER-DIFF-01` (`wp/w11-copper-diff-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-COV-VERIFY-01` (`wp/w11-cov-verify-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-DOCS-SYNC-01` (`wp/w11-docs-sync-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-GRASS-TICK-01` (`wp/w11-grass-tick-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-ISO-WEATHER-01` (`wp/w11-iso-weather-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-LWNET-SPLIT-01` (`wp/w11-lwnet-split-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-PARTICLE-SCEN-01` (`wp/w11-particle-scen-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-VITALS-DRAIN-01` (`wp/w11-vitals-drain-01`)
  - `D:/LivingWorld-New/.cache/wt_w11/W11-WT-CLEANUP-01` (`wp/w11-wt-cleanup-01`)
- **Wave 7 Worktrees (14, out of scope)**:
  - `W7-CG4-01`, `W7-CG6-01`, `W7-COV-01`, `W7-COV-02`, `W7-COV-03`, `W7-COV-04`, `W7-FUZZ-02`, `W7-HYGIENE-01`, `W7-ICR-04`, `W7-ICR-10`, `W7-MEM-SKIN-01`, `W7-PHYS-CROPS-01`, `W7-TESTS-ANVIL-01`, `W7-WG-CAMP-01`

## Retained Local Branches (27)

- **Core / Integration / Fix (3)**: `main`, `staging/w8-batch1`, `fix/java-punch-cooldown`
- **Wave 11 (10)**: `wp/w11-comments-hyg-01`, `wp/w11-copper-diff-01`, `wp/w11-cov-verify-01`, `wp/w11-docs-sync-01`, `wp/w11-grass-tick-01`, `wp/w11-iso-weather-01`, `wp/w11-lwnet-split-01`, `wp/w11-particle-scen-01`, `wp/w11-vitals-drain-01`, `wp/w11-wt-cleanup-01`
- **Wave 7 (14, out of scope)**: `wp/w7-cg4-01`, `wp/w7-cg6-01`, `wp/w7-cov-01`, `wp/w7-cov-02`, `wp/w7-cov-03`, `wp/w7-cov-04`, `wp/w7-fuzz-02`, `wp/w7-hygiene-01`, `wp/w7-icr-04`, `wp/w7-icr-10`, `wp/w7-mem-skin-01`, `wp/w7-phys-crops-01`, `wp/w7-tests-anvil-01`, `wp/w7-wg-camp-01`
