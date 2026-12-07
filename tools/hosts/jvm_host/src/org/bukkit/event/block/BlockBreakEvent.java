package org.bukkit.event.block;

import org.bukkit.block.Block;
import org.bukkit.entity.Player;
import org.bukkit.event.Cancellable;
import org.bukkit.event.Event;

/** Fired when a player breaks a block. */
public class BlockBreakEvent extends Event implements Cancellable {
    private final Block block;
    private final Player player;
    private boolean dropItems = true;
    private int expToDrop;
    private boolean cancelled;

    public BlockBreakEvent(Block block, Player player) {
        super(false);
        this.block = block;
        this.player = player;
    }

    public Block getBlock() {
        return block;
    }

    public Player getPlayer() {
        return player;
    }

    public int getBlockX() {
        return block.getX();
    }

    public int getBlockY() {
        return block.getY();
    }

    public int getBlockZ() {
        return block.getZ();
    }

    public String getBlockType() {
        return block.getTypeName();
    }

    public boolean isDropItems() {
        return dropItems;
    }

    public void setDropItems(boolean dropItems) {
        this.dropItems = dropItems;
    }

    public int getExpToDrop() {
        return expToDrop;
    }

    public void setExpToDrop(int expToDrop) {
        this.expToDrop = Math.max(0, expToDrop);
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
