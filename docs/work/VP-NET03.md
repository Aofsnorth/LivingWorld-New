# VP-NET03: Java Chunk Serialization, Palettes & Batch Streaming

- **Work Package**: `VP-NET03`
- **Status**: `audited` (all 49/49 block entity IDs & palette bit widths verified; architectural gaps documented)
- **Target**: Java Edition `26.3` (Protocol `777`, DataVersion `5023`, `1,286` blocks, `35,723` block states, `67` biomes, `49` block entity types)
- **Owned Files Audited**:
  - `src/protocol/java/chunks.goose` (475 lines)
  - `src/protocol/java_packets/chunks.goose` (449 lines)

## Verified Parity Results — PASS

- **Block Entity Type Registry (`src/protocol/java_packets/chunks.goose:63-122`)**:
  - `java_block_entity_type` maps **all `49 / 49`** MC `26.3` `minecraft:block_entity_type` protocol IDs (`0..48`) against `.cache/mc-26.3/generated/reports/registries.json`.
  - **`0` ID mismatches, `0` missing types.**
- **Block & Biome Paletted Containers (`src/protocol/java_packets/chunks.goose:191-335`)**:
  - Single-value palette (`bits = 0`) emits no data array length prefix (matches Protocol `777`).
  - Indirect block palette: `4..8` bits (`<= 256` entries).
  - Direct block palette: **`16` bits** (`4` entries per 64-bit long; `ceil(log2(35723)) = 16` — exact match for MC `26.3`).
  - Biome palette: single-value `0`, indirect `1..3` bits (`<= 8` entries), direct **`7` bits** (`ceil(log2(67)) = 7` — exact match).
- **Chunk Batch Flow Control (`src/protocol/java/chunks.goose`)**:
  - Per-tick pump budget `CHUNK_PUMP_BUDGET_NS = 6ms`.
  - `record_chunk_batch_received` is NaN/Inf-safe and clamps target batch size to `[1..64]`.
  - `pump_chunk_queue_dim` (`317-320`): guards `encode_chunk_batch_finished` with `if count > 0` (no spurious empty batch finished packets).
  - `broadcast_chunk_update_dim` (`354-379`): wraps single-chunk refresh properly in `chunk_batch_start` -> `level_chunk_with_light` -> `chunk_batch_finished(1)` with shared-threshold pre-framing when `viewers >= 2`.

## Verified Parity Gaps & Bandwidth Notes

1. **Empty Block-Entity Network NBT Payloads (`src/protocol/java_packets/chunks.goose:358-361`)** — *High*
   - The `Chunk` struct stores no per-block-entity NBT payloads (signs, banners, skulls, spawners, campfires, chests, decorated pots, etc.); serializer writes an empty unnamed network `TAG_Compound` (`0x0A 0x00`).
2. **Hardcoded Overworld Sky Light Mask (`src/protocol/java_packets/chunks.goose:364-416`)** — *Medium*
   - `sky_mask` is hardcoded to `0x03FFFFFE`, emitting all 24 in-world sections plus the above-world full-sky section (`25 × 2,048 B = 51.2 KB` uncompressed per chunk).
   - Sends redundant sky-light arrays for uniform-empty sections and dimensions without skylight (Nether / End).
3. **Hardcoded 24-Section Column Height (`chunk::SECTIONS`)** — *Medium*
   - Assumes Overworld vertical range (`-64..319`, 24 sections) regardless of dimension (`the_nether` / `the_end` height bounds).

## Verification Notes
- No `.goose` files modified (fixes require cross-layer `Chunk` schema / dimension height metadata outside owned paths).
- Exclusive `goose build` / test suite deferred to `main` orchestrator pass.
