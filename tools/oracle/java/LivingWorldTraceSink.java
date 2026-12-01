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
        "minecraft:remove_mob_effect", "minecraft:update_attributes",
        "minecraft:respawn", "minecraft:add_entity", "minecraft:remove_entities",
        "minecraft:waypoint", "minecraft:chunk_batch_finished"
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

    private static String position(Object player) throws ReflectiveOperationException {
        return call(player, "getX") + "," + call(player, "getY") + "," + call(player, "getZ");
    }

    private static Object field(Object target, String name) throws ReflectiveOperationException {
        return target.getClass().getField(name).get(target);
    }

    private static Object listenerField(Object listener, String name) throws ReflectiveOperationException {
        Field f = listener.getClass().getDeclaredField(name);
        f.setAccessible(true);
        return f.get(listener);
    }

    private static String inputFlags(Object input) throws ReflectiveOperationException {
        StringJoiner flags = new StringJoiner(",");
        for (String flag : new String[]{"forward", "backward", "left", "right", "jump", "shift", "sprint"}) {
            flags.add(flag + ":" + call(input, flag));
        }
        return flags.toString();
    }

    // Cached entity fluid heights, not a geometric surface reconstruction.
    private static String movementState(Object player) throws ReflectiveOperationException {
        Object abilities = call(player, "getAbilities");
        ClassLoader loader = player.getClass().getClassLoader();
        Class<?> tags = Class.forName("net.minecraft.tags.FluidTags", false, loader);
        Class<?> tagKey = Class.forName("net.minecraft.tags.TagKey", false, loader);
        var height = player.getClass().getMethod("getFluidHeight", tagKey);
        return ";onGround=" + call(player, "onGround")
            + ";mode=" + call(call(player, "gameMode"), "getName")
            + ";flying=" + field(abilities, "flying") + ";mayfly=" + field(abilities, "mayfly")
            + ";syncVelocity=" + field(player, "syncVelocity")
            + ";inWater=" + call(player, "isInWater") + ";swimming=" + call(player, "isSwimming")
            + ";waterHeight=" + height.invoke(player, tags.getField("WATER").get(null))
            + ";lavaHeight=" + height.invoke(player, tags.getField("LAVA").get(null))
            + ";horizontalCollision=" + field(player, "horizontalCollision")
            + ";verticalCollision=" + field(player, "verticalCollision")
            + ";verticalCollisionBelow=" + field(player, "verticalCollisionBelow")
            + ";lastInput=" + inputFlags(call(player, "getLastClientInput"));
    }

    // Main-thread handler boundaries only. The network-thread entry may just
    // schedule work and throw; it must not be counted as processed input.
    public static void recordInput(Object listener, Object packet, String phase) {
        try {
            Field serverField = listener.getClass().getSuperclass().getDeclaredField("server");
            serverField.setAccessible(true);
            Object server = serverField.get(listener);
            if (!(Boolean) call(server, "isSameThread")) return;
            Object player = call(listener, "getPlayer");
            Object awaiting = listenerField(listener, "awaitingPositionFromClient");
            String details = ";awaitingPosition=" + (awaiting == null ? "none" : vector(awaiting))
                + ";awaitingTeleport=" + listenerField(listener, "awaitingTeleport")
                + ";receivedMoves=" + listenerField(listener, "receivedMovePacketCount")
                + ";knownMoves=" + listenerField(listener, "knownMovePacketCount");
            if (phase.startsWith("handleMovePlayer:")) {
                // NaN defaults make absent components explicit rather than pretending
                // a rotation/status packet contained a position.
                var cls = packet.getClass();
                details += ";packetHasPos=" + call(packet, "hasPosition") + ";packetHasRot=" + call(packet, "hasRotation")
                    + ";packetOnGround=" + call(packet, "isOnGround")
                    + ";packetHorizontalCollision=" + call(packet, "horizontalCollision")
                    + ";packetPos=" + cls.getMethod("getX", double.class).invoke(packet, Double.NaN) + ","
                    + cls.getMethod("getY", double.class).invoke(packet, Double.NaN) + ","
                    + cls.getMethod("getZ", double.class).invoke(packet, Double.NaN)
                    + ";packetRot=" + cls.getMethod("getYRot", float.class).invoke(packet, Float.NaN) + ","
                    + cls.getMethod("getXRot", float.class).invoke(packet, Float.NaN);
            } else if (phase.startsWith("handlePlayerInput:")) {
                details += ";packetInput=" + inputFlags(call(packet, "input"));
            } else if (phase.startsWith("handlePlayerAbilities:")) {
                details += ";packetFlying=" + call(packet, "isFlying");
            } else if (phase.startsWith("handleAcceptTeleportPacket:")) {
                details += ";packetTeleport=" + call(packet, "id") + ";packetPos=" + vector(packet)
                    + ";packetRot=" + call(packet, "yRot") + "," + call(packet, "xRot");
            }
            trace.println("INPUT\t" + call(server, "getTickCount") + "\t" + call(player, "getScoreboardName")
                + "\t" + phase + "\tentity=" + call(player, "getId") + ";pos=" + position(player)
                + ";motion=" + vector(call(player, "getDeltaMovement")) + ";inLava=" + call(player, "isInLava")
                + movementState(player) + details);
        } catch (Throwable ex) {
            trace.println("ERROR\tinput " + phase + ": " + ex);
        }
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

    // Only fully constructed, connected ServerPlayers on the server thread.
    // Entity/Player methods can run during construction before the connection
    // exists; skip these calls before touching any living/player state.
    private static Object fireDetailServer(Object player, Object level) throws ReflectiveOperationException {
        if (player == null || !player.getClass().getName().equals("net.minecraft.server.level.ServerPlayer")) return null;
        if (field(player, "connection") == null) return null;
        if (level == null) level = call(player, "level");
        if (level == null) return null;
        Object server = call(level, "getServer");
        return server != null && (Boolean) call(server, "isSameThread") ? server : null;
    }

    // Read actual state, not a second invocation of hurt/isInvulnerableTo.
    private static String fireDetailState(Object player) throws ReflectiveOperationException {
        ClassLoader loader = player.getClass().getClassLoader();
        Class<?> effects = Class.forName("net.minecraft.world.effect.MobEffects", false, loader);
        Class<?> holder = Class.forName("net.minecraft.core.Holder", false, loader);
        Object fireResistance = effects.getField("FIRE_RESISTANCE").get(null);
        return "entity=" + call(player, "getId") + ";health=" + call(player, "getHealth")
            + ";absorption=" + call(player, "getAbsorptionAmount")
            + ";fireTicks=" + call(player, "getRemainingFireTicks")
            + ";onFire=" + call(player, "isOnFire") + ";inLava=" + call(player, "isInLava")
            + ";fireImmune=" + call(player, "fireImmune")
            + ";fireResistance=" + player.getClass().getMethod("hasEffect", holder).invoke(player, fireResistance)
            + ";invulnerable=" + call(player, "isInvulnerable")
            + ";abilitiesInvulnerable=" + field(call(player, "getAbilities"), "invulnerable")
            + ";motion=" + vector(call(player, "getDeltaMovement"))
            + ";syncVelocity=" + field(player, "syncVelocity")
            + ";invulnerableTime=" + call(player, "getInvulnerableTime")
            + ";hurtTime=" + field(player, "hurtTime");
    }

    private static void fireDetail(Object player, String phase, String argument) {
        try {
            Object server = fireDetailServer(player, null);
            if (server == null) return;
            String callsite = argument.contains("requestedTicks=159") || argument.contains("requestedTicks=160")
                    || argument.contains("requestedTicks=161") ? ";caller=" + fireCaller() : "";
            trace.println("FIRE_DETAIL\t" + call(server, "getTickCount") + "\t"
                + call(player, "getScoreboardName") + "\t" + phase + "\t"
                + fireDetailState(player) + argument + callsite);
        } catch (Throwable ex) {
            trace.println("ERROR\tfire detail " + phase + ": " + ex);
        }
    }

    // Call-site evidence for the observed fire-timer decrement/refresh.
    // Only emit it for the narrow values from this physical fixture.
    private static String fireCaller() {
        StringJoiner callers = new StringJoiner(">");
        for (StackTraceElement frame : Thread.currentThread().getStackTrace()) {
            String cls = frame.getClassName();
            if (cls.equals("java.lang.Thread") || cls.equals("LivingWorldTraceSink")) continue;
            if (frame.getMethodName().equals("setRemainingFireTicks")) continue;
            if (cls.startsWith("net.minecraft.world.") || cls.startsWith("net.minecraft.server.")) {
                callers.add(cls + "." + frame.getMethodName() + ":" + frame.getLineNumber());
                if (callers.toString().split(">").length >= 4) break;
            }
        }
        return callers.length() == 0 ? "unknown" : callers.toString();
    }

    public static void recordFire(Object player, String phase) {
        fireDetail(player, phase, "");
    }

    public static void recordFireTicks(Object player, int ticks, String phase) {
        fireDetail(player, phase, ";requestedTicks=" + ticks);
    }

    public static void recordFireSeconds(Object player, float seconds, String phase) {
        fireDetail(player, phase, ";requestedSeconds=" + seconds);
    }

    public static void recordHurt(Object player, Object level, Object source, float amount, String phase, int result) {
        try {
            Object server = fireDetailServer(player, level);
            if (server == null) return;
            Object holder = call(source, "typeHolder");
            var key = (java.util.Optional<?>) call(holder, "unwrapKey");
            String damage = key.isPresent() ? call(key.get(), "identifier").toString() : "unregistered";
            trace.println("HURT_DETAIL\t" + call(server, "getTickCount") + "\t"
                + call(player, "getScoreboardName") + "\t" + phase + "\t"
                + fireDetailState(player) + ";damageType=" + damage + ";requestedAmount=" + amount
                + ";returned=" + (result < 0 ? "none" : Boolean.toString(result != 0)));
        } catch (Throwable ex) {
            trace.println("ERROR\thurt detail " + phase + ": " + ex);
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
                + ";pos=" + position(player)
                + ";motion=" + vector(call(player, "getDeltaMovement")) + movementState(player));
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
