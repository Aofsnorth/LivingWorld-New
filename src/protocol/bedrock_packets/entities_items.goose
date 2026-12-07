// Bedrock Edition Protocol 2225 item instances, inventory, equipment, and BlockPickRequest codecs.
namespace bedrock_packets;

import std;
import binary;
import gameplay.blocks;
import gameplay.item;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_stack_req;

// Hard upper bound on untrusted NetworkItemStackDescriptor itemUserData ByteSlice (DoS/OOM guard).
const ITEM_USERDATA_MAX_BYTES: i32 = 16384;

// Module-level non-aliasing scratch buffers for inventory/equipment bodies and item NBT user data.
var g_bitems_body:          u8[>..]  = [];
var g_bitems_ud:            u8[>..]  = [];
var g_bitems_empty_dmgs:    i16[>..] = [];
var g_bitems_empty_pots:    i16[>..] = [];
var g_bitems_shield_jid:    u16      = 0;
var g_bitems_potion_jid:    u16      = 0;
var g_bitems_splash_jid:    u16      = 0;
var g_bitems_lingering_jid: u16      = 0;
var g_bitems_tipped_jid:    u16      = 0;
var g_bitems_ids_inited:    bool     = false;

fn bitems_ensure_ids() {
    if g_bitems_ids_inited { return; }
    g_bitems_shield_jid = item::id_by_name("minecraft:shield");
    g_bitems_potion_jid = item::id_by_name("minecraft:potion");
    g_bitems_splash_jid = item::id_by_name("minecraft:splash_potion");
    g_bitems_lingering_jid = item::id_by_name("minecraft:lingering_potion");
    g_bitems_tipped_jid = item::id_by_name("minecraft:tipped_arrow");
    g_bitems_ids_inited = true;
}

fn bitems_is_shield(java_item_id: u16) -> bool {
    if java_item_id == 0 { return false; }
    bitems_ensure_ids();
    return g_bitems_shield_jid != 0 && java_item_id == g_bitems_shield_jid;
}

fn bitems_is_potion_item(java_item_id: u16) -> bool {
    if java_item_id == 0 { return false; }
    bitems_ensure_ids();
    return (g_bitems_potion_jid != 0 && java_item_id == g_bitems_potion_jid)
        || (g_bitems_splash_jid != 0 && java_item_id == g_bitems_splash_jid)
        || (g_bitems_lingering_jid != 0 && java_item_id == g_bitems_lingering_jid);
}

fn bitems_is_tipped_arrow(java_item_id: u16) -> bool {
    if java_item_id == 0 { return false; }
    bitems_ensure_ids();
    return g_bitems_tipped_jid != 0 && java_item_id == g_bitems_tipped_jid;
}

// Map a Java 26.3 minecraft:potion protocol_id (0..45) to Bedrock 26.66 PotionTypeIds aux value (0..46).
// Returns 0 (Water) for negative/unknown IDs and Java-only Luck (39).
fn java_potion_id_to_bedrock_aux(java_potion_id: i16) -> u32 {
    let pid: i32 = java_potion_id;
    return match pid {
        0 => 0,   // water
        1 => 1,   // mundane (Bedrock 2 is long_mundane)
        2 => 3,   // thick
        3 => 4,   // awkward
        4 => 5,   // night_vision
        5 => 6,   // long_night_vision
        6 => 7,   // invisibility
        7 => 8,   // long_invisibility
        8 => 9,   // leaping
        9 => 10,  // long_leaping
        10 => 11, // strong_leaping
        11 => 12, // fire_resistance
        12 => 13, // long_fire_resistance
        13 => 14, // swiftness
        14 => 15, // long_swiftness
        15 => 16, // strong_swiftness
        16 => 17, // slowness
        17 => 18, // long_slowness
        18 => 42, // strong_slowness
        19 => 37, // turtle_master
        20 => 38, // long_turtle_master
        21 => 39, // strong_turtle_master
        22 => 19, // water_breathing
        23 => 20, // long_water_breathing
        24 => 21, // healing
        25 => 22, // strong_healing
        26 => 23, // harming
        27 => 24, // strong_harming
        28 => 25, // poison
        29 => 26, // long_poison
        30 => 27, // strong_poison
        31 => 28, // regeneration
        32 => 29, // long_regeneration
        33 => 30, // strong_regeneration
        34 => 31, // strength
        35 => 32, // long_strength
        36 => 33, // strong_strength
        37 => 34, // weakness
        38 => 35, // long_weakness
        39 => 0,  // luck (no Bedrock equivalent)
        40 => 40, // slow_falling
        41 => 41, // long_slow_falling
        42 => 43, // wind_charged
        43 => 44, // weaving
        44 => 45, // oozing
        45 => 46, // infested
        _ => 0,
    };
}

// Compute Bedrock NetworkItemStackDescriptor MetadataValue aux for potion and tipped arrow items.
fn item_metadata_aux(java_item_id: u16, potion_id: i16) -> u32 {
    if potion_id < 0 { return 0; }
    if bitems_is_potion_item(java_item_id) {
        return java_potion_id_to_bedrock_aux(potion_id);
    }
    if bitems_is_tipped_arrow(java_item_id) {
        if potion_id == 39 || potion_id > 45 { return 0; }
        // Bedrock tipped arrow aux is PotionTypeId + 1 (0 is plain arrow).
        return java_potion_id_to_bedrock_aux(potion_id) + 1;
    }
    return 0;
}

// Resolve Bedrock BlockRuntimeID for a placeable block item (0 for non-block items).
fn item_block_runtime_id(java_item_id: u16) -> u32 {
    if java_item_id == 0 { return 0; }
    let placed_state = item::places_block(java_item_id);
    if placed_state != blocks::AIR {
        return blockconv::canonical_to_bedrock(placed_state);
    }
    return 0;
}

// Read a Protocol 2225 NetworkItemStackDescriptor (v1.26.66):
// NetworkID(i16le), Count(u16le), Metadata(u32), HasNetID(bool), [StackNetID(zz32)], BlockRID(u32), UserData(ByteSlice).
fn read_item_instance(payload: const u8[:], at: i64) -> i32, u16, i64, bool {
    // Minimum 8 bytes: NetworkID(2) + Count(2) + Metadata(>=1) + HasNetID(1) + BlockRID(>=1) + UserDataLen(>=1).
    if at < 0 || at + 8 > payload.len { return 0, 0, at, false; }
    let nid, ok1 = binary::read_i16le(payload, at);
    if !ok1 { return 0, 0, at, false; }
    let cnt, ok2 = binary::read_u16le(payload, at + 2);
    if !ok2 { return 0, 0, at, false; }
    var off = at + 4;
    let _, nm, okm = codec::read_i32(payload, off); // MetadataValue
    if !okm || nm <= 0 || off + nm >= payload.len { return 0, 0, off, false; }
    off += nm;
    let has_nid = payload[off];
    if has_nid > 1 { return 0, 0, off, false; }
    off++;
    if has_nid != 0 {
        let _, nn, okn = codec::read_zigzag32(payload, off);
        if !okn || nn <= 0 || off + nn >= payload.len { return 0, 0, off, false; }
        off += nn;
    }
    let _, nb, okb = codec::read_i32(payload, off); // BlockRuntimeID
    if !okb || nb <= 0 || off + nb >= payload.len { return 0, 0, off, false; }
    off += nb;
    let ulen, nu, oku = codec::read_i32(payload, off); // itemUserData ByteSlice len
    if !oku || nu <= 0 || ulen < 0 || ulen > ITEM_USERDATA_MAX_BYTES {
        return 0, 0, off, false;
    }
    if ulen > payload.len - (off + nu) {
        return 0, 0, off, false;
    }
    off += nu + ulen;
    return nid, cnt, off, true;
}

// Write a Protocol 2225 ItemInstance with optional StackNetworkID, MetadataValue aux (potion/tipped arrow),
// BlockRuntimeID (for placeable block items), and Little-Endian NBT Damage tag.
fn write_item_instance_full(
    out:          u8[>..]&,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
    metadata_aux: u32,
) {
    let net_id: i32 = if java_item_id == 0 || count == 0 { 0 } else { blockconv::java_item_to_bedrock(java_item_id) };
    if net_id == 0 || count == 0 {
        binary::write_i16le(out, 0);
        binary::write_u16le(out, 0);
        codec::write_u32(out, 0); // MetadataValue
        out.push(0);              // HasStackNetworkID = false
        codec::write_u32(out, 0); // BlockRuntimeID = 0
        codec::write_u32(out, 0); // itemUserData len = 0
        return;
    }
    binary::write_i16le(out, net_id as i16);
    binary::write_u16le(out, count);
    codec::write_u32(out, metadata_aux); // MetadataValue
    if stack_net_id > 0 {
        out.push(1);
        codec::write_zigzag32(out, stack_net_id);
    } else {
        out.push(0);
    }
    codec::write_u32(out, item_block_runtime_id(java_item_id)); // BlockRuntimeID
    let is_shield = bitems_is_shield(java_item_id);
    if damage > 0 {
        // itemUserData with Little-Endian NBT compound { "Damage": TAG_Int(damage) }:
        // [nbt_len=-1 (i16le)][nbt_ver=1 (u8)][TAG_Compound=10][root_name_len=0 (u16le)]
        // [TAG_Int=3][name_len=6 (u16le)]["Damage"][damage (i32le)][TAG_End=0]
        // [canBePlacedOn=0 (u32le)][canBreak=0 (u32le)][blockingTick=0 (i64le if shield)]
        g_bitems_ud.clear();
        binary::write_i16le(g_bitems_ud, -1);
        g_bitems_ud.push(1);
        g_bitems_ud.push(NBT_TAG_COMPOUND);
        binary::write_u16le(g_bitems_ud, 0);
        g_bitems_ud.push(NBT_TAG_INT);
        binary::write_u16le(g_bitems_ud, 6);
        g_bitems_ud.append("Damage");
        binary::write_i32le(g_bitems_ud, damage);
        g_bitems_ud.push(NBT_TAG_END);
        binary::write_u32le(g_bitems_ud, 0);
        binary::write_u32le(g_bitems_ud, 0);
        if is_shield {
            binary::write_i64le(g_bitems_ud, 0);
        }
        codec::write_u32(out, g_bitems_ud.len as u32);
        out.append(g_bitems_ud);
    } else {
        // itemUserData: [len=10 (18 for shield)][nbt_len=0 (i16le)][canBePlacedOn=0 (u32le)][canBreak=0 (u32le)][blockingTick=0 (i64le if shield)]
        codec::write_u32(out, if is_shield { 18 } else { 10 });
        binary::write_i16le(out, 0);
        binary::write_u32le(out, 0);
        binary::write_u32le(out, 0);
        if is_shield {
            binary::write_i64le(out, 0);
        }
    }
}

// Write a Protocol 2225 ItemInstance with mapped potion/tipped-arrow MetadataValue, BlockRuntimeID, and Damage NBT.
fn write_item_instance_potion(
    out:          u8[>..]&,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
    potion_id:    i16,
) {
    let aux = item_metadata_aux(java_item_id, potion_id);
    write_item_instance_full(out, java_item_id, count, stack_net_id, damage, aux);
}

// Write a Protocol 2225 ItemInstance directly from a canonical ItemStack (preserving durability, potion aux, and BlockRuntimeID).
fn write_item_instance_stack(out: u8[>..]&, stack: item::ItemStack, stack_net_id: i32) {
    let dmg: i32 = if stack.durability > 0 { stack.durability } else { 0 };
    write_item_instance_potion(out, stack.item_id, stack.count, stack_net_id, dmg, stack.potion_id);
}

// Write a Protocol 2225 ItemInstance with optional StackNetworkID, BlockRuntimeID, and Little-Endian NBT Damage tag.
fn write_item_instance_damaged(
    out:          u8[>..]&,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
) {
    write_item_instance_full(out, java_item_id, count, stack_net_id, damage, 0);
}

// Write a Protocol 2225 NetworkItemStackDescriptor with optional StackNetworkID (v1.26.66).
fn write_item_instance_net(out: u8[>..]&, java_item_id: u16, count: u8, stack_net_id: i32) {
    write_item_instance_damaged(out, java_item_id, count, stack_net_id, 0);
}

// Write a Protocol 2225 ItemInstance (NetworkID i16le, Count u16le, Metadata u32, HasNetID bool, BlockRID u32, UserData).
fn write_item_instance(out: u8[>..]&, java_item_id: u16, count: u8) {
    write_item_instance_damaged(out, java_item_id, count, 0, 0);
}

// Encode Bedrock InventoryContent (0x31) with real items, durability Damage NBT, potion MetadataValue aux, BlockRuntimeIDs, and StackNetworkIDs.
fn encode_inventory_content_full(
    out:         u8[>..]&,
    window_id:   u32,
    item_ids:    const u16[:],
    counts:      const u8[:],
    damages:     const i16[:],
    potion_ids:  const i16[:],
    base_net_id: i32,
) {
    g_bitems_body.clear();
    codec::write_u32(g_bitems_body, window_id);
    let n = if item_ids.len < counts.len { item_ids.len } else { counts.len };
    codec::write_u32(g_bitems_body, n as u32);
    for i in n {
        let nid: i32 = if item_ids[i] != 0 && counts[i] > 0 { base_net_id + (i as i32) + 1 } else { 0 };
        let dmg: i32 = if i < damages.len && damages[i] > 0 { damages[i] } else { 0 };
        let pot: i16 = if i < potion_ids.len { potion_ids[i] } else { -1 };
        write_item_instance_potion(g_bitems_body, item_ids[i], counts[i], nid, dmg, pot);
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    g_bitems_body.push(0);
    g_bitems_body.push(0);
    // StorageItem: empty ItemInstance
    write_item_instance_full(g_bitems_body, 0, 0, 0, 0, 0);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, g_bitems_body);
}

// Encode Bedrock InventoryContent (0x31) with real items, durability Damage NBT, and deterministic StackNetworkIDs.
fn encode_inventory_content_damaged(
    out:         u8[>..]&,
    window_id:   u32,
    item_ids:    const u16[:],
    counts:      const u8[:],
    damages:     const i16[:],
    base_net_id: i32,
) {
    encode_inventory_content_full(out, window_id, item_ids, counts, damages, g_bitems_empty_pots, base_net_id);
}

// Encode Bedrock InventoryContent (0x31) with real items and deterministic StackNetworkIDs (base_net_id + i + 1).
fn encode_inventory_content(
    out:         u8[>..]&,
    window_id:   u32,
    item_ids:    const u16[:],
    counts:      const u8[:],
    base_net_id: i32,
) {
    encode_inventory_content_damaged(out, window_id, item_ids, counts, g_bitems_empty_dmgs, base_net_id);
}

// Encode Bedrock InventorySlot (0x32) to sync a single player inventory slot with StackNetworkID, Damage NBT, and potion MetadataValue aux.
fn encode_inventory_slot_full(
    out:          u8[>..]&,
    window_id:    u32,
    slot:         u32,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
    potion_id:    i16,
) {
    g_bitems_body.clear();
    // Protocol 2225 InventorySlotPacketPayload #0 Container Id is uint8 + Compression (VarUInt32).
    codec::write_u32(g_bitems_body, window_id & 0xFF);
    codec::write_u32(g_bitems_body, slot);
    g_bitems_body.push(0); // Optional FullContainerName = absent
    g_bitems_body.push(0); // Optional StorageItem = absent
    write_item_instance_potion(g_bitems_body, java_item_id, count, stack_net_id, damage, potion_id);
    wrap_game_batch(out, PK_INVENTORY_SLOT, g_bitems_body);
}

// Encode Bedrock InventorySlot (0x32) to sync a single player inventory slot with StackNetworkID and Damage NBT.
fn encode_inventory_slot_damaged(
    out:          u8[>..]&,
    window_id:    u32,
    slot:         u32,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
) {
    encode_inventory_slot_full(out, window_id, slot, java_item_id, count, stack_net_id, damage, -1);
}

// Encode Bedrock InventorySlot (0x32) to sync a single player inventory slot.
fn encode_inventory_slot(out: u8[>..]&, window_id: u32, slot: u32, java_item_id: u16, count: u8) {
    encode_inventory_slot_damaged(out, window_id, slot, java_item_id, count, 0, 0);
}

// Protocol 2225 MobEquipment (0x1F) with Damage NBT and potion MetadataValue aux on held items.
fn encode_mob_equipment_full(
    out:          u8[>..]&,
    runtime_id:   u64,
    java_item_id: u16,
    count:        u8,
    damage:       i32,
    potion_id:    i16,
    inv_slot:     u8,
    hotbar_slot:  u8,
    window_id:    u8,
) {
    g_bitems_body.clear();
    codec::write_i64(g_bitems_body, runtime_id as! i64);
    write_item_instance_potion(g_bitems_body, java_item_id, count, 0, damage, potion_id);
    // Protocol 2225 MobEquipmentPacketPayload #2 Slot, #3 Selected Slot, #4 Container ID
    // are uint8 + Compression (VarUInt32).
    codec::write_u32(g_bitems_body, inv_slot);
    codec::write_u32(g_bitems_body, hotbar_slot);
    codec::write_u32(g_bitems_body, window_id);
    wrap_game_batch(out, PK_MOB_EQUIPMENT, g_bitems_body);
}

// Protocol 2225 MobEquipment (0x1F) with Damage NBT for durability bar parity on held items.
fn encode_mob_equipment_damaged(
    out:          u8[>..]&,
    runtime_id:   u64,
    java_item_id: u16,
    count:        u8,
    damage:       i32,
    inv_slot:     u8,
    hotbar_slot:  u8,
    window_id:    u8,
) {
    encode_mob_equipment_full(out, runtime_id, java_item_id, count, damage, -1, inv_slot, hotbar_slot, window_id);
}

// Protocol 2225 MobEquipment (0x1F, v1.26.66 MobEquipmentPacketPayload):
//   TargetRuntimeID(VarUInt64), Item(NetworkItemStackDescriptor),
//   Slot(VarUInt32 u8), SelectedSlot(VarUInt32 u8), ContainerID(VarUInt32 u8).
fn encode_mob_equipment(
    out:          u8[>..]&,
    runtime_id:   u64,
    java_item_id: u16,
    count:        u8,
    inv_slot:     u8,
    hotbar_slot:  u8,
    window_id:    u8,
) {
    encode_mob_equipment_damaged(out, runtime_id, java_item_id, count, 0, inv_slot, hotbar_slot, window_id);
}

// Decode Bedrock MobEquipment (0x1F, v1.26.66 MobEquipmentPacketPayload) -> (hotbar_slot, window_id, ok).
// Parses #0 TargetRuntimeID(VarUInt64), #1 Item(NetworkItemStackDescriptor),
// #2 Slot(VarUInt32 u8), #3 SelectedSlot(VarUInt32 u8), #4 ContainerID(VarUInt32 u8), and exact EOF.
fn decode_mob_equipment_slot(payload: const u8[:]) -> u8, u8, bool {
    // Minimum 12 bytes: RuntimeID(>=1) + ItemInstance(>=8) + Slot(>=1) + SelectedSlot(>=1) + ContainerID(>=1).
    if payload.len < 12 { return 0, 0, false; }
    let _, n0, ok0 = codec::read_i64(payload, 0);
    if !ok0 || n0 <= 0 || n0 >= payload.len { return 0, 0, false; }
    let _, _, off1, ok1 = read_item_instance(payload, n0);
    if !ok1 || off1 <= n0 || off1 >= payload.len { return 0, 0, false; }
    let inv_slot, n2, ok2 = codec::read_i32(payload, off1);
    if !ok2 || n2 <= 0 || inv_slot < 0 || inv_slot > 255 || off1 + n2 >= payload.len { return 0, 0, false; }
    let off2 = off1 + n2;
    let hotbar_slot, n3, ok3 = codec::read_i32(payload, off2);
    if !ok3 || n3 <= 0 || hotbar_slot < 0 || hotbar_slot > 255 || off2 + n3 >= payload.len { return 0, 0, false; }
    let off3 = off2 + n3;
    let window_id, n4, ok4 = codec::read_i32(payload, off3);
    if !ok4 || n4 <= 0 || window_id < 0 || window_id > 255 || off3 + n4 != payload.len { return 0, 0, false; }
    return hotbar_slot as u8, window_id as u8, true;
}

// Protocol 2225 MobArmourEquipment (0x20, v1.26.66 MobArmorEquipmentPacketPayload):
//   EntityRuntimeID(VarUInt64), Helmet, Chestplate, Leggings, Boots, Body (5x ItemInstance).
fn encode_mob_armour_equipment(
    out:        u8[>..]&,
    runtime_id: u64,
    helm_id:    u16,
    chest_id:   u16,
    legs_id:    u16,
    boots_id:   u16,
) {
    g_bitems_body.clear();
    codec::write_i64(g_bitems_body, runtime_id as! i64);
    write_item_instance(g_bitems_body, helm_id, if helm_id != 0 { 1 } else { 0 });
    write_item_instance(g_bitems_body, chest_id, if chest_id != 0 { 1 } else { 0 });
    write_item_instance(g_bitems_body, legs_id, if legs_id != 0 { 1 } else { 0 });
    write_item_instance(g_bitems_body, boots_id, if boots_id != 0 { 1 } else { 0 });
    write_item_instance(g_bitems_body, 0, 0); // Body (horse/wolf armor) = empty
    wrap_game_batch(out, PK_MOB_ARMOUR_EQUIPMENT, g_bitems_body);
}

// Decode Protocol 2225 BlockPickRequest (0x22, v1.26.66):
//   Position(x: ZigZag32, y: ZigZag32, z: ZigZag32), AddBlockNBT(bool), HotBarSlot(u8), and exact EOF.
fn decode_block_pick_request(payload: const u8[:]) -> i32, i32, i32, bool, u8, bool {
    // Minimum 5 bytes: x(>=1) + y(>=1) + z(>=1) + AddBlockNBT(1) + HotBarSlot(1).
    if payload.len < 5 { return 0, 0, 0, false, 0, false; }
    var off: i64 = 0;
    let bx, n1, ok1 = codec::read_zigzag32(payload, off);
    if !ok1 || n1 <= 0 || off + n1 >= payload.len { return 0, 0, 0, false, 0, false; }
    off += n1;
    let by, n2, ok2 = codec::read_zigzag32(payload, off);
    if !ok2 || n2 <= 0 || off + n2 >= payload.len { return 0, 0, 0, false, 0, false; }
    off += n2;
    let bz, n3, ok3 = codec::read_zigzag32(payload, off);
    if !ok3 || n3 <= 0 || off + n3 + 2 != payload.len { return 0, 0, 0, false, 0, false; }
    off += n3;
    if payload[off] > 1 { return 0, 0, 0, false, 0, false; }
    let add_user_data = payload[off] != 0;
    let hotbar_slot = payload[off + 1];
    return bx, by, bz, add_user_data, hotbar_slot, true;
}
