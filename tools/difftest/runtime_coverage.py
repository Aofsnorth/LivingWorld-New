"""Registry observations from paired real Java captures, not parity certification.

Only packet names and supported decoded registry fields are counted. Scenario
declarations, unit-test references, commands that merely returned, and packet
presence alone cannot prove block/entity/effect mechanics or strict parity.
"""
import json
from pathlib import Path
import re
import struct

from difftest import JAVA_ORACLE_SHA1


DRIVERS = {'java_damage_feedback', 'java_effect_feedback', 'java_drowning_feedback'}
SHA256 = re.compile(r'[0-9a-f]{64}')
HEX = re.compile(r'(?:[0-9a-fA-F]{2})*')


def vi(raw, off=0):
    """Bounded signed Java VarInt; reject truncation and 32-bit overflow."""
    value = 0
    for i in range(5):
        if off >= len(raw):
            raise ValueError('truncated VarInt')
        byte = raw[off]
        off += 1
        if i == 4 and byte > 15:
            raise ValueError('overflowing VarInt')
        value |= (byte & 127) << (7 * i)
        if not byte & 128:
            return value - (1 << 32) if value >= (1 << 31) else value, off
    raise ValueError('overflowing VarInt')


def valid_eid(value):
    return type(value) is int and 0 <= value < (1 << 31)


def mapping(value, label):
    if not isinstance(value, dict):
        raise ValueError(f'{label} must be an object')
    return value


def list_value(value, label):
    if not isinstance(value, list):
        raise ValueError(f'{label} must be a list')
    return value


def observations(capture, packet_keys, damage_types, sounds, effects, driver=None):
    seen = set()
    mapping(capture, 'capture')
    windows = list_value(capture.get('windows'), 'windows')
    if (('complete' in capture and capture['complete'] is not True)
            or (driver in {'java_effect_feedback', 'java_drowning_feedback'}
                and capture.get('complete') is not True)
            or capture.get('error') is not None or not windows):
        raise ValueError('incomplete capture')
    if 'protocol' in capture and (type(capture['protocol']) is not int or capture['protocol'] != 777):
        raise ValueError('capture protocol is not 777')
    target_role = ('owner' if driver == 'java_effect_feedback' else 'victim'
                   if driver in DRIVERS else 'owner' if 'owner_eid' in capture else 'victim')
    target = capture.get(target_role + '_eid')
    observer = capture.get('observer_eid')
    if not valid_eid(target) or not valid_eid(observer) or target == observer:
        raise ValueError('missing or invalid distinct actual recipient entity IDs')
    packet_counts = {target_role: 0, 'observer': 0}
    for window in windows:
        mapping(window, 'window')
        if 'window' not in window:
            raise ValueError('missing window identifier')
        for role in packet_counts:
            packets = list_value(window.get(role), f'{role} raw packet list')
            packet_counts[role] += len(packets)
            for packet in packets:
                mapping(packet, 'raw packet')
                name, payload = packet.get('packet'), packet.get('payload')
                if not isinstance(name, str) or not name:
                    raise ValueError('invalid raw packet name')
                if not isinstance(payload, str) or HEX.fullmatch(payload) is None:
                    raise ValueError('invalid raw packet payload hex')
                raw = bytes.fromhex(payload)
                key = 'play/clientbound/' + name
                if key not in packet_keys:
                    continue
                seen.add(('packet', key))
                if name == 'minecraft:damage_event':
                    eid, off = vi(raw)
                    damage, off = vi(raw, off)
                    _, off = vi(raw, off)
                    _, off = vi(raw, off)
                    if not (raw[off:] == b'\x00' or (len(raw)-off == 25 and raw[off] == 1)):
                        raise ValueError('malformed damage_event payload')
                    if eid == target and 0 <= damage < len(damage_types):
                        seen.add(('damage_type', damage_types[damage]))
                elif name == 'minecraft:sound':
                    holder, off = vi(raw)
                    # Direct sound holders (0) have a different layout and
                    # are intentionally not credited as registry observations.
                    if holder > 0 and holder - 1 in sounds:
                        _, off = vi(raw, off)
                        if len(raw) - off != struct.calcsize('>iiiffq'):
                            raise ValueError('malformed registered sound payload')
                        seen.add(('sound', sounds[holder - 1]))
                elif name in ('minecraft:update_mob_effect', 'minecraft:remove_mob_effect'):
                    eid, off = vi(raw)
                    effect, off = vi(raw, off)
                    if name == 'minecraft:update_mob_effect':
                        _, off = vi(raw, off)
                        _, off = vi(raw, off)
                        off += 1  # flags
                    if off != len(raw):
                        raise ValueError(f'malformed {name} payload')
                    if eid == target and effect in effects:
                        seen.add(('mob_effect', effects[effect]))
    if not all(packet_counts.values()):
        raise ValueError('empty raw capture for a recipient')
    return seen


def runtime_report(paths, inventory, reports_dir, data_dir, candidate_sha256=None):
    """Group by verified recorded binary hash; never union different builds.

    A sole accepted build is exposed through the existing summary/details API.
    With multiple builds and no explicit filter, top-level coverage is empty
    and rejected records explain why. Per-build evidence remains available.
    A filter intentionally excludes reports with a different candidate hash.
    """
    if candidate_sha256 is not None and (not isinstance(candidate_sha256, str)
                                         or SHA256.fullmatch(candidate_sha256) is None):
        raise ValueError('candidate_sha256 must be a lowercase 64-digit SHA256')
    regs = json.loads((Path(reports_dir) / 'registries.json').read_text(encoding='utf-8'))
    def ids(registry):
        return {v['protocol_id']: k for k,v in regs[registry]['entries'].items()}
    damage = sorted(p.relative_to(Path(data_dir) / 'damage_type').with_suffix('').as_posix()
                    for p in (Path(data_dir) / 'damage_type').rglob('*.json'))
    damage = ['minecraft:' + name for name in damage]
    sounds, effects = ids('minecraft:sound_event'), ids('minecraft:mob_effect')
    universe = {reg: set(d['covered']) | set(d['uncovered']) for reg,d in inventory['details'].items()}
    def empty_seen():
        return {reg: {} for reg in universe}

    def summarize(seen):
        details = {reg: {'observed_on_both': entries, 'unobserved': sorted(universe[reg] - entries.keys())}
                   for reg, entries in seen.items()}
        summary = {reg: {'total': len(universe[reg]), 'observed_on_both': len(entries),
                         'unobserved': len(universe[reg])-len(entries)} for reg, entries in seen.items()}
        return {'summary': summary, 'details': details}

    groups, rejected, excluded = {}, [], []
    for path in paths:
        try:
            report = mapping(json.loads(Path(path).read_text(encoding='utf-8')), 'report')
            provenance = mapping(report.get('provenance'), 'provenance')
            sha = provenance.get('livingworld_sha256')
            if (report.get('edition') != 'java' or type(report.get('java_protocol')) is not int
                    or report['java_protocol'] != 777 or provenance.get('java_oracle_sha1') != JAVA_ORACLE_SHA1
                    or not isinstance(sha, str) or SHA256.fullmatch(sha) is None):
                raise ValueError('missing or invalid paired target-build provenance')
            results = list_value(report.get('results'), 'results')
            if not results:
                raise ValueError('empty results')
        except (OSError, UnicodeError, ValueError, TypeError) as exc:
            rejected.append({'path': str(path), 'reason': str(exc)})
            continue
        if candidate_sha256 is not None and sha != candidate_sha256:
            excluded.append({'path': str(path), 'candidate_sha256': sha, 'reason': 'candidate SHA256 filter mismatch'})
            continue
        group = groups.setdefault(sha, {'seen': empty_seen(), 'executions': []})
        for index, entry in enumerate(results):
            label = {'report': str(path), 'result_index': index, 'candidate_sha256': sha}
            if not isinstance(entry, dict):
                rejected.append({**label, 'reason': 'result must be an object'})
                continue
            driver = entry.get('driver')
            if not isinstance(driver, str):
                rejected.append({**label, 'reason': 'missing or invalid result driver'})
                continue
            if driver not in DRIVERS:
                continue
            try:
                if not isinstance(entry.get('name'), str) or not entry['name']:
                    raise ValueError('missing scenario name')
                label['scenario'] = entry['name']
                if entry.get('skipped') or entry.get('error'):
                    raise ValueError('skipped or failed capture')
                diffs = list_value(entry.get('diffs'), 'strict differences')
                captures = []
                for side, expected_impl, hash_key, expected_hash in (
                    ('vanilla', 'official_java_26.3', 'jar_sha1', JAVA_ORACLE_SHA1),
                    ('livingworld', 'candidate', 'binary_sha256', sha),
                ):
                    capture = mapping(entry.get(side), side)
                    if 'implementation' in capture and capture['implementation'] != expected_impl:
                        raise ValueError(f'{side}: wrong implementation')
                    if hash_key in capture and capture[hash_key] != expected_hash:
                        raise ValueError(f'{side}: capture hash conflicts with report provenance')
                    captures.append(observations(capture, universe['packet'], damage, sounds, effects, driver))
                a, b = captures
            except (KeyError, TypeError, ValueError, EOFError, IndexError, struct.error) as exc:
                rejected.append({**label, 'reason': str(exc)})
                continue
            paired = {(reg, key) for reg, key in a & b if key in universe.get(reg, ())}
            group['executions'].append({**label, 'oracle_observations': len(a), 'candidate_observations': len(b),
                                        'paired_observations': len(paired), 'strict_window_differences': len(diffs)})
            for reg, key in sorted(paired):
                group['seen'][reg].setdefault(key, []).append(label)
    builds = {sha: {**summarize(group['seen']), 'executions': group['executions']}
              for sha, group in sorted(groups.items())}
    selected = candidate_sha256 if candidate_sha256 in builds else None
    if candidate_sha256 is None:
        if len(builds) == 1:
            selected = next(iter(builds))
        elif len(builds) > 1:
            rejected.append({'reason': 'multiple candidate builds; choose one SHA256, no combined coverage'})
    elif selected is None:
        rejected.append({'reason': 'no report matches requested candidate SHA256', 'candidate_sha256': candidate_sha256})
    current = builds[selected] if selected is not None else {**summarize(empty_seen()), 'executions': []}
    return {'scope': 'paired raw Java packet and selected decoded registry observations; not strict parity or Bedrock coverage',
            **current, 'candidate_sha256': selected, 'builds': builds, 'excluded': excluded, 'rejected': rejected,
            'strict_parity_certified_entries': 0}
