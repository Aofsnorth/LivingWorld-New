package cn.nukkit.plugin;

import java.io.File;

/** Minimal Nukkit-compatible PluginBase executed on real JAR bytecode. */
public abstract class PluginBase implements Plugin {
    private PluginDescription description;
    private PluginLogger logger;
    private File dataFolder;
    private boolean enabled;

    public final void lwInit(PluginDescription description, PluginLogger logger, File dataFolder) {
        this.description = description;
        this.logger = logger;
        this.dataFolder = dataFolder;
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
    public final String getName() {
        return description.getName();
    }

    @Override
    public final PluginDescription getDescription() {
        return description;
    }

    @Override
    public final PluginLogger getLogger() {
        return logger;
    }

    @Override
    public final File getDataFolder() {
        return dataFolder;
    }

    @Override
    public final boolean isEnabled() {
        return enabled;
    }
}
