// Java Edition Play-state chat message and slash-command handlers.
namespace java_proto;

import std;
import math;
import binary;
import core.net;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.permission;
import command.command;
import plugin.plugin;
import world.chunk;
import world.terrain;
import world.world;
import entity.player;
import entity.mob;
import entity.boss;
import entity.sound;
import protocol.codec;
import protocol.nbt;
import protocol.blockconv;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.respawn;
import protocol.java.play_actions_quickmove;

const TP_GRACE_NS_COMMAND:   i64 = 1000000000;
const TP_ID_COMMAND:         i32 = 2;
const CB_PLAY_CHUNKS_BIOMES: i32 = 13; // MC 26.3 play/clientbound/minecraft:chunks_biomes
const CB_PLAY_DISCONNECT:    i32 = 32; // MC 26.3 play/clientbound/minecraft:disconnect
const RESPAWN_KEEP_ALL_DATA: u8  = 3;  // 0x01 KEEP_ATTRIBUTES | 0x02 KEEP_ENTITY_DATA
const JVAC_MAX_CHAT_CHARS:   i32 = 256;
const JVAC_MAX_CMD_CHARS:    i32 = 32767;

fn jvac_has_illegal_chat_char(text: const u8[:]) -> bool {
    for i in text.len {
        let b = text[i];
        if b < 0x20 || b == 0x7F { return true; }
        if b == 0xC2 && i + 1 < text.len && text[i + 1] == 0xA7 { return true; }
    }
    return false;
}

fn jvac_utf8_truncate_len(text: const u8[:], max_bytes: i64) -> i64 {
    if max_bytes <= 0 { return 0; }
    if text.len <= max_bytes { return text.len; }
    var n = max_bytes;
    while n > 0 && (text[n] & 0xC0) == 0x80 {
        n--;
    }
    return n;
}

fn jvac_push_chat_relay(s: Server&, target_entity_id: i32, text: const u8[:]) {
    if s.pending_chats.len >= 16 || text.len == 0 { return; }
    var relay = JavaChatRelay { target_entity_id: target_entity_id };
    let n = jvac_utf8_truncate_len(text, 160);
    for i in n { relay.text.push(text[i]); }
    s.pending_chats.push(relay);
}

// Hoisted non-aliasing module-level scratch buffers for Java chat, command, and /fillbiome packet encoding.
var _chat_bpal_buf:       u8[>..] = [];
var _chat_biome_body_buf: u8[>..] = [];
var _chat_biome_sec_buf:  u8[>..] = [];
var _chat_biome_pkt_buf:  u8[>..] = [];
var _chat_line_buf:       u8[>..] = [];
var _chat_cmd_log_buf:    u8[>..] = [];
var _chat_pkt_buf:        u8[>..] = [];
var _chat_nbt_doc = nbt::NbtDoc {};
var _chat_nbt_err: u8[>..] = [];

// Encode one 4x4x4 (64-cell) biome PalettedContainer matching Java 26.3 & chunks.goose:240-314.
fn append_chunk_biomes_section(sec_data: u8[>..]&, c: chunk::Chunk&, sec: i32) {
    let b_uni, b_uval = chunk::is_section_uniform_biome(c, sec);
    if b_uni {
        sec_data.push(0);
        codec::write_i32(sec_data, b_uval);
        return;
    }
    _chat_bpal_buf.clear();
    for bi in 64 {
        let b = chunk::get_biome_sec_cell(c, sec, bi);
        var seen = false;
        for pi in _chat_bpal_buf.len {
            if _chat_bpal_buf[pi] == b {
                seen = true;
                break;
            }
        }
        if !seen { _chat_bpal_buf.push(b); }
    }
    if _chat_bpal_buf.len <= 1 {
        sec_data.push(0);
        codec::write_i32(sec_data, if _chat_bpal_buf.len == 1 { _chat_bpal_buf[0] } else { 41 });
    } else if _chat_bpal_buf.len > 8 {
        let bbits: u8 = 7;
        sec_data.push(bbits);
        let b_per_long: i32 = 64 / (bbits as i32);
        let bmask:      u64 = ((1 as u64) << bbits) - 1;
        var bcur: u64 = 0;
        var bpos: u64 = 0;
        var bcnt: i32 = 0;
        for bi in 64 {
            let b = chunk::get_biome_sec_cell(c, sec, bi) as u64;
            bcur = bcur | ((b & bmask) << bpos);
            bpos += bbits;
            bcnt++;
            if bcnt == b_per_long {
                binary::write_u64be(sec_data, bcur);
                bcur = 0;
                bpos = 0;
                bcnt = 0;
            }
        }
        if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
    } else {
        var bbits: u8 = 1;
        if _chat_bpal_buf.len > 4 {
            bbits = 3;
        } else if _chat_bpal_buf.len > 2 {
            bbits = 2;
        }
        sec_data.push(bbits);
        codec::write_i32(sec_data, _chat_bpal_buf.len as i32);
        for pi in _chat_bpal_buf.len { codec::write_i32(sec_data, _chat_bpal_buf[pi]); }
        let b_per_long: i32 = 64 / (bbits as i32);
        let bmask:      u64 = ((1 as u64) << bbits) - 1;
        var bcur: u64 = 0;
        var bpos: u64 = 0;
        var bcnt: i32 = 0;
        for bi in 64 {
            let b = chunk::get_biome_sec_cell(c, sec, bi);
            var pidx: u64 = 0;
            for pi in _chat_bpal_buf.len {
                if _chat_bpal_buf[pi] == b {
                    pidx = pi as u64;
                    break;
                }
            }
            bcur = bcur | ((pidx & bmask) << bpos);
            bpos += bbits;
            bcnt++;
            if bcnt == b_per_long {
                binary::write_u64be(sec_data, bcur);
                bcur = 0;
                bpos = 0;
                bcnt = 0;
            }
        }
        if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
    }
}

fn is_fillbiome_token(tok: const u8[:]) -> bool {
    let name = command::canonical_command(tok);
    return name == "fillbiome" || name == "minecraft:fillbiome" || name == "/fillbiome" || name == "/minecraft:fillbiome";
}

fn is_execute_token(tok: const u8[:]) -> bool {
    let name = command::canonical_command(tok);
    return name == "execute" || name == "minecraft:execute" || name == "/execute" || name == "/minecraft:execute";
}

// Broadcast ClientboundChunksBiomesPacket (CB 13) for chunks mutated by /fillbiome
// (including /execute ... run fillbiome ...).
fn broadcast_fillbiome_chunks(
    s:       Server&,
    c:       JavaConn&,
    w:       world::World&,
    pmgr:    player::Manager&,
    cmd_str: const u8[:],
    pdim:    i32,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let args = command::tokenize_args(cmd_str);
    if args.tokens.len < 8 { return; }
    var sx = pmgr.players[c.player_idx].x;
    var sz = pmgr.players[c.player_idx].z;
    var fb_idx: i64 = -1;
    if is_fillbiome_token(args.tokens[0]) {
        fb_idx = 0;
    } else if is_execute_token(args.tokens[0]) {
        var i: i64 = 1;
        while i + 1 < args.tokens.len {
            let sub = command::canonical_command(args.tokens[i]);
            if sub == "run" {
                let next_idx = i + 1;
                if is_fillbiome_token(args.tokens[next_idx]) {
                    fb_idx = next_idx;
                    break;
                }
                if is_execute_token(args.tokens[next_idx]) {
                    i = next_idx + 1;
                    continue;
                }
                return;
            }
            if sub == "positioned" && i + 3 < args.tokens.len && command::canonical_command(args.tokens[i + 1]) != "as" {
                let nx, ox = command::parse_coord_f64(args.tokens[i + 1], sx);
                let nz, oz = command::parse_coord_f64(args.tokens[i + 3], sz);
                if ox && oz {
                    sx = nx;
                    sz = nz;
                    i += 4;
                    continue;
                }
            }
            if sub == "at" && i + 1 < args.tokens.len {
                let tidx = player::find_by_name(pmgr, args.tokens[i + 1]);
                if tidx >= 0 && pmgr.players[tidx].online {
                    sx = pmgr.players[tidx].x;
                    sz = pmgr.players[tidx].z;
                }
                i += 2;
                continue;
            }
            i++;
        }
    }
    if fb_idx < 0 || fb_idx + 7 >= args.tokens.len { return; }
    let x1, ox1 = command::parse_coord_int(args.tokens[fb_idx + 1], sx);
    let z1, oz1 = command::parse_coord_int(args.tokens[fb_idx + 3], sz);
    let x2, ox2 = command::parse_coord_int(args.tokens[fb_idx + 4], sx);
    let z2, oz2 = command::parse_coord_int(args.tokens[fb_idx + 6], sz);
    if !ox1 || !oz1 || !ox2 || !oz2 { return; }
    let min_cx = world::floor_div16(min(x1, x2));
    let max_cx = world::floor_div16(max(x1, x2));
    let min_cz = world::floor_div16(min(z1, z2));
    let max_cz = world::floor_div16(max(z1, z2));

    var cxs:   i32[..64] = [];
    var czs:   i32[..64] = [];
    var cidxs: i64[..64] = [];
    var cz = min_cz;
    while cz <= max_cz && cidxs.len < 64 {
        var cx = min_cx;
        while cx <= max_cx && cidxs.len < 64 {
            let cidx = world::find_chunk_dim(w, pdim, cx, cz);
            if cidx >= 0 {
                cxs.push(cx);
                czs.push(cz);
                cidxs.push(cidx);
            }
            cx++;
        }
        cz++;
    }
    if cidxs.len == 0 { return; }

    _chat_biome_body_buf.clear();
    codec::write_i32(_chat_biome_body_buf, cidxs.len as i32);
    for i in cidxs.len {
        let cx = cxs[i];
        let cz = czs[i];
        let cidx = cidxs[i];
        let packed_pos: u64 = (((cz as! u32) as u64) << 32) | (cx as! u32);
        binary::write_u64be(_chat_biome_body_buf, packed_pos);
        _chat_biome_sec_buf.clear();
        for sec in chunk::SECTIONS {
            append_chunk_biomes_section(_chat_biome_sec_buf, w.chunks[cidx], sec);
        }
        codec::write_i32(_chat_biome_body_buf, _chat_biome_sec_buf.len as i32);
        _chat_biome_body_buf.append(_chat_biome_sec_buf);
    }
    _chat_biome_pkt_buf.clear();
    codec::frame_java_packet(_chat_biome_pkt_buf, CB_PLAY_CHUNKS_BIOMES, _chat_biome_body_buf);
    broadcast_play_dim(s, pmgr, pdim, _chat_biome_pkt_buf);
}

struct PendingFallingSummon {
    x:           i32,
    y:           i32,
    z:           i32,
    block_state: u16,
    dim:         i32 = 0,
}

var g_pending_falling_summons: PendingFallingSummon[>..] = [];

fn has_pending_falling_summons() -> bool {
    return g_pending_falling_summons.len > 0;
}

fn drain_pending_falling_summons(out: PendingFallingSummon[>..]&) {
    for item in g_pending_falling_summons {
        out.push(item);
    }
    g_pending_falling_summons.clear();
}

fn find_cmd_first_arg(cmd_str: const u8[:], bare: const u8[:], full: const u8[:]) -> u8[..160] {
    let empty: u8[..160] = "";
    let args = command::tokenize_args(cmd_str);
    for i in args.tokens.len {
        if i + 1 >= args.tokens.len { break; }
        if i == 0 || command::canonical_command(args.tokens[i - 1]) == "run" {
            let tok = command::canonical_command(args.tokens[i]);
            let nm: const u8[:] = if tok.len > 0 && tok[0] == '/' { tok[1..] } else { tok };
            if nm == bare || nm == full { return args.tokens[i + 1]; }
            if nm != "execute" && nm != "minecraft:execute" { break; }
        }
    }
    return empty;
}

fn is_java_ban_ip_match(peer_ip: const u8[:], target: const u8[:]) -> bool {
    if peer_ip.len == 0 || target.len == 0 { return false; }
    if command::is_valid_ipv4_or_v6(target) && command::eq_ci(peer_ip, target) { return true; }
    // CommandResult.target_name caps at 32 bytes, truncating uncompressed IPv6 (>32 chars).
    return target.len == 32 && peer_ip.len > 32 && command::is_ip_banned(peer_ip) && command::eq_ci(peer_ip[..32], target);
}

fn kick_conns_by_ip(s: Server&, target: const u8[:], reason: const u8[:]) -> i32 {
    if target.len == 0 { return 0; }
    var kicked: i32 = 0;
    for &tc in s.conns {
        if tc.fd < 0 || tc.tx_error || tc.state == ConnState.Closed || !is_java_ban_ip_match(tc.peer_ip, target) { continue; }
        _chat_pkt_buf.clear();
        match tc.state {
            Play => {
                _chat_biome_body_buf.clear();
                if reason.len > 0 { nbt::write_translate_component(_chat_biome_body_buf, "multiplayer.disconnect.banned_ip.reason", reason); }
                else { nbt::begin_network_compound(_chat_biome_body_buf); nbt::write_string(_chat_biome_body_buf, "translate", "multiplayer.disconnect.banned_ip"); nbt::end_compound(_chat_biome_body_buf); }
                codec::frame_java_packet(_chat_pkt_buf, CB_PLAY_DISCONNECT, _chat_biome_body_buf);
            },
            Configuration => { _chat_line_buf.clear(); format(_chat_line_buf, "You have been IP banned from this server", if reason.len > 0 { ": " } else { "." }, reason); java_packets::encode_config_disconnect(_chat_pkt_buf, _chat_line_buf); },
            Login => {
                _chat_line_buf.clear();
                if reason.len > 0 { _chat_biome_body_buf.clear(); append_slp_json_escaped(reason, _chat_biome_body_buf); format(_chat_line_buf, "{\"translate\":\"multiplayer.disconnect.banned_ip.reason\",\"with\":[\"", _chat_biome_body_buf, "\"]}"); }
                else { _chat_line_buf.append("{\"translate\":\"multiplayer.disconnect.banned_ip\"}"); }
                java_packets::encode_login_disconnect(_chat_pkt_buf, _chat_line_buf);
            },
            _ => {},
        }
        if _chat_pkt_buf.len > 0 { send_conn(tc, _chat_pkt_buf); flush_tx(tc); }
        tc.state = ConnState.Closed; tc.tx_error = true; kicked++;
    }
    return kicked;
}

fn bind_temp_java_ban_ip(s: Server&, c: JavaConn&, cmd_str: const u8[:]) -> u8[..32], bool {
    let empty: u8[..32] = "";
    let tok = find_cmd_first_arg(cmd_str, "ban-ip", "minecraft:ban-ip");
    if tok.len == 0 || command::is_valid_ipv4_or_v6(tok) { return empty, false; }
    let _, already = command::find_online_peer_ip(tok);
    if already { return empty, false; }
    for &tc in s.conns {
        if tc.fd >= 0 && !tc.tx_error && command::is_valid_ipv4_or_v6(tc.peer_ip) && command::eq_ci(tc.username, tok) { command::set_online_peer_ip(tc.username, tc.peer_ip); return tc.username, true; }
    }
    if c.fd >= 0 && !c.tx_error && command::is_valid_ipv4_or_v6(c.peer_ip) && command::eq_ci(c.username, tok) { command::set_online_peer_ip(c.username, c.peer_ip); return c.username, true; }
    return empty, false;
}

fn nbt_num_f64(doc: nbt::NbtDoc&, idx: i64) -> f64, bool {
    let u = if nbt::is_hetero_wrapper(doc, idx) { doc.nodes[idx].first_child } else { idx };
    if u < 0 || u >= doc.nodes.len { return 0.0, false; }
    let t = doc.nodes[u].tag;
    if t == nbt::TAG_BYTE || t == nbt::TAG_SHORT || t == nbt::TAG_INT || t == nbt::TAG_LONG { return doc.nodes[u].i_val, true; }
    if t == nbt::TAG_FLOAT { let fv: f64 = doc.nodes[u].f32_val; return fv, true; }
    if t == nbt::TAG_DOUBLE { return doc.nodes[u].f64_val, true; }
    return 0.0, false;
}

fn nbt_int_or(doc: nbt::NbtDoc&, comp: i64, key: const u8[:], def: i32) -> i32 {
    let u = nbt::find_child(doc, comp, key);
    if u < 0 || u >= doc.nodes.len { return def; }
    let t = doc.nodes[u].tag;
    if t == nbt::TAG_BYTE || t == nbt::TAG_SHORT || t == nbt::TAG_INT || t == nbt::TAG_LONG { return doc.nodes[u].i_val as i32; }
    return def;
}

fn nbt_flt_or(doc: nbt::NbtDoc&, comp: i64, key: const u8[:], def: f32) -> f32 {
    let v, ok = nbt_num_f64(doc, nbt::find_child(doc, comp, key));
    return if ok { v as f32 } else { def };
}

fn color_chan_u32(v: f64) -> u32 {
    if !is_finite(v) || v <= 0.0 { return 0; }
    return if v >= 1.0 { 255 } else { (floor(v * 255.0 + 0.5) as i32) as! u32 };
}

fn nbt_color_or(doc: nbt::NbtDoc&, comp: i64, key: const u8[:], with_alpha: bool, def: u32) -> u32 {
    let idx = nbt::find_child(doc, comp, key);
    if idx < 0 || idx >= doc.nodes.len { return def; }
    let t = doc.nodes[idx].tag;
    if t == nbt::TAG_BYTE || t == nbt::TAG_SHORT || t == nbt::TAG_INT || t == nbt::TAG_LONG {
        let raw = (doc.nodes[idx].i_val as! u64) as u32;
        return if with_alpha { raw } else { raw & 0x00FFFFFF };
    }
    if t != nbt::TAG_LIST || doc.nodes[idx].child_count < 3 { return def; }
    let r, ok_r = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 0));
    let g, ok_g = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 1));
    let b, ok_b = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 2));
    if !ok_r || !ok_g || !ok_b { return def; }
    var a_u: u32 = if with_alpha { 255 } else { 0 };
    if with_alpha && doc.nodes[idx].child_count >= 4 { let a, ok_a = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 3)); if ok_a { a_u = color_chan_u32(a); } }
    return (a_u << 24) | (color_chan_u32(r) << 16) | (color_chan_u32(g) << 8) | color_chan_u32(b);
}

fn nbt_apply_target(doc: nbt::NbtDoc&, comp: i64, key: const u8[:], opts: java_packets::ParticleOptions&) {
    let idx = nbt::find_child(doc, comp, key);
    if idx < 0 || idx >= doc.nodes.len { return; }
    if doc.nodes[idx].tag == nbt::TAG_INT_ARRAY {
        let arr = nbt::node_int_array(doc, idx);
        if arr.len >= 3 { opts.has_target = true; opts.target_x = arr[0]; opts.target_y = arr[1]; opts.target_z = arr[2]; }
    } else if doc.nodes[idx].tag == nbt::TAG_LIST && doc.nodes[idx].child_count >= 3 {
        let x, ox = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 0));
        let y, oy = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 1));
        let z, oz = nbt_num_f64(doc, nbt::list_elem_at(doc, idx, 2));
        if ox && oy && oz { opts.has_target = true; opts.target_x = x; opts.target_y = y; opts.target_z = z; }
    }
}

fn parse_particle_options(particle_type: i32, raw_tok: const u8[:]) -> java_packets::ParticleOptions {
    var opts = java_packets::default_particle_options();
    var brace: i64 = -1;
    for i in raw_tok.len { if raw_tok[i] == '{' { brace = i; break; } }
    if brace < 0 { return opts; }
    let root, ok = nbt::parse_snbt(raw_tok[brace..], _chat_nbt_doc, _chat_nbt_err);
    if !ok || root < 0 || root >= _chat_nbt_doc.nodes.len || _chat_nbt_doc.nodes[root].tag != nbt::TAG_COMPOUND { return opts; }
    match sound::particle_payload_kind(particle_type) {
        BlockState => {
            let bn = nbt::find_child(_chat_nbt_doc, root, "block_state");
            if bn >= 0 {
                let sidx = if _chat_nbt_doc.nodes[bn].tag == nbt::TAG_COMPOUND { nbt::find_child(_chat_nbt_doc, bn, "Name") } else { bn };
                if sidx >= 0 && _chat_nbt_doc.nodes[sidx].tag == nbt::TAG_STRING { let cid, ok_b = command::resolve_block_state(nbt::node_string(_chat_nbt_doc, sidx)); if ok_b { opts.block_state_id = blockconv::canonical_to_java(cid); } }
                else { opts.block_state_id = nbt_int_or(_chat_nbt_doc, root, "block_state", opts.block_state_id); }
            }
        },
        Dust => {
            opts.color_rgb = nbt_color_or(_chat_nbt_doc, root, "color", false, opts.color_rgb as! u32) as! i32;
            if particle_type == sound::PARTICLE_EFFECT || particle_type == sound::PARTICLE_INSTANT_EFFECT { opts.power = nbt_flt_or(_chat_nbt_doc, root, "power", opts.power); }
            else { opts.scale = nbt_flt_or(_chat_nbt_doc, root, "scale", opts.scale); }
        },
        DustColorTransition => { opts.color_rgb = nbt_color_or(_chat_nbt_doc, root, "from_color", false, opts.color_rgb as! u32) as! i32; opts.to_color_rgb = nbt_color_or(_chat_nbt_doc, root, "to_color", false, opts.to_color_rgb as! u32) as! i32; opts.scale = nbt_flt_or(_chat_nbt_doc, root, "scale", opts.scale); },
        EntityEffect => { opts.color_argb = nbt_color_or(_chat_nbt_doc, root, "color", true, opts.color_argb); },
        ItemStack => {
            let itn = nbt::find_child(_chat_nbt_doc, root, "item");
            if itn >= 0 {
                let is_cmp = _chat_nbt_doc.nodes[itn].tag == nbt::TAG_COMPOUND;
                let sidx = if is_cmp { nbt::find_child(_chat_nbt_doc, itn, "id") } else { itn };
                if sidx >= 0 && _chat_nbt_doc.nodes[sidx].tag == nbt::TAG_STRING { let iid = item::id_by_name(command::lower_copy96(nbt::node_string(_chat_nbt_doc, sidx))); if iid > 0 { opts.item_id = iid; } }
                else { opts.item_id = nbt_int_or(_chat_nbt_doc, root, "item", opts.item_id); }
                if is_cmp { opts.item_count = nbt_int_or(_chat_nbt_doc, itn, "count", opts.item_count); }
            }
        },
        SculkCharge => { if particle_type == sound::PARTICLE_DRAGON_BREATH { opts.power = nbt_flt_or(_chat_nbt_doc, root, "power", opts.power); } else { opts.roll = nbt_flt_or(_chat_nbt_doc, root, "roll", opts.roll); } },
        Shriek => { opts.delay_ticks = nbt_int_or(_chat_nbt_doc, root, "delay", opts.delay_ticks); },
        Vibration => {
            opts.arrival_ticks = nbt_int_or(_chat_nbt_doc, root, "arrival_in_ticks", opts.arrival_ticks);
            let dn = nbt::find_child(_chat_nbt_doc, root, "destination");
            if dn >= 0 && _chat_nbt_doc.nodes[dn].tag == nbt::TAG_COMPOUND {
                let tn = nbt::find_child(_chat_nbt_doc, dn, "type");
                let tstr: const u8[:] = if tn >= 0 && _chat_nbt_doc.nodes[tn].tag == nbt::TAG_STRING { nbt::node_string(_chat_nbt_doc, tn) } else { "" };
                if tstr == "entity" || tstr == "minecraft:entity" { opts.position_source_type = java_packets::PARTICLE_POS_SOURCE_ENTITY; opts.entity_id = nbt_int_or(_chat_nbt_doc, dn, "source", opts.entity_id); opts.entity_eye_height = nbt_flt_or(_chat_nbt_doc, dn, "y_offset", opts.entity_eye_height); }
                else { nbt_apply_target(_chat_nbt_doc, dn, "pos", opts); }
            }
        },
        Trail => { nbt_apply_target(_chat_nbt_doc, root, "target", opts); opts.trail_color_rgb = nbt_color_or(_chat_nbt_doc, root, "color", false, opts.trail_color_rgb as! u32) as! i32; opts.duration_ticks = nbt_int_or(_chat_nbt_doc, root, "duration", opts.duration_ticks); },
        Geyser => { opts.water_blocks = nbt_int_or(_chat_nbt_doc, root, "water_blocks", opts.water_blocks); },
        GeyserBase => { opts.water_blocks = nbt_int_or(_chat_nbt_doc, root, "water_blocks", opts.water_blocks); opts.burst_impulse_base = nbt_flt_or(_chat_nbt_doc, root, "burst_impulse_base", opts.burst_impulse_base); },
        None => {},
    }
    return opts;
}

fn encode_particle_cmd_event(out: u8[>..]&, pid: i32, ev: command::ParticleCmdEvent&, raw_tok: const u8[:]) {
    let use_raw = raw_tok.len > 0 && command::particle_type_protocol_id(raw_tok) == pid;
    let opts = parse_particle_options(pid, if use_raw { raw_tok } else { ev.name });
    let spd = ev.speed as f32;
    java_packets::encode_level_particles_with_options(out, pid, ev.force, false, ev.x, ev.y, ev.z, ev.dx as f32, ev.dy as f32, ev.dz as f32, spd, spd, spd, ev.count, java_packets::PARTICLE_RANDOM_DEFAULT, opts);
}

fn kick_banned_players(s: Server&, pmgr: player::Manager&, target_name: const u8[:], reason: const u8[:], ban_count: i32) -> i32 {
    var kicked: i32 = 0;
    if target_name.len > 0 && kick_player(s, pmgr, target_name, reason) { kicked++; }
    if ban_count > 1 {
        for ci in s.conns.len {
            if s.conns[ci].fd >= 0 && !s.conns[ci].tx_error && command::is_banned(s.conns[ci].username) {
                let uname: u8[..32] = s.conns[ci].username;
                if kick_player(s, pmgr, uname, reason) { kicked++; }
            }
        }
    }
    return kicked + kick_conns_by_ip(s, target_name, reason);
}

fn handle_java_chat_msg(s: Server&, c: JavaConn&, payload: const u8[:]) {
    if c.state != ConnState.Play || c.tx_error || c.username.len == 0 { return; }
    let msg, _, ok = codec::read_utf8_string(payload, 0, JVAC_MAX_CHAT_CHARS);
    if !ok || msg.len == 0 || jvac_has_illegal_chat_char(msg) { return; }
    if !plugin::emit_message(plugin::EventKind.Chat, c.username, msg) { return; }
    _chat_line_buf.clear();
    format(_chat_line_buf, "<", c.username, "> ", msg);
    logging::info("chat", _chat_line_buf);
    broadcast_system_chat(s, _chat_line_buf);
    jvac_push_chat_relay(s, 0, _chat_line_buf);
}

fn sync_java_conn_teleport(
    s:           Server&,
    tc:          JavaConn&,
    w:           world::World&,
    pmgr:        player::Manager&,
    pidx:        i64,
    dim_changed: bool,
) -> i64 {
    let p .= pmgr.players[pidx];
    let new_dim = p.dim;
    player::mark_server_teleport(p, p.x, p.y, p.z, TP_GRACE_NS_COMMAND);
    let ncx = world::floor_div16(floor(p.x) as i32);
    let ncz = world::floor_div16(floor(p.z) as i32);
    tc.last_cx = ncx;
    tc.last_cz = ncz;
    if dim_changed {
        p.meta_dirty = true;
        p.bedrock_spawned = false;
        p.motion_y = 0.0;
        tc.tracked_motion = [0.0; 3];
        tc.respawn_tick = s.tick_count;
        tc.loaded_chunks.clear();
        tc.chunk_queue.clear();
        tc.chunk_q_head = 0;
        tc.open_window_id = 0;
        let respawn_sea_level = if new_dim == world::DIM_OVERWORLD {
            if w.is_superflat { chunk::MIN_Y + 1 } else { terrain::SEA_LEVEL }
        } else {
            java_packets::java_dimension_sea_level(new_dim)
        };
        _chat_pkt_buf.clear();
        java_packets::encode_respawn_dim(_chat_pkt_buf, java_packets::RespawnInfo {
            hashed_seed:       respawn_seed_hash(w.seed),
            gamemode:          p.gamemode,
            previous_gamemode: p.previous_gamemode,
            is_flat:           new_dim == world::DIM_OVERWORLD && w.is_superflat,
            has_death_pos:     p.has_last_death,
            death_pos:         p.last_death_pos,
            death_dim:         p.last_death_dim,
            sea_level:         respawn_sea_level,
            data_kept:         RESPAWN_KEEP_ALL_DATA,
        }, new_dim);
        java_packets::encode_player_abilities(_chat_pkt_buf, p.gamemode);
        java_packets::encode_sync_player_pos(_chat_pkt_buf, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_COMMAND);
        tc.pending_teleport_id = TP_ID_COMMAND;
        java_packets::encode_change_difficulty(_chat_pkt_buf, s.difficulty, false);
        java_packets::encode_set_experience(_chat_pkt_buf, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
        java_packets::encode_respawn_world_clocks(_chat_pkt_buf, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        java_packets::encode_game_event(_chat_pkt_buf, 13, 0.0); // start waiting for level chunks
        java_packets::encode_ticking_state(_chat_pkt_buf, w.tick_rate, w.tick_frozen);
        java_packets::encode_ticking_step(_chat_pkt_buf, w.tick_step_remaining);
        java_packets::encode_set_container_content_player(_chat_pkt_buf, tc.state_id, p, tc.cursor);
        send_conn(tc, _chat_pkt_buf);
    } else {
        _chat_pkt_buf.clear();
        java_packets::encode_sync_player_pos(_chat_pkt_buf, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_COMMAND);
        tc.pending_teleport_id = TP_ID_COMMAND;
        send_conn(tc, _chat_pkt_buf);
    }
    update_chunk_window(s, tc, ncx, ncz);
    pump_chunk_queue_dim(tc, w, new_dim, 9);
    return tc.fd;
}

fn broadcast_java_dim_transfer_observers(
    s:       Server&,
    pmgr:    player::Manager&,
    pidx:    i64,
    old_dim: i32,
    new_dim: i32,
    skip_fd: i64,
) {
    let p .= pmgr.players[pidx];
    _chat_pkt_buf.clear();
    java_packets::encode_remove_entity(_chat_pkt_buf, p.entity_id);
    broadcast_play_except_dim(s, pmgr, old_dim, skip_fd, _chat_pkt_buf);
    if p.alive {
        _chat_pkt_buf.clear();
        encode_respawn_pairing(_chat_pkt_buf, p);
        broadcast_play_except_dim(s, pmgr, new_dim, skip_fd, _chat_pkt_buf);
    }
}

fn handle_java_chat_cmd(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
    perms:   permission::Engine&,
    mobs:    mob::Store&,
) {
    if c.state != ConnState.Play || c.tx_error || c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let cmd_str, _, ok = codec::read_utf8_string(payload, 0, JVAC_MAX_CMD_CHARS);
    if !ok || cmd_str.len == 0 || jvac_has_illegal_chat_char(cmd_str) { return; }
    if !plugin::emit_message(plugin::EventKind.PlayerCommand, c.username, cmd_str) { return; }
    _chat_cmd_log_buf.clear();
    format(_chat_cmd_log_buf, c.username, " issued command: /", cmd_str);
    logging::info("java", _chat_cmd_log_buf);
    var prev_gms:     i32[..64] = [];
    var prev_hps:     f32[..64] = [];
    var prev_max_hps: f32[..64] = [];
    var prev_dims:    i32[..64] = [];
    var prev_xs:      f64[..64] = [];
    var prev_ys:      f64[..64] = [];
    var prev_zs:      f64[..64] = [];
    let gm_snap_n = if pmgr.players.len < 64 { pmgr.players.len } else { 64 };
    for pi in gm_snap_n {
        prev_gms.push(pmgr.players[pi].gamemode);
        prev_hps.push(pmgr.players[pi].health);
        prev_max_hps.push(pmgr.players[pi].max_health);
        prev_dims.push(pmgr.players[pi].dim);
        prev_xs.push(pmgr.players[pi].x);
        prev_ys.push(pmgr.players[pi].y);
        prev_zs.push(pmgr.players[pi].z);
    }
    let prev_self_dim = pmgr.players[c.player_idx].dim;
    let prev_x = pmgr.players[c.player_idx].x;
    let prev_y = pmgr.players[c.player_idx].y;
    let prev_z = pmgr.players[c.player_idx].z;
    let prev_time = w.daytime;
    let prev_rain = w.weather_state.rain_level;
    let trace_command = g_damage_trace_enabled && cmd_str.len >= 7
        && (cmd_str[..7] == "effect " || cmd_str[..7] == "damage ");
    if trace_command { damage_trace_command(c.username, cmd_str, true, pmgr); }
    let temp_ban_user, temp_ban_ok = bind_temp_java_ban_ip(s, c, cmd_str);
    let res = command::dispatch(c.username, false, cmd_str, w, pmgr, perms);
    if temp_ban_ok { command::clear_online_peer_ip(temp_ban_user); }
    if trace_command { damage_trace_command(c.username, cmd_str, false, pmgr); }
    if res.i18n_key.len > 0 {
        _chat_pkt_buf.clear();
        if res.i18n_int_params.len > 0 {
            java_packets::encode_system_chat_translate_ints(_chat_pkt_buf, res.i18n_key, res.i18n_int_params, false);
        } else {
            java_packets::encode_system_chat_translate_params(_chat_pkt_buf, res.i18n_key, res.i18n_params, false);
        }
        send_conn(c, _chat_pkt_buf);
    } else if res.output.len > 0 {
        _chat_pkt_buf.clear();
        java_packets::encode_system_chat(_chat_pkt_buf, res.output, false);
        send_conn(c, _chat_pkt_buf);
    }
    // Sync live gamemode changes (self and any target player) + broadcast PlayerInfoUpdate (0x04)
    for pi in prev_gms.len {
        if pi < pmgr.players.len && pmgr.players[pi].gamemode != prev_gms[pi] {
            let ngm = pmgr.players[pi].gamemode;
            _chat_pkt_buf.clear();
            java_packets::encode_game_event(_chat_pkt_buf, GAME_EVENT_CHANGE_GAMEMODE, ngm);
            java_packets::encode_player_abilities(_chat_pkt_buf, ngm);
            if pi == c.player_idx {
                send_conn(c, _chat_pkt_buf);
            } else {
                for &tc in s.conns {
                    if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == pi {
                        send_conn(tc, _chat_pkt_buf);
                        break;
                    }
                }
            }
            _chat_pkt_buf.clear();
            java_packets::encode_player_info_gamemode(_chat_pkt_buf, pmgr.players[pi].uuid, ngm);
            broadcast_play(s, _chat_pkt_buf);
        }
    }
    // Sync same-dim and cross-dim teleports across sender and all snapshotted Java players (e.g. /tp @a, /tp <target>, /execute in ... run tp)
    for pi in prev_dims.len {
        if pi >= pmgr.players.len { break; }
        let old_dim = prev_dims[pi];
        let new_dim = pmgr.players[pi].dim;
        let dim_changed = new_dim != old_dim;
        let pos_changed = pmgr.players[pi].x != prev_xs[pi]
            || pmgr.players[pi].y != prev_ys[pi]
            || pmgr.players[pi].z != prev_zs[pi];
        if !dim_changed && !pos_changed { continue; }
        if pi == c.player_idx {
            let self_fd = sync_java_conn_teleport(s, c, w, pmgr, pi, dim_changed);
            if dim_changed && self_fd >= 0 {
                broadcast_java_dim_transfer_observers(s, pmgr, pi, old_dim, new_dim, self_fd);
            }
        } else {
            var target_ci: i64 = -1;
            for ci in s.conns.len {
                if s.conns[ci].fd >= 0 && s.conns[ci].state == ConnState.Play && s.conns[ci].player_idx == pi {
                    target_ci = ci;
                    break;
                }
            }
            if target_ci >= 0 {
                let tc_fd = sync_java_conn_teleport(s, s.conns[target_ci], w, pmgr, pi, dim_changed);
                if dim_changed && tc_fd >= 0 {
                    broadcast_java_dim_transfer_observers(s, pmgr, pi, old_dim, new_dim, tc_fd);
                }
            }
        }
    }
    if c.player_idx >= prev_dims.len {
        let new_dim = pmgr.players[c.player_idx].dim;
        let dim_changed = new_dim != prev_self_dim;
        let pos_changed = pmgr.players[c.player_idx].x != prev_x
            || pmgr.players[c.player_idx].y != prev_y
            || pmgr.players[c.player_idx].z != prev_z;
        if dim_changed || pos_changed {
            let self_fd = sync_java_conn_teleport(s, c, w, pmgr, c.player_idx, dim_changed);
            if dim_changed && self_fd >= 0 {
                broadcast_java_dim_transfer_observers(s, pmgr, c.player_idx, prev_self_dim, new_dim, self_fd);
            }
        }
    }
    if res.ok && res.action == command::CommandActionKind.Teleport && res.target_name.len > 0 {
        let tidx = player::find_by_name(pmgr, res.target_name);
        if tidx >= prev_dims.len && tidx != c.player_idx && tidx < pmgr.players.len && pmgr.players[tidx].online {
            var target_ci: i64 = -1;
            for ci in s.conns.len {
                if s.conns[ci].fd >= 0 && s.conns[ci].state == ConnState.Play && s.conns[ci].player_idx == tidx {
                    target_ci = ci;
                    break;
                }
            }
            if target_ci >= 0 {
                let _ = sync_java_conn_teleport(s, s.conns[target_ci], w, pmgr, tidx, false);
            }
        }
    }
    if w.daytime != prev_time {
        _chat_pkt_buf.clear();
        java_packets::encode_update_time(_chat_pkt_buf, w.age, w.daytime, w.day_night_cycle && !w.always_day);
        broadcast_play(s, _chat_pkt_buf);
    }
    if (res.ok && res.action == command::CommandActionKind.SetWeather) || w.weather_state.rain_level != prev_rain {
        w.weather_changed = true;
    }
    if res.ok {
        match res.action {
            SummonMob => {
                if res.target_name == "falling_block" {
                    let bstate = if res.block_id != blocks::AIR { res.block_id } else { blocks::SAND };
                    if g_pending_falling_summons.len < 64 {
                        g_pending_falling_summons.push(PendingFallingSummon {
                            x:           floor(res.fx) as i32,
                            y:           floor(res.fy) as i32,
                            z:           floor(res.fz) as i32,
                            block_state: bstate,
                            dim:         res.dim,
                        });
                    }
                } else if res.target_name == "wither" || res.target_name == "minecraft:wither" {
                    let pdim = res.dim;
                    let _ = boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_WITHER, res.fx, res.fy, res.fz, pdim);
                    let _ = mob::spawn_by_name_dim(mobs, "wither", res.fx, res.fy, res.fz, pdim);
                } else if res.target_name == "ender_dragon" || res.target_name == "minecraft:ender_dragon" {
                    let pdim = res.dim;
                    let _ = boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_ENDER_DRAGON, res.fx, res.fy, res.fz, pdim);
                    let _ = mob::spawn_by_name_dim(mobs, "ender_dragon", res.fx, res.fy, res.fz, pdim);
                } else {
                    let _ = mob::spawn_by_name_dim(mobs, res.target_name, res.fx, res.fy, res.fz, res.dim);
                }
            },
            SetBlock => {
                if w.block_changes.len > 0 {
                    for bc in w.block_changes {
                        broadcast_block_update_dim(s, pmgr, bc.dim, bc.x, bc.y, bc.z, bc.new_state);
                    }
                    w.block_changes.clear();
                } else {
                    broadcast_block_update_dim(s, pmgr, res.dim, res.x1, res.y1, res.z1, res.block_id);
                }
                if res.arg_i32 == 0 {
                    trigger_redstone_and_tnt_dim(s, w, pmgr, res.dim, res.x1, res.y1, res.z1);
                }
            },
            FillRegion => {
                for bc in w.block_changes {
                    broadcast_block_update_dim(s, pmgr, bc.dim, bc.x, bc.y, bc.z, bc.new_state);
                }
                w.block_changes.clear();
            },
            BroadcastChat => {
                broadcast_system_chat(s, res.extra_text);
                jvac_push_chat_relay(s, 0, res.extra_text);
            },
            PrivateMessage => {
                let tidx = player::find_by_name(pmgr, res.target_name);
                if tidx >= 0 && pmgr.players[tidx].online {
                    let tp .= pmgr.players[tidx];
                    match tp.edition {
                        Java => {
                            _chat_pkt_buf.clear();
                            java_packets::encode_system_chat(_chat_pkt_buf, res.extra_text, false);
                            var sent = false;
                            for &tc in s.conns {
                                if tc.fd >= 0 && !tc.tx_error && tc.state == ConnState.Play && tc.entity_id == tp.entity_id {
                                    send_conn(tc, _chat_pkt_buf);
                                    sent = true;
                                    break;
                                }
                            }
                            if !sent && !c.tx_error && c.state == ConnState.Play && c.entity_id == tp.entity_id {
                                send_conn(c, _chat_pkt_buf);
                            }
                        },
                        Bedrock => {
                            jvac_push_chat_relay(s, tp.entity_id, res.extra_text);
                        },
                    }
                }
            },
            GiveItem => {
                let tidx = if res.target_name.len > 0 { player::find_by_name(pmgr, res.target_name) } else { c.player_idx };
                if tidx == c.player_idx {
                    sync_hotbar(c, pmgr.players[c.player_idx]);
                } else if tidx >= 0 && tidx < pmgr.players.len && pmgr.players[tidx].online {
                    sync_player_hotbar(s, pmgr.players[tidx].entity_id, pmgr.players[tidx]);
                }
            },
            XpChange => {
                let tidx = if res.target_name.len > 0 { player::find_by_name(pmgr, res.target_name) } else { c.player_idx };
                let xp_idx = if tidx >= 0 && tidx < pmgr.players.len { tidx } else { c.player_idx };
                let xp_p .= pmgr.players[xp_idx];
                _chat_pkt_buf.clear();
                java_packets::encode_set_experience(_chat_pkt_buf, xp_p.xp_state.progress, xp_p.xp_state.level, xp_p.xp_state.total_xp);
                if xp_idx == c.player_idx {
                    send_conn(c, _chat_pkt_buf);
                } else {
                    for &tc in s.conns {
                        if tc.fd >= 0 && !tc.tx_error && tc.state == ConnState.Play && tc.player_idx == xp_idx {
                            send_conn(tc, _chat_pkt_buf);
                            break;
                        }
                    }
                }
            },
            KickPlayer => {
                let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
            },
            BanPlayer => {
                let _ = kick_banned_players(s, pmgr, res.target_name, res.extra_text, res.arg_i32);
            },
            TickChange => {
                _chat_pkt_buf.clear();
                java_packets::encode_ticking_state(_chat_pkt_buf, w.tick_rate, w.tick_frozen);
                java_packets::encode_ticking_step(_chat_pkt_buf, w.tick_step_remaining);
                java_packets::encode_update_time(_chat_pkt_buf, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                broadcast_play(s, _chat_pkt_buf);
                w.tick_state_dirty = false;
            },
            OpChange => {
                let tidx = player::find_by_name(pmgr, res.target_name);
                if tidx >= 0 && pmgr.players[tidx].online {
                    let tp .= pmgr.players[tidx];
                    let lvl: u8 = if res.arg_i32 < 0 { 0 } else if res.arg_i32 > 4 { 4 } else { res.arg_i32 as u8 };
                    let is_op = lvl > 0;
                    let msg: const u8[:] = if res.extra_text.len > 0 {
                        res.extra_text
                    } else if is_op {
                        "You are now a server operator"
                    } else {
                        "You are no longer a server operator"
                    };
                    match tp.edition {
                        Java => {
                            _chat_pkt_buf.clear();
                            java_packets::encode_system_chat_colored(_chat_pkt_buf, msg, if is_op { "yellow" } else { "gray" }, false);
                            java_packets::encode_entity_event(_chat_pkt_buf, tp.entity_id, ENTITY_EVENT_OP_LEVEL_BASE + lvl);
                            java_packets::encode_commands_for_level(_chat_pkt_buf, lvl);
                            var sent = false;
                            for &tc in s.conns {
                                if tc.fd >= 0 && !tc.tx_error && tc.state == ConnState.Play && tc.entity_id == tp.entity_id {
                                    send_conn(tc, _chat_pkt_buf);
                                    sent = true;
                                    break;
                                }
                            }
                            if !sent && !c.tx_error && c.state == ConnState.Play && c.entity_id == tp.entity_id {
                                send_conn(c, _chat_pkt_buf);
                            }
                        },
                        Bedrock => {
                            jvac_push_chat_relay(s, tp.entity_id, msg);
                        },
                    }
                }
            },
            DamageTarget => {
                sync_player_command_damage(s, pmgr, res.target_name, res.extra_text, res.x1, res.y1);
            },
            EffectChange => {
                for pi in prev_hps.len {
                    if pi < pmgr.players.len && pmgr.players[pi].online {
                        if pmgr.players[pi].health != prev_hps[pi] || pmgr.players[pi].max_health != prev_max_hps[pi] {
                            sync_player_health_by_idx_dim(s, pmgr, pi);
                        }
                    }
                }
            },
            _ => {},
        }
        if res.arg_i32 > 0 {
            broadcast_fillbiome_chunks(s, c, w, pmgr, cmd_str, res.dim);
        }
    }
    if command::g_pl9_store.sound_events.len > 0 {
        for ev in command::g_pl9_store.sound_events {
            if ev.stop {
                _chat_pkt_buf.clear();
                let src_id: i32 = if ev.source.len > 0 && ev.source != "*" { ev.source_id } else { -1 };
                java_packets::encode_stop_sound(_chat_pkt_buf, src_id, ev.sound);
                if ev.target.len > 0 {
                    let tidx = player::find_by_name(pmgr, ev.target);
                    if tidx >= 0 && pmgr.players[tidx].online && pmgr.players[tidx].dim == ev.dim {
                        for &tc in s.conns {
                            if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == tidx {
                                send_conn(tc, _chat_pkt_buf);
                                break;
                            }
                        }
                    }
                } else {
                    broadcast_play_dim(s, pmgr, ev.dim, _chat_pkt_buf);
                }
            } else if ev.target.len > 0 {
                let tidx = player::find_by_name(pmgr, ev.target);
                if tidx >= 0 && pmgr.players[tidx].online && pmgr.players[tidx].dim == ev.dim {
                    let tp .= pmgr.players[tidx];
                    let delivery = sound::resolve_playsound_delivery(ev.x, ev.y, ev.z, tp.x, tp.y, tp.z, ev.volume, ev.min_volume);
                    if delivery.audible {
                        _chat_pkt_buf.clear();
                        java_packets::encode_direct_sound(
                            _chat_pkt_buf,
                            ev.sound,
                            ev.source_id,
                            delivery.x,
                            delivery.y,
                            delivery.z,
                            delivery.volume,
                            ev.pitch,
                            0,
                        );
                        for &tc in s.conns {
                            if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == tidx {
                                send_conn(tc, _chat_pkt_buf);
                                break;
                            }
                        }
                    }
                }
            } else {
                for &tc in s.conns {
                    if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx >= 0 && tc.player_idx < pmgr.players.len {
                        let tp .= pmgr.players[tc.player_idx];
                        if tp.dim != ev.dim { continue; }
                        let delivery = sound::resolve_playsound_delivery(ev.x, ev.y, ev.z, tp.x, tp.y, tp.z, ev.volume, ev.min_volume);
                        if delivery.audible {
                            _chat_pkt_buf.clear();
                            java_packets::encode_direct_sound(
                                _chat_pkt_buf,
                                ev.sound,
                                ev.source_id,
                                delivery.x,
                                delivery.y,
                                delivery.z,
                                delivery.volume,
                                ev.pitch,
                                0,
                            );
                            send_conn(tc, _chat_pkt_buf);
                        }
                    }
                }
            }
        }
        command::pl9_clear_sound_events();
    }
    if command::g_pl9_store.particle_events.len > 0 {
        let raw_ptok = find_cmd_first_arg(cmd_str, "particle", "minecraft:particle");
        for ev in command::g_pl9_store.particle_events {
            let pid = if ev.particle_id >= 0 { ev.particle_id } else { command::particle_type_protocol_id(ev.name) };
            if pid < 0 { continue; }
            _chat_pkt_buf.clear();
            encode_particle_cmd_event(_chat_pkt_buf, pid, ev, raw_ptok);
            let max_dist_sq: f64 = if ev.force { sound::PARTICLE_RANGE_LONG_SQ } else { sound::PARTICLE_RANGE_NORMAL_SQ };
            if ev.viewers == "@s" {
                if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                    let vp .= pmgr.players[c.player_idx];
                    if vp.dim == ev.dim && sound::particle_in_range(ev.x, ev.y, ev.z, vp.x, vp.y, vp.z, ev.force) {
                        send_conn(c, _chat_pkt_buf);
                    }
                }
            } else if ev.viewers.len > 0 && ev.viewers != "@a" {
                let tidx = player::find_by_name(pmgr, ev.viewers);
                if tidx >= 0 && pmgr.players[tidx].online {
                    let vp .= pmgr.players[tidx];
                    if vp.dim == ev.dim && sound::particle_in_range(ev.x, ev.y, ev.z, vp.x, vp.y, vp.z, ev.force) {
                        for &tc in s.conns {
                            if tc.fd >= 0 && tc.state == ConnState.Play && tc.player_idx == tidx {
                                send_conn(tc, _chat_pkt_buf);
                                break;
                            }
                        }
                    }
                } else {
                    broadcast_play_nearby_dim(s, pmgr, ev.dim, -1, ev.x, ev.y, ev.z, max_dist_sq, _chat_pkt_buf);
                }
            } else {
                broadcast_play_nearby_dim(s, pmgr, ev.dim, -1, ev.x, ev.y, ev.z, max_dist_sq, _chat_pkt_buf);
            }
        }
        command::pl9_clear_particle_events();
    }
    if res.request_stop {
        net::request_stop();
    }
}
