---
wp: W14-CMD-CAP
icr: ICR-W13B-14-01
status: done
branch: wp/w13-pf04-bots20-hotspot
base_merge: 6620bbf
port_base: 29000
owned_paths:
  - src/protocol/java_packets/commands_builders.goose
  - src/command/registry.goose
  - tests/test_area11_commands.goose
  - docs/work/W14-CMD-CAP.md
gates:
  format_check: pass
  check_main: pass
  check_tests: pass
  run_tests: pass
  build_exe: pass
---

# W14-CMD-CAP: Raise `JavaCmdNode.children` Capacity (96 -> 128) & 94/94 Java 26.3 Command Wire Parity (`ICR-W13B-14-01`)

## 1. Summary

Closed `ICR-W13B-14-01` after fast-forward merging `staging/w8-batch1 @ 6620bbf` into `wp/w13-pf04-bots20-hotspot`:

- **`src/protocol/java_packets/commands_builders.goose`** (`134` lines): Raised `JavaCmdNode.children` fixed-capacity array from `i32[..96]` to `i32[..128]` and updated the push guard in `jcmd_add_child` from `< 96` to `< 128`.
- **`src/command/registry.goose`** (`258` lines): Raised `TOTAL_SPEC_COUNT` and `EXTENDED_SPEC_COUNT` from `96` to `97` and registered `/unpublish` (`idx == 96`, OP level `4`, `optional_args: true`, usage `"/unpublish"`).
- **`tests/test_area11_commands.goose`**: Updated registry spec count assertions (`96 -> 97`) and added `test_w14_cmd_cap_unpublish_and_root_children_128()` verifying:
  - `command::find_spec("unpublish")` and `command::count_for_op_level(4) == 97`.
  - Full wire-frame decoding of `CB_PLAY_COMMANDS` (`encode_commands_for_level(pkt, 4)`): exact frame length, packet ID, root node `0` flags (`0x00`), root child count == `97` (`>= 94`, zero truncation), valid child node indices, and `"unpublish"` serialized in the packet.
  - Direct `JavaCmdNode.children` capacity check confirming `128` children fit cleanly and a `129`th child is safely capped at `128`.

## 2. Java 26.3 Command Wire Parity (Before vs After)

| Metric | Before (`6620bbf`) | After (`W14-CMD-CAP`) | Delta |
| :--- | :---: | :---: | :---: |
| `JavaCmdNode.children` capacity | `96` | **`128`** | `+32` |
| Wire-advertised Vanilla Java `26.3` commands (`CB_PLAY_COMMANDS`) | `93 / 94` (`98.94%`) | **`94 / 94` (`100.00%`)** | **`+1` (`/unpublish`)** |
| Runtime-dispatched Vanilla Java `26.3` commands | `94 / 94` (`100.00%`) | **`94 / 94` (`100.00%`)** | `0` |
| Total `CommandSpec` entries (`TOTAL_SPEC_COUNT`, incl. `lwversion`, `ops`, `perm`) | `96` | **`97`** | `+1` |
| `BUILTIN_SPEC_COUNT` (`command::spec_count()`) | `23` | `23` | `0` |

## 3. Mandatory Goose Gates

| # | Gate | Command | Result |
| :-: | :--- | :--- | :--- |
| 1 | Format check | `goose format --check src tests tools livingworld.goose` | **PASS** (exit 0, 0 diffs) |
| 2 | Check main | `goose check livingworld.goose` | **PASS** (exit 0, 0 errors, 0 warnings) |
| 3 | Check tests | `goose check tests/run_tests.goose` | **PASS** (exit 0, 0 errors, 0 warnings) |
| 4 | Run test suite | `goose run tests/run_tests.goose` (plus `tests/test_area11_commands.goose`) | **PASS** (`=== ALL TESTS PASSED ===`, `[PASS] test_area11_commands`, exit 0, 0 warnings) |
| 5 | Native build | `goose build -o .cache/tmp/W14-CMD-CAP/livingworld.exe livingworld.goose` | **PASS** (`built .cache/tmp/W14-CMD-CAP/livingworld.exe`, exit 0, 0 warnings; excluded from commit) |
