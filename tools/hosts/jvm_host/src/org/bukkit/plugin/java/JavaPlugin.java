package org.bukkit.plugin.java;

import java.io.File;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.logging.Logger;
import org.bukkit.Server;
import org.bukkit.command.Command;
import org.bukkit.command.CommandSender;
import org.bukkit.command.PluginCommand;
import org.bukkit.configuration.FileConfiguration;
import org.bukkit.plugin.PluginBase;
import org.bukkit.plugin.PluginDescriptionFile;

/** Minimal Bukkit-compatible JavaPlugin base class executed on real JAR bytecode. */
public abstract class JavaPlugin extends PluginBase {
    private Server server;
    private PluginDescriptionFile description;
    private File dataFolder;
    private Logger logger;
    private FileConfiguration config = new FileConfiguration();
    private boolean enabled;
    private final Map<String, PluginCommand> commands = new LinkedHashMap<>();

    public final void lwInit(
            Server server,
            PluginDescriptionFile description,
            File dataFolder,
            Logger logger,
            FileConfiguration initialConfig,
            Map<String, PluginCommand> registeredCommands) {
        this.server = server;
        this.description = description;
        this.dataFolder = dataFolder;
        this.logger = logger;
        if (initialConfig != null) {
            this.config = initialConfig;
        }
        this.commands.clear();
        if (registeredCommands != null) {
            for (Map.Entry<String, PluginCommand> entry : registeredCommands.entrySet()) {
                this.commands.put(entry.getKey().toLowerCase(Locale.ROOT), entry.getValue());
            }
        }
    }

    public final void lwSetEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    @Override
    public void onLoad() {}

    @Override
    public void onEnable() {}

    @Override
    public void onDisable() {}

    @Override
    public boolean onCommand(CommandSender sender, Command command, String label, String[] args) {
        return false;
    }

    @Override
    public final PluginDescriptionFile getDescription() {
        return description;
    }

    @Override
    public final Server getServer() {
        return server;
    }

    @Override
    public final Logger getLogger() {
        return logger;
    }

    @Override
    public final File getDataFolder() {
        return dataFolder;
    }

    @Override
    public final FileConfiguration getConfig() {
        return config;
    }

    public void saveDefaultConfig() {
        // Default config.yml from JAR is already preloaded into FileConfiguration on init.
    }

    public final PluginCommand getCommand(String name) {
        if (name == null) {
            return null;
        }
        return commands.get(name.toLowerCase(Locale.ROOT));
    }

    public final Map<String, PluginCommand> lwGetCommands() {
        return Collections.unmodifiableMap(commands);
    }

    @Override
    public final boolean isEnabled() {
        return enabled;
    }
}
