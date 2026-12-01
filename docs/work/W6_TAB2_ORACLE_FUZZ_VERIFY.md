# Wave 6 — Tab #2 Consolidated Report (`W6-Tab2-Oracle-Fuzz-Verify`)

- **Baseline:** `main @ c0cff80` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`)
- **Execution Model:** 8 disjoint WPs delegated across 2 throttled batches of 4 subagents (slots `50–57`, ports `25000–25799`, capped at `<= 2` concurrent Java 26.3 oracle JVMs with `--oracle-memory 512M`, zero exclusive benchmarks executed).
- **Merge Queue Status:** All `8 / 8` branches committed cleanly and queued via `tools/cli/merge_queue.py submit`.

---

## Summary Table

| # | WP | Slot / Ports | Branch | Commit SHA | Pass / Fail Counts | Key Outcome |
| :-: | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `W6-FUZZ-01` | 50 / `25000-25099` | `wp/w6-fuzz-01` | `140476c` (`140476cf02f9319967e8b462b93a3a17cf6766d5`) | Shard 1: `0/15` pass, `15/15` diverged (`0` crashes/OOMs); CI: **PASS** | Fixed `fuzzer.py` superflat `spawn_y` rebasing; added 4 minimized W6 regression JSONs (`place_resync`, `container_open`, `xp_level`, `randomtick_y62`). |
| 2 | `W6-FUZZ-02` | 51 / `25100-25199` | `wp/w6-fuzz-02` | `94857e6` (`94857e67875ec5edf5295cb9692302fe5c230e82`) | Shard 2: `0/15` pass, `15/15` diverged (`0` crashes/OOMs) | Classified all 15 Shard 2 divergences on `c0cff80`: 12 Class A (`container_open` superflat Y/reach), 3 Class B (ambient `y=-61` grass), plus Class C full-run `y=63..65` updates; `other = 0`. |
| 3 | `W6-FUZZ-03` | 52 / `25200-25299` | `wp/w6-fuzz-03` | `4a4865f` (`4a4865f15d4177fda6596d19066aff39a369635a`) | `1,000 / 1,000` **PASS** (`0` fail, `0` crashes, `5,000,000` ticks, `200,000` actions); 5-cmd gate: **PASS** | Ran 4 shards × 250 scenarios (`--reuse-session --shrink`, `6.813s` wall); updated `docs/FUZZ_REPORT.md` with fresh `c0cff80` SHA-256 provenance. |
| 4 | `W6-BEDROCK-01` | 53 / `25300-25399` | `wp/w6-bedrock-01` | `a44529d` (`a44529d6d626ac135dc9f1b4d6c55fc1dd6c8eeb`) | `4 / 7` scripts **PASS**, `3 / 7` **FAIL** (2 stale harness assertions); `run_ci`: `12/12` **PASS** | `bedrock_version_fixture` (`5/5`), `bedrock_pack_lifecycle` (`5/5`), `bedrock_hud_quarantine` (`2/2`), `crossplay_e2e_fixture` (`5/5`) PASS; `bedrock_stats` `1,050/1,100`, `nethernet_smoke` `3/4`, `bedrock_cooldown_fixture --boss` `0/1` FAIL due to harness drift. Updated `docs/BEDROCK_STATS_REPORT.md` & `docs/BEDROCK_E2E_REPORT.md`. |
| 5 | `W6-ORACLE-RECAP-01` | 54 / `25400-25499` | `wp/w6-oracle-recap-01` | `1bbb492` (`1bbb492258b15f3ad04b28137cf56bf5d0156984`) | `6 / 7` fixtures **PASS** (`0` diffs), `1 / 7` **FAIL** (`2` diffs); `run_ci`: `12/12` **PASS** | `melee_combat`, `fall_damage`, `fatal_fall`, `absorption_physical`, `s5_mobs_ai_vehicles`, `s7_world_systems_fx` all PASS (`0` diffs); `respawn_lifecycle_fixture` FAIL (`2` diffs: extra observer `minecraft:rotate_head` after `entity_position_sync`). |
| 6 | `W6-WG-VERIFY-01` | 55 / `25500-25599` | `wp/w6-wg-verify-01` | `57d1e70` (`57d1e702da4d74943b108f42330e58fccfc8c3a3`) | `18 / 18` **PASS** (`0` fail; `100×100` multi-dim `0` diffs, `8/8` FNV-1a hashes, chunk-order invariant) | Verified `tests/test_area03_worldgen.goose`; analyzed `abandoned_camp` and proposed `WP-WG-ABANDONED-CAMP-FALLBACK` (~180-line pure-Goose single-chunk placement) + deferred `ICR-WG-JIGSAW-AND-LOOT-SEEDING`. |
| 7 | `W6-VER-INDEP-01` | 56 / `25600-25699` | `wp/w6-ver-indep-01` | `0b5c3c0` (`0b5c3c01d9272732e55a8d3da34fda713384b1c0`) | `6 / 7` audit checks **PASS**, `1 / 7` **FAIL** (`docs/ARCHITECTURE.md` `83/85` paths) | `check_deps` (`382` files, `0` violations/cycles), `gen_indexes` (`433` files), `old_version_grep` (`0` hits), 2000-line cap (max `620` lines), `AGENTS.md` (`11,793` B `< 13,500` B), `git ls-files` (`0` binaries/traces) all PASS. |
| 8 | `W6-DOCS-01` | 57 / `25700-25799` | `wp/w6-docs-01` | `7517641` (`7517641444cc03ca7b1d5aa9996c1418f021e4b0`) | `0 / 163` broken links across `195` docs (`0 / 58` in `README.md` + `docs/*.md`); `goose format --check` **PASS** | Updated `docs/MANUAL_SMOKE_TEST.md` with complete Java `26.3` + Bedrock `26.66` retail checklist (login, move, break/place, chest/furnace, vines/ladders climbing, BossEvent HUD `v2.3.0`, crossplay). |

---

## Blockers & Follow-Up ICRs (Outside Tab #2 Owned Paths)

1. **`respawn_lifecycle_fixture.py` regression on `c0cff80` (`W6-ORACLE-RECAP-01`)**:
   - LivingWorld emits 1 extra `minecraft:rotate_head` packet to the observer immediately after `minecraft:entity_position_sync` during post-respawn sync (`oracle=0`, `candidate=1`), causing 2 diffs (`respawn.observer.timeline_order` and `respawn.observer.rotate_head_count`). Requires a follow-up fix in the respawn/entity-tracking path.
2. **Bedrock harness drift (`W6-BEDROCK-01`)**:
   - **`ICR-W6-BEDROCK-01-NETHERNET-SMOKE`**: `tools/difftest/nethernet_smoke.py:286` still asserts `t_hdr.get("typ") == "JWT"`, whereas `c0cff80`'s BDS `1.26.66.1`-aligned signaling emits `{"alg": "ES384", "x5u": "..."}` without `"typ"` (`jwt_es384_signature_valid=true` and `detached_jws_matches_sdp_fingerprint=true` passed `50/50`). Fixing this unblocks both `nethernet_smoke.py` and `bedrock_stats.py` Suite 3 (`1,050/1,100` → `1,100/1,100`).
   - **`ICR-W6-BEDROCK-01-COOLDOWN-VER`**: `tools/difftest/bedrock_cooldown_fixture.py:27` hardcodes `BOSS_PACK_VERSION = '2.2.0'`, while the active `livingworld_bedrock_boss_cooldown.mcpack` archive is `2.3.0`.
3. **`docs/ARCHITECTURE.md` path drift (`W6-VER-INDEP-01`)**:
   - `tools/gen_registries.py` is referenced 5 times (lines 76, 97, 179, 195, 208) instead of `tools/codegen/gen_registries.py`.
   - `steel_bridge.dll` is listed in the `src/native/` tree box (line 75, referenced line 96) though intentionally untracked and loaded optionally at runtime.
4. **Live Oracle Fuzzer Divergences (`W6-FUZZ-01` & `W6-FUZZ-02`)**:
   - After `W6-FUZZ-01` fixed superflat `spawn_y` alignment, Shard 1 surfaced 4 minimized functional divergences (`regression_fuzz_w6_shard1_*_min.json`: `CB BlockUpdate` resync on `UseItemOn`, `container_open` window/block-state mismatch, `xp_level` `ref=0` vs `cand=1`, and ambient superflat random-tick grass spread at `y=-62`).
5. **`abandoned_camp` Worldgen Follow-Up (`W6-WG-VERIFY-01`)**:
   - Proposed follow-up WP `WP-WG-ABANDONED-CAMP-FALLBACK` (~180-line pure-Goose single-chunk procedural placement in `src/world/terrain/structures_overworld.goose`) and deferred architectural ICR `ICR-WG-JIGSAW-AND-LOOT-SEEDING`.
