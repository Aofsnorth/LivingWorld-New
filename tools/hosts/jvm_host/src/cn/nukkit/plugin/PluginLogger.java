package cn.nukkit.plugin;

import lw.jvmhost.HostContext;

/** Minimal Nukkit-compatible PluginLogger backed by {@link HostContext}. */
public class PluginLogger {
    private final String pluginName;
    private final HostContext hostContext;

    public PluginLogger(String pluginName, HostContext hostContext) {
        this.pluginName = pluginName;
        this.hostContext = hostContext;
    }

    public void info(String message) {
        hostContext.recordLog(pluginName, "INFO", message);
    }

    public void warning(String message) {
        hostContext.recordLog(pluginName, "WARNING", message);
    }

    public void error(String message) {
        hostContext.recordLog(pluginName, "ERROR", message);
    }

    public void debug(String message) {
        hostContext.recordLog(pluginName, "DEBUG", message);
    }
}
