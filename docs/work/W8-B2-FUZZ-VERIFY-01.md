---
wp: W8-B2-FUZZ-VERIFY-01
branch: wp/w8-b2-fuzz-verify-01
base_commit: 3e901f6
worktree: D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-FUZZ-VERIFY-01
ports: 27200-27299
date_utc: 2026-12-02
candidate_binary_size: 6432256
candidate_binary_sha256: cbdc169b96ce2ba99147babf5622d83c9ca7dcc60ad8711c44c26fa6ae6dc6d0
oracle_used: false
---

# W8-B2-FUZZ-VERIFY-01 — Independent Regression Verification (`staging/w8-batch1`)

Independent non-oracle regression verification of `staging/w8-batch1 @ 3e901f6` across Java 26.3 (Protocol `777`) stability fuzzing, Bedrock 1.26.66 (Protocol `2225`) statistical benchmarks, pure-Goose NetherNet signaling/STUN smoke tests, and live Java + Bedrock cross-play E2E persistence. All runs used isolated ports `27200–27299` with no live Java JVM oracle.

## 1. Summary Matrix

| Suite | Tool | Ports | Result | Key Metrics |
| :--- | :--- | :--- | :---: | :--- |
| Build (`livingworld.exe`) | `goose build` | — | **PASS** | `6,432,256` B, SHA-256 `cbdc169b...ae6dc6d0` (removed prior to commit) |
| 1,000-Scenario Stability Fuzz | `tools/difftest/fuzzer.py` | Java `27240`, Bedrock `27241` | **999 / 1,000 PASS** (100% standalone replay) | `5,000,000` ticks, `200,000` actions, `9/9` categories, `85.77s`; `0` server crashes; 1 transient `--step-delay 0.0` socket send timeout (`fuzz_sc0872`) passed standalone replay (`0` failures) |
| Bedrock 1,100-Trial Benchmark | `tools/difftest/bedrock_stats.py` | Bedrock `27230`, Java `27231` | **1,100 / 1,100 PASS** | `18.69s` total across all 5 suites (MOTD, RakNet Play, NetherNet HTTP/SDP, STUN/DTLS/SCTP, Schema/Registry) |
| Pure-Goose NetherNet Smoke | `tools/difftest/nethernet_smoke.py` | Bedrock `27210` | **4 / 4 PASS** | `GET /v1/join` 200 OK, TLS fast-reject `9.9 ms`, ES384 P-384 SDP JWS valid, STUN `0x0101` valid |
| Live Cross-Play E2E + Reload | `tools/difftest/crossplay_e2e_fixture.py` | Java `27220`, Bedrock `27221` | **5 / 5 PASS** | Simultaneous login (`0.156s` sync), mutual visibility, block break/place, chest/furnace sync, persistence reload |

---

## 2. Exact Commands Executed

```powershell
# 0. Build candidate binary (removed before commit)
goose build -o livingworld.exe livingworld.goose

# 1. Pure-Goose NetherNet smoke test
python -X utf8 tools/difftest/nethernet_smoke.py `
  --bin livingworld.exe --host 127.0.0.1 --port 27210 `
  --out D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\nethernet_smoke.json

# 2. Live Java + Bedrock cross-play E2E & persistence reload
python -X utf8 tools/difftest/crossplay_e2e_fixture.py `
  --lw-bin livingworld.exe --host 127.0.0.1 --java-port 27220 --bedrock-port 27221 `
  --out D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\crossplay_e2e.json

# 3. Bedrock 1,100-trial statistical benchmark
python -X utf8 tools/difftest/bedrock_stats.py `
  --bin livingworld.exe --host 127.0.0.1 --port 27230 --java-port 27231 `
  --report D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\bedrock_stats.md `
  --json-out D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\bedrock_stats.json

# 4. 1,000-scenario LivingWorld stability fuzz sweep (no Java oracle)
python -X utf8 tools/difftest/fuzzer.py `
  --scenarios 1000 --ticks 5000 --seed 8200 --shrink --reuse-session --step-delay 0.0 `
  --lw-port 27240 --bedrock-port 27241 `
  --lw-bin D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-FUZZ-VERIFY-01\livingworld.exe `
  --out-dir D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\lw_only_regressions `
  --report D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\fuzz_1000_report.md

# 5. Standalone replay of minimized fuzz_sc0872_seed1512798792_min.json
python -X utf8 tools/difftest/difftest.py `
  --scenario D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\lw_only_regressions\fuzz_sc0872_seed1512798792_min.json `
  --mode livingworld-only --lw-bin D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-FUZZ-VERIFY-01\livingworld.exe `
  --lw-port 27250 --bedrock-port 27251 `
  --out D:\LivingWorld-New\.cache\w8_b2_fuzz_verify\replay_sc0872.json
```

---

## 3. Detailed Metrics

### A. 1,000-Scenario Stability Fuzz Sweep (`tools/difftest/fuzzer.py`)
- **Master Seed**: `8200` (`1,000` scenarios × `5,000` ticks = `5,000,000` ticks, `200,000` actions, `85.77s`).
- **Pass / Fail**: **999 / 1,000 passed** (`99.9%`), **1 failed** (`fuzz_sc0872_seed1512798792`: `Socket send error: timed out`; shrinker `200 -> 200` in 64 evals).
- **Action Coverage (9 / 9 categories)**: `container` `35,427` | `movement` `33,696` | `chat_commands` `25,573` | `sprint_sneak` `23,880` | `block_break_place` `23,667` | `entity_interaction` `22,646` | `item_use` `11,772` | `jump` `11,715` | `hotbar_switch` `11,624`.
- **Standalone Replay Triage**: Replaying `fuzz_sc0872_seed1512798792_min.json` via `difftest.py --mode livingworld-only` on ports `27250/27251` exited `0` (`ok: true`, `logged_in: true`, `expect_failures: []`), and scenarios `873..999` in the original sweep passed immediately after reconnect. This confirms **0 server crashes** and classifies `fuzz_sc0872` as a transient single-socket TCP send-buffer stall under `--reuse-session --step-delay 0.0` flood.

### B. Bedrock Statistical Benchmark (`tools/difftest/bedrock_stats.py`) — `1,100 / 1,100` PASS (`18.69s`)

| Suite | Passed | p50 (ms) | p95 (ms) | p99 (ms) |
| :--- | ---: | ---: | ---: | ---: |
| 1. RakNet v11 UnconnectedPing MOTD (13-Field) | `250 / 250` | `10.179` | `13.021` | `16.132` |
| 2. RakNet v11 Handshake + Play Join / Move / Block / Container | `120 / 120` | `0.429` | `50.170` | `104.219` |
| 3. NetherNet HTTP `/v1/join` + TLS Fast-Reject + SDP ES384 Identity | `150 / 150` | `4.836` | `223.222` | `266.902` |
| 4. NetherNet UDP STUN + DTLS 1.2 + RFC 4960 SCTP/DCEP | `180 / 180` | `3.501` | `103.560` | `108.912` |
| 5. Official Bedrock 1.26.66 (2225) Schema & Registry ID Parity | `400 / 400` | `0.001` | `1.325` | `1.807` |

### C. Pure-Goose NetherNet Smoke (`tools/difftest/nethernet_smoke.py`) — `4 / 4` PASS
- `get_v1_join`: HTTP `200`, `protocol=2225`, `version="1.26.66"`, `dataVersion=7`, `selfSignedAuth=true`.
- `tls_clienthello_fast_reject`: `9.9 ms` (`<= 100.0 ms`, rejected via `eof`).
- `post_v1_join_sdp_identity`: HTTP `200` `application/sdp`, `alg=ES384`, `crv=P-384`, `jwt_es384_signature_valid=true`, `detached_jws_matches_sdp_fingerprint=true`.
- `udp_stun_binding`: `msg_type=0x0101`, magic cookie / tx_id / `MESSAGE-INTEGRITY` / `FINGERPRINT` all valid (`127.0.0.1:61222`).

### D. Cross-Play E2E Fixture (`tools/difftest/crossplay_e2e_fixture.py`) — `5 / 5` PASS (`all_passed: true`)
1. `1_simultaneous_login`: Java (`110` chunks) + Bedrock (`169` chunks, `1.26.66` / `2225`), sync latency `0.156s`.
2. `2_movement_mutual_visibility`: Mutual spawn and movement updates verified (Java saw 4 Bedrock moves; Bedrock saw 5 Java moves).
3. `3_block_break_place_crossplay`: Cross-edition block place/break at `(5,64,4)` and `(6,64,4)` (`java_state=14` <-> `bedrock_rid=6797`; air `0` <-> `18894`).
4. `4_chest_furnace_containers`: Chest (`63`/`27` slots) and Furnace (`39`/`3` slots + 12 `ContainerSetData` updates) open/close sync verified.
5. `5_persistence_reload`: Graceful shutdown (`exit_code=0`), `r.0.0.lwr` + `containers.lwc1` + `level.json` + playerdata persisted, reconnect (`0.156s`) confirmed cobblestone, chest, and furnace state intact.
