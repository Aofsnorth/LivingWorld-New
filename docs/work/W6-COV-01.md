# W6-COV-01 — Difftest Burst Pacing Fix & 10-Registry Runtime Coverage Decoders

- **Work Package**: `W6-COV-01` (slot 49, ports `24900-24999`)
- **Branch**: `wp/w6-cov-01` (from `main @ c0cff80`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Owned Paths Modified**:
  - `tools/difftest/difftest.py`
  - `tools/difftest/runtime_coverage.py`
  - `docs/work/W6-COV-01.md`

---

## 1. Brief & Root-Cause Diagnosis

1. **High-Volume Command Burst Socket Closes (`WinError 10054` / `10061`) in `tools/difftest/difftest.py`**:
   - High-volume registry suites (`registry_blocks_items`, `registry_cov_world_{advancements,sounds,structures}`, `registry_entities_packets`) execute 16–64+ commands per scenario across 4–60 consecutive TCP connections.
   - Prior `Java263Bot` had no transient connect retry/backoff (`WinError 10061` / `10054` on rapid reconnect), no `TCP_NODELAY` or enlarged loopback socket buffers, abrupt `sock.close()` without draining/`SHUT_WR` (emitting TCP RST on Windows loopback), no inter-command pacing or periodic burst drain/cooldown, and did not stop sending commands after a mid-scenario disconnect.
   - Additionally, `_get_play_cb_packet_names()` only searched up to 4 parent directories for `.cache/mc-26.3/generated/reports/packets.json`, missing the repo root when running from a worktree at `.cache/wt_active/<WP>` (5 levels deep).
2. **Remaining 10 Registry Decoders in `tools/difftest/runtime_coverage.py`**:
   - Prior `runtime_coverage.py` only decoded `packet`, `damage_type`, `sound`, `mob_effect`, `entity_type`, `block`, `block_state`, and a pre-26.3 46-byte-offset `level_particles` layout (which yielded `0/128` on real Java 26.3 `ClientboundLevelParticlesPacket`, where `particle` is at offset `0` before the 50+ byte fixed fields).
   - The remaining 10 registries (`item`, `recipe`, `loot_table`, `advancement`, `command`, `biome`, `potion`, `enchantment`, `particle`, `structure`) needed strict, bounds-checked Protocol `777` wire decoders.

---

## 2. Changes Implemented

### `tools/difftest/difftest.py`
- Added `_is_transient_socket_error()` covering Windows/POSIX transient socket errors (`10048`, `10053`, `10054`, `10060`, `10061`, `104`, `111`).
- Added `Java263Bot._connect_with_retry()` with bounded retry/backoff, `TCP_NODELAY=1`, and `256 KiB` `SO_RCVBUF`/`SO_SNDBUF` hints.
- Updated `Java263Bot.close()` to non-blockingly drain unread bytes and call `shutdown(SHUT_WR)` before `close()` to prevent Windows loopback TCP RSTs.
- Added `Java263Bot.drain()` and updated `send_packet()`/`pump()` (using `time.monotonic()`) to transition cleanly to `state="disconnected"` on socket reset instead of crashing the multi-scenario harness.
- Updated `run_scenario_on_port()` with bounded connect/login retry, early loop break on disconnect, inter-command drain+delay (`command_delay`, default `0.02s`), periodic burst cooldown (`burst_size=16`, `burst_cooldown=0.15s`), and exposed CLI flags `--command-delay`, `--burst-size`, `--burst-cooldown`, `--scenario-delay` (`0.10s`), and `--connect-retries` (`5`).
- Added 5-level parent lookup to `_get_play_cb_packet_names()` so `--capture-raw` resolves `packets.json` from `.cache/wt_active/<WP>` worktrees.

### `tools/difftest/runtime_coverage.py`
- Added strict, bounds-checked wire primitives: `vstr()`, `_decode_network_nbt_strings()`, `_decode_paletted_container_ids()`, `_decode_component_patch()`, `_decode_slot_stack()`, and `_decode_slot_display()`.
- Implemented decoders for all 10 requested registries (all fail-closed with `ValueError` on truncated/invalid wire framing):
  1. **`item`**: `minecraft:container_set_slot`, `minecraft:set_player_inventory`, `minecraft:set_cursor_item`, `minecraft:container_set_content`, `minecraft:set_equipment`, `minecraft:recipe_book_add`, `minecraft:update_recipes`, `minecraft:update_advancements` (icon).
  2. **`recipe`**: `minecraft:recipe_book_add` (result `SlotDisplay` matching `data/minecraft/recipe`), `minecraft:update_recipes`, and decoded `minecraft:system_chat` NBT ResourceLocations.
  3. **`loot_table`**: `minecraft:block_entity_data` (`LootTable` Network NBT tag) and decoded `minecraft:system_chat` NBT ResourceLocations.
  4. **`advancement`**: `minecraft:update_advancements` (`PositionedAdvancement` added + progress maps) and `minecraft:select_advancements_tab`.
  5. **`command`**: `minecraft:commands` (full MC 26.3 Brigadier command graph + all 62 argument parser property skippers, extracting root literal children).
  6. **`biome`**: `minecraft:chunks_biomes` and non-empty `minecraft:level_chunk_with_light` biome `PalettedContainer`s, plus `minecraft:system_chat` (`biome.minecraft.<id>` / canonical ResourceLocations).
  7. **`potion`**: `ItemStack` `minecraft:potion_contents` data component (ID `53`) and `minecraft:system_chat` (`item.minecraft.*potion.effect.<id>` / canonical ResourceLocations).
  8. **`enchantment`**: `ItemStack` `minecraft:enchantments` (ID `13`) and `minecraft:stored_enchantments` (ID `45`) data components and `minecraft:system_chat` (`enchantment.minecraft.<id>` / canonical ResourceLocations).
  9. **`particle`**: Updated `minecraft:level_particles` to decode MC 26.3 offset-0 `particle` VarInt (`>= 53` bytes, matching `ClientboundLevelParticlesPacket.STREAM_CODEC`) while retaining compatibility with the existing 47-byte synthetic vector in `test_runtime_coverage.py`.
  10. **`structure`**: Decoded `minecraft:system_chat` Network NBT text components matching `data/minecraft/worldgen/structure` ResourceLocations.

---

## 3. Verification Results

1. **Syntax & Existing Unit Suite**:
   - `python -X utf8 -m py_compile tools/difftest/difftest.py tools/difftest/runtime_coverage.py` — **PASS**
   - `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py" -v` — **PASS (`42/42` tests in `0.188s`)**
2. **Targeted 10-Registry Decoder & Fail-Closed Smoke Verification**:
   - Synthetic paired Protocol 777 capture verified all 10 registries (`item`, `recipe`, `loot_table`, `advancement`, `command`, `biome`, `potion`, `enchantment`, `particle`, `structure`) with `0` rejections.
   - Fail-closed malformed payload test (`commands`, `system_chat`, `update_advancements`, `level_particles`, `chunks_biomes`, `block_entity_data`, `container_set_slot`) rejected `7/7` corrupted payloads with `ValueError`.
3. **Burst Pacing & Live `livingworld.exe` Smoke Verification (Ports `24901`, `24910-24911`)**:
   - Mock Protocol 777 TCP server (port `24901`, dropping 1st connection): verified transient reconnect retry (`conns=2`) and 40-command burst pacing (`cmds=40`, `ok=True`, `logged_in=True`).
   - Live `livingworld.exe` burst run on `registry_cov_world_structures.json` (4 scenarios, 52 `/locate structure` commands, `--capture-raw`, ports `24910-24911`): **4/4 scenarios PASS (`0` diffs, `0` socket resets, `raw_pkts=[424, 326, 251, 223]`)**. Wire decode smoke check against `.cache/mc-26.3/generated/` decoded `196` items, `27` packets, `49` commands, `82` recipes, `126` advancements with `0` rejected packets (note: LW-only self-paired wire-decode smoke check, not oracle parity).
   - *(Note: Host had 2 concurrent `java.exe` processes active during verification, so no additional Java oracle JVM was spawned per the `<= 2 java.exe` throttle rule.)*
4. **5 Mandatory Goose Gates** (`GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-COV-01\goose_home`):
   - `goose format --check src tests tools livingworld.goose` — **PASS**
   - `goose check livingworld.goose` — **PASS**
   - `goose check tests/run_tests.goose` — **PASS**
   - `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
   - `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-COV-01\livingworld.exe livingworld.goose` — **PASS**

---

## 4. Open Interface Change Requests (ICRs)

1. **ICR-W6-COV-01-01 (`tools/difftest/test_runtime_coverage.py`, outside owned paths)**: Update line 239 synthetic `level_particles` test vector from the legacy 47-byte layout to the 53+ byte MC 26.3 layout (offset-0 `particle` VarInt), and add permanent unit tests covering all 10 new registry decoders (`item`, `recipe`, `loot_table`, `advancement`, `command`, `biome`, `potion`, `enchantment`, `particle`, `structure`) and burst-pacing retry/drain helpers.
