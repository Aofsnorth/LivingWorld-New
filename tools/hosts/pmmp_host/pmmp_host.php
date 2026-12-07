#!/usr/bin/env php
<?php
declare(strict_types=1);

/**
 * LivingWorld Real Executable PHP 8.4 PocketMine-MP Sidecar Host (ABI v1).
 *
 * Wire protocol matching src/native/lw_ext_bridge.h:
 *   - 4-byte unsigned little-endian length prefix: pack('V', strlen($payload))
 *   - Allowed payload length: 1..16384 bytes (LW_EXT_MAX_FRAME_BYTES)
 *   - Compact UTF-8 JSON envelope with NO trailing '\n' inside length:
 *     {"abi":1,"type":"<msg_type>","seq":<int>,"provider":"lw.pmmp_host","body":{...}}
 *
 * Transports:
 *   - Default: binary-safe stdio (php://stdin rb, php://stdout wb)
 *   - Optional: --tcp host:port (stream_socket_server; prints "LISTENING <host>:<port>" to STDERR)
 *   - Optional: --data-dir <dir> (override default plugin_data parent folder)
 *   - Optional: --once (in --tcp mode, exit after first client disconnects)
 */

error_reporting(E_ALL);
ini_set('display_errors', 'stderr');
ini_set('html_errors', '0');

require_once __DIR__ . '/shims.php';

use pocketmine\block\Block;
use pocketmine\command\ConsoleCommandSender;
use pocketmine\event\block\BlockBreakEvent;
use pocketmine\event\player\PlayerChatEvent;
use pocketmine\event\player\PlayerJoinEvent;
use pocketmine\player\Player;
use pocketmine\plugin\PluginException;
use pocketmine\Server;
use pocketmine\world\Position;

const LW_EXT_ABI_VERSION = 1;
const LW_EXT_MAX_FRAME_BYTES = 16384;
const LW_EXT_FRAME_HEADER_BYTES = 4;
const LW_PMMP_PROVIDER = 'lw.pmmp_host';
const LW_PMMP_PROVIDER_ID = 5;
const LW_PMMP_MAX_TICK_STEPS = 1000;
const LW_JSON_ENCODE_FLAGS = JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR;

final class FrameProtocolException extends \RuntimeException
{
    public function __construct(
        public readonly string $errorCode,
        string $message,
        public readonly bool $fatal = false,
        public readonly int $seq = 0,
    ) {
        parent::__construct($message);
    }
}

final class FrameCodec
{
    /**
     * @param array<string, mixed> $body
     */
    public static function encodeEnvelope(string $type, array $body, int $seq = 0): string
    {
        $envelope = [
            'abi' => LW_EXT_ABI_VERSION,
            'type' => $type,
            'seq' => $seq,
            'provider' => LW_PMMP_PROVIDER,
            'body' => $body === [] ? (object)[] : $body,
        ];
        $payload = json_encode($envelope, LW_JSON_ENCODE_FLAGS);
        $len = strlen($payload);
        if ($len === 0 || $len > LW_EXT_MAX_FRAME_BYTES) {
            $fallback = json_encode([
                'abi' => LW_EXT_ABI_VERSION,
                'type' => 'error',
                'seq' => $seq,
                'provider' => LW_PMMP_PROVIDER,
                'body' => [
                    'ok' => false,
                    'code' => 'response_frame_too_large',
                    'error' => "Serialized response ({$len} bytes) exceeds limit " . LW_EXT_MAX_FRAME_BYTES,
                ],
            ], LW_JSON_ENCODE_FLAGS);
            return pack('V', strlen($fallback)) . $fallback;
        }
        return pack('V', $len) . $payload;
    }

    /**
     * Reads one framed ABI v1 JSON envelope from a binary stream.
     * Returns null on clean EOF between frames.
     *
     * @param resource $stream
     * @return array{abi: int, type: string, seq: int, provider: ?string, body: array<string, mixed>}|null
     */
    public static function readEnvelope($stream): ?array
    {
        $hdr = self::readExact($stream, LW_EXT_FRAME_HEADER_BYTES, true);
        if ($hdr === null) {
            return null;
        }
        $unpacked = unpack('Vlen', $hdr);
        if (!is_array($unpacked) || !isset($unpacked['len'])) {
            throw new FrameProtocolException('invalid_header', 'Failed to unpack 4-byte frame header', true);
        }
        $len = (int)$unpacked['len'];
        if ($len === 0) {
            throw new FrameProtocolException('invalid_frame_length', 'Frame length must be >= 1 (got 0)', false);
        }
        if ($len > LW_EXT_MAX_FRAME_BYTES) {
            throw new FrameProtocolException(
                'frame_too_large',
                "Frame length {$len} exceeds max " . LW_EXT_MAX_FRAME_BYTES . ' bytes',
                true
            );
        }
        $payload = self::readExact($stream, $len, false);
        if ($payload === null || strlen($payload) !== $len) {
            throw new FrameProtocolException('truncated_frame', "Truncated frame body (expected {$len} bytes)", true);
        }
        return self::decodePayload($payload);
    }

    /**
     * @return array{abi: int, type: string, seq: int, provider: ?string, body: array<string, mixed>}
     */
    public static function decodePayload(string $payload): array
    {
        $len = strlen($payload);
        if ($len === 0 || $len > LW_EXT_MAX_FRAME_BYTES) {
            throw new FrameProtocolException('invalid_frame_length', "Invalid payload length {$len}", false);
        }
        if (str_ends_with($payload, "\n")) {
            throw new FrameProtocolException(
                'trailing_newline',
                'Frame payload must not include a trailing newline inside the length prefix',
                false
            );
        }
        if (!mb_check_encoding($payload, 'UTF-8')) {
            throw new FrameProtocolException('invalid_utf8', 'Frame payload is not valid UTF-8', false);
        }
        try {
            $decoded = json_decode($payload, false, 64, JSON_THROW_ON_ERROR);
        } catch (\JsonException $e) {
            throw new FrameProtocolException('malformed_json', 'Malformed JSON payload: ' . $e->getMessage(), false);
        }
        if (!$decoded instanceof \stdClass) {
            throw new FrameProtocolException('invalid_envelope', 'JSON envelope must be an object', false);
        }

        $seq = 0;
        if (property_exists($decoded, 'seq')) {
            if (!is_int($decoded->seq)) {
                throw new FrameProtocolException('invalid_envelope', 'Envelope field "seq" must be an integer', false);
            }
            $seq = $decoded->seq;
        }
        if (!property_exists($decoded, 'abi') || $decoded->abi !== LW_EXT_ABI_VERSION) {
            throw new FrameProtocolException(
                'invalid_abi',
                'Envelope field "abi" must strictly equal ' . LW_EXT_ABI_VERSION,
                false,
                $seq
            );
        }
        if (!property_exists($decoded, 'type') || !is_string($decoded->type) || $decoded->type === '') {
            throw new FrameProtocolException('invalid_envelope', 'Envelope field "type" must be a non-empty string', false, $seq);
        }
        if (!property_exists($decoded, 'body') || !$decoded->body instanceof \stdClass) {
            throw new FrameProtocolException('invalid_envelope', 'Envelope field "body" must be a JSON object', false, $seq);
        }

        $provider = null;
        if (property_exists($decoded, 'provider') && $decoded->provider !== null) {
            if (!is_string($decoded->provider)) {
                throw new FrameProtocolException('invalid_envelope', 'Envelope field "provider" must be a string', false, $seq);
            }
            $provider = $decoded->provider;
        }

        /** @var array<string, mixed> $bodyAssoc */
        $bodyAssoc = json_decode(json_encode($decoded->body, LW_JSON_ENCODE_FLAGS), true, 64, JSON_THROW_ON_ERROR);

        return [
            'abi' => LW_EXT_ABI_VERSION,
            'type' => $decoded->type,
            'seq' => $seq,
            'provider' => $provider,
            'body' => $bodyAssoc,
        ];
    }

    /**
     * @param resource $stream
     */
    private static function readExact($stream, int $length, bool $allowCleanEof): ?string
    {
        $buffer = '';
        $remaining = $length;
        while ($remaining > 0) {
            $chunk = @fread($stream, $remaining);
            if ($chunk === false) {
                if ($allowCleanEof && $buffer === '') {
                    return null;
                }
                throw new FrameProtocolException('read_error', 'Stream read failure mid-frame', true);
            }
            if ($chunk === '') {
                if (feof($stream)) {
                    if ($allowCleanEof && $buffer === '') {
                        return null;
                    }
                    $got = strlen($buffer);
                    throw new FrameProtocolException(
                        'truncated_frame',
                        "Unexpected EOF after {$got} of {$length} bytes",
                        true
                    );
                }
                usleep(1000);
                continue;
            }
            $buffer .= $chunk;
            $remaining -= strlen($chunk);
        }
        return $buffer;
    }

    /**
     * @param resource $stream
     */
    public static function writeAll($stream, string $bytes): void
    {
        $total = strlen($bytes);
        $written = 0;
        while ($written < $total) {
            $n = @fwrite($stream, substr($bytes, $written));
            if ($n === false || $n === 0) {
                throw new FrameProtocolException('write_error', 'Failed to write response frame to stream', true);
            }
            $written += $n;
        }
        @fflush($stream);
    }
}

final class PmmpSidecarHost
{
    private Server $server;
    private bool $shutdownRequested = false;

    public function __construct(?string $dataDir = null)
    {
        $this->server = new Server($dataDir);
    }

    public function isShutdownRequested(): bool
    {
        return $this->shutdownRequested;
    }

    /**
     * @param array{abi: int, type: string, seq: int, provider: ?string, body: array<string, mixed>} $env
     * @return array{0: string, 1: array<string, mixed>}
     */
    public function handle(array $env): array
    {
        $type = $env['type'];
        $body = $env['body'];

        // Buffer stray plugin echo/print so binary STDOUT is never corrupted.
        ob_start();
        try {
            $result = match ($type) {
                'hello' => $this->onHello($body),
                'ping' => $this->onPing($body),
                'load_plugin' => $this->onLoadPlugin($body),
                'unload_plugin' => $this->onUnloadPlugin($body),
                'list_plugins' => $this->onListPlugins(),
                'dispatch_event' => $this->onDispatchEvent($body),
                'dispatch_command' => $this->onDispatchCommand($body),
                'tick' => $this->onTick($body),
                'shutdown' => $this->onShutdown(),
                default => ['error', [
                    'ok' => false,
                    'code' => 'unknown_message_type',
                    'error' => "Unsupported ABI v1 message type: {$type}",
                    'request_type' => $type,
                ]],
            };
        } catch (PluginException $e) {
            $outputs = $this->server->drainOutputs();
            $result = ['error', [
                'ok' => false,
                'code' => 'plugin_error',
                'error' => $e->getMessage(),
                'request_type' => $type,
                'logs' => $outputs['logs'],
            ]];
        } catch (\Throwable $e) {
            $outputs = $this->server->drainOutputs();
            $result = ['error', [
                'ok' => false,
                'code' => 'internal_error',
                'error' => $e->getMessage(),
                'request_type' => $type,
                'logs' => $outputs['logs'],
            ]];
        } finally {
            $stray = ob_get_clean();
            if (is_string($stray) && $stray !== '') {
                @fwrite(STDERR, "[lw.pmmp_host] captured plugin stdout: {$stray}\n");
            }
        }
        return $result;
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onHello(array $body): array
    {
        return ['hello', [
            'ok' => true,
            'abi' => LW_EXT_ABI_VERSION,
            'provider' => LW_PMMP_PROVIDER,
            'provider_id' => LW_PMMP_PROVIDER_ID,
            'runtime' => 'php',
            'php_version' => PHP_VERSION,
            'php_zts' => PHP_ZTS === 1,
            'pmmp_api' => $this->server->getApiVersion(),
            'phar_supported' => class_exists(\Phar::class),
            'phar_readonly' => (bool)ini_get('phar.readonly'),
            'max_frame_bytes' => LW_EXT_MAX_FRAME_BYTES,
            'client' => isset($body['client']) ? (string)$body['client'] : 'unknown',
            'supported_messages' => [
                'hello', 'ping', 'load_plugin', 'unload_plugin', 'list_plugins',
                'dispatch_event', 'dispatch_command', 'tick', 'shutdown',
            ],
            'supported_events' => ['player_join', 'player_chat', 'block_break'],
        ]];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onPing(array $body): array
    {
        $resp = [
            'ok' => true,
            'pong' => true,
            'tick' => $this->server->getTick(),
            'plugin_count' => count($this->server->getPluginManager()->getPlugins()),
        ];
        if (array_key_exists('nonce', $body)) {
            $resp['nonce'] = $body['nonce'];
        }
        if (array_key_exists('timestamp_ms', $body)) {
            $resp['timestamp_ms'] = $body['timestamp_ms'];
        }
        return ['pong', $resp];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onLoadPlugin(array $body): array
    {
        if (!isset($body['path']) || !is_string($body['path']) || trim($body['path']) === '') {
            return ['error', [
                'ok' => false,
                'code' => 'invalid_argument',
                'error' => 'load_plugin requires non-empty string "path"',
                'request_type' => 'load_plugin',
            ]];
        }
        $dataDir = isset($body['data_dir']) && is_string($body['data_dir']) ? $body['data_dir'] : null;
        $info = $this->server->getPluginManager()->loadPlugin($body['path'], $dataDir);
        $outputs = $this->server->drainOutputs();

        return ['load_plugin_result', [
            'ok' => true,
            'plugin' => $info,
            'messages' => $outputs['messages'],
            'broadcasts' => $outputs['broadcasts'],
            'logs' => $outputs['logs'],
        ]];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onUnloadPlugin(array $body): array
    {
        if (!isset($body['name']) || !is_string($body['name']) || trim($body['name']) === '') {
            return ['error', [
                'ok' => false,
                'code' => 'invalid_argument',
                'error' => 'unload_plugin requires non-empty string "name"',
                'request_type' => 'unload_plugin',
            ]];
        }
        $res = $this->server->getPluginManager()->unloadPlugin($body['name']);
        $outputs = $this->server->drainOutputs();

        return ['unload_plugin_result', [
            'ok' => true,
            'name' => $res['name'],
            'unloaded' => $res['unloaded'],
            'cancelled_tasks' => $res['cancelled_tasks'],
            'unregistered_listeners' => $res['unregistered_listeners'],
            'unregistered_commands' => $res['unregistered_commands'],
            'disable_error' => $res['disable_error'],
            'messages' => $outputs['messages'],
            'broadcasts' => $outputs['broadcasts'],
            'logs' => $outputs['logs'],
        ]];
    }

    /**
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onListPlugins(): array
    {
        $plugins = $this->server->getPluginManager()->listPluginInfo();
        return ['list_plugins_result', [
            'ok' => true,
            'count' => count($plugins),
            'plugins' => $plugins,
        ]];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onDispatchEvent(array $body): array
    {
        $eventName = isset($body['event']) && is_string($body['event']) ? trim($body['event']) : '';
        if ($eventName === '') {
            return ['error', [
                'ok' => false,
                'code' => 'invalid_argument',
                'error' => 'dispatch_event requires non-empty string "event"',
                'request_type' => 'dispatch_event',
            ]];
        }

        /** @var array<string, mixed> $data */
        $data = (isset($body['data']) && is_array($body['data'])) ? array_merge($body, $body['data']) : $body;
        $playerName = isset($data['player']) && is_string($data['player']) && $data['player'] !== ''
            ? $data['player']
            : 'Player';
        $uuid = isset($data['uuid']) && is_string($data['uuid']) ? $data['uuid'] : '';
        $perms = self::stringList($data['permissions'] ?? []);
        $isOp = (bool)($data['is_op'] ?? false);

        $player = new Player($playerName, $this->server, $uuid, $perms, $isOp);
        $this->server->registerPlayer($player);
        $pm = $this->server->getPluginManager();

        if ($eventName === 'player_join') {
            $joinMsg = isset($data['join_message']) ? (string)$data['join_message'] : "{$playerName} joined the game";
            $ev = new PlayerJoinEvent($player, $joinMsg);
            $dispatch = $pm->callEvent($ev);
            $outputs = $this->server->drainOutputs();
            return ['dispatch_event_result', [
                'ok' => true,
                'event' => 'player_join',
                'native_event' => PlayerJoinEvent::class,
                'player' => $playerName,
                'cancelled' => false,
                'join_message' => $ev->getJoinMessage(),
                'handlers_invoked' => $dispatch['invoked'],
                'plugins_invoked' => $dispatch['plugins'],
                'errors' => $dispatch['errors'],
                'messages' => $outputs['messages'],
                'broadcasts' => $outputs['broadcasts'],
                'logs' => $outputs['logs'],
            ]];
        }

        if ($eventName === 'player_chat') {
            $message = isset($data['message']) ? (string)$data['message'] : '';
            $recipients = self::stringList($data['recipients'] ?? []);
            $ev = new PlayerChatEvent($player, $message, $recipients);
            $dispatch = $pm->callEvent($ev);
            $outputs = $this->server->drainOutputs();
            return ['dispatch_event_result', [
                'ok' => true,
                'event' => 'player_chat',
                'native_event' => PlayerChatEvent::class,
                'player' => $playerName,
                'cancelled' => $ev->isCancelled(),
                'message' => $ev->getMessage(),
                'handlers_invoked' => $dispatch['invoked'],
                'plugins_invoked' => $dispatch['plugins'],
                'errors' => $dispatch['errors'],
                'messages' => $outputs['messages'],
                'broadcasts' => $outputs['broadcasts'],
                'logs' => $outputs['logs'],
            ]];
        }

        if ($eventName === 'block_break') {
            $blockRaw = $data['block'] ?? 'minecraft:stone';
            if (is_array($blockRaw)) {
                $bName = isset($blockRaw['name']) ? (string)$blockRaw['name'] : 'minecraft:stone';
                $bType = isset($blockRaw['type_id']) ? (int)$blockRaw['type_id'] : 1;
                $bx = isset($blockRaw['x']) ? (int)$blockRaw['x'] : (int)($data['x'] ?? 0);
                $by = isset($blockRaw['y']) ? (int)$blockRaw['y'] : (int)($data['y'] ?? 64);
                $bz = isset($blockRaw['z']) ? (int)$blockRaw['z'] : (int)($data['z'] ?? 0);
                $bWorld = isset($blockRaw['world']) ? (string)$blockRaw['world'] : (string)($data['world'] ?? 'world');
            } else {
                $bName = (string)$blockRaw;
                $bType = (int)($data['type_id'] ?? 1);
                $bx = (int)($data['x'] ?? 0);
                $by = (int)($data['y'] ?? 64);
                $bz = (int)($data['z'] ?? 0);
                $bWorld = (string)($data['world'] ?? 'world');
            }
            $block = new Block($bName, $bType, new Position($bx, $by, $bz, $bWorld));
            $ev = new BlockBreakEvent(
                $player,
                $block,
                (bool)($data['insta_break'] ?? false),
                self::stringList($data['drops'] ?? []),
                max(0, (int)($data['xp_drops'] ?? 0))
            );
            $dispatch = $pm->callEvent($ev);
            $outputs = $this->server->drainOutputs();
            return ['dispatch_event_result', [
                'ok' => true,
                'event' => 'block_break',
                'native_event' => BlockBreakEvent::class,
                'player' => $playerName,
                'cancelled' => $ev->isCancelled(),
                'block' => $block->toArray(),
                'insta_break' => $ev->getInstaBreak(),
                'drops' => $ev->getDrops(),
                'xp_drops' => $ev->getXpDropAmount(),
                'handlers_invoked' => $dispatch['invoked'],
                'plugins_invoked' => $dispatch['plugins'],
                'errors' => $dispatch['errors'],
                'messages' => $outputs['messages'],
                'broadcasts' => $outputs['broadcasts'],
                'logs' => $outputs['logs'],
            ]];
        }

        return ['error', [
            'ok' => false,
            'code' => 'unknown_event',
            'error' => "Unsupported event type: {$eventName}",
            'request_type' => 'dispatch_event',
        ]];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onDispatchCommand(array $body): array
    {
        $rawCmd = isset($body['command']) && is_string($body['command']) ? trim($body['command']) : '';
        if ($rawCmd === '') {
            return ['error', [
                'ok' => false,
                'code' => 'invalid_argument',
                'error' => 'dispatch_command requires non-empty string "command"',
                'request_type' => 'dispatch_command',
            ]];
        }

        $clean = ltrim($rawCmd, '/');
        if (isset($body['args']) && is_array($body['args'])) {
            $label = $clean;
            $args = self::stringList($body['args']);
        } else {
            $parts = preg_split('/\s+/', $clean) ?: [];
            $label = $parts[0] ?? '';
            $args = array_values(array_slice($parts, 1));
        }

        $entry = $this->server->lookupCommand($label);
        if ($entry === null) {
            return ['error', [
                'ok' => false,
                'code' => 'unknown_command',
                'error' => "Unknown command: {$label}",
                'request_type' => 'dispatch_command',
                'command' => $label,
            ]];
        }

        $senderName = isset($body['sender']) && is_string($body['sender']) && $body['sender'] !== ''
            ? $body['sender']
            : 'CONSOLE';
        $senderType = isset($body['sender_type']) && is_string($body['sender_type'])
            ? strtolower($body['sender_type'])
            : (strcasecmp($senderName, 'CONSOLE') === 0 ? 'console' : 'player');
        $perms = self::stringList($body['permissions'] ?? []);
        $isOp = array_key_exists('is_op', $body) ? (bool)$body['is_op'] : ($senderType === 'console');

        if ($senderType === 'console') {
            $sender = new ConsoleCommandSender($this->server, $senderName, $perms, $isOp);
        } else {
            $sender = new Player($senderName, $this->server, '', $perms, $isOp);
            $this->server->registerPlayer($sender);
        }

        $cmd = clone $entry['command'];
        $cmd->setLabel($label);
        if (!$cmd->testPermissionSilent($sender)) {
            return ['error', [
                'ok' => false,
                'code' => 'permission_denied',
                'error' => "Sender '{$senderName}' lacks permission for command '/{$label}'",
                'request_type' => 'dispatch_command',
                'command' => $cmd->getName(),
                'required_permissions' => $cmd->getPermissions(),
            ]];
        }

        $handled = $entry['plugin']->onCommand($sender, $cmd, $label, $args);
        $outputs = $this->server->drainOutputs();

        return ['dispatch_command_result', [
            'ok' => true,
            'found' => true,
            'handled' => $handled,
            'plugin' => $entry['plugin']->getName(),
            'command' => $cmd->getName(),
            'label' => $label,
            'args' => $args,
            'sender' => $senderName,
            'messages' => $outputs['messages'],
            'broadcasts' => $outputs['broadcasts'],
            'logs' => $outputs['logs'],
        ]];
    }

    /**
     * @param array<string, mixed> $body
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onTick(array $body): array
    {
        $steps = 1;
        if (array_key_exists('steps', $body)) {
            if (!is_int($body['steps']) || $body['steps'] < 1 || $body['steps'] > LW_PMMP_MAX_TICK_STEPS) {
                return ['error', [
                    'ok' => false,
                    'code' => 'invalid_argument',
                    'error' => 'tick "steps" must be an integer in 1..' . LW_PMMP_MAX_TICK_STEPS,
                    'request_type' => 'tick',
                ]];
            }
            $steps = $body['steps'];
        }
        $res = $this->server->advanceTick($steps);
        $outputs = $this->server->drainOutputs();

        return ['tick_result', [
            'ok' => true,
            'tick' => $res['tick'],
            'steps' => $res['steps'],
            'tasks_executed' => $res['tasks_executed'],
            'tasks_run_count' => $res['tasks_run_count'],
            'pending_tasks' => $res['pending_tasks'],
            'errors' => $res['errors'],
            'messages' => $outputs['messages'],
            'broadcasts' => $outputs['broadcasts'],
            'logs' => $outputs['logs'],
        ]];
    }

    /**
     * @return array{0: string, 1: array<string, mixed>}
     */
    private function onShutdown(): array
    {
        $unloaded = $this->server->shutdownAllPlugins();
        $outputs = $this->server->drainOutputs();
        $this->shutdownRequested = true;

        return ['shutdown_result', [
            'ok' => true,
            'shutting_down' => true,
            'unloaded_plugins' => $unloaded,
            'tick' => $this->server->getTick(),
            'messages' => $outputs['messages'],
            'broadcasts' => $outputs['broadcasts'],
            'logs' => $outputs['logs'],
        ]];
    }

    /**
     * @return list<string>
     */
    private static function stringList(mixed $val): array
    {
        if (!is_array($val)) {
            return [];
        }
        $out = [];
        foreach ($val as $item) {
            if (is_scalar($item)) {
                $out[] = (string)$item;
            }
        }
        return $out;
    }
}

/**
 * @param resource $in
 * @param resource $out
 */
function serveStream(PmmpSidecarHost $host, $in, $out): int
{
    while (!$host->isShutdownRequested()) {
        try {
            $env = FrameCodec::readEnvelope($in);
        } catch (FrameProtocolException $e) {
            $errFrame = FrameCodec::encodeEnvelope('error', [
                'ok' => false,
                'code' => $e->errorCode,
                'error' => $e->getMessage(),
                'fatal' => $e->fatal,
            ], $e->seq);
            try {
                FrameCodec::writeAll($out, $errFrame);
            } catch (FrameProtocolException) {
            }
            @fwrite(STDERR, "[lw.pmmp_host] frame error ({$e->errorCode}): {$e->getMessage()}\n");
            if ($e->fatal) {
                return 1;
            }
            continue;
        }

        if ($env === null) {
            return 0;
        }

        [$respType, $respBody] = $host->handle($env);
        $frame = FrameCodec::encodeEnvelope($respType, $respBody, $env['seq']);
        try {
            FrameCodec::writeAll($out, $frame);
        } catch (FrameProtocolException $e) {
            @fwrite(STDERR, "[lw.pmmp_host] write error: {$e->getMessage()}\n");
            return 1;
        }
    }
    return 0;
}

/**
 * @param list<string> $argv
 * @return array{tcp: ?string, data_dir: ?string, once: bool, help: bool}
 */
function parseCliArgs(array $argv): array
{
    $opts = ['tcp' => null, 'data_dir' => null, 'once' => false, 'help' => false];
    $count = count($argv);
    for ($i = 1; $i < $count; $i++) {
        $arg = $argv[$i];
        if ($arg === '--help' || $arg === '-h') {
            $opts['help'] = true;
        } elseif ($arg === '--once') {
            $opts['once'] = true;
        } elseif ($arg === '--tcp') {
            if ($i + 1 >= $count) {
                throw new \InvalidArgumentException('--tcp requires a host:port argument');
            }
            $opts['tcp'] = $argv[++$i];
        } elseif (str_starts_with($arg, '--tcp=')) {
            $opts['tcp'] = substr($arg, 6);
        } elseif ($arg === '--data-dir') {
            if ($i + 1 >= $count) {
                throw new \InvalidArgumentException('--data-dir requires a directory path');
            }
            $opts['data_dir'] = $argv[++$i];
        } elseif (str_starts_with($arg, '--data-dir=')) {
            $opts['data_dir'] = substr($arg, 11);
        } else {
            throw new \InvalidArgumentException("Unknown option: {$arg}");
        }
    }
    return $opts;
}

function validateTcpEndpoint(string $endpoint): string
{
    $trimmed = trim($endpoint);
    if (
        preg_match('/^\[[0-9a-fA-F:]+\]:([0-9]{1,5})$/', $trimmed, $m) !== 1
        && preg_match('/^[A-Za-z0-9._-]+:([0-9]{1,5})$/', $trimmed, $m) !== 1
    ) {
        throw new \InvalidArgumentException("Invalid --tcp endpoint (expected host:port): {$endpoint}");
    }
    $port = (int)$m[1];
    if ($port < 0 || $port > 65535) {
        throw new \InvalidArgumentException("Invalid TCP port: {$port}");
    }
    return $trimmed;
}

function main(array $argv): int
{
    try {
        $opts = parseCliArgs($argv);
    } catch (\InvalidArgumentException $e) {
        @fwrite(STDERR, "Error: {$e->getMessage()}\n");
        return 2;
    }

    if ($opts['help']) {
        @fwrite(STDERR, "Usage: php pmmp_host.php [--tcp host:port] [--data-dir path] [--once]\n");
        return 0;
    }

    $host = new PmmpSidecarHost($opts['data_dir']);

    if ($opts['tcp'] !== null) {
        try {
            $endpoint = validateTcpEndpoint($opts['tcp']);
        } catch (\InvalidArgumentException $e) {
            @fwrite(STDERR, "Error: {$e->getMessage()}\n");
            return 2;
        }
        $errno = 0;
        $errstr = '';
        $serverSock = @stream_socket_server("tcp://{$endpoint}", $errno, $errstr);
        if ($serverSock === false) {
            @fwrite(STDERR, "Failed to bind tcp://{$endpoint}: [{$errno}] {$errstr}\n");
            return 1;
        }
        $bound = stream_socket_get_name($serverSock, false);
        @fwrite(STDERR, 'LISTENING ' . ($bound !== false ? $bound : $endpoint) . "\n");
        @fflush(STDERR);

        $exitCode = 0;
        while (!$host->isShutdownRequested()) {
            $client = @stream_socket_accept($serverSock, -1);
            if ($client === false) {
                continue;
            }
            stream_set_blocking($client, true);
            $exitCode = serveStream($host, $client, $client);
            @fclose($client);
            if ($opts['once']) {
                break;
            }
        }
        @fclose($serverSock);
        return $host->isShutdownRequested() ? 0 : $exitCode;
    }

    $stdin = fopen('php://stdin', 'rb');
    $stdout = fopen('php://stdout', 'wb');
    if ($stdin === false || $stdout === false) {
        @fwrite(STDERR, "Failed to open binary stdio streams\n");
        return 1;
    }
    stream_set_blocking($stdin, true);
    stream_set_blocking($stdout, true);

    $rc = serveStream($host, $stdin, $stdout);
    @fclose($stdin);
    @fclose($stdout);
    return $rc;
}

if (PHP_SAPI === 'cli' && isset($argv[0]) && realpath($argv[0]) === __FILE__) {
    exit(main($argv));
}
