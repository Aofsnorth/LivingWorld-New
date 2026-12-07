package org.bukkit;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.logging.Logger;
import lw.jvmhost.HostContext;
import org.bukkit.command.CommandSender;
import org.bukkit.command.PluginCommand;
import org.bukkit.entity.Player;
import org.bukkit.plugin.Plugin;
import org.bukkit.plugin.PluginManager;
import org.bukkit.scheduler.BukkitScheduler;

/** Minimal Bukkit-compatible Server shim backed by LivingWorld's HostContext. */
public class Server {
    private final HostContext hostContext;
    private final PluginManager pluginManager;
    private final BukkitScheduler scheduler;
    private final Logger logger;
    private final Map<String, PluginCommand> commandMap = new LinkedHashMap<>();
    private final Map<String, Player> onlinePlayers = new LinkedHashMap<>();

    public Server(HostContext hostContext) {
        this.hostContext = hostContext;
        this.pluginManager = new PluginManager(hostContext);
        this.scheduler = new BukkitScheduler(hostContext);
        this.logger = hostContext.createLogger("Server");
    }

    public String getName() {
        return "LivingWorld-JvmHost";
    }

    public String getVersion() {
        return "1.21-LW-JVM-0.1.0";
    }

    public String getBukkitVersion() {
        return "1.21-R0.1-SNAPSHOT";
    }

    public PluginManager getPluginManager() {
        return pluginManager;
    }

    public BukkitScheduler getScheduler() {
        return scheduler;
    }

    public Logger getLogger() {
        return logger;
    }

    public int broadcastMessage(String message) {
        hostContext.recordBroadcast(message);
        return Math.max(1, onlinePlayers.size());
    }

    public void registerCommand(PluginCommand cmd) {
        if (cmd == null) {
            return;
        }
        String key = cmd.getName().toLowerCase(Locale.ROOT);
        commandMap.put(key, cmd);
        String namespaced = cmd.getPlugin().getName().toLowerCase(Locale.ROOT) + ":" + key;
        commandMap.put(namespaced, cmd);
        for (String alias : cmd.getAliases()) {
            commandMap.putIfAbsent(alias.toLowerCase(Locale.ROOT), cmd);
        }
    }

    public void unregisterCommands(Plugin plugin) {
        if (plugin == null) {
            return;
        }
        commandMap.entrySet().removeIf(
                e -> e.getValue().getPlugin() == plugin
                        || e.getValue().getPlugin().getName().equalsIgnoreCase(plugin.getName()));
    }

    public PluginCommand getPluginCommand(String name) {
        if (name == null) {
            return null;
        }
        String clean = name.startsWith("/") ? name.substring(1) : name;
        return commandMap.get(clean.toLowerCase(Locale.ROOT));
    }

    public boolean dispatchCommand(CommandSender sender, String commandLine) {
        if (commandLine == null) {
            return false;
        }
        String trimmed = commandLine.trim();
        if (trimmed.startsWith("/")) {
            trimmed = trimmed.substring(1).trim();
        }
        if (trimmed.isEmpty()) {
            return false;
        }
        String[] parts = trimmed.split("\\s+");
        String label = parts[0];
        String[] args = parts.length > 1 ? Arrays.copyOfRange(parts, 1, parts.length) : new String[0];
        return dispatchCommand(sender, label, args);
    }

    public boolean dispatchCommand(CommandSender sender, String label, String[] args) {
        PluginCommand cmd = getPluginCommand(label);
        if (cmd == null) {
            return false;
        }
        try {
            return cmd.execute(sender, label, args != null ? args : new String[0]);
        } catch (Throwable t) {
            hostContext.recordLog(
                    cmd.getPlugin().getName(),
                    "SEVERE",
                    "Exception executing command /" + label + ": " + t);
            return false;
        }
    }

    public Player getOrCreatePlayer(String name, String uuidStr) {
        String safeName = (name != null && !name.isEmpty()) ? name : "Player";
        UUID uuid;
        if (uuidStr != null && !uuidStr.isEmpty()) {
            try {
                uuid = UUID.fromString(uuidStr);
            } catch (IllegalArgumentException ignored) {
                uuid = UUID.nameUUIDFromBytes(("OfflinePlayer:" + safeName).getBytes(StandardCharsets.UTF_8));
            }
        } else {
            uuid = UUID.nameUUIDFromBytes(("OfflinePlayer:" + safeName).getBytes(StandardCharsets.UTF_8));
        }
        final UUID resolvedUuid = uuid;
        return onlinePlayers.computeIfAbsent(safeName.toLowerCase(Locale.ROOT), k -> new SidecarPlayer(safeName, resolvedUuid));
    }

    public Player getPlayer(String name) {
        if (name == null) {
            return null;
        }
        return onlinePlayers.get(name.toLowerCase(Locale.ROOT));
    }

    public Collection<Player> getOnlinePlayers() {
        return Collections.unmodifiableCollection(onlinePlayers.values());
    }

    public CommandSender createConsoleSender() {
        return new CommandSender() {
            @Override
            public String getName() {
                return "CONSOLE";
            }

            @Override
            public void sendMessage(String message) {
                hostContext.recordMessage("CONSOLE", message);
            }

            @Override
            public boolean isOp() {
                return true;
            }
        };
    }

    private final class SidecarPlayer implements Player {
        private final String name;
        private final UUID uuid;

        SidecarPlayer(String name, UUID uuid) {
            this.name = name;
            this.uuid = uuid;
        }

        @Override
        public String getName() {
            return name;
        }

        @Override
        public UUID getUniqueId() {
            return uuid;
        }

        @Override
        public void sendMessage(String message) {
            hostContext.recordMessage(name, message);
        }

        @Override
        public boolean performCommand(String command) {
            Map<String, Object> fields = new LinkedHashMap<>();
            fields.put("player", name);
            fields.put("command", command);
            hostContext.recordAction("perform_command", fields);
            return dispatchCommand(this, command);
        }

        @Override
        public void kickPlayer(String message) {
            Map<String, Object> fields = new LinkedHashMap<>();
            fields.put("player", name);
            fields.put("reason", message != null ? message : "");
            hostContext.recordAction("kick_player", fields);
        }
    }
}
