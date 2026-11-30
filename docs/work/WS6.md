# WS6 Report — NBT, SNBT & Persistence Schema/Upgrade Fidelity

**Squad**: Squad 7 (World Systems & FX) — Subagent WS6  
**Branch**: `wp/ws6-nbt`  
**Targets**: Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`) & Bedrock Edition `26.66` (Protocol `2225`)

---

## 1. Summary of Changes

### `src/protocol/nbt.goose`
- Preserved all existing low-level big-endian NBT helper signatures (`TAG_*`, `write_tag_header`, `begin_network_compound`, `begin_compound`, `end_compound`, `write_byte`, `write_int`, `write_long`, `write_string`, `read_string_payload`) for zero-regression compatibility with Java packet encoders.
- Added remaining low-level big-endian writers (`write_short`, `write_float`, `write_double`, `write_byte_array`, `write_int_array`, `write_long_array`, `begin_list`).
- Implemented a zero-GC, flat-arena NBT DOM (`NbtNode`, `root struct NbtDoc`, `clear_doc`, node constructors, `compound_put`, `list_push`, `find_child`, `list_elem_at`, `nodes_equal`) covering **all 13 NBT tag types** (`TAG_END`..`TAG_LONG_ARRAY`).
- Implemented format-aware binary encoder/decoder (`encode_doc`, `decode_doc`) across all 4 Minecraft wire/disk variants:
  - `FORMAT_JAVA_DISK` (big-endian, named root compound)
  - `FORMAT_JAVA_NETWORK` (big-endian, Java 1.20.2+/26.3 nameless root compound)
  - `FORMAT_BEDROCK_DISK` (little-endian, named root compound)
  - `FORMAT_BEDROCK_NETWORK` (Bedrock NetworkLittleEndian: VarUInt32 string lengths, ZigZag32/64 ints/longs/array lengths, little-endian shorts/floats/doubles)
- Enforced strict security & bounds limits:
  - `MAX_NESTING_DEPTH = 512` (accepts depth 512, rejects depth 513 cleanly in both binary NBT and SNBT)
  - `MAX_STRING_LEN = 65535`, `MAX_ARRAY_LEN = 4194304`, `MAX_NODES = 1048576`
  - Overflow-safe length validation against remaining buffer bytes prior to allocation
  - Rejection of negative lengths, unknown tags (`> 12`), illegal `TAG_List(elem_tag=TAG_End, len>0)`, and truncated inputs at any byte offset
- Implemented full SNBT serializer (`to_snbt`) and parser (`parse_snbt`):
  - Typed suffixes (`b/B`, `s/S`, `i/I`, `l/L`, `f/F`, `d/D`) with exact integer range checks
  - Booleans (`true` -> `1b`, `false` -> `0b`)
  - Single- and double-quoted strings & keys with escape sequences (`\"`, `\'`, `\\`, `\n`, `\r`, `\t`, `\b`, `\f`)
  - Typed arrays (`[B;...]`, `[I;...]`, `[L;...]`, including empty arrays)
  - **Java 26.3 heterogeneous lists**: automatic Mojang `ListTag` wrapper compound `{"": <elem>}` encoding on mixed-type lists and transparent unwrapping on `to_snbt`.
- Implemented canonical Entity & BlockEntity NBT schema codecs (`encode_entity_nbt`, `decode_entity_nbt`, `encode_block_entity_nbt`, `decode_block_entity_nbt`):
  - Entity: `id`, `UUID` (`TAG_INT_ARRAY[4]`, with one-way upgrade from legacy `UUIDMost`/`UUIDLeast`), `Pos` (`TAG_LIST` of 3 `TAG_DOUBLE`), `Motion` (`TAG_LIST` of 3 `TAG_DOUBLE`), `Rotation` (`TAG_LIST` of 2 `TAG_FLOAT`), `Health` (`TAG_FLOAT`), `Air` (`TAG_SHORT`), `Fire` (`TAG_SHORT`), `OnGround`, `Invulnerable`, `PortalCooldown`, `DataVersion` (`5023`).
  - BlockEntity: `id`, `x`, `y`, `z`, `keepPacked`, `components` (full nested NBT compound round-tripped via SNBT), `DataVersion` (`5023`).

### `src/world/persistence_upgrade.goose`
- Strictly edition-agnostic (imports only `std`, `math`, `binary`; zero imports from `src/protocol/*` per hard DAG).
- Implements `DATA_VERSION_26_3 = 5023`, `DATA_VERSION_MIN_UPGRADEABLE = 1451` (Java 1.13 flattening boundary), `UpgradeDecision` (`Current`, `UpgradeOneWay`, `RefuseTooOld`, `RefuseFuture`), and `evaluate_data_version`:
  - `dv == 5023` -> `Current`
  - `dv > 5023` -> `RefuseFuture` (fail-closed, never overwrites)
  - `dv < 1451` -> `RefuseTooOld` (fail-closed)
  - `1451 <= dv < 5023` -> `UpgradeOneWay` (when enabled) or `RefuseTooOld` (strict fail-closed mode)
- Implements `upgrade_level_meta_json`, `upgrade_entity_persist_one_way`, `upgrade_block_entity_persist_one_way`, `validate_entity_persist`, `validate_block_entity_persist`, and RFC 4122 UUID conversions (`uuid_bytes_to_ints`, `uuid_ints_to_bytes`, `upgrade_legacy_uuid_most_least`).

### `tests/test_area12_ws6_nbt_persistence.goose`
- Deterministic parity, edge-case, and fuzz test suite:
  1. All 13 NBT tags round-trip + wire-header parity + byte-for-byte re-encode determinism across all 4 binary formats.
  2. Nesting depth limit boundary (`512` accepted, `513` rejected) for both binary NBT and SNBT.
  3. Full byte-by-byte truncation sweep (`0..len-1` across all 4 formats) + malformed payload rejection (unknown tag, negative length, huge length, illegal `TAG_End` list, `TAG_End` root).
  4. SNBT round-trip (all suffixes, booleans, escaping, single/double quotes, weird keys, empty lists/arrays) + Java 26.3 heterogeneous list round-trip through binary Java Network NBT and back to SNBT.
  5. Entity & BlockEntity schema fidelity (UUID `[I;...]`, legacy `UUIDMost`/`UUIDLeast` upgrade, `Pos`/`Motion`/`Rotation`/`Health`/`Air`/`Fire`, BlockEntity `id`/`x`/`y`/`z`/`keepPacked`/`components`).
  6. DataVersion `5023` one-way upgrade & fail-closed refusal (`1343`, `3955`, `5023`, `5024`, `5100`).
  7. Deterministic pseudo-random fuzzing (256 binary buffers across all 4 formats + 128 SNBT strings) with zero panics.

---

## 2. Interface Change Requests (Outside Owned Paths)

1. **`tests/run_tests.goose`**: Register `import test_area12_ws6_nbt_persistence;` and call `test_area12_ws6_nbt_persistence::run_all();` in `main()` so WS6 tests run automatically under the master runner.
2. **`src/world/persistence/meta.goose`**: Optionally delegate `load_level_meta` version-gate checks to `persistence_upgrade::evaluate_data_version` so pre-1451 saves are refused fail-closed consistently with `persistence_upgrade`.
3. **`src/protocol/bedrock_packets/chunks.goose` & `entities_items.goose`**: Optionally replace hand-rolled Bedrock NetworkLittleEndian / LittleEndian NBT tag writes with `nbt::encode_doc(..., nbt::FORMAT_BEDROCK_NETWORK / FORMAT_BEDROCK_DISK, ...)` to eliminate duplicate wire encoders.

---

## 3. Verification Gate Results

All 7 commands passed with **0 errors and 0 warnings**:
- `goose format --check src tests tools livingworld.goose` -> PASS
- `goose check livingworld.goose` -> PASS
- `goose check tests/run_tests.goose` -> PASS
- `goose check tests/test_area12_ws6_nbt_persistence.goose` -> PASS
- `goose run tests/run_tests.goose` -> PASS (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area12_ws6_nbt_persistence.goose` -> PASS (`[PASS] test_area12_ws6_nbt_persistence`)
- `goose build -o .cache/tmp/WS6/livingworld.exe livingworld.goose` -> PASS
