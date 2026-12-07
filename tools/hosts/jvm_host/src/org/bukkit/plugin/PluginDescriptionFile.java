package org.bukkit.plugin;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Parsed descriptor for Bukkit / Spigot / Paper {@code plugin.yml}. */
public final class PluginDescriptionFile {
    private final String name;
    private final String version;
    private final String main;
    private final String apiVersion;
    private final String description;
    private final List<String> authors;
    private final Map<String, Map<String, Object>> commands;

    public PluginDescriptionFile(
            String name,
            String version,
            String main,
            String apiVersion,
            String description,
            List<String> authors,
            Map<String, Map<String, Object>> commands) {
        this.name = name;
        this.version = version != null ? version : "0.0.0";
        this.main = main;
        this.apiVersion = apiVersion;
        this.description = description != null ? description : "";
        this.authors = authors != null ? List.copyOf(authors) : Collections.emptyList();
        this.commands = commands != null
                ? Collections.unmodifiableMap(new LinkedHashMap<>(commands))
                : Collections.emptyMap();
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

    public String getAPIVersion() {
        return apiVersion;
    }

    public String getDescription() {
        return description;
    }

    public List<String> getAuthors() {
        return authors;
    }

    public Map<String, Map<String, Object>> getCommands() {
        return commands;
    }

    public String getFullName() {
        return name + " v" + version;
    }
}
