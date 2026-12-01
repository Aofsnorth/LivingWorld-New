# FX1 — Java 26.3 & Bedrock 26.66 Sound System Parity (`wp/fx1-sounds`)

## Scope & Oracle Targets
- **Java `26.3` (Protocol `777`, `1,991` entries in `minecraft:sound_event` verified via `.cache/mc-26.3/generated/reports/registries.json`)** and `net.minecraft.sounds.SoundSource` bytecode (`server-26.3.jar`).

## Fixes Applied (Owned Paths)
- **`src/entity/sound/mob.goose`**:
  - Fixed missing Java `26.3` `SoundSource.UI` (`SOUND_CAT_UI = 10`, `SOUND_CATEGORY_COUNT = 11`, `"ui"`).
  - Added vanilla `sound_attenuation_range(volume)` (`max(16.0, 16.0 * volume)` when `volume > 1.0`).
  - Added exact `quantize_sound_coord(coord)` (`Mth.floor(coord * 8.0)` — fixes negative-coordinate truncation drift).
  - Added deterministic `next_sound_seed(state&)` for ordered sound seed generation.
- **`tests/test_area13_fx1_sounds.goose`**:
  - Verified all 11 `SoundSource` categories, attenuation range, negative-coordinate floor quantization, deterministic seed ordering, and block/mob sound groups.

## Interface Change Requests (Non-Owned Paths)
1. **`src/protocol/java_packets/entities.goose`** (`encode_sound`): Replace `(x * 8.0) as i32` truncation with `sound::quantize_sound_coord(x)` (`floor(x * 8.0)`), and support registered `Holder<SoundEvent>` protocol IDs (`id + 1`) alongside direct string names.
2. **`tests/run_tests.goose`**: Register `tests/test_area13_fx1_sounds.goose`.
