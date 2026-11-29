// Bedrock Edition Protocol 2225 item instances, inventory, equipment, and ItemStackRequest/Response codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

// Read a Protocol 2225 ItemInstance (gophertunnel v1.62.0):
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

// Write a Protocol 2225 ItemInstance with optional StackNetworkID (gophertunnel v1.62.0).
fn write_item_instance_net(out: u8[>..]&, java_item_id: u16, count: u8, stack_net_id: i32) {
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
    // itemUserData when present (non-shield): [len=10][nbt_len=0 (i16le)][canBePlacedOn=0 (u32le)][canBreak=0 (u32le)]
    codec::write_u32(out, 10);
    binary::write_i16le(out, 0);
    binary::write_u32le(out, 0);
    binary::write_u32le(out, 0);
}

// Write a Protocol 2225 ItemInstance (NetworkID i16le, Count u16le, Metadata u32, HasNetID bool, BlockRID u32, UserData).
fn write_item_instance(out: u8[>..]&, java_item_id: u16, count: u8) {
    write_item_instance_net(out, java_item_id, count, 0);
}

// Encode Bedrock InventoryContent (0x31) with real items and deterministic StackNetworkIDs (base_net_id + i + 1).
fn encode_inventory_content(
    out:         u8[>..]&,
    window_id:   u32,
    item_ids:    const u16[:],
    counts:      const u8[:],
    base_net_id: i32,
) {
    var body: u8[>..] = [];
    codec::write_u32(body, window_id);
    let n = if item_ids.len < counts.len { item_ids.len } else { counts.len };
    codec::write_u32(body, n as u32);
    for i in n {
        let nid: i32 = if item_ids[i] != 0 && counts[i] > 0 { base_net_id + (i as i32) + 1 } else { 0 };
        write_item_instance_net(body, item_ids[i], counts[i], nid);
    }
    // FullContainerName: ContainerID(u8) + DynamicContainerID Optional(0)
    body.push(0);
    body.push(0);
    // StorageItem: empty ItemInstance
    write_item_instance_net(body, 0, 0, 0);
    wrap_game_batch(out, PK_INVENTORY_CONTENT, body);
}

// Encode Bedrock InventorySlot (0x32) to sync a single player inventory slot.
fn encode_inventory_slot(out: u8[>..]&, window_id: u32, slot: u32, java_item_id: u16, count: u8) {
    var body: u8[>..] = [];
    codec::write_u32(body, window_id);
    codec::write_u32(body, slot);
    body.push(0); // Optional FullContainerName = absent
    body.push(0); // Optional StorageItem = absent
    write_item_instance(body, java_item_id, count);
    wrap_game_batch(out, PK_INVENTORY_SLOT, body);
}

// Protocol 2225 MobEquipment (0x1F, gophertunnel v1.62.0):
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
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    write_item_instance(body, java_item_id, count);
    body.push(inv_slot);
    body.push(hotbar_slot);
    body.push(window_id);
    wrap_game_batch(out, PK_MOB_EQUIPMENT, body);
}

// Decode Bedrock MobEquipment (0x1F) trailing (hotbar_slot, window_id, ok).
fn decode_mob_equipment_slot(payload: const u8[:]) -> u8, u8, bool {
    if payload.len < 4 { return 0, 0, false; }
    let hotbar_slot = payload[payload.len - 2];
    let window_id = payload[payload.len - 1];
    return hotbar_slot, window_id, true;
}

// Protocol 2225 MobArmourEquipment (0x20, gophertunnel v1.62.0):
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

struct StackSlotRef {
    container_id: u8  = 0,
    slot:         u8  = 0,
    stack_net_id: i32 = 0,
}

struct StackAction {
    kind:  u8           = 0,
    count: u8           = 0,
    src:   StackSlotRef = StackSlotRef {},
    dst:   StackSlotRef = StackSlotRef {},
}

struct StackRequest {
    request_id: i32              = 0,
    actions:    StackAction[..8] = [],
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

// Decode Protocol 2225 ItemStackRequest (0x93, gophertunnel v1.62.0):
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
    if !ok2 || act_cnt < 0 || act_cnt > 16 { return req, p, false; }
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
            if req.actions.len < 8 {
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
            if req.actions.len < 8 {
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
            if req.actions.len < 8 {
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
            if req.actions.len < 8 {
                req.actions.push(StackAction { kind: aid, count: cnt, src: src });
            }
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

// Encode Protocol 2225 ItemStackResponse (0x94, gophertunnel v1.62.0) with Status=OK for one request.
fn encode_item_stack_response_ok(out: u8[>..]&, request_id: i32, slots: const StackRespSlot[:]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Responses count = 1
    body.push(0);              // Status = ItemStackResponseStatusOK (0)
    codec::write_zigzag32(body, request_id);
    if slots.len == 0 {
        body.push(0); // Optional[ContainerInfo] = absent
    } else {
        body.push(1); // Optional[ContainerInfo] = present
        // Emit one container entry per touched slot (valid per gophertunnel/Bedrock spec)
        codec::write_u32(body, slots.len as u32);
        for sl in slots {
            // FullContainerName: ContainerID(u8), Optional[DynamicContainerID]=0
            body.push(sl.container_id);
            body.push(0);
            // SlotInfo count = 1
            codec::write_u32(body, 1);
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
    wrap_game_batch(out, PK_ITEM_STACK_RESPONSE, body);
}
