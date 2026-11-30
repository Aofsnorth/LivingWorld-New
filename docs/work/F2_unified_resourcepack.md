# F2 — Unified Resource Pack System Audit (Java 26.3/777 & Bedrock 26.66/2225)

**Subagent**: S8-6 (`Squad 8: Protocol & Crossplay`)  
**Branch**: `wp/s8-f2-resourcepack` (from `main` `836d04f`)  
**Worktree**: `.cache/worktrees/s8-f2-resourcepack`  
**Port Range**: `27500-27599` (base `27500`)  
**Targets**: Java Edition `26.3` (Protocol `777`, Resource Pack format `97.1`) & Bedrock Edition `26.66` (Protocol `2225` Cereal STORED ZIP serving).

---

## 1. Audit Scope & Findings

Of the 5 resource-pack paths assigned to S8-6, `src/protocol/resourcepack.goose` is the single active module on `main` (`resourcepack_{archive,auto,cooldown,http}.goose` do not exist on `main`). Full audit findings:

| Area | Finding | Resolution |
| :--- | :--- | :--- |
| **HUD v1.0.4/v1.0.5 Quarantine** | **CRITICAL**: `src/protocol/resourcepack.goose` had zero fail-closed quarantine checks for the historical HUD header UUID (`7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47`), module UUID (`3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93`), or `livingworld_java_cooldown` path. `server.goose:145` actually loaded `packs/livingworld_java_cooldown` at startup during tests! | Added fail-closed quarantine helpers (`QUARANTINED_HUD_HEADER_UUID`, `QUARANTINED_HUD_MODULE_UUID`, `is_quarantined_uuid_bytes`, `is_quarantined_uuid`, `is_quarantined_path`, `is_quarantined_manifest`) enforced in **all** entry points: `register_pack`, `register_bytes`, `register_java_pack`, `load_bedrock_pack_dir`, `load_bedrock_pack_zip`, `load_bedrock_pack`, and `load_bedrock_packs_root`. Even a repackaged `.mcpack` with a new header UUID and the quarantined module UUID is rejected. |
| **Java 26.3/777 HTTP + SHA-1 Push (Format 97.1)** | `build_java_pack_mcmeta` emits `pack_format: 97`, `min_format: [97, 1]`, `max_format: [97, 1]`; `register_java_pack` validates HTTP/HTTPS URLs and normalizes 40-char hex SHA-1 to lowercase; `CB_CFG_RESOURCE_PACK_PUSH` (`0x09`) & `SB_CFG_RESOURCE_PACK` (`0x06`) match Protocol `777`. | Added quarantine rejection to `register_java_pack` and full wire-level push/response round-trip verification in `tests/test_crossplay.goose`. |
| **Bedrock 26.66/2225 Manifest & STORED ZIP** | 1) `build_bedrock_manifest_json` emitted stale `min_engine_version: [1, 26, 0]` instead of `[1, 26, 66]`. 2) `pack_dir_to_zip` wrote full `rel_path` into the Local File Header while truncating `ZipEntryMeta.name` to 256 bytes in the Central Directory if `rel_path.len > 256`. | Updated `min_engine_version` to `[1, 26, 66]`, added `if rel_path.len > 256 { continue; }` guard before LFH write, and verified STORED ZIP (`PK\x03\x04`, method `0`, CRC-32, EOCD `PK\x05\x06`) -> `.mcpack` load -> chunked slice reassembly matches byte-for-byte. |
| **Crossplay Test Legacy RP Response** | `tests/test_crossplay.goose:568-571` sent legacy single-byte `[4]` `ResourcePackClientResponse`, bypassing the Cereal `StartGame` sequence. | Updated to canonical Protocol `2225` Cereal `VarUInt32(3) + "resourcepackstackfinished"`, activating `JigsawStructureData + VoxelShapes + StartGame + ItemRegistry` during `test_crossplay`. |

---

## 2. TDD Wire-Level Difftest & Quarantine Regression Evidence

Added `test_unified_resourcepack_wire_and_quarantine()` to `tests/test_crossplay.goose` **before** implementation fixes:

- **Java 26.3/777**: Verifies `pack.mcmeta` format `97.1`, rejects invalid URL scheme (`ftp://`) and invalid SHA-1, normalizes uppercase 40-char SHA-1 to lowercase, verifies `CB_CFG_RESOURCE_PACK_PUSH` (`0x09`) wire bytes (UUID + URL + lowercase SHA-1 + `mandatory=1`), and round-trips `SB_CFG_RESOURCE_PACK` (`0x06`) response lookup.
- **Bedrock 26.66/2225**: Verifies `manifest.json` `min_engine_version: [1, 26, 66]`, builds a STORED ZIP via `pack_dir_to_zip`, verifies `PK\x03\x04` + compression method `0`, loads `.mcpack` via `load_bedrock_pack`, verifies 64-char SHA-256, and reassembles chunks byte-for-byte via `slice_chunk`.
- **HUD Quarantine**: Verifies fail-closed rejection of `7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47` (lowercase, uppercase, undashed), module UUID `3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93`, `register_java_pack`, `load_bedrock_pack_dir("packs/livingworld_java_cooldown")`, `load_bedrock_packs_root("packs") == 0`, and a repackaged `.mcpack` carrying the quarantined module UUID under a fresh header UUID.

- **Red Phase**: `goose run tests/run_tests.goose` failed at `tests/test_crossplay.goose:2075` (`min_engine_version: [1, 26, 66]` assertion; quarantine assertions immediately below also unimplemented).
- **Green Phase**: After fixes, `goose run tests/run_tests.goose` passed (`=== ALL TESTS PASSED ===`), and `test_server` no longer logs `Loaded optional Bedrock HUD resource pack: packs/livingworld_java_cooldown`!

---

## 3. 5-Gate Verification Status

Run in `.cache/worktrees/s8-f2-resourcepack` with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\S8_F2_RESPACK\goose_home`:

1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS**
5. `goose build -o livingworld.exe livingworld.goose` — **PASS** (binary deleted before commit)

---

## 4. Interface Change Requests (Outside Owned Paths)

Per ownership isolation rules, the following non-owned files were **not** modified and require follow-up:

1. **ICR-1 (`packs/livingworld_java_cooldown/`, owner: repo root / Squad 1)**:
   - `packs/livingworld_java_cooldown/` is still tracked on `main` despite `AGENTS.md` requiring `packs/` to remain empty. Our fail-closed quarantine now guarantees it can never be loaded at runtime, but removing the tracked directory from `main` will fully satisfy the empty `packs/` invariant.
2. **ICR-2 (`src/server/server.goose:145-147`, owner: Squad 1 / Server)**:
   - Remove the dead startup call `resourcepack::load_bedrock_pack_dir(resourcepack::g_packs, "packs/livingworld_java_cooldown", false)` (which now always returns `false` under quarantine).
3. **ICR-3 (`tests/test_area13_sounds_hud.goose:467-475`, owner: Squad 7 / FX)**:
   - Lines 467-475 currently assert that `load_bedrock_pack_dir(local_reg, "packs/livingworld_java_cooldown", false)` succeeds and returns UUID `7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47`. Invert to assert fail-closed rejection (`!load_bedrock_pack_dir(...) && local_reg.packs.len == 0`).

---

## 5. Open Blockers

- None within S8-6 owned paths. Active `packs/` cleanup on `main` is tracked via ICR-1 above.
