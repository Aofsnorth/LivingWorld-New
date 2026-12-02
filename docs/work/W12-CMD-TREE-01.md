---
wp: W12-CMD-TREE-01
wave: 12
branch: wp/w12-cmd-tree-01
ports: 29930-29939
status: done
owned_paths:
  - src/command/registry.goose
  - src/protocol/java_packets/commands.goose
  - tests/test_area11_commands.goose
  - docs/work/W12-CMD-TREE-01.md
---

# W12-CMD-TREE-01 — Wire `/place`, `/fillbiome`, and All Implemented Commands into `CB_PLAY_COMMANDS`

## 1. Summary

Unified `TOTAL_SPEC_COUNT` and `EXTENDED_SPEC_COUNT` in `src/command/registry.goose` from `52` / `61` to `64`, registering the 3 already-implemented commands that were missing from the registry (`fillbiome`, `locate`, `loot`) and exposing all 12 previously unadvertised implemented commands in the Java `26.3` `CB_PLAY_COMMANDS` Brigadier command tree (as well as Bedrock `AvailableCommands`, which reads `command::total_spec_count()` and `command::count_for_op_level()` in lockstep).

### Newly Advertised Commands in `CB_PLAY_COMMANDS` (+12: `52 -> 64`)
1. `ban-ip` (idx `52`, OP 3) — typed Brigadier tree (`target`, optional `reason`)
2. `pardon-ip` (idx `53`, OP 3) — typed Brigadier tree (`target`)
3. `banlist` (idx `54`, OP 3) — typed Brigadier tree (executable root + `ips` / `players`)
4. `save-all` (idx `55`, OP 4) — typed Brigadier tree (executable root + optional `flush`)
5. `save-on` (idx `56`, OP 4) — zero-arg executable literal
6. `save-off` (idx `57`, OP 4) — zero-arg executable literal
7. `reload` (idx `58`, OP 2) — zero-arg executable literal
8. `perf` (idx `59`, OP 4) — typed Brigadier tree (`start` / `stop`)
9. `place` (idx `60`, OP 2) — typed Brigadier tree (`feature`, `jigsaw`, `structure`, `template` with Vanilla 26.3 resource/pos parsers)
10. `fillbiome` (idx `61`, OP 2) — newly registered + typed Brigadier tree (`from`, `to`, `biome` (`minecraft:worldgen/biome`), optional `replace <filter>`)
11. `locate` (idx `62`, OP 2) — newly registered; now activates existing typed Brigadier tree (`structure`, `biome`, `poi`) in `src/protocol/java_packets/commands.goose`
12. `loot` (idx `63`, OP 2) — newly registered; advertised via greedy `args` node

*Note*: `BUILTIN_SPEC_COUNT` remains `23` (`command::spec_count() == 23`) for backward compatibility, and root node children (`64`) remain well within `JavaCmdNode.children` capacity (`i32[..96]`). All 12 newly advertised commands are canonical Vanilla Java `26.3` commands, increasing wire-advertised canonical command coverage from `49 / 94` (52.13%) to `61 / 94` (64.89%).

## 2. Changes Made
- `src/command/registry.goose`:
  - Added `CommandSpec` entries for `fillbiome` (idx `61`), `locate` (idx `62`), and `loot` (idx `63`).
  - Unified `TOTAL_SPEC_COUNT = 64` and `EXTENDED_SPEC_COUNT = 64` (preserving `BUILTIN_SPEC_COUNT = 23`).
- `src/protocol/java_packets/commands.goose`:
  - Added typed Brigadier subtrees in `jcmd_attach_spec_tree` for `place`, `fillbiome`, `ban-ip`, `pardon-ip`, `banlist`, `save-all`, `perf`, and zero-arg literals for `save-on`, `save-off`, and `reload`.
- `tests/test_area11_commands.goose`:
  - Updated `test_core_vanilla_commands_dispatch` to assert `command::total_spec_count() == 64` and `command::all_spec_count() == 64`, and added wire-level `java_packets::encode_commands_for_level(cmd_pkt, 4)` checks confirming `place`, `fillbiome`, `locate`, `loot`, `ban-ip`, `save-all`, `reload`, and `perf` are serialized in `CB_PLAY_COMMANDS`.

## 3. Validation
- `goose format --check src tests tools livingworld.goose`: PASS
- `goose check livingworld.goose`: PASS
- `goose check tests/run_tests.goose`: PASS
- `goose run tests/run_tests.goose`: PASS (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_area11_commands.goose`: PASS (`[PASS] test_area11_commands`)
- `python -X utf8 tools/cli/check_deps.py`: PASS (`383 .goose files`, `0 violations`, `0 import cycles`)
