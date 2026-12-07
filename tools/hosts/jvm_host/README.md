# LivingWorld Executable JVM Sidecar Host (`lw.jvm_host`)

Zero-dependency, pure-Java sidecar runtime that compiles with standard OpenJDK (`javac`/`java`, no Maven/Gradle/JAR dependencies) and executes **real JVM plugin/mod JAR bytecode** over LivingWorld's exact ABI v1 binary IPC framing (`src/native/lw_ext_bridge.h`).

## Wire Framing (ABI v1)

- **Header:** 4-byte unsigned little-endian payload length (`1..16384` bytes, matching `LW_EXT_MAX_FRAME_BYTES`).
- **Payload:** Compact UTF-8 JSON object with **no trailing `\n`/`\r`** inside the framed length:
  ```json
  {"abi":1,"type":"<msg_type>","seq":1,"provider":"lw.jvm_host","body":{}}
  ```
- **Transports:** Binary `stdio` (default; plugin `System.out` is captured so stdout frames are never corrupted) and `--tcp host:port` (`--tcp 127.0.0.1:0` binds an ephemeral port and logs `LW_JVM_HOST_LISTENING <host>:<port>` to `stderr`).
- **Fault Handling:** Rejects `len == 0`, `len > 16384` (including `0xFFFFFFFF`), truncated headers/bodies, trailing newlines, invalid UTF-8, malformed JSON, and mismatched ABI versions with structured `error` frames and clean exit without crashing.

## Supported Ecosystem Adapters & Honest Boundaries

Each loaded JAR runs inside an isolated `URLClassLoader` (with JAR URL cache disabled so Windows file handles release cleanly on `unload_plugin` / `shutdown`).

| Ecosystem | Descriptor | Executed Entrypoint / Shims | Known Limitations (Reported Honestly) |
|---|---|---|---|
| **Bukkit / Spigot / Paper** | `plugin.yml` / `paper-plugin.yml` (+ optional `config.yml`) | `JavaPlugin` (`onLoad`, `onEnable`, `onDisable`, `getLogger`, `getServer`, `getCommand`, `getDataFolder`, `getConfig`), `PluginManager` (`@EventHandler` priority + `ignoreCancelled`), `PlayerJoinEvent`, `AsyncPlayerChatEvent`, `BlockBreakEvent`, `CommandSender`, `Player`, `PluginCommand`, `CommandExecutor`, `BukkitScheduler` (`runTask`, `runTaskLater`, `runTaskTimer`, `tick`) | Public API shim subset only; `org.bukkit.craftbukkit.*` / `net.minecraft.*` bytecode references emit structured `unsupported_*_bytecode` diagnostics. |
| **Fabric / Quilt** | `fabric.mod.json` / `quilt.mod.json` | `net.fabricmc.api.ModInitializer.onInitialize()` and `DedicatedServerModInitializer.onInitializeServer()` | Declared `mixins` / `accessWidener` and Mixin/NMS bytecode references emit structured `unsupported_mixin` / `unsupported_access_widener` diagnostics; vanilla Mixin transformation is not executed. |
| **Nukkit** | `plugin.yml` (`api` + `main`) | `cn.nukkit.plugin.PluginBase` (`onLoad`, `onEnable`, `onDisable`, `getLogger`, `getDescription`, `getDataFolder`) | Minimal lifecycle & logging shim; full Nukkit event/world APIs are planned for later phases. |
| **Forge / NeoForge** | `META-INF/mods.toml` / `META-INF/neoforge.mods.toml` | Scans JAR classes for `@Mod("<modId>")` (or explicit `mainClass`) and instantiates zero-arg entrypoint | Constructor injection (`IEventBus`/`ModContainer`), `[[mixins]]`, and missing Forge/NMS classes emit structured diagnostics instead of faking execution. |

## Supported RPC Message Types

- `hello` / `handshake` — host identity, Java version, ABI bounds, supported ecosystems & capabilities.
- `ping` — returns `pong` with `uptime_ms`, current `tick`, and `loaded_plugins`.
- `load_plugin` — `{"path": "/abs/path/to/plugin.jar", "ecosystem": "optional_hint"}` -> loads isolated `URLClassLoader`, executes real bytecode, returns metadata, `diagnostics`, `logs`, `messages`, `actions`.
- `unload_plugin` — `{"id": "<plugin_id>"}` -> calls `onDisable()`, cancels tasks, unregisters listeners/commands, closes `URLClassLoader`.
- `list_plugins` — lists currently loaded plugins/mods and counts.
- `dispatch_event` — `player_join`, `player_chat`, `block_break` -> returns mutated fields, `cancelled`, `handlers_invoked`, `messages`, `actions`, `logs`.
- `dispatch_command` — `{"sender": "Steve", "command": "/hello Alex"}` -> executes real `CommandExecutor.onCommand`, returns `handled`, `messages`, `actions`, `logs`.
- `tick` — `{"steps": 1}` -> advances deterministic `BukkitScheduler`, runs due tasks, returns `tasks_executed`, `pending_tasks`, `messages`, `actions`, `logs`.
- `shutdown` — unloads all plugins cleanly, emits `shutdown_ack`, and exits with code `0`.

## Build & Verification (No In-Repo Binaries)

Do **not** write `.class` or `.jar` files inside `tools/hosts/jvm_host/`. Compile into a temporary directory or run the self-contained verification suite:

```bash
py -X utf8 tools/hosts/jvm_host/test_jvm_host.py
```

Manual compilation example:

```bash
javac -encoding UTF-8 -d /tmp/lw_jvm_host $(find tools/hosts/jvm_host/src -name '*.java')
java -cp /tmp/lw_jvm_host lw.jvmhost.LivingWorldJvmHost
# Or TCP mode:
java -cp /tmp/lw_jvm_host lw.jvmhost.LivingWorldJvmHost --tcp 127.0.0.1:25590
```
