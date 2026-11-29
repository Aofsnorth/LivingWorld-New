# Progress and evidence checkpoint

## 2026-11-29 — P0 damage feedback

- [x] Read AGENTS.md and installed Goose tutorial (limitations), reference and stdlib sections. Existing local edits are preserved; the working tree was already dirty before this work.
- [x] Recheck Java stable via Mojang version manifest: 26.3, snapshot 26.4-pre-2; local server.jar SHA1 matches official `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`. Bedrock target schema 1.26.66/2225; official BDS 1.26.66.1 Windows archive downloaded/extracted under `.cache/`.
- [x] Run vanilla Java and capture ordered damage feedback for victim and observer. First cactus hit: damage_event (type 2), SetHealth (19 HP) and health metadata for victim; damage_event, positional player.hurt sound (holder 1317), health metadata for observer. No hurt_animation on either connection.
- [x] Reproduce failure on pre-change binary: 14 hurt animations per client, zero damage_event across seven contact hits. Implement nonlethal cactus feedback using shared environment outcome and generated Java registry IDs; consume the pending hurt flag once. Post-change trace has seven damage events and seven health metadata updates on each connection; seven SetHealth on victim, seven explicit sounds on observer, none on victim, zero hurt animations. Focused feedback gate passes.
- [ ] Full contact parity remains open: sample clocks are not equivalent, health regeneration and cactus support/setup differ, event count/health trajectory differ. Sound seeds, tracking radius, full packet order and exact tick delivery remain unverified. Do not label the complete scenario verified.
- [ ] BDS gameplay oracle login, damage matrix (fall, fire, lava, drown, starvation, poison, mob/PvP, immunity, knockback, death, absorption), physical contact and observer tracking. Fatal and simultaneous damage still use existing paths.
- [x] Boot official BDS 1.26.66.1 in isolated copy. Three strict RakNet attempts received NetworkSettings and PacketViolationWarning then disconnected. BDS itself logs that only NetherNet is supported; gameplay oracle remains blocked pending a NetherNet client. See BLOCKERS.md.
- [x] Connect the natural regeneration gamerule to shared simulation; accept Java's current `natural_health_regeneration` spelling and retain the Bedrock rule spelling. Contact test now uses a supported sand base. Full health trajectory comparison still pending.
- [x] Integrate `java_cactus_contact_victim_and_observer` in the main difftest runner. Integrated run: both focused contracts pass, strict comparison reports 65 divergent fields/windows (19 oracle hits vs 7 candidate hits, mismatched clocks and raw packet payloads). The candidate health now decreases without unintended regeneration. `.cache/damage-integrated.json` retains full traces.
- [x] Java command-source oracle sweep: fall, in_fire, on_fire, lava, drown, starve, magic, hot_floor, wither, cactus. Each `/damage` reduces HP by 1 and produces damage event, owner health/metadata and observer sound/metadata. Fire/lava/hot_floor use `player.hurt_on_fire`, drowning uses `player.hurt_drown`, other tested types use `player.hurt`. These are command-induced reference traces, not physical gameplay regression passes. Raw `.cache/damage-types-vanilla.json`.
- [ ] Physical magma probe: candidate health 20 -> 17, but vanilla connection aborted during bot movement (WinError 10053); no matched trace. Lava, water and fire probe drivers are available but not yet verified.
- [x] Extend Java registry inventory and fail-closed scenario-reference gate: 46,955 total entries, 3,657 static references from scenario/test sources, 43,298 without any reference. Block states (35,723), recipes, loot tables, advancements, structures, particles, sounds and damage types now counted explicitly. Static reference coverage is not evidence of oracle execution. `--require-scenarios` currently fails as intended.
- [x] Final full working-tree Goose gate passed: formatter, both check commands, complete test runner and `goose build -o livingworld.exe livingworld.goose`. All five also passed on an isolated copy of the staged tree, and the staged binary passed the focused cactus regression against the vanilla capture. Commit `69fda32` includes the required previously local cactus contact detection; unrelated local changes (including magma and advancements) were left unstaged.
- [x] Idle before/after benchmark (200 ticks, 2 batches): 20.06 TPS both, wall-clock interval p95 49.4656 -> 49.4512 ms. This is not actual work MSPT; see `bench/RESULTS.md` and `docs/PERF_LOG.md` for limitations.

Raw local captures: `.cache/damage-vanilla.json`, `.cache/damage-vanilla-clean.json`, `.cache/damage-before.json`, `.cache/damage-after.json`. Regenerate with `python tools/difftest/damage_feedback.py --port 39667 --out .cache/damage-vanilla.json` and `--binary <binary> --port 39677 --out <candidate.json>`; compare using `--check-feedback <oracle.json> <candidate.json>`. This gate is deliberately narrower than full oracle parity.

## Phase acceptance checklist (strict original brief)

- [ ] Phase 0: complete official patch-note recon, old version inventory and both executable oracles.
- [ ] Phase 1: complete single-target replacement and exact registry/wire verification.
- [ ] Phase 2: per-tick full state and packet difftest, 100% evidence-backed registry coverage, 100 seeds × 100 chunks minimum per dimension, all generation orders/structures/biomes, 1000 × 5000 tick fuzz scenarios, BDS statistical runs, complete performance baseline.
- [ ] Phase 3: research ≥10 opened sources, architecture document and dependency gate, behavior-preserving restructure only after Phase 2.
- [ ] Phase 4: P0/P1/P2 parity burn-down with oracle regression for each divergence.
- [ ] Phase 5: profile-driven optimization, all same-hardware vanilla performance budgets, one-hour flat-RSS soak, final verification and smoke tests.

Prior parity percentages, static coverage references, spec checks and existing unit tests are evidence of limited scope, not proof of full parity. No phase acceptance criterion is waived.
