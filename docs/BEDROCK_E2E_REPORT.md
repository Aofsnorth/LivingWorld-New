# Bedrock 26.66 (Protocol 2225) & Cross-Edition E2E Verification Report

- **Date (UTC):** `2026-12-01T17:04:49Z`
- **Baseline Commit:** `c0cff80` (`c0cff8088a8de8d2cf29adeeb64f754bc8a4d894`)
- **Work Package:** `W6-BEDROCK-01` (branch `wp/w6-bedrock-01`)
- **Tested Binary:** `livingworld.exe` (`5,925,888` bytes, mtime `2026-12-02 00:03:43`, SHA-256 `fbc1ef6de5c23206a59a3551e3ddfce15d4e7c9833985aa1bf7329ac31615e20`)
- **Exclusive Port Range:** `25300-25399`
- **Overall Result:** **4 / 7 scripts PASS, 3 / 7 scripts FAIL (2 stale test-harness assertions on `c0cff80`; 0 server regressions detected)**

## Suite Matrix (`c0cff80`)

| # | Script | Ports | Result | Exit Code | Key Checks & Counts |
| --- | --- | --- | --- | ---: | --- |
| 1 | `tools/difftest/bedrock_stats.py` | `25300` (Bedrock), `25301` (Java) | **FAIL** *(harness drift)* | `1` | **`1,050 / 1,100` (`95.455%`)**, Wilson 95% CI `[94.057%, 96.535%]`, `16.78s`. Suites 1/2/4/5 `950/950` (`100%`); Suite 3 `100/150` (`POST /v1/join` `0/50` due to stale `typ == "JWT"` check in `nethernet_smoke.py:286`; ES384 + detached JWS valid `50/50`). |
| 2 | `tools/difftest/bedrock_version_fixture.py` | `25315` (Bedrock) | **PASS** | `0` | **`5 / 5` cases** (`newerLogin`, `olderLogin`, `shortSettings`, `longSettings`, `validLogin` with `spawned=true`, `offers_after_duplicate=1`). *(Initial concurrent run on `25310` hit a transient timeout on `shortSettings`; standalone rerun on `25315` passed `5/5` in `5.26s`.)* |
| 3 | `tools/difftest/bedrock_pack_lifecycle.py` | `25320` (Bedrock) | **PASS** | `0` | **`5 / 5` assertions** (`bytes=180551`, SHA-256 `87d0625ba6c897c60d3c2dfccfa6ea4d07123711f474e133894782df0fa08d87`, `cancelled=true`, `reconnect_isolated=true`, `out_of_order=true`, `duplicate_did_not_finish=true`, `spawned=true`). |
| 4 | `tools/difftest/bedrock_hud_quarantine.py` | `25330` (default), `25335` (`--explicit`) | **PASS** | `0` | **`2 / 2` modes** (`pack_offers=0`, `java_pack_offers=0`, `attack_hud_packets=0`, `stale_request_rejected=true`, normal chat before/after attack preserved). |
| 5 | `tools/difftest/bedrock_cooldown_fixture.py --boss` | `25340` (Bedrock), `25341` (Java) | **FAIL** *(harness drift)* | `1` | `AssertionError` at `bedrock_cooldown_fixture.py:86`: fixture hardcodes `BOSS_PACK_VERSION = '2.2.0'` (line 27) while active `livingworld_bedrock_boss_cooldown.mcpack` is `v2.3.0` (`[2, 3, 0]`). |
| 6 | `tools/difftest/nethernet_smoke.py` | `25350` (Bedrock TCP/UDP) | **FAIL** *(harness drift)* | `1` | **`3 / 4` checks PASS** (`get_v1_join` `200` proto `2225`, `tls_clienthello_fast_reject` `9.94ms < 100ms`, `udp_stun_binding` `0x0101` MI+FP valid); `post_v1_join_sdp_identity` failed solely on `t_hdr.get("typ") == "JWT"` (`jwt_es384_signature_valid=true`, `detached_jws_matches_sdp_fingerprint=true`). |
| 7 | `tools/difftest/crossplay_e2e_fixture.py` | `25360` (Java), `25361` (Bedrock) | **PASS** | `0` | **`5 / 5` steps (`all_passed=true`)** in `24.01s`. Sync probe latency dropped to `0.156s` (Run 1) / `0.140s` (Run 2) vs `4.531s` / `4.359s` on `5cfecc3` (`ICR-CROSSPLAY-SKINBRIDGE-01` resolved). |

## 1. Pure-Goose NetherNet Signaling & STUN Smoke (`nethernet_smoke.py`)

**Isolated Port:** `127.0.0.1:25350` (`--no-tui`, temporary `superflat` config, `persistence: false`)  
**Result:** `ok: false` (`3 / 4` checks PASS, exit code `1`)

| Check | Status | Observed Details |
| --- | --- | --- |
| `GET /v1/join` | **PASS** | HTTP `200`, `application/json`, `protocol: 2225`, `version: "1.26.66"`, `name: "NetherNetSmoke"`, `maxPlayers: 4`, `onlineAuth: false`, `selfSignedAuth: true` |
| TLS ClientHello fast-reject | **PASS** | Rejected via `eof` in `9.94 ms` (threshold `< 100.0 ms`) |
| `POST /v1/join/{networkId}` SDP + RFC 8827 Identity | **FAIL** *(stale check)* | HTTP `200`, `application/sdp`; `jwt_header: {"alg": "ES384", "x5u": "..."}` (`typ` omitted per BDS `1.26.66.1` `a=identity idp.domain=self` format, `jwt_iss: null`, `jwt_crv: "P-384"`); **`jwt_es384_signature_valid: true`**, **`detached_jws_matches_sdp_fingerprint: true`**; `ice_ufrag: lwgo`, host candidate `127.0.0.1:25350` |
| UDP STUN Binding (`0x0001` -> `0x0101`) | **PASS** | `magic_cookie_ok: true`, `tx_id_match: true`, `xor_mapped_address: 127.0.0.1:50924` (matched local port), `message_integrity_ok: true`, `fingerprint_ok: true` |

## 2. Live Simultaneous Cross-Edition E2E (`crossplay_e2e_fixture.py`)

**Isolated Ports:** Java TCP `127.0.0.1:25360`, Bedrock UDP `127.0.0.1:25361`  
**Result:** `all_passed: true` (**`5 / 5` PASS**, exit code `0`, wall time `24.01s`)

| Step | Scenario | Status | Observed Details |
| --- | --- | --- | --- |
| 1 | Simultaneous Login (Java `26.3`/`777` + Bedrock `1.26.66`/`2225`) | **PASS** | Java `eid=100` (`state=play`, `chunks=169`), Bedrock `rid=101` (`spawned=true`, `chunks=169`, MOTD `2225`/`1.26.66`), `sync_probe_latency_sec: 0.156s`, zero disconnects |
| 2 | Movement & Mutual Visibility | **PASS** | Java saw Bedrock `AddEntity(101, type=159)` + 3 `EntityPositionSync` updates to `[2.5, 62.38, 7.5]`; Bedrock saw Java `AddPlayer(100, "JavaE2E")` + 3 `MovePlayer` updates to `[6.5, 65.62, 4.5]` (exact `±1.62` eye/feet conversion) |
| 3 | Bidirectional Block Place & Break | **PASS** | Java place `(5,64,4)` -> Java `14` / Bedrock `6797`; Bedrock break `(5,64,4)` -> Java `0` / Bedrock `18894`; Bedrock place `(6,64,4)` -> Java `14` / Bedrock `6797`; Java break `(6,64,4)` -> Java `0` / Bedrock `18894` |
| 4 | Chest & Furnace Containers | **PASS** | Chest `(4,64,5)`: Java `wid=1, type=2, slots=63`, Bedrock `wid=1, type=0, slots=27` + close ACK; Furnace `(5,64,5)`: Java `wid=2, type=14, slots=39`, Bedrock `wid=2, type=2, slots=3`, `ContainerSetData` keys `0/1/2` + close ACK |
| 5 | Graceful Stop & Persistence Reload | **PASS** | Run 1 exited `0` (`saved_chunks_logged=true`), wrote `r.0.0.lwr`, `containers.lwc1`, `level.json`, and 2 `playerdata/*.json` files; Run 2 reconnected both bots (`reconnect_sync_probe_latency_sec: 0.140s`), verified all 4 blocks persisted, and reopened chest & furnace on both editions |

## 3. Open Harness Follow-Ups (Outside `W6-BEDROCK-01` Owned Paths)

1. **`ICR-W6-BEDROCK-01-NETHERNET-SMOKE`**: Update `tools/difftest/nethernet_smoke.py:286` to accept BDS `1.26.66.1` `{"alg": "ES384", "x5u": "..."}` JWS headers without requiring `t_hdr.get("typ") == "JWT"` (fixes both `nethernet_smoke.py` and `bedrock_stats.py` Suite 3).
2. **`ICR-W6-BEDROCK-01-COOLDOWN-VER`**: Update `BOSS_PACK_VERSION` in `tools/difftest/bedrock_cooldown_fixture.py:27` from `'2.2.0'` to `'2.3.0'` (or read the version dynamically from the archive's `manifest.json`) to match the active `v2.3.0` BossEvent cooldown pack.
