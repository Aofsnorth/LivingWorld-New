package cn.nukkit.plugin;

import java.io.File;

/** Minimal Nukkit-compatible Plugin lifecycle contract. */
public interface Plugin {
    String getName();

    PluginDescription getDescription();

    PluginLogger getLogger();

    File getDataFolder();

    boolean isEnabled();

    void onLoad();

    void onEnable();

    void onDisable();
}
