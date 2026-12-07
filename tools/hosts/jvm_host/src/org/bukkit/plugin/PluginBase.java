package org.bukkit.plugin;

/** Abstract base implementation of {@link Plugin} matching Bukkit's hierarchy. */
public abstract class PluginBase implements Plugin {
    @Override
    public final String getName() {
        return getDescription().getName();
    }

    @Override
    public final boolean equals(Object obj) {
        if (this == obj) {
            return true;
        }
        if (!(obj instanceof Plugin other)) {
            return false;
        }
        return getName().equals(other.getName());
    }

    @Override
    public final int hashCode() {
        return getName().hashCode();
    }
}
