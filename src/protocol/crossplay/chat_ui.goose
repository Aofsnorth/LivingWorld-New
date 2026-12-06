// Cross-edition chat, color formatting, titles/actionbars, and scoreboard translation.
namespace crossplay;

import std;
import binary;
import protocol.codec;
import protocol.java;
import protocol.bedrock;
import protocol.bedrock_packets;

// Java 26.3 (Protocol 777) Play packet IDs for XT4 cross-edition translation
const JAVA_CB_PLAY_BOSS_EVENT:            i32 = 9;
const JAVA_CB_PLAY_RESET_SCORE:           i32 = 80;
const JAVA_CB_PLAY_SET_ACTION_BAR:        i32 = 89;
const JAVA_CB_PLAY_SET_DISPLAY_OBJECTIVE: i32 = 100;
const JAVA_CB_PLAY_SET_OBJECTIVE:         i32 = 108;
const JAVA_CB_PLAY_SET_SCORE:             i32 = 112;
const JAVA_CB_PLAY_SET_SUBTITLE_TEXT:     i32 = 114;
const JAVA_CB_PLAY_SET_TITLE_TEXT:        i32 = 116;
const JAVA_CB_PLAY_SET_TITLES_ANIMATION:  i32 = 117;

// Bedrock 26.66 (Protocol 2225) enum values for XT4
const BEDROCK_TEXT_SYSTEM: u8 = 6;

const NBT_TAG_STRING:       u8  = 0x08;
const NBT_MAX_STRING_LEN:   i64 = 32767;
const ACTIONBAR_STAY_TICKS: i32 = 20;

const JAVA_SCORE_SLOT_LIST:      i32 = 0;
const JAVA_SCORE_SLOT_SIDEBAR:   i32 = 1;
const JAVA_SCORE_SLOT_BELOWNAME: i32 = 2;

const JAVA_OBJ_MODE_CREATE: u8 = 0;
const JAVA_OBJ_MODE_REMOVE: u8 = 1;
const JAVA_OBJ_MODE_UPDATE: u8 = 2;

struct CuiCreatedObj {
    active: bool = false,
    off:    i64  = 0,
    len:    i64  = 0,
    cap:    i64  = 0,
}

var g_cui_created_objs: CuiCreatedObj[>..] = [];
var g_cui_created_pool: u8[>..]            = [];

// Reusable module-level scratch buffers (distinct to prevent aliasing across encode helpers).
var g_cui_text:  u8[>..] = [];
var g_cui_jpkt:  u8[>..] = [];
var g_cui_jbody: u8[>..] = [];
var g_cui_bpkt:  u8[>..] = [];

fn java_color_to_bedrock_code(color: const u8[:]) -> const u8[:] {
    if color == "black" { return "\xC2\xA70"; }
    if color == "dark_blue" { return "\xC2\xA71"; }
    if color == "dark_green" { return "\xC2\xA72"; }
    if color == "dark_aqua" { return "\xC2\xA73"; }
    if color == "dark_red" { return "\xC2\xA74"; }
    if color == "dark_purple" { return "\xC2\xA75"; }
    if color == "gold" { return "\xC2\xA76"; }
    if color == "gray" { return "\xC2\xA77"; }
    if color == "dark_gray" { return "\xC2\xA78"; }
    if color == "blue" { return "\xC2\xA79"; }
    if color == "green" { return "\xC2\xA7a"; }
    if color == "aqua" { return "\xC2\xA7b"; }
    if color == "red" { return "\xC2\xA7c"; }
    if color == "light_purple" { return "\xC2\xA7d"; }
    if color == "yellow" { return "\xC2\xA7e"; }
    if color == "white" { return "\xC2\xA7f"; }
    return "";
}

fn bedrock_code_to_java_color(code: u8) -> const u8[:] {
    let lc = if code >= 'A' && code <= 'Z' { code + 32 } else { code };
    if lc == '0' { return "black"; }
    if lc == '1' { return "dark_blue"; }
    if lc == '2' { return "dark_green"; }
    if lc == '3' { return "dark_aqua"; }
    if lc == '4' { return "dark_red"; }
    if lc == '5' { return "dark_purple"; }
    if lc == '6' { return "gold"; }
    if lc == '7' { return "gray"; }
    if lc == '8' { return "dark_gray"; }
    if lc == '9' { return "blue"; }
    if lc == 'a' { return "green"; }
    if lc == 'b' { return "aqua"; }
    if lc == 'c' { return "red"; }
    if lc == 'd' { return "light_purple"; }
    if lc == 'e' { return "yellow"; }
    if lc == 'f' { return "white"; }
    return "";
}

// Strip UTF-8 section-sign formatting sequences (`\xC2\xA7<char>`) into `out`.
fn strip_section_codes(src: const u8[:], out: u8[>..]&) {
    var i: i64 = 0;
    while i < src.len {
        if i + 2 < src.len && src[i] == 0xC2 && src[i + 1] == 0xA7 {
            i += 3;
            continue;
        }
        out.push(src[i]);
        i++;
    }
}

fn write_java_nbt_string_component(out: u8[>..]&, text: const u8[:]) {
    out.push(NBT_TAG_STRING);
    let n = if text.len < NBT_MAX_STRING_LEN { text.len } else { NBT_MAX_STRING_LEN };
    binary::write_u16be(out, n as u16);
    for i in n { out.push(text[i]); }
}

fn broadcast_chat(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    sender:  const u8[:],
    message: const u8[:],
) {
    g_cui_text.clear();
    format(g_cui_text, "<", sender, "> ", message);
    java_proto::broadcast_system_chat(jsrv, g_cui_text);
    g_cui_bpkt.clear();
    bedrock_packets::encode_text(g_cui_bpkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", g_cui_text);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_system_message(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    java_proto::broadcast_system_chat(jsrv, message);
    g_cui_bpkt.clear();
    bedrock_packets::encode_text(g_cui_bpkt, BEDROCK_TEXT_SYSTEM, "", message);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_colored_system_message(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    message: const u8[:],
    color:   const u8[:],
) {
    java_proto::broadcast_system_chat_colored(jsrv, message, color);
    let prefix = java_color_to_bedrock_code(color);
    g_cui_text.clear();
    if prefix.len > 0 {
        format(g_cui_text, prefix, message);
    } else {
        g_cui_text.append(message);
    }
    g_cui_bpkt.clear();
    bedrock_packets::encode_text(g_cui_bpkt, BEDROCK_TEXT_SYSTEM, "", g_cui_text);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_actionbar(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    g_cui_jpkt.clear();
    g_cui_jbody.clear();
    write_java_nbt_string_component(g_cui_jbody, message);
    codec::frame_java_packet(g_cui_jpkt, JAVA_CB_PLAY_SET_ACTION_BAR, g_cui_jbody);
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    bedrock_packets::encode_set_title(g_cui_bpkt, bedrock_packets::TITLE_ACTIONBAR, message, 0, ACTIONBAR_STAY_TICKS, 0);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_title(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    title:    const u8[:],
    subtitle: const u8[:],
    fade_in:  i32,
    stay:     i32,
    fade_out: i32,
) {
    g_cui_jpkt.clear();
    g_cui_jbody.clear();
    binary::write_i32be(g_cui_jbody, fade_in);
    binary::write_i32be(g_cui_jbody, stay);
    binary::write_i32be(g_cui_jbody, fade_out);
    codec::frame_java_packet(g_cui_jpkt, JAVA_CB_PLAY_SET_TITLES_ANIMATION, g_cui_jbody);
    if title.len > 0 {
        g_cui_jbody.clear();
        write_java_nbt_string_component(g_cui_jbody, title);
        codec::frame_java_packet(g_cui_jpkt, JAVA_CB_PLAY_SET_TITLE_TEXT, g_cui_jbody);
    }
    if subtitle.len > 0 {
        g_cui_jbody.clear();
        write_java_nbt_string_component(g_cui_jbody, subtitle);
        codec::frame_java_packet(g_cui_jpkt, JAVA_CB_PLAY_SET_SUBTITLE_TEXT, g_cui_jbody);
    }
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    bedrock_packets::encode_set_title(g_cui_bpkt, bedrock_packets::TITLE_SET_DURATIONS, "", fade_in, stay, fade_out);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
    if title.len > 0 {
        g_cui_bpkt.clear();
        bedrock_packets::encode_set_title(g_cui_bpkt, bedrock_packets::TITLE_SET_TITLE, title, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
    }
    if subtitle.len > 0 {
        g_cui_bpkt.clear();
        bedrock_packets::encode_set_title(g_cui_bpkt, bedrock_packets::TITLE_SET_SUBTITLE, subtitle, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
    }
}

// --- Scoreboard Cross-Edition Translation (Java 777 <-> Bedrock 2225) ---

fn java_slot_to_bedrock_slot(slot: i32) -> const u8[:] {
    if slot == JAVA_SCORE_SLOT_LIST { return "list"; }
    if slot == JAVA_SCORE_SLOT_BELOWNAME { return "belowname"; }
    return "sidebar";
}

fn bedrock_slot_to_java_slot(slot: const u8[:]) -> i32 {
    if slot == "list" { return JAVA_SCORE_SLOT_LIST; }
    if slot == "belowname" { return JAVA_SCORE_SLOT_BELOWNAME; }
    return JAVA_SCORE_SLOT_SIDEBAR;
}

fn encode_java_set_objective(
    out:          u8[>..]&,
    objective:    const u8[:],
    mode:         u8,
    display_name: const u8[:],
    render_type:  i32,
) {
    g_cui_jbody.clear();
    codec::write_string(g_cui_jbody, objective);
    g_cui_jbody.push(mode);
    if mode != JAVA_OBJ_MODE_REMOVE {
        write_java_nbt_string_component(g_cui_jbody, display_name);
        codec::write_i32(g_cui_jbody, render_type);
        g_cui_jbody.push(0); // has_number_format = false
    }
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_OBJECTIVE, g_cui_jbody);
}

fn encode_java_set_display_objective(out: u8[>..]&, slot: i32, objective: const u8[:]) {
    g_cui_jbody.clear();
    codec::write_i32(g_cui_jbody, slot);
    codec::write_string(g_cui_jbody, objective);
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_DISPLAY_OBJECTIVE, g_cui_jbody);
}

fn encode_java_set_score(out: u8[>..]&, holder: const u8[:], objective: const u8[:], score: i32) {
    g_cui_jbody.clear();
    codec::write_string(g_cui_jbody, holder);
    codec::write_string(g_cui_jbody, objective);
    codec::write_i32(g_cui_jbody, score);
    g_cui_jbody.push(0); // has_display_name = false
    g_cui_jbody.push(0); // has_number_format = false
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_SCORE, g_cui_jbody);
}

fn encode_java_reset_score(out: u8[>..]&, holder: const u8[:], objective: const u8[:]) {
    g_cui_jbody.clear();
    codec::write_string(g_cui_jbody, holder);
    if objective.len > 0 {
        g_cui_jbody.push(1);
        codec::write_string(g_cui_jbody, objective);
    } else {
        g_cui_jbody.push(0);
    }
    codec::frame_java_packet(out, JAVA_CB_PLAY_RESET_SCORE, g_cui_jbody);
}

fn encode_bedrock_set_display_objective(
    out:          u8[>..]&,
    display_slot: const u8[:],
    objective:    const u8[:],
    display_name: const u8[:],
    sort_order:   i32,
) {
    bedrock_packets::encode_set_display_objective(out, display_slot, objective, display_name, "dummy", sort_order);
}

fn encode_bedrock_remove_objective(out: u8[>..]&, objective: const u8[:]) {
    bedrock_packets::encode_remove_objective(out, objective);
}

fn encode_bedrock_set_score_fake_player(
    out:           u8[>..]&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
    score:         i32,
) {
    bedrock_packets::encode_set_score_fake_player(out, scoreboard_id, objective, score, holder);
}

fn encode_bedrock_remove_score(out: u8[>..]&, scoreboard_id: i64, objective: const u8[:]) {
    bedrock_packets::encode_set_score_remove(out, scoreboard_id, objective);
}

fn reset_scoreboard_sync_cache() {
    g_cui_created_objs.clear();
    g_cui_created_pool.clear();
}

fn cui_find_created_obj(objective: const u8[:]) -> i64 {
    for i in g_cui_created_objs.len {
        let e = g_cui_created_objs[i];
        if !e.active || e.len != objective.len { continue; }
        var matched = true;
        for j in e.len {
            if g_cui_created_pool[e.off + j] != objective[j] {
                matched = false;
                break;
            }
        }
        if matched { return i; }
    }
    return -1;
}

fn cui_is_objective_created(objective: const u8[:]) -> bool {
    return cui_find_created_obj(objective) >= 0;
}

fn cui_mark_created_obj(objective: const u8[:]) {
    if cui_find_created_obj(objective) >= 0 { return; }
    for i in g_cui_created_objs.len {
        if !g_cui_created_objs[i].active && g_cui_created_objs[i].cap >= objective.len {
            let off = g_cui_created_objs[i].off;
            for j in objective.len { g_cui_created_pool[off + j] = objective[j]; }
            g_cui_created_objs[i].len = objective.len;
            g_cui_created_objs[i].active = true;
            return;
        }
    }
    let off = g_cui_created_pool.len;
    for j in objective.len { g_cui_created_pool.push(objective[j]); }
    let entry = CuiCreatedObj { active: true, off: off, len: objective.len, cap: objective.len };
    for i in g_cui_created_objs.len {
        if !g_cui_created_objs[i].active {
            g_cui_created_objs[i] = entry;
            return;
        }
    }
    g_cui_created_objs.push(entry);
}

fn cui_unmark_created_obj(objective: const u8[:]) {
    let idx = cui_find_created_obj(objective);
    if idx < 0 { return; }
    g_cui_created_objs[idx].active = false;
    for i in g_cui_created_objs.len {
        if g_cui_created_objs[i].active { return; }
    }
    g_cui_created_objs.clear();
    g_cui_created_pool.clear();
}

fn broadcast_scoreboard_objective(
    jsrv:         java_proto::Server&,
    bsrv:         bedrock_proto::Server&,
    objective:    const u8[:],
    display_name: const u8[:],
    java_slot:    i32,
    sort_order:   i32,
) {
    let exists = cui_find_created_obj(objective) >= 0;
    let mode: u8 = if exists { JAVA_OBJ_MODE_UPDATE } else { JAVA_OBJ_MODE_CREATE };
    g_cui_jpkt.clear();
    encode_java_set_objective(g_cui_jpkt, objective, mode, display_name, 0);
    if java_slot >= 0 {
        encode_java_set_display_objective(g_cui_jpkt, java_slot, objective);
    }
    java_proto::broadcast_play(jsrv, g_cui_jpkt);
    if !exists {
        cui_mark_created_obj(objective);
    }

    if java_slot >= 0 {
        g_cui_bpkt.clear();
        encode_bedrock_set_display_objective(g_cui_bpkt, java_slot_to_bedrock_slot(java_slot), objective, display_name, sort_order);
        bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
    }
}

fn broadcast_scoreboard_display_slot(
    jsrv:         java_proto::Server&,
    bsrv:         bedrock_proto::Server&,
    objective:    const u8[:],
    display_name: const u8[:],
    java_slot:    i32,
    sort_order:   i32,
) {
    if java_slot < 0 { return; }
    g_cui_jpkt.clear();
    encode_java_set_display_objective(g_cui_jpkt, java_slot, objective);
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    encode_bedrock_set_display_objective(g_cui_bpkt, java_slot_to_bedrock_slot(java_slot), objective, display_name, sort_order);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_scoreboard_remove(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, objective: const u8[:]) {
    g_cui_jpkt.clear();
    encode_java_set_objective(g_cui_jpkt, objective, JAVA_OBJ_MODE_REMOVE, "", 0);
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    encode_bedrock_remove_objective(g_cui_bpkt, objective);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
    cui_unmark_created_obj(objective);
}

fn broadcast_scoreboard_score(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
    score:         i32,
) {
    g_cui_jpkt.clear();
    encode_java_set_score(g_cui_jpkt, holder, objective, score);
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    encode_bedrock_set_score_fake_player(g_cui_bpkt, scoreboard_id, objective, holder, score);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}

fn broadcast_scoreboard_reset_score(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
) {
    g_cui_jpkt.clear();
    encode_java_reset_score(g_cui_jpkt, holder, objective);
    java_proto::broadcast_play(jsrv, g_cui_jpkt);

    g_cui_bpkt.clear();
    encode_bedrock_remove_score(g_cui_bpkt, scoreboard_id, objective);
    bedrock_proto::broadcast_game_packet(bsrv, g_cui_bpkt);
}
