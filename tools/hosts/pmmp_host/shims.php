<?php
declare(strict_types=1);

/**
 * LivingWorld PocketMine-MP v5 API Shims, Pure-PHP YAML Parser & PSR-4 Autoloader.
 *
 * Zero-dependency PHP 8.4 compatibility surface for executing real PocketMine-MP
 * (API 5.x) folder and .phar plugins inside the out-of-process sidecar host.
 *
 * Namespaces provided:
 * - LwPmmp (internal autoloader, permission evaluator & plugin.yml YAML subset parser)
 * - pocketmine\world
 * - pocketmine\block
 * - pocketmine\command
 * - pocketmine\player
 * - pocketmine\event (+ player, block)
 * - pocketmine\scheduler
 * - pocketmine\plugin
 * - pocketmine
 */

namespace LwPmmp {

    final class YamlParseException extends \RuntimeException
    {
    }

    /**
     * Minimal, indentation-aware pure-PHP YAML 1.2 subset parser for plugin.yml.
     * Supports nested maps, block sequences, inline flow lists/maps, comments,
     * single/double quoted scalars, and standard scalar types without ext-yaml.
     */
    final class YamlParser
    {
        /**
         * @return array<string|int, mixed>
         */
        public static function parse(string $input): array
        {
            if (str_starts_with($input, "\xEF\xBB\xBF")) {
                $input = substr($input, 3);
            }
            $input = str_replace(["\r\n", "\r"], "\n", $input);
            $rawLines = explode("\n", $input);

            /** @var list<array{indent: int, text: string, line: int}> $lines */
            $lines = [];
            foreach ($rawLines as $idx => $raw) {
                $lineNo = $idx + 1;
                $stripped = self::stripComment($raw);
                if (trim($stripped) === '') {
                    continue;
                }
                $trimmed = trim($stripped);
                if ($trimmed === '---' || $trimmed === '...') {
                    continue;
                }
                $indent = 0;
                $len = strlen($stripped);
                while ($indent < $len) {
                    $ch = $stripped[$indent];
                    if ($ch === ' ') {
                        $indent++;
                    } elseif ($ch === "\t") {
                        throw new YamlParseException("Tab indentation is not allowed in YAML at line {$lineNo}");
                    } else {
                        break;
                    }
                }
                $lines[] = [
                    'indent' => $indent,
                    'text' => rtrim(substr($stripped, $indent)),
                    'line' => $lineNo,
                ];
            }

            if ($lines === []) {
                return [];
            }

            $pos = 0;
            $result = self::parseBlock($lines, $pos, $lines[0]['indent']);
            if (!is_array($result)) {
                throw new YamlParseException('Top-level YAML document must be a mapping');
            }
            return $result;
        }

        /**
         * @param list<array{indent: int, text: string, line: int}> $lines
         */
        private static function parseBlock(array $lines, int &$pos, int $baseIndent): mixed
        {
            $count = count($lines);
            if ($pos >= $count) {
                return [];
            }

            $firstText = $lines[$pos]['text'];
            $isSeq = $firstText === '-' || str_starts_with($firstText, '- ');
            if ($isSeq) {
                return self::parseSequence($lines, $pos, $baseIndent);
            }
            return self::parseMapping($lines, $pos, $baseIndent);
        }

        /**
         * @param list<array{indent: int, text: string, line: int}> $lines
         * @return list<mixed>
         */
        private static function parseSequence(array $lines, int &$pos, int $baseIndent): array
        {
            $items = [];
            $count = count($lines);
            while ($pos < $count) {
                $entry = $lines[$pos];
                if ($entry['indent'] < $baseIndent) {
                    break;
                }
                if ($entry['indent'] > $baseIndent) {
                    throw new YamlParseException("Unexpected sequence indentation at line {$entry['line']}");
                }
                $text = $entry['text'];
                if ($text !== '-' && !str_starts_with($text, '- ')) {
                    break;
                }
                $rest = $text === '-' ? '' : ltrim(substr($text, 2));
                $pos++;

                if ($rest === '') {
                    if ($pos < $count && $lines[$pos]['indent'] > $baseIndent) {
                        $items[] = self::parseBlock($lines, $pos, $lines[$pos]['indent']);
                    } else {
                        $items[] = null;
                    }
                    continue;
                }

                $colonIdx = self::findMappingColon($rest);
                if ($colonIdx !== null && !str_starts_with($rest, '{') && !str_starts_with($rest, '[')) {
                    $key = self::parseKey(substr($rest, 0, $colonIdx), $entry['line']);
                    $valRaw = ltrim(substr($rest, $colonIdx + 1));
                    $itemMap = [];
                    if ($valRaw === '') {
                        if ($pos < $count && $lines[$pos]['indent'] > $baseIndent + 2) {
                            $itemMap[$key] = self::parseBlock($lines, $pos, $lines[$pos]['indent']);
                        } else {
                            $itemMap[$key] = null;
                        }
                    } else {
                        $itemMap[$key] = self::parseValue($valRaw, $entry['line']);
                    }
                    if ($pos < $count && $lines[$pos]['indent'] > $baseIndent) {
                        $extra = self::parseMapping($lines, $pos, $lines[$pos]['indent']);
                        $itemMap = array_merge($itemMap, $extra);
                    }
                    $items[] = $itemMap;
                } else {
                    $items[] = self::parseValue($rest, $entry['line']);
                }
            }
            return $items;
        }

        /**
         * @param list<array{indent: int, text: string, line: int}> $lines
         * @return array<string, mixed>
         */
        private static function parseMapping(array $lines, int &$pos, int $baseIndent): array
        {
            $map = [];
            $count = count($lines);
            while ($pos < $count) {
                $entry = $lines[$pos];
                if ($entry['indent'] < $baseIndent) {
                    break;
                }
                if ($entry['indent'] > $baseIndent) {
                    throw new YamlParseException("Unexpected mapping indentation at line {$entry['line']}");
                }
                $text = $entry['text'];
                if ($text === '-' || str_starts_with($text, '- ')) {
                    break;
                }
                $colonIdx = self::findMappingColon($text);
                if ($colonIdx === null) {
                    throw new YamlParseException("Expected 'key: value' at line {$entry['line']}");
                }
                $key = self::parseKey(substr($text, 0, $colonIdx), $entry['line']);
                $valRaw = ltrim(substr($text, $colonIdx + 1));
                $pos++;

                if ($valRaw === '') {
                    if ($pos < $count && $lines[$pos]['indent'] > $baseIndent) {
                        $map[$key] = self::parseBlock($lines, $pos, $lines[$pos]['indent']);
                    } elseif (
                        $pos < $count
                        && $lines[$pos]['indent'] === $baseIndent
                        && ($lines[$pos]['text'] === '-' || str_starts_with($lines[$pos]['text'], '- '))
                    ) {
                        $map[$key] = self::parseSequence($lines, $pos, $baseIndent);
                    } else {
                        $map[$key] = [];
                    }
                } else {
                    $map[$key] = self::parseValue($valRaw, $entry['line']);
                }
            }
            return $map;
        }

        private static function stripComment(string $line): string
        {
            $sq = false;
            $dq = false;
            $len = strlen($line);
            for ($i = 0; $i < $len; $i++) {
                $ch = $line[$i];
                if ($dq) {
                    if ($ch === '\\' && $i + 1 < $len) {
                        $i++;
                        continue;
                    }
                    if ($ch === '"') {
                        $dq = false;
                    }
                } elseif ($sq) {
                    if ($ch === "'" && $i + 1 < $len && $line[$i + 1] === "'") {
                        $i++;
                        continue;
                    }
                    if ($ch === "'") {
                        $sq = false;
                    }
                } elseif ($ch === "'") {
                    $sq = true;
                } elseif ($ch === '"') {
                    $dq = true;
                } elseif ($ch === '#' && ($i === 0 || $line[$i - 1] === ' ' || $line[$i - 1] === "\t")) {
                    return substr($line, 0, $i);
                }
            }
            return $line;
        }

        private static function findMappingColon(string $text): ?int
        {
            $sq = false;
            $dq = false;
            $depth = 0;
            $len = strlen($text);
            for ($i = 0; $i < $len; $i++) {
                $ch = $text[$i];
                if ($dq) {
                    if ($ch === '\\' && $i + 1 < $len) {
                        $i++;
                        continue;
                    }
                    if ($ch === '"') {
                        $dq = false;
                    }
                } elseif ($sq) {
                    if ($ch === "'" && $i + 1 < $len && $text[$i + 1] === "'") {
                        $i++;
                        continue;
                    }
                    if ($ch === "'") {
                        $sq = false;
                    }
                } elseif ($ch === "'") {
                    $sq = true;
                } elseif ($ch === '"') {
                    $dq = true;
                } elseif ($ch === '[' || $ch === '{') {
                    $depth++;
                } elseif ($ch === ']' || $ch === '}') {
                    if ($depth > 0) {
                        $depth--;
                    }
                } elseif ($ch === ':' && $depth === 0) {
                    if ($i + 1 === $len || $text[$i + 1] === ' ' || $text[$i + 1] === "\t") {
                        return $i;
                    }
                }
            }
            return null;
        }

        private static function parseKey(string $raw, int $lineNo): string
        {
            $trimmed = trim($raw);
            if ($trimmed === '') {
                throw new YamlParseException("Empty mapping key at line {$lineNo}");
            }
            return (string)self::parseScalar($trimmed, true);
        }

        private static function parseValue(string $raw, int $lineNo): mixed
        {
            $trimmed = trim($raw);
            if (str_starts_with($trimmed, '[') && str_ends_with($trimmed, ']')) {
                $inner = trim(substr($trimmed, 1, -1));
                if ($inner === '') {
                    return [];
                }
                $out = [];
                foreach (self::splitFlow($inner, $lineNo) as $part) {
                    $out[] = self::parseValue($part, $lineNo);
                }
                return $out;
            }
            if (str_starts_with($trimmed, '{') && str_ends_with($trimmed, '}')) {
                $inner = trim(substr($trimmed, 1, -1));
                if ($inner === '') {
                    return [];
                }
                $out = [];
                foreach (self::splitFlow($inner, $lineNo) as $part) {
                    $colonIdx = self::findMappingColon($part);
                    if ($colonIdx === null) {
                        throw new YamlParseException("Invalid inline mapping entry at line {$lineNo}");
                    }
                    $k = self::parseKey(substr($part, 0, $colonIdx), $lineNo);
                    $v = ltrim(substr($part, $colonIdx + 1));
                    $out[$k] = $v === '' ? null : self::parseValue($v, $lineNo);
                }
                return $out;
            }
            return self::parseScalar($trimmed, false);
        }

        /**
         * @return list<string>
         */
        private static function splitFlow(string $inner, int $lineNo): array
        {
            $parts = [];
            $buf = '';
            $sq = false;
            $dq = false;
            $depth = 0;
            $len = strlen($inner);
            for ($i = 0; $i < $len; $i++) {
                $ch = $inner[$i];
                if ($dq) {
                    $buf .= $ch;
                    if ($ch === '\\' && $i + 1 < $len) {
                        $buf .= $inner[++$i];
                    } elseif ($ch === '"') {
                        $dq = false;
                    }
                } elseif ($sq) {
                    $buf .= $ch;
                    if ($ch === "'" && $i + 1 < $len && $inner[$i + 1] === "'") {
                        $buf .= $inner[++$i];
                    } elseif ($ch === "'") {
                        $sq = false;
                    }
                } elseif ($ch === '"') {
                    $dq = true;
                    $buf .= $ch;
                } elseif ($ch === "'") {
                    $sq = true;
                    $buf .= $ch;
                } elseif ($ch === '[' || $ch === '{') {
                    $depth++;
                    $buf .= $ch;
                } elseif ($ch === ']' || $ch === '}') {
                    $depth--;
                    if ($depth < 0) {
                        throw new YamlParseException("Unbalanced bracket in flow expression at line {$lineNo}");
                    }
                    $buf .= $ch;
                } elseif ($ch === ',' && $depth === 0) {
                    $parts[] = trim($buf);
                    $buf = '';
                } else {
                    $buf .= $ch;
                }
            }
            if ($sq || $dq || $depth !== 0) {
                throw new YamlParseException("Unterminated flow expression at line {$lineNo}");
            }
            if (trim($buf) !== '') {
                $parts[] = trim($buf);
            }
            return $parts;
        }

        private static function parseScalar(string $raw, bool $forceString): mixed
        {
            $len = strlen($raw);
            if ($len >= 2 && $raw[0] === '"' && $raw[$len - 1] === '"') {
                $decoded = json_decode($raw, false);
                return is_string($decoded) ? $decoded : stripcslashes(substr($raw, 1, -1));
            }
            if ($len >= 2 && $raw[0] === "'" && $raw[$len - 1] === "'") {
                return str_replace("''", "'", substr($raw, 1, -1));
            }
            if ($forceString) {
                return $raw;
            }
            $lower = strtolower($raw);
            if ($lower === 'true') {
                return true;
            }
            if ($lower === 'false') {
                return false;
            }
            if ($lower === 'null' || $raw === '~') {
                return null;
            }
            if (preg_match('/^-?(0|[1-9][0-9]*)$/', $raw) === 1) {
                return (int)$raw;
            }
            if (preg_match('/^-?[0-9]+\.[0-9]+$/', $raw) === 1) {
                return (float)$raw;
            }
            return $raw;
        }
    }

    /**
     * PSR-4 autoloader supporting both filesystem directories and phar:// URIs.
     * Tracks mappings per plugin so prefixes can be removed on plugin unload.
     */
    final class Psr4Autoloader
    {
        private bool $registered = false;

        /** @var array<string, list<array{prefix: string, baseDir: string}>> */
        private array $byPlugin = [];

        public function register(): void
        {
            if (!$this->registered) {
                spl_autoload_register([$this, 'loadClass']);
                $this->registered = true;
            }
        }

        public function addPluginNamespace(string $pluginName, string $prefix, string $baseDir): void
        {
            $normPrefix = trim($prefix, '\\');
            if ($normPrefix !== '') {
                $normPrefix .= '\\';
            }
            $normBase = rtrim(str_replace('\\', '/', $baseDir), '/') . '/';
            $this->byPlugin[$pluginName][] = [
                'prefix' => $normPrefix,
                'baseDir' => $normBase,
            ];
            $this->register();
        }

        public function removePlugin(string $pluginName): void
        {
            unset($this->byPlugin[$pluginName]);
        }

        public function loadClass(string $class): bool
        {
            $normClass = ltrim($class, '\\');
            if (preg_match('/^[A-Za-z_][A-Za-z0-9_]*(\\\\[A-Za-z_][A-Za-z0-9_]*)*$/', $normClass) !== 1) {
                return false;
            }
            foreach ($this->byPlugin as $entries) {
                foreach ($entries as $entry) {
                    $prefix = $entry['prefix'];
                    if ($prefix !== '' && !str_starts_with($normClass, $prefix)) {
                        continue;
                    }
                    $relative = $prefix === '' ? $normClass : substr($normClass, strlen($prefix));
                    $file = $entry['baseDir'] . str_replace('\\', '/', $relative) . '.php';
                    if (is_file($file)) {
                        require_once $file;
                        return true;
                    }
                }
            }
            return false;
        }
    }

    /**
     * Shared permission evaluator aligned with LivingWorld permission rules:
     * explicit deny (-perm or -prefix.*) overrides op/wildcard/exact grants.
     */
    final class PermissionEvaluator
    {
        /**
         * @param list<string> $granted
         */
        public static function hasPermission(array $granted, string $required, bool $isOp): bool
        {
            if ($required === '') {
                return true;
            }
            $set = array_flip($granted);
            if (isset($set['-' . $required])) {
                return false;
            }
            if ($isOp || isset($set['*']) || isset($set[$required])) {
                return true;
            }
            $parts = explode('.', $required);
            for ($i = count($parts) - 1; $i > 0; $i--) {
                $prefix = implode('.', array_slice($parts, 0, $i)) . '.*';
                if (isset($set['-' . $prefix])) {
                    return false;
                }
                if (isset($set[$prefix])) {
                    return true;
                }
            }
            return false;
        }
    }
}

namespace pocketmine\world {

    class Position
    {
        public function __construct(
            public readonly int $x = 0,
            public readonly int $y = 64,
            public readonly int $z = 0,
            public readonly string $worldName = 'world',
        ) {
        }

        public function getX(): int
        {
            return $this->x;
        }

        public function getY(): int
        {
            return $this->y;
        }

        public function getZ(): int
        {
            return $this->z;
        }

        public function getFloorX(): int
        {
            return $this->x;
        }

        public function getFloorY(): int
        {
            return $this->y;
        }

        public function getFloorZ(): int
        {
            return $this->z;
        }

        public function getWorldName(): string
        {
            return $this->worldName;
        }

        /**
         * @return array{x: int, y: int, z: int, world: string}
         */
        public function toArray(): array
        {
            return [
                'x' => $this->x,
                'y' => $this->y,
                'z' => $this->z,
                'world' => $this->worldName,
            ];
        }
    }
}

namespace pocketmine\block {

    use pocketmine\world\Position;

    class Block
    {
        private Position $position;

        public function __construct(
            private readonly string $name = 'minecraft:stone',
            private readonly int $typeId = 1,
            ?Position $position = null,
        ) {
            $this->position = $position ?? new Position();
        }

        public function getName(): string
        {
            return $this->name;
        }

        public function getTypeId(): int
        {
            return $this->typeId;
        }

        public function getPosition(): Position
        {
            return $this->position;
        }

        /**
         * @return array{name: string, type_id: int, x: int, y: int, z: int, world: string}
         */
        public function toArray(): array
        {
            return [
                'name' => $this->name,
                'type_id' => $this->typeId,
                'x' => $this->position->getX(),
                'y' => $this->position->getY(),
                'z' => $this->position->getZ(),
                'world' => $this->position->getWorldName(),
            ];
        }
    }
}

namespace pocketmine\command {

    use LwPmmp\PermissionEvaluator;
    use pocketmine\Server;

    interface CommandSender
    {
        public function getName(): string;

        public function sendMessage(string $message): void;

        public function getServer(): Server;

        public function hasPermission(string $name): bool;
    }

    interface CommandExecutor
    {
        /**
         * @param list<string> $args
         */
        public function onCommand(CommandSender $sender, Command $command, string $label, array $args): bool;
    }

    class Command
    {
        private string $label;
        private string $usageMessage;
        /** @var list<string> */
        private array $aliases;
        /** @var list<string> */
        private array $permissions = [];

        /**
         * @param list<string> $aliases
         */
        public function __construct(
            private readonly string $name,
            private string $description = '',
            ?string $usageMessage = null,
            array $aliases = [],
        ) {
            $this->label = $name;
            $this->usageMessage = $usageMessage ?? ('/' . $name);
            $this->aliases = array_values(array_map('strval', $aliases));
        }

        public function getName(): string
        {
            return $this->name;
        }

        public function getLabel(): string
        {
            return $this->label;
        }

        public function setLabel(string $label): bool
        {
            $this->label = $label;
            return true;
        }

        public function getDescription(): string
        {
            return $this->description;
        }

        public function setDescription(string $description): void
        {
            $this->description = $description;
        }

        public function getUsage(): string
        {
            return $this->usageMessage;
        }

        public function setUsage(string $usage): void
        {
            $this->usageMessage = $usage;
        }

        /**
         * @return list<string>
         */
        public function getAliases(): array
        {
            return $this->aliases;
        }

        /**
         * @param list<string> $aliases
         */
        public function setAliases(array $aliases): void
        {
            $this->aliases = array_values(array_map('strval', $aliases));
        }

        /**
         * @return list<string>
         */
        public function getPermissions(): array
        {
            return $this->permissions;
        }

        public function setPermission(?string $permission): void
        {
            if ($permission === null || trim($permission) === '') {
                $this->permissions = [];
                return;
            }
            $this->permissions = array_values(array_filter(
                array_map('trim', explode(';', $permission)),
                static fn(string $p): bool => $p !== ''
            ));
        }

        public function testPermissionSilent(CommandSender $target): bool
        {
            if ($this->permissions === []) {
                return true;
            }
            foreach ($this->permissions as $perm) {
                if ($target->hasPermission($perm)) {
                    return true;
                }
            }
            return false;
        }
    }

    class ConsoleCommandSender implements CommandSender
    {
        /** @var list<string> */
        private array $messages = [];

        /**
         * @param list<string> $permissions
         */
        public function __construct(
            private readonly Server $server,
            private readonly string $name = 'CONSOLE',
            private readonly array $permissions = [],
            private readonly bool $isOp = true,
        ) {
        }

        public function getName(): string
        {
            return $this->name;
        }

        public function sendMessage(string $message): void
        {
            $this->messages[] = $message;
            $this->server->recordOutboundMessage($this->name, $message);
        }

        /**
         * @return list<string>
         */
        public function getSentMessages(): array
        {
            return $this->messages;
        }

        public function getServer(): Server
        {
            return $this->server;
        }

        public function hasPermission(string $name): bool
        {
            return PermissionEvaluator::hasPermission($this->permissions, $name, $this->isOp);
        }
    }
}

namespace pocketmine\player {

    use LwPmmp\PermissionEvaluator;
    use pocketmine\command\CommandSender;
    use pocketmine\Server;

    class Player implements CommandSender
    {
        private Server $server;
        /** @var list<string> */
        private array $sentMessages = [];

        /**
         * @param list<string> $permissions
         */
        public function __construct(
            private readonly string $name,
            ?Server $server = null,
            private readonly string $uuid = '',
            private readonly array $permissions = [],
            private readonly bool $isOp = false,
            private bool $online = true,
        ) {
            $resolved = $server ?? Server::getInstance();
            if ($resolved === null) {
                throw new \RuntimeException('Server instance is not initialized');
            }
            $this->server = $resolved;
        }

        public function getName(): string
        {
            return $this->name;
        }

        public function getDisplayName(): string
        {
            return $this->name;
        }

        public function getUniqueId(): string
        {
            return $this->uuid;
        }

        public function isOnline(): bool
        {
            return $this->online;
        }

        public function setOnline(bool $online): void
        {
            $this->online = $online;
        }

        public function isOp(): bool
        {
            return $this->isOp;
        }

        public function sendMessage(string $message): void
        {
            $this->sentMessages[] = $message;
            $this->server->recordOutboundMessage($this->name, $message);
        }

        /**
         * @return list<string>
         */
        public function getSentMessages(): array
        {
            return $this->sentMessages;
        }

        public function getServer(): Server
        {
            return $this->server;
        }

        public function hasPermission(string $name): bool
        {
            return PermissionEvaluator::hasPermission($this->permissions, $name, $this->isOp);
        }
    }
}

namespace pocketmine\event {

    use pocketmine\Server;

    interface Listener
    {
    }

    interface Cancellable
    {
        public function isCancelled(): bool;

        public function cancel(): void;

        public function uncancel(): void;
    }

    trait CancellableTrait
    {
        private bool $isCancelled = false;

        public function isCancelled(): bool
        {
            return $this->isCancelled;
        }

        public function cancel(): void
        {
            $this->isCancelled = true;
        }

        public function uncancel(): void
        {
            $this->isCancelled = false;
        }
    }

    final class EventPriority
    {
        public const LOWEST = 5;
        public const LOW = 4;
        public const NORMAL = 3;
        public const HIGH = 2;
        public const HIGHEST = 1;
        public const MONITOR = 0;

        public const ALL = [
            self::LOWEST,
            self::LOW,
            self::NORMAL,
            self::HIGH,
            self::HIGHEST,
            self::MONITOR,
        ];

        public static function fromString(string $name): int
        {
            return match (strtoupper(trim($name))) {
                'LOWEST' => self::LOWEST,
                'LOW' => self::LOW,
                'NORMAL' => self::NORMAL,
                'HIGH' => self::HIGH,
                'HIGHEST' => self::HIGHEST,
                'MONITOR' => self::MONITOR,
                default => throw new \InvalidArgumentException("Unknown event priority: {$name}"),
            };
        }
    }

    abstract class Event
    {
        protected ?string $eventName = null;

        final public function getEventName(): string
        {
            return $this->eventName ?? static::class;
        }

        public function call(): void
        {
            $server = Server::getInstance();
            if ($server !== null) {
                $server->getPluginManager()->callEvent($this);
            }
        }
    }
}

namespace pocketmine\event\player {

    use pocketmine\command\CommandSender;
    use pocketmine\event\Cancellable;
    use pocketmine\event\CancellableTrait;
    use pocketmine\event\Event;
    use pocketmine\player\Player;

    abstract class PlayerEvent extends Event
    {
        public function __construct(protected Player $player)
        {
        }

        public function getPlayer(): Player
        {
            return $this->player;
        }
    }

    class PlayerJoinEvent extends PlayerEvent
    {
        public function __construct(
            Player $player,
            protected string $joinMessage = '',
        ) {
            parent::__construct($player);
        }

        public function getJoinMessage(): string
        {
            return $this->joinMessage;
        }

        public function setJoinMessage(string $joinMessage): void
        {
            $this->joinMessage = $joinMessage;
        }
    }

    class PlayerChatEvent extends PlayerEvent implements Cancellable
    {
        use CancellableTrait;

        /**
         * @param list<CommandSender|string> $recipients
         */
        public function __construct(
            Player $player,
            protected string $message,
            protected array $recipients = [],
        ) {
            parent::__construct($player);
        }

        public function getMessage(): string
        {
            return $this->message;
        }

        public function setMessage(string $message): void
        {
            $this->message = $message;
        }

        /**
         * @return list<CommandSender|string>
         */
        public function getRecipients(): array
        {
            return $this->recipients;
        }

        /**
         * @param list<CommandSender|string> $recipients
         */
        public function setRecipients(array $recipients): void
        {
            $this->recipients = $recipients;
        }
    }
}

namespace pocketmine\event\block {

    use pocketmine\block\Block;
    use pocketmine\event\Cancellable;
    use pocketmine\event\CancellableTrait;
    use pocketmine\event\Event;
    use pocketmine\player\Player;

    abstract class BlockEvent extends Event
    {
        public function __construct(private readonly Block $block)
        {
        }

        public function getBlock(): Block
        {
            return $this->block;
        }
    }

    class BlockBreakEvent extends BlockEvent implements Cancellable
    {
        use CancellableTrait;

        /**
         * @param list<string> $drops
         */
        public function __construct(
            protected Player $player,
            Block $block,
            protected bool $instaBreak = false,
            protected array $drops = [],
            protected int $xpDrops = 0,
        ) {
            parent::__construct($block);
        }

        public function getPlayer(): Player
        {
            return $this->player;
        }

        public function getInstaBreak(): bool
        {
            return $this->instaBreak;
        }

        public function setInstaBreak(bool $instaBreak): void
        {
            $this->instaBreak = $instaBreak;
        }

        /**
         * @return list<string>
         */
        public function getDrops(): array
        {
            return $this->drops;
        }

        /**
         * @param list<string> $drops
         */
        public function setDrops(array $drops): void
        {
            $this->drops = array_values(array_map('strval', $drops));
        }

        public function getXpDropAmount(): int
        {
            return $this->xpDrops;
        }

        public function setXpDropAmount(int $amount): void
        {
            if ($amount < 0) {
                throw new \InvalidArgumentException('XP drop amount cannot be negative');
            }
            $this->xpDrops = $amount;
        }
    }
}

namespace pocketmine\scheduler {

    final class CancelTaskException extends \RuntimeException
    {
    }

    abstract class Task
    {
        private ?TaskHandler $handler = null;

        final public function getHandler(): ?TaskHandler
        {
            return $this->handler;
        }

        final public function setHandler(?TaskHandler $handler): void
        {
            if ($this->handler === null || $handler === null) {
                $this->handler = $handler;
            }
        }

        public function getName(): string
        {
            return static::class;
        }

        abstract public function onRun(): void;

        public function onCancel(): void
        {
        }
    }

    final class TaskHandler
    {
        private bool $cancelled = false;
        private int $nextRun;

        public function __construct(
            private readonly int $taskId,
            private readonly Task $task,
            private readonly int $delay,
            private readonly int $period,
            int $nextRun,
            private readonly ?string $owner = null,
        ) {
            $this->nextRun = $nextRun;
            $this->task->setHandler($this);
        }

        public function getTaskId(): int
        {
            return $this->taskId;
        }

        public function getTask(): Task
        {
            return $this->task;
        }

        public function getTaskName(): string
        {
            return $this->task->getName();
        }

        public function getOwner(): ?string
        {
            return $this->owner;
        }

        public function getDelay(): int
        {
            return $this->delay;
        }

        public function getPeriod(): int
        {
            return $this->period;
        }

        public function isDelayed(): bool
        {
            return $this->delay > 0;
        }

        public function isRepeating(): bool
        {
            return $this->period > 0;
        }

        public function getNextRun(): int
        {
            return $this->nextRun;
        }

        public function setNextRun(int $tick): void
        {
            $this->nextRun = $tick;
        }

        public function isCancelled(): bool
        {
            return $this->cancelled;
        }

        public function cancel(): void
        {
            if (!$this->cancelled) {
                $this->cancelled = true;
                try {
                    $this->task->onCancel();
                } finally {
                    $this->task->setHandler(null);
                }
            }
        }
    }

    class TaskScheduler
    {
        private bool $enabled = true;
        private int $currentTick;
        private int $nextTaskId = 1;
        /** @var array<int, TaskHandler> */
        private array $tasks = [];

        public function __construct(
            private readonly ?string $owner = null,
            int $initialTick = 0,
        ) {
            $this->currentTick = $initialTick;
        }

        public function isEnabled(): bool
        {
            return $this->enabled;
        }

        public function setEnabled(bool $enabled): void
        {
            $this->enabled = $enabled;
        }

        public function getCurrentTick(): int
        {
            return $this->currentTick;
        }

        public function getPendingCount(): int
        {
            $count = 0;
            foreach ($this->tasks as $h) {
                if (!$h->isCancelled()) {
                    $count++;
                }
            }
            return $count;
        }

        public function scheduleTask(Task $task): TaskHandler
        {
            return $this->addTask($task, 0, -1);
        }

        public function scheduleDelayedTask(Task $task, int $delay): TaskHandler
        {
            if ($delay < 0) {
                throw new \InvalidArgumentException('Delay must be >= 0');
            }
            return $this->addTask($task, $delay, -1);
        }

        public function scheduleRepeatingTask(Task $task, int $period): TaskHandler
        {
            if ($period <= 0) {
                throw new \InvalidArgumentException('Period must be > 0');
            }
            return $this->addTask($task, 0, $period);
        }

        public function scheduleDelayedRepeatingTask(Task $task, int $delay, int $period): TaskHandler
        {
            if ($delay < 0) {
                throw new \InvalidArgumentException('Delay must be >= 0');
            }
            if ($period <= 0) {
                throw new \InvalidArgumentException('Period must be > 0');
            }
            return $this->addTask($task, $delay, $period);
        }

        private function addTask(Task $task, int $delay, int $period): TaskHandler
        {
            if (!$this->enabled) {
                throw new \LogicException('Cannot schedule task while scheduler is disabled');
            }
            if ($task->getHandler() !== null) {
                throw new \LogicException('Task is already scheduled');
            }
            $id = $this->nextTaskId++;
            $nextRun = $delay === 0 ? ($this->currentTick + 1) : ($this->currentTick + $delay);
            $handler = new TaskHandler($id, $task, $delay, $period, $nextRun, $this->owner);
            $this->tasks[$id] = $handler;
            return $handler;
        }

        /**
         * Advances this scheduler to $targetTick (or +1 when omitted) and executes due tasks.
         *
         * @return array{executed: list<array{task_id: int, task: string, owner: ?string, tick: int, repeating: bool}>, errors: list<array{task_id: int, task: string, owner: ?string, error: string}>}
         */
        public function tick(?int $targetTick = null): array
        {
            $this->currentTick = $targetTick ?? ($this->currentTick + 1);
            $executed = [];
            $errors = [];

            if (!$this->enabled) {
                return ['executed' => $executed, 'errors' => $errors];
            }

            $snapshot = array_values($this->tasks);
            foreach ($snapshot as $handler) {
                $id = $handler->getTaskId();
                if (!isset($this->tasks[$id]) || $handler->isCancelled()) {
                    unset($this->tasks[$id]);
                    continue;
                }
                if ($handler->getNextRun() > $this->currentTick) {
                    continue;
                }

                $shouldCancel = !$handler->isRepeating();
                try {
                    $handler->getTask()->onRun();
                    $executed[] = [
                        'task_id' => $id,
                        'task' => $handler->getTaskName(),
                        'owner' => $handler->getOwner(),
                        'tick' => $this->currentTick,
                        'repeating' => $handler->isRepeating(),
                    ];
                } catch (CancelTaskException) {
                    $executed[] = [
                        'task_id' => $id,
                        'task' => $handler->getTaskName(),
                        'owner' => $handler->getOwner(),
                        'tick' => $this->currentTick,
                        'repeating' => $handler->isRepeating(),
                    ];
                    $shouldCancel = true;
                } catch (\Throwable $e) {
                    $errors[] = [
                        'task_id' => $id,
                        'task' => $handler->getTaskName(),
                        'owner' => $handler->getOwner(),
                        'error' => $e->getMessage(),
                    ];
                }

                if ($handler->isCancelled()) {
                    unset($this->tasks[$id]);
                } elseif ($shouldCancel) {
                    $handler->cancel();
                    unset($this->tasks[$id]);
                } else {
                    $handler->setNextRun($this->currentTick + $handler->getPeriod());
                }
            }

            return ['executed' => $executed, 'errors' => $errors];
        }

        public function mainThreadHeartbeat(int $currentTick): void
        {
            $this->tick($currentTick);
        }

        public function cancelAllTasks(): int
        {
            $cancelled = 0;
            foreach ($this->tasks as $handler) {
                if (!$handler->isCancelled()) {
                    $handler->cancel();
                    $cancelled++;
                }
            }
            $this->tasks = [];
            return $cancelled;
        }
    }
}

namespace pocketmine\plugin {

    use LwPmmp\Psr4Autoloader;
    use LwPmmp\YamlParseException;
    use LwPmmp\YamlParser;
    use pocketmine\command\Command;
    use pocketmine\command\CommandExecutor;
    use pocketmine\command\CommandSender;
    use pocketmine\event\Cancellable;
    use pocketmine\event\Event;
    use pocketmine\event\EventPriority;
    use pocketmine\event\Listener;
    use pocketmine\scheduler\TaskScheduler;
    use pocketmine\Server;

    class PluginException extends \RuntimeException
    {
    }

    class PluginLogger
    {
        public function __construct(
            private readonly Server $server,
            private readonly string $prefix = 'Server',
        ) {
        }

        public function log(string $level, string $message): void
        {
            $this->server->recordLog(strtolower($level), $this->prefix, $message);
        }

        public function emergency(string $message): void
        {
            $this->log('emergency', $message);
        }

        public function alert(string $message): void
        {
            $this->log('alert', $message);
        }

        public function critical(string $message): void
        {
            $this->log('critical', $message);
        }

        public function error(string $message): void
        {
            $this->log('error', $message);
        }

        public function warning(string $message): void
        {
            $this->log('warning', $message);
        }

        public function notice(string $message): void
        {
            $this->log('notice', $message);
        }

        public function info(string $message): void
        {
            $this->log('info', $message);
        }

        public function debug(string $message): void
        {
            $this->log('debug', $message);
        }
    }

    class PluginDescription
    {
        private string $name;
        private string $version;
        private string $main;
        /** @var list<string> */
        private array $api;
        private string $srcNamespacePrefix = '';
        /** @var array<string, array<string, mixed>> */
        private array $commands = [];
        private string $description = '';
        /** @var list<string> */
        private array $authors = [];
        private string $website = '';
        private string $prefix = '';
        /** @var list<string> */
        private array $depend = [];
        /** @var list<string> */
        private array $softDepend = [];
        /** @var array<string, mixed> */
        private array $permissions = [];
        /** @var array<string|int, mixed> */
        private array $map;

        /**
         * @param string|array<string|int, mixed> $yamlString
         */
        public function __construct(string|array $yamlString)
        {
            if (is_string($yamlString)) {
                try {
                    $map = YamlParser::parse($yamlString);
                } catch (YamlParseException $e) {
                    throw new PluginException('Invalid plugin.yml YAML: ' . $e->getMessage(), 0, $e);
                }
            } else {
                $map = $yamlString;
            }
            $this->map = $map;

            foreach (['name', 'version', 'main', 'api'] as $required) {
                if (!array_key_exists($required, $map) || $map[$required] === null || $map[$required] === '') {
                    throw new PluginException("Missing required plugin.yml field: {$required}");
                }
            }

            $name = preg_replace('/[^A-Za-z0-9 _.-]/', '', (string)$map['name']) ?? '';
            $name = str_replace(' ', '_', trim($name));
            if ($name === '') {
                throw new PluginException('Invalid plugin.yml name');
            }
            $this->name = $name;
            $this->version = trim((string)$map['version']);
            $this->main = ltrim(trim((string)$map['main']), '\\');
            if (preg_match('/^[A-Za-z_][A-Za-z0-9_]*(\\\\[A-Za-z_][A-Za-z0-9_]*)*$/', $this->main) !== 1) {
                throw new PluginException("Invalid plugin.yml main class: {$this->main}");
            }
            if (str_starts_with(strtolower($this->main), 'pocketmine\\')) {
                throw new PluginException('Plugin main class cannot live inside the pocketmine\\ namespace');
            }

            $rawApi = $map['api'];
            $apiList = is_array($rawApi) ? array_values(array_map('strval', $rawApi)) : [(string)$rawApi];
            $apiList = array_values(array_filter(array_map('trim', $apiList), static fn(string $v): bool => $v !== ''));
            if ($apiList === []) {
                throw new PluginException('plugin.yml api field must specify at least one version');
            }
            $hasV5 = false;
            foreach ($apiList as $ver) {
                if (preg_match('/^5(\.[0-9]+){0,2}(?:-[A-Za-z0-9.+-]+)?$/', $ver) === 1) {
                    $hasV5 = true;
                    break;
                }
            }
            if (!$hasV5) {
                throw new PluginException('Incompatible PocketMine-MP API version (requires 5.x): ' . implode(', ', $apiList));
            }
            $this->api = $apiList;

            if (isset($map['src-namespace-prefix']) && is_string($map['src-namespace-prefix'])) {
                $prefix = trim($map['src-namespace-prefix'], " \t\\");
                if ($prefix !== '' && preg_match('/^[A-Za-z_][A-Za-z0-9_]*(\\\\[A-Za-z_][A-Za-z0-9_]*)*$/', $prefix) !== 1) {
                    throw new PluginException("Invalid src-namespace-prefix: {$prefix}");
                }
                $this->srcNamespacePrefix = $prefix;
            }

            if (isset($map['commands']) && is_array($map['commands'])) {
                foreach ($map['commands'] as $cmdName => $cmdData) {
                    $key = trim((string)$cmdName);
                    if ($key === '') {
                        continue;
                    }
                    $this->commands[$key] = is_array($cmdData) ? $cmdData : [];
                }
            }

            if (isset($map['description'])) {
                $this->description = (string)$map['description'];
            }
            if (isset($map['author']) && (string)$map['author'] !== '') {
                $this->authors[] = (string)$map['author'];
            }
            if (isset($map['authors']) && is_array($map['authors'])) {
                foreach ($map['authors'] as $author) {
                    $a = (string)$author;
                    if ($a !== '' && !in_array($a, $this->authors, true)) {
                        $this->authors[] = $a;
                    }
                }
            }
            if (isset($map['website'])) {
                $this->website = (string)$map['website'];
            }
            if (isset($map['prefix'])) {
                $this->prefix = (string)$map['prefix'];
            }
            if (isset($map['depend']) && is_array($map['depend'])) {
                $this->depend = array_values(array_map('strval', $map['depend']));
            }
            if (isset($map['softdepend']) && is_array($map['softdepend'])) {
                $this->softDepend = array_values(array_map('strval', $map['softdepend']));
            }
            if (isset($map['permissions']) && is_array($map['permissions'])) {
                $this->permissions = $map['permissions'];
            }
        }

        public function getName(): string
        {
            return $this->name;
        }

        public function getVersion(): string
        {
            return $this->version;
        }

        public function getFullName(): string
        {
            return $this->name . ' v' . $this->version;
        }

        public function getMain(): string
        {
            return $this->main;
        }

        /**
         * @return list<string>
         */
        public function getCompatibleApis(): array
        {
            return $this->api;
        }

        public function getApi(): string
        {
            return $this->api[0];
        }

        public function getSrcNamespacePrefix(): string
        {
            return $this->srcNamespacePrefix;
        }

        /**
         * @return array<string, array<string, mixed>>
         */
        public function getCommands(): array
        {
            return $this->commands;
        }

        public function getDescription(): string
        {
            return $this->description;
        }

        /**
         * @return list<string>
         */
        public function getAuthors(): array
        {
            return $this->authors;
        }

        public function getWebsite(): string
        {
            return $this->website;
        }

        public function getPrefix(): string
        {
            return $this->prefix !== '' ? $this->prefix : $this->name;
        }

        /**
         * @return list<string>
         */
        public function getDepend(): array
        {
            return $this->depend;
        }

        /**
         * @return list<string>
         */
        public function getSoftDepend(): array
        {
            return $this->softDepend;
        }

        /**
         * @return array<string, mixed>
         */
        public function getPermissions(): array
        {
            return $this->permissions;
        }

        /**
         * @return array<string|int, mixed>
         */
        public function getMap(): array
        {
            return $this->map;
        }
    }

    interface Plugin extends CommandExecutor
    {
        public function isEnabled(): bool;

        public function onEnableStateChange(bool $enabled): void;

        public function getDataFolder(): string;

        public function getDescription(): PluginDescription;

        public function getName(): string;

        public function getLogger(): PluginLogger;

        public function getServer(): Server;

        public function getScheduler(): TaskScheduler;
    }

    abstract class PluginBase implements Plugin
    {
        private bool $isEnabled = false;
        private PluginLogger $logger;
        private TaskScheduler $scheduler;
        private string $dataFolder;

        public function __construct(
            private readonly Server $server,
            private readonly PluginDescription $description,
            string $dataFolder,
            private readonly string $file,
        ) {
            $this->dataFolder = rtrim(str_replace('\\', '/', $dataFolder), '/') . '/';
            $this->logger = new PluginLogger($server, $description->getPrefix());
            $this->scheduler = new TaskScheduler($description->getName(), $server->getTick());
        }

        protected function onLoad(): void
        {
        }

        protected function onEnable(): void
        {
        }

        protected function onDisable(): void
        {
        }

        /**
         * @param list<string> $args
         */
        public function onCommand(CommandSender $sender, Command $command, string $label, array $args): bool
        {
            return false;
        }

        final public function isEnabled(): bool
        {
            return $this->isEnabled;
        }

        final public function onEnableStateChange(bool $enabled): void
        {
            if ($this->isEnabled === $enabled) {
                return;
            }
            $this->isEnabled = $enabled;
            if ($enabled) {
                $this->onEnable();
            } else {
                $this->onDisable();
            }
        }

        final public function getName(): string
        {
            return $this->description->getName();
        }

        final public function getFullName(): string
        {
            return $this->description->getFullName();
        }

        final public function getDescription(): PluginDescription
        {
            return $this->description;
        }

        final public function getServer(): Server
        {
            return $this->server;
        }

        final public function getLogger(): PluginLogger
        {
            return $this->logger;
        }

        final public function getScheduler(): TaskScheduler
        {
            return $this->scheduler;
        }

        final public function getDataFolder(): string
        {
            return $this->dataFolder;
        }

        final public function getFile(): string
        {
            return $this->file;
        }
    }

    /**
     * Loads real folder and .phar plugins, scans Listener handlers via Reflection,
     * dispatches events respecting priorities and cancellation, and manages teardown.
     */
    class PluginManager
    {
        /** @var array<string, PluginBase> */
        private array $plugins = [];
        /** @var array<string, array{source_type: string, path: string, root_uri: string}> */
        private array $sources = [];
        /**
         * @var list<array{
         *   id: int,
         *   plugin: string,
         *   eventClass: string,
         *   listener: Listener,
         *   method: string,
         *   priority: int,
         *   handleCancelled: bool
         * }>
         */
        private array $handlers = [];
        private int $nextHandlerId = 1;
        private Psr4Autoloader $autoloader;

        public function __construct(
            private readonly Server $server,
            private readonly ?string $defaultDataRoot = null,
        ) {
            $this->autoloader = new Psr4Autoloader();
            $this->autoloader->register();
        }

        public function getPlugin(string $name): ?PluginBase
        {
            return $this->plugins[$name] ?? null;
        }

        /**
         * @return array<string, PluginBase>
         */
        public function getPlugins(): array
        {
            return $this->plugins;
        }

        public function isPluginEnabled(Plugin $plugin): bool
        {
            return isset($this->plugins[$plugin->getName()]) && $plugin->isEnabled();
        }

        public function countListenersForPlugin(string $pluginName): int
        {
            $count = 0;
            foreach ($this->handlers as $h) {
                if ($h['plugin'] === $pluginName) {
                    $count++;
                }
            }
            return $count;
        }

        /**
         * Scans all public non-static methods of $listener via Reflection.
         * Any method accepting a single typed Event subclass parameter is registered.
         */
        public function registerEvents(Listener $listener, Plugin $plugin): void
        {
            if (!$plugin->isEnabled()) {
                throw new PluginException("Plugin {$plugin->getName()} attempted to register events while not enabled");
            }
            $refClass = new \ReflectionClass($listener);
            $added = false;
            foreach ($refClass->getMethods(\ReflectionMethod::IS_PUBLIC) as $method) {
                if ($method->isStatic() || $method->isAbstract() || $method->isConstructor() || $method->isDestructor()) {
                    continue;
                }
                if ($method->getNumberOfParameters() !== 1) {
                    continue;
                }
                $doc = $method->getDocComment();
                if ($doc !== false && preg_match('/@notHandler\b/i', $doc) === 1) {
                    continue;
                }
                $param = $method->getParameters()[0];
                $type = $param->getType();
                if (!$type instanceof \ReflectionNamedType || $type->isBuiltin()) {
                    continue;
                }
                $eventClass = $type->getName();
                if ($eventClass !== Event::class && !is_subclass_of($eventClass, Event::class)) {
                    continue;
                }

                $priority = EventPriority::NORMAL;
                $handleCancelled = false;
                if ($doc !== false) {
                    if (preg_match('/@priority\s+([A-Za-z]+)/i', $doc, $m) === 1) {
                        $priority = EventPriority::fromString($m[1]);
                    }
                    if (preg_match('/@handleCancelled(?:\s+(true|false))?/i', $doc, $m) === 1) {
                        $handleCancelled = !isset($m[1]) || strtolower($m[1]) === 'true';
                    }
                }

                $this->handlers[] = [
                    'id' => $this->nextHandlerId++,
                    'plugin' => $plugin->getName(),
                    'eventClass' => $eventClass,
                    'listener' => $listener,
                    'method' => $method->getName(),
                    'priority' => $priority,
                    'handleCancelled' => $handleCancelled,
                ];
                $added = true;
            }

            if ($added) {
                usort($this->handlers, static function (array $a, array $b): int {
                    // LOWEST (5) runs before MONITOR (0); break ties by registration order.
                    $cmp = $b['priority'] <=> $a['priority'];
                    return $cmp !== 0 ? $cmp : ($a['id'] <=> $b['id']);
                });
            }
        }

        /**
         * Dispatches $event to all matching handlers in priority order.
         *
         * @return array{invoked: int, plugins: list<string>, errors: list<array{plugin: string, method: string, error: string}>}
         */
        public function callEvent(Event $event): array
        {
            $invoked = 0;
            $plugins = [];
            $errors = [];
            $snapshot = $this->handlers;

            foreach ($snapshot as $handler) {
                if (!($event instanceof $handler['eventClass'])) {
                    continue;
                }
                if ($event instanceof Cancellable && $event->isCancelled() && !$handler['handleCancelled']) {
                    continue;
                }
                try {
                    $handler['listener']->{$handler['method']}($event);
                    $invoked++;
                    if (!in_array($handler['plugin'], $plugins, true)) {
                        $plugins[] = $handler['plugin'];
                    }
                } catch (\Throwable $e) {
                    $errors[] = [
                        'plugin' => $handler['plugin'],
                        'method' => $handler['method'],
                        'error' => $e->getMessage(),
                    ];
                }
            }

            return [
                'invoked' => $invoked,
                'plugins' => $plugins,
                'errors' => $errors,
            ];
        }

        public function unregisterListenersForPlugin(string $pluginName): int
        {
            $before = count($this->handlers);
            $this->handlers = array_values(array_filter(
                $this->handlers,
                static fn(array $h): bool => $h['plugin'] !== $pluginName
            ));
            return $before - count($this->handlers);
        }

        /**
         * Loads and enables a folder plugin or .phar archive plugin.
         *
         * @return array<string, mixed>
         */
        public function loadPlugin(string $path, ?string $dataDirOverride = null): array
        {
            if (trim($path) === '') {
                throw new PluginException('Plugin path must not be empty');
            }
            $realPath = realpath($path);
            if ($realPath === false) {
                throw new PluginException("Plugin path not found: {$path}");
            }
            $normPath = str_replace('\\', '/', $realPath);

            if (is_dir($realPath)) {
                $sourceType = 'folder';
                $rootUri = rtrim($normPath, '/');
            } elseif (is_file($realPath) && str_ends_with(strtolower($normPath), '.phar')) {
                if (!class_exists(\Phar::class)) {
                    throw new PluginException('PHP Phar extension is unavailable');
                }
                $sourceType = 'phar';
                $rootUri = 'phar://' . $normPath;
            } else {
                throw new PluginException("Unsupported plugin artifact (expected directory or .phar): {$path}");
            }

            $manifestUri = $rootUri . '/plugin.yml';
            if (!is_file($manifestUri)) {
                throw new PluginException("Missing plugin.yml in {$sourceType} plugin: {$path}");
            }
            $yamlContent = @file_get_contents($manifestUri);
            if ($yamlContent === false) {
                throw new PluginException("Failed to read plugin.yml from: {$manifestUri}");
            }

            $desc = new PluginDescription($yamlContent);
            $name = $desc->getName();
            if (isset($this->plugins[$name])) {
                throw new PluginException("Plugin already loaded: {$name}");
            }
            foreach ($desc->getDepend() as $dep) {
                if (!isset($this->plugins[$dep])) {
                    throw new PluginException("Missing required dependency '{$dep}' for plugin '{$name}'");
                }
            }

            $srcDir = $rootUri . '/src';
            if (!is_dir($srcDir)) {
                throw new PluginException("Missing src/ directory in {$sourceType} plugin: {$path}");
            }

            $dataFolder = $this->resolveDataFolder($realPath, $name, $dataDirOverride);
            if (!is_dir($dataFolder) && !@mkdir($dataFolder, 0775, true) && !is_dir($dataFolder)) {
                throw new PluginException("Failed to create plugin data folder: {$dataFolder}");
            }

            $this->autoloader->addPluginNamespace($name, $desc->getSrcNamespacePrefix(), $srcDir);

            try {
                $mainClass = $desc->getMain();
                if (!class_exists($mainClass, true)) {
                    throw new PluginException("Main class not found via PSR-4 autoloader: {$mainClass}");
                }
                $ref = new \ReflectionClass($mainClass);
                if ($ref->isAbstract() || !$ref->isSubclassOf(PluginBase::class)) {
                    throw new PluginException("Main class must be a concrete subclass of pocketmine\\plugin\\PluginBase: {$mainClass}");
                }

                /** @var PluginBase $plugin */
                $plugin = $ref->newInstance($this->server, $desc, $dataFolder, $rootUri . '/');

                $this->plugins[$name] = $plugin;
                $this->sources[$name] = [
                    'source_type' => $sourceType,
                    'path' => $normPath,
                    'root_uri' => $rootUri,
                ];

                $onLoad = new \ReflectionMethod($plugin, 'onLoad');
                $onLoad->invoke($plugin);

                $this->server->registerPluginCommands($plugin);
                $plugin->onEnableStateChange(true);

                return $this->describePlugin($name);
            } catch (\Throwable $e) {
                $this->rollbackPlugin($name);
                if ($e instanceof PluginException) {
                    throw $e;
                }
                throw new PluginException("Failed to load plugin '{$name}': " . $e->getMessage(), 0, $e);
            }
        }

        /**
         * Disables and unloads a loaded plugin, cancelling tasks and clearing listeners/commands.
         *
         * @return array{name: string, unloaded: bool, cancelled_tasks: int, unregistered_listeners: int, unregistered_commands: int, disable_error: ?string}
         */
        public function unloadPlugin(string $name): array
        {
            $plugin = $this->plugins[$name] ?? null;
            if ($plugin === null) {
                throw new PluginException("Plugin not loaded: {$name}");
            }

            $disableError = null;
            if ($plugin->isEnabled()) {
                try {
                    $plugin->onEnableStateChange(false);
                } catch (\Throwable $e) {
                    $disableError = $e->getMessage();
                }
            }

            $cancelledTasks = $plugin->getScheduler()->cancelAllTasks();
            $plugin->getScheduler()->setEnabled(false);
            $unregListeners = $this->unregisterListenersForPlugin($name);
            $unregCommands = $this->server->unregisterPluginCommands($name);
            $this->autoloader->removePlugin($name);
            unset($this->plugins[$name], $this->sources[$name]);

            return [
                'name' => $name,
                'unloaded' => true,
                'cancelled_tasks' => $cancelledTasks,
                'unregistered_listeners' => $unregListeners,
                'unregistered_commands' => $unregCommands,
                'disable_error' => $disableError,
            ];
        }

        /**
         * @return list<array<string, mixed>>
         */
        public function listPluginInfo(): array
        {
            $list = [];
            foreach (array_keys($this->plugins) as $name) {
                $list[] = $this->describePlugin($name);
            }
            return $list;
        }

        /**
         * @return array<string, mixed>
         */
        public function describePlugin(string $name): array
        {
            $plugin = $this->plugins[$name];
            $desc = $plugin->getDescription();
            $src = $this->sources[$name];
            return [
                'name' => $desc->getName(),
                'version' => $desc->getVersion(),
                'main' => $desc->getMain(),
                'api' => $desc->getApi(),
                'compatible_apis' => $desc->getCompatibleApis(),
                'src_namespace_prefix' => $desc->getSrcNamespacePrefix(),
                'source_type' => $src['source_type'],
                'path' => $src['path'],
                'enabled' => $plugin->isEnabled(),
                'commands' => array_values(array_keys($desc->getCommands())),
                'listeners' => $this->countListenersForPlugin($name),
                'pending_tasks' => $plugin->getScheduler()->getPendingCount(),
                'data_folder' => $plugin->getDataFolder(),
            ];
        }

        private function rollbackPlugin(string $name): void
        {
            if (isset($this->plugins[$name])) {
                $this->plugins[$name]->getScheduler()->cancelAllTasks();
                $this->plugins[$name]->getScheduler()->setEnabled(false);
            }
            $this->unregisterListenersForPlugin($name);
            $this->server->unregisterPluginCommands($name);
            $this->autoloader->removePlugin($name);
            unset($this->plugins[$name], $this->sources[$name]);
        }

        private function resolveDataFolder(string $realPluginPath, string $name, ?string $override): string
        {
            if ($override !== null && trim($override) !== '') {
                return rtrim(str_replace('\\', '/', $override), '/') . '/' . $name . '/';
            }
            if ($this->defaultDataRoot !== null && trim($this->defaultDataRoot) !== '') {
                return rtrim(str_replace('\\', '/', $this->defaultDataRoot), '/') . '/' . $name . '/';
            }
            $parent = dirname($realPluginPath);
            return rtrim(str_replace('\\', '/', $parent), '/') . '/plugin_data/' . $name . '/';
        }
    }
}

namespace pocketmine {

    use pocketmine\command\Command;
    use pocketmine\command\CommandSender;
    use pocketmine\player\Player;
    use pocketmine\plugin\PluginBase;
    use pocketmine\plugin\PluginLogger;
    use pocketmine\plugin\PluginManager;

    class Server
    {
        private static ?Server $instance = null;

        private PluginManager $pluginManager;
        private PluginLogger $logger;
        private int $currentTick = 0;

        /** @var array<string, Player> */
        private array $players = [];
        /** @var array<string, array{plugin: PluginBase, command: Command}> */
        private array $commandMap = [];
        /** @var array<string, string> alias_lower => canonical_lower */
        private array $aliasMap = [];

        /** @var list<array{target: string, message: string}> */
        private array $outboundMessages = [];
        /** @var list<string> */
        private array $broadcasts = [];
        /** @var list<array{level: string, prefix: string, message: string}> */
        private array $logs = [];

        public function __construct(?string $defaultDataRoot = null)
        {
            self::$instance = $this;
            $this->logger = new PluginLogger($this, 'Server');
            $this->pluginManager = new PluginManager($this, $defaultDataRoot);
        }

        public static function getInstance(): ?Server
        {
            return self::$instance;
        }

        public function getName(): string
        {
            return 'LivingWorld-PMMP-Host';
        }

        public function getPocketMineVersion(): string
        {
            return '5.0.0-lw';
        }

        public function getApiVersion(): string
        {
            return '5.0.0';
        }

        public function getVersion(): string
        {
            return '1.21.x';
        }

        public function getTick(): int
        {
            return $this->currentTick;
        }

        public function getPluginManager(): PluginManager
        {
            return $this->pluginManager;
        }

        public function getLogger(): PluginLogger
        {
            return $this->logger;
        }

        public function registerPlayer(Player $player): void
        {
            $this->players[strtolower($player->getName())] = $player;
        }

        public function removePlayer(string $name): void
        {
            unset($this->players[strtolower($name)]);
        }

        public function getPlayerExact(string $name): ?Player
        {
            return $this->players[strtolower($name)] ?? null;
        }

        /**
         * @return list<Player>
         */
        public function getOnlinePlayers(): array
        {
            return array_values($this->players);
        }

        public function broadcastMessage(string $message): int
        {
            $this->broadcasts[] = $message;
            return count($this->players);
        }

        public function recordOutboundMessage(string $target, string $message): void
        {
            $this->outboundMessages[] = [
                'target' => $target,
                'message' => $message,
            ];
        }

        public function recordLog(string $level, string $prefix, string $message): void
        {
            $this->logs[] = [
                'level' => $level,
                'prefix' => $prefix,
                'message' => $message,
            ];
        }

        /**
         * @return array{
         *   messages: list<array{target: string, message: string}>,
         *   broadcasts: list<string>,
         *   logs: list<array{level: string, prefix: string, message: string}>
         * }
         */
        public function drainOutputs(): array
        {
            $out = [
                'messages' => $this->outboundMessages,
                'broadcasts' => $this->broadcasts,
                'logs' => $this->logs,
            ];
            $this->outboundMessages = [];
            $this->broadcasts = [];
            $this->logs = [];
            return $out;
        }

        public function registerPluginCommands(PluginBase $plugin): void
        {
            $defs = $plugin->getDescription()->getCommands();
            foreach ($defs as $cmdName => $meta) {
                $desc = isset($meta['description']) ? (string)$meta['description'] : '';
                $usage = isset($meta['usage']) ? (string)$meta['usage'] : ('/' . $cmdName);
                $aliases = [];
                if (isset($meta['aliases'])) {
                    $aliases = is_array($meta['aliases'])
                        ? array_values(array_map('strval', $meta['aliases']))
                        : [(string)$meta['aliases']];
                }
                $command = new Command($cmdName, $desc, $usage, $aliases);
                if (isset($meta['permission'])) {
                    $command->setPermission((string)$meta['permission']);
                }
                $key = strtolower($cmdName);
                $this->commandMap[$key] = ['plugin' => $plugin, 'command' => $command];
                foreach ($aliases as $alias) {
                    $ak = strtolower(trim($alias));
                    if ($ak !== '' && !isset($this->commandMap[$ak])) {
                        $this->aliasMap[$ak] = $key;
                    }
                }
            }
        }

        public function unregisterPluginCommands(string $pluginName): int
        {
            $removed = 0;
            $removedKeys = [];
            foreach ($this->commandMap as $key => $entry) {
                if ($entry['plugin']->getName() === $pluginName) {
                    unset($this->commandMap[$key]);
                    $removedKeys[$key] = true;
                    $removed++;
                }
            }
            foreach ($this->aliasMap as $alias => $target) {
                if (isset($removedKeys[$target])) {
                    unset($this->aliasMap[$alias]);
                }
            }
            return $removed;
        }

        /**
         * @return array{plugin: PluginBase, command: Command}|null
         */
        public function lookupCommand(string $label): ?array
        {
            $key = strtolower(ltrim(trim($label), '/'));
            if (isset($this->commandMap[$key])) {
                return $this->commandMap[$key];
            }
            if (isset($this->aliasMap[$key])) {
                $canonical = $this->aliasMap[$key];
                return $this->commandMap[$canonical] ?? null;
            }
            return null;
        }

        /**
         * @param list<string> $args
         */
        public function dispatchCommand(CommandSender $sender, string $label, array $args = []): bool
        {
            $entry = $this->lookupCommand($label);
            if ($entry === null) {
                return false;
            }
            $cmd = clone $entry['command'];
            $cleanLabel = ltrim(trim($label), '/');
            $cmd->setLabel($cleanLabel);
            if (!$cmd->testPermissionSilent($sender)) {
                return false;
            }
            return $entry['plugin']->onCommand($sender, $cmd, $cleanLabel, $args);
        }

        /**
         * Advances server tick by $steps and runs due tasks on all enabled plugins.
         *
         * @return array{
         *   tick: int,
         *   steps: int,
         *   tasks_executed: list<array{task_id: int, task: string, owner: ?string, tick: int, repeating: bool}>,
         *   tasks_run_count: int,
         *   pending_tasks: int,
         *   errors: list<array{task_id: int, task: string, owner: ?string, error: string}>
         * }
         */
        public function advanceTick(int $steps = 1): array
        {
            $allExecuted = [];
            $allErrors = [];
            for ($s = 0; $s < $steps; $s++) {
                $this->currentTick++;
                foreach ($this->pluginManager->getPlugins() as $plugin) {
                    if (!$plugin->isEnabled()) {
                        continue;
                    }
                    $res = $plugin->getScheduler()->tick($this->currentTick);
                    foreach ($res['executed'] as $item) {
                        $allExecuted[] = $item;
                    }
                    foreach ($res['errors'] as $err) {
                        $allErrors[] = $err;
                    }
                }
            }

            $pending = 0;
            foreach ($this->pluginManager->getPlugins() as $plugin) {
                if ($plugin->isEnabled()) {
                    $pending += $plugin->getScheduler()->getPendingCount();
                }
            }

            return [
                'tick' => $this->currentTick,
                'steps' => $steps,
                'tasks_executed' => $allExecuted,
                'tasks_run_count' => count($allExecuted),
                'pending_tasks' => $pending,
                'errors' => $allErrors,
            ];
        }

        /**
         * Disables and unloads all loaded plugins in reverse registration order.
         *
         * @return list<string>
         */
        public function shutdownAllPlugins(): array
        {
            $names = array_reverse(array_keys($this->pluginManager->getPlugins()));
            $unloaded = [];
            foreach ($names as $name) {
                $this->pluginManager->unloadPlugin($name);
                $unloaded[] = $name;
            }
            return $unloaded;
        }
    }
}
