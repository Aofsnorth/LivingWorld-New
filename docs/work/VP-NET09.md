# VP-NET09: Crossplay Player State Sync, Status Effects, Cooldown HUD & SkinBridge Audit

- **Agent**: NET09 (`sub_39`)
- **Date**: 2026-12-06
- **Scope**: `src/protocol/crossplay/sync_player_state.goose`, `src/protocol/crossplay/entities_effects.goose`, `src/protocol/bedrock/cooldown_hud.goose`, `src/protocol/skinbridge/{cache,rgba,mineskin}.goose`
- **Target parity**: Java 26.3 (Protocol 777) <-> Bedrock 26.66 (Protocol 2225)
- **Code changes**: None applied in this pass (audit report only)
- **Build/test status**: Pending (`goose build` / `goose run` disallowed in this WP)

## 1. Executive Summary

Crossplay player push physics, locator bar targeting, Bedrock attack-cooldown boss-bar HUD, and SkinBridge SSRF/memory protections are cleanly engineered and dimension-scoped. However, **`sync_player_effects` (`src/protocol/crossplay/sync_player_state.goose:162-270`) has a verified parity bug**: it tracks only a boolean presence bitmask (`synced_effect_mask: u64`), so refreshing, extending, upgrading (higher amplifier), or toggling particles on an *already active* status effect emits **no** update packet to either Java (`UpdateMobEffect`) or Bedrock (`MobEffect` `MODIFY=2`). Additionally, Bedrock players drop Java 1.21+ effects (`proto_id >= 33`) and do not receive mid-effect Absorption heart updates inside `sync_player_effects`.

## 2. Verified Discrepancies & Findings

### 2.1 `src/protocol/crossplay/sync_player_state.goose` (470 lines)
- **BUG (P1) — Re-applied / upgraded status effects are not re-synced (`L176-214`)**:
  - `sync_player_effects` emits `UpdateMobEffect` (Java) / `MobEffect(ADD=1)` (Bedrock) **only** when `(synced_mask & bit) == 0`.
  - When a player already has an effect active and receives a higher amplifier, longer/refreshed duration, or changed `show_particles` flag (e.g. drinking a stronger potion or `/effect give`), `cur_mask` retains the same bit, `(synced_mask & bit) != 0`, and **no packet is sent** (`BEDROCK_EFFECT_ACT_MODIFY = 2` is not even defined at `L31-32`). Clients display stale durations/amplifiers and prematurely show expired icons.
  - *Recommended fix*: Track a per-effect generation counter or `(amplifier, duration_revision, show_particles)` dirty bit set inside `player::apply_effect_opts`, clearing it after sending Java `UpdateMobEffect` / Bedrock `MobEffect(MODIFY = 2)`.
- **BUG (P1) — Bedrock Absorption mid-effect sync branch is empty (`L215-225, L259-269`)**:
  - When `absorption` or `max_absorption` changes while Absorption stays active (e.g. taking damage that depletes absorption hearts or re-eating a golden apple), Java receives `send_absorption_metadata_by_idx_dim` / `send_absorption_attribute_update_by_idx_dim`, whereas the `Bedrock => {}` branch is a no-op. Verify whether Bedrock absorption attribute syncing occurs elsewhere in vitals tick; if not, Bedrock clients retain stale yellow hearts.
- **Unmapped Java 1.21+ effects on Bedrock (`L204-210, L246-250` -> `entities_effects.goose:27-37`)**:
  - `java_effect_to_bedrock(proto_id)` returns `0` for all `proto_id >= 33`, silently omitting post-1.21 effects (`trial_omen`, `raid_omen`, `wind_charged`, `weaving`, `oozing`, `infested`) from Bedrock `MobEffect` packets (Java has 40 total `minecraft:mob_effect` entries in `registries.json`).
- **Bitmask ceiling (`L182, L230`)**: `synced_effect_mask` is `u64`, safely guarded by `eff_id < 64` (covers all 40 Java 26.3 effects with headroom).
- **Infinite effect duration on Bedrock (`L188, L207-209`)**: Passes `wire_dur = player::EFFECT_DURATION_INFINITE` (`-1`) directly when `eff_inf == true` (guarded `if !eff_inf && b_dur < 1 { b_dur = 1; }`). Verify against BDS `1.26.66.1` wire capture that `-1` renders infinite duration without flicker.
- **Player push physics (`L42-158`)**: Cleanly filters by same dimension (`pj.dim != pi_dim`, `L81`), excludes spectators (`GAMEMODE_SPECTATOR = 3`), and clamps horizontal push (`PLAYER_PUSH_MAX_SPEED = 0.14`, `PLAYER_PUSH_TOTAL_MAX = 0.45`).

### 2.2 `src/protocol/bedrock/cooldown_hud.goose` (307 lines)
- Clean 16-step boss-bar attack-cooldown indicator (`COOLDOWN_HUD_STEPS = 16`, `COOLDOWN_HUD_FULL_TARGET = 17`, `COOLDOWN_HUD_HIDDEN = -1`).
- `crosshair_nearest_living_dist` (`L141-185`) filters mobs and players strictly by `dim == p.dim`, `alive`, `health > 0.0`, and excludes spectators (`vp.gamemode == 3`).
- `ray_occluded_by_block` (`L125-140`) queries `world::get_block_if_loaded_dim(w, dim, bx, by, bz)` safely without loading chunks.
- *Minor note*: Verify `cooldown_hud_progress_for_player` (`L29-34`) guards against `period <= 0.0` (e.g. extreme Haste amplifier or invalid item) to avoid `NaN`/`Inf` before `as i32` in `cooldown_hud_width` (`L37`).

### 2.3 `src/protocol/skinbridge/` (`cache.goose`, `rgba.goose`, `mineskin.goose`)
- **Bounded FIFO Cache (`cache.goose`, 75 lines)**: `MAX_CACHE_ENTRIES = 256`, `CACHE_SHA_MAX = 64`, `CACHE_TEX_MAX = 1024`, updating duplicate SHA-256 entries in place.
  - *Minor risk*: `CACHE_TEX_MAX = 1024` bytes fits standard Mojang/MineSkin base64 `signature` (~684 B) and `value` (~500–750 B), but unusually long URLs/metadata JSON inside `value` could exceed 1024 B — confirm `cache_store` rejects or skips caching oversized payloads rather than storing truncated base64.
- **RGBA Processing (`rgba.goose`)**: Enforces `1 <= width/height <= MAX_SKIN_DIM (1024)` across all entry points (`L41, L146, L197, L259`) and downscales `128x128` / `256x256` Bedrock HD skins to `64x64` (`JAVA_SKIN_BYTES = 16384`).
- **MineSkin Client & SSRF Hardening (`mineskin.goose`, 465 lines)**:
  - Strong URL validation (`mineskin_is_valid_skin_url`, `L224-295`): `https://` only, caps at `MINESKIN_URL_MAX = 2048`, rejects control chars, checks public IPv4 (`mineskin_check_ipv4`) & public IPv6 (`mineskin_is_public_ipv6` blocking `100`, `2002`, `64:ff9b:`, etc.), rejects numeric TLDs and `.localhost` / `.local` / `.internal` / `.localdomain`.
  - Validates API key (`mineskin_is_valid_api_key`, `L91`) to block CRLF header injection.
  - Supports both sync (`upload_mineskin_png`) and non-blocking async (`start_mineskin_png_async` / `poll_mineskin_png_async`) with `MINESKIN_TIMEOUT_MS = 15000`.
  - *Residual SSRF note*: String-level hostname validation alone cannot prevent DNS rebinding to loopback/RFC1918 unless the underlying `net::http_*` transport also checks resolved peer IPs.

## 3. Prioritized Follow-Up Recommendations

1. **P1 — Fix effect refresh/upgrade diffing in `sync_player_state.goose`**: Track per-effect dirty/revision state so upgraded amplifiers, extended durations, and particle-flag changes emit Java `UpdateMobEffect` and Bedrock `MobEffect(MODIFY = 2)`.
2. **P1 — Map Java 1.21+ effects (`33..39`) for Bedrock**: Extend `java_effect_to_bedrock` (`entities_effects.goose`) and accompanying unit tests (`test_area14_crossplay.goose`, `test_vanilla_parity.goose`) once BDS `1.26.66.1` effect IDs are confirmed.
3. **P2 — Verify Bedrock mid-effect Absorption updates & `CACHE_TEX_MAX` overflow handling**: Ensure Bedrock absorption hearts stay in sync during partial damage and `cache_store` skips caching truncated texture blobs.

## 4. Verification Status

- `goose build` / `goose run` skipped per rules. Recommended suites: `tests/test_area14_crossplay.goose`, `tests/test_crossplay.goose`, `tests/test_vanilla_parity.goose`, and `bedrock_cooldown` / `crossplay_e2e` scripts.
