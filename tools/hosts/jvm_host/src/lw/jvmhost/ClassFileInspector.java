package lw.jvmhost;

import java.io.ByteArrayInputStream;
import java.io.DataInputStream;
import java.io.IOException;
import java.util.LinkedHashSet;
import java.util.Set;

/**
 * Minimal JVMS Chapter 4 constant-pool inspector used to detect unsupported Mixin or
 * server-internal (NMS / CraftBukkit) bytecode references without loading classes.
 */
public final class ClassFileInspector {
    private static final int CLASS_MAGIC = 0xCAFEBABE;

    private ClassFileInspector() {}

    public record ScanResult(
            boolean referencesMixin,
            boolean referencesNms,
            boolean referencesCraftBukkit,
            Set<String> sampleTargets) {}

    public static ScanResult scanClassBytes(byte[] bytes) {
        Set<String> samples = new LinkedHashSet<>();
        boolean mixin = false;
        boolean nms = false;
        boolean cb = false;

        try (DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes))) {
            if (in.readInt() != CLASS_MAGIC) {
                return new ScanResult(false, false, false, samples);
            }
            in.readUnsignedShort(); // minor_version
            in.readUnsignedShort(); // major_version
            int cpCount = in.readUnsignedShort();
            String[] utf8 = new String[cpCount];
            int[] classNameIdx = new int[cpCount];
            int classEntries = 0;

            for (int i = 1; i < cpCount; i++) {
                int tag = in.readUnsignedByte();
                switch (tag) {
                    case 1 -> utf8[i] = in.readUTF(); // CONSTANT_Utf8
                    case 3, 4 -> in.skipBytes(4); // Integer, Float
                    case 5, 6 -> { // Long, Double (takes 2 slots)
                        in.skipBytes(8);
                        i++;
                    }
                    case 7 -> classNameIdx[classEntries++] = in.readUnsignedShort(); // Class
                    case 8, 16, 19, 20 -> in.skipBytes(2); // String, MethodType, Module, Package
                    case 9, 10, 11, 12, 17, 18 -> in.skipBytes(4); // Fieldref..InvokeDynamic
                    case 15 -> in.skipBytes(3); // MethodHandle
                    default -> {
                        return new ScanResult(mixin, nms, cb, samples);
                    }
                }
            }

            for (int j = 0; j < classEntries; j++) {
                int idx = classNameIdx[j];
                if (idx <= 0 || idx >= cpCount || utf8[idx] == null) {
                    continue;
                }
                String name = utf8[idx];
                if (name.startsWith("org/spongepowered/asm/")) {
                    mixin = true;
                    if (samples.size() < 6) {
                        samples.add(name.replace('/', '.'));
                    }
                } else if (name.startsWith("net/minecraft/")) {
                    nms = true;
                    if (samples.size() < 6) {
                        samples.add(name.replace('/', '.'));
                    }
                } else if (name.startsWith("org/bukkit/craftbukkit/")) {
                    cb = true;
                    if (samples.size() < 6) {
                        samples.add(name.replace('/', '.'));
                    }
                }
            }
        } catch (IOException ignored) {
            // Non-fatal: truncated/unusual class entry will fail cleanly during URLClassLoader load.
        }

        return new ScanResult(mixin, nms, cb, samples);
    }
}
