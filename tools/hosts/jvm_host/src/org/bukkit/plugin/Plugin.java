package org.bukkit.plugin;

import java.io.File;
import java.util.logging.Logger;
import org.bukkit.Server;
import org.bukkit.command.CommandExecutor;
import org.bukkit.configuration.FileConfiguration;

/** Minimal Bukkit-compatible Plugin lifecycle contract. */
public interface Plugin extends CommandExecutor {
    String getName();

    PluginDescriptionFile getDescription();

    File getDataFolder();

    FileConfiguration getConfig();

    Server getServer();

    Logger getLogger();

    boolean isEnabled();

    void onLoad();

    void onEnable();

    void onDisable();
}
