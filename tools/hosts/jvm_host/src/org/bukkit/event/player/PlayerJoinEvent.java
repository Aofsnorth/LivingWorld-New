package org.bukkit.event.player;

import org.bukkit.entity.Player;
import org.bukkit.event.Event;

/** Fired when a player joins the server. */
public class PlayerJoinEvent extends Event {
    private final Player player;
    private String joinMessage;

    public PlayerJoinEvent(Player player, String joinMessage) {
        super(false);
        this.player = player;
        this.joinMessage = joinMessage;
    }

    public Player getPlayer() {
        return player;
    }

    public String getJoinMessage() {
        return joinMessage;
    }

    public void setJoinMessage(String joinMessage) {
        this.joinMessage = joinMessage;
    }
}
