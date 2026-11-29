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
        "minecraft:player_position", "minecraft:set_time", "minecraft:update_mob_effect",
        "minecraft:remove_mob_effect", "minecraft:update_attributes"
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

    private static String effectName(Object holder) throws ReflectiveOperationException {
        return call(holder, "unwrapKey").toString();
    }

    private static String metadataValue(Object value) throws ReflectiveOperationException {
        if (value instanceof Number) return value.toString();
        if (value instanceof java.util.List<?> list) {
            StringJoiner items = new StringJoiner("|", "[", "]");
            for (Object item : list) {
                if (item.getClass().getName().equals("net.minecraft.core.particles.ColorParticleOption")) {
                    Field color = item.getClass().getDeclaredField("color");
                    color.setAccessible(true);
                    items.add("ColorParticleOption:" + Integer.toHexString(color.getInt(item)));
                } else items.add(item.getClass().getSimpleName());
            }
            return items.toString();
        }
        return value.getClass().getSimpleName();
    }

    // Record actual packet objects before encoding; no guessed metadata layout.
    private static String details(String id, Object packet) throws ReflectiveOperationException {
        if (id.equals("minecraft:set_entity_data")) {
            StringJoiner fields = new StringJoiner(",");
            for (Object item : (Iterable<?>) call(packet, "packedItems")) {
                Object value = call(item, "value");
                String encoded = metadataValue(value);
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
        if (id.equals("minecraft:set_health")) {
            return "health=" + call(packet, "getHealth") + ";food=" + call(packet, "getFood")
                + ";saturation=" + call(packet, "getSaturation");
        }
        if (id.equals("minecraft:update_mob_effect")) {
            return "entity=" + call(packet, "getEntityId") + ";effect=" + effectName(call(packet, "getEffect"))
                + ";amp=" + call(packet, "getEffectAmplifier") + ";duration=" + call(packet, "getEffectDurationTicks")
                + ";visible=" + call(packet, "isEffectVisible") + ";ambient=" + call(packet, "isEffectAmbient")
                + ";icon=" + call(packet, "effectShowsIcon") + ";blend=" + call(packet, "shouldBlend");
        }
        if (id.equals("minecraft:remove_mob_effect")) {
            return "entity=" + call(packet, "entityId") + ";effect=" + effectName(call(packet, "effect"));
        }
        return "";
    }

    /** Exact EffectCommands.giveEffect entry/normal return, not a client timestamp. */
    public static void recordEffectCommand(Object source, Object targets, Object effect, String phase) {
        try {
            Object server = call(source, "getServer");
            for (Object target : (Iterable<?>) targets) {
                if (!target.getClass().getName().equals("net.minecraft.server.level.ServerPlayer")) continue;
                trace.println("EFFECT_COMMAND\t" + call(server, "getTickCount") + "\t"
                    + call(target, "getScoreboardName") + "\t" + phase + "\teffect=" + effectName(effect)
                    + ";health=" + call(target, "getHealth") + ";absorption=" + call(target, "getAbsorptionAmount"));
            }
        } catch (Throwable ex) {
            trace.println("ERROR\t" + ex);
        }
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
