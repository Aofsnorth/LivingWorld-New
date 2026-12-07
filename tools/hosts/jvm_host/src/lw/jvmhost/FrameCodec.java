package lw.jvmhost;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Exact LivingWorld ABI v1 binary wire codec matching {@code src/native/lw_ext_bridge.h}:
 * 4-byte unsigned little-endian length prefix ({@code 1..16384} bytes) followed by a
 * compact UTF-8 JSON envelope with NO trailing newline inside the frame length.
 */
public final class FrameCodec {
    public static final int ABI_VERSION = 1;
    public static final int MAX_FRAME_BYTES = 16384;
    public static final int FRAME_HEADER_BYTES = 4;
    public static final String PROVIDER_ID = "lw.jvm_host";

    private FrameCodec() {}

    public static final class FrameException extends Exception {
        private final String code;
        private final boolean fatalStream;

        public FrameException(String code, String message, boolean fatalStream) {
            super(message);
            this.code = code;
            this.fatalStream = fatalStream;
        }

        public String getCode() {
            return code;
        }

        public boolean isFatalStream() {
            return fatalStream;
        }
    }

    public record Envelope(String type, long seq, Map<String, Object> body) {}

    /**
     * Reads one length-prefixed ABI v1 envelope from {@code in}.
     * Returns {@code null} on clean EOF between frames.
     */
    @SuppressWarnings("unchecked")
    public static Envelope readEnvelope(InputStream in) throws IOException, FrameException {
        byte[] header = new byte[FRAME_HEADER_BYTES];
        int read = 0;
        while (read < FRAME_HEADER_BYTES) {
            int n = in.read(header, read, FRAME_HEADER_BYTES - read);
            if (n < 0) {
                if (read == 0) {
                    return null; // Clean EOF between frames
                }
                throw new FrameException(
                        "truncated_frame_header",
                        "truncated frame header: expected 4 bytes, got " + read,
                        true);
            }
            read += n;
        }

        long length = (header[0] & 0xFFL)
                | ((header[1] & 0xFFL) << 8)
                | ((header[2] & 0xFFL) << 16)
                | ((header[3] & 0xFFL) << 24);

        if (length == 0L) {
            throw new FrameException(
                    "invalid_frame_length",
                    "zero-length frame violates ABI v1 (valid range 1.." + MAX_FRAME_BYTES + ")",
                    false);
        }
        if (length > MAX_FRAME_BYTES) {
            throw new FrameException(
                    "frame_too_large",
                    "frame length " + length + " exceeds LW_EXT_MAX_FRAME_BYTES (" + MAX_FRAME_BYTES + ")",
                    true);
        }

        int frameLen = (int) length;
        byte[] payload = new byte[frameLen];
        int bodyRead = 0;
        while (bodyRead < frameLen) {
            int n = in.read(payload, bodyRead, frameLen - bodyRead);
            if (n < 0) {
                throw new FrameException(
                        "truncated_frame_body",
                        "truncated frame body: expected " + frameLen + " bytes, got " + bodyRead,
                        true);
            }
            bodyRead += n;
        }

        byte last = payload[frameLen - 1];
        if (last == '\n' || last == '\r') {
            throw new FrameException(
                    "trailing_newline",
                    "trailing newline inside framed JSON payload is prohibited by ABI v1",
                    false);
        }

        String text;
        try {
            CharsetDecoder decoder = StandardCharsets.UTF_8
                    .newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT);
            text = decoder.decode(ByteBuffer.wrap(payload)).toString();
        } catch (CharacterCodingException ex) {
            throw new FrameException("invalid_utf8", "frame payload is not valid UTF-8", false);
        }

        Map<String, Object> obj;
        try {
            obj = MiniJson.parseObject(text);
        } catch (MiniJson.JsonException ex) {
            throw new FrameException("malformed_json", "malformed JSON envelope: " + ex.getMessage(), false);
        }

        Object abiVal = obj.get("abi");
        if (!(abiVal instanceof Long l) || l != ABI_VERSION) {
            throw new FrameException(
                    "invalid_envelope",
                    "ABI version mismatch: expected " + ABI_VERSION + ", got " + abiVal,
                    false);
        }

        Object typeVal = obj.get("type");
        if (!(typeVal instanceof String type) || type.isEmpty()) {
            throw new FrameException("invalid_envelope", "envelope 'type' must be a non-empty string", false);
        }

        Object seqVal = obj.get("seq");
        long seq;
        if (seqVal == null) {
            seq = 0L;
        } else if (seqVal instanceof Long sl && sl >= 0L) {
            seq = sl;
        } else {
            throw new FrameException("invalid_envelope", "envelope 'seq' must be a non-negative integer", false);
        }

        Object bodyVal = obj.get("body");
        if (!(bodyVal instanceof Map<?, ?>)) {
            throw new FrameException("invalid_envelope", "envelope 'body' must be a JSON object", false);
        }

        return new Envelope(type, seq, (Map<String, Object>) bodyVal);
    }

    /**
     * Serializes and writes one ABI v1 envelope frame with a 4-byte unsigned LE length prefix.
     * Guarantees no trailing newline inside the payload and strict adherence to {@link #MAX_FRAME_BYTES}.
     */
    public static synchronized void writeEnvelope(
            OutputStream out, String type, long seq, Map<String, Object> body) throws IOException {
        Map<String, Object> envelope = new LinkedHashMap<>();
        envelope.put("abi", ABI_VERSION);
        envelope.put("type", type);
        envelope.put("seq", seq);
        envelope.put("provider", PROVIDER_ID);
        envelope.put("body", body);

        byte[] payload = MiniJson.stringify(envelope).getBytes(StandardCharsets.UTF_8);
        if (payload.length > MAX_FRAME_BYTES) {
            Map<String, Object> errBody = new LinkedHashMap<>();
            errBody.put("ok", false);
            errBody.put("code", "response_too_large");
            errBody.put("message", "response frame size " + payload.length
                    + " exceeds LW_EXT_MAX_FRAME_BYTES (" + MAX_FRAME_BYTES + ")");
            Map<String, Object> fallback = new LinkedHashMap<>();
            fallback.put("abi", ABI_VERSION);
            fallback.put("type", "error");
            fallback.put("seq", seq);
            fallback.put("provider", PROVIDER_ID);
            fallback.put("body", errBody);
            payload = MiniJson.stringify(fallback).getBytes(StandardCharsets.UTF_8);
        }

        int len = payload.length;
        byte[] header = new byte[] {
            (byte) (len & 0xFF),
            (byte) ((len >>> 8) & 0xFF),
            (byte) ((len >>> 16) & 0xFF),
            (byte) ((len >>> 24) & 0xFF)
        };
        out.write(header);
        out.write(payload);
        out.flush();
    }

    public static void writeError(OutputStream out, long seq, String code, String message) throws IOException {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("ok", false);
        body.put("code", code);
        body.put("message", message);
        writeEnvelope(out, "error", seq, body);
    }
}
