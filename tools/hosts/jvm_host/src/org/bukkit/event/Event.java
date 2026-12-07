package org.bukkit.event;

/** Minimal Bukkit-compatible Event base class. */
public abstract class Event {
    private final boolean async;

    protected Event() {
        this(false);
    }

    protected Event(boolean isAsync) {
        this.async = isAsync;
    }

    public String getEventName() {
        return getClass().getSimpleName();
    }

    public final boolean isAsynchronous() {
        return async;
    }
}
