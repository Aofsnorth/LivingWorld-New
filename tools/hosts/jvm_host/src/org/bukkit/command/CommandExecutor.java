package org.bukkit.command;

/** Minimal Bukkit-compatible CommandExecutor contract. */
public interface CommandExecutor {
    boolean onCommand(CommandSender sender, Command command, String label, String[] args);
}
