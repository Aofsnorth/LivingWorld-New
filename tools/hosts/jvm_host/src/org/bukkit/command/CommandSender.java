package org.bukkit.command;

/** Minimal Bukkit-compatible CommandSender contract. */
public interface CommandSender {
    String getName();

    void sendMessage(String message);

    default void sendMessage(String... messages) {
        if (messages == null) {
            return;
        }
        for (String msg : messages) {
            sendMessage(msg);
        }
    }

    default boolean hasPermission(String permission) {
        return true;
    }

    default boolean isOp() {
        return false;
    }
}
