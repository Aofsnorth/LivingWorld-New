// Bedrock Edition Protocol 2225 entity, movement, attributes, text, and input codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

fn encode_text(out: u8[>..]&, text_type: u8, source: const u8[:], message: const u8[:]) {
    var body: u8[>..] = [];
    body.push(0); // NeedsTranslation = false
    let tt:  u8 = if text_type == 5 { 6 } else { text_type }; // normalize system=6 in 2225
    let cat: u8 = if tt == 1 || tt == 7 || tt == 8 { 1 } else { 0 };
    body.push(cat);
    body.push(tt);
    if cat == 1 {
        codec::write_string(body, source);
    }
    codec::write_string(body, if message.len > 0 { message } else { " " });
    codec::write_string(body, ""); // XUID
    codec::write_string(body, ""); // PlatformChatID
    body.push(0); // FilteredMessage Optional = absent
    wrap_game_batch(out, PK_TEXT, body);
}

// Decode Protocol 2225 incoming Text (0x09) message.
fn decode_text(payload: const u8[:]) -> const u8[:], bool {
    if payload.len < 4 { return "", false; }
    // Protocol 2225: [NeedsTranslation(1)][CategoryType(1)][TextType(1)][Source?][Message]
    let cat = payload[1];
    var off: i64 = 3;
    if cat == 1 {
        let _, n1, ok1 = codec::read_string(payload, off, 256);
        if !ok1 { return "", false; }
        off += n1;
    }
    let msg, _, ok2 = codec::read_string(payload, off, 512);
    if ok2 && msg.len > 0 { return msg, true; }
    // Legacy fallback: [TextType][NeedsTranslation][Message]
    let lmsg, _, lok = codec::read_string(payload, 2, 512);
    return lmsg, lok;
}

// Exact Protocol 2225 MovePlayer (0x13) with Optional[TeleportData] before Tick.
fn encode_move_player_tick(out: u8[>..]&, runtime_id: u64, x: f32, y: f32, z: f32, pitch: f32, yaw: f32, on_ground: bool, tick: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw); // head yaw
    body.push(0); // mode = normal
    body.push(if on_ground { 1 } else { 0 });
    codec::write_i64(body, 0); // ridden entity runtime id
    body.push(0); // Optional[TeleportData] = absent
    codec::write_i64(body, tick as! i64); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, body);
}

fn encode_move_player(out: u8[>..]&, runtime_id: u64, x: f32, y: f32, z: f32, pitch: f32, yaw: f32, on_ground: bool) {
    encode_move_player_tick(out, runtime_id, x, y, z, pitch, yaw, on_ground, 0);
}

fn encode_move_player_teleport(out: u8[>..]&, runtime_id: u64, x: f32, eye_y: f32, z: f32, pitch: f32, yaw: f32) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, x);
    binary::write_f32le(body, eye_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw);
    body.push(2); // MoveModeTeleport = 2
    body.push(1); // OnGround = true
    codec::write_i64(body, 0);
    body.push(1); // Optional[TeleportData] = present
    binary::write_i32le(body, 3); // TeleportCauseCommand = 3
    binary::write_i32le(body, 0); // TeleportSourceEntityType = 0
    codec::write_i64(body, 0); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, body);
}

fn encode_remove_actor(out: u8[>..]&, unique_id: i64) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, unique_id);
    wrap_game_batch(out, PK_REMOVE_ACTOR, body);
}

fn encode_set_time(out: u8[>..]&, daytime: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, daytime);
    wrap_game_batch(out, PK_SET_TIME, body);
}

// Protocol 2225 UpdateBlock (0x15): BlockPos uses ZigZag32 for X, Y, AND Z!

fn encode_respawn(out: u8[>..]&, x: f32, y: f32, z: f32, state: u8, runtime_id: u64) {
    var body: u8[>..] = [];
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(state);
    codec::write_i64(body, runtime_id as! i64);
    wrap_game_batch(out, PK_RESPAWN, body);
}

// Encode a Bedrock SubChunk (version 8, 1 storage layer, 8-bit palette words or 0-bit uniform).

fn encode_update_attributes(
    out:        u8[>..]&,
    runtime_id: u64,
    health:     f32,
    max_health: f32,
    food:       i32,
    saturation: f32,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_u32(body, 4); // 4 attributes: health, movement, hunger, saturation

    // 1. minecraft:health
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, health);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, max_health);
    binary::write_f32le(body, max_health);
    codec::write_string(body, "minecraft:health");
    codec::write_u32(body, 0);

    // 2. minecraft:movement (0.1 default walking speed)
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 3.4028235e38);
    binary::write_f32le(body, 0.1);
    codec::write_string(body, "minecraft:movement");
    codec::write_u32(body, 0);

    // 3. minecraft:player.hunger
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, food);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 20.0);
    codec::write_string(body, "minecraft:player.hunger");
    codec::write_u32(body, 0);

    // 4. minecraft:player.saturation
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, saturation);
    binary::write_f32le(body, 0.0);
    binary::write_f32le(body, 20.0);
    binary::write_f32le(body, 5.0);
    codec::write_string(body, "minecraft:player.saturation");
    codec::write_u32(body, 0);

    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_UPDATE_ATTRIBUTES, body);
}

// Encode Bedrock LevelEvent (0x19) — used for weather (3001=start rain, 3002=start thunder, 3003=stop rain, 3004=stop thunder).
fn encode_level_event(out: u8[>..]&, event_id: i32, x: f32, y: f32, z: f32, data: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, event_id);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    codec::write_zigzag32(body, data);
    wrap_game_batch(out, PK_LEVEL_EVENT, body);
}

const INV_ACT_SRC_CONTAINER: i32 = 0;
const INV_ACT_SRC_WORLD:     i32 = 2;
const INV_ACT_SRC_CREATIVE:  i32 = 3;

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
    legacy_id:      i32             = 0,
    tx_type:        i32             = 0, // 0=Normal, 1=Mismatch, 2=UseItem, 3=UseItemOnEntity, 4=ReleaseItem
    action_type:    i32             = 0, // UseItem: 0=ClickBlock/Place, 1=ClickAir, 2=BreakBlock; UseItemOnEntity: 0=Interact, 1=Attack
    bx:             i32             = 0,
    by:             i32             = 0,
    bz:             i32             = 0,
    face:           i32             = 0,
    hotbar_slot:    i32             = 0,
    hand:           u8              = 0, // Protocol 2225 Hand (0=Mainhand, 1=Offhand)
    target_runtime: u64             = 0,
    actions:        InvAction[..16] = [],
}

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

// Decode Protocol 2225 Bedrock InventoryTransaction (0x1E, gophertunnel v1.62.0) for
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
    if !ok3 || act_cnt < 0 || act_cnt > 64 { return tx, false; }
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

    if tx_type == 0 || tx_type == 1 {
        // NormalTransactionData / MismatchTransactionData: no extra trailing fields
        return tx, true;
    }
    if tx_type == 2 {
        // Protocol 2225 UseItemTransactionData:
        // ActionType(zz32), TriggerType(u8), BlockPos(3*zz32), BlockFace(u8), HotBarSlot(zz32), ...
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
        let hslot, _, o6 = codec::read_zigzag32(payload, off);
        if !o6 { return tx, false; }
        tx.action_type = action;
        tx.bx = bx;
        tx.by = by;
        tx.bz = bz;
        tx.face = face;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    if tx_type == 3 {
        // Protocol 2225 ItemUseOnActorInventoryTransaction:
        // TargetEntityRuntimeID(u64), ActionType(zz32), HotBarSlot(zz32), Hand(u8), ...
        let target, m1, o1 = codec::read_i64(payload, off);
        if !o1 { return tx, false; }
        off += m1;
        let action, m2, o2 = codec::read_zigzag32(payload, off);
        if !o2 { return tx, false; }
        off += m2;
        let hslot, m3, o3 = codec::read_zigzag32(payload, off);
        if !o3 { return tx, false; }
        off += m3;
        if off < payload.len {
            tx.hand = payload[off];
            off++;
        }
        tx.target_runtime = target as! u64;
        tx.action_type = action;
        tx.hotbar_slot = hslot;
        return tx, true;
    }
    if tx_type == 4 {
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

struct BlockAction {
    action: i32 = 0, // 0=StartBreak, 1=AbortBreak, 2=StopBreak, 13=CreativeDestroy, 18=CrackBreak, 26=PredictDestroy, 27=ContinueDestroy
    x:      i32 = 0,
    y:      i32 = 0,
    z:      i32 = 0,
    face:   i32 = 0,
}

struct AuthInput {
    pitch:            f32               = 0.0,
    yaw:              f32               = 0.0,
    x:                f32               = 0.0,
    y:                f32               = 0.0,
    z:                f32               = 0.0,
    flags:            u64               = 0,
    tick:             u64               = 0,
    has_item_tx:      bool              = false,
    item_action_type: i32               = 0,
    item_bx:          i32               = 0,
    item_by:          i32               = 0,
    item_bz:          i32               = 0,
    item_face:        i32               = 1,
    item_hotbar_slot: i32               = -1,
    stack_req_off:    i64               = -1,
    block_actions:    BlockAction[..16] = [],
}

// Decode Protocol 2225 PlayerAuthInput (0x90):
// Pitch(f32), Yaw(f32), Pos(vec3f), MoveVec(vec2f), HeadYaw(f32), InputFlagList(u32 cnt + zz32[]),
// InputMode(u32), PlayMode(u32), InteractionModel(zz32), InteractPitch/Yaw(2*f32), Tick(u64), Delta(vec3f),
// Optional[ItemInteractionData], Optional[ItemStackRequest], Optional[[]PlayerBlockAction], ...
// Also supports legacy compact test layout (20 bytes + flags + tick).
fn decode_player_auth_input(payload: const u8[:]) -> AuthInput, bool {
    var a = AuthInput {};
    if payload.len < 20 { return a, false; }
    let pitch, ok1 = binary::read_f32le(payload, 0);
    let yaw, ok2 = binary::read_f32le(payload, 4);
    let x, ok3 = binary::read_f32le(payload, 8);
    let y, ok4 = binary::read_f32le(payload, 12);
    let z, ok5 = binary::read_f32le(payload, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return a, false; }
    a.pitch = pitch;
    a.yaw = yaw;
    a.x = x;
    a.y = y;
    a.z = z;
    // Try full Protocol 2225 layout (MoveVec 8B + HeadYaw 4B = offset 32)
    if payload.len >= 34 {
        let cnt, n1, okc = codec::read_i32(payload, 32);
        if okc && cnt >= 0 && cnt <= 80 {
            var off = 32 + n1;
            var flags: u64 = 0;
            var ok_all = true;
            for _ in cnt {
                let fid, nf, okf = codec::read_zigzag32(payload, off);
                if !okf { ok_all = false; break; }
                if fid >= 0 && fid < 64 {
                    flags = flags | ((1 as u64) << (fid as u64));
                }
                off += nf;
            }
            if ok_all {
                a.flags = flags;
                // Parse InputMode(u32), PlayMode(u32), InteractionModel(zz32), InteractRot(8B), Tick(u64), Delta(12B)
                let _, nm1, okm1 = codec::read_i32(payload, off);
                if okm1 {
                    off += nm1;
                    let _, nm2, okm2 = codec::read_i32(payload, off);
                    if okm2 {
                        off += nm2;
                        let _, nm3, okm3 = codec::read_zigzag32(payload, off);
                        if okm3 && off + nm3 + 8 <= payload.len {
                            off += nm3 + 8; // skip InteractionModel + InteractPitch/Yaw
                            let tk, ntk, oktk = codec::read_i64(payload, off);
                            if oktk && off + ntk + 12 <= payload.len {
                                a.tick = tk as! u64;
                                off += ntk + 12; // skip Tick + Delta(vec3f)
                                // Optional[ItemInteractionData], Optional[ItemStackRequest], Optional[BlockActions]
                                if off + 1 <= payload.len {
                                    let has_item_tx = payload[off] != 0;
                                    off++;
                                    var can_continue = true;
                                    if has_item_tx {
                                        // Parse PlayerInventoryAction prefix: LegacyRequestID(zz32), Optional[LegacySetItemSlots], Actions([]), ActionType(zz32), TriggerType(u8), BlockPos(3*zz32)
                                        let _, nlr, oklr = codec::read_zigzag32(payload, off);
                                        if oklr && off + nlr + 1 <= payload.len {
                                            off += nlr;
                                            let has_ls = payload[off] != 0;
                                            off++;
                                            var ls_ok = true;
                                            if has_ls {
                                                let lcnt, nlc, oklc = codec::read_i32(payload, off);
                                                if oklc && lcnt >= 0 && lcnt <= 16 {
                                                    off += nlc;
                                                    for _ in lcnt {
                                                        if off + 1 > payload.len { ls_ok = false; break; }
                                                        off++; // ContainerID
                                                        let slen, nsl, oksl = codec::read_i32(payload, off);
                                                        if !oksl || slen < 0 || off + nsl + slen > payload.len { ls_ok = false; break; }
                                                        off += nsl + slen;
                                                    }
                                                } else {
                                                    ls_ok = false;
                                                }
                                            }
                                            if ls_ok {
                                                let acnt, nac, okac = codec::read_i32(payload, off);
                                                if okac && acnt >= 0 && acnt <= 64 {
                                                    off += nac;
                                                    var acts_ok = true;
                                                    for _ in acnt {
                                                        let _, ns1, oks1 = codec::read_i32(payload, off);
                                                        if !oks1 { acts_ok = false; break; }
                                                        off += ns1;
                                                        if off >= payload.len { acts_ok = false; break; }
                                                        let hw = payload[off] != 0;
                                                        off++;
                                                        if hw {
                                                            if off >= payload.len { acts_ok = false; break; }
                                                            off++;
                                                        }
                                                        if off >= payload.len { acts_ok = false; break; }
                                                        let hf = payload[off] != 0;
                                                        off++;
                                                        if hf {
                                                            let _, nf, okf = codec::read_i32(payload, off);
                                                            if !okf { acts_ok = false; break; }
                                                            off += nf;
                                                        }
                                                        let _, nsl2, oksl2 = codec::read_i32(payload, off);
                                                        if !oksl2 { acts_ok = false; break; }
                                                        off += nsl2;
                                                        let _, _, off_o, ok_o = read_item_instance(payload, off);
                                                        if !ok_o { acts_ok = false; break; }
                                                        off = off_o;
                                                        let _, _, off_n, ok_n = read_item_instance(payload, off);
                                                        if !ok_n { acts_ok = false; break; }
                                                        off = off_n;
                                                    }
                                                    if acts_ok {
                                                        let iat, niat, okiat = codec::read_zigzag32(payload, off);
                                                        if okiat && off + niat + 1 <= payload.len {
                                                            off += niat + 1; // ActionType + TriggerType(u8)
                                                            let ibx, nibx, okibx = codec::read_zigzag32(payload, off);
                                                            if okibx {
                                                                off += nibx;
                                                                let iby, niby, okiby = codec::read_zigzag32(payload, off);
                                                                if okiby {
                                                                    off += niby;
                                                                    let ibz, nibz, okibz = codec::read_zigzag32(payload, off);
                                                                    if okibz {
                                                                        off += nibz;
                                                                        a.has_item_tx = true;
                                                                        a.item_action_type = iat;
                                                                        a.item_bx = ibx;
                                                                        a.item_by = iby;
                                                                        a.item_bz = ibz;
                                                                        // Continue parsing full Protocol 2225 UseItemTransactionData:
                                                                        // BlockFace(u8), HotBarSlot(zz32), Hand(u8), HeldItem(ItemInstance),
                                                                        // Position(12B), ClickedPosition(12B), BlockRuntimeID(u32), Pred(u8), Cooldown(u8)
                                                                        var full_ok = false;
                                                                        if off + 1 <= payload.len {
                                                                            a.item_face = payload[off];
                                                                            off++;
                                                                            let ihs, nihs, okihs = codec::read_zigzag32(payload, off);
                                                                            if okihs && off + nihs + 1 <= payload.len {
                                                                                a.item_hotbar_slot = ihs;
                                                                                off += nihs + 1; // HotBarSlot + Hand(u8)
                                                                                let _, _, off_hi, ok_hi = read_item_instance(payload, off);
                                                                                if ok_hi && off_hi + 24 <= payload.len {
                                                                                    off = off_hi + 24; // Position(vec3f) + ClickedPosition(vec3f)
                                                                                    let _, nbrid, okbrid = codec::read_i32(payload, off);
                                                                                    if okbrid && off + nbrid + 2 <= payload.len {
                                                                                        off += nbrid + 2; // BlockRuntimeID + ClientPrediction + ClientCooldownState
                                                                                        full_ok = true;
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                        if !full_ok { can_continue = false; }
                                                                    } else {
                                                                        can_continue = false;
                                                                    }
                                                                } else {
                                                                    can_continue = false;
                                                                }
                                                            } else {
                                                                can_continue = false;
                                                            }
                                                        } else {
                                                            can_continue = false;
                                                        }
                                                    } else {
                                                        can_continue = false;
                                                    }
                                                } else {
                                                    can_continue = false;
                                                }
                                            } else {
                                                can_continue = false;
                                            }
                                        } else {
                                            can_continue = false;
                                        }
                                    }
                                    if can_continue && off + 1 <= payload.len {
                                        let has_stack_req = payload[off] != 0;
                                        off++;
                                        if has_stack_req {
                                            a.stack_req_off = off;
                                            let _, next_off, ok_sr = decode_single_item_stack_request(payload, off);
                                            if ok_sr {
                                                off = next_off;
                                            } else {
                                                can_continue = false;
                                            }
                                        }
                                    }
                                    if can_continue && off + 1 <= payload.len {
                                        let has_blk_acts = payload[off] != 0;
                                        off++;
                                        if has_blk_acts {
                                            let bacnt, nba, okba = codec::read_i32(payload, off);
                                            if okba && bacnt > 0 && bacnt <= 64 {
                                                off += nba;
                                                for _ in bacnt {
                                                    let act, na, oka = codec::read_zigzag32(payload, off);
                                                    if !oka { break; }
                                                    off += na;
                                                    let bx, nx, okx = codec::read_zigzag32(payload, off);
                                                    if !okx { break; }
                                                    off += nx;
                                                    let by, ny, oky = codec::read_zigzag32(payload, off);
                                                    if !oky { break; }
                                                    off += ny;
                                                    let bz, nz, okz = codec::read_zigzag32(payload, off);
                                                    if !okz { break; }
                                                    off += nz;
                                                    let face, nfc, okfc = codec::read_zigzag32(payload, off);
                                                    if !okfc { break; }
                                                    off += nfc;
                                                    if a.block_actions.len < 16 {
                                                        a.block_actions.push(BlockAction {
                                                            action: act,
                                                            x:      bx,
                                                            y:      by,
                                                            z:      bz,
                                                            face:   face,
                                                        });
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                return a, true;
            }
        }
    }
    // Compact fallback (unit test format)
    let flags, n1, ok6 = codec::read_i64(payload, 20);
    if ok6 {
        a.flags = flags as! u64;
        let tick, _, ok7 = codec::read_i64(payload, 20 + n1);
        if ok7 { a.tick = tick as! u64; }
    }
    return a, true;
}

// Write Protocol 2225 mob EntityMetadata (HasCollision without HasGravity, Baby, OnFire,
// Creeper Ignited, plus EntityDataKeyVariant for Slime/MagmaCube size & Drowned trident).
fn write_mob_entity_metadata(
    body:       u8[>..]&,
    actor_type: const u8[:],
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
) {
    let is_slime = actor_type == "minecraft:slime" || actor_type == "minecraft:magma_cube";
    let is_drowned = actor_type == "minecraft:drowned";
    let has_variant = is_slime || is_drowned;
    codec::write_u32(body, if has_variant { 2 } else { 1 });

    // Key 0: Flags (type 7 = Int64)
    // Intentionally omit HasGravity (bit 49) on server-authoritative mobs to prevent local dip/snap.
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    var flags: i64 = one << ENTITY_FLAG_HAS_COLLISION;
    if on_fire { flags = flags | (one << ENTITY_FLAG_ON_FIRE); }
    if ignited { flags = flags | (one << ENTITY_FLAG_IGNITED); }
    if baby { flags = flags | (one << ENTITY_FLAG_BABY); }
    codec::write_zigzag64(body, flags);

    // Key 2: EntityDataKeyVariant (type 2 = Int32)
    if has_variant {
        var variant: i32 = 1; // Drowned trident mode
        if is_slime {
            variant = if size >= 4 { 3 } else if size >= 1 { (size as i32) - 1 } else { 0 };
        }
        codec::write_u32(body, 2);
        codec::write_u32(body, 2);
        body.push(2);
        codec::write_zigzag32(body, variant);
    }
}

// Write Protocol 2225 mob EntityProperties (pig climate/sound variants, cow climate variant)
// matching LivingWorld Go internal/bedrock/server/mobs.go mobEntityProperties.
fn write_mob_entity_properties(body: u8[>..]&, actor_type: const u8[:], baby: bool) {
    if actor_type == "minecraft:pig" {
        codec::write_u32(body, 2); // 2 int properties
        codec::write_u32(body, 0); // climate_variant
        codec::write_zigzag32(body, 0); // temperate
        codec::write_u32(body, 1); // sound_variant
        codec::write_zigzag32(body, if baby { 0 } else { 1 });
        codec::write_u32(body, 0); // 0 float properties
    } else if actor_type == "minecraft:cow" {
        codec::write_u32(body, 1); // 1 int property
        codec::write_u32(body, 0); // climate_variant
        codec::write_zigzag32(body, 0); // temperate
        codec::write_u32(body, 0); // 0 float properties
    } else {
        codec::write_u32(body, 0); // int properties
        codec::write_u32(body, 0); // float properties
    }
}

// Encode Bedrock AddActor (0x0D) with full mob rotation, metadata (baby/size/fire/ignited), and properties.
fn encode_add_actor_mob(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    pitch:      f32,
    yaw:        f32,
    head_yaw:   f32,
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id); // unique ID (Varint64)
    codec::write_i64(body, entity_id);      // runtime ID (Varuint64)
    codec::write_string(body, actor_type);  // e.g. "minecraft:zombie"
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0);      // vx
    binary::write_f32le(body, 0.0);      // vy
    binary::write_f32le(body, 0.0);      // vz
    binary::write_f32le(body, pitch);    // pitch
    binary::write_f32le(body, yaw);      // yaw
    binary::write_f32le(body, head_yaw); // head yaw
    binary::write_f32le(body, yaw);      // body yaw
    codec::write_u32(body, 0);           // attributes count
    write_mob_entity_metadata(body, actor_type, baby, size, on_fire, ignited);
    write_mob_entity_properties(body, actor_type, baby);
    codec::write_u32(body, 0);           // links count
    body.push(0);                        // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
}

// Encode Bedrock SetActorData (0x27) for mob metadata transitions (on-fire, creeper swell/ignited).
fn encode_set_actor_data_mob(
    out:        u8[>..]&,
    runtime_id: u64,
    actor_type: const u8[:],
    baby:       bool,
    size:       u8,
    on_fire:    bool,
    ignited:    bool,
    tick:       u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    write_mob_entity_metadata(body, actor_type, baby, size, on_fire, ignited);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_DATA, body);
}

// Encode Bedrock AddActor (0x0D) for non-player mobs (64-bit unique + runtime IDs).
fn encode_add_actor(
    out:        u8[>..]&,
    entity_id:  i64,
    actor_type: const u8[:],
    x:          f32,
    y:          f32,
    z:          f32,
    yaw:        f32,
) {
    encode_add_actor_mob(out, entity_id, actor_type, x, y, z, 0.0, yaw, yaw, false, 1, false, false);
}

// Encode Bedrock AddActor (0x0D) for a FallingBlock entity (sand, gravel, concrete powder, anvil).
// EntityDataKeyVariant (key 2) carries the exact Bedrock 26.66 block runtime ID.
fn encode_add_actor_falling_block(
    out:             u8[>..]&,
    entity_id:       i64,
    canonical_state: u16,
    x:               f32,
    center_y:        f32,
    z:               f32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    codec::write_string(body, "minecraft:falling_block");
    binary::write_f32le(body, x);
    binary::write_f32le(body, center_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, 0.0); // pitch
    binary::write_f32le(body, 0.0); // yaw
    binary::write_f32le(body, 0.0); // head yaw
    binary::write_f32le(body, 0.0); // body yaw
    codec::write_u32(body, 0);      // attributes count
    // EntityMetadata: Flags (key 0, omitting HasGravity for clean 20Hz MoveActorDelta interpolation),
    // Variant (key 2 = Bedrock block runtime ID), Width (key 53 = 0.98), Height (key 54 = 0.98).
    codec::write_u32(body, 4);
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    codec::write_u32(body, 2);
    codec::write_u32(body, 2);
    body.push(2);
    codec::write_zigzag32(body, blockconv::canonical_to_bedrock(canonical_state) as! i32);
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.98);
    codec::write_u32(body, 0); // int properties
    codec::write_u32(body, 0); // float properties
    codec::write_u32(body, 0); // links count
    body.push(0);              // PassengerBlockData (Optional = absent, Protocol 2225)
    wrap_game_batch(out, PK_ADD_ACTOR, body);
}

// Encode Bedrock Protocol 2225 MoveActorDelta (0x6F) position update with explicit interpolation
// duration `ticks` (1 = smooth 50ms 1-tick glide for 20Hz item drops & falling blocks).
fn encode_move_actor_delta_pos(
    out:        u8[>..]&,
    runtime_id: u64,
    x:          f32,
    y:          f32,
    z:          f32,
    on_ground:  bool,
    force_move: bool,
    ticks:      u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(1); // Optional[PositionX] = present
    binary::write_f32le(body, x);
    body.push(1); // Optional[PositionY] = present
    binary::write_f32le(body, y);
    body.push(1); // Optional[PositionZ] = present
    binary::write_f32le(body, z);
    body.push(0); // Optional[RotationX] = absent
    body.push(0); // Optional[RotationY] = absent
    body.push(0); // Optional[RotationYHead] = absent
    body.push(if on_ground { 1 } else { 0 });
    body.push(if force_move { 1 } else { 0 });
    body.push(0); // ForceMoveLocalEntity = false
    body.push(0); // ForceCompletion = false
    codec::write_i64(body, ticks as! i64);
    wrap_game_batch(out, PK_MOVE_ACTOR_DELTA, body);
}

// --- Additional Protocol 2225 Spawn & Gameplay Encoders ---

// Encode Bedrock MoveActorAbsolute (0x12) with independent pitch, body yaw, and head yaw
// (matches LivingWorld Go internal/bedrock/server/mobs.go:65).
fn encode_move_actor_absolute_rot(
    out:        u8[>..]&,
    runtime_id: u64,
    x:          f32,
    y:          f32,
    z:          f32,
    pitch:      f32,
    yaw:        f32,
    head_yaw:   f32,
    on_ground:  bool,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(if on_ground { 0x01 } else { 0x00 });
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(((((pitch * 256.0) / 360.0) as i32) & 0xFF) as u8);
    body.push(((((yaw * 256.0) / 360.0) as i32) & 0xFF) as u8);
    body.push(((((head_yaw * 256.0) / 360.0) as i32) & 0xFF) as u8);
    wrap_game_batch(out, PK_MOVE_ACTOR_ABS, body);
}

fn encode_move_actor_absolute(
    out:        u8[>..]&,
    runtime_id: u64,
    x:          f32,
    y:          f32,
    z:          f32,
    pitch:      f32,
    yaw:        f32,
    on_ground:  bool,
) {
    encode_move_actor_absolute_rot(out, runtime_id, x, y, z, pitch, yaw, yaw, on_ground);
}

// Write a 16-byte UUID in Bedrock wire order (two little-endian int64 halves reversed,
// matching gophertunnel Writer.UUID).
fn write_bedrock_uuid(out: u8[>..]&, uuid: const u8[16]) {
    var i: i64 = 7;
    while i >= 0 {
        out.push(uuid[i]);
        i--;
    }
    var j: i64 = 15;
    while j >= 8 {
        out.push(uuid[j]);
        j--;
    }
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

// Encode Bedrock AddItemActor (0x0F) so dropped items render with their real item model & throw velocity.
fn encode_add_item_actor(
    out:          u8[>..]&,
    entity_id:    i64,
    java_item_id: u16,
    count:        u8,
    x:            f32,
    y:            f32,
    z:            f32,
    vx:           f32,
    vy:           f32,
    vz:           f32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, entity_id);
    codec::write_i64(body, entity_id);
    write_item_instance(body, java_item_id, count);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, vx);
    binary::write_f32le(body, vy);
    binary::write_f32le(body, vz);
    // Explicitly omit HasGravity so Bedrock does not fight server-authoritative 20Hz MoveActorAbsolute updates.
    codec::write_u32(body, 3);
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one: i64 = 1;
    codec::write_zigzag64(body, one << ENTITY_FLAG_HAS_COLLISION);
    // Key 53: Width (type 3 = Float32) = 0.25
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.25);
    // Key 54: Height (type 3 = Float32) = 0.25
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.25);
    body.push(0); // FromFishing = false
    wrap_game_batch(out, PK_ADD_ITEM_ACTOR, body);
}

// Encode Bedrock TakeItemActor (0x11) to play the fly-to-player pickup animation and remove the drop.
fn encode_take_item_actor(out: u8[>..]&, item_runtime_id: u64, taker_runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, item_runtime_id as! i64);
    codec::write_i64(body, taker_runtime_id as! i64);
    wrap_game_batch(out, PK_TAKE_ITEM_ACTOR, body);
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

// Encode Bedrock SetActorMotion (0x28) to apply knockback/velocity to an entity (gophertunnel v1.62.0).
fn encode_set_actor_motion(out: u8[>..]&, runtime_id: u64, vx: f32, vy: f32, vz: f32, tick: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, vx);
    binary::write_f32le(body, vy);
    binary::write_f32le(body, vz);
    codec::write_i64(body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_MOTION, body);
}

// Encode Bedrock ActorEvent (0x1B) — event_type 2 = HurtAnimation (gophertunnel v1.62.0).
fn encode_actor_event(out: u8[>..]&, runtime_id: u64, event_type: u8, event_data: i32) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(event_type);
    codec::write_zigzag32(body, event_data);
    body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_ACTOR_EVENT, body);
}

// Encode Bedrock PlayerList (0x3F) ActionAdd (variant=1, legacy=0) with real RGBA skin or default Steve fallback.
fn encode_player_list_add_skin(
    out:       u8[>..]&,
    uuid:      const u8[16],
    entity_id: i64,
    username:  const u8[:],
    skin_rgba: const u8[:],
    skin_w:    u32,
    skin_h:    u32,
    skin_slim: bool,
) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Entries count = 1
    codec::write_u32(body, 1); // ActionType variant = 1 (PlayerListActionAdd)
    body.push(0);              // legacyAction = 0 (PlayerListActionAdd)
    write_bedrock_uuid(body, uuid);
    codec::write_zigzag64(body, entity_id);
    codec::write_string(body, username);
    codec::write_string(body, ""); // XUID
    codec::write_string(body, ""); // PlayFabID (moved from SerializedSkin in Protocol 2225)
    codec::write_string(body, ""); // PlatformChatID
    binary::write_i32le(body, -1); // BuildPlatform = DeviceUnknown (-1)

    // Skin (Protocol 2225 SerializedSkin: PlayFabID removed)
    var skin_id: u8[>..] = [];
    format(skin_id, "00000000-0000-4000-8000-", entity_id);
    codec::write_string(body, skin_id);
    if skin_slim {
        codec::write_string(body, "{\"geometry\":{\"default\":\"geometry.humanoid.customSlim\"}}");
    } else {
        codec::write_u32(body, blockconv::skin_resource_patch_len() as u32);
        blockconv::append_skin_resource_patch(body);
    }
    let has_custom = skin_w > 0 && skin_h > 0 && skin_rgba.len == ((skin_w as i64) * skin_h * 4);
    if has_custom {
        binary::write_u32le(body, skin_w);
        binary::write_u32le(body, skin_h);
        codec::write_u32(body, skin_rgba.len as u32);
        body.append(skin_rgba);
    } else {
        binary::write_u32le(body, 64); // SkinImageWidth
        binary::write_u32le(body, 64); // SkinImageHeight
        codec::write_u32(body, 64 * 64 * 4); // SkinData len = 16384
        // Compact Steve-colored RGBA texture (skin/shirt/pants tones)
        for row in 64 {
            for col in 64 {
                let is_head = row < 16 && col < 32;
                let is_shirt = row >= 16 && row < 32;
                if is_head {
                    body.push(0xC6); body.push(0x96); body.push(0x74); body.push(0xFF);
                } else if is_shirt {
                    body.push(0x00); body.push(0xAA); body.push(0xAA); body.push(0xFF);
                } else {
                    body.push(0x3B); body.push(0x4C); body.push(0x9E); body.push(0xFF);
                }
            }
        }
    }
    codec::write_u32(body, 0); // Animations count
    binary::write_u32le(body, 0); // CapeImageWidth
    binary::write_u32le(body, 0); // CapeImageHeight
    codec::write_u32(body, 0);    // CapeData len
    codec::write_string(body, "{}");     // SkinGeometry (built-in geometry.humanoid.custom/customSlim)
    codec::write_string(body, "1.26.66"); // GeometryDataEngineVersion (wire SemVersion for Protocol 2225 / 26.66)
    codec::write_u32(body, 0);           // AnimationData len
    codec::write_string(body, "");       // CapeID
    codec::write_string(body, skin_id);  // FullID
    body.push(if skin_slim { 0 } else { 1 }); // ArmSize: 0=Slim, 1=Wide
    binary::write_u32be(body, 0);        // SkinColour BEARGB
    codec::write_u32(body, 0);           // PersonaPieces count
    codec::write_u32(body, 0);           // PieceTintColours count
    body.push(0);                        // PremiumSkin
    body.push(0);                        // PersonaSkin
    body.push(0);                        // PersonaCapeOnClassicSkin
    body.push(0);                        // PrimaryUser
    body.push(1);                        // OverrideAppearance
    codec::write_string(body, "true");   // Trusted
    codec::write_string(body, "");       // ProfileHash

    body.push(0);                        // Teacher
    body.push(0);                        // Host
    body.push(0);                        // SubClient
    binary::write_u32be(body, 0xFFFFFFFF); // PlayerColour BEARGB
    wrap_game_batch(out, PK_PLAYER_LIST, body);
}

// Encode Bedrock PlayerList (0x3F) ActionAdd with default Steve skin.
fn encode_player_list_add(out: u8[>..]&, uuid: const u8[16], entity_id: i64, username: const u8[:]) {
    var empty: u8[>..] = [];
    encode_player_list_add_skin(out, uuid, entity_id, username, empty, 0, 0, false);
}

// Encode Bedrock PlayerList (0x3F) ActionRemove (variant=0, legacy=1).
fn encode_player_list_remove(out: u8[>..]&, uuid: const u8[16]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Entries count = 1
    codec::write_u32(body, 0); // ActionType variant = 0 (PlayerListActionRemove)
    body.push(1);              // legacyAction = 1 (PlayerListActionRemove)
    write_bedrock_uuid(body, uuid);
    wrap_game_batch(out, PK_PLAYER_LIST, body);
}

// Encode Bedrock PlayerSkin (0x5D) for runtime skin updates.
fn encode_player_skin(
    out:       u8[>..]&,
    uuid:      const u8[16],
    entity_id: i64,
    skin_rgba: const u8[:],
    skin_w:    u32,
    skin_h:    u32,
    skin_slim: bool,
) {
    var body: u8[>..] = [];
    write_bedrock_uuid(body, uuid);
    var skin_id: u8[>..] = [];
    format(skin_id, "00000000-0000-4000-8000-", entity_id);
    codec::write_string(body, skin_id);
    if skin_slim {
        codec::write_string(body, "{\"geometry\":{\"default\":\"geometry.humanoid.customSlim\"}}");
    } else {
        codec::write_u32(body, blockconv::skin_resource_patch_len() as u32);
        blockconv::append_skin_resource_patch(body);
    }
    binary::write_u32le(body, skin_w);
    binary::write_u32le(body, skin_h);
    codec::write_u32(body, skin_rgba.len as u32);
    body.append(skin_rgba);
    codec::write_u32(body, 0); // Animations count
    binary::write_u32le(body, 0); // CapeImageWidth
    binary::write_u32le(body, 0); // CapeImageHeight
    codec::write_u32(body, 0);    // CapeData len
    codec::write_string(body, "{}");
    codec::write_string(body, "1.26.66");
    codec::write_u32(body, 0);
    codec::write_string(body, "");
    codec::write_string(body, skin_id);
    body.push(if skin_slim { 0 } else { 1 });
    binary::write_u32be(body, 0);
    codec::write_u32(body, 0);
    codec::write_u32(body, 0);
    body.push(0);
    body.push(0);
    body.push(0);
    body.push(0);
    body.push(1);
    codec::write_string(body, "true");
    codec::write_string(body, "");
    codec::write_string(body, ""); // NewSkinName
    codec::write_string(body, ""); // OldSkinName
    wrap_game_batch(out, PK_PLAYER_SKIN, body);
}

fn contains_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

// Decode Bedrock PlayerSkin (0x5D): extracts SkinImageWidth, SkinImageHeight, slim flag, and RGBA bytes.
fn decode_player_skin(payload: const u8[:], out_rgba: u8[>..]&) -> u32, u32, bool, bool {
    out_rgba.clear();
    if payload.len < 24 { return 0, 0, false, false; }
    var off: i64 = 16; // skip UUID (16 bytes)
    let _, n1, ok1 = codec::read_string(payload, off, 256); // SkinID
    if !ok1 { return 0, 0, false, false; }
    off += n1;
    let patch, n3, ok3 = codec::read_string(payload, off, 4096); // SkinResourcePatch (PlayFabID removed in Protocol 2225)
    if !ok3 { return 0, 0, false, false; }
    off += n3;
    let slim = contains_bytes(patch, "customSlim") || contains_bytes(patch, "slim");
    if off + 8 > payload.len { return 0, 0, false, false; }
    let w, okw = binary::read_u32le(payload, off);
    let h, okh = binary::read_u32le(payload, off + 4);
    if !okw || !okh { return 0, 0, false, false; }
    off += 8;
    let dlen_i, nd, okd = codec::read_i32(payload, off);
    if !okd || dlen_i <= 0 { return 0, 0, false, false; }
    off += nd;
    let dlen = dlen_i as i64;
    let expected = (w as i64) * h * 4;
    if w == 0 || h == 0 || dlen != expected || dlen > 65536 || off + dlen > payload.len {
        return 0, 0, false, false;
    }
    for i in dlen { out_rgba.push(payload[off + i]); }
    return w, h, slim, true;
}

// Encode Bedrock AddPlayer (0x0C) so Bedrock clients see Java (and other Bedrock) players.
fn encode_add_player(
    out:       u8[>..]&,
    uuid:      const u8[16],
    username:  const u8[:],
    entity_id: i64,
    x:         f32,
    feet_y:    f32,
    z:         f32,
    pitch:     f32,
    yaw:       f32,
    gamemode:  i32,
) {
    var body: u8[>..] = [];
    write_bedrock_uuid(body, uuid);
    codec::write_string(body, username);
    codec::write_i64(body, entity_id); // EntityRuntimeID
    codec::write_string(body, "");     // PlatformChatID
    binary::write_f32le(body, x);
    binary::write_f32le(body, feet_y);
    binary::write_f32le(body, z);
    binary::write_f32le(body, 0.0); // vx
    binary::write_f32le(body, 0.0); // vy
    binary::write_f32le(body, 0.0); // vz
    binary::write_f32le(body, pitch);
    binary::write_f32le(body, yaw);
    binary::write_f32le(body, yaw); // HeadYaw
    write_item_instance(body, 0, 0); // HeldItem = empty
    codec::write_zigzag32(body, gamemode);
    codec::write_u32(body, 6); // EntityMetadata: Flags, Name, Scale, Width, Height, AlwaysShowNameTag
    // Key 0: Flags (type 7 = Int64)
    codec::write_u32(body, 0);
    codec::write_u32(body, 7);
    body.push(7);
    let one:   i64 = 1;
    let flags: i64 = (one << ENTITY_FLAG_BREATHING) | (one << ENTITY_FLAG_HAS_COLLISION) | (one << ENTITY_FLAG_HAS_GRAVITY);
    codec::write_zigzag64(body, flags);
    // Key 4: Name (type 4 = String)
    codec::write_u32(body, 4);
    codec::write_u32(body, 4);
    body.push(4);
    codec::write_string(body, username);
    // Key 38: Scale (type 3 = Float32) = 1.0
    codec::write_u32(body, 38);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 1.0);
    // Key 53: Width (type 3 = Float32) = 0.6
    codec::write_u32(body, 53);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 0.6);
    // Key 54: Height (type 3 = Float32) = 1.8
    codec::write_u32(body, 54);
    codec::write_u32(body, 3);
    body.push(3);
    binary::write_f32le(body, 1.8);
    // Key 81: AlwaysShowNameTag (type 0 = Byte) = 1
    codec::write_u32(body, 81);
    codec::write_u32(body, 0);
    body.push(0);
    body.push(1);
    codec::write_u32(body, 0); // EntityProperties IntProperties count = 0
    codec::write_u32(body, 0); // EntityProperties FloatProperties count = 0
    // AbilityData: EntityUniqueID (i64le), PlayerPermissions (u8), CommandPermissions (u8), Layers (1)
    binary::write_i64le(body, entity_id);
    body.push(1); // Member
    body.push(0); // Normal
    codec::write_u32(body, 1); // 1 base layer
    binary::write_u16le(body, 1); // AbilityLayerTypeBase
    binary::write_u32le(body, 0xFFFFF);
    binary::write_u32le(body, 0x3F);
    binary::write_f32le(body, 0.05);
    binary::write_f32le(body, 1.0);
    binary::write_f32le(body, 0.1);
    codec::write_u32(body, 0);     // EntityLinks count = 0
    body.push(0);                  // PassengerBlockData (Optional = absent, Protocol 2225)
    codec::write_string(body, ""); // DeviceID
    binary::write_i32le(body, -1); // BuildPlatform = DeviceUnknown (-1)
    wrap_game_batch(out, PK_ADD_PLAYER, body);
}

// Protocol 2225 MobEffect (0x1C):
//   EntityRuntimeID(VarUInt64), Operation(u8: 1=Add, 2=Modify, 3=Remove),
//   EffectType(VarInt32), Amplifier(VarInt32), Particles(bool), Duration(VarInt32),
//   Tick(VarUInt64), Ambient(bool).
fn encode_mob_effect(
    out:          u8[>..]&,
    runtime_id:   u64,
    operation:    u8,
    effect_type:  i32,
    amplifier:    i32,
    particles:    bool,
    duration_sec: i32,
    tick:         u64,
) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    body.push(operation);
    codec::write_zigzag32(body, effect_type);
    codec::write_zigzag32(body, amplifier);
    body.push(if particles { 1 } else { 0 });
    codec::write_zigzag32(body, duration_sec);
    codec::write_i64(body, tick as! i64);
    body.push(0); // Ambient = false
    wrap_game_batch(out, PK_MOB_EFFECT, body);
}

// Decode Bedrock CommandRequest (0x4D): CommandLine(string) + CommandOrigin + Internal(bool) + Version(VarInt32).
fn decode_command_request(payload: const u8[:]) -> const u8[:], bool {
    let cmd_line, _, ok = codec::read_string(payload, 0, 256);
    if !ok { return "", false; }
    return cmd_line, true;
}

// Protocol 2225 LevelSoundEvent (0x7B, gophertunnel v1.62.0):
//   SoundType(string), Position(3x f32le), ExtraData(ZigZag32), EntityType(string),
//   BabyMob(bool), DisableRelativeVolume(bool), EntityUniqueID(i64le),
//   FireAtPosition(Optional[Vec3]).
fn encode_level_sound_event(
    out:         u8[>..]&,
    sound_type:  const u8[:],
    x:           f32,
    y:           f32,
    z:           f32,
    extra_data:  i32,
    entity_type: const u8[:],
    entity_uid:  i64,
) {
    var body: u8[>..] = [];
    codec::write_string(body, sound_type);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    codec::write_zigzag32(body, extra_data);
    codec::write_string(body, entity_type);
    body.push(0); // BabyMob = false
    body.push(0); // DisableRelativeVolume = false
    binary::write_i64le(body, entity_uid);
    body.push(0); // Optional[FireAtPosition] = absent
    wrap_game_batch(out, PK_LEVEL_SOUND_EVENT, body);
}

// Protocol 2225 PlaySound (0x56, gophertunnel v1.62.0):
//   SoundName(string), SoundPos(3x ZigZag32 scaled by 8), Volume(f32le), Pitch(f32le),
//   LoopCount(ZigZag32), BypassListenerRangeCheck(bool), Handle(Optional[u64]),
//   PlaybackPositionSeconds(Optional[f32]).
fn encode_play_sound(out: u8[>..]&, sound_name: const u8[:], x: f32, y: f32, z: f32, volume: f32, pitch: f32) {
    var body: u8[>..] = [];
    codec::write_string(body, sound_name);
    codec::write_zigzag32(body, (x * 8.0) as i32);
    codec::write_zigzag32(body, (y * 8.0) as i32);
    codec::write_zigzag32(body, (z * 8.0) as i32);
    binary::write_f32le(body, volume);
    binary::write_f32le(body, pitch);
    codec::write_zigzag32(body, 0); // LoopCount = 0 (play once; -1 loops infinitely on Bedrock)
    body.push(0); // BypassListenerRangeCheck = false
    body.push(0); // Optional[Handle] = absent
    body.push(0); // Optional[PlaybackPositionSeconds] = absent
    wrap_game_batch(out, PK_PLAY_SOUND, body);
}

// Protocol 2225 ContainerOpen (0x2E, gophertunnel v1.62.0):
//   WindowID(u8), ContainerType(u8), ContainerPosition(3x ZigZag32), ContainerEntityUniqueID(ZigZag64).
fn encode_container_open(
    out:            u8[>..]&,
    window_id:      u8,
    container_type: u8,
    x:              i32,
    y:              i32,
    z:              i32,
    entity_uid:     i64,
) {
    var body: u8[>..] = [];
    body.push(window_id);
    body.push(container_type);
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_zigzag64(body, entity_uid);
    wrap_game_batch(out, PK_CONTAINER_OPEN, body);
}

// Protocol 2225 ContainerClose (0x2F, gophertunnel v1.62.0):
//   WindowID(u8), ContainerType(u8), ServerSide(bool).
fn encode_container_close(out: u8[>..]&, window_id: u8, container_type: u8, server_side: bool) {
    var body: u8[>..] = [];
    body.push(window_id);
    body.push(container_type);
    body.push(if server_side { 1 } else { 0 });
    wrap_game_batch(out, PK_CONTAINER_CLOSE, body);
}

// Decode Bedrock ContainerClose (0x2F): returns (window_id, container_type, ok).
fn decode_container_close(payload: const u8[:]) -> u8, u8, bool {
    if payload.len < 2 { return 0, 0, false; }
    return payload[0], payload[1], true;
}

// Decode Bedrock Interact (0x21): ActionType(u8), TargetEntityRuntimeID(VarUInt64), Optional[Vec3].
fn decode_interact_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 1 { return 0, false; }
    return payload[0], true;
}

// Protocol 2225 Animate (0x2C):
//   ActionType(u8), EntityRuntimeID(VarUInt64), Data(f32le), Optional[SwingSource(string)], Hand(u8).
fn encode_animate(out: u8[>..]&, action_type: u8, runtime_id: u64, swing_source: const u8[:]) {
    var body: u8[>..] = [];
    body.push(action_type);
    codec::write_i64(body, runtime_id as! i64);
    binary::write_f32le(body, 0.0);
    if swing_source.len > 0 {
        body.push(1);
        codec::write_string(body, swing_source);
    } else {
        body.push(0);
    }
    body.push(0); // Hand = 0 (Mainhand, Protocol 2225)
    wrap_game_batch(out, PK_ANIMATE, body);
}

// Decode Bedrock Animate (0x2C): returns (action_type, ok).
fn decode_animate_action(payload: const u8[:]) -> u8, bool {
    if payload.len < 2 { return 0, false; }
    return payload[0], true;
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

// Decode Bedrock PlayerAction (0x24):
//   EntityRuntimeID(VarUInt64), ActionType(ZigZag32), BlockPosition(3x ZigZag32), ...
fn decode_player_action(payload: const u8[:]) -> i32, i32, i32, i32, bool {
    let _, n1, ok1 = codec::read_i64(payload, 0);
    if !ok1 { return 0, 0, 0, 0, false; }
    var p = n1;
    let action_type, n2, ok2 = codec::read_zigzag32(payload, p);
    if !ok2 { return 0, 0, 0, 0, false; }
    p += n2;
    let bx, n3, ok3 = codec::read_zigzag32(payload, p);
    if !ok3 { return action_type, 0, 0, 0, true; }
    p += n3;
    let by, n4, ok4 = codec::read_zigzag32(payload, p);
    if !ok4 { return action_type, bx, 0, 0, true; }
    p += n4;
    let bz, _, ok5 = codec::read_zigzag32(payload, p);
    if !ok5 { return action_type, bx, by, 0, true; }
    return action_type, bx, by, bz, true;
}

// Helper: check if `hay` contains `needle` as a substring.
fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

// Vanilla Bedrock step-SFX for block placement (mirrors Go handler_blocks.go placeSoundForBlockName).
fn place_sound_for_block(name: const u8[:]) -> const u8[:] {
    if str_has_sub(name, "_log") || str_has_sub(name, "_wood") || str_has_sub(name, "_planks")
        || str_has_sub(name, "fence") || str_has_sub(name, "crafting_table") || str_has_sub(name, "chest")
        || str_has_sub(name, "bookshelf") || str_has_sub(name, "barrel") {
        return "step.wood";
    }
    if str_has_sub(name, "grass") || str_has_sub(name, "podzol") || str_has_sub(name, "mycelium") || str_has_sub(name, "moss") {
        return "step.grass";
    }
    if str_has_sub(name, "dirt") || str_has_sub(name, "farmland") || str_has_sub(name, "mud") {
        return "step.gravel";
    }
    if str_has_sub(name, "sand") || str_has_sub(name, "gravel") {
        return "step.sand";
    }
    if str_has_sub(name, "snow") {
        return "step.snow";
    }
    if str_has_sub(name, "_wool") {
        return "step.cloth";
    }
    if str_has_sub(name, "glass") {
        return "random.glass";
    }
    if str_has_sub(name, "ice") {
        return "step.ice";
    }
    return "step.stone";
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
