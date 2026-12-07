# VP-FX10: World Format Conversion (Java Anvil & Bedrock LevelDB)

- **Work Package**: `VP-FX10`
- **Status**: `audited` (no source edits — preserving LWR2 canonical format compatibility)
- **Targets**: Java Edition `26.3` (DataVersion `5023`, Protocol `777`) & Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`)
- **Owned Files Audited**:
  - `src/world/convert.goose` (353 lines)
  - `src/world/convert_bedrock.goose` (99 lines)

## Verified Parity & Baseline Strengths

- **Anvil Region Framing (`src/world/convert.goose:16-22, 65-166`)**:
  - Correct Vanilla constants: `ANVIL_SECTOR_BYTES = 4096`, `ANVIL_HEADER_BYTES = 8192`, `ANVIL_MAX_SECTORS = 255`, `ANVIL_DATA_VERSION = 5023` (Java `26.3`).
  - Zip-bomb protection via `ANVIL_MAX_DECOMPRESS_BYTES = 4194304` (4 MiB cap).
  - Euclidean `floor_mod32` slot indexing (`lz * 32 + lx`) properly handles negative chunk coordinates.
- **Bedrock Constants & Key Layout (`src/world/convert_bedrock.goose:1-99`)**:
  - `BEDROCK_LEVELDAT_STORAGE_VERSION = 10`, `BEDROCK_INVENTORY_VERSION = "1.26.66"`, `BEDROCK_CHUNK_VERSION = 40`, `BEDROCK_SUBCHUNK_VERSION = 9`.
  - LevelDB key tags present: `43, 44, 47, 49, 50, 54`.
  - Key sizes match Vanilla Bedrock LevelDB: 9/10 bytes for Overworld (`dim == 0`), 13/14 bytes for Nether/End (`dim != 0`).
  - `decode_leveldat_header` (`convert_bedrock.goose:59-67`) enforces `ver == 10`, `plen >= 0`, and `8 + plen <= raw.len`.

## Verified Parity Gaps & Risks

1. **Custom `LWR2Payload` Instead of Native Vanilla Java Anvil NBT (`src/world/convert.goose:65-115, 169-234`)** — *High*
   - `encode_anvil_region_with_version` wraps custom `LWR2Payload` (`TAG_Byte_Array`) alongside `DataVersion`, `xPos`, `zPos`, `yPos = -4`. It does **not** emit or parse native Vanilla Java Anvil `sections`, `Status`, `block_entities`, `Heightmaps`, or `biomes` NBT.
   - `parse_anvil_nbt` (`169-234`) only accepts `TAG_Int` and `TAG_Byte_Array`, failing on any other NBT tag type.
   - `read_anvil_data_version` (`236-266`) shares the same limitation: it rejects any tag other than `TAG_Int` / `TAG_Byte_Array`, so reading a real Vanilla `.mca` chunk fails whenever `Status` (`TAG_String`) or `sections` (`TAG_List`) appears before `DataVersion`.
2. **Anvil Compression Coverage (`src/world/convert.goose`)** — *Medium*
   - Only supports compression types `2` (Zlib) and `3` (Uncompressed/Raw).
   - Missing Vanilla `1` (GZip), `4` (LZ4, introduced in MC 1.20.5+), and external `.mcc` chunk files (`comp | 128`).
3. **Missing Outer `xPos`/`zPos` Cross-Check (`src/world/convert.goose:169-234`)** — *Low*
   - `parse_anvil_nbt` checks `dv > ANVIL_DATA_VERSION` (`225`), does not validate outer `xPos`/`zPos` against requested `(cx, cz)` (relies on inner `LWR2` payload validation).
   - `root_nlen` relies on the loop guard `while pos < raw.len` (safe against OOB, returns `missing LWR2Payload`).
4. **Custom Canonical Bedrock Subchunk Encoding (`src/world/convert.goose:288-353`)** — *High*
   - `encode_bedrock_subchunk` / `decode_bedrock_subchunk` use a fixed internal layout `[9][1][sy_idx:i8][pal_len:u16le][u16le...][4096 x u16le]`, not Vanilla Bedrock LevelDB bit-packed storage + NBT block palette (persistent/runtime).
   - Out-of-range palette indices silently fall back to `0` (`convert.goose:345`) instead of returning a decode error or logging corruption.
5. **Partial `level.dat` Metadata Projection (`src/world/convert_bedrock.goose:79-99`)** — *Medium*
   - `java_meta_to_bedrock` and `bedrock_meta_to_java` project only 6 fields (`seed`, `time`/`daytime`, `rain_level` binary `1.0`/`0.0` vs threshold `> 0.2`, `lightning_level`, `data_version`).
   - Omitted Vanilla fields: spawn coordinates (`SpawnX/Y/Z`), gamerules, difficulty, default gamemode, generator type, and world age (`world_time` / `currentTick`).

## Verification Notes

- No source edits made to preserve round-trip compatibility with existing `LWR2` region persistence and unit tests.
- Follow-up implementation should add generic NBT skipping to `read_anvil_data_version`, add GZip (`1`) / LZ4 (`4`) decompression support, and implement optional native Anvil section/palette import-export alongside `LWR2`.
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
