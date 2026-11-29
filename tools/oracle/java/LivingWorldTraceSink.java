import java.io.PrintWriter;
import java.lang.reflect.Field;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Set;

/** Bootstrap-visible JDK-only helper; called at packet enqueue in the vanilla listener. */
public final class LivingWorldTraceSink {
    private static final Set<String> PACKETS = Set.of(
        "minecraft:damage_event", "minecraft:hurt_animation", "minecraft:sound",
        "minecraft:sound_entity", "minecraft:set_health", "minecraft:set_entity_data",
        "minecraft:entity_event", "minecraft:set_entity_motion", "minecraft:player_combat_kill",
        "minecraft:player_position", "minecraft:set_time"
    );
    private static PrintWriter trace;

    public static void init(String output) throws Exception {
        trace = new PrintWriter(Files.newBufferedWriter(Path.of(output)), true);
    }

    public static void status(String message) { trace.println(message); }

    public static void record(Object listener, Object packet) {
        if (!listener.getClass().getName().equals("net.minecraft.server.network.ServerGamePacketListenerImpl")) return;
        try {
            Object type = packet.getClass().getMethod("type").invoke(packet);
            String id = type.getClass().getMethod("id").invoke(type).toString();
            if (id.equals("minecraft:bundle")) {
                for (Object sub : (Iterable<?>) packet.getClass().getMethod("subPackets").invoke(packet)) record(listener, sub);
                return;
            }
            if (!PACKETS.contains(id)) return;
            Field field = listener.getClass().getSuperclass().getDeclaredField("server");
            field.setAccessible(true);
            Object server = field.get(listener);
            int tick = (int) server.getClass().getMethod("getTickCount").invoke(server);
            Object player = listener.getClass().getMethod("getPlayer").invoke(listener);
            String name = player.getClass().getMethod("getScoreboardName").invoke(player).toString();
            trace.println(tick + "\t" + name + "\t" + id);
        } catch (Throwable ex) {
            trace.println("ERROR\t" + ex);
        }
    }
}
