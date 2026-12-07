package org.bukkit.event.player;

import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Set;
import org.bukkit.entity.Player;
import org.bukkit.event.Cancellable;
import org.bukkit.event.Event;

/** Fired when a player sends a chat message. */
public class AsyncPlayerChatEvent extends Event implements Cancellable {
    private final Player player;
    private String message;
    private String format;
    private final Set<Player> recipients;
    private boolean cancelled;

    public AsyncPlayerChatEvent(boolean async, Player player, String message, Set<Player> recipients) {
        super(async);
        this.player = player;
        this.message = message != null ? message : "";
        this.format = "<%1$s> %2$s";
        this.recipients = recipients != null ? new LinkedHashSet<>(recipients) : new LinkedHashSet<>();
    }

    public Player getPlayer() {
        return player;
    }

    public String getMessage() {
        return message;
    }

    public void setMessage(String message) {
        this.message = message != null ? message : "";
    }

    public String getFormat() {
        return format;
    }

    public void setFormat(String format) {
        if (format != null) {
            this.format = format;
        }
    }

    public Set<Player> getRecipients() {
        return Collections.unmodifiableSet(recipients);
    }

    @Override
    public boolean isCancelled() {
        return cancelled;
    }

    @Override
    public void setCancelled(boolean cancel) {
        this.cancelled = cancel;
    }
}
