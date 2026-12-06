# Changelog

All notable verified changes to **LivingWorld** are recorded here.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Commit links reference `main`.

## [Wave 104H] - 2026-12-06

### Added
- Open-source repository community health documentation (`CODE_OF_CONDUCT.md`, `CONTRIBUTING.md`, `SECURITY.md`, `SUPPORT.md`, `THIRD_PARTY_NOTICES.md`, `CHANGELOG.md`, GitHub issue/PR templates, and `.github/CODEOWNERS`).

### Fixed
- **Crossplay Java→Bedrock skin sync (`src/core/auth/skin_fetch.goose`):** Upgraded Mojang/Ely.by `http://` texture URLs (returned by Mojang sessionserver) to `https://` while preserving strict host and character allowlisting so Java players render with their real skins on Bedrock `26.66` instead of flat fallback Steve.
- **Bedrock initial-spawn loading screen (`src/protocol/bedrock/play.goose`, `play_dimension.goose`):** Accepted valid `START`/`END` `ServerboundLoadingScreen` (312) packets sent before `SetLocalPlayerAsInitialized` without false rejection warnings while keeping post-init and malformed packet checks strict.
- **Worldgen reference passing (`src/world/worldgen/noise.goose`, `spline.goose`, `density.goose`):** Switched hot-path noise, spline, and density graph sampling parameters from by-value copies to `const T&`, added `NaN`/±Inf coordinate guards in `improved_noise_sample`, and bounded recursion depth in `spline_eval`.
- **DTLS 1.2 sequence bounds (`src/native/lw_dtls_crypto.c`):** Rejected sequence numbers `>= 2^48` in `lw_dtls12_record_encrypt`/`decrypt` to prevent silent 48-bit truncation and nonce reuse.
- **Anticheat finite check (`src/gameplay/anticheat/engine.goose`):** Verified finite `from`/`to` coordinates (including `y`) before taking the horizontal speed fast path.
- **Redstone comparator fallback (`src/world/redstone/ticks.goose`):** Passed `-1` when no container signal (`> 0`) is found so comparators fall back to blockstate signal sources (composter, cauldron, lectern, cake, crafter).
- **Entity registry & combat & item durability parity:** Marked `shulker` (115) hostile and bounded `is_vanilla_entity_living` to `[0, VANILLA_ENTITY_COUNT)`; stripped optional `minecraft:` prefix and marked `starve` `bypasses_resistance` in `damage_type_flags`; clamped negative damage in `apply_shield_block`; preserved `minecraft:elytra` at `max_durability - 1`, decremented stacked items on break, prevented `i32` overflow in `repair_with_mending`, and guarded non-damageable items.
- **Build banner date (`src/lw.goose`):** Updated `LW_BUILD_DATE` to `2026-12-06`.

## [Wave 104G] - 2026-12-06 (`ebf56a8`)

### Fixed
- Added constant-time DTLS Client Finished verification in `dtls_dispatch.goose`.
- Eliminated all 78 redundant cast compiler warnings (`59` in `livingworld.goose` + `19` in `tests/` and `tools/cli/`), achieving `0` warnings on `goose build` (`8,322,048` B in `88.8s`).
- Hardened protocol, core, entity, gameplay, world, plugin, and command subsystems across 104 files (`+4,799/-1,579`); verified `run_ci.py` **`78/78` PASS** (`574.7s`).
- Synced `README.md` DAG metrics (`436` `.goose` files, `2,336` internal import edges, `0` violations) in `a9618bf`.

## [Wave 104A–104F] (`a1bc6ed`..`de43225`)

- Progressive Vanilla 1:1 parity & security hardening waves across Java `26.3` / Bedrock `26.66` protocols, NetherNet/SCTP, NBT/SNBT, crossplay sync, lighting, persistence, redstone, worldgen, player vitals, mob physics, crafting/enchanting, commands, and plugin compat (each `run_ci.py` `78/78` PASS).
