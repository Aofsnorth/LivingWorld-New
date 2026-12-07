# VP-F01: Version SSoT & Codegen Audit

- **Work Package**: `VP-F01` (Agent `F01`)
- **Owned Paths**: `src/core/version.goose`, `tools/codegen/`, `docs/work/VP-F01.md`
- **Target Versions**: Java `26.3` (Protocol `777`, DataVersion `5023`, DP `121.0`, RP `97.1`) & Bedrock `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`)

## 1. Inspection Findings

### 1.1 `src/core/version.goose`
- **No legacy protocol shims found**: `default_current_version()` (`src/core/version.goose:63-73`), `resolve()` (`124-141`), `java_protocol_for()` (`143-146`), and `known_java_releases()` (`149-151`) exclusively target Java `26.3` (`777`) and Bedrock `26.66` (`2225`); `tests/test_core.goose:427-435` confirms legacy protocols (`775`, `776`, `1001`, `2193`) are rejected.
- **Missing SSoT constants (`src/core/version.goose:4-26`, Fixed)**: `src/protocol/AGENTS.md:11` anchors all target constants to `src/core/version.goose`, but `version.goose` previously inlined `777`/`2225` and did not export canonical constants for `JAVA_DATA_VERSION` (`5023`), Data Pack (`121.0`), Resource Pack (`97.1`), `BEDROCK_FULL_VERSION` (`"1.26.66"`), or `BEDROCK_BDS_VERSION` (`"1.26.66.1"`).

### 1.2 `tools/codegen/`
- **`tools/codegen/gen_bedrock_cooldown_pack.py:184` (Fixed — Verified Mismatch)**: `boss_manifest()` declared `"min_engine_version": [1, 26, 65]` instead of `[1, 26, 66]`, diverging from `manifest()` (`gen_bedrock_cooldown_pack.py:87`) and the Bedrock `1.26.66` target.
- **`tools/codegen/gen_bedrock_cooldown_pack.py:546, 552, 568` (Fixed — Stale References)**: Comments referenced `1.26.65` instead of `1.26.66`. Note: `manifest()` (quarantined `v1.0.5` archive whose SHA-256 is pinned in `src/protocol/resourcepack_cooldown.goose:19`) was left untouched so its quarantine hash remains invariant.
- **`tools/codegen/gen_registries.py` (Verified Clean)**: Targets Java `26.3` (Protocol `777`, DataVersion `5023`, 1,286 blocks / 35,723 states / 32 registries / 15 tag sets / 773 tags) and Bedrock `26.66` / `1.26.66` (Protocol `2225`, 23,960 RIDs / 1,658 Java items) with no legacy shims. Line `768` (`# Redstone wire exact matching (new in 1.26.60 / 2225)`) is a historical note on when redstone wire changed.
- **`tools/codegen/generated_module_index.json` (Refreshed)**: Re-generated via `gen_indexes.py --write` to track the current 517 `.goose` files (`sha256=5a24c67f756b`).
- **Out-of-scope note (`tools/README.md:5, 44`)**: Docs still mention `v2.3.0` for `gen_bedrock_cooldown_pack.py --boss` while `BOSS_PACK_VERSION = [2, 5, 0]` (`gen_bedrock_cooldown_pack.py:31`); left unmodified as `tools/README.md` is outside owned paths.

## 2. Fixes Applied

1. **`src/core/version.goose`**:
   - Added canonical SSoT constants: `JAVA_VERSION = "26.3"`, `JAVA_PROTOCOL: i32 = 777`, `JAVA_DATA_VERSION: i32 = 5023`, `JAVA_DATAPACK_MAJOR: i32 = 121`, `JAVA_DATAPACK_MINOR: i32 = 0`, `JAVA_RESOURCEPACK_MAJOR: i32 = 97`, `JAVA_RESOURCEPACK_MINOR: i32 = 1`, `BEDROCK_VERSION = "26.66"`, `BEDROCK_FULL_VERSION = "1.26.66"`, `BEDROCK_PROTOCOL: i32 = 2225`, `BEDROCK_BDS_VERSION = "1.26.66.1"`.
   - Wired `JAVA_PROTOCOL` and `BEDROCK_PROTOCOL` into `default_current_version()` and `java_protocol_for()`, and updated the header invariant comment.
2. **`tools/codegen/gen_bedrock_cooldown_pack.py`**:
   - Updated `boss_manifest()` `"min_engine_version"` from `[1, 26, 65]` to `[1, 26, 66]` (line 184).
   - Updated stale `1.26.65` comments at lines 546, 552, and 568 to `1.26.66`.
3. **`tools/codegen/generated_module_index.json`**:
   - Regenerated deterministically (`517` `.goose` files, `sha256=5a24c67f756b`).

## 3. Verification Performed & Remaining Needs

### Executed (No `goose build`, `goose run`, or `server.jar`)
- `python -m unittest discover -s tools/codegen -v`: **8/8 PASS**
- `python -m unittest discover -s tools/difftest -p "test_bedrock_cooldown_fixture.py" -v`: **6/6 PASS**
- `python tools/codegen/gen_indexes.py --check`: **PASS** (`517 .goose files, sha256=5a24c67f756b`)
- `python tools/codegen/gen_registries.py --java-only --check`: **PASS** (`lw_block_table_26_3.c`, `lw_java_26_3_sync.c`, and `generated_damage_feedback.goose` verified byte-exact)
- Direct Python check of `gen_bedrock_cooldown_pack.manifest()` and `boss_manifest()`: both emit `min_engine_version == [1, 26, 66]` (**PASS**).

### Remaining Verification Needs
1. **Goose compile & core test gate** (forbidden in this WP): run `goose build` and `test_core.goose` (`test_version_resolution`) to confirm `src/core/version.goose` compiles cleanly with the new SSoT constants.
2. **Bedrock 2225 full codegen `--check` / `--verify`**: `.cache/bedrock-2225-data/block_states.nbt` is not present in the local cache (`FileNotFoundError` on `gen_registries.py --check` without `--java-only`); run once `.cache/bedrock-2225-data/` is staged.
3. **Final module index check**: re-run `python tools/codegen/gen_indexes.py --check` after all parallel mission WPs finish adding `.goose` files.
