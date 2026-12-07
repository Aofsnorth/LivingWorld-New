package cn.nukkit.plugin;

import java.util.Collections;
import java.util.List;

/** Parsed Nukkit {@code plugin.yml} metadata descriptor. */
public final class PluginDescription {
    private final String name;
    private final String version;
    private final String main;
    private final List<String> api;
    private final String description;

    public PluginDescription(String name, String version, String main, List<String> api, String description) {
        this.name = name;
        this.version = version != null ? version : "0.0.0";
        this.main = main;
        this.api = api != null ? List.copyOf(api) : Collections.emptyList();
        this.description = description != null ? description : "";
    }

    public String getName() {
        return name;
    }

    public String getVersion() {
        return version;
    }

    public String getMain() {
        return main;
    }

    public List<String> getCompatibleApis() {
        return api;
    }

    public String getDescription() {
        return description;
    }

    public String getFullName() {
        return name + " v" + version;
    }
}
