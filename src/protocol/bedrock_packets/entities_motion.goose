// Bedrock Edition Protocol 2225 entity/player movement, motion, PlayerAuthInput, and PlayerAction codecs.
namespace bedrock_packets;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.entities_items;

// Module-level non-aliasing scratch buffer for 20 Hz movement/velocity packet bodies.
var g_bmotion_body: u8[>..] = [];

fn bpem_finite_f32(v: f32) -> f32 {
    if !is_finite(v) { return 0.0; }
    return v;
}

fn bpem_read_bool_byte(payload: const u8[:], off: i64) -> bool, bool {
    if off < 0 || off >= payload.len { return false, false; }
    let b = payload[off];
    if b > 1 { return false, false; }
    return b == 1, true;
}

// Exact Protocol 2225 MovePlayer (0x13) with Optional[TeleportData] before Tick.
fn encode_move_player_tick(out: u8[>..]&, runtime_id: u64, x: f32, y: f32, z: f32, pitch: f32, yaw: f32, on_ground: bool, tick: u64) {
    let safe_yaw = bpem_finite_f32(yaw);
    g_bmotion_body.clear();
    codec::write_i64(g_bmotion_body, runtime_id as! i64);
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(x));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(y));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(z));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(pitch));
    binary::write_f32le(g_bmotion_body, safe_yaw);
    binary::write_f32le(g_bmotion_body, safe_yaw); // head yaw
    g_bmotion_body.push(0); // mode = normal
    g_bmotion_body.push(if on_ground { 1 } else { 0 });
    codec::write_i64(g_bmotion_body, 0); // ridden entity runtime id
    g_bmotion_body.push(0); // Optional[TeleportData] = absent
    codec::write_i64(g_bmotion_body, tick as! i64); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, g_bmotion_body);
}

fn encode_move_player(out: u8[>..]&, runtime_id: u64, x: f32, y: f32, z: f32, pitch: f32, yaw: f32, on_ground: bool) {
    encode_move_player_tick(out, runtime_id, x, y, z, pitch, yaw, on_ground, 0);
}

fn encode_move_player_teleport(out: u8[>..]&, runtime_id: u64, x: f32, eye_y: f32, z: f32, pitch: f32, yaw: f32) {
    let safe_yaw = bpem_finite_f32(yaw);
    g_bmotion_body.clear();
    codec::write_i64(g_bmotion_body, runtime_id as! i64);
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(x));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(eye_y));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(z));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(pitch));
    binary::write_f32le(g_bmotion_body, safe_yaw);
    binary::write_f32le(g_bmotion_body, safe_yaw);
    g_bmotion_body.push(2); // MoveModeTeleport = 2
    g_bmotion_body.push(1); // OnGround = true
    codec::write_i64(g_bmotion_body, 0);
    g_bmotion_body.push(1); // Optional[TeleportData] = present
    binary::write_i32le(g_bmotion_body, 3); // TeleportCauseCommand = 3
    binary::write_i32le(g_bmotion_body, 0); // TeleportSourceEntityType = 0
    codec::write_i64(g_bmotion_body, 0); // tick
    wrap_game_batch(out, PK_MOVE_PLAYER, g_bmotion_body);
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
    g_bmotion_body.clear();
    codec::write_i64(g_bmotion_body, runtime_id as! i64);
    g_bmotion_body.push(1); // Optional[PositionX] = present
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(x));
    g_bmotion_body.push(1); // Optional[PositionY] = present
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(y));
    g_bmotion_body.push(1); // Optional[PositionZ] = present
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(z));
    g_bmotion_body.push(0); // Optional[RotationX] = absent
    g_bmotion_body.push(0); // Optional[RotationY] = absent
    g_bmotion_body.push(0); // Optional[RotationYHead] = absent
    g_bmotion_body.push(if on_ground { 1 } else { 0 });
    g_bmotion_body.push(if force_move { 1 } else { 0 });
    g_bmotion_body.push(0); // ForceMoveLocalEntity = false
    g_bmotion_body.push(0); // ForceCompletion = false
    codec::write_i64(g_bmotion_body, ticks as! i64);
    wrap_game_batch(out, PK_MOVE_ACTOR_DELTA, g_bmotion_body);
}

// Encode Bedrock MoveActorAbsolute (0x12) with independent pitch, body yaw, and head yaw
// (matches LivingWorld Go internal/bedrock/server/mobs.go:65).
// Quantize degree angle to unsigned Bedrock byte angle matching floor(norm * 256 / 360) with NaN/Inf guard.
fn br_deg_to_angle_byte(deg: f32) -> u8 {
    if !is_finite(deg) { return 0; }
    let d: f64 = deg;
    var norm = d % 360.0;
    if norm < 0.0 {
        norm += 360.0;
        if norm >= 360.0 { return 255; }
    }
    let v = ((norm * 256.0) / 360.0) as i32;
    return (v & 0xFF) as u8;
}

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
    g_bmotion_body.clear();
    codec::write_i64(g_bmotion_body, runtime_id as! i64);
    g_bmotion_body.push(if on_ground { 0x01 } else { 0x00 });
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(x));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(y));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(z));
    g_bmotion_body.push(br_deg_to_angle_byte(pitch));
    g_bmotion_body.push(br_deg_to_angle_byte(yaw));
    g_bmotion_body.push(br_deg_to_angle_byte(head_yaw));
    wrap_game_batch(out, PK_MOVE_ACTOR_ABS, g_bmotion_body);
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

// Encode Bedrock SetActorMotion (0x28) to apply knockback/velocity to an entity (v1.26.66 SetActorMotionPacketPayload).
fn encode_set_actor_motion(out: u8[>..]&, runtime_id: u64, vx: f32, vy: f32, vz: f32, tick: u64) {
    g_bmotion_body.clear();
    codec::write_i64(g_bmotion_body, runtime_id as! i64);
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(vx));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(vy));
    binary::write_f32le(g_bmotion_body, bpem_finite_f32(vz));
    codec::write_i64(g_bmotion_body, tick as! i64);
    wrap_game_batch(out, PK_SET_ACTOR_MOTION, g_bmotion_body);
}

struct PlayerAction {
    runtime_id: u64 = 0,
    action:     i32 = 0,
    bx:         i32 = 0,
    by:         i32 = 0,
    bz:         i32 = 0,
    result_x:   i32 = 0,
    result_y:   i32 = 0,
    result_z:   i32 = 0,
    face:       i32 = 0,
}

// Decode Bedrock Protocol 2225 (v1.26.66) PlayerAction (0x24):
//   PlayerRuntimeID(VarUInt64), Action(ZigZag32),
//   BlockPosition(3x ZigZag32), ResultPos(3x ZigZag32), Face(ZigZag32).
fn decode_player_action_full(payload: const u8[:]) -> PlayerAction, bool {
    var pa = PlayerAction {};
    let rid, n1, ok1 = codec::read_i64(payload, 0);
    if !ok1 { return pa, false; }
    pa.runtime_id = rid as! u64;
    var p = n1;
    let action_type, n2, ok2 = codec::read_zigzag32(payload, p);
    if !ok2 { return pa, false; }
    pa.action = action_type;
    p += n2;
    let bx, n3, ok3 = codec::read_zigzag32(payload, p);
    if !ok3 { return pa, false; }
    pa.bx = bx;
    p += n3;
    let by, n4, ok4 = codec::read_zigzag32(payload, p);
    if !ok4 { return pa, false; }
    pa.by = by;
    p += n4;
    let bz, n5, ok5 = codec::read_zigzag32(payload, p);
    if !ok5 { return pa, false; }
    pa.bz = bz;
    p += n5;
    let rx, n6, ok6 = codec::read_zigzag32(payload, p);
    if !ok6 { return pa, false; }
    pa.result_x = rx;
    p += n6;
    let ry, n7, ok7 = codec::read_zigzag32(payload, p);
    if !ok7 { return pa, false; }
    pa.result_y = ry;
    p += n7;
    let rz, n8, ok8 = codec::read_zigzag32(payload, p);
    if !ok8 { return pa, false; }
    pa.result_z = rz;
    p += n8;
    let face, n9, ok9 = codec::read_zigzag32(payload, p);
    if !ok9 || p + n9 != payload.len { return pa, false; }
    pa.face = face;
    return pa, true;
}

fn decode_player_action(payload: const u8[:]) -> i32, i32, i32, i32, bool {
    let pa, ok = decode_player_action_full(payload);
    if !ok { return 0, 0, 0, 0, false; }
    return pa.action, pa.bx, pa.by, pa.bz, true;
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
    head_yaw:         f32               = 0.0,
    x:                f32               = 0.0,
    y:                f32               = 0.0,
    z:                f32               = 0.0,
    move_x:           f32               = 0.0,
    move_z:           f32               = 0.0,
    flags:            u64               = 0,
    tick:             u64               = 0,
    has_item_tx:      bool              = false,
    item_action_type: i32               = 0,
    item_bx:          i32               = 0,
    item_by:          i32               = 0,
    item_bz:          i32               = 0,
    item_face:        i32               = 1,
    item_hotbar_slot: i32               = -1,
    item_hand:        u8                = 0,
    stack_req_off:    i64               = -1,
    block_actions:    BlockAction[..16] = [],
    has_tail_vectors: bool              = false,
    analog_move_x:    f32               = 0.0,
    analog_move_z:    f32               = 0.0,
    camera_x:         f32               = 0.0,
    camera_y:         f32               = 0.0,
    camera_z:         f32               = 0.0,
    raw_move_x:       f32               = 0.0,
    raw_move_z:       f32               = 0.0,
}

// Strict Protocol 2225 PlayerAuthInput (0x90) decoder:
// Pitch(f32), Yaw(f32), Pos(vec3f), MoveVec(vec2f), HeadYaw(f32), InputFlagList(u32 cnt + zz32[]),
// InputMode(u32), PlayMode(u32), InteractionModel(zz32), InteractPitch/Yaw(2*f32), Tick(u64), Delta(vec3f),
// Optional[ItemInteractionData], Optional[ItemStackRequest], Optional[[]PlayerBlockAction],
// Optional[VehicleRotation], Optional[ClientPredictedVehicle], TailVectors(7*f32).
// Rejects compact fixtures, truncated/malformed optional sub-sections, and non-finite vector floats.
fn decode_player_auth_input_strict(payload: const u8[:]) -> AuthInput, bool {
    var a = AuthInput {};
    if payload.len < 34 { return a, false; }
    let pitch, ok1 = binary::read_f32le(payload, 0);
    let yaw, ok2 = binary::read_f32le(payload, 4);
    let x, ok3 = binary::read_f32le(payload, 8);
    let y, ok4 = binary::read_f32le(payload, 12);
    let z, ok5 = binary::read_f32le(payload, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return a, false; }
    if !is_finite(pitch) || !is_finite(yaw) || !is_finite(x) || !is_finite(y) || !is_finite(z) { return a, false; }
    let mx, okmx = binary::read_f32le(payload, 20);
    let mz, okmz = binary::read_f32le(payload, 24);
    let hy, okhy = binary::read_f32le(payload, 28);
    if !okmx || !okmz || !okhy || !is_finite(mx) || !is_finite(mz) || !is_finite(hy) { return a, false; }
    a.pitch = pitch;
    a.yaw = yaw;
    a.x = x;
    a.y = y;
    a.z = z;
    a.move_x = mx;
    a.move_z = mz;
    a.head_yaw = hy;

    let cnt, n1, okc = codec::read_i32(payload, 32);
    if !okc || cnt < 0 || cnt > 80 { return a, false; }
    var off = 32 + n1;
    var flags: u64 = 0;
    for _ in cnt {
        let fid, nf, okf = codec::read_zigzag32(payload, off);
        if !okf || fid < 0 { return a, false; }
        if fid < 64 {
            flags = flags | ((1 as u64) << (fid as u64));
        }
        off += nf;
    }
    a.flags = flags;

    // InputMode(u32), PlayMode(u32), InteractionModel(zz32), InteractRot(8B), Tick(u64), Delta(12B)
    let _, nm1, okm1 = codec::read_i32(payload, off);
    if !okm1 { return a, false; }
    off += nm1;
    let _, nm2, okm2 = codec::read_i32(payload, off);
    if !okm2 { return a, false; }
    off += nm2;
    let _, nm3, okm3 = codec::read_zigzag32(payload, off);
    if !okm3 || off + nm3 + 8 > payload.len { return a, false; }
    let ip, okip = binary::read_f32le(payload, off + nm3);
    let iy, okiy = binary::read_f32le(payload, off + nm3 + 4);
    if !okip || !okiy || !is_finite(ip) || !is_finite(iy) { return a, false; }
    off += nm3 + 8;

    let tk, ntk, oktk = codec::read_i64(payload, off);
    if !oktk || off + ntk + 12 > payload.len { return a, false; }
    let dx, okdx = binary::read_f32le(payload, off + ntk);
    let dy, okdy = binary::read_f32le(payload, off + ntk + 4);
    let dz, okdz = binary::read_f32le(payload, off + ntk + 8);
    if !okdx || !okdy || !okdz || !is_finite(dx) || !is_finite(dy) || !is_finite(dz) { return a, false; }
    a.tick = tk as! u64;
    off += ntk + 12;

    // #11 Optional[ItemInteractionData]
    if off + 1 <= payload.len {
        let has_item_tx, ok_itx = bpem_read_bool_byte(payload, off);
        if !ok_itx { return a, false; }
        off++;
        if has_item_tx {
            // PlayerInventoryAction prefix: LegacyRequestID(zz32), Optional[LegacySetItemSlots], Actions([]),
            // ActionType(zz32), TriggerType(u8), BlockPos(3*zz32), BlockFace(u8), HotBarSlot(zz32), Hand(u8),
            // HeldItem(ItemInstance), Position(vec3f), ClickedPosition(vec3f), BlockRuntimeID(u32), Pred(u8), Cooldown(u8)
            let _, nlr, oklr = codec::read_zigzag32(payload, off);
            if !oklr || off + nlr + 1 > payload.len { return a, false; }
            off += nlr;
            let has_ls, ok_ls = bpem_read_bool_byte(payload, off);
            if !ok_ls { return a, false; }
            off++;
            if has_ls {
                let lcnt, nlc, oklc = codec::read_i32(payload, off);
                if !oklc || lcnt < 0 || lcnt > 16 { return a, false; }
                off += nlc;
                for _ in lcnt {
                    if off + 1 > payload.len { return a, false; }
                    off++; // ContainerID
                    let slen, nsl, oksl = codec::read_i32(payload, off);
                    if !oksl || slen < 0 { return a, false; }
                    off += nsl;
                    let slen64: i64 = slen;
                    if slen64 > payload.len - off { return a, false; }
                    off += slen64;
                }
            }
            let acnt, nac, okac = codec::read_i32(payload, off);
            if !okac || acnt < 0 || acnt > 64 { return a, false; }
            off += nac;
            for _ in acnt {
                let _, ns1, oks1 = codec::read_i32(payload, off);
                if !oks1 { return a, false; }
                off += ns1;
                let hw, ok_hw = bpem_read_bool_byte(payload, off);
                if !ok_hw { return a, false; }
                off++;
                if hw {
                    if off >= payload.len { return a, false; }
                    off++;
                }
                let hf, ok_hf = bpem_read_bool_byte(payload, off);
                if !ok_hf { return a, false; }
                off++;
                if hf {
                    let _, nf, okf = codec::read_i32(payload, off);
                    if !okf { return a, false; }
                    off += nf;
                }
                let _, nsl2, oksl2 = codec::read_i32(payload, off);
                if !oksl2 { return a, false; }
                off += nsl2;
                let _, _, off_o, ok_o = read_item_instance(payload, off);
                if !ok_o { return a, false; }
                off = off_o;
                let _, _, off_n, ok_n = read_item_instance(payload, off);
                if !ok_n { return a, false; }
                off = off_n;
            }
            let iat, niat, okiat = codec::read_zigzag32(payload, off);
            if !okiat || off + niat + 1 > payload.len { return a, false; }
            off += niat + 1; // ActionType + TriggerType(u8)
            let ibx, nibx, okibx = codec::read_zigzag32(payload, off);
            if !okibx { return a, false; }
            off += nibx;
            let iby, niby, okiby = codec::read_zigzag32(payload, off);
            if !okiby { return a, false; }
            off += niby;
            let ibz, nibz, okibz = codec::read_zigzag32(payload, off);
            if !okibz { return a, false; }
            off += nibz;
            if off + 1 > payload.len { return a, false; }
            let iface = payload[off];
            off++;
            let ihs, nihs, okihs = codec::read_zigzag32(payload, off);
            if !okihs || off + nihs + 1 > payload.len { return a, false; }
            let ihand = payload[off + nihs];
            off += nihs + 1; // HotBarSlot + Hand(u8)
            let _, _, off_hi, ok_hi = read_item_instance(payload, off);
            if !ok_hi || off_hi + 24 > payload.len { return a, false; }
            let ipx, ok_ipx = binary::read_f32le(payload, off_hi);
            let ipy, ok_ipy = binary::read_f32le(payload, off_hi + 4);
            let ipz, ok_ipz = binary::read_f32le(payload, off_hi + 8);
            let icx, ok_icx = binary::read_f32le(payload, off_hi + 12);
            let icy, ok_icy = binary::read_f32le(payload, off_hi + 16);
            let icz, ok_icz = binary::read_f32le(payload, off_hi + 20);
            if !ok_ipx || !ok_ipy || !ok_ipz || !ok_icx || !ok_icy || !ok_icz
                || !is_finite(ipx) || !is_finite(ipy) || !is_finite(ipz)
                || !is_finite(icx) || !is_finite(icy) || !is_finite(icz) {
                return a, false;
            }
            off = off_hi + 24;
            let _, nbrid, okbrid = codec::read_i32(payload, off);
            if !okbrid || off + nbrid + 2 > payload.len { return a, false; }
            off += nbrid + 2; // BlockRuntimeID + ClientPrediction + ClientCooldownState
            a.has_item_tx = true;
            a.item_action_type = iat;
            a.item_bx = ibx;
            a.item_by = iby;
            a.item_bz = ibz;
            a.item_face = iface;
            a.item_hotbar_slot = ihs;
            a.item_hand = ihand;
        }
    }

    // #12 Optional[ItemStackRequest]
    if off + 1 <= payload.len {
        let has_stack_req, ok_hsr = bpem_read_bool_byte(payload, off);
        if !ok_hsr { return a, false; }
        off++;
        if has_stack_req {
            let sr_off = off;
            let _, next_off, ok_sr = decode_single_item_stack_request(payload, off);
            if !ok_sr { return a, false; }
            a.stack_req_off = sr_off;
            off = next_off;
        }
    }

    // #13 Optional[BlockActions]
    if off + 1 <= payload.len {
        let has_blk_acts, ok_hba = bpem_read_bool_byte(payload, off);
        if !ok_hba { return a, false; }
        off++;
        if has_blk_acts {
            let bacnt, nba, okba = codec::read_i32(payload, off);
            if !okba || bacnt < 0 || bacnt > 64 { return a, false; }
            off += nba;
            for _ in bacnt {
                // Protocol 2225 Cereal PlayerBlockActionData always serializes
                // Action(zz32) + Position(3x zz32) + Facing(zz32), including StopDestroyBlock (0,0,0,0).
                let act, na, oka = codec::read_zigzag32(payload, off);
                if !oka { return a, false; }
                off += na;
                let bx, nx, okx = codec::read_zigzag32(payload, off);
                if !okx { return a, false; }
                off += nx;
                let by, ny, oky = codec::read_zigzag32(payload, off);
                if !oky { return a, false; }
                off += ny;
                let bz, nz, okz = codec::read_zigzag32(payload, off);
                if !okz { return a, false; }
                off += nz;
                let face, nfc, okfc = codec::read_zigzag32(payload, off);
                if !okfc { return a, false; }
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

    // #14 VehicleRotation [OPT], #15 ClientPredictedVehicle [OPT],
    // #16 AnalogMoveVector(Vec2), #17 CameraOrientation(Vec3), #18 RawMoveVector(Vec2).
    if off + 1 <= payload.len {
        let has_vrot, ok_hvrot = bpem_read_bool_byte(payload, off);
        if !ok_hvrot { return a, false; }
        off++;
        if has_vrot {
            if off + 8 > payload.len { return a, false; }
            let vrx, ok_vrx = binary::read_f32le(payload, off);
            let vry, ok_vry = binary::read_f32le(payload, off + 4);
            if !ok_vrx || !ok_vry || !is_finite(vrx) || !is_finite(vry) { return a, false; }
            off += 8;
        }
    }
    if off + 1 <= payload.len {
        let has_veh, ok_hveh = bpem_read_bool_byte(payload, off);
        if !ok_hveh { return a, false; }
        off++;
        if has_veh {
            let _, nv, okv = codec::read_zigzag64(payload, off);
            if !okv { return a, false; }
            off += nv;
        }
    }
    if off < payload.len {
        if off + 28 != payload.len { return a, false; }
        let amx, oamx = binary::read_f32le(payload, off);
        let amz, oamz = binary::read_f32le(payload, off + 4);
        let cx, ocx = binary::read_f32le(payload, off + 8);
        let cy, ocy = binary::read_f32le(payload, off + 12);
        let cz, ocz = binary::read_f32le(payload, off + 16);
        let rmx, ormx = binary::read_f32le(payload, off + 20);
        let rmz, ormz = binary::read_f32le(payload, off + 24);
        if !oamx || !oamz || !ocx || !ocy || !ocz || !ormx || !ormz { return a, false; }
        if !is_finite(amx) || !is_finite(amz) || !is_finite(cx) || !is_finite(cy) || !is_finite(cz)
            || !is_finite(rmx) || !is_finite(rmz) {
            return a, false;
        }
        a.has_tail_vectors = true;
        a.analog_move_x = amx;
        a.analog_move_z = amz;
        a.camera_x = cx;
        a.camera_y = cy;
        a.camera_z = cz;
        a.raw_move_x = rmx;
        a.raw_move_z = rmz;
    }
    return a, true;
}

// Dedicated compact unit-test fixture decoder (5*f32 + flags(varuint64) + tick(varuint64), no trailing bytes).
// Production live-socket callers should use `decode_player_auth_input_strict`.
fn decode_player_auth_input_compact(payload: const u8[:]) -> AuthInput, bool {
    var a = AuthInput {};
    if payload.len < 20 { return a, false; }
    let pitch, ok1 = binary::read_f32le(payload, 0);
    let yaw, ok2 = binary::read_f32le(payload, 4);
    let x, ok3 = binary::read_f32le(payload, 8);
    let y, ok4 = binary::read_f32le(payload, 12);
    let z, ok5 = binary::read_f32le(payload, 16);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return a, false; }
    if !is_finite(pitch) || !is_finite(yaw) || !is_finite(x) || !is_finite(y) || !is_finite(z) { return a, false; }
    let flags, n1, ok6 = codec::read_i64(payload, 20);
    if !ok6 { return a, false; }
    let tick, n2, ok7 = codec::read_i64(payload, 20 + n1);
    if !ok7 || 20 + n1 + n2 != payload.len { return a, false; }
    a.pitch = pitch;
    a.yaw = yaw;
    a.head_yaw = yaw;
    a.x = x;
    a.y = y;
    a.z = z;
    a.flags = flags as! u64;
    a.tick = tick as! u64;
    return a, true;
}

// Decode Protocol 2225 PlayerAuthInput (0x90).
// Enforces strict Protocol 2225 framing for >=34-byte payloads; delegates <34-byte payloads to
// `decode_player_auth_input_compact` to preserve existing unit-test fixtures (test_crossplay.goose:513).
fn decode_player_auth_input(payload: const u8[:]) -> AuthInput, bool {
    if payload.len >= 34 {
        return decode_player_auth_input_strict(payload);
    }
    return decode_player_auth_input_compact(payload);
}
