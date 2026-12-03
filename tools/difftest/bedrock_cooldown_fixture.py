"""Live protocol-2225 cooldown transfer and lifecycle check (not a renderer)."""
import argparse
import ast
import hashlib
import io
import json
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import time
from uuid import UUID
from zipfile import ZipFile

from bedrock_bot import (
    BEDROCK_PROTOCOL, PK_BOSS_EVENT, PK_LOGIN, PK_NETWORK_SETTINGS,
    PK_REQUEST_NETWORK_SETTINGS, PK_RESOURCE_PACK_CLIENT_RESP,
    PK_RESOURCE_PACKS_INFO, PK_RESOURCE_PACK_STACK, PK_REQUEST_CHUNK_RADIUS,
    PK_START_GAME, PK_TEXT, Bedrock2666Bot, build_offline_login_payload,
    decode_boss_event, decode_string, decode_varuint32, encode_string,
    encode_varuint32, encode_zigzag32,
)
from difftest import Java263Bot

PACK_DATA, PACK_CHUNK, PACK_CHUNK_REQ, SET_TITLE = 0x52, 0x53, 0x54, 0x58
PACK_NAME = 'livingworld_bedrock_cooldown.mcpack'
PACK_UUID = '7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47'
BOSS_PACK_NAME = 'livingworld_bedrock_boss_cooldown.mcpack'
BOSS_PACK_UUID = '8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51'
GENERATOR_PATH = Path(__file__).resolve().parents[1] / 'codegen' / 'gen_bedrock_cooldown_pack.py'


def _format_manifest_version(version):
    if isinstance(version, str) and version.strip():
        return version.strip()
    if (
        isinstance(version, (list, tuple))
        and version
        and all(isinstance(part, int) and not isinstance(part, bool) for part in version)
    ):
        return '.'.join(str(part) for part in version)
    raise ValueError(f'Unsupported manifest header.version: {version!r}')


def _find_manifest_member(zf):
    names = zf.namelist()
    if 'manifest.json' in names:
        return 'manifest.json'
    for name in names:
        if name.endswith('/manifest.json') and not name.startswith('__MACOSX/'):
            return name
    raise ValueError('manifest.json not found in resource pack archive')


def read_manifest_version(source):
    """Read header.version from a .mcpack archive (bytes/Path) or manifest.json."""
    if isinstance(source, (bytes, bytearray, memoryview)):
        with ZipFile(io.BytesIO(source)) as zf:
            data = json.loads(zf.read(_find_manifest_member(zf)).decode('utf-8'))
    else:
        path = Path(source)
        if path.name == 'manifest.json' and path.is_file():
            data = json.loads(path.read_text(encoding='utf-8'))
        else:
            with ZipFile(path) as zf:
                data = json.loads(zf.read(_find_manifest_member(zf)).decode('utf-8'))
    header = data.get('header')
    if not isinstance(header, dict) or 'version' not in header:
        raise ValueError('manifest.json missing header.version')
    return _format_manifest_version(header['version'])


def _read_generator_version(attr_name, generator_path=GENERATOR_PATH):
    tree = ast.parse(Path(generator_path).read_text(encoding='utf-8'), filename=str(generator_path))
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and target.id == attr_name:
                    return _format_manifest_version(ast.literal_eval(node.value))
    raise ValueError(f'{attr_name} not found in {generator_path}')


def resolve_pack_version(pack_source=None, *, boss=True, search_roots=None):
    """Resolve expected pack version from archive/manifest, local pack, or generator."""
    if isinstance(pack_source, (bytes, bytearray, memoryview)):
        if pack_source:
            return read_manifest_version(pack_source)
    elif pack_source is not None:
        path = Path(pack_source)
        if path.is_file():
            return read_manifest_version(path)
    roots = list(search_roots) if search_roots is not None else [Path.cwd(), Path(__file__).resolve().parents[2]]
    rel_candidates = (
        (Path('.cache/bedrock-cooldown-boss') / BOSS_PACK_NAME, Path('packs') / BOSS_PACK_NAME)
        if boss
        else (Path('.cache/bedrock-cooldown-v2') / PACK_NAME,)
    )
    seen = set()
    for root in roots:
        for rel in rel_candidates:
            candidate = (Path(root) / rel).resolve()
            if candidate in seen:
                continue
            seen.add(candidate)
            if candidate.is_file():
                return read_manifest_version(candidate)
    return _read_generator_version('BOSS_PACK_VERSION' if boss else 'PACK_VERSION')


PACK_VERSION = _read_generator_version('PACK_VERSION')
BOSS_PACK_VERSION = resolve_pack_version(boss=True)


class CaptureBot(Bedrock2666Bot):
    def __init__(self, port, username):
        super().__init__(port=port, username=username, timeout=2)
        self.capture = {}

    def _handle_game_packet(self, pid, body):
        self.capture.setdefault(pid, []).append(body)
        super()._handle_game_packet(pid, body)


class JavaCapture(Java263Bot):
    def __init__(self, port):
        super().__init__(host='127.0.0.1', port=port, username='JavaHUDCheck')
        self.offers = []

    def recv_packet(self):
        pid, data = super().recv_packet()
        if self.state == 'config' and pid == 9:
            self.offers.append(data)
        return pid, data


def await_packet(bot, pid, count=1):
    end = time.monotonic() + 8
    while len(bot.capture.get(pid, [])) < count and time.monotonic() < end:
        bot.pump(0.05)
    assert len(bot.capture.get(pid, [])) >= count, (hex(pid), bot.packet_counts, bot.disconnected_reason)
    return bot.capture[pid][count - 1]


def respond(bot, status, name, rest=b''):
    bot.send_game_packet(PK_RESOURCE_PACK_CLIENT_RESP, encode_varuint32(status) + encode_string(name) + rest)


def absent(bot, pid):
    bot.pump(0.25)
    assert not bot.capture.get(pid), (hex(pid), bot.packet_counts)


def offer(bot, archive, expected_version=None, expected_uuid=PACK_UUID):
    assert bot.raknet_connect()
    bot.send_game_packet(PK_REQUEST_NETWORK_SETTINGS, struct.pack('>i', BEDROCK_PROTOCOL))
    await_packet(bot, PK_NETWORK_SETTINGS)
    bot.send_game_packet(PK_LOGIN, build_offline_login_payload(bot.username))
    info = await_packet(bot, PK_RESOURCE_PACKS_INFO)
    _, pos = decode_string(info, 20)
    count, pos = decode_varuint32(info, pos)
    assert count == (1 if archive else 0), count
    if not archive:
        return None
    if expected_version is None:
        expected_version = read_manifest_version(archive)
    uuid = str(UUID(bytes=info[pos:pos+8][::-1] + info[pos+8:pos+16][::-1]))
    version, pos = decode_string(info, pos + 16)
    size = struct.unpack_from('<Q', info, pos)[0]
    _, pos = decode_string(info, pos + 8)
    subpack, _ = decode_string(info, pos)
    assert (uuid, version, size, subpack) == (expected_uuid, expected_version, len(archive), '')
    return f'{uuid}_{version}'


def download(bot, pack_id, archive, pack_uuid=PACK_UUID):
    respond(bot, 1, 'downloading', b'\x01' + encode_string(pack_id))
    info = await_packet(bot, PACK_DATA)
    wire_id, pos = decode_string(info, 0)
    chunk_bytes, count, total = struct.unpack_from('<IIQ', info, pos)
    digest_len, pos = decode_varuint32(info, pos + 16)
    digest = info[pos:pos+digest_len]
    assert wire_id == pack_id and total == len(archive) and digest == hashlib.sha256(archive).digest()
    assert count == 1 and chunk_bytes >= total
    bot.send_game_packet(PACK_CHUNK_REQ, encode_string(pack_id) + struct.pack('<I', 0))
    chunk = await_packet(bot, PACK_CHUNK)
    wire_id, pos = decode_string(chunk, 0)
    index, offset = struct.unpack_from('<IQ', chunk, pos)
    length, pos = decode_varuint32(chunk, pos + 12)
    assert (wire_id, index, offset, length) == (pack_id, 0, 0, len(archive))
    assert chunk[pos:] == archive
    return digest.hex()


def spawn(bot, has_pack, expected_version=None, expected_uuid=PACK_UUID):
    respond(bot, 2, 'downloadingfinished')
    stack = await_packet(bot, PK_RESOURCE_PACK_STACK)
    count, pos = decode_varuint32(stack, 1)
    if has_pack:
        if expected_version is None:
            expected_version = PACK_VERSION
        uuid, pos = decode_string(stack, pos)
        version, pos = decode_string(stack, pos)
        subpack, _ = decode_string(stack, pos)
        assert count >= 1 and (uuid, version, subpack) == (expected_uuid, expected_version, '')
    respond(bot, 3, 'resourcepackstackfinished')
    await_packet(bot, PK_START_GAME)
    bot.send_game_packet(PK_REQUEST_CHUNK_RADIUS, encode_zigzag32(2))
    end = time.monotonic() + 8
    while not bot.spawned and time.monotonic() < end:
        bot.pump(0.1)
    assert bot.spawned, bot.packet_counts


def attack(bot, has_pack, boss=False):
    bot.pump(0.4)
    bot.capture.pop(SET_TITLE, None)
    bot.capture.pop(PK_TEXT, None)
    bot.capture.pop(PK_BOSS_EVENT, None)
    if boss:
        # Send Animate(SwingArm=1) so server resets attack_ticks on bare-hand air swing.
        bot.send_game_packet(0x2C, b'\x01' + encode_varuint32(1) + b'\x00\x00')
    else:
        bot.attack_entity(100000)  # reset probe, not a damage oracle
    bot.pump(0.8)
    assert not bot.capture.get(SET_TITLE), 'cooldown touched title channel'
    tip_markers = [decode_string(b, 3)[0] for b in bot.capture.get(PK_TEXT, []) if b[:3] == b'\x00\x00\x05']
    if boss:
        assert not tip_markers, f'boss mode touched tip text channel: {tip_markers}'
        events = [decode_boss_event(b) for b in bot.capture.get(PK_BOSS_EVENT, [])]
        if has_pack:
            assert events and len(events) >= 3, events
            assert events[0]['event_type'] == 0 and events[0]['title'] == 'LWCD:00', events[0]
            assert events[-1]['event_type'] == 2, events[-1]
            assert all(e['event_type'] == 5 for e in events[1:-1]), events[1:-1]
            assert all(re.fullmatch(r'LWCD:\d{2}', e['title']) for e in events[:-1]), events[:-1]
            steps = [int(e['title'][5:]) for e in events[:-1]]
            assert steps == sorted(set(steps)) and all(0 <= s <= 16 for s in steps), steps
            return [f"{e['event_type']}:{e['title']}" for e in events]
        assert not events, events
        return []
    if has_pack:
        assert tip_markers and tip_markers[0] == 'LWCD:00' and tip_markers[-1] == 'LWCD:off', tip_markers
        assert all(re.fullmatch(r'LWCD:\d{2}', m) for m in tip_markers[:-1]), tip_markers
        steps = [int(m[5:]) for m in tip_markers[:-1]]
        assert steps == sorted(set(steps)) and all(0 <= s <= 16 for s in steps), steps
    else:
        assert not tip_markers, tip_markers
    return tip_markers


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--binary', type=Path, default=Path('livingworld.exe'))
    ap.add_argument('--pack', type=Path, default=None)
    ap.add_argument('--out', type=Path, default=Path('.cache/bedrock-cooldown-v2/live'))
    ap.add_argument('--port', type=int, default=39660)
    ap.add_argument('--no-pack', action='store_true')
    ap.add_argument('--boss', action='store_true')
    args = ap.parse_args()
    if args.pack is None:
        args.pack = (
            Path('.cache/bedrock-cooldown-boss') / BOSS_PACK_NAME
            if args.boss
            else Path('.cache/bedrock-cooldown-v2') / PACK_NAME
        )
    expected_uuid = BOSS_PACK_UUID if args.boss else PACK_UUID
    args.out.mkdir(parents=True, exist_ok=True)
    archive = b'' if args.no_pack else args.pack.read_bytes()
    expected_version = read_manifest_version(archive) if archive else resolve_pack_version(boss=args.boss)
    result = {'pack_bytes': len(archive), 'boss': args.boss, 'version': expected_version}
    with tempfile.TemporaryDirectory(dir=args.out, prefix='server-') as temp:
        work = Path(temp)
        (work / 'config').mkdir()
        (work / 'packs').mkdir()
        if archive:
            (work / 'packs' / args.pack.name).write_bytes(archive)
        (work / 'config/config.yml').write_text(
            'world:\n  type: superflat\n  seed: 12345\n  persistence: false\n'
            f'java:\n  bind: 127.0.0.1\n  port: {args.port + 1}\n  skinSource: none\n  onlineMode: false\n'
            f'bedrock:\n  bind: 127.0.0.1\n  port: {args.port}\n  authDisabled: true\n  maxPlayers: 8\n',
            encoding='utf-8')
        with (args.out / 'server.log').open('wb') as log:
            server = subprocess.Popen([str(args.binary.resolve()), '--no-tui', '--ticks', '900'],
                                      cwd=work, stdout=log, stderr=subprocess.STDOUT)
            try:
                time.sleep(0.6)
                java = JavaCapture(args.port + 1)
                try:
                    assert java.login(), java.disconnected_reason
                    assert not java.offers
                    result['java_pack_offers'] = len(java.offers)
                finally:
                    java.close()
                if archive:
                    refused = CaptureBot(args.port, 'RefuseHUD')
                    try:
                        offer(refused, archive, expected_version=expected_version, expected_uuid=expected_uuid)
                        respond(refused, 0, 'cancel')
                        refused.pump(0.5)
                        assert refused.disconnected_reason and not refused.spawned
                        result['refusal'] = True
                    finally:
                        refused.close()
                bot = CaptureBot(args.port, 'CooldownCheck')
                try:
                    pack_id = offer(bot, archive, expected_version=expected_version, expected_uuid=expected_uuid)
                    if archive:
                        result['sha256'] = download(bot, pack_id, archive, pack_uuid=expected_uuid)
                    spawn(bot, bool(archive), expected_version=expected_version, expected_uuid=expected_uuid)
                    result['markers'] = attack(bot, bool(archive), boss=args.boss)
                finally:
                    bot.close()
                if archive:
                    cached = CaptureBot(args.port, 'CachedHUD')
                    try:
                        offer(cached, archive, expected_version=expected_version, expected_uuid=expected_uuid)
                        spawn(cached, True, expected_version=expected_version, expected_uuid=expected_uuid)
                        result['cached_markers'] = attack(cached, True, boss=args.boss)
                    finally:
                        cached.close()
            finally:
                if server.poll() is None:
                    server.terminate()
                server.wait(timeout=10)
    (args.out / 'summary.json').write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
