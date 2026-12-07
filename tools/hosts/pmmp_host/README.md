# LivingWorld PocketMine-MP Sidecar Host (`lw.pmmp_host`)

Real executable **PHP 8.4** sidecar runtime for PocketMine-MP v5 (`api: 5.x`) plugins (Phase B of `plan/Add-Plugins.md`). Zero Composer or external PHP extension dependencies (`ext-yaml` and `ext-sockets` are not required).

## Files

- `pmmp_host.php` — CLI sidecar executable implementing `lw_ext_bridge.h` ABI v1 binary framing over `stdio` (default) or `--tcp host:port` (`stream_socket_server`).
- `shims.php` — Pure-PHP `plugin.yml` YAML parser, PSR-4 autoloader (`src-namespace-prefix` and root `src/`), folder & `phar://` loader, and PocketMine-MP v5 API shims.
- `test_pmmp_host.py` — End-to-end Python `unittest` suite spawning real PHP 8.4 subprocesses and generating temporary folder and `.phar` plugins inside `tempfile.TemporaryDirectory()`.

## ABI v1 Wire Framing (`src/native/lw_ext_bridge.h`)

- **Header:** 4-byte unsigned little-endian length prefix (`pack('V', len)` / `struct.pack('<I', len)`).
- **Allowed payload length:** `1..16384` bytes (`LW_EXT_MAX_FRAME_BYTES = 16384`).
- **Payload:** Compact UTF-8 JSON object (`JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE`) with **no trailing `\n` inside the length prefix**:
  ```json
  {"abi":1,"type":"<msg_type>","seq":1,"provider":"lw.pmmp_host","body":{}}
  ```
- **Framing errors:**
  - Recoverable (returns framed `error`, stream stays open): `len == 0` (`invalid_frame_length`), trailing `\n` (`trailing_newline`), invalid UTF-8 (`invalid_utf8`), malformed JSON (`malformed_json`), bad `abi` (`invalid_abi`), malformed envelope (`invalid_envelope`).
  - Fatal (returns framed `error` with `fatal: true`, exits `1`): `len > 16384` (`frame_too_large`), truncated header/body on EOF (`truncated_frame`).
- **Stdout isolation:** PHP errors route to `STDERR` and plugin dispatches run inside `ob_start()`/`ob_get_clean()` so stray plugin `echo`/`print` calls are forwarded to `STDERR` without corrupting binary frames on `STDOUT`.

## CLI Usage

```bash
# Default binary-framed stdio mode
php tools/hosts/pmmp_host/pmmp_host.php

# TCP server mode (prints "LISTENING <host>:<port>" to stderr)
php tools/hosts/pmmp_host/pmmp_host.php --tcp 127.0.0.1:0 --once

# Override default plugin data root directory
php tools/hosts/pmmp_host/pmmp_host.php --data-dir /path/to/plugin_data
```

## Supported ABI v1 RPC Messages

| Request `type` | Response `type` | Notes |
| --- | --- | --- |
| `hello` | `hello` | Reports `abi`, `provider` (`lw.pmmp_host`), `provider_id` (`5`), `php_version`, `pmmp_api`, `phar_supported`, `max_frame_bytes`. |
| `ping` | `pong` | Echoes optional `nonce` and `timestamp_ms`, plus current `tick` and `plugin_count`. |
| `load_plugin` | `load_plugin_result` | Loads a folder (`plugin.yml` + `src/`) or `.phar` archive (`phar://<path>/plugin.yml`); runs `onLoad()` and `onEnable()`. |
| `unload_plugin` | `unload_plugin_result` | Runs `onDisable()`, unregisters listeners & commands, cancels pending scheduled tasks. |
| `list_plugins` | `list_plugins_result` | Lists loaded plugins and metadata. |
| `dispatch_event` | `dispatch_event_result` | Supports `player_join`, `player_chat`, and `block_break` (flat or nested `body.data`), returning cancellation state, mutated fields, messages, broadcasts, and logs. |
| `dispatch_command` | `dispatch_command_result` | Dispatches commands and aliases with permission evaluation (including explicit `-perm` / `-prefix.*` deny overriding `is_op`). |
| `tick` | `tick_result` | Advances server tick (`steps` `1..1000`, default `1`) and executes due delayed/repeating tasks. |
| `shutdown` | `shutdown_result` | Unloads all remaining plugins in reverse load order and exits `0`. |

## PocketMine-MP v5 Shim Coverage

- `pocketmine\Server`
- `pocketmine\plugin\{Plugin, PluginBase, PluginDescription, PluginException, PluginLogger, PluginManager}`
- `pocketmine\event\{Event, EventPriority, Listener, Cancellable, CancellableTrait}`
- `pocketmine\event\player\{PlayerEvent, PlayerJoinEvent, PlayerChatEvent}`
- `pocketmine\event\block\{BlockEvent, BlockBreakEvent}`
- `pocketmine\player\Player`
- `pocketmine\command\{Command, CommandExecutor, CommandSender, ConsoleCommandSender}`
- `pocketmine\scheduler\{Task, TaskHandler, TaskScheduler, CancelTaskException}`
- `pocketmine\block\Block`, `pocketmine\world\Position`

Reflection-based `PluginManager::registerEvents()` scans public non-static single-parameter listener methods typed with `Event` subclasses and honors `@priority`, `@handleCancelled`, and `@notHandler` docblock annotations.

## Verification

```bash
php -l tools/hosts/pmmp_host/shims.php
php -l tools/hosts/pmmp_host/pmmp_host.php
py -X utf8 tools/hosts/pmmp_host/test_pmmp_host.py -v
```

> **Artifact hygiene:** Never commit `.phar`, `.exe`, `.dll`, or `.bin` files into this directory. `test_pmmp_host.py` builds its test `.phar` using `php -d phar.readonly=0` inside `tempfile.TemporaryDirectory()` and closes the PHP subprocess before cleanup so Windows releases open `.phar` handles.

## Known Scope / Limitations

- Covers the core PocketMine-MP v5 lifecycle, events (`player_join`, `player_chat`, `block_break`), commands, permissions, and tick scheduler. World chunk mutation, entities, inventories, networking, and AsyncTask worker pools are out of scope for this sidecar host.
- PHP cannot unload declared classes from an active process; `unload_plugin` cleanly disables the plugin and removes its listeners, commands, and tasks, while reloading a modified version of the same class requires restarting the sidecar process.
