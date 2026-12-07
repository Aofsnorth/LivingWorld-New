package lw.jvmhost;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Zero-dependency strict RFC 8259 JSON parser and compact UTF-8 serializer.
 * Produces {@link LinkedHashMap}, {@link ArrayList}, {@link String}, {@link Long},
 * {@link Double}, {@link Boolean}, and {@code null}.
 */
public final class MiniJson {
    private static final int MAX_DEPTH = 64;

    private MiniJson() {}

    public static final class JsonException extends Exception {
        public JsonException(String message) {
            super(message);
        }
    }

    public static Object parse(String input) throws JsonException {
        if (input == null) {
            throw new JsonException("null JSON input");
        }
        Parser parser = new Parser(input);
        parser.skipWhitespace();
        Object value = parser.parseValue(0);
        parser.skipWhitespace();
        if (parser.pos != parser.len) {
            throw new JsonException("unexpected trailing character at offset " + parser.pos);
        }
        return value;
    }

    @SuppressWarnings("unchecked")
    public static Map<String, Object> parseObject(String input) throws JsonException {
        Object value = parse(input);
        if (!(value instanceof Map<?, ?>)) {
            throw new JsonException("JSON root must be an object");
        }
        return (Map<String, Object>) value;
    }

    public static String stringify(Object value) {
        StringBuilder sb = new StringBuilder(128);
        writeValue(sb, value);
        return sb.toString();
    }

    private static void writeValue(StringBuilder sb, Object value) {
        if (value == null) {
            sb.append("null");
        } else if (value instanceof Boolean b) {
            sb.append(b ? "true" : "false");
        } else if (value instanceof Integer || value instanceof Long || value instanceof Short || value instanceof Byte) {
            sb.append(value.toString());
        } else if (value instanceof Number n) {
            double d = n.doubleValue();
            if (Double.isNaN(d) || Double.isInfinite(d)) {
                sb.append("null");
            } else {
                sb.append(n.toString());
            }
        } else if (value instanceof String s) {
            writeString(sb, s);
        } else if (value instanceof Map<?, ?> map) {
            sb.append('{');
            boolean first = true;
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeString(sb, String.valueOf(entry.getKey()));
                sb.append(':');
                writeValue(sb, entry.getValue());
            }
            sb.append('}');
        } else if (value instanceof Iterable<?> iterable) {
            sb.append('[');
            boolean first = true;
            for (Object item : iterable) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeValue(sb, item);
            }
            sb.append(']');
        } else {
            writeString(sb, String.valueOf(value));
        }
    }

    private static void writeString(StringBuilder sb, String s) {
        sb.append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> sb.append("\\\"");
                case '\\' -> sb.append("\\\\");
                case '\b' -> sb.append("\\b");
                case '\f' -> sb.append("\\f");
                case '\n' -> sb.append("\\n");
                case '\r' -> sb.append("\\r");
                case '\t' -> sb.append("\\t");
                default -> {
                    if (c < 0x20) {
                        sb.append(String.format("\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
                }
            }
        }
        sb.append('"');
    }

    private static final class Parser {
        private final String src;
        private final int len;
        private int pos;

        Parser(String src) {
            this.src = src;
            this.len = src.length();
        }

        void skipWhitespace() {
            while (pos < len) {
                char c = src.charAt(pos);
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                    pos++;
                } else {
                    break;
                }
            }
        }

        Object parseValue(int depth) throws JsonException {
            if (depth > MAX_DEPTH) {
                throw new JsonException("JSON nesting exceeds max depth " + MAX_DEPTH);
            }
            if (pos >= len) {
                throw new JsonException("unexpected end of JSON input");
            }
            char c = src.charAt(pos);
            return switch (c) {
                case '{' -> parseObject(depth + 1);
                case '[' -> parseArray(depth + 1);
                case '"' -> parseString();
                case 't' -> parseLiteral("true", Boolean.TRUE);
                case 'f' -> parseLiteral("false", Boolean.FALSE);
                case 'n' -> parseLiteral("null", null);
                default -> {
                    if (c == '-' || (c >= '0' && c <= '9')) {
                        yield parseNumber();
                    }
                    throw new JsonException("unexpected character '" + c + "' at offset " + pos);
                }
            };
        }

        private Map<String, Object> parseObject(int depth) throws JsonException {
            pos++; // '{'
            Map<String, Object> map = new LinkedHashMap<>();
            skipWhitespace();
            if (pos < len && src.charAt(pos) == '}') {
                pos++;
                return map;
            }
            while (true) {
                skipWhitespace();
                if (pos >= len || src.charAt(pos) != '"') {
                    throw new JsonException("expected object key string at offset " + pos);
                }
                String key = parseString();
                skipWhitespace();
                if (pos >= len || src.charAt(pos) != ':') {
                    throw new JsonException("expected ':' after key at offset " + pos);
                }
                pos++;
                skipWhitespace();
                Object val = parseValue(depth);
                map.put(key, val);
                skipWhitespace();
                if (pos >= len) {
                    throw new JsonException("unterminated JSON object");
                }
                char sep = src.charAt(pos++);
                if (sep == '}') {
                    return map;
                }
                if (sep != ',') {
                    throw new JsonException("expected ',' or '}' at offset " + (pos - 1));
                }
            }
        }

        private List<Object> parseArray(int depth) throws JsonException {
            pos++; // '['
            List<Object> list = new ArrayList<>();
            skipWhitespace();
            if (pos < len && src.charAt(pos) == ']') {
                pos++;
                return list;
            }
            while (true) {
                skipWhitespace();
                list.add(parseValue(depth));
                skipWhitespace();
                if (pos >= len) {
                    throw new JsonException("unterminated JSON array");
                }
                char sep = src.charAt(pos++);
                if (sep == ']') {
                    return list;
                }
                if (sep != ',') {
                    throw new JsonException("expected ',' or ']' at offset " + (pos - 1));
                }
            }
        }

        private String parseString() throws JsonException {
            pos++; // '"'
            StringBuilder sb = new StringBuilder();
            while (pos < len) {
                char c = src.charAt(pos++);
                if (c == '"') {
                    return sb.toString();
                }
                if (c < 0x20) {
                    throw new JsonException("unescaped control character in string at offset " + (pos - 1));
                }
                if (c == '\\') {
                    if (pos >= len) {
                        throw new JsonException("unterminated escape sequence");
                    }
                    char esc = src.charAt(pos++);
                    switch (esc) {
                        case '"' -> sb.append('"');
                        case '\\' -> sb.append('\\');
                        case '/' -> sb.append('/');
                        case 'b' -> sb.append('\b');
                        case 'f' -> sb.append('\f');
                        case 'n' -> sb.append('\n');
                        case 'r' -> sb.append('\r');
                        case 't' -> sb.append('\t');
                        case 'u' -> {
                            if (pos + 4 > len) {
                                throw new JsonException("incomplete unicode escape at offset " + pos);
                            }
                            String hex = src.substring(pos, pos + 4);
                            try {
                                sb.append((char) Integer.parseInt(hex, 16));
                            } catch (NumberFormatException ex) {
                                throw new JsonException("invalid unicode escape \\u" + hex);
                            }
                            pos += 4;
                        }
                        default -> throw new JsonException("invalid escape '\\" + esc + "' at offset " + (pos - 1));
                    }
                } else {
                    sb.append(c);
                }
            }
            throw new JsonException("unterminated JSON string");
        }

        private Object parseLiteral(String literal, Object value) throws JsonException {
            if (!src.startsWith(literal, pos)) {
                throw new JsonException("invalid literal at offset " + pos);
            }
            pos += literal.length();
            return value;
        }

        private Number parseNumber() throws JsonException {
            int start = pos;
            if (src.charAt(pos) == '-') {
                pos++;
            }
            if (pos >= len) {
                throw new JsonException("invalid number at offset " + start);
            }
            if (src.charAt(pos) == '0') {
                pos++;
                if (pos < len && src.charAt(pos) >= '0' && src.charAt(pos) <= '9') {
                    throw new JsonException("leading zero in number at offset " + start);
                }
            } else if (src.charAt(pos) >= '1' && src.charAt(pos) <= '9') {
                while (pos < len && src.charAt(pos) >= '0' && src.charAt(pos) <= '9') {
                    pos++;
                }
            } else {
                throw new JsonException("invalid number at offset " + start);
            }
            boolean isFloat = false;
            if (pos < len && src.charAt(pos) == '.') {
                isFloat = true;
                pos++;
                int fracStart = pos;
                while (pos < len && src.charAt(pos) >= '0' && src.charAt(pos) <= '9') {
                    pos++;
                }
                if (pos == fracStart) {
                    throw new JsonException("missing fractional digits at offset " + pos);
                }
            }
            if (pos < len && (src.charAt(pos) == 'e' || src.charAt(pos) == 'E')) {
                isFloat = true;
                pos++;
                if (pos < len && (src.charAt(pos) == '+' || src.charAt(pos) == '-')) {
                    pos++;
                }
                int expStart = pos;
                while (pos < len && src.charAt(pos) >= '0' && src.charAt(pos) <= '9') {
                    pos++;
                }
                if (pos == expStart) {
                    throw new JsonException("missing exponent digits at offset " + pos);
                }
            }
            String token = src.substring(start, pos);
            try {
                if (isFloat) {
                    return Double.valueOf(token);
                }
                return Long.valueOf(token);
            } catch (NumberFormatException ex) {
                if (!isFloat) {
                    return Double.parseDouble(token);
                }
                throw new JsonException("number out of range: " + token);
            }
        }
    }
}
