package org.bukkit;

import java.util.logging.Logger;
import org.bukkit.plugin.PluginManager;
import org.bukkit.scheduler.BukkitScheduler;

/** Static Bukkit convenience facade delegating to the active sidecar {@link Server}. */
public final class Bukkit {
    private static Server server;

    private Bukkit() {}

    public static void setServer(Server s) {
        server = s;
    }

    public static Server getServer() {
        return server;
    }

    public static PluginManager getPluginManager() {
        return server != null ? server.getPluginManager() : null;
    }

    public static BukkitScheduler getScheduler() {
        return server != null ? server.getScheduler() : null;
    }

    public static Logger getLogger() {
        return server != null ? server.getLogger() : Logger.getGlobal();
    }

    public static int broadcastMessage(String message) {
        return server != null ? server.broadcastMessage(message) : 0;
    }
}
