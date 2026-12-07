package lw.jvmhost;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.logging.Handler;
import java.util.logging.Level;
import java.util.logging.LogRecord;
import java.util.logging.Logger;

/**
 * Per-RPC side-effect accumulator capturing real plugin bytecode logs, player messages,
 * stdout prints (preventing binary stdio frame corruption), and structured host actions.
 */
public final class HostContext {
    private static final int MAX_ENTRIES = 128;

    private final List<String> logs = new ArrayList<>();
    private final List<String> messages = new ArrayList<>();
    private final List<Map<String, Object>> actions = new ArrayList<>();
    private final PrintStream stderrFallback;

    public HostContext(PrintStream stderrFallback) {
        this.stderrFallback = stderrFallback;
    }

    public synchronized void recordLog(String source, String level, String message) {
        if (message == null) {
            return;
        }
        String line = "[" + source + "/" + level + "] " + message;
        if (logs.size() < MAX_ENTRIES) {
            logs.add(line);
        }
    }

    public synchronized void recordMessage(String target, String message) {
        if (message == null) {
            return;
        }
        if (messages.size() < MAX_ENTRIES) {
            messages.add(message);
        }
        Map<String, Object> action = new LinkedHashMap<>();
        action.put("kind", "send_message");
        action.put("target", target);
        action.put("message", message);
        addActionLocked(action);
    }

    public synchronized void recordBroadcast(String message) {
        if (message == null) {
            return;
        }
        if (messages.size() < MAX_ENTRIES) {
            messages.add(message);
        }
        Map<String, Object> action = new LinkedHashMap<>();
        action.put("kind", "broadcast");
        action.put("message", message);
        addActionLocked(action);
    }

    public synchronized void recordAction(String kind, Map<String, Object> fields) {
        Map<String, Object> action = new LinkedHashMap<>();
        action.put("kind", kind);
        if (fields != null) {
            action.putAll(fields);
        }
        addActionLocked(action);
    }

    private void addActionLocked(Map<String, Object> action) {
        if (actions.size() < MAX_ENTRIES) {
            actions.add(action);
        }
    }

    public synchronized Snapshot drain() {
        List<String> outLogs = new ArrayList<>(logs);
        List<String> outMessages = new ArrayList<>(messages);
        List<Map<String, Object>> outActions = new ArrayList<>(actions);
        logs.clear();
        messages.clear();
        actions.clear();
        return new Snapshot(outLogs, outMessages, outActions);
    }

    public Logger createLogger(String name) {
        Logger logger = Logger.getAnonymousLogger();
        logger.setUseParentHandlers(false);
        logger.setLevel(Level.ALL);
        logger.addHandler(new Handler() {
            @Override
            public void publish(LogRecord record) {
                if (record == null) {
                    return;
                }
                String msg = record.getMessage();
                recordLog(name, record.getLevel().getName(), msg != null ? msg : "");
                if (record.getThrown() != null) {
                    recordLog(name, "ERROR", record.getThrown().toString());
                }
            }

            @Override
            public void flush() {}

            @Override
            public void close() {}
        });
        return logger;
    }

    /**
     * Builds a PrintStream that captures line-oriented plugin {@code System.out} calls
     * into the host log buffer so plugins can never corrupt binary ABI v1 stdout frames.
     */
    public PrintStream createCapturedStdout() {
        return new PrintStream(new ByteArrayOutputStream() {
            @Override
            public synchronized void write(int b) {
                if (b == '\n') {
                    flushLine();
                } else if (b != '\r') {
                    super.write(b);
                }
            }

            @Override
            public synchronized void write(byte[] b, int off, int len) {
                for (int i = off; i < off + len; i++) {
                    write(b[i] & 0xFF);
                }
            }

            @Override
            public synchronized void flush() {
                if (size() > 0) {
                    flushLine();
                }
            }

            private void flushLine() {
                String line = toString(StandardCharsets.UTF_8);
                reset();
                if (!line.isEmpty()) {
                    recordLog("stdout", "INFO", line);
                    if (stderrFallback != null) {
                        stderrFallback.println("[plugin-stdout] " + line);
                    }
                }
            }
        }, true, StandardCharsets.UTF_8);
    }

    public record Snapshot(
            List<String> logs,
            List<String> messages,
            List<Map<String, Object>> actions) {}
}
