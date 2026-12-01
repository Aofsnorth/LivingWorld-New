// Cross-edition chat, color formatting, titles/actionbars, and scoreboard translation.
namespace crossplay;

import std;
import binary;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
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

// Bedrock 26.66 (Protocol 2225) Cereal packet IDs & enum values for XT4
const BEDROCK_PK_REMOVE_OBJECTIVE:      i32 = 0x6A; // 106
const BEDROCK_PK_SET_DISPLAY_OBJECTIVE: i32 = 0x6B; // 107
const BEDROCK_PK_SET_SCORE:             i32 = 0x6C; // 108

const BEDROCK_TEXT_SYSTEM:              u8 = 6;
const BEDROCK_SCORE_REMOVE:             u8 = 0;
const BEDROCK_SCORE_CHANGE_FAKE_PLAYER: u8 = 3;

const NBT_TAG_STRING:       u8  = 0x08;
const NBT_MAX_STRING_LEN:   i64 = 32767;
const ACTIONBAR_STAY_TICKS: i32 = 20;

const JAVA_SCORE_SLOT_LIST:      i32 = 0;
const JAVA_SCORE_SLOT_SIDEBAR:   i32 = 1;
const JAVA_SCORE_SLOT_BELOWNAME: i32 = 2;

const JAVA_OBJ_MODE_CREATE: u8 = 0;
const JAVA_OBJ_MODE_REMOVE: u8 = 1;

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
    var line: u8[>..] = [];
    format(line, "<", sender, "> ", message);
    java_proto::broadcast_system_chat(jsrv, line);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", line);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_system_message(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    java_proto::broadcast_system_chat(jsrv, message);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, BEDROCK_TEXT_SYSTEM, "", message);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_colored_system_message(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    message: const u8[:],
    color:   const u8[:],
) {
    java_proto::broadcast_system_chat_colored(jsrv, message, color);
    let prefix = java_color_to_bedrock_code(color);
    var bmsg: u8[>..] = [];
    if prefix.len > 0 {
        format(bmsg, prefix, message);
    } else {
        bmsg.append(message);
    }
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, BEDROCK_TEXT_SYSTEM, "", bmsg);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_actionbar(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    var jpkt:  u8[>..] = [];
    var jbody: u8[>..] = [];
    write_java_nbt_string_component(jbody, message);
    codec::frame_java_packet(jpkt, JAVA_CB_PLAY_SET_ACTION_BAR, jbody);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_set_title(bpkt, bedrock_packets::TITLE_ACTIONBAR, message, 0, ACTIONBAR_STAY_TICKS, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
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
    var jpkt: u8[>..] = [];
    var anim: u8[>..] = [];
    binary::write_i32be(anim, fade_in);
    binary::write_i32be(anim, stay);
    binary::write_i32be(anim, fade_out);
    codec::frame_java_packet(jpkt, JAVA_CB_PLAY_SET_TITLES_ANIMATION, anim);
    if title.len > 0 {
        var tb: u8[>..] = [];
        write_java_nbt_string_component(tb, title);
        codec::frame_java_packet(jpkt, JAVA_CB_PLAY_SET_TITLE_TEXT, tb);
    }
    if subtitle.len > 0 {
        var sb: u8[>..] = [];
        write_java_nbt_string_component(sb, subtitle);
        codec::frame_java_packet(jpkt, JAVA_CB_PLAY_SET_SUBTITLE_TEXT, sb);
    }
    java_proto::broadcast_play(jsrv, jpkt);

    var bt: u8[>..] = [];
    bedrock_packets::encode_set_title(bt, bedrock_packets::TITLE_SET_DURATIONS, "", fade_in, stay, fade_out);
    bedrock_proto::broadcast_game_packet(bsrv, bt);
    if title.len > 0 {
        var bm: u8[>..] = [];
        bedrock_packets::encode_set_title(bm, bedrock_packets::TITLE_SET_TITLE, title, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, bm);
    }
    if subtitle.len > 0 {
        var bs: u8[>..] = [];
        bedrock_packets::encode_set_title(bs, bedrock_packets::TITLE_SET_SUBTITLE, subtitle, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, bs);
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
    var body: u8[>..] = [];
    codec::write_string(body, objective);
    body.push(mode);
    if mode != JAVA_OBJ_MODE_REMOVE {
        write_java_nbt_string_component(body, display_name);
        codec::write_i32(body, render_type);
        body.push(0); // has_number_format = false
    }
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_OBJECTIVE, body);
}

fn encode_java_set_display_objective(out: u8[>..]&, slot: i32, objective: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, slot);
    codec::write_string(body, objective);
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_DISPLAY_OBJECTIVE, body);
}

fn encode_java_set_score(out: u8[>..]&, holder: const u8[:], objective: const u8[:], score: i32) {
    var body: u8[>..] = [];
    codec::write_string(body, holder);
    codec::write_string(body, objective);
    codec::write_i32(body, score);
    body.push(0); // has_display_name = false
    body.push(0); // has_number_format = false
    codec::frame_java_packet(out, JAVA_CB_PLAY_SET_SCORE, body);
}

fn encode_java_reset_score(out: u8[>..]&, holder: const u8[:], objective: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, holder);
    if objective.len > 0 {
        body.push(1);
        codec::write_string(body, objective);
    } else {
        body.push(0);
    }
    codec::frame_java_packet(out, JAVA_CB_PLAY_RESET_SCORE, body);
}

fn encode_bedrock_set_display_objective(
    out:          u8[>..]&,
    display_slot: const u8[:],
    objective:    const u8[:],
    display_name: const u8[:],
    sort_order:   i32,
) {
    var body: u8[>..] = [];
    codec::write_string(body, display_slot);
    codec::write_string(body, objective);
    codec::write_string(body, display_name);
    codec::write_string(body, "dummy");
    codec::write_zigzag32(body, sort_order);
    bedrock_packets::wrap_game_batch(out, BEDROCK_PK_SET_DISPLAY_OBJECTIVE, body);
}

fn encode_bedrock_remove_objective(out: u8[>..]&, objective: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_string(body, objective);
    bedrock_packets::wrap_game_batch(out, BEDROCK_PK_REMOVE_OBJECTIVE, body);
}

fn encode_bedrock_set_score_fake_player(
    out:           u8[>..]&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
    score:         i32,
) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Score Info count = 1
    body.push(BEDROCK_SCORE_CHANGE_FAKE_PLAYER);
    codec::write_zigzag64(body, scoreboard_id);
    codec::write_string(body, objective);
    binary::write_i32le(body, score);
    codec::write_string(body, holder);
    bedrock_packets::wrap_game_batch(out, BEDROCK_PK_SET_SCORE, body);
}

fn encode_bedrock_remove_score(out: u8[>..]&, scoreboard_id: i64, objective: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_u32(body, 1); // Score Info count = 1
    body.push(BEDROCK_SCORE_REMOVE);
    codec::write_zigzag64(body, scoreboard_id);
    codec::write_string(body, objective);
    bedrock_packets::wrap_game_batch(out, BEDROCK_PK_SET_SCORE, body);
}

fn broadcast_scoreboard_objective(
    jsrv:         java_proto::Server&,
    bsrv:         bedrock_proto::Server&,
    objective:    const u8[:],
    display_name: const u8[:],
    java_slot:    i32,
    sort_order:   i32,
) {
    var jpkt: u8[>..] = [];
    encode_java_set_objective(jpkt, objective, JAVA_OBJ_MODE_CREATE, display_name, 0);
    encode_java_set_display_objective(jpkt, java_slot, objective);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_set_display_objective(bpkt, java_slot_to_bedrock_slot(java_slot), objective, display_name, sort_order);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_scoreboard_remove(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, objective: const u8[:]) {
    var jpkt: u8[>..] = [];
    encode_java_set_objective(jpkt, objective, JAVA_OBJ_MODE_REMOVE, "", 0);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_remove_objective(bpkt, objective);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_scoreboard_score(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
    score:         i32,
) {
    var jpkt: u8[>..] = [];
    encode_java_set_score(jpkt, holder, objective, score);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_set_score_fake_player(bpkt, scoreboard_id, objective, holder, score);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_scoreboard_reset_score(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    scoreboard_id: i64,
    objective:     const u8[:],
    holder:        const u8[:],
) {
    var jpkt: u8[>..] = [];
    encode_java_reset_score(jpkt, holder, objective);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_remove_score(bpkt, scoreboard_id, objective);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}
