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
RESLOC_RE = re.compile(r'minecraft:[a-z0-9_./-]+')

# MC 26.3 Brigadier command argument parser IDs with trailing wire properties
# (verified against .cache/mc-26.3/generated/reports/registries.json).
_BRIGADIER_MIN_MAX_4B = frozenset({1, 3})   # brigadier:float, brigadier:integer
_BRIGADIER_MIN_MAX_8B = frozenset({2, 4})   # brigadier:double, brigadier:long
_BRIGADIER_VARINT_PROP = frozenset({5})     # brigadier:string
_BRIGADIER_BYTE_PROP = frozenset({6, 31})   # minecraft:entity, minecraft:score_holder
_BRIGADIER_INT_PROP = frozenset({43})       # minecraft:time
_BRIGADIER_STR_PROP = frozenset({44, 45, 46, 47, 48})  # resource* parsers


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


def vlong(raw, off=0):
    """Bounded unsigned 64-bit Java VarLong; reject truncation and overflow."""
    value = 0
    for i in range(10):
        if off >= len(raw):
            raise ValueError('truncated VarLong')
        byte = raw[off]
        off += 1
        if i == 9 and byte > 1:
            raise ValueError('overflowing VarLong')
        value |= (byte & 127) << (7 * i)
        if not byte & 128:
            return value, off
    raise ValueError('overflowing VarLong')


def vstr(raw, off=0, max_len=32767):
    """Bounded UTF-8 Java VarInt-prefixed string."""
    n, off = vi(raw, off)
    if n < 0 or n > max_len or off + n > len(raw):
        raise ValueError('truncated or invalid string')
    return raw[off:off + n].decode('utf-8', 'strict'), off + n


def _decode_nbt_payload(raw, off, tag_type, strings, kv_strings, key_name=None, depth=0):
    if depth > 32:
        raise ValueError('NBT nesting too deep')
    if tag_type == 0:
        return off
    if tag_type == 1:
        if off + 1 > len(raw):
            raise ValueError('truncated NBT byte')
        return off + 1
    if tag_type == 2:
        if off + 2 > len(raw):
            raise ValueError('truncated NBT short')
        return off + 2
    if tag_type in (3, 5):
        if off + 4 > len(raw):
            raise ValueError('truncated NBT int/float')
        return off + 4
    if tag_type in (4, 6):
        if off + 8 > len(raw):
            raise ValueError('truncated NBT long/double')
        return off + 8
    if tag_type == 7:
        if off + 4 > len(raw):
            raise ValueError('truncated NBT byte array length')
        n = struct.unpack_from('>i', raw, off)[0]
        off += 4
        if n < 0 or off + n > len(raw):
            raise ValueError('truncated NBT byte array')
        return off + n
    if tag_type == 8:
        if off + 2 > len(raw):
            raise ValueError('truncated NBT string length')
        n = struct.unpack_from('>H', raw, off)[0]
        off += 2
        if off + n > len(raw):
            raise ValueError('truncated NBT string')
        s = raw[off:off + n].decode('utf-8', 'replace')
        strings.append(s)
        if key_name is not None:
            kv_strings.setdefault(key_name, []).append(s)
        return off + n
    if tag_type == 9:
        if off + 5 > len(raw):
            raise ValueError('truncated NBT list header')
        elem_type = raw[off]
        n = struct.unpack_from('>i', raw, off + 1)[0]
        off += 5
        if n < 0 or n > 65536:
            raise ValueError('invalid NBT list length')
        for _ in range(n):
            off = _decode_nbt_payload(raw, off, elem_type, strings, kv_strings, None, depth + 1)
        return off
    if tag_type == 10:
        while True:
            if off >= len(raw):
                raise ValueError('truncated NBT compound')
            ctype = raw[off]
            off += 1
            if ctype == 0:
                return off
            if off + 2 > len(raw):
                raise ValueError('truncated NBT compound key length')
            klen = struct.unpack_from('>H', raw, off)[0]
            off += 2
            if off + klen > len(raw):
                raise ValueError('truncated NBT compound key')
            kname = raw[off:off + klen].decode('utf-8', 'replace')
            off += klen
            off = _decode_nbt_payload(raw, off, ctype, strings, kv_strings, kname, depth + 1)
    if tag_type == 11:
        if off + 4 > len(raw):
            raise ValueError('truncated NBT int array length')
        n = struct.unpack_from('>i', raw, off)[0]
        off += 4
        if n < 0 or off + n * 4 > len(raw):
            raise ValueError('truncated NBT int array')
        return off + n * 4
    if tag_type == 12:
        if off + 4 > len(raw):
            raise ValueError('truncated NBT long array length')
        n = struct.unpack_from('>i', raw, off)[0]
        off += 4
        if n < 0 or off + n * 8 > len(raw):
            raise ValueError('truncated NBT long array')
        return off + n * 8
    raise ValueError(f'unknown NBT tag type {tag_type}')


def _decode_network_nbt_strings(raw, off=0):
    """Decode unnamed MC 1.20.2+/26.3 Network NBT tag and collect strings."""
    if off >= len(raw):
        raise ValueError('truncated Network NBT')
    tag_type = raw[off]
    off += 1
    strings = []
    kv_strings = {}
    end_off = _decode_nbt_payload(raw, off, tag_type, strings, kv_strings, None, 0)
    return strings, end_off, kv_strings


def _decode_paletted_container_ids(raw, off, entry_count, max_indirect_bits, direct_bits_fallback):
    """Decode MC 26.3 PalettedContainer returning unique registry IDs and new offset."""
    if off >= len(raw):
        raise ValueError('truncated PalettedContainer bpe')
    bpe = raw[off]
    off += 1
    if bpe == 0:
        val, off = vi(raw, off)
        return {val}, off
    palette = None
    if bpe <= max_indirect_bits:
        pal_len, off = vi(raw, off)
        if pal_len < 0 or pal_len > entry_count:
            raise ValueError('invalid PalettedContainer palette length')
        palette = []
        for _ in range(pal_len):
            v, off = vi(raw, off)
            palette.append(v)
    else:
        bpe = max(bpe, direct_bits_fallback)
    if bpe > 64:
        raise ValueError('invalid PalettedContainer bpe')
    per_long = 64 // bpe
    num_longs = (entry_count + per_long - 1) // per_long
    need = num_longs * 8
    if off + need > len(raw):
        raise ValueError('truncated PalettedContainer longs')
    if palette is not None:
        return set(palette), off + need
    longs = struct.unpack_from(f'>{num_longs}Q', raw, off)
    mask = (1 << bpe) - 1
    ids_seen = set()
    idx = 0
    for lv in longs:
        for j in range(per_long):
            if idx >= entry_count:
                break
            ids_seen.add((lv >> (j * bpe)) & mask)
            idx += 1
    return ids_seen, off + need


def _decode_component_patch(raw, off, enchantments, potions, comp_ids, found):
    """Decode MC 26.3 DataComponentPatch; returns (new_off, fully_parsed)."""
    added_count, off = vi(raw, off)
    removed_count, off = vi(raw, off)
    if added_count < 0 or removed_count < 0 or added_count > 128 or removed_count > 128:
        raise ValueError('invalid DataComponentPatch counts')
    cid_map = comp_ids or {}
    ench_cids = {
        cid_map.get('minecraft:enchantments', 13),
        cid_map.get('minecraft:stored_enchantments', 45),
    }
    potion_cid = cid_map.get('minecraft:potion_contents', 53)
    empty_cids = {
        cid_map.get('minecraft:unbreakable', 4),
        cid_map.get('minecraft:creative_slot_lock', 20),
        cid_map.get('minecraft:intangible_projectile', 22),
        cid_map.get('minecraft:glider', 34),
    }
    varint_cids = {
        cid_map.get('minecraft:max_stack_size', 1),
        cid_map.get('minecraft:max_damage', 2),
        cid_map.get('minecraft:damage', 3),
        cid_map.get('minecraft:rarity', 12),
        cid_map.get('minecraft:repair_cost', 19),
        cid_map.get('minecraft:enchantable', 31),
        cid_map.get('minecraft:map_id', 48),
        cid_map.get('minecraft:ominous_bottle_amplifier', 65),
    }
    bool_cids = {
        cid_map.get('minecraft:enchantment_glint_override', 21),
    }
    float_cids = {
        cid_map.get('minecraft:minimum_attack_charge', 7),
        cid_map.get('minecraft:potion_duration_scale', 54),
    }
    int_cids = {
        cid_map.get('minecraft:dyed_color', 47),
    }
    str_cids = {
        cid_map.get('minecraft:item_model', 10),
        cid_map.get('minecraft:tooltip_style', 35),
    }
    nbt_cids = {
        cid_map.get('minecraft:custom_data', 0),
        cid_map.get('minecraft:custom_name', 6),
        cid_map.get('minecraft:item_name', 9),
    }
    for _ in range(added_count):
        cid, off = vi(raw, off)
        if cid in ench_cids:
            ecnt, off = vi(raw, off)
            if ecnt < 0 or ecnt > 64:
                raise ValueError('invalid enchantment component count')
            for _ in range(ecnt):
                eid, off = vi(raw, off)
                _lvl, off = vi(raw, off)
                if enchantments and 0 <= eid < len(enchantments):
                    found.add(('enchantment', enchantments[eid]))
        elif cid == potion_cid:
            if off >= len(raw):
                raise ValueError('truncated potion_contents')
            has_pot = raw[off]
            off += 1
            if has_pot not in (0, 1):
                raise ValueError('invalid potion_contents flag')
            if has_pot:
                pid, off = vi(raw, off)
                if potions and pid in potions:
                    found.add(('potion', potions[pid]))
            if off >= len(raw):
                return off, False
            has_color = raw[off]
            off += 1
            if has_color not in (0, 1):
                raise ValueError('invalid potion_contents color flag')
            if has_color:
                if off + 4 > len(raw):
                    raise ValueError('truncated potion_contents color')
                off += 4
            eff_cnt, off = vi(raw, off)
            if eff_cnt < 0 or eff_cnt > 64:
                raise ValueError('invalid potion_contents effects count')
            if eff_cnt > 0:
                return off, False
            if off >= len(raw):
                return off, False
            has_name = raw[off]
            off += 1
            if has_name not in (0, 1):
                raise ValueError('invalid potion_contents name flag')
            if has_name:
                _, off = vstr(raw, off)
        elif cid in empty_cids:
            pass
        elif cid in varint_cids:
            _, off = vi(raw, off)
        elif cid in bool_cids:
            if off >= len(raw):
                raise ValueError('truncated bool component')
            off += 1
        elif cid in float_cids or cid in int_cids:
            if off + 4 > len(raw):
                raise ValueError('truncated 4-byte component')
            off += 4
        elif cid in str_cids:
            _, off = vstr(raw, off)
        elif cid in nbt_cids:
            _, off, _ = _decode_network_nbt_strings(raw, off)
        else:
            return off, False
    for _ in range(removed_count):
        _, off = vi(raw, off)
    return off, True


def _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found):
    """Decode MC 26.3 Slot/ItemStack; returns (new_off, fully_parsed)."""
    count, off = vi(raw, off)
    if count < 0:
        raise ValueError('negative ItemStack count')
    if count == 0:
        return off, True
    iid, off = vi(raw, off)
    if items and iid in items:
        found.add(('item', items[iid]))
    return _decode_component_patch(raw, off, enchantments, potions, comp_ids, found)


def _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth=0):
    """Decode MC 26.3 SlotDisplay; returns (new_off, item_ids, fully_parsed)."""
    if depth > 16:
        raise ValueError('SlotDisplay nesting too deep')
    dtype, off = vi(raw, off)
    if dtype in (0, 1):  # empty, any_fuel
        return off, [], True
    if dtype == 2:  # with_any_potion
        return _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
    if dtype == 3:  # only_with_component
        off, iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
        if not ok:
            return off, iids, False
        _, off = vi(raw, off)
        return off, iids, True
    if dtype == 4:  # item
        iid, off = vi(raw, off)
        if items and iid in items:
            found.add(('item', items[iid]))
        return off, [iid], True
    if dtype == 5:  # item_stack (ItemStackTemplate: item_id, count, patch)
        iid, off = vi(raw, off)
        cnt, off = vi(raw, off)
        if cnt <= 0:
            raise ValueError('invalid ItemStackTemplate count')
        if items and iid in items:
            found.add(('item', items[iid]))
        off, ok = _decode_component_patch(raw, off, enchantments, potions, comp_ids, found)
        return off, [iid], ok
    if dtype == 6:  # tag (MC 26.3 HolderSet / TagKey)
        hs_len, off = vi(raw, off)
        if hs_len == 0:
            _, off = vstr(raw, off)
        elif hs_len > 0:
            for _ in range(hs_len - 1):
                _, off = vi(raw, off)
        else:
            raise ValueError('negative SlotDisplay tag HolderSet length')
        return off, [], True
    if dtype in (7, 9):  # dyed, with_remainder
        off, a_ids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
        if not ok:
            return off, a_ids, False
        off, b_ids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
        return off, a_ids + b_ids, ok
    if dtype == 8:  # smithing_trim (base, material, Holder<TrimPattern>)
        off, a_ids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
        if not ok:
            return off, a_ids, False
        off, b_ids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
        if not ok:
            return off, a_ids + b_ids, False
        pat_holder, off = vi(raw, off)
        if pat_holder < 0:
            raise ValueError('negative smithing_trim pattern holder')
        if pat_holder == 0:
            return off, a_ids + b_ids, False
        return off, a_ids + b_ids, True
    if dtype == 10:  # composite
        n, off = vi(raw, off)
        if n < 0 or n > 4096:
            raise ValueError('invalid composite SlotDisplay count')
        all_ids = []
        for _ in range(n):
            off, sub_ids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found, depth + 1)
            all_ids.extend(sub_ids)
            if not ok:
                return off, all_ids, False
        return off, all_ids, True
    return off, [], False


def _decode_recipe_book_add(raw, items, recipes, enchantments, potions, comp_ids, found):
    """Decode MC 26.3 ClientboundRecipeBookAddPacket."""
    count, off = vi(raw, 0)
    if count < 0 or count > 16384:
        raise ValueError('invalid recipe_book_add count')
    for _ in range(count):
        _display_id, off = vi(raw, off)
        rtype, off = vi(raw, off)
        result_iids = []
        ok = True
        if rtype == 0:  # crafting_shapeless
            ing_cnt, off = vi(raw, off)
            if ing_cnt < 0 or ing_cnt > 64:
                raise ValueError('invalid shapeless ingredients count')
            for _ in range(ing_cnt):
                off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
                if not ok:
                    return
            off, result_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
        elif rtype == 1:  # crafting_shaped
            _w, off = vi(raw, off)
            _h, off = vi(raw, off)
            ing_cnt, off = vi(raw, off)
            if ing_cnt < 0 or ing_cnt > 64:
                raise ValueError('invalid shaped ingredients count')
            for _ in range(ing_cnt):
                off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
                if not ok:
                    return
            off, result_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
        elif rtype == 2:  # furnace
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, result_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            _dur, off = vi(raw, off)
            if off + 4 > len(raw):
                raise ValueError('truncated furnace recipe experience')
            off += 4
        elif rtype == 3:  # stonecutter
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, result_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
        elif rtype == 4:  # smithing
            for _ in range(3):
                off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
                if not ok:
                    return
            off, result_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                return
            off, _, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
        else:
            return
        if recipes and items:
            for iid in result_iids:
                iname = items.get(iid)
                if iname and iname in recipes:
                    found.add(('recipe', iname))
        if not ok:
            return
        _group, off = vi(raw, off)  # OptionalInt
        _category, off = vi(raw, off)
        if off >= len(raw):
            raise ValueError('truncated recipe_book_add requirements flag')
        has_req = raw[off]
        off += 1
        if has_req not in (0, 1):
            raise ValueError('invalid recipe_book_add requirements flag')
        if has_req:
            req_cnt, off = vi(raw, off)
            if req_cnt < 0 or req_cnt > 64:
                raise ValueError('invalid recipe_book_add requirements count')
            for _ in range(req_cnt):
                hs_len, off = vi(raw, off)
                if hs_len == 0:
                    _, off = vstr(raw, off)  # tag key
                elif hs_len > 0:
                    for _ in range(hs_len - 1):
                        _, off = vi(raw, off)
                else:
                    raise ValueError('negative HolderSet length')
        if off >= len(raw):
            raise ValueError('truncated recipe_book_add entry flags')
        off += 1  # flags byte
    if off >= len(raw):
        raise ValueError('truncated recipe_book_add replace flag')
    if raw[off] not in (0, 1) or off + 1 != len(raw):
        raise ValueError('malformed recipe_book_add trailer')


def _decode_update_recipes(raw, items, recipes, enchantments, potions, comp_ids, found):
    """Decode MC 26.3 ClientboundUpdateRecipesPacket."""
    ps_count, off = vi(raw, 0)
    if ps_count < 0 or ps_count > 4096:
        raise ValueError('invalid update_recipes property set count')
    for _ in range(ps_count):
        ps_id, off = vstr(raw, off)
        if recipes and ps_id in recipes:
            found.add(('recipe', ps_id))
        icnt, off = vi(raw, off)
        if icnt < 0 or icnt > 8192:
            raise ValueError('invalid update_recipes property set items')
        for _ in range(icnt):
            iid, off = vi(raw, off)
            if items and iid in items:
                found.add(('item', items[iid]))
    sc_count, off = vi(raw, off)
    if sc_count < 0 or sc_count > 4096:
        raise ValueError('invalid update_recipes stonecutter count')
    for _ in range(sc_count):
        hs_len, off = vi(raw, off)
        if hs_len == 0:
            _, off = vstr(raw, off)
        elif hs_len > 0:
            for _ in range(hs_len - 1):
                _, off = vi(raw, off)
        else:
            raise ValueError('negative HolderSet length in update_recipes')
        off, res_iids, ok = _decode_slot_display(raw, off, items, enchantments, potions, comp_ids, found)
        if recipes and items:
            for iid in res_iids:
                iname = items.get(iid)
                if iname and iname in recipes:
                    found.add(('recipe', iname))
        if not ok:
            return


def _decode_update_advancements(raw, advancements, items, enchantments, potions, comp_ids, found):
    """Decode MC 26.3 ClientboundUpdateAdvancementsPacket."""
    if len(raw) < 4 or raw[0] not in (0, 1):
        raise ValueError('malformed update_advancements header')
    added_count, off = vi(raw, 1)
    if added_count < 0 or added_count > 16384:
        raise ValueError('invalid update_advancements added count')
    for _ in range(added_count):
        adv_id, off = vstr(raw, off)
        if advancements and adv_id in advancements:
            found.add(('advancement', adv_id))
        if off >= len(raw) or raw[off] not in (0, 1):
            raise ValueError('malformed advancement parent flag')
        has_parent = raw[off]
        off += 1
        if has_parent:
            _, off = vstr(raw, off)
        if off >= len(raw) or raw[off] not in (0, 1):
            raise ValueError('malformed advancement display flag')
        has_display = raw[off]
        off += 1
        if has_display:
            _, off, _ = _decode_network_nbt_strings(raw, off)  # title
            _, off, _ = _decode_network_nbt_strings(raw, off)  # description
            iid, off = vi(raw, off)
            cnt, off = vi(raw, off)
            if cnt <= 0:
                raise ValueError('invalid advancement icon count')
            if items and iid in items:
                found.add(('item', items[iid]))
            off, ok = _decode_component_patch(raw, off, enchantments, potions, comp_ids, found)
            if not ok:
                return
            _frame, off = vi(raw, off)
            if off + 4 > len(raw):
                raise ValueError('truncated advancement display flags')
            flags = struct.unpack_from('>i', raw, off)[0]
            off += 4
            if flags & 1:
                _, off = vstr(raw, off)  # background
        req_cnt, off = vi(raw, off)
        if req_cnt < 0 or req_cnt > 4096:
            raise ValueError('invalid advancement requirements count')
        for _ in range(req_cnt):
            or_cnt, off = vi(raw, off)
            if or_cnt < 0 or or_cnt > 4096:
                raise ValueError('invalid advancement requirement group')
            for _ in range(or_cnt):
                _, off = vstr(raw, off)
        if off >= len(raw) or raw[off] not in (0, 1):
            raise ValueError('malformed advancement telemetry flag')
        off += 1
        if off + 8 > len(raw):
            raise ValueError('truncated PositionedAdvancement coords')
        off += 8
    removed_count, off = vi(raw, off)
    if removed_count < 0 or removed_count > 16384:
        raise ValueError('invalid update_advancements removed count')
    for _ in range(removed_count):
        _, off = vstr(raw, off)
    progress_count, off = vi(raw, off)
    if progress_count < 0 or progress_count > 16384:
        raise ValueError('invalid update_advancements progress count')
    for _ in range(progress_count):
        adv_id, off = vstr(raw, off)
        if advancements and adv_id in advancements:
            found.add(('advancement', adv_id))
        crit_cnt, off = vi(raw, off)
        if crit_cnt < 0 or crit_cnt > 4096:
            raise ValueError('invalid advancement criteria count')
        for _ in range(crit_cnt):
            _, off = vstr(raw, off)
            if off >= len(raw) or raw[off] not in (0, 1):
                raise ValueError('malformed advancement criterion achieved flag')
            achieved = raw[off]
            off += 1
            if achieved:
                if off + 8 > len(raw):
                    raise ValueError('truncated advancement criterion timestamp')
                off += 8
    if off >= len(raw) or raw[off] not in (0, 1) or off + 1 != len(raw):
        raise ValueError('malformed update_advancements show_advancements trailer')


def _decode_commands_packet(raw, commands, found):
    """Decode MC 26.3 ClientboundCommandsPacket Brigadier command graph."""
    node_count, off = vi(raw, 0)
    if node_count < 1 or node_count > 65536:
        raise ValueError('invalid commands node count')
    nodes = []
    for _ in range(node_count):
        if off >= len(raw):
            raise ValueError('truncated command node flags')
        flags = raw[off]
        off += 1
        ntype = flags & 0x03
        child_cnt, off = vi(raw, off)
        if child_cnt < 0 or child_cnt > node_count:
            raise ValueError('invalid command node child count')
        children = []
        for _ in range(child_cnt):
            cidx, off = vi(raw, off)
            children.append(cidx)
        if flags & 0x08:
            _, off = vi(raw, off)  # redirect
        name = ''
        if ntype == 1:
            name, off = vstr(raw, off)
        elif ntype == 2:
            name, off = vstr(raw, off)
            parser_id, off = vi(raw, off)
            if parser_id in _BRIGADIER_MIN_MAX_4B:
                if off >= len(raw):
                    raise ValueError('truncated brigadier 4B bounds flags')
                bflags = raw[off]
                off += 1
                if bflags & 1:
                    off += 4
                if bflags & 2:
                    off += 4
                if off > len(raw):
                    raise ValueError('truncated brigadier 4B bounds')
            elif parser_id in _BRIGADIER_MIN_MAX_8B:
                if off >= len(raw):
                    raise ValueError('truncated brigadier 8B bounds flags')
                bflags = raw[off]
                off += 1
                if bflags & 1:
                    off += 8
                if bflags & 2:
                    off += 8
                if off > len(raw):
                    raise ValueError('truncated brigadier 8B bounds')
            elif parser_id in _BRIGADIER_VARINT_PROP:
                _, off = vi(raw, off)
            elif parser_id in _BRIGADIER_BYTE_PROP:
                if off >= len(raw):
                    raise ValueError('truncated brigadier byte prop')
                off += 1
            elif parser_id in _BRIGADIER_INT_PROP:
                if off + 4 > len(raw):
                    raise ValueError('truncated brigadier int prop')
                off += 4
            elif parser_id in _BRIGADIER_STR_PROP:
                _, off = vstr(raw, off)
        elif ntype != 0:
            raise ValueError(f'invalid command node type {ntype}')
        if flags & 0x10:
            _, off = vstr(raw, off)  # suggestions_type
        nodes.append((ntype, name, children))
    root_idx, off = vi(raw, off)
    if off != len(raw) or not (0 <= root_idx < node_count):
        raise ValueError('malformed commands packet root index or trailing bytes')
    for cidx in nodes[root_idx][2]:
        if 0 <= cidx < node_count and nodes[cidx][0] == 1 and nodes[cidx][1] in commands:
            found.add(('command', nodes[cidx][1]))


def _decode_chunks_biomes(raw, biomes, found):
    """Decode MC 26.3 ClientboundChunksBiomesPacket."""
    chunk_count, off = vi(raw, 0)
    if chunk_count < 0 or chunk_count > 1024:
        raise ValueError('invalid chunks_biomes count')
    for _ in range(chunk_count):
        if off + 8 > len(raw):
            raise ValueError('truncated chunks_biomes chunk pos')
        off += 8
        data_len, off = vi(raw, off)
        if data_len < 0 or off + data_len > len(raw):
            raise ValueError('truncated chunks_biomes section data')
        end_sec = off + data_len
        while off < end_sec:
            bids, off = _decode_paletted_container_ids(raw, off, 64, 3, 7)
            for bid in bids:
                if 0 <= bid < len(biomes):
                    found.add(('biome', biomes[bid]))
        if off != end_sec:
            raise ValueError('misaligned chunks_biomes section data')


def _decode_level_chunk_biomes(raw, biomes, found):
    """Decode biome palettes from a non-empty MC 26.3 LevelChunkWithLight payload."""
    if len(raw) < 12:
        raise ValueError('malformed level_chunk_with_light payload')
    off = 8  # cx, cz
    hm_count, off = vi(raw, off)
    if hm_count < 0 or hm_count > 32:
        raise ValueError('invalid chunk heightmap count')
    for _ in range(hm_count):
        _, off = vi(raw, off)
        num_longs, off = vi(raw, off)
        if num_longs < 0 or off + num_longs * 8 > len(raw):
            raise ValueError('truncated chunk heightmap longs')
        off += num_longs * 8
    sec_len, off = vi(raw, off)
    if sec_len < 0 or off + sec_len > len(raw):
        raise ValueError('truncated chunk section data')
    end_sec = off + sec_len
    while off < end_sec:
        if off + 4 > end_sec:
            raise ValueError('truncated chunk section header')
        off += 4  # non_air, fluid_count
        _, off = _decode_paletted_container_ids(raw, off, 4096, 8, 16)
        bids, off = _decode_paletted_container_ids(raw, off, 64, 3, 7)
        for bid in bids:
            if 0 <= bid < len(biomes):
                found.add(('biome', biomes[bid]))
    if off != end_sec:
        raise ValueError('misaligned chunk section data')


def _extract_chat_registry_observations(strings, kv_strings, found, *,
                                        biomes_set=None, structures_set=None, recipes_set=None,
                                        loot_tables_set=None, enchantments_set=None, potions_set=None):
    for s in strings:
        for tok in RESLOC_RE.findall(s):
            if structures_set and tok in structures_set:
                found.add(('structure', tok))
            if biomes_set and tok in biomes_set:
                found.add(('biome', tok))
            if loot_tables_set and tok in loot_tables_set:
                found.add(('loot_table', tok))
            if recipes_set and tok in recipes_set:
                found.add(('recipe', tok))
            if potions_set and tok in potions_set:
                found.add(('potion', tok))
            if enchantments_set and tok in enchantments_set:
                found.add(('enchantment', tok))
    for tkey in kv_strings.get('translate', ()):
        if biomes_set and tkey.startswith('biome.minecraft.'):
            cand = 'minecraft:' + tkey[len('biome.minecraft.'):]
            if cand in biomes_set:
                found.add(('biome', cand))
        elif enchantments_set and tkey.startswith('enchantment.minecraft.'):
            cand = 'minecraft:' + tkey[len('enchantment.minecraft.'):]
            if cand in enchantments_set:
                found.add(('enchantment', cand))
        elif potions_set:
            for prefix in ('item.minecraft.potion.effect.',
                           'item.minecraft.splash_potion.effect.',
                           'item.minecraft.lingering_potion.effect.'):
                if tkey.startswith(prefix):
                    cand = 'minecraft:' + tkey[len(prefix):]
                    if cand in potions_set:
                        found.add(('potion', cand))


def _load_block_state_map(reports_dir):
    blocks_path = Path(reports_dir) / 'blocks.json'
    if not blocks_path.is_file():
        return {}
    blocks_json = json.loads(blocks_path.read_text(encoding='utf-8'))
    state_map = {}
    for block_name, info in blocks_json.items():
        for st in info.get('states', ()):
            sid = st.get('id')
            if type(sid) is int:
                state_map[sid] = (block_name, f'{block_name}#{sid}')
    return state_map


def _load_data_ids(data_dir, *parts):
    folder = Path(data_dir).joinpath(*parts)
    if not folder.is_dir():
        return []
    return ['minecraft:' + p.relative_to(folder).with_suffix('').as_posix()
            for p in sorted(folder.rglob('*.json'))]


def _decode_packet_observations(name, raw, target, packet_keys, damage_types, sounds, effects,
                                entity_types=None, particles=None, block_states=None, *,
                                items=None, potions=None, enchantments=None, recipes=None,
                                loot_tables=None, advancements=None, commands=None,
                                biomes=None, structures=None, comp_ids=None, sound_names=None):
    found = set()
    key = 'play/clientbound/' + name
    if key not in packet_keys:
        return found
    found.add(('packet', key))
    if not raw:
        return found
    if name == 'minecraft:damage_event':
        eid, off = vi(raw)
        damage, off = vi(raw, off)
        _, off = vi(raw, off)
        _, off = vi(raw, off)
        if not (raw[off:] == b'\x00' or (len(raw) - off == 25 and raw[off] == 1)):
            raise ValueError('malformed damage_event payload')
        if eid == target and 0 <= damage < len(damage_types):
            found.add(('damage_type', damage_types[damage]))
    elif name in ('minecraft:sound', 'minecraft:sound_entity'):
        holder, off = vi(raw)
        if holder < 0:
            raise ValueError(f'negative sound holder in {name}')
        direct_name = None
        if holder == 0:
            direct_name, off = vstr(raw, off)
            if off >= len(raw) or raw[off] not in (0, 1):
                raise ValueError('malformed direct sound fixed_range flag')
            has_range = raw[off]
            off += 1
            if has_range:
                if off + 4 > len(raw):
                    raise ValueError('truncated direct sound fixed_range')
                off += 4
        _, off = vi(raw, off)  # sound source category
        if name == 'minecraft:sound_entity':
            _, off = vi(raw, off)  # entity_id
            tail_size = struct.calcsize('>ffq')
        else:
            tail_size = struct.calcsize('>iiiffq')
        if len(raw) - off != tail_size:
            raise ValueError(f'malformed {name} payload')
        if holder == 0:
            valid_names = sound_names if sound_names is not None else set(sounds.values())
            if direct_name in valid_names:
                found.add(('sound', direct_name))
        elif holder - 1 in sounds:
            found.add(('sound', sounds[holder - 1]))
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
            found.add(('mob_effect', effects[effect]))
    elif name == 'minecraft:add_entity' and entity_types:
        _, off = vi(raw)
        if off + 16 > len(raw):
            raise ValueError('malformed add_entity payload')
        off += 16  # uuid
        etype, off = vi(raw, off)
        if off + 24 > len(raw):  # x, y, z doubles
            raise ValueError('malformed add_entity coordinates')
        if etype in entity_types:
            found.add(('entity_type', entity_types[etype]))
    elif name == 'minecraft:block_update' and block_states:
        if len(raw) < 9:
            raise ValueError('malformed block_update payload')
        sid, off = vi(raw, 8)
        if off != len(raw):
            raise ValueError('trailing bytes in block_update payload')
        if sid in block_states:
            bname, bskey = block_states[sid]
            found.add(('block', bname))
            found.add(('block_state', bskey))
    elif name == 'minecraft:section_blocks_update' and block_states:
        if len(raw) < 9:
            raise ValueError('malformed section_blocks_update payload')
        count, off = vi(raw, 8)
        if count < 0 or count > 4096:
            raise ValueError('invalid section_blocks_update count')
        for _ in range(count):
            entry, off = vlong(raw, off)
            sid = entry >> 12
            if sid in block_states:
                bname, bskey = block_states[sid]
                found.add(('block', bname))
                found.add(('block_state', bskey))
        if off != len(raw):
            raise ValueError('trailing bytes in section_blocks_update payload')
    elif name == 'minecraft:level_particles' and particles:
        # MC 26.3 ClientboundLevelParticlesPacket:
        #   particle(VarInt + options), override(1), always_show(1), x,y,z(24),
        #   ox,oy,oz(12), sx,sy,sz(12), count(VarInt), randomization_type(VarInt) => >=53 bytes.
        # Legacy 47-byte synthetic vector (46-byte header + VarInt ptype) is kept for unit-test compat.
        if len(raw) < 47:
            raise ValueError('malformed level_particles payload')
        if len(raw) >= 53:
            ptype, off = vi(raw, 0)
            if off + 52 > len(raw):
                raise ValueError('truncated MC 26.3 level_particles payload')
        else:
            ptype, _ = vi(raw, 46)
        if ptype in particles:
            found.add(('particle', particles[ptype]))
    elif name == 'minecraft:container_set_slot' and (items or enchantments or potions):
        _, off = vi(raw, 0)   # window_id
        _, off = vi(raw, off)  # state_id
        if off + 2 > len(raw):
            raise ValueError('malformed container_set_slot payload')
        off += 2  # slot i16
        _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:set_player_inventory' and (items or enchantments or potions):
        _, off = vi(raw, 0)  # slot
        _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:set_cursor_item' and (items or enchantments or potions):
        _decode_slot_stack(raw, 0, items, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:container_set_content' and (items or enchantments or potions):
        _, off = vi(raw, 0)    # window_id
        _, off = vi(raw, off)  # state_id
        count, off = vi(raw, off)
        if count < 0 or count > 256:
            raise ValueError('invalid container_set_content slot count')
        ok = True
        for _ in range(count):
            off, ok = _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok:
                break
        if ok and off < len(raw):
            _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:set_equipment' and (items or enchantments or potions):
        _, off = vi(raw, 0)  # entity_id
        while off < len(raw):
            slot_byte = raw[off]
            off += 1
            off, ok = _decode_slot_stack(raw, off, items, enchantments, potions, comp_ids, found)
            if not ok or not (slot_byte & 0x80):
                break
    elif name == 'minecraft:recipe_book_add' and (items or recipes):
        _decode_recipe_book_add(raw, items, recipes, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:update_recipes' and (items or recipes):
        _decode_update_recipes(raw, items, recipes, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:update_advancements' and (advancements or items):
        _decode_update_advancements(raw, advancements, items, enchantments, potions, comp_ids, found)
    elif name == 'minecraft:select_advancements_tab' and advancements:
        if not raw or raw[0] not in (0, 1):
            raise ValueError('malformed select_advancements_tab payload')
        if raw[0] == 1:
            tab_id, off = vstr(raw, 1)
            if off != len(raw):
                raise ValueError('trailing bytes in select_advancements_tab')
            if tab_id in advancements:
                found.add(('advancement', tab_id))
        elif len(raw) != 1:
            raise ValueError('trailing bytes in empty select_advancements_tab')
    elif name == 'minecraft:commands' and commands:
        _decode_commands_packet(raw, commands, found)
    elif name == 'minecraft:chunks_biomes' and biomes:
        _decode_chunks_biomes(raw, biomes, found)
    elif name == 'minecraft:level_chunk_with_light' and biomes:
        _decode_level_chunk_biomes(raw, biomes, found)
    elif name == 'minecraft:block_entity_data' and loot_tables:
        if len(raw) < 10:
            raise ValueError('malformed block_entity_data payload')
        _, off = vi(raw, 8)  # block entity type
        strings, end_off, kv_strings = _decode_network_nbt_strings(raw, off)
        if end_off != len(raw):
            raise ValueError('trailing bytes in block_entity_data')
        for val in list(kv_strings.get('LootTable', ())) + strings:
            for tok in RESLOC_RE.findall(val):
                if tok in loot_tables:
                    found.add(('loot_table', tok))
    elif name == 'minecraft:system_chat' and (
        biomes or structures or recipes or loot_tables or enchantments or potions
    ):
        strings, end_off, kv_strings = _decode_network_nbt_strings(raw, 0)
        if end_off + 1 != len(raw) or raw[end_off] not in (0, 1):
            raise ValueError('malformed system_chat payload')
        _extract_chat_registry_observations(
            strings, kv_strings, found,
            biomes_set=set(biomes) if biomes else None,
            structures_set=structures,
            recipes_set=recipes,
            loot_tables_set=loot_tables,
            enchantments_set=set(enchantments) if enchantments else None,
            potions_set=set(potions.values()) if potions else None,
        )
    return found


def scripted_observations(capture, packet_keys, damage_types, sounds, effects,
                          entity_types=None, particles=None, block_states=None, *,
                          items=None, potions=None, enchantments=None, recipes=None,
                          loot_tables=None, advancements=None, commands=None,
                          biomes=None, structures=None, comp_ids=None, sound_names=None):
    seen = set()
    if sound_names is None:
        sound_names = set(sounds.values())
    mapping(capture, 'scripted capture')
    snap = mapping(capture.get('snapshot'), 'scripted snapshot')
    if snap.get('complete') is not True or snap.get('logged_in') is not True:
        raise ValueError('incomplete scripted capture')
    if type(snap.get('protocol')) is not int or snap['protocol'] != 777:
        raise ValueError('scripted capture protocol is not 777')
    target = snap.get('player_eid')
    if not valid_eid(target):
        raise ValueError('missing or invalid scripted player_eid')
    raw_packets = list_value(snap.get('raw_packets'), 'raw_packets')
    if not raw_packets:
        raise ValueError('empty raw_packets in scripted capture')
    for packet in raw_packets:
        mapping(packet, 'raw packet')
        name, payload = packet.get('packet'), packet.get('payload')
        if not isinstance(name, str) or not name:
            raise ValueError('invalid raw packet name')
        if not isinstance(payload, str) or HEX.fullmatch(payload) is None:
            raise ValueError('invalid raw packet payload hex')
        raw = bytes.fromhex(payload)
        seen.update(_decode_packet_observations(
            name, raw, target, packet_keys, damage_types, sounds, effects,
            entity_types=entity_types, particles=particles, block_states=block_states,
            items=items, potions=potions, enchantments=enchantments, recipes=recipes,
            loot_tables=loot_tables, advancements=advancements, commands=commands,
            biomes=biomes, structures=structures, comp_ids=comp_ids, sound_names=sound_names,
        ))
    return seen


def observations(capture, packet_keys, damage_types, sounds, effects, driver=None,
                 entity_types=None, particles=None, block_states=None, *,
                 items=None, potions=None, enchantments=None, recipes=None,
                 loot_tables=None, advancements=None, commands=None,
                 biomes=None, structures=None, comp_ids=None, sound_names=None):
    seen = set()
    if sound_names is None:
        sound_names = set(sounds.values())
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
                seen.update(_decode_packet_observations(
                    name, raw, target, packet_keys, damage_types, sounds, effects,
                    entity_types=entity_types, particles=particles, block_states=block_states,
                    items=items, potions=potions, enchantments=enchantments, recipes=recipes,
                    loot_tables=loot_tables, advancements=advancements, commands=commands,
                    biomes=biomes, structures=structures, comp_ids=comp_ids, sound_names=sound_names,
                ))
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
        if registry not in regs:
            return {}
        return {v['protocol_id']: k for k, v in regs[registry]['entries'].items()}

    damage = _load_data_ids(data_dir, 'damage_type')
    enchantments = _load_data_ids(data_dir, 'enchantment')
    biomes = _load_data_ids(data_dir, 'worldgen', 'biome')
    recipes = set(_load_data_ids(data_dir, 'recipe'))
    loot_tables = set(_load_data_ids(data_dir, 'loot_table'))
    advancements = set(_load_data_ids(data_dir, 'advancement'))
    structures = set(_load_data_ids(data_dir, 'worldgen', 'structure'))

    commands_path = Path(reports_dir) / 'commands.json'
    commands = (set(json.loads(commands_path.read_text(encoding='utf-8')).get('children', {}).keys())
                if commands_path.is_file() else set())

    sounds, effects = ids('minecraft:sound_event'), ids('minecraft:mob_effect')
    sound_names = set(sounds.values())
    entity_types = ids('minecraft:entity_type')
    particles = ids('minecraft:particle_type')
    items = ids('minecraft:item')
    potions = ids('minecraft:potion')
    comp_ids = {k: v['protocol_id']
                for k, v in regs.get('minecraft:data_component_type', {}).get('entries', {}).items()
                if type(v.get('protocol_id')) is int}
    block_states = _load_block_state_map(reports_dir)

    universe = {reg: set(d['covered']) | set(d['uncovered']) for reg, d in inventory['details'].items()}

    def empty_seen():
        return {reg: {} for reg in universe}

    def summarize(seen):
        details = {reg: {'observed_on_both': entries, 'unobserved': sorted(universe[reg] - entries.keys())}
                   for reg, entries in seen.items()}
        summary = {}
        for reg, entries in seen.items():
            total = len(universe[reg])
            obs_keys = set(entries.keys())
            t3 = len(obs_keys)
            t4 = 0
            inv_cov = inventory.get('details', {}).get(reg, {}).get('covered', {})
            t2 = 0
            t1 = 0
            if isinstance(inv_cov, dict):
                for entry, refs in inv_cov.items():
                    if entry in obs_keys:
                        continue
                    if isinstance(refs, (list, tuple, set)) and any(
                        isinstance(r, str) and r.startswith('scenario:') for r in refs
                    ):
                        t2 += 1
                    else:
                        t1 += 1
            elif isinstance(inv_cov, (list, tuple, set)):
                for entry in inv_cov:
                    if entry not in obs_keys:
                        t1 += 1
            t0 = max(0, total - (t1 + t2 + t3 + t4))
            summary[reg] = {
                'total': total,
                'observed_on_both': t3,
                'unobserved': total - t3,
                'strict_certified': t4,
                'tiers': {
                    'T0_uncovered': t0,
                    'T1_unit_test_only': t1,
                    'T2_scenario_declared': t2,
                    'T3_runtime_observed': t3,
                    'T4_strict_certified': t4,
                },
            }
        overall_tiers = {
            k: sum(s['tiers'][k] for s in summary.values())
            for k in ('T0_uncovered', 'T1_unit_test_only', 'T2_scenario_declared', 'T3_runtime_observed', 'T4_strict_certified')
        }
        return {'summary': summary, 'details': details, 'tiers': overall_tiers}

    decoder_kw = dict(
        entity_types=entity_types,
        particles=particles,
        block_states=block_states,
        items=items,
        potions=potions,
        enchantments=enchantments,
        recipes=recipes,
        loot_tables=loot_tables,
        advancements=advancements,
        commands=commands,
        biomes=biomes,
        structures=structures,
        comp_ids=comp_ids,
        sound_names=sound_names,
    )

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
            if driver not in DRIVERS and driver != 'scripted':
                continue
            if driver == 'scripted':
                v_snap = entry.get('vanilla', {}).get('snapshot') if isinstance(entry.get('vanilla'), dict) else None
                l_snap = entry.get('livingworld', {}).get('snapshot') if isinstance(entry.get('livingworld'), dict) else None
                if not (isinstance(v_snap, dict) and 'raw_packets' in v_snap
                        and isinstance(l_snap, dict) and 'raw_packets' in l_snap):
                    continue
            try:
                if not isinstance(entry.get('name'), str) or not entry['name']:
                    raise ValueError('missing scenario name')
                label['scenario'] = entry['name']
                if entry.get('skipped') or entry.get('error'):
                    raise ValueError('skipped or failed capture')
                diffs = list_value(entry.get('diffs'), 'strict differences')
                captures = []
                if driver == 'scripted':
                    for side in ('vanilla', 'livingworld'):
                        capture = mapping(entry.get(side), side)
                        captures.append(scripted_observations(
                            capture, universe['packet'], damage, sounds, effects, **decoder_kw,
                        ))
                else:
                    for side, expected_impl, hash_key, expected_hash in (
                        ('vanilla', 'official_java_26.3', 'jar_sha1', JAVA_ORACLE_SHA1),
                        ('livingworld', 'candidate', 'binary_sha256', sha),
                    ):
                        capture = mapping(entry.get(side), side)
                        if 'implementation' in capture and capture['implementation'] != expected_impl:
                            raise ValueError(f'{side}: wrong implementation')
                        if hash_key in capture and capture[hash_key] != expected_hash:
                            raise ValueError(f'{side}: capture hash conflicts with report provenance')
                        captures.append(observations(
                            capture, universe['packet'], damage, sounds, effects, driver, **decoder_kw,
                        ))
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
