package org.bukkit.command;

import java.util.List;
import org.bukkit.plugin.Plugin;

/** Minimal Bukkit-compatible PluginCommand bound to a owning Plugin and CommandExecutor. */
public final class PluginCommand extends Command {
    private final Plugin owningPlugin;
    private CommandExecutor executor;

    public PluginCommand(
            String name,
            Plugin owner,
            String description,
            String usageMessage,
            List<String> aliases) {
        super(name, description, usageMessage, aliases);
        this.owningPlugin = owner;
        this.executor = owner;
    }

    public Plugin getPlugin() {
        return owningPlugin;
    }

    public void setExecutor(CommandExecutor executor) {
        this.executor = executor != null ? executor : owningPlugin;
    }

    public CommandExecutor getExecutor() {
        return executor;
    }

    @Override
    public boolean execute(CommandSender sender, String commandLabel, String[] args) {
        if (!owningPlugin.isEnabled()) {
            return false;
        }
        CommandExecutor target = executor != null ? executor : owningPlugin;
        return target.onCommand(sender, this, commandLabel, args != null ? args : new String[0]);
    }
}
