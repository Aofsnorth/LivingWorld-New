package org.bukkit.plugin;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import lw.jvmhost.HostContext;
import org.bukkit.event.Cancellable;
import org.bukkit.event.Event;
import org.bukkit.event.EventHandler;
import org.bukkit.event.EventPriority;
import org.bukkit.event.Listener;

/** Minimal Bukkit-compatible PluginManager dispatching real @EventHandler methods. */
public class PluginManager {
    private record RegisteredHandler(
            Plugin plugin,
            Listener listener,
            Method method,
            Class<?> eventClass,
            EventPriority priority,
            boolean ignoreCancelled) {}

    private final HostContext hostContext;
    private final Map<String, Plugin> plugins = new LinkedHashMap<>();
    private final List<RegisteredHandler> handlers = new ArrayList<>();
    private int lastHandlersInvoked;

    public PluginManager(HostContext hostContext) {
        this.hostContext = hostContext;
    }

    public void registerPlugin(Plugin plugin) {
        if (plugin != null) {
            plugins.put(plugin.getName().toLowerCase(Locale.ROOT), plugin);
        }
    }

    public void unregisterPlugin(Plugin plugin) {
        if (plugin == null) {
            return;
        }
        plugins.remove(plugin.getName().toLowerCase(Locale.ROOT));
        handlers.removeIf(h -> h.plugin() == plugin || h.plugin().getName().equalsIgnoreCase(plugin.getName()));
    }

    public Plugin getPlugin(String name) {
        if (name == null) {
            return null;
        }
        return plugins.get(name.toLowerCase(Locale.ROOT));
    }

    public Plugin[] getPlugins() {
        return plugins.values().toArray(new Plugin[0]);
    }

    public boolean isPluginEnabled(String name) {
        Plugin p = getPlugin(name);
        return p != null && p.isEnabled();
    }

    public void registerEvents(Listener listener, Plugin plugin) {
        if (listener == null || plugin == null) {
            throw new IllegalArgumentException("listener and plugin must be non-null");
        }
        for (Method method : listener.getClass().getDeclaredMethods()) {
            EventHandler ann = method.getAnnotation(EventHandler.class);
            if (ann == null) {
                continue;
            }
            Class<?>[] params = method.getParameterTypes();
            if (params.length != 1 || !Event.class.isAssignableFrom(params[0])) {
                hostContext.recordLog(
                        plugin.getName(),
                        "WARNING",
                        "Skipping invalid @EventHandler method: " + method.getName());
                continue;
            }
            method.setAccessible(true);
            handlers.add(new RegisteredHandler(
                    plugin, listener, method, params[0], ann.priority(), ann.ignoreCancelled()));
        }
        handlers.sort(Comparator.comparingInt(h -> h.priority().getSlot()));
    }

    public int countHandlersFor(Plugin plugin) {
        int count = 0;
        for (RegisteredHandler h : handlers) {
            if (h.plugin() == plugin) {
                count++;
            }
        }
        return count;
    }

    public void callEvent(Event event) {
        if (event == null) {
            return;
        }
        int invoked = 0;
        List<RegisteredHandler> snapshot = new ArrayList<>(handlers);
        for (RegisteredHandler h : snapshot) {
            if (!h.plugin().isEnabled()) {
                continue;
            }
            if (!h.eventClass().isInstance(event)) {
                continue;
            }
            if (h.ignoreCancelled() && event instanceof Cancellable c && c.isCancelled()) {
                continue;
            }
            try {
                h.method().invoke(h.listener(), event);
                invoked++;
            } catch (InvocationTargetException ex) {
                Throwable cause = ex.getCause() != null ? ex.getCause() : ex;
                hostContext.recordLog(
                        h.plugin().getName(),
                        "SEVERE",
                        "Exception in @EventHandler " + h.method().getName() + ": " + cause);
            } catch (Throwable t) {
                hostContext.recordLog(
                        h.plugin().getName(),
                        "SEVERE",
                        "Failed to invoke @EventHandler " + h.method().getName() + ": " + t);
            }
        }
        lastHandlersInvoked = invoked;
    }

    public int getLastHandlersInvoked() {
        return lastHandlersInvoked;
    }
}
