package org.bukkit.entity;

import java.util.UUID;
import org.bukkit.command.CommandSender;

/** Minimal Bukkit-compatible Player contract. */
public interface Player extends CommandSender {
    @Override
    String getName();

    UUID getUniqueId();

    @Override
    void sendMessage(String message);

    boolean performCommand(String command);

    default void kickPlayer(String message) {
        sendMessage("[KICK] " + (message != null ? message : ""));
    }
}
