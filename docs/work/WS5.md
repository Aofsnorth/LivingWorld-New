# WS5 — Bedrock 26.66 LevelDB Persistence & Cross-Edition Compatibility (`wp/ws5-bedrock-save`)

## Scope & Oracle Targets
- **Bedrock `26.66` (`1.26.66`, Protocol `2225`)** <-> **Java `26.3` (`DataVersion 5023`)** save interoperability.
- Preserves strict acyclic DAG (`src/world/*` never imports `src/protocol/*`).

## Implementation (Owned Paths)
- **`src/world/convert_bedrock.goose`**:
  - Canonical Bedrock `26.66` constants (`BEDROCK_LEVELDAT_STORAGE_VERSION = 10`, `BEDROCK_INVENTORY_VERSION = "1.26.66"`, `BEDROCK_CHUNK_VERSION = 40`, `BEDROCK_SUBCHUNK_VERSION = 9`, LevelDB tags `Data3D=43`, `Version=44`, `SubChunkPrefix=47`, `BlockEntity=49`, `Entity=50`, `FinalizedState=54`).
  - `encode_leveldb_chunk_key`: Exact Overworld (9/10-byte) and Nether/End (13/14-byte) little-endian LevelDB key encoding.
  - `encode_leveldat_header` / `decode_leveldat_header`: 8-byte little-endian `level.dat` header (`storageVersion=10`, `payloadLen`) with bounds validation.
  - `java_meta_to_bedrock` / `bedrock_meta_to_java`: Bidirectional metadata projection between Java `26.3` `LevelMeta` (`DataVersion 5023`) and Bedrock `26.66` `BedrockWorldMeta`.
- **`tests/test_area12_ws5_bedrock_save.goose`**:
  - Verified Overworld & Nether LevelDB key byte layouts, `level.dat` header encode/decode and version-mismatch rejection, Java<->Bedrock metadata round-trip, and SubChunk v9 round-trip.

## Interface Change Requests (Non-Owned Paths)
1. **`src/native/`**: Optional LevelDB/Snappy C shim if live `.mcworld` `db/` directory I/O is required in Wave 4.
2. **`tests/run_tests.goose`**: Register `tests/test_area12_ws5_bedrock_save.goose`.
