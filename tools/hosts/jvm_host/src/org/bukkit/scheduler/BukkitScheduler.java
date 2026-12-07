package org.bukkit.scheduler;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import lw.jvmhost.HostContext;
import org.bukkit.plugin.Plugin;

/** Deterministic tick-driven BukkitScheduler supporting immediate, delayed, and repeating tasks. */
public class BukkitScheduler {
    private final HostContext hostContext;
    private final AtomicInteger nextTaskId = new AtomicInteger(1);
    private final List<BukkitTask> tasks = new ArrayList<>();
    private long currentTick;

    public BukkitScheduler(HostContext hostContext) {
        this.hostContext = hostContext;
    }

    public BukkitTask runTask(Plugin plugin, Runnable task) {
        return runTaskLater(plugin, task, 0L);
    }

    public BukkitTask runTaskLater(Plugin plugin, Runnable task, long delayTicks) {
        if (plugin == null || task == null) {
            throw new IllegalArgumentException("plugin and task must be non-null");
        }
        long clamped = Math.max(1L, delayTicks);
        BukkitTask scheduled = new BukkitTask(
                nextTaskId.getAndIncrement(), plugin, task, true, currentTick + clamped, 0L);
        tasks.add(scheduled);
        return scheduled;
    }

    public BukkitTask runTaskTimer(Plugin plugin, Runnable task, long delayTicks, long periodTicks) {
        if (plugin == null || task == null) {
            throw new IllegalArgumentException("plugin and task must be non-null");
        }
        long firstDelay = Math.max(1L, delayTicks);
        long clampedPeriod = Math.max(1L, periodTicks);
        BukkitTask scheduled = new BukkitTask(
                nextTaskId.getAndIncrement(), plugin, task, true, currentTick + firstDelay, clampedPeriod);
        tasks.add(scheduled);
        return scheduled;
    }

    public void cancelTask(int taskId) {
        for (BukkitTask t : tasks) {
            if (t.getTaskId() == taskId) {
                t.cancel();
            }
        }
    }

    public void cancelTasks(Plugin plugin) {
        if (plugin == null) {
            return;
        }
        for (BukkitTask t : tasks) {
            if (t.getOwner() == plugin || t.getOwner().getName().equalsIgnoreCase(plugin.getName())) {
                t.cancel();
            }
        }
        tasks.removeIf(BukkitTask::isCancelled);
    }

    /** Advances the scheduler by exactly 1 server tick and executes all due tasks. */
    public int tick() {
        currentTick++;
        int executed = 0;
        List<BukkitTask> due = new ArrayList<>();
        Iterator<BukkitTask> it = tasks.iterator();
        while (it.hasNext()) {
            BukkitTask t = it.next();
            if (t.isCancelled() || !t.getOwner().isEnabled()) {
                it.remove();
                continue;
            }
            if (t.getNextRunTick() <= currentTick) {
                due.add(t);
                if (t.getPeriodTicks() > 0L) {
                    t.setNextRunTick(currentTick + t.getPeriodTicks());
                } else {
                    it.remove();
                }
            }
        }
        for (BukkitTask t : due) {
            if (t.isCancelled() || !t.getOwner().isEnabled()) {
                continue;
            }
            try {
                t.getRunnable().run();
                executed++;
            } catch (Throwable err) {
                hostContext.recordLog(
                        t.getOwner().getName(),
                        "SEVERE",
                        "Exception in scheduled task #" + t.getTaskId() + ": " + err);
            }
        }
        return executed;
    }

    public long getCurrentTick() {
        return currentTick;
    }

    public int getPendingTaskCount() {
        tasks.removeIf(BukkitTask::isCancelled);
        return tasks.size();
    }
}
