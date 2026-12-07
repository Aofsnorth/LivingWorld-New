package lw.jvmhost;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Pure-Java lightweight parsers for plugin/mod descriptor subsets:
 * <ul>
 *   <li>{@code plugin.yml} / {@code paper-plugin.yml} (Bukkit, Spigot, Paper, Nukkit)</li>
 *   <li>{@code META-INF/mods.toml} / {@code META-INF/neoforge.mods.toml} (Forge, NeoForge)</li>
 * </ul>
 */
public final class ManifestParsers {
    private ManifestParsers() {}

    /**
     * Parses a YAML mapping subset used by Bukkit/Nukkit {@code plugin.yml}.
     * Supports nested maps (e.g. {@code commands:}), inline/block lists, comments, and quoted scalars.
     */
    @SuppressWarnings("unchecked")
    public static Map<String, Object> parseSimpleYaml(String yamlText) {
        Map<String, Object> root = new LinkedHashMap<>();
        if (yamlText == null || yamlText.isEmpty()) {
            return root;
        }
        String[] lines = yamlText.replace("\r\n", "\n").replace('\r', '\n').split("\n");
        List<Integer> indents = new ArrayList<>();
        List<Map<String, Object>> maps = new ArrayList<>();
        indents.add(-1);
        maps.add(root);
        String activeListKey = null;
        int activeListParentIndent = -1;

        for (String rawLine : lines) {
            String stripped = stripComment(rawLine);
            if (stripped.trim().isEmpty()) {
                continue;
            }
            int indent = countLeadingSpaces(stripped);
            String trimmed = stripped.trim();

            if (trimmed.startsWith("- ")) {
                String item = unquote(trimmed.substring(2).trim());
                if (activeListKey != null && indent >= activeListParentIndent && maps.size() >= 2) {
                    Map<String, Object> parent = maps.get(maps.size() - 2);
                    Object existing = parent.get(activeListKey);
                    List<String> list;
                    if (existing instanceof List<?> l) {
                        list = (List<String>) l;
                    } else {
                        list = new ArrayList<>();
                        parent.put(activeListKey, list);
                    }
                    list.add(item);
                }
                continue;
            }

            while (indents.size() > 1 && indent <= indents.get(indents.size() - 1)) {
                indents.remove(indents.size() - 1);
                maps.remove(maps.size() - 1);
            }

            int colon = findUnquotedColon(trimmed);
            if (colon <= 0) {
                continue;
            }
            String key = unquote(trimmed.substring(0, colon).trim());
            String valPart = trimmed.substring(colon + 1).trim();
            Map<String, Object> current = maps.get(maps.size() - 1);

            if (valPart.isEmpty()) {
                Map<String, Object> child = new LinkedHashMap<>();
                current.put(key, child);
                indents.add(indent);
                maps.add(child);
                activeListKey = key;
                activeListParentIndent = indent;
            } else if (valPart.startsWith("[") && valPart.endsWith("]")) {
                current.put(key, parseInlineList(valPart.substring(1, valPart.length() - 1)));
                activeListKey = null;
            } else if ("true".equalsIgnoreCase(valPart) || "false".equalsIgnoreCase(valPart)) {
                current.put(key, Boolean.parseBoolean(valPart));
                activeListKey = null;
            } else {
                current.put(key, unquote(valPart));
                activeListKey = null;
            }
        }
        return root;
    }

    /**
     * Parses a TOML subset used by Forge {@code mods.toml} and NeoForge {@code neoforge.mods.toml}.
     * Populates top-level scalars plus array-of-tables lists under keys like {@code "mods"} and {@code "mixins"}.
     */
    @SuppressWarnings("unchecked")
    public static Map<String, Object> parseSimpleToml(String tomlText) {
        Map<String, Object> root = new LinkedHashMap<>();
        if (tomlText == null || tomlText.isEmpty()) {
            return root;
        }
        String[] lines = tomlText.replace("\r\n", "\n").replace('\r', '\n').split("\n");
        Map<String, Object> current = root;
        boolean inTripleQuote = false;
        String pendingKey = null;
        StringBuilder pendingVal = null;
        String tripleDelim = null;

        for (String rawLine : lines) {
            if (inTripleQuote) {
                int endIdx = rawLine.indexOf(tripleDelim);
                if (endIdx >= 0) {
                    pendingVal.append(rawLine, 0, endIdx);
                    current.put(pendingKey, pendingVal.toString().trim());
                    inTripleQuote = false;
                    pendingKey = null;
                    pendingVal = null;
                } else {
                    pendingVal.append(rawLine).append('\n');
                }
                continue;
            }

            String stripped = stripComment(rawLine).trim();
            if (stripped.isEmpty()) {
                continue;
            }
            if (stripped.startsWith("[[") && stripped.endsWith("]]")) {
                String tableName = stripped.substring(2, stripped.length() - 2).trim();
                List<Map<String, Object>> arr = (List<Map<String, Object>>) root.computeIfAbsent(
                        tableName, k -> new ArrayList<Map<String, Object>>());
                Map<String, Object> entry = new LinkedHashMap<>();
                arr.add(entry);
                current = entry;
                continue;
            }
            if (stripped.startsWith("[") && stripped.endsWith("]")) {
                String tableName = stripped.substring(1, stripped.length() - 1).trim();
                Map<String, Object> section = new LinkedHashMap<>();
                root.put(tableName, section);
                current = section;
                continue;
            }

            int eq = stripped.indexOf('=');
            if (eq <= 0) {
                continue;
            }
            String key = unquote(stripped.substring(0, eq).trim());
            String val = stripped.substring(eq + 1).trim();

            if (val.startsWith("\"\"\"") || val.startsWith("'''")) {
                tripleDelim = val.substring(0, 3);
                String rest = val.substring(3);
                int endIdx = rest.indexOf(tripleDelim);
                if (endIdx >= 0) {
                    current.put(key, rest.substring(0, endIdx).trim());
                } else {
                    inTripleQuote = true;
                    pendingKey = key;
                    pendingVal = new StringBuilder(rest).append('\n');
                }
            } else if (val.startsWith("[") && val.endsWith("]")) {
                current.put(key, parseInlineList(val.substring(1, val.length() - 1)));
            } else if ("true".equals(val) || "false".equals(val)) {
                current.put(key, Boolean.parseBoolean(val));
            } else {
                current.put(key, unquote(val));
            }
        }
        return root;
    }

    private static List<String> parseInlineList(String inner) {
        List<String> out = new ArrayList<>();
        if (inner.trim().isEmpty()) {
            return out;
        }
        StringBuilder tok = new StringBuilder();
        char quote = 0;
        for (int i = 0; i < inner.length(); i++) {
            char c = inner.charAt(i);
            if (quote != 0) {
                if (c == quote) {
                    quote = 0;
                } else {
                    tok.append(c);
                }
            } else if (c == '"' || c == '\'') {
                quote = c;
            } else if (c == ',') {
                String s = tok.toString().trim();
                if (!s.isEmpty()) {
                    out.add(unquote(s));
                }
                tok.setLength(0);
            } else {
                tok.append(c);
            }
        }
        String last = tok.toString().trim();
        if (!last.isEmpty()) {
            out.add(unquote(last));
        }
        return out;
    }

    private static String stripComment(String line) {
        char quote = 0;
        for (int i = 0; i < line.length(); i++) {
            char c = line.charAt(i);
            if (quote != 0) {
                if (c == '\\' && quote == '"' && i + 1 < line.length()) {
                    i++;
                } else if (c == quote) {
                    quote = 0;
                }
            } else if (c == '"' || c == '\'') {
                quote = c;
            } else if (c == '#') {
                return line.substring(0, i);
            }
        }
        return line;
    }

    private static int findUnquotedColon(String s) {
        char quote = 0;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (quote != 0) {
                if (c == quote) {
                    quote = 0;
                }
            } else if (c == '"' || c == '\'') {
                quote = c;
            } else if (c == ':') {
                if (i + 1 == s.length() || s.charAt(i + 1) == ' ' || s.charAt(i + 1) == '\t') {
                    return i;
                }
            }
        }
        return -1;
    }

    private static int countLeadingSpaces(String s) {
        int i = 0;
        while (i < s.length() && s.charAt(i) == ' ') {
            i++;
        }
        return i;
    }

    private static String unquote(String s) {
        if (s.length() >= 2) {
            char first = s.charAt(0);
            char last = s.charAt(s.length() - 1);
            if ((first == '"' && last == '"') || (first == '\'' && last == '\'')) {
                return s.substring(1, s.length() - 1);
            }
        }
        return s;
    }
}
