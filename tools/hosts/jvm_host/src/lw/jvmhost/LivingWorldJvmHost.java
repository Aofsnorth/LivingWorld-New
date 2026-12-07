package lw.jvmhost;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLConnection;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.bukkit.Bukkit;
import org.bukkit.Server;
import org.bukkit.block.Block;
import org.bukkit.command.CommandSender;
import org.bukkit.entity.Player;
import org.bukkit.event.block.BlockBreakEvent;
import org.bukkit.event.player.AsyncPlayerChatEvent;
import org.bukkit.event.player.PlayerJoinEvent;

/**
 * Executable LivingWorld JVM Sidecar Host (ABI v1).
 *
 * <p>Speaks exact {@code src/native/lw_ext_bridge.h} framing (4-byte unsigned little-endian
 * length prefix {@code 1..16384} + compact UTF-8 JSON envelope without trailing newline) over:
 * <ul>
 *   <li>binary {@code stdio} (default)</li>
 *   <li>{@code --tcp host:port}</li>
 * </ul>
 * Loads and executes real JVM plugin/mod JAR bytecode using isolated per-artifact
 * {@link java.net.URLClassLoader} instances with zero external dependencies.
 */
public final class LivingWorldJvmHost {
    public static final String HOST_VERSION = "0.1.0";
    private static final int MAX_TICK_STEPS = 1000;

    private final long startedAtMs;
    private final HostContext hostContext;
    private final Server bukkitServer;
    private final PluginRegistry registry;
    private boolean shutdownRequested;

    public LivingWorldJvmHost(Path dataRoot, PrintStream stderrStream) {
        this.startedAtMs = System.currentTimeMillis();
        this.hostContext = new HostContext(stderrStream);
        this.bukkitServer = new Server(hostContext);
        Bukkit.setServer(bukkitServer);
        this.registry = new PluginRegistry(hostContext, bukkitServer, dataRoot);
    }

    public static void main(String[] args) {
        // Prevent Windows JAR file locking so unloaded plugin JARs can be replaced/deleted cleanly.
        URLConnection.setDefaultUseCaches("jar", false);

        String tcpSpec = null;
        Path dataRoot = Path.of(System.getProperty("java.io.tmpdir"), "lw_jvm_host_data");
        for (int i = 0; i < args.length; i++) {
            String arg = args[i];
            if ("--tcp".equals(arg) && i + 1 < args.length) {
                tcpSpec = args[++i];
            } else if (arg.startsWith("--tcp=")) {
                tcpSpec = arg.substring("--tcp=".length());
            } else if ("--data-dir".equals(arg) && i + 1 < args.length) {
                dataRoot = Path.of(args[++i]);
            } else if (arg.startsWith("--data-dir=")) {
                dataRoot = Path.of(arg.substring("--data-dir=".length()));
            } else if ("--help".equals(arg) || "-h".equals(arg)) {
                System.err.println("Usage: java lw.jvmhost.LivingWorldJvmHost [--tcp host:port] [--data-dir path]");
                System.exit(0);
            } else {
                System.err.println("Unknown argument: " + arg);
                System.exit(2);
            }
        }

        PrintStream rawErr = System.err;
        LivingWorldJvmHost host = new LivingWorldJvmHost(dataRoot, rawErr);

        try {
            if (tcpSpec != null) {
                System.setOut(host.hostContext.createCapturedStdout());
                host.runTcp(tcpSpec, rawErr);
            } else {
                // Reserve raw binary stdout exclusively for ABI v1 length-prefixed frames.
                InputStream rawIn = new BufferedInputStream(new FileInputStream(FileDescriptor.in));
                OutputStream rawOut = new BufferedOutputStream(new FileOutputStream(FileDescriptor.out));
                System.setOut(host.hostContext.createCapturedStdout());
                host.serveStream(rawIn, rawOut);
            }
        } catch (IOException ex) {
            rawErr.println("[lw.jvm_host] I/O terminated: " + ex.getMessage());
        } finally {
            host.registry.unloadAll();
        }
    }

    private void runTcp(String tcpSpec, PrintStream rawErr) throws IOException {
        int colon = tcpSpec.lastIndexOf(':');
        if (colon <= 0 || colon == tcpSpec.length() - 1) {
            throw new IllegalArgumentException("Expected --tcp host:port, got: " + tcpSpec);
        }
        String host = tcpSpec.substring(0, colon);
        int port = Integer.parseInt(tcpSpec.substring(colon + 1));
        InetAddress bindAddr = InetAddress.getByName(host);

        try (ServerSocket serverSocket = new ServerSocket(port, 4, bindAddr)) {
            int boundPort = serverSocket.getLocalPort();
            rawErr.println("LW_JVM_HOST_LISTENING " + bindAddr.getHostAddress() + ":" + boundPort);
            rawErr.flush();
            while (!shutdownRequested) {
                try (Socket client = serverSocket.accept()) {
                    client.setTcpNoDelay(true);
                    InputStream in = new BufferedInputStream(client.getInputStream());
                    OutputStream out = new BufferedOutputStream(client.getOutputStream());
                    serveStream(in, out);
                } catch (IOException clientEx) {
                    if (!shutdownRequested) {
                        rawErr.println("[lw.jvm_host] client closed: " + clientEx.getMessage());
                    }
                }
            }
        }
    }

    void serveStream(InputStream in, OutputStream out) throws IOException {
        while (!shutdownRequested) {
            FrameCodec.Envelope req;
            try {
                req = FrameCodec.readEnvelope(in);
            } catch (FrameCodec.FrameException ex) {
                try {
                    FrameCodec.writeError(out, 0L, ex.getCode(), ex.getMessage());
                } catch (IOException ignored) {
                    // Peer may have already closed its read side.
                }
                if (ex.isFatalStream()) {
                    return;
                }
                continue;
            }
            if (req == null) {
                return; // Clean EOF
            }
            dispatchRpc(req, out);
        }
    }

    private void dispatchRpc(FrameCodec.Envelope req, OutputStream out) throws IOException {
        String type = req.type();
        long seq = req.seq();
        Map<String, Object> body = req.body();

        switch (type) {
            case "hello", "handshake" -> handleHello(type, seq, out);
            case "ping" -> handlePing(seq, out);
            case "load_plugin" -> handleLoadPlugin(seq, body, out);
            case "unload_plugin" -> handleUnloadPlugin(seq, body, out);
            case "list_plugins" -> handleListPlugins(seq, out);
            case "dispatch_event" -> handleDispatchEvent(seq, body, out);
            case "dispatch_command" -> handleDispatchCommand(seq, body, out);
            case "tick" -> handleTick(seq, body, out);
            case "shutdown" -> handleShutdown(seq, out);
            default -> FrameCodec.writeError(out, seq, "unknown_message_type", "unsupported RPC type: " + type);
        }
    }

    private void handleHello(String reqType, long seq, OutputStream out) throws IOException {
        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("provider", FrameCodec.PROVIDER_ID);
        reply.put("host_version", HOST_VERSION);
        reply.put("abi", FrameCodec.ABI_VERSION);
        reply.put("java_version", System.getProperty("java.version", "unknown"));
        reply.put("max_frame_bytes", FrameCodec.MAX_FRAME_BYTES);
        reply.put("ecosystems", List.of(
                "bukkit", "spigot", "paper", "fabric", "quilt", "nukkit", "forge", "neoforge"));
        reply.put("capabilities", List.of(
                "bytecode_loading",
                "isolated_classloader",
                "events",
                "commands",
                "scheduler",
                "diagnostics",
                "stdio",
                "tcp"));
        FrameCodec.writeEnvelope(out, reqType, seq, reply);
    }

    private void handlePing(long seq, OutputStream out) throws IOException {
        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("uptime_ms", Math.max(0L, System.currentTimeMillis() - startedAtMs));
        reply.put("tick", bukkitServer.getScheduler().getCurrentTick());
        reply.put("loaded_plugins", registry.count());
        FrameCodec.writeEnvelope(out, "pong", seq, reply);
    }

    private void handleLoadPlugin(long seq, Map<String, Object> body, OutputStream out) throws IOException {
        String path = str(body.get("path"));
        String ecosystem = str(body.get("ecosystem"));
        Map<String, Object> res = registry.loadPlugin(path, ecosystem);
        FrameCodec.writeEnvelope(out, "load_plugin_result", seq, res);
    }

    private void handleUnloadPlugin(long seq, Map<String, Object> body, OutputStream out) throws IOException {
        String id = str(body.get("id"));
        if (id == null) {
            id = str(body.get("name"));
        }
        Map<String, Object> res = registry.unloadPlugin(id);
        FrameCodec.writeEnvelope(out, "unload_plugin_result", seq, res);
    }

    private void handleListPlugins(long seq, OutputStream out) throws IOException {
        List<Map<String, Object>> plugins = registry.listPlugins();
        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("count", plugins.size());
        reply.put("plugins", plugins);
        FrameCodec.writeEnvelope(out, "list_plugins_result", seq, reply);
    }

    private void handleDispatchEvent(long seq, Map<String, Object> body, OutputStream out) throws IOException {
        String eventName = str(body.get("event"));
        if (eventName == null || eventName.isBlank()) {
            FrameCodec.writeError(out, seq, "invalid_argument", "dispatch_event requires 'event'");
            return;
        }
        String normalized = eventName.toLowerCase(Locale.ROOT);
        String playerName = strOr(body.get("player"), "Player");
        String playerUuid = str(body.get("uuid"));
        Player player = bukkitServer.getOrCreatePlayer(playerName, playerUuid);

        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("event", normalized);

        switch (normalized) {
            case "player_join" -> {
                String joinMsg = strOr(body.get("join_message"), player.getName() + " joined the game");
                PlayerJoinEvent ev = new PlayerJoinEvent(player, joinMsg);
                bukkitServer.getPluginManager().callEvent(ev);
                reply.put("cancelled", false);
                reply.put("player", player.getName());
                reply.put("join_message", ev.getJoinMessage());
            }
            case "player_chat" -> {
                String message = strOr(body.get("message"), "");
                boolean async = boolOr(body.get("async"), true);
                AsyncPlayerChatEvent ev = new AsyncPlayerChatEvent(
                        async, player, message, Collections.emptySet());
                String fmt = str(body.get("format"));
                if (fmt != null) {
                    ev.setFormat(fmt);
                }
                bukkitServer.getPluginManager().callEvent(ev);
                reply.put("cancelled", ev.isCancelled());
                reply.put("player", player.getName());
                reply.put("message", ev.getMessage());
                reply.put("format", ev.getFormat());
            }
            case "block_break" -> {
                String world = strOr(body.get("world"), "world");
                int x = intOr(body.get("x"), 0);
                int y = intOr(body.get("y"), 64);
                int z = intOr(body.get("z"), 0);
                String blockType = str(body.get("block_type"));
                if (blockType == null) {
                    blockType = strOr(body.get("block"), "minecraft:stone");
                }
                Block block = new Block(world, x, y, z, blockType, hostContext);
                BlockBreakEvent ev = new BlockBreakEvent(block, player);
                ev.setDropItems(boolOr(body.get("drop_items"), true));
                ev.setExpToDrop(intOr(body.get("exp_to_drop"), 0));
                bukkitServer.getPluginManager().callEvent(ev);
                reply.put("cancelled", ev.isCancelled());
                reply.put("player", player.getName());
                reply.put("world", block.getWorldName());
                reply.put("x", x);
                reply.put("y", y);
                reply.put("z", z);
                reply.put("block_type", block.getTypeName());
                reply.put("drop_items", ev.isDropItems());
                reply.put("exp_to_drop", ev.getExpToDrop());
            }
            default -> {
                FrameCodec.writeError(out, seq, "unknown_event", "unsupported event type: " + eventName);
                return;
            }
        }

        HostContext.Snapshot snap = hostContext.drain();
        reply.put("handlers_invoked", bukkitServer.getPluginManager().getLastHandlersInvoked());
        reply.put("messages", snap.messages());
        reply.put("actions", snap.actions());
        reply.put("logs", snap.logs());
        FrameCodec.writeEnvelope(out, "event_result", seq, reply);
    }

    private void handleDispatchCommand(long seq, Map<String, Object> body, OutputStream out) throws IOException {
        String command = str(body.get("command"));
        if (command == null || command.isBlank()) {
            FrameCodec.writeError(out, seq, "invalid_argument", "dispatch_command requires 'command'");
            return;
        }
        String senderName = str(body.get("sender"));
        if (senderName == null) {
            senderName = str(body.get("player"));
        }
        CommandSender sender = (senderName == null || senderName.isBlank() || "CONSOLE".equalsIgnoreCase(senderName))
                ? bukkitServer.createConsoleSender()
                : bukkitServer.getOrCreatePlayer(senderName, str(body.get("uuid")));

        String label;
        String[] args;
        if (body.get("args") instanceof List<?> rawArgs) {
            String trimmed = command.trim();
            label = trimmed.startsWith("/") ? trimmed.substring(1).trim() : trimmed;
            List<String> list = new ArrayList<>(rawArgs.size());
            for (Object a : rawArgs) {
                list.add(String.valueOf(a));
            }
            args = list.toArray(new String[0]);
        } else {
            String trimmed = command.trim();
            if (trimmed.startsWith("/")) {
                trimmed = trimmed.substring(1).trim();
            }
            String[] parts = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+");
            if (parts.length == 0) {
                FrameCodec.writeError(out, seq, "invalid_argument", "empty command line");
                return;
            }
            label = parts[0];
            args = new String[parts.length - 1];
            System.arraycopy(parts, 1, args, 0, args.length);
        }

        boolean handled = bukkitServer.dispatchCommand(sender, label, args);
        HostContext.Snapshot snap = hostContext.drain();

        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("command", label);
        reply.put("label", label);
        reply.put("args", List.of(args));
        reply.put("sender", sender.getName());
        reply.put("handled", handled);
        reply.put("messages", snap.messages());
        reply.put("actions", snap.actions());
        reply.put("logs", snap.logs());
        FrameCodec.writeEnvelope(out, "command_result", seq, reply);
    }

    private void handleTick(long seq, Map<String, Object> body, OutputStream out) throws IOException {
        int steps = intOr(body.get("steps"), intOr(body.get("count"), 1));
        if (steps < 1 || steps > MAX_TICK_STEPS) {
            FrameCodec.writeError(
                    out, seq, "invalid_argument", "tick 'steps' must be in range 1.." + MAX_TICK_STEPS);
            return;
        }
        int totalExecuted = 0;
        for (int i = 0; i < steps; i++) {
            totalExecuted += bukkitServer.getScheduler().tick();
        }
        HostContext.Snapshot snap = hostContext.drain();

        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("tick", bukkitServer.getScheduler().getCurrentTick());
        reply.put("ticks_advanced", steps);
        reply.put("tasks_executed", totalExecuted);
        reply.put("pending_tasks", bukkitServer.getScheduler().getPendingTaskCount());
        reply.put("messages", snap.messages());
        reply.put("actions", snap.actions());
        reply.put("logs", snap.logs());
        FrameCodec.writeEnvelope(out, "tick_result", seq, reply);
    }

    private void handleShutdown(long seq, OutputStream out) throws IOException {
        List<String> unloaded = registry.unloadAll();
        HostContext.Snapshot snap = hostContext.drain();

        Map<String, Object> reply = new LinkedHashMap<>();
        reply.put("ok", true);
        reply.put("unloaded_plugins", unloaded);
        reply.put("logs", snap.logs());
        reply.put("messages", snap.messages());
        reply.put("actions", snap.actions());
        FrameCodec.writeEnvelope(out, "shutdown_ack", seq, reply);
        shutdownRequested = true;
    }

    private static String str(Object o) {
        return o != null ? String.valueOf(o) : null;
    }

    private static String strOr(Object o, String fallback) {
        return o != null ? String.valueOf(o) : fallback;
    }

    private static int intOr(Object o, int fallback) {
        if (o instanceof Number n) {
            return n.intValue();
        }
        if (o instanceof String s) {
            try {
                return Integer.parseInt(s.trim());
            } catch (NumberFormatException ignored) {
                return fallback;
            }
        }
        return fallback;
    }

    private static boolean boolOr(Object o, boolean fallback) {
        if (o instanceof Boolean b) {
            return b;
        }
        if (o instanceof String s) {
            return Boolean.parseBoolean(s.trim());
        }
        return fallback;
    }
}
