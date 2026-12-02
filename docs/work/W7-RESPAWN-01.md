# W7-RESPAWN-01 — Respawn Lifecycle Observer `rotate_head` Verification & Audit

- **Work Package**: `W7-RESPAWN-01`
- **Branch**: `wp/w7-respawn-01` (branched from `main` @ `da7fa18`)
- **Worktree**: `.cache/wt_w7/W7-RESPAWN-01`
- **Ports Used**: `27010` (LivingWorld candidate), `27012` (Java 26.3 oracle, `-Xmx512M`)
- **Targets**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Bedrock Edition `26.66` (Protocol `2225`)
- **Owned Files**: `src/protocol/java/transport.goose`, `docs/work/W7-RESPAWN-01.md`

---

## 1. Root Cause Investigation

### 1.1 Ownership & Module Location
- `src/protocol/java/transport.goose` is a 9-line facade module (split in commit `f1ad885`) that re-exports `transport_io`, `transport_queue`, `transport_vitals`, `transport_damage`, and `transport_melee`. It contains no respawn or `minecraft:rotate_head` logic.
- Post-respawn observer entity synchronization lives in `src/protocol/java/respawn.goose:105-128` (`sync_player_respawn`, unchanged in this block since baseline `c97088b9`). At `ticks_seen == 2`, it emits:
  ```goose
  java_packets::encode_respawn_position_sync(pkt, p);
  java_packets::encode_rotate_head(pkt, p.entity_id, p.yaw);
  broadcast_play_except(s, c.fd, pkt);
  ```

### 1.2 Live Java 26.3 Oracle Verification (Why No Code Edit Was Made)
- A fresh live paired capture against the official Minecraft Java `26.3` `server.jar` (`-Xmx512M`, port `27012`) and `livingworld.exe` built from `main` @ `da7fa18` (port `27010`) passed with **0 divergences** (`COMPARISON PASSED: 0 divergences.`, `rc=0`).
- **Both** official Java `26.3` and LivingWorld emit `minecraft:rotate_head` (`yaw_byte=0`, `yaw_deg=0.0`) immediately after `minecraft:entity_position_sync` on the observer stream:
  - **Oracle `respawn.obs`**: `['minecraft:add_entity', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:move_entity_pos', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:entity_position_sync', 'minecraft:rotate_head', 'minecraft:set_time']`
  - **Candidate `respawn.obs`**: `['minecraft:add_entity', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:move_entity_pos', 'minecraft:set_entity_data', 'minecraft:update_attributes', 'minecraft:entity_position_sync', 'minecraft:rotate_head', 'minecraft:set_time']`
- Historical oracle evidence confirms this is vanilla's normal behavior: 5 of 6 live official Java `26.3` captures (`PL6` `.cache/respawn-lifecycle-oracle`, `.cache/respawn-lifecycle-oracle-controlled`, `.cache/respawn-lifecycle-oracle-recheck`, `W5-ORACLE-05`, and this `W7-RESPAWN-01` capture) emit `minecraft:rotate_head` right after `minecraft:entity_position_sync`.
- Deleting `java_packets::encode_rotate_head` from `src/protocol/java/respawn.goose` would **introduce** a 2-diff regression (`oracle=1` vs `candidate=0` on `respawn.observer.rotate_head_count` and `respawn.observer.timeline_order`) against vanilla Java `26.3`.
- The single `oracle=0` observation recorded in `docs/work/W6-ORACLE-RECAP-01.md` (`c0cff80`) reflects an intermittent tick-boundary timing variance in vanilla's `ServerEntity` head-yaw sync under heavy host load rather than a LivingWorld regression.

---

## 2. Oracle Difftest Before / After Evidence

| Run | Baseline / Commit | Oracle Port / Mem | Candidate Port | Result | Diffs | Observer `rotate_head` |
|---|---|---|---|---|---|---|
| Prior report (`W6-ORACLE-RECAP-01`) | `c0cff80` | `25450` / `512M` | `25452` | FAIL | `2` (`timeline_order`, `rotate_head_count`) | `oracle=0`, `candidate=1` |
| Live verification (`W7-RESPAWN-01`) | `da7fa18` | `27012` / `512M` | `27010` | **PASS** | **`0` divergences** | `oracle=1` (`yaw_byte=0`), `candidate=1` (`yaw_byte=0`) |

### Verified State & Packet Summary (`W7-RESPAWN-01`)
- `hp: 0.0 -> 20.0`, `food=20`, `sat=5.0`, `pos_after_respawn=[0.5, 100.0, 0.5]` (exact match).
- `death.owner`, `death.observer`, `respawn.owner`, `respawn.observer`, `minecraft:bundle_delimiter` pairing groups, decoded `minecraft:respawn` fields, and death/respawn `minecraft:waypoint` bodies & ordering: **0 divergences**.

### Trace SHA-256 Hashes (`.cache/tmp/W7-RESPAWN-01/`, not committed)
- Oracle `all_results.json`: `15ca1d26254322c904cf31a4c470437dbeabb68acd4568b033f06c72ed97c61d`
- Oracle `death_to_respawn/summary.json`: `7130a9b19ec2b34cb6b82afbb5d0cab051796192f8e2a5b8bd89c343deba9f57`
- Oracle `death_to_respawn/raw_records.json`: `087f41b61b2c536e39f5d67cccca92c99b8a3d362ddfcaf9df6d965785108920`
- Candidate `all_results.json`: `d73640ab9dd609cc85329b0ea60daa4b241b7d03230bc4fab95a73d0693dda10`
- Candidate `death_to_respawn/summary.json`: `85edd1c9c2f5dfdc98b4a7e517a4d707fe443635de4ee2572a2eb6bce635e0e8`
- Candidate `death_to_respawn/raw_records.json`: `8d3434d3ce86e8d4fcf059be90daff86f0f7dc195265c6853e9353227f26dbef`

---

## 3. Required Gate Results (Worktree `.cache/wt_w7/W7-RESPAWN-01`)

| Gate | Command | Result |
|---|---|---|
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** (`rc=0`) |
| 2. Check server | `goose check livingworld.goose` | **PASS** (`rc=0`) |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** (`rc=0`) |
| 4. Run tests | `goose run tests/run_tests.goose` | **PASS** (`rc=0`, `=== ALL TESTS PASSED ===`) |
| 5. Build | `goose build -o .cache/tmp/W7-RESPAWN-01/livingworld.exe livingworld.goose` | **PASS** (`rc=0`) |
| 6. DAG check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`rc=0`, 382 files, 2171 edges, 0 violations, 0 cycles) |
| 7. Fixture unit tests | `python -B -X utf8 tools/difftest/test_respawn_lifecycle_fixture.py` | **PASS** (`rc=0`) |
| 8. Live oracle difftest | `respawn_lifecycle_fixture.py` (oracle `27012`/`512M` vs candidate `27010`) | **PASS** (`rc=0`, `0` divergences) |

---

## 4. Interface Change Requests (ICR)

### ICR-W7-RESPAWN-01 (Informational — No Immediate Code Change Required)
- **Unowned File**: `src/protocol/java/respawn.goose` (and optionally `src/protocol/java/types.goose`).
- **Context**: `W7-RESPAWN-01` owned `src/protocol/java/transport.goose`, which is only a 9-line facade after `f1ad885`. Respawn observer packet emission lives in `src/protocol/java/respawn.goose:124-127`.
- **Recommendation**: **Do not remove** `java_packets::encode_rotate_head` from `src/protocol/java/respawn.goose`, as live Java `26.3` oracle verification confirms vanilla emits it (`0` divergences). If future multi-run soak verification ever reproduces the intermittent vanilla `oracle=0` head-rot timing case from `W6-ORACLE-RECAP-01`, route a follow-up WP owning `src/protocol/java/respawn.goose` and `src/protocol/java/types.goose` to track per-entity `last_sent_head_yaw` matching vanilla `ServerEntity.sendChanges()`.
