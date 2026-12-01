# W6-FUZZ-02 — Live Oracle Differential Fuzzing Shard 2 (`--seed 12000`)

- **Baseline:** `main @ c0cff80`
- **Branch:** `wp/w6-fuzz-02`
- **Date (UTC):** `2026-12-01T17:41:29Z`
- **Dedicated Port Range:** `25100-25199` (LivingWorld Java `25100`, Bedrock UDP `25101`, Vanilla 26.3 Oracle `25110`)
- **Isolated `GOOSE_HOME`:** `D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\goose_home`
- **Candidate Binary:** `D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\livingworld.exe` (`5,924,864` B, SHA-256 `7d07e7308c6cfb60b8884c1d4153d5d7ad5ebf6f6c55537f415a425cba7b58dc`)
- **Oracle Reference:** `D:\LivingWorld-New\.cache\mc-26.3\server.jar` (`62,294,556` B, Java `26.3` / Protocol `777`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`, `--oracle-memory 512M`)
- **Master Seed:** `12000` (`15` scenarios × `5,000` ticks = `75,000` ticks; `200` actions/scenario = `3,000` total actions)

## 1. Exact Commands Executed

### Build (Isolated `GOOSE_HOME`, Scratch Binary)
```cmd
set GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\goose_home&& goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\livingworld.exe livingworld.goose
```

### Live Oracle Differential Fuzzing (`--use-oracle --shrink --oracle-memory 512M`)
```cmd
python -X utf8 tools/difftest/fuzzer.py --scenarios 15 --ticks 5000 --seed 12000 --use-oracle --shrink --oracle-memory 512M --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --lw-port 25100 --bedrock-port 25101 --vanilla-port 25110 --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\livingworld.exe --out-dir D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\oracle_regressions --report D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\fuzz_shard2_oracle_report.md > D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\fuzzer_stdout.json 2> D:\LivingWorld-New\.cache\tmp\lw\W6-FUZZ-02\fuzzer_stderr.log
```

## 2. Quantitative Results & Stability

| Metric | Value |
| --- | ---: |
| Scenarios Executed | `15` (`fuzz_sc0000`–`fuzz_sc0014`) |
| Scenarios Passed | `0` |
| Scenarios Failed / Divergent | `15` (`100%`) |
| LivingWorld Crashes / Disconnects / Invariant Violations | `0` |
| Vanilla Oracle JVM OOMs / Crashes (`512M` heap) | `0` (`stderr` empty) |
| Ticks Completed | `75,000` (`15 × 5,000`) |
| Total Actions Executed | `3,000` (`200` / scenario) |
| Action Categories Covered | `9 / 9` (`container`: 510, `movement`: 480, `chat_commands`: 406, `block_break_place`: 366, `entity_interaction`: 353, `sprint_sneak`: 342, `hotbar_switch`: 188, `item_use`: 180, `jump`: 175) |
| Minimized Regressions Produced (scratch) | `15` (`12` shrunk `200 -> 1` step; `3` shrunk `200 -> 2..8` steps) |
| Elapsed Wall Time | `704.75s` (~`45.6s`/scenario steady-state after JVM boot) |

### Run Artifact SHA-256 Hashes (Scratch Only — Not Committed)
- `fuzzer_stdout.json`: `534f48292afd9a04576c3a03f9d08c0ae7c616212e95e3f381bf8d7369e055aa`
- `fuzz_shard2_oracle_report.md`: `de48662e1c31cc081ba0f18432427c3b28b044d35e133e870241577520a87b58`

## 3. Per-Scenario Divergence Classification & Trace SHA-256 Hashes

All 15 scenarios produced zero unclassified or protocol/crash issues (`other = 0` across all 15 full 200-step runs).

| Scenario | Seed | Steps (`Orig -> Min`) | Shrink Evals | Minimized Trigger | Minimized Divergence | Full-Run Issue Counts (`y=-61` / `y=62..66` / `open_windows`) | Minimized Root-Cause Class | Minimized Trace SHA-256 |
| --- | ---: | ---: | ---: | --- | --- | :---: | --- | --- |
| `fuzz_sc0000` | `165202609` | `200 -> 1` | `12` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->6884`, `block[3,65,3]: null->0`, `open_windows: []->[w1,t14]` | `0 / 1 / 1` | **Class A** | `7f895ec153326dcc0b6b43b2d5d874905d73d0865d0ea5819756a7ac9b79d6c9` |
| `fuzz_sc0001` | `1912365483` | `200 -> 1` | `14` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `1 / 5 / 1` | **Class A** | `4e2e6836ff1fa3ceae440f364df9a41221f1e6671eb1c0ce95d5971ae5e14059` |
| `fuzz_sc0002` | `1654985782` | `200 -> 1` | `10` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `1 / 4 / 1` | **Class A** | `c91a3994c98dbca8a77eb69b42d2f20b2f4299b6254ea6e123a2a498bb51d57a` |
| `fuzz_sc0003` | `1128777159` | `200 -> 1` | `10` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->6884`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t14]` | `2 / 3 / 1` | **Class A** | `ef191aa8a231e4c7bce1dfd781b128ba26a98176757dda2d06af8ca486cf6e79` |
| `fuzz_sc0004` | `2189135633` | `200 -> 1` | `13` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->6884`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t14]` | `2 / 9 / 1` | **Class A** | `492f52025ba3e034674e66646fd132bd46408ac094fe0b8f0eab87d1fe3e0646` |
| `fuzz_sc0005` | `1150925724` | `200 -> 1` | `10` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->6884`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t14]` | `1 / 4 / 1` | **Class A** | `06a7b1ea8e408db755209f7fa765d46d41821b98dc07983dbc8fc514bc86cd1c` |
| `fuzz_sc0006` | `3988670395` | `200 -> 1` | `10` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `2 / 6 / 1` | **Class A** | `fb666e90ea175435f87d2ae27095dfeaa0b8e5a533d971bdde11a03233e971ba` |
| `fuzz_sc0007` | `4282410765` | `200 -> 7` | `33` | `sneak`, `move`, `summon zombie`, `interact_entity`, `sprint`, `place (0,63,2)`, `setblock 3 64 3 chest` | `block[-40,-61,39]: ref=9, cand=null` | `5 / 6 / 1` | **Class B** | `7b64e6349d6a9adb834bf9c1a9b6f30fe7774120a694f51ac62691ea77f35330` |
| `fuzz_sc0008` | `817600288` | `200 -> 1` | `14` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `0 / 8 / 1` | **Class A** | `6dccbeafc40e415dd32d7ec71924022f84624f7e9b2b089f7a209ee36e0d6084` |
| `fuzz_sc0009` | `3239756201` | `200 -> 1` | `13` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `5 / 2 / 1` | **Class A** | `13726a5bab353b16934ed0963452ee92da867e42777e91b61b03b3afb307d86e` |
| `fuzz_sc0010` | `2837559042` | `200 -> 8` | `36` | `use_item`, `jump`, `slot 8`, `summon zombie`, `attack`, `move`, `sneak`, `place (2,63,1)` | `block[55,-61,-70]: ref=9, cand=null` | `4 / 6 / 1` | **Class B** | `083b25b65e30a66f3b49156d66c93f5d02f603a16d111de7ab58274e8c967bab` |
| `fuzz_sc0011` | `217404035` | `200 -> 1` | `14` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `3 / 6 / 1` | **Class A** | `fe0f1a90cfbecb349345d1be5d9bf9e9c43c091ebfb3eb94b4e81da6329ee59d` |
| `fuzz_sc0012` | `3405652999` | `200 -> 1` | `11` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->5544`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t2]` | `2 / 2 / 1` | **Class A** | `116581177624fcf0fde961027b034de110c879fb6a6fdc8a3dece2b7a00d06c5` |
| `fuzz_sc0013` | `2653430978` | `200 -> 1` | `14` | `container_open (3,64,3) face=1` | `block[3,64,3]: null->6884`, `block[3,65,3]: null->14`, `open_windows: []->[w1,t14]` | `4 / 7 / 1` | **Class A** | `f9f063ff700515cbd53d284c14171e0c0125e2aef4a7c467049d9d869daac8a4` |
| `fuzz_sc0014` | `1967838662` | `200 -> 2` | `14` | `sprint`, `slot 7` | `block[-43,-61,41]: ref=9, cand=null` | `4 / 7 / 1` | **Class B** | `65d21f9d122ead043c8449a77d0cb28f0955fe77d39137244f3395b3e7a218fb` |

## 4. Root-Cause Classification Summary

Every divergence observed in Shard 2 (`c0cff80`) falls into three systematic parity classes (zero new crash, disconnect, codec, or entity-corruption classes):

1. **Class A — Superflat Y-Level / Reach Mismatch on `container_open` (`UseItemOn` at `(3,64,3)` face `1`) + Adjacent `BlockUpdate` Emission**
   - **Prevalence:** Minimized trigger in **12 / 15** scenarios (`sc0000`–`sc0006`, `sc0008`, `sc0009`, `sc0011`–`sc0013`, all minimized `200 -> 1` step); `open_windows` mismatch present in **15 / 15** full runs.
   - **Mechanism:** LivingWorld's `minecraft:flat` world spawns players at `y=64`, whereas official Vanilla Java 26.3 spawns superflat players at `y=-60` (surface `y=-61`). Consequently, `container_open` (`UseItemOn`) at `(3,64,3)` is >120 blocks out of reach in Vanilla (silently rejected with `open_windows=[]` and no `BlockUpdate`), whereas in LivingWorld it is within reach, persists the container placed by earlier `/setblock 3 64 3` across scenarios, opens `window_id=1` (`type=2` chest or `type=14` furnace), and broadcasts `BlockUpdate` for both `(3,64,3)` (`5544`/`6884`) and the face-adjacent block `(3,65,3)` (`0` or `14`).
2. **Class B — Ambient Superflat `y=-61` Grass/Grazing `BlockUpdate` in Unfrozen Vanilla Oracle**
   - **Prevalence:** Minimized trigger in **3 / 15** scenarios (`sc0007`, `sc0010`, `sc0014`, minimized `200 -> 7/8/2` steps); present in **13 / 15** full runs (`sc0001`–`sc0007`, `sc0009`–`sc0014`).
   - **Mechanism:** With `--oracle-step 0` (live unfrozen Vanilla clock), Vanilla Java 26.3 broadcasts `BlockUpdate` packets (`state=9`, `minecraft:grass_block[snowy=false]`) at `y=-61` from ambient superflat grass spread / passive mob grazing (e.g., `(-40,-61,39)`, `(55,-61,-70)`, `(-43,-61,41)`). LivingWorld has no superflat terrain or grass/mob ticking at `y=-61`, returning `candidate=null`.
3. **Class C — Full-Run Secondary `y=63..65` `UseItemOn` (`place`) / `PlayerAction` (`dig`) / `/setblock` `BlockUpdate` Emission (Shadowed During Shrinking)**
   - **Prevalence:** Non-container `y=63..65` block updates appeared in **10 / 15** full runs (`sc0001`, `sc0004`–`sc0008`, `sc0010`, `sc0011`, `sc0013`, `sc0014`, e.g. `block[-3,63,3]: null->0`, `block[0,64,-10]: null->15`); `(3..4,64,3)` `/setblock` & container block updates appeared across all **15 / 15** full runs.
   - **Mechanism:** Same root superflat Y-level / reach & `/setblock` broadcast mismatch documented in Wave 5 (`regression_fuzz_use_item_on_out_of_reach.json`, `regression_fuzz_setblock_broadcast.json`), shadowed during `--shrink` whenever `container_open` (1-step Class A) or ambient `y=-61` grass updates (Class B) reproduced earlier in prefix binary search.

## 5. Verification & Operational Notes

- **Memory Throttle Compliance:** Ran strictly 1 Vanilla Java 26.3 oracle JVM with `--oracle-memory 512M` inside port range `25100-25199`; zero OOMs, zero port collisions, zero stderr errors over `704.75s`.
- **Owned-Path Isolation:** Only `docs/work/W6-FUZZ-02.md` is added/modified in git; `livingworld.exe`, `GOOSE_HOME`, minimized regression JSONs, and raw stdout/report files remain strictly under `.cache/tmp/lw/W6-FUZZ-02/`.
