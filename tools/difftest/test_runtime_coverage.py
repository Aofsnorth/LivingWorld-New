"""Offline tests for build-scoped paired runtime registry observations."""
import copy
import json
from pathlib import Path
import tempfile
import unittest

from runtime_coverage import JAVA_ORACLE_SHA1, observations, runtime_report


A, B = 'a' * 64, 'b' * 64
DAMAGE = 'minecraft:damage_event'
EFFECT = 'minecraft:update_mob_effect'
SOUND = 'minecraft:sound'
MOTION = 'minecraft:set_entity_motion'
PACKETS = {'play/clientbound/' + name for name in (DAMAGE, EFFECT, SOUND, MOTION)}
DAMAGE_TYPES = ['minecraft:cactus', 'minecraft:lava']
SOUNDS = {0: 'minecraft:test_sound'}
EFFECTS = {0: 'minecraft:instant_health'}


def packet(name, payload):
    return {'packet': name, 'payload': payload}


def capture(eid, packets, *, effect=False):
    role = 'owner' if effect else 'victim'
    return {role + '_eid': eid, 'observer_eid': eid + 1,
            **({'complete': True, 'protocol': 777} if effect else {}),
            'windows': [{'window': 1, role: copy.deepcopy(packets),
                         'observer': copy.deepcopy(packets)}]}


def damage(eid, kind):
    return packet(DAMAGE, bytes([eid, kind, 0, 0, 0]).hex())


def entry(name, left, right, driver='java_damage_feedback'):
    return {'name': name, 'driver': driver, 'vanilla': left,
            'livingworld': right, 'diffs': [{'field': 'raw_payload'}]}


def report(sha, entries):
    return {'edition': 'java', 'java_protocol': 777, 'provenance': {
        'java_oracle_sha1': JAVA_ORACLE_SHA1, 'livingworld_sha256': sha},
        'results': entries}


class RuntimeCoverageTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.data = self.root / 'data'
        (self.data / 'damage_type').mkdir(parents=True)
        for name in ('cactus', 'lava'):
            (self.data / 'damage_type' / (name + '.json')).write_text('{}', encoding='utf-8')
        regs = {'minecraft:sound_event': {'entries': {
            SOUNDS[0]: {'protocol_id': 0}}},
            'minecraft:mob_effect': {'entries': {
                EFFECTS[0]: {'protocol_id': 0}}}}
        (self.root / 'registries.json').write_text(json.dumps(regs), encoding='utf-8')
        universe = {'packet': sorted(PACKETS), 'damage_type': DAMAGE_TYPES,
                    'sound': list(SOUNDS.values()), 'mob_effect': list(EFFECTS.values()),
                    'block': ['minecraft:stone']}
        self.inventory = {'details': {k: {'covered': [], 'uncovered': v}
                                      for k, v in universe.items()}}

    def save(self, name, value):
        path = self.root / (name + '.json')
        path.write_text(json.dumps(value), encoding='utf-8')
        return path

    def run_report(self, paths, sha=None):
        return runtime_report(paths, self.inventory, self.root, self.data,
                              candidate_sha256=sha)

    def pair(self, kind=0):
        return entry('physical', capture(1, [damage(1, kind)]),
                     capture(100, [damage(100, kind)]))

    def test_paired_intersection_and_raw_eid_distinction(self):
        left = capture(1, [damage(1, 0), damage(1, 1)])
        right = capture(100, [damage(100, 0), damage(1, 1)])
        raw_before = copy.deepcopy((left, right))
        path = self.save('pair', report(A, [entry('physical', left, right)]))
        result = self.run_report([path])
        self.assertEqual(result['candidate_sha256'], A)
        self.assertEqual(set(result['details']['damage_type']['observed_on_both']),
                         {'minecraft:cactus'})
        self.assertEqual(result['executions'][0]['strict_window_differences'], 1)
        self.assertEqual(result['strict_parity_certified_entries'], 0)
        self.assertEqual((left, right), raw_before)
        self.assertFalse(result['rejected'])

    def test_no_intersection_across_scenarios(self):
        first = entry('one', capture(1, [damage(1, 0)]),
                      capture(100, [damage(100, 1)]))
        second = entry('two', capture(1, [damage(1, 1)]),
                       capture(100, [damage(100, 0)]))
        result = self.run_report([self.save('cross', report(A, [first, second]))])
        self.assertEqual(result['summary']['damage_type']['observed_on_both'], 0)
        self.assertEqual(result['summary']['packet']['observed_on_both'], 1)

    def test_build_isolation_and_filter(self):
        paths = [self.save('a', report(A, [self.pair(0)])),
                 self.save('b', report(B, [self.pair(1)]))]
        mixed = self.run_report(paths)
        self.assertIsNone(mixed['candidate_sha256'])
        self.assertEqual(mixed['summary']['damage_type']['observed_on_both'], 0)
        self.assertFalse(mixed['executions'])
        self.assertTrue(mixed['rejected'])
        self.assertEqual(set(mixed['builds']), {A, B})
        for sha, kind in ((A, 'minecraft:cactus'), (B, 'minecraft:lava')):
            result = self.run_report(paths, sha)
            self.assertEqual(result['candidate_sha256'], sha)
            self.assertEqual(list(result['details']['damage_type']['observed_on_both']), [kind])
            self.assertEqual(len(result['excluded']), 1)
            self.assertFalse(result['rejected'])
        wrong = self.run_report(paths, 'c' * 64)
        self.assertTrue(wrong['rejected'])
        self.assertFalse(wrong['executions'])
        self.assertEqual(wrong['summary']['damage_type']['observed_on_both'], 0)
        with self.assertRaises(ValueError):
            self.run_report(paths, 'not-a-hash')

    def test_same_build_union_only_of_paired_entries(self):
        paths = [self.save('first', report(A, [self.pair(0)])),
                 self.save('second', report(A, [self.pair(1)]))]
        result = self.run_report(paths)
        self.assertEqual(result['summary']['damage_type']['observed_on_both'], 2)
        self.assertEqual(len(result['executions']), 2)
        self.assertFalse(result['rejected'])

    def test_missing_and_wrong_provenance(self):
        absent = report(A, [self.pair()])
        del absent['provenance']
        wrong = report(A, [self.pair()])
        wrong['provenance']['java_oracle_sha1'] = '0' * 40
        invalid = report(A, [self.pair()])
        invalid['provenance']['livingworld_sha256'] = 12
        conflict = report(A, [self.pair()])
        conflict['results'][0]['livingworld']['binary_sha256'] = B
        paths = [self.save(str(i), item) for i, item in enumerate(
            (absent, wrong, invalid, conflict))]
        result = self.run_report(paths)
        self.assertEqual(len(result['rejected']), 4)
        self.assertFalse(result['executions'])
        self.assertEqual(result['summary']['packet']['observed_on_both'], 0)

    def test_malformed_inputs_fail_closed_and_continue(self):
        broken_json = self.root / 'broken.json'
        broken_json.write_text('{', encoding='utf-8')
        malformed = []
        for payload in ('zz', '0', '01 00', '80', 'ffffffff7f00000000', '01000000'):
            e = self.pair()
            e['livingworld']['windows'][0]['victim'][0]['payload'] = payload
            malformed.append(e)
        for mutate in (
            lambda e: e['livingworld'].update(complete=False),
            lambda e: e['livingworld'].update(victim_eid=True),
            lambda e: e['livingworld'].update(observer_eid=100),
            lambda e: e['livingworld']['windows'][0].update(observer=None),
            lambda e: e['livingworld']['windows'][0].update(victim=[]),
            lambda e: e.update(diffs=None),
            lambda e: e.pop('vanilla'),
        ):
            e = self.pair()
            mutate(e)
            malformed.append(e)
        path = self.save('bad', report(A, malformed + [None, self.pair(1)]))
        result = self.run_report([broken_json, self.root / 'missing.json', path])
        self.assertEqual(len(result['rejected']), len(malformed) + 3)
        self.assertEqual(len(result['executions']), 1)
        self.assertEqual(list(result['details']['damage_type']['observed_on_both']),
                         ['minecraft:lava'])

    def test_effect_owner_shape_and_target_eid(self):
        left = capture(1, [packet(EFFECT, '0100000100')], effect=True)
        right = capture(100, [packet(EFFECT, '6400000100')], effect=True)
        result = self.run_report([self.save('effect', report(A, [
            entry('heal', left, right, 'java_effect_feedback')]))])
        self.assertEqual(result['summary']['mob_effect']['observed_on_both'], 1)
        right['windows'][0]['owner'][0]['payload'] = '0100000100'
        right['windows'][0]['observer'][0]['payload'] = '0100000100'
        result = self.run_report([self.save('other_effect', report(A, [
            entry('heal', left, right, 'java_effect_feedback')]))])
        self.assertEqual(result['summary']['mob_effect']['observed_on_both'], 0)
        del right['complete']
        result = self.run_report([self.save('incomplete_effect', report(A, [
            entry('heal', left, right, 'java_effect_feedback')]))])
        self.assertTrue(result['rejected'])

    def test_drowning_requires_complete_and_no_false_damage_credit(self):
        left = capture(1, [damage(1, 0)])
        right = capture(100, [packet(MOTION, '6400')])
        for c in (left, right):
            c.update(complete=True, protocol=777)
        result = self.run_report([self.save('drown', report(A, [
            entry('drown', left, right, 'java_drowning_feedback')]))])
        self.assertFalse(result['rejected'])
        self.assertEqual(result['summary']['damage_type']['observed_on_both'], 0)
        self.assertEqual(result['summary']['packet']['observed_on_both'], 0)
        self.assertEqual(len(result['executions']), 1)
        right['complete'] = False
        result = self.run_report([self.save('partial', report(A, [
            entry('drown', left, right, 'java_drowning_feedback')]))])
        self.assertFalse(result['executions'])
        self.assertTrue(result['rejected'])

    def test_scripted_raw_capture_decoders_and_rejection(self):
        regs = json.loads((self.root / 'registries.json').read_text(encoding='utf-8'))
        regs['minecraft:entity_type'] = {'entries': {'minecraft:pig': {'protocol_id': 5}}}
        regs['minecraft:particle_type'] = {'entries': {'minecraft:flame': {'protocol_id': 3}}}
        (self.root / 'registries.json').write_text(json.dumps(regs), encoding='utf-8')
        blocks = {
            'minecraft:stone': {'states': [{'id': 1, 'default': True}]},
            'minecraft:oak_stairs': {'states': [{'id': 12, 'properties': {'facing': 'north'}}]},
        }
        (self.root / 'blocks.json').write_text(json.dumps(blocks), encoding='utf-8')
        for reg, items in (
            ('entity_type', ['minecraft:pig']),
            ('particle', ['minecraft:flame']),
            ('block', ['minecraft:stone', 'minecraft:oak_stairs']),
            ('block_state', ['minecraft:stone#1', 'minecraft:oak_stairs#12']),
            ('packet', sorted(PACKETS | {
                'play/clientbound/minecraft:add_entity',
                'play/clientbound/minecraft:block_update',
                'play/clientbound/minecraft:section_blocks_update',
                'play/clientbound/minecraft:level_particles',
            })),
        ):
            self.inventory['details'][reg] = {'covered': [], 'uncovered': items}

        add_ent = packet('minecraft:add_entity', (bytes([7]) + b'\x00' * 16 + bytes([5]) + b'\x00' * 24).hex())
        blk_upd = packet('minecraft:block_update', (b'\x00' * 8 + bytes([1])).hex())
        # section_blocks_update: 8B section pos + count=1 + VarLong((12 << 12) | 0 = 49152 -> 0x80 0x80 0x03)
        sec_upd = packet('minecraft:section_blocks_update', (b'\x00' * 8 + bytes([1, 0x80, 0x80, 0x03])).hex())
        part = packet('minecraft:level_particles', (b'\x00' * 46 + bytes([3])).hex())
        pkts = [add_ent, blk_upd, sec_upd, part]

        def scripted_side(eid, raw_pkts, complete=True):
            return {'ok': True, 'snapshot': {
                'protocol': 777, 'logged_in': True, 'complete': complete,
                'player_eid': eid, 'raw_packets': copy.deepcopy(raw_pkts),
            }}

        sc_entry = entry('scripted_raw', scripted_side(1, pkts), scripted_side(99, pkts), driver='scripted')
        sc_entry['diffs'] = []
        # Coarse scripted entry without raw_packets must be silently skipped (not rejected, not credited)
        coarse = entry('coarse', {'ok': True, 'snapshot': {'logged_in': True}},
                       {'ok': True, 'snapshot': {'logged_in': True}}, driver='scripted')
        result = self.run_report([self.save('scripted_ok', report(A, [sc_entry, coarse]))])
        self.assertFalse(result['rejected'])
        self.assertEqual(len(result['executions']), 1)
        self.assertEqual(set(result['details']['entity_type']['observed_on_both']), {'minecraft:pig'})
        self.assertEqual(set(result['details']['particle']['observed_on_both']), {'minecraft:flame'})
        self.assertEqual(set(result['details']['block']['observed_on_both']),
                         {'minecraft:stone', 'minecraft:oak_stairs'})
        self.assertEqual(set(result['details']['block_state']['observed_on_both']),
                         {'minecraft:stone#1', 'minecraft:oak_stairs#12'})
        self.assertEqual(result['summary']['packet']['observed_on_both'], 4)

        bad_entry = entry('scripted_bad', scripted_side(1, pkts, complete=False),
                          scripted_side(99, pkts), driver='scripted')
        bad_res = self.run_report([self.save('scripted_bad', report(A, [bad_entry]))])
        self.assertTrue(bad_res['rejected'])
        self.assertFalse(bad_res['executions'])

    def test_registered_sound_payload(self):
        raw = '0107' + '00' * 28
        c = capture(1, [packet(SOUND, raw)])
        self.assertIn(('sound', SOUNDS[0]), observations(c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS))
        c['windows'][0]['victim'][0]['payload'] = raw[:-2]
        with self.assertRaises(ValueError):
            observations(c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS)


if __name__ == '__main__':
    unittest.main()
