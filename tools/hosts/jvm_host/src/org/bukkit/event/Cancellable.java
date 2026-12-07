package org.bukkit.event;

/** Bukkit interface for events whose outcome can be cancelled by listeners. */
public interface Cancellable {
    boolean isCancelled();

    void setCancelled(boolean cancel);
}
