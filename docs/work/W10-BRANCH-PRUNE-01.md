---
wp: W10-BRANCH-PRUNE-01
wave: 10
branch: wp/w10-branch-prune-01
worktree: D:\LivingWorld-New\.cache\wt_w10\W10-BRANCH-PRUNE-01
ports: 29640-29659
date_utc: 2026-12-02
owned_paths:
  - docs/work/W10-BRANCH-PRUNE-01.md
---

# W10-BRANCH-PRUNE-01 — Post-Wave-7 Safe Branch & Worktree Hygiene Execution

Executed the `W7-CLEANUP-01` branch and worktree hygiene plan safely using `git -C` without touching `D:\LivingWorld-New` main working tree files, without `--force` on worktree removal, and strictly using `git branch -d` (never `-D`).

## 1. Before / After Inventory

| Resource | Before | Pruned | After | Safety Guardrails Applied |
| :--- | ---: | ---: | ---: | :--- |
| Git worktrees | `90` | `19` | `71` | Removed only clean (`dirty=0`) pre-Wave-8 worktrees strictly merged into `main`; preserved `main` (`1`), `freeze-diagnostics/build-source` (`1`), Wave 8/8B2/9/10 worktrees (`55`), dirty merged `W7-COV-04` (`1`), and unmerged `W7-*` worktrees (`13`). |
| Local branches | `323` | `252` | `71` | Deleted only branches strictly merged into `main` via `git branch -d`; strictly excluded `main`, `staging/*`, `wp/w8-*`, `wp/w9-*`, `wp/w10-*`, and every branch checked out in a remaining worktree. |

---

## 2. Pruned Pre-Wave-8 Worktrees (`19` Removed, Clean & Merged into `main`)

1. `D:/LivingWorld-New/.cache/wt_active/W7-COV-B10` (`wp/w7-cov-b-report`)
2. `D:/LivingWorld-New/.cache/wt_w7/W7-BENCH-PREP` (`wp/w7-bench-prep`)
3. `D:/LivingWorld-New/.cache/wt_w7/W7-BP11-01` (`wp/w7-bp11-01`)
4. `D:/LivingWorld-New/.cache/wt_w7/W7-CLEANUP-01` (`wp/w7-cleanup-01`)
5. `D:/LivingWorld-New/.cache/wt_w7/W7-COV-05` (`wp/w7-cov-05`)
6. `D:/LivingWorld-New/.cache/wt_w7/W7-COV-06` (`wp/w7-cov-06`)
7. `D:/LivingWorld-New/.cache/wt_w7/w7-cov-a-report` (`wp/w7-cov-a-report`)
8. `D:/LivingWorld-New/.cache/wt_w7/w7-cov-a01` (`wp/w7-cov-a01`)
9. `D:/LivingWorld-New/.cache/wt_w7/W7-FUZZ-01` (`wp/w7-fuzz-01`)
10. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-01` (`wp/w7-icr-01`)
11. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-02` (`wp/w7-icr-02`)
12. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-03` (`wp/w7-icr-03`)
13. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-05` (`wp/w7-icr-05`)
14. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-06` (`wp/w7-icr-06`)
15. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-07` (`wp/w7-icr-07`)
16. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-08` (`wp/w7-icr-08`)
17. `D:/LivingWorld-New/.cache/wt_w7/W7-ICR-09` (`wp/w7-icr-09`)
18. `D:/LivingWorld-New/.cache/wt_w7/W7-PHYS-FLUIDS-01` (`wp/w7-phys-fluids-01`)
19. `D:/LivingWorld-New/.cache/wt_w7/W7-RESPAWN-01` (`wp/w7-respawn-01`)

### Pre-Wave-8 Worktrees Intentionally Retained (`14`)
- **Dirty merged (`1`)**: `W7-COV-04` (`wp/w7-cov-04`, `dirty=1` — preserved without `--force`).
- **Unmerged (`13`, each 1 commit ahead of `main`)**: `W7-CG4-01`, `W7-CG6-01`, `W7-COV-01`, `W7-COV-02`, `W7-COV-03`, `W7-FUZZ-02`, `W7-HYGIENE-01`, `W7-ICR-04`, `W7-ICR-10`, `W7-MEM-SKIN-01`, `W7-PHYS-CROPS-01`, `W7-TESTS-ANVIL-01`, `W7-WG-CAMP-01`.

---

## 3. Pruned Local Branches (`252` Deleted via `git branch -d`)

### `area/*` (16)
`area/01-java-protocol`, `area/02-bedrock-protocol`, `area/03-worldgen-biomes`, `area/04-block-physics`, `area/05-redstone`, `area/06-containers-guis`, `area/07-items-enchants-xp`, `area/08-mob-ai-spawning`, `area/09-villagers-bosses`, `area/10-player-combat-vitals`, `area/11-commands-perms-adv`, `area/12-world-systems`, `area/13-sounds-particles-hud`, `area/14-crossplay-translation`, `area/15-registries-parity-docs`, `area/16-perf-difftest-clients`

### `squad*/*` (20)
`squad1/f0-recon`, `squad1/f0-sweep`, `squad1/f11-arch`, `squad1/f12-dag-ci`, `squad1/f3-javagen`, `squad1/f4-bedrockgen`, `squad1/f5-javaoracle`, `squad1/f6-bdsoracle`, `squad1/f7-difftest`, `squad1/f8-f9-bots`, `squad4/cg1`, `squad4/cg2`, `squad4/cg3`, `squad4/cg4`, `squad4/cg5`, `squad4/cg6`, `squad4/cg7`, `squad4/cg8`, `squad4/it1`, `squad4/it2`

### `wg/*` (1)
`wg/squad2-worldgen-parity`

### `wp/W5-*` (16)
`wp/W5-BEDROCK-01`, `wp/W5-BEDROCK-02`, `wp/W5-FUZZ-01`, `wp/W5-FUZZ-02`, `wp/W5-FUZZ-03`, `wp/W5-FUZZ-04`, `wp/W5-PERF-01`, `wp/W5-PERF-02`, `wp/W5-PERF-03`, `wp/W5-PERF-04`, `wp/W5-PERF-05`, `wp/W5-VER-CLEAN-01`, `wp/W5-VER-CLEAN-02`, `wp/W5-VER-DOCS`, `wp/W5-WG-VERIFY`, `wp/w5-oracle-03`

### `wp/w6-*` (18)
`wp/w6-bedrock-01`, `wp/w6-cov-01`, `wp/w6-docs-01`, `wp/w6-fuzz-01`, `wp/w6-fuzz-02`, `wp/w6-fuzz-03`, `wp/w6-hygiene-01`, `wp/w6-icr-01`, `wp/w6-icr-02`, `wp/w6-icr-03`, `wp/w6-icr-04`, `wp/w6-mem-01`, `wp/w6-oracle-recap-01`, `wp/w6-phys-01`, `wp/w6-phys-02`, `wp/w6-tests-01`, `wp/w6-ver-indep-01`, `wp/w6-wg-verify-01`

### `wp/w7-*` (19)
`wp/w7-bench-prep`, `wp/w7-bp11-01`, `wp/w7-cleanup-01`, `wp/w7-cov-05`, `wp/w7-cov-06`, `wp/w7-cov-a-report`, `wp/w7-cov-a01`, `wp/w7-cov-b-report`, `wp/w7-fuzz-01`, `wp/w7-icr-01`, `wp/w7-icr-02`, `wp/w7-icr-03`, `wp/w7-icr-05`, `wp/w7-icr-06`, `wp/w7-icr-07`, `wp/w7-icr-08`, `wp/w7-icr-09`, `wp/w7-phys-fluids-01`, `wp/w7-respawn-01`

### `wp/other-*` (162)
`wp/arch`, `wp/docs-01`, `wp/docs-02`, `wp/docs-03`, `wp/docs-04`, `wp/docs-05`, `wp/docs-06`, `wp/docs-07`, `wp/docs-08`, `wp/docs-09`, `wp/docs-10`, `wp/f1`, `wp/f10`, `wp/f11`, `wp/f12`, `wp/f13`, `wp/f2`, `wp/f3`, `wp/f4`, `wp/f5`, `wp/f6`, `wp/f7`, `wp/f8`, `wp/f9`, `wp/fx1-sounds`, `wp/fx2-particles`, `wp/fx3-anim-meta`, `wp/pl-verifier`, `wp/r1-r6`, `wp/rf-01`, `wp/rf-02`, `wp/rf-03`, `wp/rf-04`, `wp/rf-05`, `wp/rf-06`, `wp/rf-07`, `wp/rf-08`, `wp/rf-09`, `wp/rf-10`, `wp/rf-11`, `wp/rf-12`, `wp/rf-13`, `wp/rf-14`, `wp/rf-15`, `wp/rf-16`, `wp/rf-17`, `wp/rf-18`, `wp/rf-19`, `wp/rf-20`, `wp/s1-04-cli-ci`, `wp/s1-bedrock-retail`, `wp/s1-f0-recon`, `wp/s1-f0-sweep`, `wp/s1-f11-arch-cov`, `wp/s1-f12-genindex-ci`, `wp/s1-f3-javagen`, `wp/s1-f4-bedrockgen`, `wp/s1-f5-javaoracle`, `wp/s1-f6-bdsoracle`, `wp/s1-f7-difftest`, `wp/s1-f8-f9-bots`, `wp/s1-oracle-bedrock-closure`, `wp/s10-f10`, `wp/s10-perf-chunk`, `wp/s10-perf-net`, `wp/s10-perf-prof`, `wp/s10-perf-spatial`, `wp/s10-perf-tick`, `wp/s2-wg1-noise`, `wp/s2-wg6`, `wp/s2-wg7`, `wp/s2-worldgen-bitexact`, `wp/s2-worldgen-closure`, `wp/s2-worldgen-parity`, `wp/s3-block-physics-redstone`, `wp/s3-bp-wiring`, `wp/s3-bp1`, `wp/s3-bp10`, `wp/s3-bp11`, `wp/s3-bp2`, `wp/s3-bp3`, `wp/s3-bp4`, `wp/s3-bp5`, `wp/s3-bp6`, `wp/s3-bp7`, `wp/s3-bp8`, `wp/s3-bp9`, `wp/s3-bp9-bp10`, `wp/s3-w10-audit`, `wp/s3-w5-bp7`, `wp/s3-w8-bp11`, `wp/s3-w9-bp12-14`, `wp/s4-cg1`, `wp/s4-cg2`, `wp/s4-cg3`, `wp/s4-cg4`, `wp/s4-cg5`, `wp/s4-cg6`, `wp/s4-cg7`, `wp/s4-containers-items-wiring`, `wp/s4-it1`, `wp/s4-it2`, `wp/s4-it3`, `wp/s4-w1-enchant`, `wp/s4-w8-it123-enchants`, `wp/s5-mb1-mb2`, `wp/s5-mb10`, `wp/s5-mobs-ai-vehicles`, `wp/s5-mobs-oracle`, `wp/s5-w1-ai-pathfind`, `wp/s5-wave3-mobs-ai`, `wp/s6-pl1`, `wp/s6-pl10`, `wp/s6-pl2`, `wp/s6-pl3`, `wp/s6-pl4`, `wp/s6-pl5`, `wp/s6-pl6`, `wp/s6-pl6-gm`, `wp/s6-pl7`, `wp/s6-pl8`, `wp/s6-pl9`, `wp/s6-player-combat-commands`, `wp/s6-player-commands-oracle`, `wp/s6-w10`, `wp/s6-w10-tests`, `wp/s6-w2`, `wp/s6-w5`, `wp/s6-w6`, `wp/s6-w7`, `wp/s6-w8`, `wp/s6-w8-brigadier`, `wp/s6-w9`, `wp/s6-w9-commands52`, `wp/s7-world-systems-fx`, `wp/s7-ws-fx-r2`, `wp/s7-ws1`, `wp/s8-1-codec`, `wp/s8-f1-java-config`, `wp/s8-f1-java-play`, `wp/s8-f2-bedrock-handshake`, `wp/s8-f2-bedrock-nethernet`, `wp/s8-f2-bedrock-play`, `wp/s8-f2-resourcepack`, `wp/s8-jp1`, `wp/s8-jp2`, `wp/s8-protocol-crossplay-icrs`, `wp/s8-xt1-blocks-items`, `wp/s8-xt2-entities`, `wp/s8-xt3-inventory-ui`, `wp/s8-xt4-chat-skins`, `wp/s9-coverage-fuzz-closure`, `wp/s9-ver-bds`, `wp/s9-ver-cov-3`, `wp/squad2-wg9`, `wp/ws1-time-weather`, `wp/ws2-portals`, `wp/ws3-light`, `wp/ws4-java-save`, `wp/ws5-bedrock-save`, `wp/ws6-nbt`, `wp/ws7-hud-score`
