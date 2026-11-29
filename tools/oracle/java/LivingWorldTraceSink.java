import java.io.PrintWriter;
import java.lang.reflect.Field;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Set;
import java.util.StringJoiner;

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

    private static Object call(Object target, String method) throws ReflectiveOperationException {
        return target.getClass().getMethod(method).invoke(target);
    }

    private static String vector(Object vector) throws ReflectiveOperationException {
        return call(vector, "x") + "," + call(vector, "y") + "," + call(vector, "z");
    }

    // Record actual packet objects before encoding; no guessed metadata layout.
    private static String details(String id, Object packet) throws ReflectiveOperationException {
        if (id.equals("minecraft:set_entity_data")) {
            StringJoiner fields = new StringJoiner(",");
            for (Object item : (Iterable<?>) call(packet, "packedItems")) {
                Object value = call(item, "value");
                String encoded = value instanceof Number ? value.toString() : value.getClass().getSimpleName();
                fields.add(call(item, "id") + ":" + encoded);
            }
            return "entity=" + call(packet, "id") + ";fields=" + fields;
        }
        if (id.equals("minecraft:damage_event")) {
            return "entity=" + call(packet, "entityId") + ";cause=" + call(packet, "sourceCauseId")
                + ";direct=" + call(packet, "sourceDirectId");
        }
        if (id.equals("minecraft:set_entity_motion")) {
            return "entity=" + call(packet, "id") + ";motion=" + vector(call(packet, "movement"));
        }
        return "";
    }

    // Observe the actual player tick phases independently of world freeze/step.
    public static void recordState(Object player, String phase) {
        try {
            Object server = call(call(player, "level"), "getServer");
            trace.println("STATE\t" + call(server, "getTickCount") + "\t" + call(player, "getScoreboardName")
                + "\t" + phase + "\tentity=" + call(player, "getId")
                + ";health=" + call(player, "getHealth") + ";absorption=" + call(player, "getAbsorptionAmount")
                + ";air=" + call(player, "getAirSupply") + ";fireTicks=" + call(player, "getRemainingFireTicks")
                + ";onFire=" + call(player, "isOnFire") + ";inLava=" + call(player, "isInLava")
                + ";pos=" + call(player, "getX") + "," + call(player, "getY") + "," + call(player, "getZ")
                + ";motion=" + vector(call(player, "getDeltaMovement")));
        } catch (Throwable ex) {
            trace.println("ERROR\t" + ex);
        }
    }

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
            trace.println(tick + "\t" + name + "\t" + id + "\t" + details(id, packet));
        } catch (Throwable ex) {
            trace.println("ERROR\t" + ex);
        }
    }
}
