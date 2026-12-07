package org.bukkit.block;

import java.util.LinkedHashMap;
import java.util.Map;
import lw.jvmhost.HostContext;

/** Minimal Bukkit-compatible Block representation for sidecar events. */
public class Block {
    private final String worldName;
    private final int x;
    private final int y;
    private final int z;
    private String typeName;
    private final HostContext hostContext;

    public Block(String worldName, int x, int y, int z, String typeName, HostContext hostContext) {
        this.worldName = worldName != null ? worldName : "world";
        this.x = x;
        this.y = y;
        this.z = z;
        this.typeName = typeName != null ? typeName : "minecraft:stone";
        this.hostContext = hostContext;
    }

    public String getWorldName() {
        return worldName;
    }

    public int getX() {
        return x;
    }

    public int getY() {
        return y;
    }

    public int getZ() {
        return z;
    }

    public String getTypeName() {
        return typeName;
    }

    public void setTypeName(String typeName) {
        this.typeName = typeName;
        if (hostContext != null) {
            Map<String, Object> fields = new LinkedHashMap<>();
            fields.put("world", worldName);
            fields.put("x", x);
            fields.put("y", y);
            fields.put("z", z);
            fields.put("block_type", typeName);
            hostContext.recordAction("set_block", fields);
        }
    }
}
