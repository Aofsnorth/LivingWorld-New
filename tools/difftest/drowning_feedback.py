#!/usr/bin/env python3
"""Physical Java 26.3 drowning, nonlethal prefix of the saved vanilla capture.

No /damage substitution. Wall-clock windows retain packet order per client;
they are NOT tick counts. Optional existing passive traces retain actual ticks.
Run live only in an explicitly released test window.
"""
import argparse
import hashlib
import json
import re
import select
import shutil
import struct
import subprocess
import time
from pathlib import Path

from damage_feedback import TraceBot
from difftest import (DEFAULT_ORACLE_JAR, JAVA_PROTOCOL, JavaOracleServer,
                      _prepare_lw_workdir, _wait_for_tcp_port, decode_varint_from_buf as vi)

REPORTS = Path('.cache/mc-26.3/generated/reports')
SAVED = Path('.cache/drown-vanilla.json')
ORACLE_SHA1 = '33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c'
VICTIM, OBSERVER = 'DrownVictim', 'DrownObserver'
HITS = 3  # nonlethal prefix: 20 -> 18 -> 16 -> 14
AIR_INDEX, HEALTH_INDEX = 1, 9
BUBBLE_EVENT = 67  # observed in saved physical oracle, not a guessed particle packet


def registry():
    packets = json.loads((REPORTS / 'packets.json').read_text(encoding='utf-8'))
    regs = json.loads((REPORTS / 'registries.json').read_text(encoding='utf-8'))
    damage = sorted((REPORTS.parent / 'data/minecraft/damage_type').glob('*.json'))
    names = {v['protocol_id']: k for k, v in packets['play']['clientbound'].items()}
    return names, [p.stem for p in damage].index('drown'), regs['minecraft:sound_event']['entries'][
        'minecraft:entity.player.hurt_drown']['protocol_id']


def metadata(raw, eid):
    target, off = vi(raw)
    if target != eid:
        return None
    fields = {}
    while off < len(raw):
        index = raw[off]
        off += 1
        if index == 255:
            if off != len(raw):
                raise ValueError('trailing metadata bytes')
            return fields
        serializer, off = vi(raw, off)
        if serializer in (0, 8):
            value = raw[off]
            off += 1
        elif serializer in (1, 20, 42):
            value, off = vi(raw, off)
        elif serializer == 3:
            value, = struct.unpack_from('>f', raw, off)
            off += 4
        else:
            # Unrelated heterogeneous spawn metadata is retained raw. Do not
            # guess sizes or certify air/health hidden behind unknown fields.
            return None
        if index == AIR_INDEX and serializer == 1:
            fields['air'] = value
        if index == HEALTH_INDEX and serializer == 3:
            fields['health'] = value
    raise ValueError('unterminated metadata')


def decode(trace, role, damage_id, sound_id, recovery=False):
    eid = trace['victim_eid']
    rows, errors = [], []
    for w in trace['windows']:
        if (w['window'] == 'recovery') != recovery:
            continue
        for p in w[role]:
            name, raw = p['packet'], bytes.fromhex(p['payload'])
            row = {'window': w['window'], 'packet': name, 'payload': p['payload']}
            try:
                if name == 'minecraft:set_entity_data':
                    values = metadata(raw, eid)
                    if not values:
                        continue
                    row.update(values)
                elif name == 'minecraft:entity_event':
                    target, event = struct.unpack('>iB', raw)
                    if target != eid:
                        continue
                    row['event'] = event
                elif name == 'minecraft:damage_event':
                    target, off = vi(raw)
                    if target != eid:
                        continue
                    cause, off = vi(raw, off)
                    direct, off = vi(raw, off)
                    attacker, off = vi(raw, off)
                    row.update(cause=cause, direct=direct, attacker=attacker,
                               no_position=(raw[off:] == b'\x00'))
                elif name == 'minecraft:set_health':
                    health, = struct.unpack_from('>f', raw)
                    food, off = vi(raw, 4)
                    if off + 4 != len(raw):
                        raise ValueError('bad SetHealth length')
                    row.update(health=health, food=food, saturation=struct.unpack_from('>f', raw, off)[0])
                elif name == 'minecraft:sound':
                    registered, off = vi(raw)
                    if registered != sound_id + 1:
                        continue  # unrelated sounds retained in raw windows
                    category, off = vi(raw, off)
                    if off + struct.calcsize('>iiiffq') != len(raw):
                        raise ValueError('bad registered sound length')
                    x, y, z, volume, pitch, seed = struct.unpack_from('>iiiffq', raw, off)
                    row.update(sound=registered-1, category=category, position=[x/8, y/8, z/8],
                               volume=volume, pitch=pitch, seed=seed)
                elif name == 'minecraft:hurt_animation':
                    target, _ = vi(raw)
                    if target != eid:
                        continue
                else:
                    continue
                rows.append(row)
            except (ValueError, EOFError, IndexError, struct.error) as exc:
                errors.append({'row': row, 'error': str(exc)})
    return rows, errors


def focused(trace, damage_id, sound_id):
    """Check first three complete hit cycles against observed saved wire order."""
    failures, profiles = [], {}
    if not trace.get('windows') or 'victim_eid' not in trace:
        return ['missing capture'], profiles
    position = trace['windows'][0].get('victim_position')
    if not isinstance(position, list) or len(position) != 3:
        return ['missing fixture position'], profiles
    for role in ('victim', 'observer'):
        rows, errors = decode(trace, role, damage_id, sound_id)
        recovery, recovery_errors = decode(trace, role, damage_id, sound_id, recovery=True)
        expected_hp = [18.0, 16.0, 14.0]
        ends = [i for i, r in enumerate(rows) if r['packet'] == 'minecraft:set_entity_data'
                and r.get('air') == 0 and r.get('health') in expected_hp]
        prefix = rows[:ends[HITS-1]+1] if len(ends) >= HITS else rows
        expected_air = list(range(299, -20, -1)) + [0]
        expected_air += (list(range(-1, -20, -1)) + [0]) * (HITS-1)
        actual_air = [r['air'] for r in prefix if 'air' in r]
        if actual_air != expected_air:
            mismatch = next((i for i, (a, b) in enumerate(zip(actual_air, expected_air)) if a != b),
                            min(len(actual_air), len(expected_air)))
            failures.append(f'{role}: air sequence mismatch at index {mismatch}; '
                            f'got {len(actual_air)}, expected {len(expected_air)} fields')
        # Per-hit wire sequence, excluding air-only metadata and unrelated sound.
        signature, ordered = [], []
        for r in prefix:
            name = r['packet']
            item = None
            if name == 'minecraft:entity_event':
                item = ('event', r['event'])
            elif name == 'minecraft:damage_event':
                item = ('damage', r['cause'], r['direct'], r['attacker'], r['no_position'])
            elif name == 'minecraft:set_health':
                item = ('hud', r['health'], r['food'], r['saturation'])
            elif name == 'minecraft:sound':
                item = ('sound', r['sound'], r['category'], r['volume'], r['pitch'], r['position'])
            elif name == 'minecraft:hurt_animation':
                item = ('hurt_animation',)
            elif name == 'minecraft:set_entity_data' and 'health' in r:
                item = ('meta', r.get('air'), r['health'])
            elif 'air' in r:
                ordered.append(('air', r['air']))
            if item is not None:
                signature.append(item)
                ordered.append(item)
        expected, expected_order = [], []
        for hit, hp in enumerate(expected_hp):
            feedback = [('event', BUBBLE_EVENT), ('damage', damage_id, 0, 0, True),
                        ('hud', hp, 20, 5.0) if role == 'victim' else ('sound', sound_id, 7, 1.0, 1.0, position),
                        ('meta', 0, hp)]
            expected.extend(feedback)
            expected_order.extend(('air', air) for air in range(299 if hit == 0 else -1, -20, -1))
            expected_order.extend(feedback)
        if signature != expected:
            failures.append(f'{role}: ordered nonlethal feedback differs')
        if ordered != expected_order:
            failures.append(f'{role}: air/hit interleaving differs')
        if errors:
            failures.append(f'{role}: malformed focused packet(s)')
        profiles[role] = {'air_prefix': actual_air, 'feedback_prefix': signature,
                          'expected_feedback': expected, 'ordered_prefix': ordered,
                          'decoded': rows, 'decode_errors': errors,
                          'recovery_decoded': recovery, 'recovery_decode_errors': recovery_errors}
    return failures, profiles


def capture(port, names, result, oracle=None, origin_x=0):
    victim = observer = None
    try:
        victim = TraceBot(port, VICTIM, names)
        if not victim.login():
            raise RuntimeError('victim login failed')
        victim.pump(2)
        observer = TraceBot(port, OBSERVER, names)
        if not observer.login():
            raise RuntimeError('observer login failed')
        observer.pump(2)

        def drain(seconds):
            deadline = time.monotonic() + seconds
            while time.monotonic() < deadline:
                for bot in (victim, observer):
                    if bot.state != 'play' or bot.disconnected_reason:
                        raise RuntimeError(f'{bot.username}: {bot.disconnected_reason}')
                ready, _, _ = select.select([victim.sock, observer.sock], [], [],
                                            max(0, deadline-time.monotonic()))
                for bot in (victim, observer):
                    if bot.rx_buf or bot.sock in ready:
                        bot.pump(0.001)

        def command(cmd, settle=.25):
            # Explicit fractional coordinates avoid vanilla's integer X centering.
            # Issue the observer's own teleport from its connection so its
            # client receives the position synchronization as well.
            sender = observer if cmd.startswith(f'tp {OBSERVER} ') else victim
            response = oracle.send_command(cmd) if oracle else sender.send_command(cmd)
            drain(settle)
            return response

        drain(.5)
        result.update(victim_eid=victim.player_eid, observer_eid=observer.player_eid)
        baseline = [p for p in victim.trace if p['packet'] == 'minecraft:set_health']
        result['initial_health_raw'] = baseline
        if not baseline or struct.unpack_from('>f', bytes.fromhex(baseline[-1]['payload']))[0] != 20:
            raise RuntimeError('missing explicit full-health baseline')
        if victim.player_eid < 0 or observer.player_eid < 0 or victim.player_eid == observer.player_eid:
            raise RuntimeError('invalid entity identities')
        setup = ['gamerule natural_health_regeneration false', f'gamemode creative {VICTIM}',
                 f'gamemode creative {OBSERVER}', f'effect clear {VICTIM}',
                 f'setblock {origin_x} 98 0 minecraft:stone', f'setblock {origin_x} 99 0 minecraft:stone']
        for y in (100, 101):
            setup += [f'setblock {origin_x+x} {y} {z} minecraft:stone' for x, z in ((-1,0),(1,0),(0,-1),(0,1))]
            setup.append(f'setblock {origin_x} {y} 0 minecraft:water')
        setup += [f'setblock {origin_x} 102 0 minecraft:air', f'setblock {origin_x+2} 99 0 minecraft:stone',
                  f'setblock {origin_x+4} 99 0 minecraft:stone', f'setblock {origin_x+4} 100 0 minecraft:air',
                  f'setblock {origin_x+4} 101 0 minecraft:air', f'tp {OBSERVER} {origin_x+2.5} 100 0.5',
                  f'tp {VICTIM} {origin_x+.5} 100 0.5']
        result['setup'] = []
        for cmd in setup:
            victim.trace.clear()
            observer.trace.clear()
            response = command(cmd)
            result['setup'].append({'command': cmd, 'response': response,
                                    'victim': victim.trace[:], 'observer': observer.trace[:]})
        if victim.health != 20 or victim.pos != [origin_x+.5,100.0,0.5] or observer.pos != [origin_x+2.5,100.0,0.5]:
            raise RuntimeError(f'invalid fixture: health={victim.health}, positions={victim.pos}/{observer.pos}')
        if str(victim.player_eid) not in observer.entities:
            raise RuntimeError('observer has not tracked victim')

        def record(label, action):
            victim.trace.clear()
            observer.trace.clear()
            w = {'window': label, 'health_before': victim.health}
            result['windows'].append(w)
            try:
                w['response'] = action()
            finally:
                w.update(victim_health=victim.health, victim=victim.trace[:], observer=observer.trace[:],
                         victim_position=victim.pos[:], observer_position=observer.pos[:])

        record('survival_transition', lambda: command(f'gamemode survival {VICTIM}', .05))
        deadline = time.monotonic() + 35
        n = 0
        while victim.health > 14 and time.monotonic() < deadline:
            n += 1
            record(n, lambda: drain(.05))
        # Let last tracker metadata arrive before moving out of the water.
        record('settlement', lambda: drain(.15))
        if victim.health != 14:
            raise RuntimeError(f'expected nonlethal endpoint 14, got {victim.health}')
        record('recovery', lambda: command(f'tp {VICTIM} {origin_x+4.5} 100 0.5', 4.5))
        result['complete'] = True
    finally:
        if victim:
            victim.close()
        if observer:
            observer.close()


def tick_summary(path, official, capture=None):
    """Report measured state transitions; no assumed offsets from wire windows."""
    lines = Path(path).read_text(encoding='utf-8', errors='replace').splitlines()
    states, errors = [], []
    if official:
        if 'READY' not in lines or 'PLAYER_READY' not in lines:
            errors.append('missing passive agent readiness')
        errors.extend(s for s in lines if s.startswith('ERROR'))
    for i, line in enumerate(lines):
        if official:
            m = re.match(r'STATE\t(\d+)\t'+VICTIM+r'\t(doTick:before|doTick:after)\t(.*)', line)
        else:
            m = re.match(r'LW_DAMAGE_STATE tick=(\d+) player='+VICTIM+r' phase=(environment:before|environment:after) (.*)', line)
        if not m:
            continue
        tick, phase, details = m.groups()
        air = re.search(r'\bair=(-?\d+)', details)
        hp = re.search(r'\bhealth=([\d.]+)', details)
        if air and hp:
            states.append({'line': i+1, 'tick': int(tick), 'phase': phase, 'air': int(air[1]), 'health': float(hp[1])})
    changes = [{'before': a, 'after': b} for a, b in zip(states, states[1:])
               if a['tick'] == b['tick'] and a['phase'].endswith(':before') and b['phase'].endswith(':after')
               and a['health'] != b['health']]
    if len(changes) != HITS:
        errors.append('expected exactly three authoritative health-change state pairs')
    result = {'path': str(path), 'states': states, 'health_changes': changes,
            'hit_intervals': [b['before']['tick']-a['before']['tick'] for a,b in zip(changes,changes[1:])],
            'errors': errors, 'scope': 'actual server tick trace, raw enqueue lines retained in trace file'}
    if capture is None or 'victim_eid' not in capture or len(changes) != HITS:
        return result
    start = next((s['tick'] for s in states if s['phase'].endswith(':after') and s['air'] == 299), None)
    end = changes[-1]['after']['tick']
    if start is None:
        errors.append('missing first air decrement')
        return result
    pairs = [(a,b) for a,b in zip(states,states[1:]) if a['tick'] == b['tick']
             and a['phase'].endswith(':before') and b['phase'].endswith(':after') and start <= a['tick'] <= end]
    expected_air = list(range(299,-20,-1)) + [0] + (list(range(-1,-20,-1)) + [0]) * (HITS-1)
    if [a['tick'] for a,b in pairs] != list(range(start,end+1)) or [b['air'] for a,b in pairs] != expected_air:
        errors.append('noncontiguous or differing authoritative air trajectory')
    if [(c['before']['tick']-start,c['before']['health'],c['after']['health']) for c in changes] != [(319,20,18),(339,18,16),(359,16,14)]:
        errors.append('authoritative health cadence differs')
    names, damage_id, sound_id = registry()
    eid = capture['victim_eid']
    expected_meta = [(b['tick']+1-start,b['air'],b['health'] if a['health'] != b['health'] else None) for a,b in pairs]
    # The exit command is not tick-synchronized, so compare recovery from its
    # actual first increasing state transition, not a fixed wall-window offset.
    post = [(a,b) for a,b in zip(states,states[1:]) if a['tick'] == b['tick']
            and a['phase'].endswith(':before') and b['phase'].endswith(':after') and a['tick'] > end]
    recovery = []
    recovering = False
    previous = 0
    for a,b in post:
        if a['tick'] != end + len(recovery) + 1 or a['air'] != previous or a['health'] != 14 or b['health'] != 14:
            errors.append('noncontiguous or differing post-hit state')
            break
        recovering = recovering or b['air'] > a['air']
        expected = min(300, previous + 4) if recovering else previous - 1
        if b['air'] != expected:
            errors.append(f'recovery air cadence differs at tick {a["tick"]}: {previous} -> {b["air"]}, expected {expected}')
        recovery.append((a,b))
        previous = b['air']
        if previous == 300:
            break
    if not recovering or previous != 300:
        errors.append('missing complete air recovery to 300')
    recovery_end = recovery[-1][1]['tick'] if recovery else end
    expected_recovery = [(b['tick']+1-start,b['air'],None) for a,b in recovery]
    meta = {VICTIM: [], OBSERVER: []}
    recovery_meta = {VICTIM: [], OBSERVER: []}
    damage = {VICTIM: [], OBSERVER: []}
    hud = []
    hit_ticks = {c['before']['tick'] for c in changes}
    hit_order = {tick: [] for tick in hit_ticks}
    air_order = []
    for line in lines:
        if official:
            match = re.fullmatch(r'(\d+)\t(\w+)\t(minecraft:\w+)\t(.*)',line)
            if not match:
                continue
            tick,who,name,details = match.groups()
            tick = int(tick)
            if who not in meta or not start <= tick <= recovery_end+1:
                continue
            if name == 'minecraft:set_entity_data' and details.startswith(f'entity={eid};fields='):
                fields = dict(v.split(':',1) for v in details.split('fields=',1)[1].split(','))
                if '1' in fields:
                    target = meta if tick <= end+1 else recovery_meta
                    target[who].append((tick-start,int(fields['1']),float(fields['9']) if '9' in fields else None))
                    air_order.append((tick-start,who,int(fields['1']),float(fields['9']) if '9' in fields else None))
                    if tick in hit_ticks:
                        hit_order[tick].append((who,'air'))
            elif tick <= end+1 and name == 'minecraft:damage_event' and details.startswith(f'entity={eid};'):
                damage[who].append(tick-start)
                if tick in hit_ticks:
                    hit_order[tick].append((who,'damage'))
            elif tick <= end+1 and name == 'minecraft:set_health' and who == VICTIM:
                hud.append((tick-start,float(details.split(';')[0].split('=')[1])))
                if tick in hit_ticks:
                    hit_order[tick].append((who,'hud'))
            elif tick in hit_ticks and name in ('minecraft:entity_event','minecraft:sound'):
                # Old passive agent records packet types, not these two
                # payload identities. Raw per-role focused checks verify them.
                hit_order[tick].append((who,'bubble' if name == 'minecraft:entity_event' else 'sound'))
        else:
            match = re.fullmatch(r'LW_DAMAGE_PACKET tick=(\d+) player=(\w+) packet=(\d+) payload=([0-9a-f]*)',line)
            if not match:
                continue
            tick,who,pid,raw = match.groups()
            tick = int(tick)
            if who not in meta or not start <= tick <= recovery_end+1:
                continue
            name = names.get(int(pid))
            body = bytes.fromhex(raw)
            if name == 'minecraft:set_entity_data':
                fields = metadata(body,eid)
                if fields and 'air' in fields:
                    target = meta if tick <= end+1 else recovery_meta
                    target[who].append((tick-start,fields['air'],fields.get('health')))
                    air_order.append((tick-start,who,fields['air'],fields.get('health')))
                    if tick in hit_ticks:
                        hit_order[tick].append((who,'air'))
            elif tick <= end+1 and name == 'minecraft:damage_event' and vi(body)[0] == eid:
                damage[who].append(tick-start)
                if tick in hit_ticks:
                    hit_order[tick].append((who,'damage'))
            elif tick <= end+1 and name == 'minecraft:set_health' and who == VICTIM:
                hud.append((tick-start,struct.unpack_from('>f',body)[0]))
                if tick in hit_ticks:
                    hit_order[tick].append((who,'hud'))
            elif tick in hit_ticks and name == 'minecraft:entity_event' and body == struct.pack('>iB',eid,BUBBLE_EVENT):
                hit_order[tick].append((who,'bubble'))
            elif tick in hit_ticks and name == 'minecraft:sound' and vi(body)[0] == sound_id+1:
                hit_order[tick].append((who,'sound'))
    hit_offsets = [c['before']['tick']-start for c in changes]
    for who in meta:
        if meta[who] != expected_meta:
            errors.append(f'{who}: per-tick air/health metadata differs (T+1)')
        if recovery_meta[who] != expected_recovery:
            errors.append(f'{who}: post-hit/recovery air metadata differs (T+1)')
        if damage[who] != hit_offsets:
            errors.append(f'{who}: damage enqueue ticks differ')
    if hud != [(c['before']['tick']-start,c['after']['health']) for c in changes]:
        errors.append('owner health enqueue ticks differ')
    expected_air_order = [(tick,who,air,hp) for tick,air,hp in expected_meta+expected_recovery
                          for who in (OBSERVER,VICTIM)]
    if air_order != expected_air_order:
        errors.append('cross-recipient air metadata enqueue order differs')
    expected_hit_order = [(OBSERVER,'air'),(VICTIM,'air'),(OBSERVER,'bubble'),(VICTIM,'bubble'),
                          (OBSERVER,'damage'),(VICTIM,'damage'),(OBSERVER,'sound'),(VICTIM,'hud')]
    if any(order != expected_hit_order for order in hit_order.values()):
        errors.append('cross-recipient hit enqueue type order differs')
    result.update(first_air_tick=start, metadata_profile=meta, damage_profile=damage, hud_profile=hud,
                  recovery_metadata_profile=recovery_meta, expected_recovery_metadata=expected_recovery,
                  expected_metadata=expected_meta, air_enqueue_order=air_order, hit_enqueue_order=hit_order,
                  scope='actual state cadence and target metadata/damage/HUD enqueue; cross-recipient hit packet type order; bubble/sound identities checked on raw wire, not instrumented in oracle enqueue')
    return result


def strict_compare(reference, candidate):
    from damage_feedback import compare_contact_traces
    if not reference.get('complete') or not candidate.get('complete'):
        return [{'field': 'incomplete_capture'}]
    return compare_contact_traces(reference, candidate)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--binary')
    ap.add_argument('--port', type=int, default=39800)
    ap.add_argument('--out', required=True)
    ap.add_argument('--audit-saved', action='store_true', help='offline saved physical oracle prefix')
    ap.add_argument('--compare', nargs=2, metavar=('ORACLE', 'CANDIDATE'))
    ap.add_argument('--strict', action='store_true', help='require raw strict equality as well as focused/timing (with --compare)')
    ap.add_argument('--tick-trace', help='fresh raw passive trace path; optional actual tick evidence')
    args = ap.parse_args()
    if args.strict and not args.compare:
        ap.error('--strict requires --compare')
    names, damage_id, sound_id = registry()
    if args.audit_saved or args.compare:
        paths = [SAVED] if args.audit_saved else [Path(p) for p in args.compare]
        result = {'scope': 'first three nonlethal physical hits, ordered wire evidence; actual tick trace also checks recovery', 'captures': []}
        for path in paths:
            source = json.loads(path.read_text(encoding='utf-8'))
            failures, profiles = focused(source, damage_id, sound_id)
            if not args.audit_saved:
                if not source.get('complete') or source.get('error'):
                    failures.append('incomplete live capture')
                tick = source.get('tick_evidence')
                if tick:
                    failures.extend(tick_summary(tick['path'], source.get('implementation') == 'official_java_26.3', source)['errors'])
                if source.get('tick_trace_requested') and not source.get('tick_evidence'):
                    failures.append('missing requested tick trace')
            result['captures'].append({'path': str(path), 'failures': failures, 'profiles': profiles})
        if args.compare:
            ref, candidate = [json.loads(p.read_text(encoding='utf-8')) for p in paths]
            if ref.get('jar_sha1') != ORACLE_SHA1 or ref.get('implementation') != 'official_java_26.3':
                result['captures'][0]['failures'].append('unverified oracle provenance')
            if candidate.get('implementation') != 'candidate' or not candidate.get('binary_sha256'):
                result['captures'][1]['failures'].append('unverified candidate provenance')
            result['strict_diffs'] = strict_compare(ref, candidate)
            result['strict_pass'] = not result['strict_diffs']
        result['ok'] = not any(c['failures'] for c in result['captures'])
    else:
        if not 39800 <= args.port < 65535:
            ap.error('use isolated port >=39800')
        trace_path = Path(args.tick_trace).resolve() if args.tick_trace else None
        if trace_path and (trace_path.exists() or trace_path == Path(args.out).resolve()):
            ap.error('trace path must be fresh and distinct from --out')
        result = {'implementation': 'candidate' if args.binary else 'official_java_26.3',
                  'protocol': JAVA_PROTOCOL, 'hazard': 'water', 'clock': 'wall_clock', 'windows': [],
                  'complete': False, 'tick_trace_requested': bool(trace_path)}
        oracle = proc = directory = log = None
        try:
            if args.binary:
                binary = Path(args.binary).resolve(strict=True)
                result['binary_sha256'] = hashlib.sha256(binary.read_bytes()).hexdigest()
                directory = _prepare_lw_workdir(12345, '127.0.0.1', args.port, args.port+1,
                                                extra_ops=[VICTIM, OBSERVER])
                log = open(Path(directory)/'drowning.log', 'w+', encoding='utf-8')
                flags = ['--trace-damage'] if trace_path else []
                proc = subprocess.Popen([str(binary), '--no-tui', *flags], cwd=directory,
                                        stdout=log, stderr=subprocess.STDOUT)
                if not _wait_for_tcp_port('127.0.0.1', args.port):
                    raise RuntimeError('candidate did not listen')
            else:
                result['jar_sha1'] = hashlib.sha1(Path(DEFAULT_ORACLE_JAR).read_bytes()).hexdigest()
                if result['jar_sha1'] != ORACLE_SHA1:
                    raise RuntimeError('official Java 26.3 jar hash mismatch')
                jvm_args = []
                if trace_path:
                    from build_tick_agent import build_tick_agent
                    trace_path.parent.mkdir(parents=True, exist_ok=True)
                    jvm_args.append(f'-javaagent:{build_tick_agent(Path(".cache/java-drown-tick-agent"))}={trace_path}')
                oracle = JavaOracleServer(port=args.port, jvm_args=jvm_args)
                oracle.start()
            capture(args.port, names, result, oracle)
        except Exception as exc:
            result['error'] = repr(exc)
        finally:
            if oracle:
                oracle.stop()
                result['server_log'] = oracle.logs
            if proc:
                proc.terminate()
                try:
                    proc.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            if log:
                log.seek(0)
                result['server_log'] = log.read()
                log.close()
                if trace_path:
                    trace_path.parent.mkdir(parents=True, exist_ok=True)
                    trace_path.write_text(result['server_log'], encoding='utf-8')
            if directory:
                shutil.rmtree(directory, ignore_errors=True)
        result['failures'], result['profiles'] = focused(result, damage_id, sound_id)
        if not result['complete']:
            result['failures'].append('incomplete capture: '+str(result.get('error')))
        if trace_path:
            if trace_path.exists():
                result['tick_evidence'] = tick_summary(trace_path, not args.binary, result)
                result['failures'].extend(result['tick_evidence']['errors'])
            else:
                result['failures'].append('missing requested tick trace')
        result['ok'] = not result['failures']
    Path(args.out).write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps({'focused_ok': result['ok'], 'strict_pass': result.get('strict_pass'),
                      'strict_differences': len(result.get('strict_diffs', [])) if args.compare else None,
                      'failures': result.get('failures', [c['failures'] for c in result.get('captures', [])])}, indent=2))
    return int(not result['ok'] or (args.strict and not result['strict_pass']))


if __name__ == '__main__':
    raise SystemExit(main())
