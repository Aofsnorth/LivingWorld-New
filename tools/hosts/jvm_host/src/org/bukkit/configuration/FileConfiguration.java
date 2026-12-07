package org.bukkit.configuration;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/** Minimal Bukkit-compatible in-memory configuration shim. */
public class FileConfiguration {
    private final Map<String, Object> values = new LinkedHashMap<>();
    private final Map<String, Object> defaults = new LinkedHashMap<>();

    public FileConfiguration() {}

    public FileConfiguration(Map<String, Object> initial) {
        if (initial != null) {
            flatten("", initial, values);
        }
    }

    public Object get(String path) {
        return values.containsKey(path) ? values.get(path) : defaults.get(path);
    }

    public Object get(String path, Object def) {
        Object val = get(path);
        return val != null ? val : def;
    }

    public void set(String path, Object value) {
        if (value == null) {
            values.remove(path);
        } else {
            values.put(path, value);
        }
    }

    public void addDefault(String path, Object value) {
        defaults.put(path, value);
    }

    public boolean contains(String path) {
        return values.containsKey(path) || defaults.containsKey(path);
    }

    public String getString(String path) {
        Object v = get(path);
        return v != null ? String.valueOf(v) : null;
    }

    public String getString(String path, String def) {
        Object v = get(path);
        return v != null ? String.valueOf(v) : def;
    }

    public int getInt(String path) {
        return getInt(path, 0);
    }

    public int getInt(String path, int def) {
        Object v = get(path);
        if (v instanceof Number n) {
            return n.intValue();
        }
        if (v instanceof String s) {
            try {
                return Integer.parseInt(s.trim());
            } catch (NumberFormatException ignored) {
                return def;
            }
        }
        return def;
    }

    public boolean getBoolean(String path) {
        return getBoolean(path, false);
    }

    public boolean getBoolean(String path, boolean def) {
        Object v = get(path);
        if (v instanceof Boolean b) {
            return b;
        }
        if (v instanceof String s) {
            return Boolean.parseBoolean(s.trim());
        }
        return def;
    }

    public Set<String> getKeys(boolean deep) {
        return Collections.unmodifiableSet(values.keySet());
    }

    public void loadFromMap(Map<String, Object> map) {
        values.clear();
        if (map != null) {
            flatten("", map, values);
        }
    }

    private static void flatten(String prefix, Map<String, Object> src, Map<String, Object> dst) {
        for (Map.Entry<String, Object> entry : src.entrySet()) {
            String key = prefix.isEmpty() ? entry.getKey() : prefix + "." + entry.getKey();
            Object val = entry.getValue();
            if (val instanceof Map<?, ?> nested) {
                Map<String, Object> typed = new LinkedHashMap<>();
                for (Map.Entry<?, ?> ne : nested.entrySet()) {
                    typed.put(String.valueOf(ne.getKey()), ne.getValue());
                }
                flatten(key, typed, dst);
            } else {
                dst.put(key, val);
            }
        }
    }
}
