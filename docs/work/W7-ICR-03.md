# W7-ICR-03 — Extra Observer `minecraft:rotate_head` During Post-Respawn Sync (ICR)

## 1. Execution Metadata

- **Work Package**: `W7-ICR-03`
- **Baseline Commit**: `da7fa18` (`main`)
- **Branch**: `wp/w7-icr-03`
- **Worktree**: `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-03`
- **Owned Paths**: `src/protocol/java/transport.goose`, `docs/work/W7-ICR-03.md`
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Port Allocation**: `26205` (isolated range `26200-26299`)
- **Status**: **Blocked on unowned file — Interface Change Request (ICR) filed below**

## 2. Baseline Reproduction (`respawn_lifecycle_fixture.py --compare`)

Built `livingworld.exe` from baseline `da7fa18` (`6,379,520` bytes) using isolated `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-03\goose_home` and ran:

```bash
python -B -X utf8 tools/difftest/respawn_lifecycle_fixture.py --binary D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-03\livingworld.exe --port 26205 --out-dir D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-03\candidate-before
python -B -X utf8 tools/difftest/respawn_lifecycle_fixture.py --compare D:\LivingWorld-New\.cache\tmp\lw\W6-ORACLE-RECAP-01\respawn_lifecycle_fixture-oracle D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-03\candidate-before
```

Result: **FAIL (`rc=1`, `2` diffs)**:

1. **`respawn.observer.timeline_order`**:
   - Oracle: `["minecraft:add_entity", "minecraft:set_entity_data", "minecraft:update_attributes", "minecraft:move_entity_pos", "minecraft:set_entity_data", "minecraft:update_attributes", "minecraft:entity_position_sync", "minecraft:set_time"]`
   - Candidate: `["minecraft:add_entity", "minecraft:set_entity_data", "minecraft:update_attributes", "minecraft:move_entity_pos", "minecraft:set_entity_data", "minecraft:update_attributes", "minecraft:entity_position_sync", "minecraft:rotate_head", "minecraft:set_time"]`
2. **`respawn.observer.rotate_head_count`**: `oracle=0`, `candidate=1` (decoded candidate packet: `{"entity_id": 100, "yaw_byte": 0, "yaw_deg": 0.0}`).

### Trace Hashes (SHA-256)
- Candidate `all_results.json`: `d73640ab9dd609cc85329b0ea60daa4b241b7d03230bc4fab95a73d0693dda10`
- Candidate `death_to_respawn/summary.json`: `85edd1c9c2f5dfdc98b4a7e517a4d707fe443635de4ee2572a2eb6bce635e0e8`
- Candidate `death_to_respawn/raw_records.json`: `113bacc5c4486997a6b5e02ef4bae2b372ed83d193c4f6b6c6f04fc834482eaf`
- Oracle (`W6-ORACLE-RECAP-01`) `death_to_respawn/summary.json`: `9918e718c63b84b7cbbd61958d931258228e733c70753cab7bc7a21bcfa2115e`

## 3. Root Cause Analysis

- `src/protocol/java/transport.goose` is an 8-line re-export facade (`transport_io`, `transport_queue`, `transport_vitals`, `transport_damage`, `transport_melee`). Neither `transport.goose` nor any `transport_*.goose` submodule emits `minecraft:rotate_head` or `minecraft:entity_position_sync`.
- Across all 29 files in `src/protocol/java/`, the extra post-respawn observer `minecraft:rotate_head` is emitted unconditionally in **`src/protocol/java/respawn.goose`** inside `sync_player_respawn` at **lines 124-128** (specifically **line 126**):

```goose
    } else if ticks_seen == 2 {
        java_packets::encode_respawn_position_sync(pkt, p);
        java_packets::encode_rotate_head(pkt, p.entity_id, p.yaw);
        broadcast_play_except(s, c.fd, pkt);
        return;
```

- On vanilla Java `26.3`, when the respawned player head yaw has not changed from the `0.0` yaw sent in `minecraft:add_entity` (`yaw_byte == 0`), `ServerEntity.sendChanges()` emits `minecraft:entity_position_sync` without a redundant `minecraft:rotate_head`.
- Because `src/protocol/java/respawn.goose` is outside `W7-ICR-03` owned paths, it was **not** modified.

## 4. Interface Change Request (ICR)

- **Target File (Unowned)**: `src/protocol/java/respawn.goose`
- **Target Function & Lines**: `sync_player_respawn`, lines `124-128` (remove line `126`)
- **Impact on Existing Tests**: `tests/test_area01_java_protocol.goose:1407-1435` runs `sync_player_respawn` for 2 ticks and asserts only `CB_PLAY_PLAYER_INFO_ADD` and `bundle_count == 2`; no unit test expects `rotate_head` on `ticks_seen == 2`.
- **Expected Effect**: Closes both diffs (`2 -> 0`) in `tools/difftest/respawn_lifecycle_fixture.py --compare`.

### Exact Patch Needed

```diff
--- a/src/protocol/java/respawn.goose
+++ b/src/protocol/java/respawn.goose
@@ -123,7 +123,6 @@ fn sync_player_respawn(s: Server&, c: JavaConn&, pmgr: player::Manager&, mobs: m
         java_packets::encode_set_experience(pkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
     } else if ticks_seen == 2 {
         java_packets::encode_respawn_position_sync(pkt, p);
-        java_packets::encode_rotate_head(pkt, p.entity_id, p.yaw);
         broadcast_play_except(s, c.fd, pkt);
         return;
     } else if ticks_seen >= 4 {
```

*(Note: If future fixtures respawn a player with a non-zero initial head yaw delta vs. `add_entity`, gate `encode_rotate_head` on a non-zero quantized yaw byte delta rather than emitting it unconditionally.)*

## 5. Verification Gates (`da7fa18`, 0 errors, 0 warnings)

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (`rc=0`) |
| Check main | `goose check livingworld.goose` | **PASS** (`rc=0`) |
| Check tests | `goose check tests/run_tests.goose` | **PASS** (`rc=0`) |
| Test suite | `goose run tests/run_tests.goose` | **PASS** (`rc=0`, `=== ALL TESTS PASSED ===`) |
| Build | `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-03\livingworld.exe livingworld.goose` | **PASS** (`rc=0`, `6,379,520` bytes) |
| DAG check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`rc=0`, 382 files, 2171 edges, 0 violations) |
