---
wp: W8-B2-COV-DEC-01
branch: wp/w8-b2-cov-dec-01
base_commit: 3e901f6
status: completed
owned_paths:
  - tools/difftest/runtime_coverage.py
  - tools/difftest/test_runtime_coverage.py
  - docs/work/W8-B2-COV-DEC-01.md
---

# WP W8-B2-COV-DEC-01: Decode Direct Sound Holders (`holder == 0`) in `runtime_coverage.py` (ICR-4)

## 1. Changes Made

1. **`tools/difftest/runtime_coverage.py`**:
   - Implemented the Vanilla Java 26.3 direct `SoundEvent` (`holder == 0`) branch in `_decode_packet_observations` for `minecraft:sound`:
     - Decodes `sname, off = vstr(raw, off)`.
     - Strictly validates the `has_fixed_range` flag (`raw[off] in (0, 1)`) and, when `has_range == 1`, validates 4 remaining bytes for the `f32` range.
     - Decodes the sound source category VarInt and enforces exact tail length (`struct.calcsize('>iiiffq') == 28` bytes for `x, y, z, volume, pitch, seed`).
     - Credits `('sound', sname)` iff `sname` is in the precomputed O(1) `sound_names` set (`set(sounds.values())`).
   - Precomputed `sound_names = set(sounds.values())` in `runtime_report` (passed via `decoder_kw`) and once per call in `scripted_observations` and `observations` when omitted, keeping backwards-compatible signatures.

2. **`tools/difftest/test_runtime_coverage.py`**:
   - Added `test_direct_sound_payload` covering:
     - Valid `holder == 0` direct sounds without `fixed_range` (`has_range = 0`) in both `observations` and paired `runtime_report`.
     - Valid `holder == 0` direct sounds with 4-byte `fixed_range` (`has_range = 1`).
     - Valid wire-format unregistered sound names (accepted as `minecraft:sound` packet without crediting the `sound` registry).
     - Fail-closed `ValueError` rejection for malformed direct sound payloads: missing `fixed_range` byte, invalid `fixed_range` flag (`2`), truncated `fixed_range` float, truncated tail (`27` bytes) with and without `fixed_range`, and trailing extra byte (`29` bytes).

## 2. Verification Results

| Gate | Command | Result |
|---|---|---|
| Bytecode Compile | `python -X utf8 -m py_compile tools/difftest/runtime_coverage.py tools/difftest/test_runtime_coverage.py` | **PASS** (exit 0) |
| Unit Tests | `python -X utf8 tools/difftest/test_runtime_coverage.py -v` | **PASS** (`Ran 12 tests in 0.123s — OK`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2181` edges, `0` violations, `0` cycles) |

### Test Output (`test_runtime_coverage.py -v`)
```text
test_all_ten_registry_decoders (__main__.RuntimeCoverageTest.test_all_ten_registry_decoders) ... ok
test_build_isolation_and_filter (__main__.RuntimeCoverageTest.test_build_isolation_and_filter) ... ok
test_direct_sound_payload (__main__.RuntimeCoverageTest.test_direct_sound_payload) ... ok
test_drowning_requires_complete_and_no_false_damage_credit (__main__.RuntimeCoverageTest.test_drowning_requires_complete_and_no_false_damage_credit) ... ok
test_effect_owner_shape_and_target_eid (__main__.RuntimeCoverageTest.test_effect_owner_shape_and_target_eid) ... ok
test_malformed_inputs_fail_closed_and_continue (__main__.RuntimeCoverageTest.test_malformed_inputs_fail_closed_and_continue) ... ok
test_missing_and_wrong_provenance (__main__.RuntimeCoverageTest.test_missing_and_wrong_provenance) ... ok
test_no_intersection_across_scenarios (__main__.RuntimeCoverageTest.test_no_intersection_across_scenarios) ... ok
test_paired_intersection_and_raw_eid_distinction (__main__.RuntimeCoverageTest.test_paired_intersection_and_raw_eid_distinction) ... ok
test_registered_sound_payload (__main__.RuntimeCoverageTest.test_registered_sound_payload) ... ok
test_same_build_union_only_of_paired_entries (__main__.RuntimeCoverageTest.test_same_build_union_only_of_paired_entries) ... ok
test_scripted_raw_capture_decoders_and_rejection (__main__.RuntimeCoverageTest.test_scripted_raw_capture_decoders_and_rejection) ... ok

Ran 12 tests in 0.123s — OK
```
