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
        # MC 26.3 level_particles: ptype(VarInt=3) + override(1) + always_show(1) + xyz(24) + oxyz(12) + sxyz(12) + count(1) + rand_type(1) = 53B
        part = packet('minecraft:level_particles', (bytes([3]) + b'\x00' * 50 + bytes([1, 0])).hex())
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

    def test_all_ten_registry_decoders(self):
        import struct

        def encode_vi(val):
            out = bytearray()
            v = val & 0xFFFFFFFF
            while True:
                b = v & 0x7F
                v >>= 7
                if v:
                    out.append(b | 0x80)
                else:
                    out.append(b)
                    return bytes(out)

        def encode_str(text):
            raw = text.encode('utf-8')
            return encode_vi(len(raw)) + raw

        def encode_nbt_compound_str(key, val):
            kb, vb = key.encode('utf-8'), val.encode('utf-8')
            return (b'\x0a\x08' + struct.pack('>H', len(kb)) + kb
                    + struct.pack('>H', len(vb)) + vb + b'\x00')

        # Populate registries, commands, and data files for all 10 decoders
        regs = json.loads((self.root / 'registries.json').read_text(encoding='utf-8'))
        regs['minecraft:item'] = {'entries': {
            'minecraft:diamond_sword': {'protocol_id': 10},
            'minecraft:potion': {'protocol_id': 11},
            'minecraft:enchanted_book': {'protocol_id': 12},
        }}
        regs['minecraft:potion'] = {'entries': {
            'minecraft:swiftness': {'protocol_id': 2},
        }}
        regs['minecraft:particle_type'] = {'entries': {
            'minecraft:flame': {'protocol_id': 3},
        }}
        regs['minecraft:data_component_type'] = {'entries': {
            'minecraft:enchantments': {'protocol_id': 13},
            'minecraft:stored_enchantments': {'protocol_id': 45},
            'minecraft:potion_contents': {'protocol_id': 53},
        }}
        (self.root / 'registries.json').write_text(json.dumps(regs), encoding='utf-8')
        (self.root / 'commands.json').write_text(
            json.dumps({'type': 'root', 'children': {'give': {'type': 'literal'}}}),
            encoding='utf-8',
        )
        for rel in (
            'enchantment/sharpness.json',
            'enchantment/unbreaking.json',
            'recipe/diamond_sword.json',
            'recipe/oak_planks.json',
            'loot_table/chests/simple_dungeon.json',
            'advancement/story/root.json',
            'advancement/story/mine_stone.json',
            'worldgen/biome/plains.json',
            'worldgen/biome/taiga.json',
            'worldgen/structure/village_plains.json',
        ):
            p = self.data / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text('{}', encoding='utf-8')

        extra_packets = {
            'play/clientbound/minecraft:container_set_slot',
            'play/clientbound/minecraft:set_player_inventory',
            'play/clientbound/minecraft:set_cursor_item',
            'play/clientbound/minecraft:recipe_book_add',
            'play/clientbound/minecraft:update_recipes',
            'play/clientbound/minecraft:update_advancements',
            'play/clientbound/minecraft:select_advancements_tab',
            'play/clientbound/minecraft:commands',
            'play/clientbound/minecraft:chunks_biomes',
            'play/clientbound/minecraft:level_chunk_with_light',
            'play/clientbound/minecraft:block_entity_data',
            'play/clientbound/minecraft:system_chat',
            'play/clientbound/minecraft:level_particles',
        }
        for reg, items in (
            ('packet', sorted(PACKETS | extra_packets)),
            ('item', ['minecraft:diamond_sword', 'minecraft:potion', 'minecraft:enchanted_book']),
            ('potion', ['minecraft:swiftness']),
            ('enchantment', ['minecraft:sharpness', 'minecraft:unbreaking']),
            ('recipe', ['minecraft:diamond_sword', 'minecraft:oak_planks']),
            ('loot_table', ['minecraft:chests/simple_dungeon']),
            ('advancement', ['minecraft:story/root', 'minecraft:story/mine_stone']),
            ('command', ['give']),
            ('biome', ['minecraft:plains', 'minecraft:taiga']),
            ('structure', ['minecraft:village_plains']),
            ('particle', ['minecraft:flame']),
        ):
            self.inventory['details'][reg] = {'covered': [], 'uncovered': items}

        # 1. item + enchantment via container_set_slot (enchantments cid=13, eid=0 -> sharpness)
        p_slot = packet('minecraft:container_set_slot', (
            encode_vi(0) + encode_vi(1) + b'\x00\x00'
            + encode_vi(1) + encode_vi(10) + encode_vi(1) + encode_vi(0)
            + encode_vi(13) + encode_vi(1) + encode_vi(0) + encode_vi(5)
        ).hex())
        # 2. item + potion via set_player_inventory (potion_contents cid=53, pid=2 -> swiftness)
        p_inv = packet('minecraft:set_player_inventory', (
            encode_vi(0) + encode_vi(1) + encode_vi(11) + encode_vi(1) + encode_vi(0)
            + encode_vi(53) + b'\x01' + encode_vi(2) + b'\x00' + encode_vi(0) + b'\x00'
        ).hex())
        # 3. item + stored_enchantments via set_cursor_item (cid=45, eid=1 -> unbreaking)
        p_cur = packet('minecraft:set_cursor_item', (
            encode_vi(1) + encode_vi(12) + encode_vi(1) + encode_vi(0)
            + encode_vi(45) + encode_vi(1) + encode_vi(1) + encode_vi(3)
        ).hex())
        # 4. recipe via recipe_book_add (stonecutter with tag HolderSet ing + result=diamond_sword) + update_recipes (oak_planks)
        p_rba = packet('minecraft:recipe_book_add', (
            encode_vi(1) + encode_vi(1) + encode_vi(3)
            + encode_vi(6) + encode_vi(0) + encode_str('minecraft:planks')
            + encode_vi(4) + encode_vi(10)
            + encode_vi(0)
            + encode_vi(0) + encode_vi(0) + b'\x00\x00\x00'
        ).hex())
        p_ur = packet('minecraft:update_recipes', (
            encode_vi(1) + encode_str('minecraft:oak_planks') + encode_vi(1) + encode_vi(10)
            + encode_vi(0)
        ).hex())
        # 5. advancement via update_advancements (MC 26.3 unconditional 8B coords) + select_advancements_tab
        p_adv = packet('minecraft:update_advancements', (
            b'\x00' + encode_vi(1) + encode_str('minecraft:story/root')
            + b'\x00\x00' + encode_vi(0) + b'\x00' + b'\x00' * 8
            + encode_vi(0) + encode_vi(0) + b'\x01'
        ).hex())
        p_adv_tab = packet('minecraft:select_advancements_tab', (
            b'\x01' + encode_str('minecraft:story/mine_stone')
        ).hex())
        # 6. command via Brigadier commands graph (root -> literal 'give' -> integer arg)
        p_cmd = packet('minecraft:commands', (
            encode_vi(3)
            + b'\x00' + encode_vi(1) + encode_vi(1)
            + b'\x01' + encode_vi(1) + encode_vi(2) + encode_str('give')
            + b'\x02' + encode_vi(0) + encode_str('amount') + encode_vi(3) + b'\x00'
            + encode_vi(0)
        ).hex())
        # 7. biome via chunks_biomes (plains=0) + level_chunk_with_light (taiga=1)
        p_cb = packet('minecraft:chunks_biomes', (
            encode_vi(1) + b'\x00' * 8 + encode_vi(2) + b'\x00' + encode_vi(0)
        ).hex())
        sec_bytes = b'\x00' * 4 + b'\x00' + encode_vi(1) + b'\x00' + encode_vi(1)
        p_chunk = packet('minecraft:level_chunk_with_light', (
            b'\x00' * 8 + encode_vi(0) + encode_vi(len(sec_bytes)) + sec_bytes
        ).hex())
        # 8. loot_table via block_entity_data Network NBT (with and without LootTable key)
        p_be = packet('minecraft:block_entity_data', (
            b'\x00' * 8 + encode_vi(0)
            + encode_nbt_compound_str('LootTable', 'minecraft:chests/simple_dungeon')
        ).hex())
        p_be_empty = packet('minecraft:block_entity_data', (
            b'\x00' * 8 + encode_vi(0)
            + encode_nbt_compound_str('CustomName', 'plain chest')
        ).hex())
        # 9. structure via system_chat Network NBT
        p_chat = packet('minecraft:system_chat', (
            encode_nbt_compound_str('text', 'Located minecraft:village_plains') + b'\x00'
        ).hex())
        # 10. particle via MC 26.3 level_particles (53B layout, ptype at offset 0)
        p_part = packet('minecraft:level_particles', (
            encode_vi(3) + b'\x00' * 50 + encode_vi(1) + encode_vi(0)
        ).hex())

        all_pkts = [p_slot, p_inv, p_cur, p_rba, p_ur, p_adv, p_adv_tab,
                    p_cmd, p_cb, p_chunk, p_be, p_be_empty, p_chat, p_part]

        def scripted_side(eid, raw_pkts):
            return {'ok': True, 'snapshot': {
                'protocol': 777, 'logged_in': True, 'complete': True,
                'player_eid': eid, 'raw_packets': copy.deepcopy(raw_pkts),
            }}

        sc_entry = entry('all_10_decoders', scripted_side(1, all_pkts),
                         scripted_side(99, all_pkts), driver='scripted')
        sc_entry['diffs'] = []
        result = self.run_report([self.save('decoders_10', report(A, [sc_entry]))])
        self.assertFalse(result['rejected'])
        self.assertEqual(set(result['details']['item']['observed_on_both']),
                         {'minecraft:diamond_sword', 'minecraft:potion', 'minecraft:enchanted_book'})
        self.assertEqual(set(result['details']['potion']['observed_on_both']),
                         {'minecraft:swiftness'})
        self.assertEqual(set(result['details']['enchantment']['observed_on_both']),
                         {'minecraft:sharpness', 'minecraft:unbreaking'})
        self.assertEqual(set(result['details']['recipe']['observed_on_both']),
                         {'minecraft:diamond_sword', 'minecraft:oak_planks'})
        self.assertEqual(set(result['details']['loot_table']['observed_on_both']),
                         {'minecraft:chests/simple_dungeon'})
        self.assertEqual(set(result['details']['advancement']['observed_on_both']),
                         {'minecraft:story/root', 'minecraft:story/mine_stone'})
        self.assertEqual(set(result['details']['command']['observed_on_both']),
                         {'give'})
        self.assertEqual(set(result['details']['biome']['observed_on_both']),
                         {'minecraft:plains', 'minecraft:taiga'})
        self.assertEqual(set(result['details']['structure']['observed_on_both']),
                         {'minecraft:village_plains'})
        self.assertEqual(set(result['details']['particle']['observed_on_both']),
                         {'minecraft:flame'})

        malformed_packets = (
            ('particles_short', 'level_particles', encode_vi(3) + b'\x00' * 40),
            ('particles_before_fixed_fields_end', 'level_particles', b'\x00' * 46),
            ('particles_multibyte_type_truncated', 'level_particles', encode_vi(128) + b'\x00' * 51),
            ('slot_truncated', 'container_set_slot', b'\x00' * 3),
            ('recipe_book_bad_trailer', 'recipe_book_add', encode_vi(0) + b'\x02'),
            ('recipes_negative_count', 'update_recipes', encode_vi(-1)),
            ('advancements_truncated', 'update_advancements', b'\x01\x00'),
            ('advancements_tab_trailing_byte', 'select_advancements_tab', b'\x00\x00'),
            ('commands_bad_root', 'commands', encode_vi(1) + b'\x00\x00' + encode_vi(5)),
            ('biomes_truncated', 'chunks_biomes', encode_vi(1) + b'\x00' * 4),
            ('chunk_light_truncated', 'level_chunk_with_light', b'\x00' * 8),
            ('block_entity_trailing_byte', 'block_entity_data', bytes.fromhex(p_be['payload']) + b'\xff'),
            ('chat_missing_overlay', 'system_chat', bytes.fromhex(p_chat['payload'])[:-1]),
        )
        for name, packet_name, payload in malformed_packets:
            with self.subTest(name=name):
                bad_packet = packet(f'minecraft:{packet_name}', payload.hex())
                bad_entry = entry(name, scripted_side(1, [bad_packet]),
                                  scripted_side(99, [bad_packet]), driver='scripted')
                bad_entry['diffs'] = []
                bad_result = self.run_report([self.save(name, report(A, [bad_entry]))])
                self.assertEqual(len(bad_result['rejected']), 1)
                self.assertFalse(bad_result['executions'])

    def test_registered_sound_payload(self):
        raw = '0107' + '00' * 28
        c = capture(1, [packet(SOUND, raw)])
        self.assertIn(('sound', SOUNDS[0]), observations(c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS))
        c['windows'][0]['victim'][0]['payload'] = raw[:-2]
        with self.assertRaises(ValueError):
            observations(c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS)

    def test_direct_sound_payload(self):
        def _direct_sound(name, *, fixed_range=None, category=0, tail=b'\x00' * 28):
            nb = name.encode('utf-8')
            buf = bytearray([0, len(nb)]) + bytearray(nb)
            if fixed_range is None:
                buf.append(0)
            else:
                buf.append(1)
                buf.extend(fixed_range)
            buf.append(category)
            buf.extend(tail)
            return buf.hex()

        # Valid holder==0 direct sound without fixed_range
        raw_no_range = _direct_sound(SOUNDS[0])
        c = capture(1, [packet(SOUND, raw_no_range)])
        self.assertIn(('sound', SOUNDS[0]), observations(c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS))

        # Paired runtime_report credits direct holder==0 sound
        ent = entry('direct_sound', capture(1, [packet(SOUND, raw_no_range)]),
                    capture(9, [packet(SOUND, raw_no_range)]))
        res = self.run_report([self.save('direct_sound', report(A, [ent]))])
        self.assertFalse(res['rejected'])
        self.assertIn(SOUNDS[0], res['details']['sound']['observed_on_both'])

        # Valid holder==0 direct sound with 4-byte fixed_range
        raw_with_range = _direct_sound(SOUNDS[0], fixed_range=b'\x41\x80\x00\x00')
        c_range = capture(1, [packet(SOUND, raw_with_range)])
        self.assertIn(('sound', SOUNDS[0]), observations(c_range, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS))

        # Valid wire format for unregistered custom sound name must not credit sound registry
        raw_unknown = _direct_sound('minecraft:unregistered_custom_sound')
        c_unk = capture(1, [packet(SOUND, raw_unknown)])
        obs_unk = observations(c_unk, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS)
        self.assertNotIn(('sound', 'minecraft:unregistered_custom_sound'), obs_unk)
        self.assertIn(('packet', 'play/clientbound/' + SOUND), obs_unk)

        # Fail-closed malformed direct sound payloads
        nb = SOUNDS[0].encode('utf-8')
        malformed_cases = [
            # Missing fixed_range flag byte
            (bytes([0, len(nb)]) + nb).hex(),
            # Invalid fixed_range flag value (not 0 or 1)
            (bytes([0, len(nb)]) + nb + b'\x02\x00' + b'\x00' * 28).hex(),
            # Truncated fixed_range float (has_range=1, only 2 bytes remaining)
            (bytes([0, len(nb)]) + nb + b'\x01\x00\x00').hex(),
            # Truncated tail (< 28 bytes after category)
            _direct_sound(SOUNDS[0], tail=b'\x00' * 27),
            # Trailing extra byte (> 28 bytes after category)
            _direct_sound(SOUNDS[0], tail=b'\x00' * 29),
            # Truncated tail with fixed_range=1
            _direct_sound(SOUNDS[0], fixed_range=b'\x41\x80\x00\x00', tail=b'\x00' * 27),
        ]
        for bad_hex in malformed_cases:
            bad_c = capture(1, [packet(SOUND, bad_hex)])
            with self.assertRaises(ValueError):
                observations(bad_c, PACKETS, DAMAGE_TYPES, SOUNDS, EFFECTS)


if __name__ == '__main__':
    unittest.main()
