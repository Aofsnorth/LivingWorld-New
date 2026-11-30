# MB9 — Villagers AI & Lifecycle (Java 26.3 / Bedrock 26.66)

- **Branch**: `wp/s5-wave3-mobs-ai` (worktree `.cache/worktrees/s5_wave3`)
- **Owned Files Modified**: `src/entity/villager/lifecycle.goose`, `src/entity/villager.goose`, `tests/test_area09_villagers_bosses.goose`
- **Changes**:
  - Added `src/entity/villager/lifecycle.goose` alongside 13 professions, workstation locking, gossip & 2x/day restocking: daily schedule (`Wander` 0–2000 & 11000–12000, `Work` 2000–9000, `Gather` 9000–11000, `Sleep` 12000–24000, Nitwit wander override), daily `decay_gossip` (`minor_positive -1`, `trading -2`, `minor_negative -20`, `major_negative -10`, `major_positive 0`), breeding food points (`bread=4`, `carrot/potato/beetroot=1`, `>=12` + unclaimed bed), zombie villager conversion (`0%/50%/100%` by difficulty) & curing (Weakness + Golden Apple, `3600..6000t`, iron-bars/bed speedup, restores profession/tier/XP and grants `+20` MajorPositive & `+25` MinorPositive gossip).
- **Verification**: 5-command Goose gate + `test_mb9_villager_schedule_gossip_decay_breeding_and_curing` PASS (`=== ALL TESTS PASSED ===`).
- **Open Blockers**: Live villager wire difftest scenarios require `src/protocol/*` & `tools/difftest/`.
