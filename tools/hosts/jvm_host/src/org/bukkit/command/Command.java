package org.bukkit.command;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Minimal Bukkit-compatible Command base class. */
public abstract class Command {
    private final String name;
    private String description;
    private String usageMessage;
    private String permission;
    private final List<String> aliases;

    protected Command(String name) {
        this(name, "", "/" + name, Collections.emptyList());
    }

    protected Command(String name, String description, String usageMessage, List<String> aliases) {
        this.name = name;
        this.description = description != null ? description : "";
        this.usageMessage = usageMessage != null ? usageMessage : ("/" + name);
        this.aliases = aliases != null ? new ArrayList<>(aliases) : new ArrayList<>();
    }

    public abstract boolean execute(CommandSender sender, String commandLabel, String[] args);

    public String getName() {
        return name;
    }

    public String getDescription() {
        return description;
    }

    public void setDescription(String description) {
        this.description = description != null ? description : "";
    }

    public String getUsage() {
        return usageMessage;
    }

    public void setUsage(String usage) {
        this.usageMessage = usage != null ? usage : "";
    }

    public String getPermission() {
        return permission;
    }

    public void setPermission(String permission) {
        this.permission = permission;
    }

    public List<String> getAliases() {
        return Collections.unmodifiableList(aliases);
    }
}
