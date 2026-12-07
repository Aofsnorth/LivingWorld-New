# VP-QA07: Bedrock E2E, Statistical Parity & BDS 1.26.66.1 Oracle Freshness Audit

## Scope & Rules
- **Agent / WP:** QA07 (`VP-QA07`) — read-only audit of `docs/BEDROCK_E2E_REPORT.md`, `docs/BEDROCK_LOGIN_EVIDENCE.md`, `docs/BEDROCK_STATS_REPORT.md`, `tools/oracle/bds_pool.py`, and `tools/difftest/bedrock_oracle_probe.py`.
- **Owned path:** `docs/work/VP-QA07.md` only. No source files modified; `goose build`, `goose run`, and `server.jar` were **not** executed.
- **Verification run:** `py -X utf8 -m unittest tools/oracle/test_bds_pool.py` — **PASS (`4/4` tests in `0.005s`)**.

---

## 1. Evidence Freshness Summary vs. BDS `1.26.66.1` (Protocol `2225`)

All three Bedrock evidence reports are **stale by 90–98+ waves** relative to `main @ 3fee7e9` (Wave 104I) and all referenced local `.cache/` BDS/schema artifacts are **absent on disk** in the current workspace:

| Artifact | Recorded Date / Commit | Status & Freshness Gap |
| :--- | :--- | :--- |
| `docs/BEDROCK_E2E_REPORT.md` | `2026-12-01` / `c0cff80` (Wave 6) | **Severely stale (`98+` waves behind).** Still reports `4/7 PASS, 3/7 FAIL` (`:9`) from two harness bugs already fixed in code (`nethernet_smoke.py:249`, `bedrock_cooldown_fixture.py:34-43,108-112`). |
| `docs/BEDROCK_STATS_REPORT.md` | `2026-12-02` / `e95f1fc` (Wave 13 `W13-BS09`) | **Stale (`90+` waves behind).** Tested `livingworld.exe` `6,561,280` B (`:4`) prior to Waves 14–104I (incl. DTLS/SCTP/crossplay hardening in Waves 101–104I). Tests LivingWorld self-consistency, **not** BDS `1.26.66.1`. |
| `docs/BEDROCK_LOGIN_EVIDENCE.md` | `2026-11-30` (pre-Wave 5) | **Historical snapshot.** `v1.62.0` citation audit (`:148-151`) and Cereal fallback (`:156-160`) are now resolved in `src/protocol/`, but the authenticated BDS `1.26.66.1` positive-control experiment (`:112-129`) remains unexecuted. |
| Local `.cache/` prerequisites | Checked `2026-12-06` | **Missing on disk:** `.cache/bds-1.26.66.1`, `.cache/bedrock-protocol-docs-1.26.66`, `.cache/bedrock-2225-data`, and `.cache/bds-nethernet-*.json` do not exist in the workspace. |

---

## 2. File-by-File Findings (Exact `file:line` Citations)

### A. `docs/BEDROCK_E2E_REPORT.md`
- **Stale failure summary (`docs/BEDROCK_E2E_REPORT.md:3-9`, `:15-21`):** Reports `4/7 PASS, 3/7 FAIL` on `c0cff80` (`W6-BEDROCK-01`), flagging `bedrock_stats.py` (`1,050/1,100`), `nethernet_smoke.py` (`3/4`), and `bedrock_cooldown_fixture.py --boss` as failing due to two harness ICRs (`:47-48`).
- **ICRs already fixed in scripts without updating the report:**
  - `ICR-W6-BEDROCK-01-NETHERNET-SMOKE` (`:47`): `tools/difftest/nethernet_smoke.py:249` no longer enforces `t_hdr.get("typ") == "JWT"`.
  - `ICR-W6-BEDROCK-01-COOLDOWN-VER` (`:48`): `tools/difftest/bedrock_cooldown_fixture.py:34-43,108-112` now resolves `BOSS_PACK_VERSION` dynamically instead of hardcoding `'2.2.0'`.
- **Historical binary & protocol drift (`docs/BEDROCK_E2E_REPORT.md:6`, `:36-43`):** Tested `5,925,888`-byte binary (`c0cff80`); Wave 104I (`37be18d`) is `8,333,312` bytes with major Bedrock/NetherNet/crossplay changes not re-recorded here.

### B. `docs/BEDROCK_STATS_REPORT.md`
- **Stale Wave 13 snapshot (`docs/BEDROCK_STATS_REPORT.md:3-4`):** Generated `2026-12-02T20:23:06Z` against `../../tmp/W13-BS09/livingworld.exe` (`e95f1fc`), predating Waves 14–104I.
- **Not a BDS oracle comparison (`docs/BEDROCK_STATS_REPORT.md:27-33`):** All `1,100` trials (`100.000%`, Wilson 95% CI `[99.652%, 100.000%]`) validate LivingWorld against local Python probes and cached JSON/NBT schemas — **zero** trials compare against a live BDS `1.26.66.1` server.
- **Unreproducible on current disk (`docs/BEDROCK_STATS_REPORT.md:33`):** Suite 5 (`400` trials) depends on `.cache/bedrock-protocol-docs-1.26.66/json/MinecraftPacketIds.json` and `.cache/bedrock-2225-data/{block_states,vanilla_items}.nbt`, both absent from `.cache/`.
- **NetherNet gameplay gap (`docs/BEDROCK_STATS_REPORT.md:30,32`):** Suite 2 (`120` gameplay trials) runs over **RakNet v11**, while Suite 4 (`180` NetherNet trials) terminates at `DCEP OPEN ReliableDataChannel -> ACK` and never runs Bedrock Play packets over NetherNet.

### C. `docs/BEDROCK_LOGIN_EVIDENCE.md`
- **BDS `1.26.66.1` auth blocker accurately documented (`docs/BEDROCK_LOGIN_EVIDENCE.md:27-58`):** Confirms BDS `1.26.66.1` (build `53696234`, `r/26_u6`) is NetherNet-only and rejects all 6 unauthenticated/synthetic `Login (0x01)` attempts with `PacketViolationWarning (156): Connection Request invalid. readNoHeader failed! packetId: 1`.
- **Saved raw probe artifacts missing (`docs/BEDROCK_LOGIN_EVIDENCE.md:34-48`):** `.cache/bds-nethernet-{probe,http-raw,signed,placeholder,offline-claims}.json` and `.cache/bds-nethernet-gameplay.log` are absent from `.cache/`.
- **Resolved items still listed as open (`docs/BEDROCK_LOGIN_EVIDENCE.md:148-154`):** All `9` `gophertunnel v1.62.0` citation errors in `src/protocol/bedrock*` are now resolved (`0` matches in `src/protocol/**/*.goose`); the pre-Cereal fallback (`:156-160`) was already removed (`:167-177`).
- **Pending positive control (`docs/BEDROCK_LOGIN_EVIDENCE.md:112-129`):** Authenticated licensed retail `26.66` / pinned `gophertunnel v1.63.0` (`8c30047d...`) BDS capture has still never been executed.

### D. `tools/oracle/bds_pool.py`
- **Unit tests pass (`4/4`):** `tools/oracle/test_bds_pool.py` passes cleanly (`0.005s`).
- **Non-dry-run mode is a static blocker stub (`tools/oracle/bds_pool.py:185-254`):** `record_bds_scenario` never launches BDS, never calls `render_bds_server_properties` (`:86-113`), and accepts no authenticated capture/token input — any non-`--dry-run` call unconditionally returns `status: "blocked_auth_required"` (`:236-250`) and exits `1`.
- **Missing BDS binary fallback (`tools/oracle/bds_pool.py:165-174,198-199`):** Looks for `.cache/bds-1.26.66.1/bedrock_server.exe` (absent on disk), silently falling back to `bds_sha256 = "0" * 64` in trace cache keys during `--dry-run`.
- **Config & port-check gaps (`tools/oracle/bds_pool.py:86-113,148-159`):**
  - `render_bds_server_properties` omits `transport=nethernet` (unlike `bedrock_oracle_probe.py:152`).
  - `BdsPortAllocator.allocate_pair` checks UDP `p4`/`p6` (`:152`), but does not check TCP `p4` (needed for NetherNet HTTP `/v1/join` signaling on the same port).

### E. `tools/difftest/bedrock_oracle_probe.py`
- **RakNet-only bot wired against NetherNet-only BDS (`tools/difftest/bedrock_oracle_probe.py:17,99-104,199-208`):**
  - `--transport` defaults to `"raknet"` (`:102`) despite its own help text (`:103`) stating official BDS `1.26.66.1` enforces NetherNet.
  - Even with `--transport nethernet`, lines `199-208` unconditionally connect using `Bedrock2666Bot` (`tools/difftest/bedrock_bot.py`, `897` lines — **RakNet-only**, zero NetherNet support), making a successful BDS `1.26.66.1` handshake architecturally impossible regardless of auth credentials.
- **Missing local distribution (`tools/difftest/bedrock_oracle_probe.py:93,134-137`):** Default `--distribution .cache/bds-1.26.66.1` does not exist on disk, causing immediate exit `1`.
- **Good recent hardening (uncommitted diff):** Added `classify_server_log` (`:27-41`), `evaluate_attempt_parity` (`:44-66`), graceful `stop_bds_process` (`:69-88`), and `--attempts 1` default (`:107`) to prevent synthetic offline Login retry loops.

---

## 3. Untested Bedrock & Cross-Edition E2E Flows

1. **Live Authenticated BDS `1.26.66.1` Gameplay Diffs:** Zero authenticated sessions (`Login` -> `PlayStatus` -> `StartGame` -> `LevelChunk` -> gameplay) against official BDS `1.26.66.1` (`RSK-01`).
2. **Play-Phase Gameplay over NetherNet (Post-DCEP):** `bedrock_stats.py` Suite 4 stops at DCEP channel `ACK`; all actual Bedrock play/movement/block/container E2E tests (`bedrock_stats.py` Suite 2, `crossplay_e2e_fixture.py`) run over **RakNet v11**, leaving the NetherNet reliable/unreliable fragmenter + Play packet pipeline untested E2E.
3. **Cross-Dimension Bedrock & Crossplay E2E (Waves 101–104I):** No E2E fixture tests Nether/End portals (`ChangeDimension 0x3D`), cross-dimension respawn (`PK_RESPAWN`), dimension-isolated weather/sleep, or cross-edition observer visibility across dimensions.
4. **Bedrock Inventory, Workstations & Combat E2E:** `crossplay_e2e_fixture.py` covers only 5 baseline steps (login, move, stone place/break, chest/furnace open/close, `/stop` reload). Untested E2E: `ItemStackRequest`/`ItemStackResponse` quick-move & durability sync, crafting/enchanting/anvil/brewing, melee/projectile combat, knockback/hurt flash, death/respawn, mob AI/bossbar, scoreboard, and Bedrock command execution.
5. **Retail Client Visual & Pack Verification:** Multi-pack stack negotiation and retail `26.66` Cooldown HUD (`v2.5.0`) visual/arm-swap alignment (`docs/MANUAL_SMOKE_TEST.md`) remain manually unverified.

---

## 4. Recommended Follow-Up Actions
1. Re-seed `.cache/bedrock-protocol-docs-1.26.66`, `.cache/bedrock-2225-data`, and `.cache/bds-1.26.66.1` (if available) before re-running `bedrock_stats.py` and `bedrock_oracle_probe.py`.
2. Wire `bedrock_oracle_probe.py` to a NetherNet client (e.g., `tools/difftest/bedrock_nethernet_game.py` or pinned `gophertunnel v1.63.0` with licensed auth) and switch `--transport` default to `"nethernet"`.
3. Add a post-DCEP NetherNet Play E2E check (at minimum `RequestNetworkSettings` -> `Login` -> `StartGame` -> `LevelChunk` -> move/block edit against LivingWorld) and cross-dimension/combat/inventory E2E scenarios to `crossplay_e2e_fixture.py`.
4. Refresh `docs/BEDROCK_E2E_REPORT.md` and `docs/BEDROCK_STATS_REPORT.md` against the post-Wave-104I binary once all VP fixes land.
