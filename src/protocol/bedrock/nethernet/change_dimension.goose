// Bedrock 26.66 (Protocol 2225) ChangeDimension (0x3D) & LoadingScreen (312) Codec + State Machine.
// Verified against official Mojang v1.26.66 JSON schemas:
//   ChangeDimensionPacket.json (id=61), ChangeDimensionPacketPayload.json,
//   ServerboundLoadingScreenPacket.json (id=312), PlayerActionType.json (ChangeDimensionAck=14).
namespace bedrock_proto;

import std;
import binary;
import protocol.codec;
import protocol.bedrock_packets;

const PK_CHANGE_DIMENSION_WIRE:           i32 = bedrock_packets::PK_CHANGE_DIMENSION;
const PK_SERVERBOUND_LOADING_SCREEN_WIRE: i32 = bedrock_packets::PK_SERVERBOUND_LOADING_SCREEN;
const PLAYER_ACTION_CHANGE_DIMENSION_ACK: i32 = bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK;
const LOADING_SCREEN_TYPE_UNKNOWN:        i32 = bedrock_packets::LOADING_SCREEN_TYPE_UNKNOWN;
const LOADING_SCREEN_TYPE_START:          i32 = bedrock_packets::LOADING_SCREEN_TYPE_START;
const LOADING_SCREEN_TYPE_END:            i32 = bedrock_packets::LOADING_SCREEN_TYPE_END;
const BEDROCK_DIM_OVERWORLD:              i32 = bedrock_packets::BEDROCK_DIM_OVERWORLD;
const BEDROCK_DIM_NETHER:                 i32 = bedrock_packets::BEDROCK_DIM_NETHER;
const BEDROCK_DIM_END:                    i32 = bedrock_packets::BEDROCK_DIM_END;
const LOADING_SCREEN_ID_MAX:              u32 = 0xFFFFFFFF;
const NNCD_MAX_COORD:                     f32 = 30000000.0;
const NNCD_MIN_CHANGE_DIM_WIRE:           i64 = 15;
const NNCD_MAX_CHANGE_DIM_WIRE:           i64 = 23;
const NNCD_MIN_LOADING_SCREEN_WIRE:       i64 = 2;
const NNCD_MAX_LOADING_SCREEN_WIRE:       i64 = 10;
const NNCD_DEFAULT_TIMEOUT_TICKS:         i32 = 600;

struct ChangeDimensionPayload {
    dimension_id:          i32  = 0,
    x:                     f32  = 0.0,
    y:                     f32  = 0.0,
    z:                     f32  = 0.0,
    respawn:               bool = false,
    has_loading_screen_id: bool = false,
    loading_screen_id:     u32  = 0,
}

struct LoadingScreenPayload {
    packet_type:           i32  = 0,
    has_loading_screen_id: bool = false,
    loading_screen_id:     u32  = 0,
}

struct ChangeDimensionState {
    in_progress:       bool = false,
    target_dim:        i32  = 0,
    target_x:          f32  = 0.0,
    target_y:          f32  = 0.0,
    target_z:          f32  = 0.0,
    loading_started:   bool = false,
    loading_ended:     bool = false,
    ack_received:      bool = false,
    has_expected_lsid: bool = false,
    expected_lsid:     u32  = 0,
    next_lsid:         u32  = 1,
    elapsed_ticks:     i32  = 0,
}

fn encode_change_dimension(
    out:                   u8[>..]&,
    dimension_id:          i32,
    x:                     f32,
    y:                     f32,
    z:                     f32,
    respawn:               bool,
    has_loading_screen_id: bool,
    loading_screen_id:     u32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, dimension_id);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(if respawn { 1 } else { 0 });
    if has_loading_screen_id {
        body.push(1);
        binary::write_u32le(body, loading_screen_id);
    } else {
        body.push(0);
    }
    bedrock_packets::wrap_game_batch(out, PK_CHANGE_DIMENSION_WIRE, body);
}

fn nncd_coord_valid(v: f32) -> bool {
    var tmp: u8[>..] = [];
    binary::write_f32le(tmp, v);
    let bits, ok = binary::read_u32le(tmp, 0);
    if !ok || (bits & 0x7F800000) == 0x7F800000 { return false; }
    return v >= -NNCD_MAX_COORD && v <= NNCD_MAX_COORD;
}

fn decode_change_dimension(body: const u8[:]) -> ChangeDimensionPayload, bool {
    var res = ChangeDimensionPayload {};
    if body.len < NNCD_MIN_CHANGE_DIM_WIRE || body.len > NNCD_MAX_CHANGE_DIM_WIRE {
        return res, false;
    }
    var off: i64 = 0;
    let dim, n_dim, ok_dim = codec::read_zigzag32(body, off);
    if !ok_dim || dim < BEDROCK_DIM_OVERWORLD || dim > BEDROCK_DIM_END { return res, false; }
    off += n_dim;
    let x, ok_x = binary::read_f32le(body, off);
    let y, ok_y = binary::read_f32le(body, off + 4);
    let z, ok_z = binary::read_f32le(body, off + 8);
    if !ok_x || !ok_y || !ok_z { return res, false; }
    if !nncd_coord_valid(x) || !nncd_coord_valid(y) || !nncd_coord_valid(z) { return res, false; }
    off += 12;
    if off + 2 > body.len { return res, false; }
    if body[off] > 1 || body[off + 1] > 1 { return res, false; }
    let respawn = body[off] == 1;
    let has_lsid = body[off + 1] == 1;
    off += 2;
    var lsid: u32 = 0;
    if has_lsid {
        let v, ok_ls = binary::read_u32le(body, off);
        if !ok_ls { return res, false; }
        lsid = v;
        off += 4;
    }
    if off != body.len { return res, false; }
    res.dimension_id = dim;
    res.x = x;
    res.y = y;
    res.z = z;
    res.respawn = respawn;
    res.has_loading_screen_id = has_lsid;
    res.loading_screen_id = lsid;
    return res, true;
}

fn encode_serverbound_loading_screen(
    out:                   u8[>..]&,
    packet_type:           i32,
    has_loading_screen_id: bool,
    loading_screen_id:     u32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, packet_type);
    if has_loading_screen_id {
        body.push(1);
        binary::write_u32le(body, loading_screen_id);
    } else {
        body.push(0);
    }
    bedrock_packets::wrap_game_batch(out, PK_SERVERBOUND_LOADING_SCREEN_WIRE, body);
}

fn decode_serverbound_loading_screen(body: const u8[:]) -> LoadingScreenPayload, bool {
    var res = LoadingScreenPayload {};
    if body.len < NNCD_MIN_LOADING_SCREEN_WIRE || body.len > NNCD_MAX_LOADING_SCREEN_WIRE {
        return res, false;
    }
    var off: i64 = 0;
    let ptype, n_pt, ok_pt = codec::read_zigzag32(body, off);
    if !ok_pt || ptype < LOADING_SCREEN_TYPE_UNKNOWN || ptype > LOADING_SCREEN_TYPE_END {
        return res, false;
    }
    off += n_pt;
    if off + 1 > body.len || body[off] > 1 { return res, false; }
    let has_lsid = body[off] == 1;
    off++;
    var lsid: u32 = 0;
    if has_lsid {
        let v, ok_ls = binary::read_u32le(body, off);
        if !ok_ls { return res, false; }
        lsid = v;
        off += 4;
    }
    if off != body.len { return res, false; }
    res.packet_type = ptype;
    res.has_loading_screen_id = has_lsid;
    res.loading_screen_id = lsid;
    return res, true;
}

// Encodes S->C PlayerAction(ChangeDimensionAck = 14) per Mojang v1.26.66 PlayerActionType.json.
fn encode_change_dimension_ack(out: u8[>..]&, runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_zigzag32(body, PLAYER_ACTION_CHANGE_DIMENSION_ACK);
    // Block Position (0, 0, 0) + Result Pos (0, 0, 0) + Face (0)
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_PLAYER_ACTION, body);
}

// Initiates a Bedrock 26.66 dimension transition: validates target dimension (0..2),
// allocates a unique non-zero loading_screen_id when alive (!respawn), updates state,
// and encodes the ChangeDimension (0x3D) packet into `pkt_out`.
fn begin_bedrock_change_dimension(
    st:         ChangeDimensionState&,
    target_dim: i32,
    x:          f32,
    y:          f32,
    z:          f32,
    respawn:    bool,
    pkt_out:    u8[>..]&,
) -> bool {
    pkt_out.clear();
    if target_dim < BEDROCK_DIM_OVERWORLD || target_dim > BEDROCK_DIM_END {
        return false;
    }
    if !nncd_coord_valid(x) || !nncd_coord_valid(y) || !nncd_coord_valid(z) {
        return false;
    }
    st.in_progress = true;
    st.target_dim = target_dim;
    st.target_x = x;
    st.target_y = y;
    st.target_z = z;
    st.loading_started = false;
    st.loading_ended = false;
    st.ack_received = false;
    st.elapsed_ticks = 0;

    var has_lsid = false;
    var lsid: u32 = 0;
    if !respawn {
        if st.next_lsid == 0 { st.next_lsid = 1; }
        lsid = st.next_lsid;
        st.next_lsid = if st.next_lsid == LOADING_SCREEN_ID_MAX { 1 } else { st.next_lsid + 1 };
        has_lsid = true;
    }
    st.has_expected_lsid = has_lsid;
    st.expected_lsid = lsid;

    encode_change_dimension(pkt_out, target_dim, x, y, z, respawn, has_lsid, lsid);
    return true;
}

// Processes C->S ServerboundLoadingScreen (312). Returns false if the client sent an
// unexpected loading screen ID (per Mojang ServerboundLoadingScreenPacket.json contract).
fn handle_bedrock_loading_screen(st: ChangeDimensionState&, body: const u8[:]) -> bool {
    if !st.in_progress { return false; }
    let ls, ok = decode_serverbound_loading_screen(body);
    if !ok { return false; }
    if ls.packet_type != LOADING_SCREEN_TYPE_START && ls.packet_type != LOADING_SCREEN_TYPE_END {
        return false;
    }
    if st.has_expected_lsid {
        if !ls.has_loading_screen_id || ls.loading_screen_id != st.expected_lsid {
            return false;
        }
    } else if ls.has_loading_screen_id {
        return false;
    }
    if ls.packet_type == LOADING_SCREEN_TYPE_START {
        if st.loading_started || st.loading_ended { return false; }
        st.loading_started = true;
    } else if ls.packet_type == LOADING_SCREEN_TYPE_END {
        if !st.loading_started || st.loading_ended { return false; }
        st.loading_ended = true;
    }
    return true;
}

// Processes C->S PlayerAction(ChangeDimensionAck = 14) and encodes the S->C response packets:
// PlayStatus(PLAYER_SPAWN) and S->C PlayerAction(ChangeDimensionAck).
fn handle_bedrock_change_dimension_ack(
    st:          ChangeDimensionState&,
    runtime_id:  u64,
    play_st_out: u8[>..]&,
    ack_pkt_out: u8[>..]&,
) -> bool {
    play_st_out.clear();
    ack_pkt_out.clear();
    if !st.in_progress { return false; }
    st.ack_received = true;
    st.in_progress = false;
    st.has_expected_lsid = false;
    st.expected_lsid = 0;
    st.elapsed_ticks = 0;
    bedrock_packets::encode_play_status(play_st_out, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    encode_change_dimension_ack(ack_pkt_out, runtime_id);
    return true;
}

// Resets an active or stale dimension transition while preserving monotonic `next_lsid`.
fn nncd_reset_state(st: ChangeDimensionState&) {
    st.in_progress = false;
    st.loading_started = false;
    st.loading_ended = false;
    st.ack_received = false;
    st.has_expected_lsid = false;
    st.expected_lsid = 0;
    st.elapsed_ticks = 0;
    if st.next_lsid == 0 { st.next_lsid = 1; }
}

// Advances the active transition timeout counter by 1 tick. Returns true and cleans up
// `st` when the transition exceeds `max_ticks` (defaults to NNCD_DEFAULT_TIMEOUT_TICKS).
fn nncd_tick_timeout(st: ChangeDimensionState&, max_ticks: i32) -> bool {
    if !st.in_progress { return false; }
    let limit = if max_ticks > 0 { max_ticks } else { NNCD_DEFAULT_TIMEOUT_TICKS };
    if st.elapsed_ticks < limit {
        st.elapsed_ticks += 1;
    }
    if st.elapsed_ticks >= limit {
        nncd_reset_state(st);
        return true;
    }
    return false;
}
