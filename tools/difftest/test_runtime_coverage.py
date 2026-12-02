"""Offline tests for build-scoped paired runtime registry observations."""
import copy
import json
from pathlib import Path
import struct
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


def _vi(value):
    """Encode a non-negative Java VarInt."""
    out = bytearray()
    v = value & 0xFFFFFFFF
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def _vstr(text):
    raw = text.encode('utf-8')
    return _vi(len(raw)) + raw


def _nbt_string(text):
    raw = text.encode('utf-8')
    return b'\x08' + struct.pack('>H', len(raw)) + raw


def _nbt_compound(fields):
    out = bytearray(b'\x0a')
    for key, val in fields.items():
        kb = key.encode('utf-8')
        vb = val.encode('utf-8')
        out.append(8)
        out.extend(struct.pack('>H', len(kb)) + kb)
        out.extend(struct.pack('>H', len(vb)) + vb)
    out.append(0)
    return bytes(out)


def _slot_stack(iid, count=1, added=(), removed=()):
    if count == 0:
        return _vi(0)
    out = bytearray(_vi(count) + _vi(iid) + _vi(len(added)) + _vi(len(removed)))
    for cid, body in added:
        out.extend(_vi(cid) + body)
    for cid in removed:
        out.extend(_vi(cid))
    return bytes(out)


def _level_particles_26_3(ptype, count=1):
    """MC 26.3 ClientboundLevelParticlesPacket: particle VarInt at offset 0 + 52B trailing fields."""
    return (
        _vi(ptype)
        + b'\x00\x00'
        + struct.pack('>dddffffff', 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        + _vi(count)
        + _vi(0)
    )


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
        # MC 26.3 ClientboundLevelParticlesPacket: particle VarInt at offset 0 + 52B fixed/varint tail
        part = packet('minecraft:level_particles', _level_particles_26_3(3).hex())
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


    def _setup_ten_registries(self):
        regs = json.loads((self.root / 'registries.json').read_text(encoding='utf-8'))
        regs['minecraft:item'] = {'entries': {
            'minecraft:diamond_sword': {'protocol_id': 10},
            'minecraft:apple': {'protocol_id': 11},
            'minecraft:stick': {'protocol_id': 12},
            'minecraft:iron_ingot': {'protocol_id': 13},
            'minecraft:stone': {'protocol_id': 14},
            'minecraft:oak_planks': {'protocol_id': 15},
            'minecraft:potion': {'protocol_id': 16},
            'minecraft:enchanted_book': {'protocol_id': 17},
            'minecraft:shield': {'protocol_id': 18},
            'minecraft:bread': {'protocol_id': 19},
        }}
        regs['minecraft:potion'] = {'entries': {
            'minecraft:swiftness': {'protocol_id': 2},
            'minecraft:healing': {'protocol_id': 4},
        }}
        regs['minecraft:particle_type'] = {'entries': {
            'minecraft:flame': {'protocol_id': 3},
            'minecraft:heart': {'protocol_id': 7},
        }}
        regs['minecraft:data_component_type'] = {'entries': {
            'minecraft:enchantments': {'protocol_id': 13},
            'minecraft:stored_enchantments': {'protocol_id': 45},
            'minecraft:potion_contents': {'protocol_id': 53},
        }}
        (self.root / 'registries.json').write_text(json.dumps(regs), encoding='utf-8')
        (self.root / 'commands.json').write_text(json.dumps({
            'type': 'root',
            'children': {'gamemode': {'type': 'literal'}, 'seed': {'type': 'literal'}},
        }), encoding='utf-8')

        for rel in (
            ('recipe', 'oak_planks.json'),
            ('recipe', 'iron_ingot.json'),
            ('recipe', 'stone.json'),
            ('recipe', 'bread.json'),
            ('loot_table', 'chests/simple_dungeon.json'),
            ('loot_table', 'blocks/stone.json'),
            ('advancement', 'story/root.json'),
            ('advancement', 'story/mine_stone.json'),
            ('advancement', 'nether/root.json'),
            ('worldgen', 'biome/plains.json'),
            ('worldgen', 'biome/forest.json'),
            ('worldgen', 'biome/taiga.json'),
            ('worldgen', 'biome/desert.json'),
            ('worldgen', 'structure/village_plains.json'),
            ('enchantment', 'sharpness.json'),
            ('enchantment', 'unbreaking.json'),
            ('enchantment', 'mending.json'),
        ):
            target = self.data.joinpath(*rel)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text('{}', encoding='utf-8')

        extra_packets = {
            'play/clientbound/minecraft:container_set_slot',
            'play/clientbound/minecraft:set_player_inventory',
            'play/clientbound/minecraft:set_cursor_item',
            'play/clientbound/minecraft:container_set_content',
            'play/clientbound/minecraft:set_equipment',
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
        universe_updates = {
            'packet': sorted(PACKETS | extra_packets),
            'item': [
                'minecraft:diamond_sword', 'minecraft:apple', 'minecraft:stick',
                'minecraft:iron_ingot', 'minecraft:stone', 'minecraft:oak_planks',
                'minecraft:potion', 'minecraft:enchanted_book', 'minecraft:shield',
                'minecraft:bread',
            ],
            'recipe': [
                'minecraft:oak_planks', 'minecraft:iron_ingot',
                'minecraft:stone', 'minecraft:bread',
            ],
            'loot_table': ['minecraft:chests/simple_dungeon', 'minecraft:blocks/stone'],
            'advancement': [
                'minecraft:story/root', 'minecraft:story/mine_stone', 'minecraft:nether/root',
            ],
            'command': ['gamemode', 'seed'],
            'biome': [
                'minecraft:plains', 'minecraft:forest', 'minecraft:taiga', 'minecraft:desert',
            ],
            'potion': ['minecraft:swiftness', 'minecraft:healing'],
            'enchantment': ['minecraft:sharpness', 'minecraft:unbreaking', 'minecraft:mending'],
            'particle': ['minecraft:flame', 'minecraft:heart'],
            'structure': ['minecraft:village_plains'],
        }
        for reg, items in universe_updates.items():
            self.inventory['details'][reg] = {'covered': [], 'uncovered': items}

    def _scripted_side(self, eid, raw_pkts, complete=True):
        return {'ok': True, 'snapshot': {
            'protocol': 777, 'logged_in': True, 'complete': complete,
            'player_eid': eid, 'raw_packets': copy.deepcopy(raw_pkts),
        }}

    def test_ten_registry_decoders_paired_coverage(self):
        self._setup_ten_registries()

        # Enchantment data_ids sorted alphabetically: 0=mending, 1=sharpness, 2=unbreaking
        # Biome data_ids sorted alphabetically: 0=desert, 1=forest, 2=plains, 3=taiga
        ench_body = _vi(1) + _vi(1) + _vi(5)  # 1 entry: sharpness V
        stored_ench_body = _vi(1) + _vi(2) + _vi(3)  # 1 entry: unbreaking III
        pot_body = b'\x01' + _vi(2) + b'\x00' + _vi(0) + b'\x00'  # swiftness, no color/effects/name

        p_set_slot = packet('minecraft:container_set_slot', (
            _vi(0) + _vi(1) + struct.pack('>h', 0)
            + _slot_stack(10, 1, added=[(13, ench_body)])
        ).hex())
        p_player_inv = packet('minecraft:set_player_inventory', (
            _vi(1) + _slot_stack(16, 1, added=[(53, pot_body)])
        ).hex())
        p_cursor = packet('minecraft:set_cursor_item', (
            _slot_stack(17, 1, added=[(45, stored_ench_body)])
        ).hex())
        p_content = packet('minecraft:container_set_content', (
            _vi(0) + _vi(2) + _vi(2)
            + _slot_stack(0, 0)
            + _slot_stack(11, 3)
            + _slot_stack(12, 1)
        ).hex())
        p_equip = packet('minecraft:set_equipment', (
            _vi(1)
            + bytes([0x80 | 0]) + _slot_stack(18, 1)
            + bytes([1]) + _slot_stack(19, 2)
        ).hex())

        # recipe_book_add: shapeless (oak_planks) + furnace (iron_ingot)
        r_shapeless = (
            _vi(1) + _vi(0)  # display_id=1, crafting_shapeless
            + _vi(1) + _vi(4) + _vi(12)  # 1 ingredient: item stick
            + _vi(5) + _vi(15) + _vi(4) + _vi(0) + _vi(0)  # result: item_stack oak_planks x4
            + _vi(4) + _vi(15)  # station
            + _vi(0) + _vi(0) + b'\x00' + b'\x00'  # group, cat, has_req=0, flags
        )
        r_furnace = (
            _vi(2) + _vi(2)  # display_id=2, furnace
            + _vi(4) + _vi(13)  # ingredient
            + _vi(1)  # any_fuel
            + _vi(4) + _vi(13)  # result: iron_ingot
            + _vi(4) + _vi(14)  # station
            + _vi(200) + struct.pack('>f', 0.35)  # duration, exp
            + _vi(0) + _vi(0) + b'\x01' + _vi(1) + _vi(0) + _vstr('minecraft:smeltable') + b'\x00'
        )
        p_recipe_book = packet('minecraft:recipe_book_add', (
            _vi(2) + r_shapeless + r_furnace + b'\x01'
        ).hex())

        # update_recipes: property set + stonecutter display (stone)
        p_update_recipes = packet('minecraft:update_recipes', (
            _vi(1) + _vstr('minecraft:bread') + _vi(1) + _vi(19)
            + _vi(1) + _vi(2) + _vi(14) + _vi(4) + _vi(14)
        ).hex())

        # update_advancements: added story/root (with display + icon apple) + progress story/mine_stone
        adv_added = (
            _vstr('minecraft:story/root')
            + b'\x00'  # has_parent=0
            + b'\x01'  # has_display=1
            + _nbt_string('Story') + _nbt_string('Root')
            + _vi(11) + _vi(1) + _vi(0) + _vi(0)  # icon ItemStackTemplate
            + _vi(0) + struct.pack('>i', 1) + _vstr('minecraft:gui/advancements/backgrounds/stone')
            + _vi(1) + _vi(1) + _vstr('req_0')
            + b'\x00'  # telemetry
            + struct.pack('>ff', 0.0, 0.0)  # coords
        )
        adv_prog = (
            _vstr('minecraft:story/mine_stone')
            + _vi(1) + _vstr('get_stone') + b'\x01' + struct.pack('>q', 1700000000)
        )
        p_adv = packet('minecraft:update_advancements', (
            b'\x01' + _vi(1) + adv_added + _vi(0) + _vi(1) + adv_prog + b'\x01'
        ).hex())
        p_adv_tab = packet('minecraft:select_advancements_tab', (
            b'\x01' + _vstr('minecraft:nether/root')
        ).hex())

        # commands: root(0) -> literal gamemode(1) -> arg mode(2, brigadier:string), literal seed(3)
        n0 = bytes([0]) + _vi(2) + _vi(1) + _vi(3)
        n1 = bytes([1]) + _vi(1) + _vi(2) + _vstr('gamemode')
        n2 = bytes([2 | 0x04]) + _vi(0) + _vstr('mode') + _vi(5) + _vi(0)
        n3 = bytes([1 | 0x04]) + _vi(0) + _vstr('seed')
        p_commands = packet('minecraft:commands', (_vi(4) + n0 + n1 + n2 + n3 + _vi(0)).hex())

        # chunks_biomes: single-valued (1=forest) + indirect palette (2=plains)
        biomes_sec = (
            bytes([0]) + _vi(1)  # single-valued: forest
            + bytes([1]) + _vi(1) + _vi(2) + b'\x00' * 8  # indirect: plains
        )
        p_chunks_biomes = packet('minecraft:chunks_biomes', (
            _vi(1) + b'\x00' * 8 + _vi(len(biomes_sec)) + biomes_sec
        ).hex())

        # level_chunk_with_light: 1 section with biome 3=taiga
        chunk_sec = b'\x00' * 4 + bytes([0]) + _vi(0) + bytes([0]) + _vi(3)
        p_chunk_light = packet('minecraft:level_chunk_with_light', (
            b'\x00' * 8 + _vi(0) + _vi(len(chunk_sec)) + chunk_sec
        ).hex())

        # block_entity_data: LootTable tag
        p_be = packet('minecraft:block_entity_data', (
            b'\x00' * 8 + _vi(2) + _nbt_compound({'LootTable': 'minecraft:chests/simple_dungeon'})
        ).hex())

        # system_chat: structure, biome translate, potion translate, enchantment translate, loot_table
        p_chat_struct = packet('minecraft:system_chat', (
            _nbt_compound({'text': 'Located minecraft:village_plains and minecraft:blocks/stone'}) + b'\x00'
        ).hex())
        p_chat_biome = packet('minecraft:system_chat', (
            _nbt_compound({'translate': 'biome.minecraft.desert'}) + b'\x00'
        ).hex())
        p_chat_potion = packet('minecraft:system_chat', (
            _nbt_compound({'translate': 'item.minecraft.splash_potion.effect.healing'}) + b'\x00'
        ).hex())
        p_chat_ench = packet('minecraft:system_chat', (
            _nbt_compound({'translate': 'enchantment.minecraft.mending'}) + b'\x00'
        ).hex())

        # level_particles: MC 26.3 layout (offset-0 VarInt)
        p_part = packet('minecraft:level_particles', _level_particles_26_3(7).hex())

        pkts = [
            p_set_slot, p_player_inv, p_cursor, p_content, p_equip,
            p_recipe_book, p_update_recipes, p_adv, p_adv_tab, p_commands,
            p_chunks_biomes, p_chunk_light, p_be,
            p_chat_struct, p_chat_biome, p_chat_potion, p_chat_ench, p_part,
        ]
        sc = entry('ten_registries', self._scripted_side(1, pkts),
                   self._scripted_side(42, pkts), driver='scripted')
        sc['diffs'] = []
        result = self.run_report([self.save('ten_regs', report(A, [sc]))])
        self.assertFalse(result['rejected'])
        self.assertEqual(len(result['executions']), 1)

        expected = {
            'item': {
                'minecraft:diamond_sword', 'minecraft:apple', 'minecraft:stick',
                'minecraft:iron_ingot', 'minecraft:stone', 'minecraft:oak_planks',
                'minecraft:potion', 'minecraft:enchanted_book', 'minecraft:shield',
                'minecraft:bread',
            },
            'recipe': {
                'minecraft:oak_planks', 'minecraft:iron_ingot',
                'minecraft:stone', 'minecraft:bread',
            },
            'loot_table': {'minecraft:chests/simple_dungeon', 'minecraft:blocks/stone'},
            'advancement': {
                'minecraft:story/root', 'minecraft:story/mine_stone', 'minecraft:nether/root',
            },
            'command': {'gamemode', 'seed'},
            'biome': {
                'minecraft:plains', 'minecraft:forest', 'minecraft:taiga', 'minecraft:desert',
            },
            'potion': {'minecraft:swiftness', 'minecraft:healing'},
            'enchantment': {'minecraft:sharpness', 'minecraft:unbreaking', 'minecraft:mending'},
            'particle': {'minecraft:heart'},
            'structure': {'minecraft:village_plains'},
        }
        for reg, want in expected.items():
            self.assertEqual(set(result['details'][reg]['observed_on_both']), want, reg)

    def test_ten_registry_decoders_fail_closed(self):
        self._setup_ten_registries()
        bad_packets = [
            ('level_particles_short', packet('minecraft:level_particles', (b'\x00' * 46).hex())),
            ('level_particles_2b_trunc', packet('minecraft:level_particles', (_vi(128) + b'\x00' * 51).hex())),
            ('container_set_slot_trunc', packet('minecraft:container_set_slot', b'\x00\x00\x00'.hex())),
            ('recipe_book_add_bad_trailer', packet('minecraft:recipe_book_add', (_vi(0) + b'\x02').hex())),
            ('update_recipes_neg_count', packet('minecraft:update_recipes', _vi(0xFFFFFFFF).hex())),
            ('update_advancements_short', packet('minecraft:update_advancements', b'\x01\x00'.hex())),
            ('select_adv_tab_trailing', packet('minecraft:select_advancements_tab', b'\x00\x00'.hex())),
            ('commands_bad_root', packet('minecraft:commands', (_vi(1) + bytes([0, 0]) + _vi(5)).hex())),
            ('chunks_biomes_trunc', packet('minecraft:chunks_biomes', (_vi(1) + b'\x00' * 4).hex())),
            ('chunk_light_short', packet('minecraft:level_chunk_with_light', (b'\x00' * 8).hex())),
            ('block_entity_trailing', packet('minecraft:block_entity_data', (
                b'\x00' * 8 + _vi(2) + _nbt_compound({'LootTable': 'minecraft:blocks/stone'}) + b'\xff'
            ).hex())),
            ('system_chat_missing_overlay', packet('minecraft:system_chat', _nbt_string('hello').hex())),
        ]
        entries = []
        for name, pkt in bad_packets:
            e = entry(name, self._scripted_side(1, [pkt]), self._scripted_side(2, [pkt]), driver='scripted')
            e['diffs'] = []
            entries.append(e)
        result = self.run_report([self.save('ten_regs_bad', report(A, entries))])
        self.assertEqual(len(result['rejected']), len(bad_packets))
        self.assertFalse(result['executions'])

if __name__ == '__main__':
    unittest.main()
