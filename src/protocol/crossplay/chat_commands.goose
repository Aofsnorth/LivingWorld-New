// Cross-edition chat, formatting, titles/actionbars, scoreboard, bossbar, and admin command sync.
namespace crossplay;

import std;
import binary;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import command.cmd_player_meta;
import command.cmd_world_blocks;
import entity.player;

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
const BEDROCK_PK_BOSS_EVENT:            i32 = 0x4A; // 74
const BEDROCK_PK_REMOVE_OBJECTIVE:      i32 = 0x6A; // 106
const BEDROCK_PK_SET_DISPLAY_OBJECTIVE: i32 = 0x6B; // 107
const BEDROCK_PK_SET_SCORE:             i32 = 0x6C; // 108

const BEDROCK_TEXT_RAW:    u8 = 0;
const BEDROCK_TEXT_SYSTEM: u8 = 6;

const BEDROCK_SCORE_REMOVE:             u8 = 0;
const BEDROCK_SCORE_CHANGE_FAKE_PLAYER: u8 = 3;

const BEDROCK_BOSS_ADD:            i32 = 0;
const BEDROCK_BOSS_REMOVE:         i32 = 2;
const BEDROCK_BOSS_UPDATE_PERCENT: i32 = 4;
const BEDROCK_BOSS_UPDATE_NAME:    i32 = 5;
const BEDROCK_BOSS_UPDATE_STYLE:   i32 = 7;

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
    out.push(0x08); // Network NBT Tag_String
    let n = if text.len < 32767 { text.len } else { 32767 };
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
    bedrock_packets::encode_text(bpkt, BEDROCK_TEXT_RAW, "", line);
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
    bedrock_packets::encode_set_title(bpkt, 4, message, 0, 20, 0);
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
    bedrock_packets::encode_set_title(bt, 5, "", fade_in, stay, fade_out);
    bedrock_proto::broadcast_game_packet(bsrv, bt);
    if title.len > 0 {
        var bm: u8[>..] = [];
        bedrock_packets::encode_set_title(bm, 2, title, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, bm);
    }
    if subtitle.len > 0 {
        var bs: u8[>..] = [];
        bedrock_packets::encode_set_title(bs, 3, subtitle, fade_in, stay, fade_out);
        bedrock_proto::broadcast_game_packet(bsrv, bs);
    }
}

// --- Scoreboard Cross-Edition Translation (Java 777 <-> Bedrock 2225) ---

fn java_slot_to_bedrock_slot(slot: i32) -> const u8[:] {
    if slot == 0 { return "list"; }
    if slot == 2 { return "belowname"; }
    return "sidebar";
}

fn bedrock_slot_to_java_slot(slot: const u8[:]) -> i32 {
    if slot == "list" { return 0; }
    if slot == "belowname" { return 2; }
    return 1;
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
    if mode != 1 {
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
    encode_java_set_objective(jpkt, objective, 0, display_name, 0);
    encode_java_set_display_objective(jpkt, java_slot, objective);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_set_display_objective(bpkt, java_slot_to_bedrock_slot(java_slot), objective, display_name, sort_order);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_scoreboard_remove(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, objective: const u8[:]) {
    var jpkt: u8[>..] = [];
    encode_java_set_objective(jpkt, objective, 1, "", 0);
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

// --- Bossbar Cross-Edition Translation (Java 777 ID 9 <-> Bedrock 2225 ID 74) ---

// Java BossBar Color: 0=Pink, 1=Blue, 2=Red, 3=Green, 4=Yellow, 5=Purple, 6=White.
// Bedrock BossBarColor: 0=PINK, 1=BLUE, 2=RED, 3=GREEN, 4=YELLOW, 5=PURPLE, 6=REBECCA_PURPLE, 7=WHITE.
fn java_boss_color_to_bedrock(java_color: i32) -> i32 {
    if java_color == 6 { return 7; }
    if java_color < 0 || java_color > 6 { return 5; }
    return java_color;
}

fn bedrock_boss_color_to_java(bedrock_color: i32) -> i32 {
    if bedrock_color == 7 { return 6; }
    if bedrock_color == 6 { return 5; }
    if bedrock_color < 0 || bedrock_color > 7 { return 5; }
    return bedrock_color;
}

fn clamp_boss_health(h: f32) -> f32 {
    if h < 0.0 { return 0.0; }
    if h > 1.0 { return 1.0; }
    return h;
}

fn encode_java_boss_add(
    out:        u8[>..]&,
    boss_uuid:  u8[16],
    title:      const u8[:],
    health:     f32,
    java_color: i32,
    overlay:    i32,
    flags:      u8,
) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, 0); // Action Add
    write_java_nbt_string_component(body, title);
    binary::write_f32be(body, clamp_boss_health(health));
    codec::write_i32(body, java_color);
    codec::write_i32(body, overlay);
    body.push(flags);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_remove(out: u8[>..]&, boss_uuid: u8[16]) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, 1); // Action Remove
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_health(out: u8[>..]&, boss_uuid: u8[16], health: f32) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, 2); // Action UpdateHealth
    binary::write_f32be(body, clamp_boss_health(health));
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_title(out: u8[>..]&, boss_uuid: u8[16], title: const u8[:]) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, 3); // Action UpdateTitle
    write_java_nbt_string_component(body, title);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

fn encode_java_boss_update_style(out: u8[>..]&, boss_uuid: u8[16], java_color: i32, overlay: i32) {
    var body: u8[>..] = [];
    for i in 16 { body.push(boss_uuid[i]); }
    codec::write_i32(body, 4); // Action UpdateStyle
    codec::write_i32(body, java_color);
    codec::write_i32(body, overlay);
    codec::frame_java_packet(out, JAVA_CB_PLAY_BOSS_EVENT, body);
}

// Protocol 2225 BossEventPacket (0x4A / 74) exact 7-field Cereal ordinal layout:
// TargetActorID(ZigZag64), EventType(VarUInt32), Name, FilteredName, HealthPercent(f32le), Color(VarUInt32), Overlay(VarUInt32).
fn encode_bedrock_boss_event(
    out:           u8[>..]&,
    actor_id:      i64,
    event_type:    i32,
    name:          const u8[:],
    health:        f32,
    bedrock_color: i32,
    overlay:       i32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag64(body, actor_id);
    codec::write_u32(body, event_type as! u32);
    codec::write_string(body, name);
    codec::write_string(body, name);
    binary::write_f32le(body, clamp_boss_health(health));
    codec::write_u32(body, bedrock_color as! u32);
    codec::write_u32(body, overlay as! u32);
    bedrock_packets::wrap_game_batch(out, BEDROCK_PK_BOSS_EVENT, body);
}

fn broadcast_bossbar_add(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
    flags:         u8,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_add(jpkt, boss_uuid, title, health, java_color, overlay, flags);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(bpkt, boss_actor_id, BEDROCK_BOSS_ADD, title, health, java_boss_color_to_bedrock(java_color), overlay);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_bossbar_update_health(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
    title:         const u8[:],
    health:        f32,
    java_color:    i32,
    overlay:       i32,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_update_health(jpkt, boss_uuid, health);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(bpkt, boss_actor_id, BEDROCK_BOSS_UPDATE_PERCENT, title, health, java_boss_color_to_bedrock(java_color), overlay);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_bossbar_remove(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    boss_uuid:     u8[16],
    boss_actor_id: i64,
) {
    var jpkt: u8[>..] = [];
    encode_java_boss_remove(jpkt, boss_uuid);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    encode_bedrock_boss_event(bpkt, boss_actor_id, BEDROCK_BOSS_REMOVE, "", 0.0, 0, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn kick_player(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    reason:   const u8[:],
) -> bool {
    if java_proto::kick_player(jsrv, pmgr, username, reason) { return true; }
    return bedrock_proto::kick_player(bsrv, pmgr, username, reason);
}

fn sync_player_gamemode(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    is_op:    bool,
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_game_event(pkt, 3, p.gamemode);
            java_packets::encode_player_abilities(pkt, p.gamemode);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var gt: u8[>..] = [];
            bedrock_packets::encode_set_player_game_type(gt, p.gamemode);
            var ab: u8[>..] = [];
            bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, is_op);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, gt);
                    bedrock_proto::send_reliable(bsrv, i, ab);
                    break;
                }
            }
        },
    }
}

fn sync_player_teleport(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    match p.edition {
        Java => {
            var tp: u8[>..] = [];
            java_packets::encode_sync_player_pos(tp, p.x, p.y, p.z, p.yaw, p.pitch, 998);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, tp);
                    break;
                }
            }
        },
        Bedrock => {
            var tp: u8[>..] = [];
            bedrock_packets::encode_move_player_teleport(
                tp,
                p.entity_id as! u64,
                p.x as f32,
                (p.y + 1.62) as f32,
                p.z as f32,
                p.pitch,
                p.yaw,
            );
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, tp);
                    break;
                }
            }
        },
    }
}

fn sync_player_inventory_by_name(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 || !pmgr.players[pidx].online { return; }
    match pmgr.players[pidx].edition {
        Java => { java_proto::sync_player_hotbar(jsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
        Bedrock => { bedrock_proto::sync_player_inventory(bsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
    }
}

fn sync_player_xp(
    jsrv:     java_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var xp: u8[>..] = [];
            java_packets::encode_set_experience(xp, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, xp);
                    break;
                }
            }
        },
        Bedrock => {},
    }
}

fn eq_ci_name(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        let ca = if a[i] >= 'A' && a[i] <= 'Z' { a[i] + 32 } else { a[i] };
        let cb = if b[i] >= 'A' && b[i] <= 'Z' { b[i] + 32 } else { b[i] };
        if ca != cb { return false; }
    }
    return true;
}

fn find_online_player_ci(pmgr: player::Manager&, username: const u8[:]) -> i64 {
    let exact = player::find_by_name(pmgr, username);
    if exact >= 0 { return exact; }
    for i in pmgr.players.len {
        if pmgr.players[i].online && eq_ci_name(pmgr.players[i].username, username) {
            return i;
        }
    }
    return -1;
}

fn sync_player_op_change(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    op_level: u8,
    notify:   const u8[:],
) {
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    let clamped: u8 = if op_level > 4 { 4 } else { op_level };
    let is_op = clamped > 0;
    let msg: const u8[:] = if notify.len > 0 {
        notify
    } else if is_op {
        "You are now a server operator"
    } else {
        "You are no longer a server operator"
    };
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_system_chat_colored(pkt, msg, if is_op { "yellow" } else { "gray" }, false);
            // Vanilla Java EntityEvent op permission levels: 24 = OP 0 (/deop), 25..28 = OP 1..4 (/op)
            java_packets::encode_entity_event(pkt, p.entity_id, 24 + clamped);
            java_packets::encode_commands_for_level(pkt, clamped);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var ce: u8[>..] = [];
            bedrock_packets::encode_set_commands_enabled(ce, true);
            var ab: u8[>..] = [];
            bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, is_op);
            var cmds: u8[>..] = [];
            bedrock_packets::encode_available_commands_for_level(cmds, clamped);
            var txt: u8[>..] = [];
            bedrock_packets::encode_text(txt, 5, "", msg);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, ce);
                    bedrock_proto::send_reliable(bsrv, i, ab);
                    bedrock_proto::send_reliable(bsrv, i, cmds);
                    bedrock_proto::send_reliable(bsrv, i, txt);
                    break;
                }
            }
        },
    }
}

fn send_private_message(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    message:  const u8[:],
) {
    let pidx = find_online_player_ci(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_system_chat(pkt, message, false);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var pkt: u8[>..] = [];
            bedrock_packets::encode_text(pkt, BEDROCK_TEXT_SYSTEM, "", message);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, pkt);
                    break;
                }
            }
        },
    }
}

// =============================================================================
// PL9 Domain Store -> Java 26.3 (777) & Bedrock 26.66 (2225) Protocol Sync
// =============================================================================

var g_pl9_last_obj_len:   i64      = 0;
var g_pl9_last_score_len: i64      = 0;
var g_pl9_last_boss_len:  i64      = 0;
var g_pl9_last_sidebar:   u8[..32] = "";
var g_pl9_last_wb_cx:     f64      = 0.0;
var g_pl9_last_wb_cz:     f64      = 0.0;
var g_pl9_last_wb_diam:   f64      = 59999968.0;
var g_pl9_last_wb_warn_d: i32      = 5;
var g_pl9_last_wb_warn_t: i32      = 15;
var g_pl9_java_pkt:       u8[>..]  = [];
var g_pl9_bed_pkt:        u8[>..]  = [];

fn reset_pl9_protocol_sync() {
    g_pl9_last_obj_len = 0;
    g_pl9_last_score_len = 0;
    g_pl9_last_boss_len = 0;
    g_pl9_last_sidebar.clear();
    g_pl9_last_wb_cx = 0.0;
    g_pl9_last_wb_cz = 0.0;
    g_pl9_last_wb_diam = 59999968.0;
    g_pl9_last_wb_warn_d = 5;
    g_pl9_last_wb_warn_t = 15;
}

fn pl9_boss_color_id(name: const u8[:]) -> i32 {
    if name == "pink" { return 0; }
    if name == "blue" { return 1; }
    if name == "red" { return 2; }
    if name == "green" { return 3; }
    if name == "yellow" { return 4; }
    if name == "purple" { return 5; }
    return 6; // white
}

fn pl9_boss_style_id(name: const u8[:]) -> i32 {
    if name == "notched_6" { return 1; }
    if name == "notched_10" { return 2; }
    if name == "notched_12" { return 3; }
    if name == "notched_20" { return 4; }
    return 0; // progress
}

fn pl9_sound_source_id(name: const u8[:]) -> i32 {
    if name == "music" { return 1; }
    if name == "record" { return 2; }
    if name == "weather" { return 3; }
    if name == "block" { return 4; }
    if name == "hostile" { return 5; }
    if name == "neutral" { return 6; }
    if name == "player" { return 7; }
    if name == "ambient" { return 8; }
    if name == "voice" { return 9; }
    return 0; // master
}

fn pl9_boss_uuid(id: const u8[:]) -> u8[16] {
    var u: u8[16] = [0; 16];
    for i in id.len {
        let idx = i % 16;
        u[idx] = u[idx] ^ id[i];
    }
    u[6] = (u[6] & 0x0F) | 0x30;
    u[8] = (u[8] & 0x3F) | 0x80;
    return u;
}

// Drain & synchronize Pl9DomainStore (/title, /playsound, /stopsound, /particle, /scoreboard, /bossbar)
// and WorldBorderState (/worldborder) to both Java 26.3 (777) and Bedrock 26.66 (2225) clients.
fn sync_pl9_domain_store(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&) -> i32 {
    var emitted: i32 = 0;

    // 1. /title & /actionbar events
    if command::g_pl9_store.title_events.len > 0 {
        for ev in command::g_pl9_store.title_events {
            if ev.kind == "actionbar" {
                broadcast_actionbar(jsrv, bsrv, ev.text);
                emitted++;
            } else if ev.kind == "title" {
                broadcast_title(jsrv, bsrv, ev.text, "", ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "subtitle" {
                broadcast_title(jsrv, bsrv, "", ev.text, ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "times" {
                broadcast_title(jsrv, bsrv, "", "", ev.fade_in, ev.stay, ev.fade_out);
                emitted++;
            } else if ev.kind == "clear" || ev.kind == "reset" {
                let is_reset = ev.kind == "reset";
                g_pl9_java_pkt.clear();
                java_packets::encode_clear_titles(g_pl9_java_pkt, is_reset);
                java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                g_pl9_bed_pkt.clear();
                let b_act = if is_reset { bedrock_packets::TITLE_RESET } else { bedrock_packets::TITLE_CLEAR };
                bedrock_packets::encode_set_title(g_pl9_bed_pkt, b_act, "", 0, 0, 0);
                bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                emitted++;
            }
        }
        command::g_pl9_store.title_events.clear();
    }

    // 2. /playsound & /stopsound events
    if command::g_pl9_store.sound_events.len > 0 {
        for ev in command::g_pl9_store.sound_events {
            if ev.stop {
                g_pl9_java_pkt.clear();
                let src_id = if ev.source.len > 0 && ev.source != "*" { pl9_sound_source_id(ev.source) } else { -1 };
                java_packets::encode_stop_sound(g_pl9_java_pkt, src_id, ev.sound);
                java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                g_pl9_bed_pkt.clear();
                bedrock_packets::encode_stop_sound(g_pl9_bed_pkt, ev.sound, ev.sound.len == 0);
                bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                emitted++;
            } else {
                g_pl9_java_pkt.clear();
                java_packets::encode_sound(
                    g_pl9_java_pkt,
                    ev.sound,
                    pl9_sound_source_id(ev.source),
                    ev.x,
                    ev.y,
                    ev.z,
                    ev.volume,
                    ev.pitch,
                    0,
                );
                java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
                g_pl9_bed_pkt.clear();
                bedrock_packets::encode_play_sound(
                    g_pl9_bed_pkt,
                    ev.sound,
                    ev.x as f32,
                    ev.y as f32,
                    ev.z as f32,
                    ev.volume,
                    ev.pitch,
                );
                bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
                emitted++;
            }
        }
        command::g_pl9_store.sound_events.clear();
    }

    // 3. /particle events
    if command::g_pl9_store.particle_events.len > 0 {
        for ev in command::g_pl9_store.particle_events {
            g_pl9_java_pkt.clear();
            java_packets::encode_level_particles_simple(
                g_pl9_java_pkt,
                java_packets::PARTICLE_TYPE_DAMAGE_INDICATOR,
                ev.x,
                ev.y,
                ev.z,
                ev.dx as f32,
                ev.dy as f32,
                ev.dz as f32,
                ev.speed as f32,
                0.0,
                0.0,
                ev.count,
            );
            java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
            g_pl9_bed_pkt.clear();
            bedrock_packets::encode_spawn_particle_effect(
                g_pl9_bed_pkt,
                0,
                -1,
                ev.x as f32,
                ev.y as f32,
                ev.z as f32,
                ev.name,
            );
            bedrock_proto::broadcast_game_packet(bsrv, g_pl9_bed_pkt);
            emitted++;
        }
        command::g_pl9_store.particle_events.clear();
    }

    // 4. /scoreboard objectives, display slots & scores (emit on change)
    let cur_obj_len = command::g_pl9_store.objectives.len;
    let cur_score_len = command::g_pl9_store.scores.len;
    let sidebar_changed = command::g_pl9_store.display_sidebar != g_pl9_last_sidebar;
    if cur_obj_len != g_pl9_last_obj_len || sidebar_changed {
        for obj in command::g_pl9_store.objectives {
            let slot: i32 = if command::g_pl9_store.display_sidebar == obj.name {
                1
            } else if command::g_pl9_store.display_list == obj.name {
                0
            } else if command::g_pl9_store.display_belowname == obj.name {
                2
            } else {
                1
            };
            broadcast_scoreboard_objective(jsrv, bsrv, obj.name, obj.display_name, slot, 1);
            emitted++;
        }
        g_pl9_last_obj_len = cur_obj_len;
        g_pl9_last_sidebar.clear();
        for i in command::g_pl9_store.display_sidebar.len {
            if i < 32 { g_pl9_last_sidebar.push(command::g_pl9_store.display_sidebar[i]); }
        }
    }
    if cur_score_len != g_pl9_last_score_len {
        for si in command::g_pl9_store.scores.len {
            let sc = command::g_pl9_store.scores[si];
            broadcast_scoreboard_score(jsrv, bsrv, si + 1, sc.objective, sc.holder, sc.value);
            emitted++;
        }
        g_pl9_last_score_len = cur_score_len;
    }

    // 5. /bossbar records (emit on change)
    let cur_boss_len = command::g_pl9_store.bossbars.len;
    if cur_boss_len != g_pl9_last_boss_len {
        for bi in command::g_pl9_store.bossbars.len {
            let bb = command::g_pl9_store.bossbars[bi];
            let buuid = pl9_boss_uuid(bb.id);
            let b_uid: i64 = 900000 + bi;
            let pct:   f32 = if bb.max_val > 0 { (bb.value as f32) / bb.max_val } else { 0.0 };
            if bb.visible {
                broadcast_bossbar_add(
                    jsrv,
                    bsrv,
                    buuid,
                    b_uid,
                    bb.name,
                    pct,
                    pl9_boss_color_id(bb.color),
                    pl9_boss_style_id(bb.style),
                    0,
                );
                emitted++;
            } else {
                broadcast_bossbar_remove(jsrv, bsrv, buuid, b_uid);
                emitted++;
            }
        }
        g_pl9_last_boss_len = cur_boss_len;
    }

    // 6. /worldborder state (Java InitializeBorder + Bedrock actionbar notice on change)
    let wb = command::g_worldborder;
    if wb.center_x != g_pl9_last_wb_cx
        || wb.center_z != g_pl9_last_wb_cz
        || wb.diameter != g_pl9_last_wb_diam
        || wb.warning_dist != g_pl9_last_wb_warn_d
        || wb.warning_time != g_pl9_last_wb_warn_t {
        g_pl9_java_pkt.clear();
        java_packets::encode_initialize_border(
            g_pl9_java_pkt,
            wb.center_x,
            wb.center_z,
            wb.diameter,
            wb.warning_dist,
            wb.warning_time,
        );
        java_proto::broadcast_play(jsrv, g_pl9_java_pkt);
        g_pl9_last_wb_cx = wb.center_x;
        g_pl9_last_wb_cz = wb.center_z;
        g_pl9_last_wb_diam = wb.diameter;
        g_pl9_last_wb_warn_d = wb.warning_dist;
        g_pl9_last_wb_warn_t = wb.warning_time;
        emitted++;
    }

    return emitted;
}
