// Bedrock Edition Protocol 2225 ItemStackRequest (0x93) & ItemStackResponse (0x94) codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

const STACK_REQ_MAX_REQUESTS: i32 = 16;
const STACK_REQ_MAX_ACTIONS:  i32 = 24;
const STACK_REQ_MAX_INGRED:   i32 = 32;
const STACK_REQ_MAX_RESULTS:  i32 = 16;
const STACK_REQ_MAX_FILTERS:  i32 = 32;
const STACK_REQ_MAX_USERDATA: i32 = 65536;

struct StackSlotRef {
    container_id: u8  = 0,
    slot:         u8  = 0,
    stack_net_id: i32 = 0,
}

struct StackAction {
    kind:                 u8           = 0,
    count:                u8           = 0,
    src:                  StackSlotRef = StackSlotRef {},
    dst:                  StackSlotRef = StackSlotRef {},
    recipe_net_id:        u32          = 0,
    times_crafted:        u8           = 0,
    results_slot:         u8           = 0,
    hotbar_slot:          i32          = 0,
    predicted_durability: i32          = 0,
    primary_effect:       i32          = 0,
    secondary_effect:     i32          = 0,
    repair_cost:          i32          = 0,
    pattern_id:           u8[..64]     = "",
}

struct StackRequest {
    request_id: i32               = 0,
    actions:    StackAction[..24] = [],
}

struct StackRespSlot {
    container_id:          u8  = 0,
    slot:                  u8  = 0,
    count:                 u8  = 0,
    stack_net_id:          i32 = 0,
    durability_correction: i32 = 0,
}

fn read_stack_slot_ref(payload: const u8[:], pos: i64) -> StackSlotRef, i64, bool {
    var sr = StackSlotRef {};
    if pos < 0 || pos + 2 > payload.len { return sr, pos, false; }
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
    let snid, oksn = binary::read_i32le(payload, p);
    if !oksn { return sr, p, false; }
    sr.stack_net_id = snid;
    p += 4;
    return sr, p, true;
}

fn skip_stack_req_item_descriptor_count(payload: const u8[:], pos: i64) -> i64, bool {
    if pos < 0 || pos >= payload.len { return pos, false; }
    var p = pos;
    let variant, nv, okv = codec::read_i32(payload, p);
    if !okv || variant < 0 || p + nv >= payload.len { return p, false; }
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
    if pos < 0 || pos >= payload.len { return pos, false; }
    var p = pos;
    let variant, nv, okv = codec::read_i32(payload, p);
    if !okv || variant < 0 || p + nv >= payload.len { return p, false; }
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
    if !oku || ulen < 0 || ulen > STACK_REQ_MAX_USERDATA || p + nu + ulen > payload.len { return p, false; }
    p += nu + ulen;
    return p, true;
}

// Decode Protocol 2225 ItemStackRequest (0x93, v1.26.66 ItemStackRequestPacketPayload):
//   Requests(Slice[ItemStackRequest]), each: RequestID(Varint32), Actions(Slice[variant+legacyID+body]),
//   FilterStrings(Slice[string]), FilterCause(i32le).
fn decode_single_item_stack_request_into(payload: const u8[:], at: i64, out_req: StackRequest&) -> i64, bool {
    out_req.request_id = 0;
    out_req.actions.clear();
    if at < 0 || at >= payload.len { return at, false; }
    var p = at;
    let rid, n1, ok1 = codec::read_zigzag32(payload, p);
    if !ok1 { return p, false; }
    out_req.request_id = rid;
    p += n1;
    let act_cnt, n2, ok2 = codec::read_i32(payload, p);
    if !ok2 || act_cnt < 0 || act_cnt > STACK_REQ_MAX_ACTIONS { return p, false; }
    p += n2;
    var parsed_all = true;
    for _ in act_cnt {
        if p < 0 || p >= payload.len {
            parsed_all = false;
            break;
        }
        let variant, na, oka = codec::read_i32(payload, p);
        if !oka || variant < 0 || variant > 253 || p + na >= payload.len {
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, count: cnt, src: src, dst: dst });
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, count: 0, src: src, dst: dst });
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, count: cnt, src: src });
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, count: cnt, src: src });
            }
        } else if aid == STACK_ACT_CREATE {
            if p >= payload.len {
                parsed_all = false;
                break;
            }
            let rslot = payload[p];
            p++;
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, results_slot: rslot });
            }
        } else if aid == STACK_ACT_LAB_TABLE_COMBINE {
            // Empty action body in Protocol 2225.
        } else if aid == STACK_ACT_BEACON_PAYMENT {
            let primary_effect, n1b, ok1b = codec::read_zigzag32(payload, p);
            if !ok1b {
                parsed_all = false;
                break;
            }
            p += n1b;
            let secondary_effect, n2b, ok2b = codec::read_zigzag32(payload, p);
            if !ok2b {
                parsed_all = false;
                break;
            }
            p += n2b;
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction {
                    kind:             STACK_ACT_BEACON_PAYMENT,
                    primary_effect:   primary_effect,
                    secondary_effect: secondary_effect,
                });
            }
        } else if aid == STACK_ACT_MINE_BLOCK {
            // Protocol 2225 ItemStackRequestMineBlockAction (ScreenHUDMineBlock = 11):
            // Slot(ZigZag32), PredictedDurability(ZigZag32), NetIdVariant(i32le).
            let hslot, nhs, okhs = codec::read_zigzag32(payload, p);
            if !okhs {
                parsed_all = false;
                break;
            }
            p += nhs;
            let pred_dur, npd, okpd = codec::read_zigzag32(payload, p);
            if !okpd || p + npd + 4 > payload.len {
                parsed_all = false;
                break;
            }
            p += npd;
            let snid, oksn = binary::read_i32le(payload, p);
            if !oksn {
                parsed_all = false;
                break;
            }
            p += 4;
            if out_req.actions.len < 24 {
                let s_u8: u8 = if hslot >= 0 && hslot <= 255 { hslot as u8 } else { 255 };
                out_req.actions.push(StackAction {
                    kind:                 aid,
                    src:                  StackSlotRef { container_id: CONTAINER_HOTBAR, slot: s_u8, stack_net_id: snid },
                    hotbar_slot:          hslot,
                    predicted_durability: pred_dur,
                });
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, recipe_net_id: rnid as! u32, times_crafted: times });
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
            if !oki || icnt < 0 || icnt > STACK_REQ_MAX_INGRED {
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, recipe_net_id: rnid as! u32, times_crafted: times });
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
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction { kind: aid, recipe_net_id: cnid as! u32, times_crafted: times });
            }
        } else if aid == STACK_ACT_CRAFT_RECIPE_OPTIONAL {
            let _, nr, okr = codec::read_i32(payload, p);
            if !okr || p + nr + 4 > payload.len {
                parsed_all = false;
                break;
            }
            p += nr + 4; // RecipeNetId(Varuint32) + FilteredStringIndex(i32le)
        } else if aid == STACK_ACT_CRAFT_GRINDSTONE {
            if p + 5 > payload.len {
                parsed_all = false;
                break;
            }
            let rnid, okrn = binary::read_i32le(payload, p);
            if !okrn {
                parsed_all = false;
                break;
            }
            p += 4;
            let times = payload[p];
            p++;
            let repair_cost, nc, okc = codec::read_zigzag32(payload, p);
            if !okc {
                parsed_all = false;
                break;
            }
            p += nc;
            if out_req.actions.len < 24 {
                out_req.actions.push(StackAction {
                    kind:          STACK_ACT_CRAFT_GRINDSTONE,
                    recipe_net_id: rnid as! u32,
                    times_crafted: times,
                    repair_cost:   repair_cost,
                });
            }
        } else if aid == STACK_ACT_CRAFT_LOOM || aid == STACK_ACT_CRAFT_RESERVED {
            let pat_raw, ns, oks = codec::read_string(payload, p, 256);
            if !oks || p + ns >= payload.len {
                parsed_all = false;
                break;
            }
            p += ns;
            let times = payload[p];
            p++;
            if aid == STACK_ACT_CRAFT_LOOM && out_req.actions.len < 24 {
                var pattern_id: u8[..64] = "";
                let copy_len = if pat_raw.len < 64 { pat_raw.len } else { 64 };
                for k in copy_len { pattern_id.push(pat_raw[k]); }
                out_req.actions.push(StackAction {
                    kind:          STACK_ACT_CRAFT_LOOM,
                    pattern_id:    pattern_id,
                    times_crafted: times,
                });
            }
        } else if aid == STACK_ACT_CRAFT_RESULTS_DEPRECATED_ALT {
            // CraftNonImplementedDeprecated (19): empty body in Protocol 2225.
        } else if aid == STACK_ACT_CRAFT_RESULTS_DEPRECATED {
            let rcnt, nr, okr = codec::read_i32(payload, p);
            if !okr || rcnt < 0 || rcnt > STACK_REQ_MAX_RESULTS {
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
    if !parsed_all { return p, false; }
    // Skip FilterStrings slice + FilterCause(i32le)
    if p < 0 || p >= payload.len { return p, false; }
    let fcnt, nf, okf = codec::read_i32(payload, p);
    if !okf || fcnt < 0 || fcnt > STACK_REQ_MAX_FILTERS { return p, false; }
    p += nf;
    for _ in fcnt {
        let _, ns, oks = codec::read_string(payload, p, 256);
        if !oks { return p, false; }
        p += ns;
    }
    if p + 4 > payload.len { return p, false; }
    p += 4;
    return p, true;
}

fn decode_single_item_stack_request(payload: const u8[:], at: i64) -> StackRequest, i64, bool {
    var req = StackRequest {};
    let next_p, ok = decode_single_item_stack_request_into(payload, at, req);
    return req, next_p, ok;
}

fn decode_item_stack_requests(payload: const u8[:], out: StackRequest[>..]&) -> bool {
    out.clear();
    if payload.len == 0 { return false; }
    let req_cnt, n0, ok0 = codec::read_i32(payload, 0);
    if !ok0 || req_cnt <= 0 || req_cnt > STACK_REQ_MAX_REQUESTS { return false; }
    var p = n0;
    for _ in req_cnt {
        if p < 0 || p >= payload.len {
            out.clear();
            return false;
        }
        let slot_idx = out.len;
        out.push(StackRequest {});
        let next_p, ok_r = decode_single_item_stack_request_into(payload, p, out[slot_idx]);
        if !ok_r || next_p <= p {
            out.clear();
            return false;
        }
        p = next_p;
    }
    return out.len > 0;
}

// Encode Protocol 2225 ItemStackResponse (0x94, v1.26.66 ItemStackResponsePacketPayload) with Status=OK for one request.
fn encode_item_stack_response_ok(out: u8[>..]&, request_id: i32, slots: const StackRespSlot[:]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Responses count = 1
    body.push(STACK_RESP_STATUS_OK);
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
                if sl.count > 0 && sl.stack_net_id > 0 {
                    body.push(1);
                    codec::write_zigzag32(body, sl.stack_net_id);
                } else {
                    body.push(0);
                }
                codec::write_string(body, ""); // CustomName = ""
                body.push(0);                  // Optional[FilteredCustomName] = absent
                var dur_corr = sl.durability_correction;
                if dur_corr < -32768 { dur_corr = -32768; }
                if dur_corr > 32767 { dur_corr = 32767; }
                codec::write_zigzag32(body, dur_corr);
            }
        }
    }
    wrap_game_batch(out, PK_ITEM_STACK_RESPONSE, body);
}

// Encode Protocol 2225 ItemStackResponse (0x94, v1.26.66) with Status=Error (1) for one request.
fn encode_item_stack_response_err(out: u8[>..]&, request_id: i32) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Responses count = 1
    body.push(STACK_RESP_STATUS_ERROR);
    codec::write_zigzag32(body, request_id);
    body.push(0); // Optional[ContainerInfo] = absent (always written in Cereal v1.26.66)
    wrap_game_batch(out, PK_ITEM_STACK_RESPONSE, body);
}
