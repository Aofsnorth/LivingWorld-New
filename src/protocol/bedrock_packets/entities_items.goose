// Bedrock Edition Protocol 2225 item instances, inventory, equipment, and ItemStackRequest/Response codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

// Read a Protocol 2225 NetworkItemStackDescriptor (v1.26.66):
// NetworkID(i16le), Count(u16le), Metadata(u32), HasNetID(bool), [StackNetID(zz32)], BlockRID(u32), UserData(ByteSlice).
fn read_item_instance(payload: const u8[:], at: i64) -> i32, u16, i64, bool {
    let nid, ok1 = binary::read_i16le(payload, at);
    if !ok1 { return 0, 0, at, false; }
    let cnt, ok2 = binary::read_u16le(payload, at + 2);
    if !ok2 { return 0, 0, at, false; }
    var off = at + 4;
    let _, nm, okm = codec::read_i32(payload, off); // MetadataValue
    if !okm { return 0, 0, off, false; }
    off += nm;
    if off >= payload.len { return 0, 0, off, false; }
    let has_nid = payload[off];
    off++;
    if has_nid != 0 {
        let _, nn, okn = codec::read_zigzag32(payload, off);
        if !okn { return 0, 0, off, false; }
        off += nn;
    }
    let _, nb, okb = codec::read_i32(payload, off); // BlockRuntimeID
    if !okb { return 0, 0, off, false; }
    off += nb;
    let ulen, nu, oku = codec::read_i32(payload, off); // itemUserData ByteSlice len
    if !oku || ulen < 0 || off + nu + ulen > payload.len {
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
    if damage > 0 {
        // itemUserData with Little-Endian NBT compound { "Damage": TAG_Int(damage) }:
        // [nbt_len=-1 (i16le)][nbt_ver=1 (u8)][TAG_Compound=10][root_name_len=0 (u16le)]
        // [TAG_Int=3][name_len=6 (u16le)]["Damage"][damage (i32le)][TAG_End=0]
        // [canBePlacedOn=0 (u32le)][canBreak=0 (u32le)]
        var ud: u8[>..] = [];
        binary::write_i16le(ud, -1);
        ud.push(1);
        ud.push(10); // TAG_Compound
        binary::write_u16le(ud, 0);
        ud.push(3);  // TAG_Int
        binary::write_u16le(ud, 6);
        ud.append("Damage");
        binary::write_i32le(ud, damage);
        ud.push(0);  // TAG_End
        binary::write_u32le(ud, 0);
        binary::write_u32le(ud, 0);
        codec::write_u32(out, ud.len as u32);
        out.append(ud);
    } else {
        // itemUserData when present (non-shield): [len=10][nbt_len=0 (i16le)][canBePlacedOn=0 (u32le)][canBreak=0 (u32le)]
        codec::write_u32(out, 10);
        binary::write_i16le(out, 0);
        binary::write_u32le(out, 0);
        binary::write_u32le(out, 0);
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
    var body: u8[>..] = [];
    codec::write_u32(body, window_id);
    let n = if item_ids.len < counts.len { item_ids.len } else { counts.len };
    codec::write_u32(body, n as u32);
    for i in n {
        let nid: i32 = if item_ids[i] != 0 && counts[i] > 0 { base_net_id + (i as i32) + 1 } else { 0 };
        let dmg: i32 = if i < damages.len && damages[i] > 0 { damages[i] } else { 0 };
        write_item_instance_damaged(body, item_ids[i], counts[i], nid, dmg);
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    body.push(0);
    body.push(0);
    // StorageItem: empty ItemInstance
    write_item_instance_damaged(body, 0, 0, 0, 0);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, body);
}

// Encode Bedrock InventoryContent (0x31) with real items and deterministic StackNetworkIDs (base_net_id + i + 1).
fn encode_inventory_content(
    out:         u8[>..]&,
    window_id:   u32,
    item_ids:    const u16[:],
    counts:      const u8[:],
    base_net_id: i32,
) {
    var empty_dmgs: i16[>..] = [];
    encode_inventory_content_damaged(out, window_id, item_ids, counts, empty_dmgs, base_net_id);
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
    var body: u8[>..] = [];
    // Protocol 2225 InventorySlotPacketPayload #0 Container Id is uint8 (1 byte).
    body.push(window_id as u8);
    codec::write_u32(body, slot);
    body.push(0); // Optional FullContainerName = absent
    body.push(0); // Optional StorageItem = absent
    write_item_instance_damaged(body, java_item_id, count, stack_net_id, damage);
    wrap_game_batch(out, PK_INVENTORY_SLOT, body);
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
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    write_item_instance_damaged(body, java_item_id, count, 0, damage);
    body.push(inv_slot);
    body.push(hotbar_slot);
    body.push(window_id);
    wrap_game_batch(out, PK_MOB_EQUIPMENT, body);
}

// Protocol 2225 MobEquipment (0x1F, v1.26.66 MobEquipmentPacketPayload):
//   EntityRuntimeID(VarUInt64), NewItem(ItemInstance), InventorySlot(u8), HotBarSlot(u8), WindowID(u8).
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

// Decode Bedrock MobEquipment (0x1F) trailing (hotbar_slot, window_id, ok).
fn decode_mob_equipment_slot(payload: const u8[:]) -> u8, u8, bool {
    if payload.len < 4 { return 0, 0, false; }
    let hotbar_slot = payload[payload.len - 2];
    let window_id = payload[payload.len - 1];
    return hotbar_slot, window_id, true;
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
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    write_item_instance(body, helm_id, if helm_id != 0 { 1 } else { 0 });
    write_item_instance(body, chest_id, if chest_id != 0 { 1 } else { 0 });
    write_item_instance(body, legs_id, if legs_id != 0 { 1 } else { 0 });
    write_item_instance(body, boots_id, if boots_id != 0 { 1 } else { 0 });
    write_item_instance(body, 0, 0); // Body (horse/wolf armor) = empty
    wrap_game_batch(out, PK_MOB_ARMOUR_EQUIPMENT, body);
}

const STACK_ACT_CRAFT_CREATIVE: u8 = 14;

struct StackSlotRef {
    container_id: u8  = 0,
    slot:         u8  = 0,
    stack_net_id: i32 = 0,
}

struct StackAction {
    kind:          u8           = 0,
    count:         u8           = 0,
    src:           StackSlotRef = StackSlotRef {},
    dst:           StackSlotRef = StackSlotRef {},
    recipe_net_id: u32          = 0,
    times_crafted: u8           = 0,
    results_slot:  u8           = 0,
}

struct StackRequest {
    request_id: i32               = 0,
    actions:    StackAction[..24] = [],
}

struct StackRespSlot {
    container_id: u8  = 0,
    slot:         u8  = 0,
    count:        u8  = 0,
    stack_net_id: i32 = 0,
}

fn read_stack_slot_ref(payload: const u8[:], pos: i64) -> StackSlotRef, i64, bool {
    var sr = StackSlotRef {};
    if pos + 2 > payload.len { return sr, pos, false; }
    sr.container_id = payload[pos];
    var p = pos + 1;
    let has_dyn = payload[p];
    p++;
    if has_dyn != 0 {
        if p + 4 > payload.len { return sr, p, false; }
        p += 4;
    }
    if p + 5 > payload.len { return sr, p, false; }
    sr.slot = payload[p];
    p++;
    sr.stack_net_id = binary::read_i32le(payload, p);
    p += 4;
    return sr, p, true;
}

fn skip_stack_req_item_descriptor_count(payload: const u8[:], pos: i64) -> i64, bool {
    var p = pos;
    let variant, nv, okv = codec::read_i32(payload, p);
    if !okv || p + nv >= payload.len { return p, false; }
    p += nv + 1; // variant + legacyID byte
    if variant == 0 {
        // InvalidItemDescriptor: empty
    } else if variant == 1 {
        // DefaultItemDescriptor: Name(string) + MetadataValue(Varint32)
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks { return p, false; }
        p += ns;
        let _, nm, okm = codec::read_zigzag32(payload, p);
        if !okm { return p, false; }
        p += nm;
    } else if variant == 2 {
        // MoLangItemDescriptor: Expression(string) + Version(i16le)
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks || p + ns + 2 > payload.len { return p, false; }
        p += ns + 2;
    } else if variant == 3 {
        // ItemTagItemDescriptor: Tag(string)
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks { return p, false; }
        p += ns;
    } else {
        return p, false;
    }
    if p + 2 > payload.len { return p, false; }
    p += 2; // Count(u16le)
    return p, true;
}

fn skip_stack_request_item(payload: const u8[:], pos: i64) -> i64, bool {
    var p = pos;
    let variant, nv, okv = codec::read_i32(payload, p);
    if !okv || p + nv >= payload.len { return p, false; }
    p += nv + 1; // variant + legacyVariant byte
    if variant != 0 {
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks { return p, false; }
        p += ns;
        let _, nm, okm = codec::read_zigzag32(payload, p);
        if !okm { return p, false; }
        p += nm;
    }
    if p + 2 > payload.len { return p, false; }
    p += 2; // Count(i16le)
    let _, nb, okb = codec::read_i32(payload, p); // BlockRuntimeID(Varuint32)
    if !okb { return p, false; }
    p += nb;
    let ulen, nu, oku = codec::read_i32(payload, p); // itemUserData ByteSlice
    if !oku || ulen < 0 || p + nu + ulen > payload.len { return p, false; }
    p += nu + ulen;
    return p, true;
}

// Decode Protocol 2225 ItemStackRequest (0x93, v1.26.66 ItemStackRequestPacketPayload):
//   Requests(Slice[ItemStackRequest]), each: RequestID(Varint32), Actions(Slice[variant+legacyID+body]),
//   FilterStrings(Slice[string]), FilterCause(i32le).
fn decode_single_item_stack_request(payload: const u8[:], at: i64) -> StackRequest, i64, bool {
    var req = StackRequest {};
    var p = at;
    let rid, n1, ok1 = codec::read_zigzag32(payload, p);
    if !ok1 { return req, p, false; }
    req.request_id = rid;
    p += n1;
    let act_cnt, n2, ok2 = codec::read_i32(payload, p);
    if !ok2 || act_cnt < 0 || act_cnt > 32 { return req, p, false; }
    p += n2;
    var parsed_all = true;
    for _ in act_cnt {
        let variant, na, oka = codec::read_i32(payload, p);
        if !oka || p + na >= payload.len {
            parsed_all = false;
            break;
        }
        p += na + 1; // skip variant + legacyID byte
        var aid: u8 = variant as u8;
        if variant >= 7 { aid = (variant + 2) as u8; }
        if aid == STACK_ACT_TAKE || aid == STACK_ACT_PLACE {
            if p >= payload.len {
                parsed_all = false;
                break;
            }
            let cnt = payload[p];
            p++;
            let src, ps, oks = read_stack_slot_ref(payload, p);
            if !oks {
                parsed_all = false;
                break;
            }
            let dst, pd, okd = read_stack_slot_ref(payload, ps);
            if !okd {
                parsed_all = false;
                break;
            }
            p = pd;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, count: cnt, src: src, dst: dst });
            }
        } else if aid == STACK_ACT_SWAP {
            let src, ps, oks = read_stack_slot_ref(payload, p);
            if !oks {
                parsed_all = false;
                break;
            }
            let dst, pd, okd = read_stack_slot_ref(payload, ps);
            if !okd {
                parsed_all = false;
                break;
            }
            p = pd;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, count: 0, src: src, dst: dst });
            }
        } else if aid == STACK_ACT_DROP {
            if p >= payload.len {
                parsed_all = false;
                break;
            }
            let cnt = payload[p];
            p++;
            let src, ps, oks = read_stack_slot_ref(payload, p);
            if !oks || ps >= payload.len {
                parsed_all = false;
                break;
            }
            p = ps + 1; // Randomly bool
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, count: cnt, src: src });
            }
        } else if aid == STACK_ACT_DESTROY || aid == STACK_ACT_CONSUME {
            if p >= payload.len {
                parsed_all = false;
                break;
            }
            let cnt = payload[p];
            p++;
            let src, ps, oks = read_stack_slot_ref(payload, p);
            if !oks {
                parsed_all = false;
                break;
            }
            p = ps;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, count: cnt, src: src });
            }
        } else if aid == STACK_ACT_CREATE {
            if p >= payload.len {
                parsed_all = false;
                break;
            }
            let rslot = payload[p];
            p++;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, results_slot: rslot });
            }
        } else if aid == STACK_ACT_CRAFT_RECIPE {
            let rnid, nr, okr = codec::read_i32(payload, p);
            if !okr || p + nr >= payload.len {
                parsed_all = false;
                break;
            }
            p += nr;
            let times = payload[p];
            p++;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, recipe_net_id: rnid as! u32, times_crafted: times });
            }
        } else if aid == STACK_ACT_CRAFT_RECIPE_AUTO {
            let rnid, nr, okr = codec::read_i32(payload, p);
            if !okr || p + nr >= payload.len {
                parsed_all = false;
                break;
            }
            p += nr;
            let times = payload[p];
            p++;
            let icnt, ni, oki = codec::read_i32(payload, p);
            if !oki || icnt < 0 || icnt > 32 {
                parsed_all = false;
                break;
            }
            p += ni;
            var ok_ing = true;
            for _ in icnt {
                let np, okn = skip_stack_req_item_descriptor_count(payload, p);
                if !okn { ok_ing = false; break; }
                p = np;
            }
            if !ok_ing {
                parsed_all = false;
                break;
            }
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, recipe_net_id: rnid as! u32, times_crafted: times });
            }
        } else if aid == STACK_ACT_CRAFT_CREATIVE {
            let cnid, nr, okr = codec::read_i32(payload, p);
            if !okr || p + nr >= payload.len {
                parsed_all = false;
                break;
            }
            p += nr;
            let times = payload[p];
            p++;
            if req.actions.len < 24 {
                req.actions.push(StackAction { kind: aid, recipe_net_id: cnid as! u32, times_crafted: times });
            }
        } else if aid == 19 || aid == STACK_ACT_CRAFT_RESULTS_DEPRECATED {
            let rcnt, nr, okr = codec::read_i32(payload, p);
            if !okr || rcnt < 0 || rcnt > 16 {
                parsed_all = false;
                break;
            }
            p += nr;
            var ok_res = true;
            for _ in rcnt {
                let np, okn = skip_stack_request_item(payload, p);
                if !okn { ok_res = false; break; }
                p = np;
            }
            if !ok_res || p >= payload.len {
                parsed_all = false;
                break;
            }
            p++; // TimesCrafted(u8)
        } else {
            parsed_all = false;
            break;
        }
    }
    if !parsed_all { return req, p, false; }
    // Skip FilterStrings slice + FilterCause(i32le)
    let fcnt, nf, okf = codec::read_i32(payload, p);
    if !okf || fcnt < 0 || fcnt > 32 { return req, p, false; }
    p += nf;
    for _ in fcnt {
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks { return req, p, false; }
        p += ns;
    }
    if p + 4 > payload.len { return req, p, false; }
    p += 4;
    return req, p, true;
}

fn decode_item_stack_requests(payload: const u8[:], out: StackRequest[>..]&) -> bool {
    let req_cnt, n0, ok0 = codec::read_i32(payload, 0);
    if !ok0 || req_cnt <= 0 || req_cnt > 16 { return false; }
    var p = n0;
    for _ in req_cnt {
        let req, next_p, ok_r = decode_single_item_stack_request(payload, p);
        if req.actions.len > 0 || ok_r {
            out.push(req);
        }
        if !ok_r { break; }
        p = next_p;
    }
    return out.len > 0;
}

// Encode Protocol 2225 ItemStackResponse (0x94, v1.26.66 ItemStackResponsePacketPayload) with Status=OK for one request.
fn encode_item_stack_response_ok(out: u8[>..]&, request_id: i32, slots: const StackRespSlot[:]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Responses count = 1
    body.push(0);              // Status = ItemStackResponseStatusOK (0)
    codec::write_zigzag32(body, request_id);
    if slots.len == 0 {
        body.push(0); // Optional[ContainerInfo] = absent
    } else {
        body.push(1); // Optional[ContainerInfo] = present
        // Group touched slots by container_id so each ContainerInfo appears once.
        var uniq_cids: u8[>..] = [];
        for sl in slots {
            var seen = false;
            for cid in uniq_cids {
                if cid == sl.container_id {
                    seen = true;
                    break;
                }
            }
            if !seen {
                uniq_cids.push(sl.container_id);
            }
        }
        codec::write_u32(body, uniq_cids.len as u32);
        for cid in uniq_cids {
            // FullContainerName: ContainerID(u8), Optional[DynamicContainerID]=0
            body.push(cid);
            body.push(0);
            var cnt: u32 = 0;
            for sl in slots {
                if sl.container_id == cid { cnt++; }
            }
            codec::write_u32(body, cnt);
            for sl in slots {
                if sl.container_id != cid { continue; }
                body.push(sl.slot);
                body.push(sl.slot); // HotbarSlot = Slot
                body.push(sl.count);
                if sl.stack_net_id > 0 {
                    body.push(1);
                    codec::write_zigzag32(body, sl.stack_net_id);
                } else {
                    body.push(0);
                }
                codec::write_string(body, ""); // CustomName = ""
                body.push(0);                  // Optional[FilteredCustomName] = absent
                codec::write_zigzag32(body, 0); // DurabilityCorrection = 0
            }
        }
    }
    wrap_game_batch(out, PK_ITEM_STACK_RESPONSE, body);
}

// Encode Protocol 2225 ItemStackResponse (0x94, gophertunnel v1.62.0) with Status=Error (1) for one request.
fn encode_item_stack_response_err(out: u8[>..]&, request_id: i32) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Responses count = 1
    body.push(1);              // Status = ItemStackResponseStatusError (1)
    codec::write_zigzag32(body, request_id);
    wrap_game_batch(out, PK_ITEM_STACK_RESPONSE, body);
}

// Decode Protocol 2225 BlockPickRequest (0x22, gophertunnel v1.62.0):
//   Position(x: ZigZag32, y: ZigZag32, z: ZigZag32), AddBlockNBT(bool), HotBarSlot(u8).
fn decode_block_pick_request(payload: const u8[:]) -> i32, i32, i32, bool, u8, bool {
    var off: i64 = 0;
    let bx, n1, ok1 = codec::read_zigzag32(payload, off);
    if !ok1 { return 0, 0, 0, false, 0, false; }
    off += n1;
    let by, n2, ok2 = codec::read_zigzag32(payload, off);
    if !ok2 { return 0, 0, 0, false, 0, false; }
    off += n2;
    let bz, n3, ok3 = codec::read_zigzag32(payload, off);
    if !ok3 { return 0, 0, 0, false, 0, false; }
    off += n3;
    if off + 2 > payload.len { return 0, 0, 0, false, 0, false; }
    let add_user_data = payload[off] != 0;
    let hotbar_slot = payload[off + 1];
    return bx, by, bz, add_user_data, hotbar_slot, true;
}
