// Bedrock Edition Protocol 2225 item instances, inventory, equipment, and BlockPickRequest codecs.
namespace bedrock_packets;

import std;
import binary;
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
var g_bitems_shield_jid:    u16      = 0;
var g_bitems_shield_inited: bool     = false;

fn bitems_is_shield(java_item_id: u16) -> bool {
    if java_item_id == 0 { return false; }
    if !g_bitems_shield_inited {
        g_bitems_shield_jid = item::id_by_name("minecraft:shield");
        g_bitems_shield_inited = true;
    }
    return g_bitems_shield_jid != 0 && java_item_id == g_bitems_shield_jid;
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

// Write a Protocol 2225 ItemInstance with optional StackNetworkID and Little-Endian NBT Damage tag.
fn write_item_instance_damaged(
    out:          u8[>..]&,
    java_item_id: u16,
    count:        u8,
    stack_net_id: i32,
    damage:       i32,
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
    codec::write_u32(out, 0); // MetadataValue
    if stack_net_id > 0 {
        out.push(1);
        codec::write_zigzag32(out, stack_net_id);
    } else {
        out.push(0);
    }
    codec::write_u32(out, 0); // BlockRuntimeID = 0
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

// Write a Protocol 2225 NetworkItemStackDescriptor with optional StackNetworkID (v1.26.66).
fn write_item_instance_net(out: u8[>..]&, java_item_id: u16, count: u8, stack_net_id: i32) {
    write_item_instance_damaged(out, java_item_id, count, stack_net_id, 0);
}

// Write a Protocol 2225 ItemInstance (NetworkID i16le, Count u16le, Metadata u32, HasNetID bool, BlockRID u32, UserData).
fn write_item_instance(out: u8[>..]&, java_item_id: u16, count: u8) {
    write_item_instance_damaged(out, java_item_id, count, 0, 0);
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
    g_bitems_body.clear();
    codec::write_u32(g_bitems_body, window_id);
    let n = if item_ids.len < counts.len { item_ids.len } else { counts.len };
    codec::write_u32(g_bitems_body, n as u32);
    for i in n {
        let nid: i32 = if item_ids[i] != 0 && counts[i] > 0 { base_net_id + (i as i32) + 1 } else { 0 };
        let dmg: i32 = if i < damages.len && damages[i] > 0 { damages[i] } else { 0 };
        write_item_instance_damaged(g_bitems_body, item_ids[i], counts[i], nid, dmg);
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    g_bitems_body.push(0);
    g_bitems_body.push(0);
    // StorageItem: empty ItemInstance
    write_item_instance_damaged(g_bitems_body, 0, 0, 0, 0);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, g_bitems_body);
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
    g_bitems_body.clear();
    // Protocol 2225 InventorySlotPacketPayload #0 Container Id is uint8 + Compression (VarUInt32).
    codec::write_u32(g_bitems_body, window_id & 0xFF);
    codec::write_u32(g_bitems_body, slot);
    g_bitems_body.push(0); // Optional FullContainerName = absent
    g_bitems_body.push(0); // Optional StorageItem = absent
    write_item_instance_damaged(g_bitems_body, java_item_id, count, stack_net_id, damage);
    wrap_game_batch(out, PK_INVENTORY_SLOT, g_bitems_body);
}

// Encode Bedrock InventorySlot (0x32) to sync a single player inventory slot.
fn encode_inventory_slot(out: u8[>..]&, window_id: u32, slot: u32, java_item_id: u16, count: u8) {
    encode_inventory_slot_damaged(out, window_id, slot, java_item_id, count, 0, 0);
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
    g_bitems_body.clear();
    codec::write_i64(g_bitems_body, runtime_id as! i64);
    write_item_instance_damaged(g_bitems_body, java_item_id, count, 0, damage);
    // Protocol 2225 MobEquipmentPacketPayload #2 Slot, #3 Selected Slot, #4 Container ID
    // are uint8 + Compression (VarUInt32).
    codec::write_u32(g_bitems_body, inv_slot);
    codec::write_u32(g_bitems_body, hotbar_slot);
    codec::write_u32(g_bitems_body, window_id);
    wrap_game_batch(out, PK_MOB_EQUIPMENT, g_bitems_body);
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
