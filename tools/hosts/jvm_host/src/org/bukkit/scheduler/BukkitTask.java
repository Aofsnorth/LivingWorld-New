package org.bukkit.scheduler;

import org.bukkit.plugin.Plugin;

/** Handle returned by {@link BukkitScheduler} scheduling methods. */
public final class BukkitTask {
    private final int taskId;
    private final Plugin owner;
    private final Runnable task;
    private final boolean sync;
    private final long periodTicks;
    private long nextRunTick;
    private boolean cancelled;

    BukkitTask(int taskId, Plugin owner, Runnable task, boolean sync, long nextRunTick, long periodTicks) {
        this.taskId = taskId;
        this.owner = owner;
        this.task = task;
        this.sync = sync;
        this.nextRunTick = nextRunTick;
        this.periodTicks = periodTicks;
    }

    public int getTaskId() {
        return taskId;
    }

    public Plugin getOwner() {
        return owner;
    }

    public boolean isSync() {
        return sync;
    }

    public boolean isCancelled() {
        return cancelled;
    }

    public void cancel() {
        this.cancelled = true;
    }

    Runnable getRunnable() {
        return task;
    }

    long getPeriodTicks() {
        return periodTicks;
    }

    long getNextRunTick() {
        return nextRunTick;
    }

    void setNextRunTick(long nextRunTick) {
        this.nextRunTick = nextRunTick;
    }
}
