// Bedrock Edition Protocol 2225 InventoryTransaction (0x1E) decoder.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.entities_items;

const INV_ACT_SRC_CONTAINER: i32 = 0;
const INV_ACT_SRC_WORLD:     i32 = 2;
const INV_ACT_SRC_CREATIVE:  i32 = 3;
const INV_TX_MAX_ACTIONS:    i32 = 16;

struct InvAction {
    source_type: i32  = 0,
    has_window:  bool = false,
    window_id:   i32  = 0,
    slot:        i32  = 0,
    old_net_id:  i32  = 0,
    old_count:   u16  = 0,
    new_net_id:  i32  = 0,
    new_count:   u16  = 0,
}

struct InvTx {
    legacy_id:             i32             = 0,
    tx_type:               i32             = 0, // 0=Normal, 1=Mismatch, 2=UseItem, 3=UseItemOnEntity, 4=ReleaseItem
    action_type:           i32             = 0, // UseItem: 0=Place, 1=Use, 2=Destroy, 3=UseAsAttack; UseItemOnEntity: 0=Interact, 1=Attack, 2=ItemInteract
    bx:                    i32             = 0,
    by:                    i32             = 0,
    bz:                    i32             = 0,
    face:                  i32             = 0,
    hotbar_slot:           i32             = 0,
    hand:                  u8              = 0, // Protocol 2225 HandSlot (0=Mainhand, 1=Offhand)
    target_block_id:       u32             = 0,
    client_prediction:     u8              = 0,
    client_cooldown_state: u8              = 0,
    target_runtime:        u64             = 0,
    item_net_id:           i32             = 0,
    item_count:            u16             = 0,
    from_x:                f32             = 0.0,
    from_y:                f32             = 0.0,
    from_z:                f32             = 0.0,
    click_x:               f32             = 0.0,
    click_y:               f32             = 0.0,
    click_z:               f32             = 0.0,
    has_actor_tail:        bool            = false,
    actions:               InvAction[..16] = [],
}

// Decode Protocol 2225 Bedrock InventoryTransaction (0x1E, v1.26.66 InventoryTransactionPacketPayload) for
// Normal/Mismatch (drops & container transfers), UseItem, UseItemOnEntity, and ReleaseItem.
fn decode_inventory_transaction(payload: const u8[:]) -> InvTx, bool {
    var tx = InvTx {};
    let legacy_id, n1, ok1 = codec::read_zigzag32(payload, 0);
    if !ok1 { return tx, false; }
    tx.legacy_id = legacy_id;
    var off = n1;
    if off >= payload.len { return tx, false; }
    let has_legacy = payload[off];
    off++;
    if has_legacy != 0 {
        let lcnt, nl, okl = codec::read_i32(payload, off);
        if !okl || lcnt < 0 || lcnt > 64 { return tx, false; }
        off += nl;
        for _ in lcnt {
            if off >= payload.len { return tx, false; }
            off++; // ContainerID (u8)
            let slen, ns, oks = codec::read_i32(payload, off);
            if !oks || slen < 0 || off + ns + slen > payload.len { return tx, false; }
            off += ns + slen;
        }
    }
    let tx_type, n2, ok2 = codec::read_i32(payload, off);
    if !ok2 { return tx, false; }
    off += n2;
    tx.tx_type = tx_type;
    let act_cnt, n3, ok3 = codec::read_i32(payload, off);
    if !ok3 || act_cnt < 0 || act_cnt > INV_TX_MAX_ACTIONS { return tx, false; }
    off += n3;
    for _ in act_cnt {
        let src_type, ns1, oks1 = codec::read_i32(payload, off);
        if !oks1 { return tx, false; }
        off += ns1;
        if off >= payload.len { return tx, false; }
        let has_win = payload[off] != 0;
        off++;
        var win_id: i32 = 0;
        if has_win {
            if off >= payload.len { return tx, false; }
            win_id = payload[off] as! i8;
            off++;
        }
        if off >= payload.len { return tx, false; }
        let has_flags = payload[off] != 0;
        off++;
        if has_flags {
            let _, nf, okf = codec::read_i32(payload, off);
            if !okf { return tx, false; }
            off += nf;
        }
        let islot, nsl, oksl = codec::read_i32(payload, off);
        if !oksl { return tx, false; }
        off += nsl;
        let old_id, old_cnt, off_old, ok_old = read_item_instance(payload, off);
        if !ok_old { return tx, false; }
        off = off_old;
        let new_id, new_cnt, off_new, ok_new = read_item_instance(payload, off);
        if !ok_new { return tx, false; }
        off = off_new;
        if tx.actions.len < 16 {
            tx.actions.push(InvAction {
                source_type: src_type,
                has_window:  has_win,
                window_id:   win_id,
                slot:        islot,
                old_net_id:  old_id,
                old_count:   old_cnt,
                new_net_id:  new_id,
                new_count:   new_cnt,
            });
        }
    }

    if tx_type == INV_TX_NORMAL || tx_type == INV_TX_MISMATCH {
        // NormalTransactionData / MismatchTransactionData: no extra trailing fields
        return tx, true;
    }
    if tx_type == INV_TX_USE_ITEM {
        // Protocol 2225 ItemUseInventoryTransaction (v1.26.66):
        // #1 ActionType(zz32), #2 TriggerType(u8), #3 Position(3*zz32), #4 Face(u8), #5 Slot(zz32),
        // #6 Hand(u8), #7 Item(NetworkItemStackDescriptor), #8 FromPos(Vec3), #9 ClickPos(Vec3),
        // #10 TargetBlockId(u32), #11 ClientInteractPrediction(u8), #12 ClientCooldownState(u8).
        let action, m1, o1 = codec::read_zigzag32(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        if off >= payload.len { return tx, false; }
        off++; // TriggerType (u8)
        let bx, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let by, m3, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        let bz, m4, o4 = codec::read_zigzag32(payload, off);
        if !o4 { return tx, false; }
        off += m4;
        if off >= payload.len { return tx, false; }
        let face = payload[off] as i32;
        off++;
        let hslot, m6, o6 = codec::read_zigzag32(payload, off);
        if !o6 { return tx, false; }
        off += m6;
        tx.action_type = action;
        tx.bx = bx;
        tx.by = by;
        tx.bz = bz;
        tx.face = face;
        tx.hotbar_slot = hslot;
        if off < payload.len {
            tx.hand = payload[off];
            off++;
            let _, _, off_it, ok_it = read_item_instance(payload, off);
            if ok_it && off_it + 24 <= payload.len {
                off = off_it + 24; // FromPosition(12B) + ClickPosition(12B)
                let tbid, ntbid, oktb = codec::read_i32(payload, off);
                if oktb {
                    tx.target_block_id = tbid as! u32;
                    off += ntbid;
                    if off < payload.len {
                        tx.client_prediction = payload[off];
                        off++;
                    }
                    if off < payload.len {
                        tx.client_cooldown_state = payload[off];
                        off++;
                    }
                }
            }
        }
        return tx, true;
    }
    if tx_type == INV_TX_USE_ITEM_ON_ACTOR {
        // Protocol 2225 ItemUseOnActorInventoryTransaction (v1.26.66):
        // #1 TargetEntityRuntimeID(VarUInt64), #2 ActionType(zz32), #3 HotBarSlot(zz32),
        // #4 Hand(u8), #5 Item(NetworkItemStackDescriptor), #6 PlayerPos(Vec3), #7 ClickPos(Vec3).
        let target, m1, o1 = codec::read_i64(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let action, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let hslot, m3, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        if off >= payload.len { return tx, false; }
        tx.hand = payload[off];
        off++;
        tx.target_runtime = target as! u64;
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        if off < payload.len {
            let item_id, item_cnt, off_it, ok_it = read_item_instance(payload, off);
            if !ok_it { return tx, false; }
            if off_it + 24 > payload.len { return tx, false; }
            let fx, ok_fx = binary::read_f32le(payload, off_it);
            let fy, ok_fy = binary::read_f32le(payload, off_it + 4);
            let fz, ok_fz = binary::read_f32le(payload, off_it + 8);
            let cx, ok_cx = binary::read_f32le(payload, off_it + 12);
            let cy, ok_cy = binary::read_f32le(payload, off_it + 16);
            let cz, ok_cz = binary::read_f32le(payload, off_it + 20);
            if !ok_fx || !ok_fy || !ok_fz || !ok_cx || !ok_cy || !ok_cz { return tx, false; }
            if !is_finite(fx) || !is_finite(fy) || !is_finite(fz) || !is_finite(cx) || !is_finite(cy) || !is_finite(cz) { return tx, false; }
            off = off_it + 24;
            if off != payload.len { return tx, false; }
            tx.item_net_id = item_id;
            tx.item_count = item_cnt;
            tx.from_x = fx;
            tx.from_y = fy;
            tx.from_z = fz;
            tx.click_x = cx;
            tx.click_y = cy;
            tx.click_z = cz;
            tx.has_actor_tail = true;
        }
        return tx, true;
    }
    if tx_type == INV_TX_RELEASE_ITEM {
        // Protocol 2225 ItemReleaseInventoryTransaction:
        // ActionType(zz32), HotBarSlot(zz32), ItemInHand(ItemInstance), HeadPosition(3*f32le), Hand(u8)
        let action, m1, o1 = codec::read_zigzag32(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let hslot, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        if off < payload.len {
            let _, _, off_item, ok_item = read_item_instance(payload, off);
            if ok_item {
                off = off_item;
                if off + 12 < payload.len {
                    off += 12; // HeadPosition (3x f32le)
                    tx.hand = payload[off];
                    off++;
                }
            }
        }
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    return tx, false;
}
