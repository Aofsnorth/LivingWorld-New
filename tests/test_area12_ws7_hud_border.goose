// Area 12 WS7 deterministic parity tests & oracle wire checks:
// Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225) verification for:
//   1. World border (center, diameter, lerp, portal boundary, warning blocks/time, damage & buffer)
//   2. Scoreboard (objectives, 19 display slots, scores, reset score, teams, number formats)
//   3. Bossbar (UUID, title, health 0.0..1.0, color remap, overlay, flags, Java 0x09 & Bedrock 0x4A)
//   4. Titles (title, subtitle, actionbar, times i32be vs ZigZag32, clear/reset)
//   5. Tab list (header/footer, PlayerInfoUpdate/Remove, PlayerList 0x3F, SetHud 0x134) & HUD sync.

import std;
import binary;
import lw from "../src";
import lw.core.version;
import lw.entity.player;
import lw.entity.boss;
import lw.entity.raid;
import lw.protocol.codec;
import lw.protocol.nbt;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;

// --- Oracle-verified Java 26.3 (Protocol 777) clientbound play packet IDs ---
// Source: .cache/mc-26.3/generated/reports/packets.json + server-26.3.jar
const J26_CB_BOSS_EVENT:                  i32 = 9;
const J26_CB_CLEAR_TITLES:                i32 = 14;
const J26_CB_INITIALIZE_BORDER:           i32 = 44;
const J26_CB_PLAYER_INFO_REMOVE:          i32 = 70;
const J26_CB_PLAYER_INFO_UPDATE:          i32 = 71;
const J26_CB_RESET_SCORE:                 i32 = 80;
const J26_CB_SET_ACTION_BAR_TEXT:         i32 = 89;
const J26_CB_SET_BORDER_CENTER:           i32 = 90;
const J26_CB_SET_BORDER_LERP_SIZE:        i32 = 91;
const J26_CB_SET_BORDER_SIZE:             i32 = 92;
const J26_CB_SET_BORDER_WARNING_DELAY:    i32 = 93;
const J26_CB_SET_BORDER_WARNING_DISTANCE: i32 = 94;
const J26_CB_SET_DISPLAY_OBJECTIVE:       i32 = 100;
const J26_CB_SET_OBJECTIVE:               i32 = 108;
const J26_CB_SET_PLAYER_TEAM:             i32 = 111;
const J26_CB_SET_SCORE:                   i32 = 112;
const J26_CB_SET_SUBTITLE_TEXT:           i32 = 114;
const J26_CB_SET_TITLE_TEXT:              i32 = 116;
const J26_CB_SET_TITLES_ANIMATION:        i32 = 117;
const J26_CB_TAB_LIST:                    i32 = 125;

// --- Oracle-verified Bedrock 26.66 (Protocol 2225) game packet IDs ---
// Source: .cache/bedrock-protocol-docs-1.26.66/json/*.json
const B26_PK_PLAYER_LIST:             i32 = 63;  // 0x3F
const B26_PK_BOSS_EVENT:              i32 = 74;  // 0x4A
const B26_PK_SET_TITLE:               i32 = 88;  // 0x58
const B26_PK_REMOVE_OBJECTIVE:        i32 = 106; // 0x6A
const B26_PK_SET_DISPLAY_OBJECTIVE:   i32 = 107; // 0x6B
const B26_PK_SET_SCORE:               i32 = 108; // 0x6C
const B26_PK_SET_SCOREBOARD_IDENTITY: i32 = 112; // 0x70
const B26_PK_SET_HUD:                 i32 = 308; // 0x134

// --- WorldBorder defaults (net.minecraft.world.level.border.WorldBorder$Settings.DEFAULT) ---
const WB_DEFAULT_SIZE:             f64 = 59999968.0;
const WB_ABS_MAX_SIZE:             i32 = 29999984;
const WB_MIN_SIZE:                 f64 = 1.0;
const WB_DEFAULT_DAMAGE_PER_BLOCK: f64 = 0.2;
const WB_DEFAULT_SAFE_ZONE:        f64 = 5.0;
const WB_DEFAULT_WARNING_BLOCKS:   i32 = 5;
const WB_DEFAULT_WARNING_TIME:     i32 = 300; // ticks (15s * 20 tps in Java 26.3)

struct WorldBorderState {
    center_x:         f64 = 0.0,
    center_z:         f64 = 0.0,
    size:             f64 = WB_DEFAULT_SIZE,
    lerp_target:      f64 = WB_DEFAULT_SIZE,
    lerp_time_ms:     i64 = 0,
    abs_max_size:     i32 = WB_ABS_MAX_SIZE,
    warning_blocks:   i32 = WB_DEFAULT_WARNING_BLOCKS,
    warning_time:     i32 = WB_DEFAULT_WARNING_TIME,
    damage_per_block: f64 = WB_DEFAULT_DAMAGE_PER_BLOCK,
    safe_zone:        f64 = WB_DEFAULT_SAFE_ZONE,
}

fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn wb_set_center(wb: WorldBorderState&, cx: f64, cz: f64) {
    let lim = wb.abs_max_size as f64;
    wb.center_x = clamp_f64(cx, -lim, lim);
    wb.center_z = clamp_f64(cz, -lim, lim);
}

fn wb_set_size(wb: WorldBorderState&, new_size: f64, lerp_ms: i64) {
    let clamped = clamp_f64(new_size, WB_MIN_SIZE, WB_DEFAULT_SIZE);
    if lerp_ms <= 0 {
        wb.size = clamped;
        wb.lerp_target = clamped;
        wb.lerp_time_ms = 0;
    } else {
        wb.lerp_target = clamped;
        wb.lerp_time_ms = lerp_ms;
    }
}

fn wb_advance_ms(wb: WorldBorderState&, dt_ms: i64) {
    if wb.lerp_time_ms <= 0 || dt_ms <= 0 { return; }
    if dt_ms >= wb.lerp_time_ms {
        wb.size = wb.lerp_target;
        wb.lerp_time_ms = 0;
        return;
    }
    let frac = (dt_ms as f64) / wb.lerp_time_ms;
    wb.size = wb.size + (wb.lerp_target - wb.size) * frac;
    wb.lerp_time_ms -= dt_ms;
}

fn wb_distance_outside(wb: WorldBorderState&, x: f64, z: f64) -> f64 {
    let half = wb.size * 0.5;
    let dx = (if x >= wb.center_x { x - wb.center_x } else { wb.center_x - x }) - half;
    let dz = (if z >= wb.center_z { z - wb.center_z } else { wb.center_z - z }) - half;
    let d = if dx > dz { dx } else { dz };
    return if d > 0.0 { d } else { 0.0 };
}

fn wb_damage_amount(wb: WorldBorderState&, x: f64, z: f64) -> f64 {
    let outside = wb_distance_outside(wb, x, z);
    if outside <= wb.safe_zone { return 0.0; }
    return (outside - wb.safe_zone) * wb.damage_per_block;
}

fn unwrap_java_frame(pkt: const u8[:]) -> i32, i64, i64, bool {
    let plen, n_len, ok_len = codec::read_i32(pkt, 0);
    if !ok_len || plen <= 0 || n_len + plen > pkt.len {
        return -1, 0, 0, false;
    }
    let pid, n_id, ok_id = codec::read_i32(pkt, n_len);
    if !ok_id { return -1, 0, 0, false; }
    let body_off = n_len + n_id;
    let body_len = plen - n_id;
    return pid, body_off, body_len, true;
}

fn write_nbt_tag_string(out: u8[>..]&, s: const u8[:]) {
    out.push(0x08);
    binary::write_u16be(out, s.len as u16);
    out.append(s);
}

fn read_nbt_tag_string(buf: const u8[:], off: i64) -> const u8[:], i64, bool {
    if off + 3 > buf.len || buf[off] != 0x08 {
        return "", 0, false;
    }
    let slen, ok = binary::read_u16be(buf, off + 1);
    if !ok || off + 3 + slen > buf.len {
        return "", 0, false;
    }
    return buf[off + 3..off + 3 + slen], 3 + slen, true;
}

// Java 26.3 BossBarColor (0..6) -> Bedrock 26.66 BossBarColor (0..7; 6=REBECCA_PURPLE, 7=WHITE).
fn java_to_bedrock_boss_color(java_color: i32) -> i32 {
    if java_color == 6 { return 7; }
    if java_color < 0 || java_color > 5 { return 0; }
    return java_color;
}

fn test_world_border_oracle_wire_and_math() {
    var wb = WorldBorderState {};
    assert(wb.size == WB_DEFAULT_SIZE);
    assert(wb.abs_max_size == 29999984);
    assert(wb.warning_blocks == 5);
    assert(wb.warning_time == 300);
    assert(wb.damage_per_block == 0.2);
    assert(wb.safe_zone == 5.0);

    // Center clamp & lerp transition
    wb_set_center(wb, 50000000.0, -50000000.0);
    assert(wb.center_x == 29999984.0);
    assert(wb.center_z == -29999984.0);

    wb_set_center(wb, 100.0, -50.0);
    wb_set_size(wb, 200.0, 0);
    assert(wb.size == 200.0 && wb.lerp_target == 200.0 && wb.lerp_time_ms == 0);

    // Inside & buffer zone take 0 damage; beyond safe_zone (5.0) takes (outside - 5.0) * 0.2
    assert(wb_distance_outside(wb, 199.0, -50.0) == 0.0);
    assert(wb_damage_amount(wb, 204.0, -50.0) == 0.0);
    let dmg = wb_damage_amount(wb, 215.0, -50.0);
    assert(dmg > 1.999 && dmg < 2.001); // outside=15.0, (15-5)*0.2 = 2.0

    // Lerp shrink: 200 -> 100 over 10000 ms; after 2500 ms -> 175.0
    wb_set_size(wb, 100.0, 10000);
    wb_advance_ms(wb, 2500);
    assert(wb.size > 174.99 && wb.size < 175.01 && wb.lerp_time_ms == 7500);

    // Wire round-trip: Java 26.3 ClientboundInitializeBorderPacket (ID 44 / 0x2C)
    // Layout: centerX(f64be) + centerZ(f64be) + oldSize(f64be) + newSize(f64be)
    //       + lerpTime(VarLong) + absMaxSize(VarInt) + warningBlocks(VarInt) + warningTime(VarInt)
    var body: u8[>..] = [];
    binary::write_f64be(body, wb.center_x);
    binary::write_f64be(body, wb.center_z);
    binary::write_f64be(body, wb.size);
    binary::write_f64be(body, wb.lerp_target);
    codec::write_i64(body, wb.lerp_time_ms);
    codec::write_i32(body, wb.abs_max_size);
    codec::write_i32(body, wb.warning_blocks);
    codec::write_i32(body, wb.warning_time);
    var pkt: u8[>..] = [];
    codec::frame_java_packet(pkt, J26_CB_INITIALIZE_BORDER, body);

    let pid, off, blen, ok_f = unwrap_java_frame(pkt);
    assert(ok_f && pid == 44 && blen > 32);
    let b = pkt[off..off + blen];
    let cx, ok1 = binary::read_f64be(b, 0);
    let cz, ok2 = binary::read_f64be(b, 8);
    let osz, ok3 = binary::read_f64be(b, 16);
    let nsz, ok4 = binary::read_f64be(b, 24);
    let lt, n5, ok5 = codec::read_i64(b, 32);
    let am, n6, ok6 = codec::read_i32(b, 32 + n5);
    let wblk, n7, ok7 = codec::read_i32(b, 32 + n5 + n6);
    let wtim, n8, ok8 = codec::read_i32(b, 32 + n5 + n6 + n7);
    assert(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8);
    assert(cx == 100.0 && cz == -50.0 && osz > 174.99 && osz < 175.01 && nsz == 100.0);
    assert(lt == 7500 && am == 29999984 && wblk == 5 && wtim == 300);
    assert(32 + n5 + n6 + n7 + n8 == blen);

    // Wire round-trip: ClientboundSetBorderLerpSizePacket (ID 91 / 0x5B)
    var lbody: u8[>..] = [];
    binary::write_f64be(lbody, 175.0);
    binary::write_f64be(lbody, 100.0);
    codec::write_i64(lbody, 7500);
    var lpkt: u8[>..] = [];
    codec::frame_java_packet(lpkt, J26_CB_SET_BORDER_LERP_SIZE, lbody);
    let lpid, loff, lblen, lok = unwrap_java_frame(lpkt);
    assert(lok && lpid == 91 && lblen >= 17);
    let lb = lpkt[loff..loff + lblen];
    let l_old, l_ok1 = binary::read_f64be(lb, 0);
    let l_new, l_ok2 = binary::read_f64be(lb, 8);
    let l_ms, l_n3, l_ok3 = codec::read_i64(lb, 16);
    assert(l_ok1 && l_ok2 && l_ok3 && l_old == 175.0 && l_new == 100.0 && l_ms == 7500 && 16 + l_n3 == lblen);

    // Complete lerp
    wb_advance_ms(wb, 7500);
    assert(wb.size == 100.0 && wb.lerp_time_ms == 0);
}

fn test_scoreboard_oracle_java_and_bedrock() {
    // 1. Java 26.3 SetObjective (ID 108 / 0x6C): ADD (method=0) with RenderType=INTEGER(0) + Fixed NumberFormat(2)
    var obj_body: u8[>..] = [];
    codec::write_string(obj_body, "kills");
    obj_body.push(0); // METHOD_ADD
    write_nbt_tag_string(obj_body, "Player Kills");
    codec::write_i32(obj_body, 0); // RenderType.INTEGER
    obj_body.push(1); // Optional NumberFormat present
    codec::write_i32(obj_body, 2); // NumberFormatTypes: 0=blank, 1=styled, 2=fixed
    write_nbt_tag_string(obj_body, "pts");
    var obj_pkt: u8[>..] = [];
    codec::frame_java_packet(obj_pkt, J26_CB_SET_OBJECTIVE, obj_body);

    let opid, ooff, olen, ook = unwrap_java_frame(obj_pkt);
    assert(ook && opid == 108);
    let ob = obj_pkt[ooff..ooff + olen];
    let oname, on1, ook1 = codec::read_string(ob, 0, 64);
    assert(ook1 && oname == "kills" && ob[on1] == 0);
    let odisp, on2, ook2 = read_nbt_tag_string(ob, on1 + 1);
    assert(ook2 && odisp == "Player Kills");
    let rtype, on3, ook3 = codec::read_i32(ob, on1 + 1 + on2);
    let nf_off = on1 + 1 + on2 + on3;
    assert(ook3 && rtype == 0 && ob[nf_off] == 1);
    let nf_id, on4, ook4 = codec::read_i32(ob, nf_off + 1);
    let nf_txt, on5, ook5 = read_nbt_tag_string(ob, nf_off + 1 + on4);
    assert(ook4 && ook5 && nf_id == 2 && nf_txt == "pts" && nf_off + 1 + on4 + on5 == olen);

    // 2. Java 26.3 SetDisplayObjective (ID 100 / 0x64): slot=1 (sidebar), plus team_white=18
    var disp_body: u8[>..] = [];
    codec::write_i32(disp_body, 1); // DisplaySlot.SIDEBAR
    codec::write_string(disp_body, "kills");
    var disp_pkt: u8[>..] = [];
    codec::frame_java_packet(disp_pkt, J26_CB_SET_DISPLAY_OBJECTIVE, disp_body);
    let dpid, doff, dlen, dok = unwrap_java_frame(disp_pkt);
    assert(dok && dpid == 100);
    let db = disp_pkt[doff..doff + dlen];
    let dslot, dn1, dok1 = codec::read_i32(db, 0);
    let dobj, dn2, dok2 = codec::read_string(db, dn1, 64);
    assert(dok1 && dok2 && dslot == 1 && dobj == "kills" && dn1 + dn2 == dlen);

    // 3. Java 26.3 SetScore (ID 112 / 0x70) & ResetScore (ID 80 / 0x50)
    var sc_body: u8[>..] = [];
    codec::write_string(sc_body, "Steve");
    codec::write_string(sc_body, "kills");
    codec::write_i32(sc_body, 42);
    sc_body.push(0); // optional display = absent
    sc_body.push(0); // optional numberFormat = absent
    var sc_pkt: u8[>..] = [];
    codec::frame_java_packet(sc_pkt, J26_CB_SET_SCORE, sc_body);
    let spid, soff, slen, sok = unwrap_java_frame(sc_pkt);
    assert(sok && spid == 112);
    let sb = sc_pkt[soff..soff + slen];
    let sowner, sn1, sok1 = codec::read_string(sb, 0, 64);
    let sobj, sn2, sok2 = codec::read_string(sb, sn1, 64);
    let sval, sn3, sok3 = codec::read_i32(sb, sn1 + sn2);
    assert(sok1 && sok2 && sok3 && sowner == "Steve" && sobj == "kills" && sval == 42);
    assert(sb[sn1 + sn2 + sn3] == 0 && sb[sn1 + sn2 + sn3 + 1] == 0);

    // ResetScore with absent objectiveName -> resets all objectives for owner
    var rs_body: u8[>..] = [];
    codec::write_string(rs_body, "Steve");
    rs_body.push(0); // nullable objectiveName = null
    var rs_pkt: u8[>..] = [];
    codec::frame_java_packet(rs_pkt, J26_CB_RESET_SCORE, rs_body);
    let rpid, roff, rlen, rok = unwrap_java_frame(rs_pkt);
    assert(rok && rpid == 80);
    let rb = rs_pkt[roff..roff + rlen];
    let rowner, rn1, rok1 = codec::read_string(rb, 0, 64);
    assert(rok1 && rowner == "Steve" && rb[rn1] == 0 && rn1 + 1 == rlen);

    // 4. Java 26.3 SetPlayerTeam (ID 111 / 0x6F) ADD (method=0) â€” exact 26.3 Parameters field order:
    // displayName, prefix, suffix, nameTagVisibility(VarInt), collisionRule(VarInt),
    // optional TeamColor(bool + VarInt), options(u8), then players(VarInt + String[])
    var tm_body: u8[>..] = [];
    codec::write_string(tm_body, "red_team");
    tm_body.push(0); // METHOD_ADD
    write_nbt_tag_string(tm_body, "Red Team");
    write_nbt_tag_string(tm_body, "[RED] ");
    write_nbt_tag_string(tm_body, "");
    codec::write_i32(tm_body, 0); // Visibility.ALWAYS
    codec::write_i32(tm_body, 0); // CollisionRule.ALWAYS
    tm_body.push(1); // Optional TeamColor present
    codec::write_i32(tm_body, 12); // RED
    tm_body.push(0x03); // allowFriendlyFire | seeFriendlyInvisibles
    codec::write_i32(tm_body, 1); // 1 player
    codec::write_string(tm_body, "Steve");
    var tm_pkt: u8[>..] = [];
    codec::frame_java_packet(tm_pkt, J26_CB_SET_PLAYER_TEAM, tm_body);
    let tpid, toff, tlen, tok = unwrap_java_frame(tm_pkt);
    assert(tok && tpid == 111 && tlen > 20);
    let tb = tm_pkt[toff..toff + tlen];
    let tname, tn1, tok1 = codec::read_string(tb, 0, 64);
    assert(tok1 && tname == "red_team" && tb[tn1] == 0);

    // 5. Bedrock 26.66 SetDisplayObjective (0x6B / 107) & SetScore (0x6C / 108) Cereal variant round-trip
    var bdisp: u8[>..] = [];
    codec::write_string(bdisp, "sidebar");
    codec::write_string(bdisp, "kills");
    codec::write_string(bdisp, "Player Kills");
    codec::write_string(bdisp, "dummy");
    codec::write_zigzag32(bdisp, 1); // ObjectiveSortOrder.Descending
    var bdisp_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bdisp_batch, B26_PK_SET_DISPLAY_OBJECTIVE, bdisp);
    var bdisp_in: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bdisp_batch, bdisp_in));
    let bd_id, bd_off, bd_len, _, bd_ok = bedrock_packets::unwrap_game_batch_at(bdisp_in, 0);
    assert(bd_ok && bd_id == 107 && bd_len > 10);
    let bdb = bdisp_in[bd_off..bd_off + bd_len];
    let bslot, bn1, bok1 = codec::read_string(bdb, 0, 32);
    let bobj, bn2, bok2 = codec::read_string(bdb, bn1, 64);
    let bdn, bn3, bok3 = codec::read_string(bdb, bn1 + bn2, 64);
    let bcr, bn4, bok4 = codec::read_string(bdb, bn1 + bn2 + bn3, 32);
    let bso, _, bok5 = codec::read_zigzag32(bdb, bn1 + bn2 + bn3 + bn4);
    assert(bok1 && bok2 && bok3 && bok4 && bok5);
    assert(bslot == "sidebar" && bobj == "kills" && bdn == "Player Kills" && bcr == "dummy" && bso == 1);

    // Bedrock SetScore (0x6C / 108): 1 ChangeFakePlayerScore entry (control=3, action=3)
    var bsc: u8[>..] = [];
    codec::write_u32(bsc, 1); // entries count
    codec::write_u32(bsc, 3); // oneOf control = 3 (ChangeFakePlayerScore)
    bsc.push(3);              // ScorePacketEntryAction.ChangeFakePlayer = 3
    codec::write_zigzag64(bsc, 1001); // ScoreboardId
    codec::write_string(bsc, "kills");
    binary::write_i32le(bsc, 42);
    codec::write_string(bsc, "Steve");
    var bsc_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bsc_batch, B26_PK_SET_SCORE, bsc);
    var bsc_in: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bsc_batch, bsc_in));
    let bs_id, bs_off, bs_len, _, bs_ok = bedrock_packets::unwrap_game_batch_at(bsc_in, 0);
    assert(bs_ok && bs_id == 108 && bs_len > 10);
}

fn test_bossbar_oracle_java_and_bedrock_parity() {
    // 1. Existing domain progress ratios: Raid boss_bar_progress, Ender Dragon, Wither
    var rm = raid::RaidManager {};
    let ridx = raid::try_trigger_raid_omen(rm, 1, 0.0, 64.0, 0.0, 1, 0.0, 64.0, 0.0, 2, raid::DIFFICULTY_NORMAL);
    assert(ridx == 0);
    for _ in raid::RAID_OMEN_TICKS {
        raid::tick_raid(rm.raids[0], 2);
    }
    let p_full = raid::boss_bar_progress(rm.raids[0]);
    assert(p_full > 0.999 && p_full <= 1.0);
    let _ = raid::damage_raider(rm.raids[0], 0, 1, 12.0);
    let p_half = raid::boss_bar_progress(rm.raids[0]);
    assert(p_half > 0.0 && p_half < 1.0);

    let dr = boss::spawn_ender_dragon(false);
    assert(dr.health / dr.max_health == 1.0);
    let wi = boss::spawn_wither(0.0, 64.0, 0.0);
    let wi_ratio = wi.health / wi.max_health;
    assert(wi_ratio > 0.33 && wi_ratio < 0.34); // 100 / 300

    // 2. Critical Java -> Bedrock BossBarColor remap:
    // Java WHITE(6) MUST map to Bedrock WHITE(7) because Bedrock 6 is REBECCA_PURPLE!
    assert(java_to_bedrock_boss_color(0) == 0); // PINK
    assert(java_to_bedrock_boss_color(1) == 1); // BLUE
    assert(java_to_bedrock_boss_color(2) == 2); // RED
    assert(java_to_bedrock_boss_color(3) == 3); // GREEN
    assert(java_to_bedrock_boss_color(4) == 4); // YELLOW
    assert(java_to_bedrock_boss_color(5) == 5); // PURPLE
    assert(java_to_bedrock_boss_color(6) == 7); // WHITE -> 7 (not 6=REBECCA_PURPLE)

    // 3. Java 26.3 ClientboundBossEventPacket (ID 9 / 0x09) ADD operation
    // Flags: 0x01=darken_sky | 0x02=play_boss_music | 0x04=create_world_fog
    var uuid:  u8[16]  = [0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x40, 0x70, 0x80, 0x90, 0xA0, 0xB0, 0xC0, 0xD0, 0xE0, 0xF0];
    var jbody: u8[>..] = [];
    for i in 16 { jbody.push(uuid[i]); }
    codec::write_i32(jbody, 0); // OperationType.ADD = 0
    write_nbt_tag_string(jbody, "Ender Dragon");
    binary::write_f32be(jbody, 0.75);
    codec::write_i32(jbody, 6); // Java BossBarColor.WHITE
    codec::write_i32(jbody, 2); // BossBarOverlay.NOTCHED_10
    jbody.push(0x05);           // darken_sky (0x01) | create_world_fog (0x04)
    var jpkt: u8[>..] = [];
    codec::frame_java_packet(jpkt, J26_CB_BOSS_EVENT, jbody);

    let jpid, joff, jlen, jok = unwrap_java_frame(jpkt);
    assert(jok && jpid == 9);
    let jb = jpkt[joff..joff + jlen];
    assert(jb[0] == 0x10 && jb[15] == 0xF0);
    let op, jn1, jok1 = codec::read_i32(jb, 16);
    let jname, jn2, jok2 = read_nbt_tag_string(jb, 16 + jn1);
    let jhp, jok3 = binary::read_f32be(jb, 16 + jn1 + jn2);
    let jcol, jn4, jok4 = codec::read_i32(jb, 16 + jn1 + jn2 + 4);
    let jov, jn5, jok5 = codec::read_i32(jb, 16 + jn1 + jn2 + 4 + jn4);
    let jfl = jb[16 + jn1 + jn2 + 4 + jn4 + jn5];
    assert(jok1 && jok2 && jok3 && jok4 && jok5);
    assert(op == 0 && jname == "Ender Dragon" && jhp == 0.75 && jcol == 6 && jov == 2 && jfl == 0x05);

    // 4. Bedrock 26.66 BossEventPacket (ID 0x4A / 74) Cereal payload:
    // TargetActorID(ZigZag64) + EventType(VarUInt32) + Name + FilteredName + HealthPercent(f32le) + Color(VarUInt32) + Overlay(VarUInt32)
    var bbody: u8[>..] = [];
    codec::write_zigzag64(bbody, 9001);
    codec::write_u32(bbody, 0); // BossEventUpdateType.Add = 0
    codec::write_string(bbody, "Ender Dragon");
    codec::write_string(bbody, "Ender Dragon");
    binary::write_f32le(bbody, 0.75);
    codec::write_u32(bbody, java_to_bedrock_boss_color(jcol) as u32); // 7 = WHITE
    codec::write_u32(bbody, jov as u32);                              // 2 = NOTCHED_10
    var bbatch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bbatch, B26_PK_BOSS_EVENT, bbody);

    var binner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bbatch, binner));
    let bpid, boff, blen, _, bok = bedrock_packets::unwrap_game_batch_at(binner, 0);
    assert(bok && bpid == 0x4A);
    let bb = binner[boff..boff + blen];
    let aid, bn1, bok1 = codec::read_zigzag64(bb, 0);
    let ev, bn2, bok2 = codec::read_i32(bb, bn1);
    let bnm, bn3, bok3 = codec::read_string(bb, bn1 + bn2, 256);
    let bfn, bn4, bok4 = codec::read_string(bb, bn1 + bn2 + bn3, 256);
    let bhp, bok5 = binary::read_f32le(bb, bn1 + bn2 + bn3 + bn4);
    let bcol, bn6, bok6 = codec::read_i32(bb, bn1 + bn2 + bn3 + bn4 + 4);
    let bov, bn7, bok7 = codec::read_i32(bb, bn1 + bn2 + bn3 + bn4 + 4 + bn6);
    assert(bok1 && bok2 && bok3 && bok4 && bok5 && bok6 && bok7);
    assert(aid == 9001 && ev == 0 && bnm == "Ender Dragon" && bfn == "Ender Dragon");
    assert(bhp == 0.75 && bcol == 7 && bov == 2);
    assert(bn1 + bn2 + bn3 + bn4 + 4 + bn6 + bn7 == blen);
}

fn test_titles_existing_bedrock_and_oracle_java() {
    // 1. Existing Bedrock SetTitle (0x58 / 88) across all 6 implemented action types
    assert(bedrock_packets::PK_SET_TITLE == B26_PK_SET_TITLE);
    let actions: i32[6] = [
        bedrock_packets::TITLE_CLEAR,
        bedrock_packets::TITLE_RESET,
        bedrock_packets::TITLE_SET_TITLE,
        bedrock_packets::TITLE_SET_SUBTITLE,
        bedrock_packets::TITLE_ACTIONBAR,
        bedrock_packets::TITLE_SET_DURATIONS,
    ];
    for ai in 6 {
        var batch: u8[>..] = [];
        bedrock_packets::encode_set_title(batch, actions[ai], "Welcome", 10, 70, 20);
        var inner: u8[>..] = [];
        assert(bedrock_packets::decompress_game_batch(batch, inner));
        let pid, off, blen, _, ok_u = bedrock_packets::unwrap_game_batch_at(inner, 0);
        assert(ok_u && pid == 0x58);
        let b = inner[off..off + blen];
        let act, n1, ok1 = codec::read_zigzag32(b, 0);
        let txt, n2, ok2 = codec::read_string(b, n1, 128);
        let fi, n3, ok3 = codec::read_zigzag32(b, n1 + n2);
        let st, n4, ok4 = codec::read_zigzag32(b, n1 + n2 + n3);
        let fo, n5, ok5 = codec::read_zigzag32(b, n1 + n2 + n3 + n4);
        let xuid, n6, ok6 = codec::read_string(b, n1 + n2 + n3 + n4 + n5, 64);
        let poid, n7, ok7 = codec::read_string(b, n1 + n2 + n3 + n4 + n5 + n6, 64);
        let fmsg, n8, ok8 = codec::read_string(b, n1 + n2 + n3 + n4 + n5 + n6 + n7, 128);
        assert(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8);
        assert(act == actions[ai] && txt == "Welcome" && fi == 10 && st == 70 && fo == 20);
        assert(xuid.len == 0 && poid.len == 0 && fmsg.len == 0);
        assert(n1 + n2 + n3 + n4 + n5 + n6 + n7 + n8 == blen);
    }

    // 2. Java 26.3 SetTitlesAnimation (ID 117 / 0x75): 3x i32be (NOT VarInt!)
    var anim_body: u8[>..] = [];
    binary::write_i32be(anim_body, 10);
    binary::write_i32be(anim_body, 70);
    binary::write_i32be(anim_body, 20);
    var anim_pkt: u8[>..] = [];
    codec::frame_java_packet(anim_pkt, J26_CB_SET_TITLES_ANIMATION, anim_body);
    let apid, aoff, alen, aok = unwrap_java_frame(anim_pkt);
    assert(aok && apid == 117 && alen == 12);
    let ab = anim_pkt[aoff..aoff + alen];
    let afi, aok1 = binary::read_i32be(ab, 0);
    let ast, aok2 = binary::read_i32be(ab, 4);
    let afo, aok3 = binary::read_i32be(ab, 8);
    assert(aok1 && aok2 && aok3 && afi == 10 && ast == 70 && afo == 20);

    // 3. Java 26.3 ClearTitles (ID 14 / 0x0E): 1-byte bool resetTimes
    var clr_body: u8[>..] = [];
    clr_body.push(1); // reset = true
    var clr_pkt: u8[>..] = [];
    codec::frame_java_packet(clr_pkt, J26_CB_CLEAR_TITLES, clr_body);
    let cpid, coff, clen, cok = unwrap_java_frame(clr_pkt);
    assert(cok && cpid == 14 && clen == 1 && clr_pkt[coff] == 1);

    // 4. Java 26.3 SetTitleText (116), SetSubtitleText (114), SetActionBarText (89)
    let text_pids: i32[3] = [J26_CB_SET_TITLE_TEXT, J26_CB_SET_SUBTITLE_TEXT, J26_CB_SET_ACTION_BAR_TEXT];
    for ti in 3 {
        var tbody: u8[>..] = [];
        write_nbt_tag_string(tbody, "Chapter 1");
        var tpkt: u8[>..] = [];
        codec::frame_java_packet(tpkt, text_pids[ti], tbody);
        let tpid, toff, tlen, tok = unwrap_java_frame(tpkt);
        assert(tok && tpid == text_pids[ti]);
        let tstr, tn, tok2 = read_nbt_tag_string(tpkt[toff..toff + tlen], 0);
        assert(tok2 && tstr == "Chapter 1" && tn == tlen);
    }
}

fn test_tablist_player_info_and_hud_sync() {
    // 1. Existing Java PlayerInfoUpdate (ID 71 / 0x47) & PlayerInfoRemove (ID 70 / 0x46)
    assert(java_packets::CB_PLAY_PLAYER_INFO_ADD == J26_CB_PLAYER_INFO_UPDATE);
    assert(java_packets::CB_PLAY_PLAYER_INFO_REM == J26_CB_PLAYER_INFO_REMOVE);

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 0.5, 64.0, 0.5, 1);
    var pi_pkt: u8[>..] = [];
    java_packets::encode_player_info_add(pi_pkt, pmgr.players[pidx]);
    let pid, off, blen, ok_f = unwrap_java_frame(pi_pkt);
    assert(ok_f && pid == 71);
    let b = pi_pkt[off..off + blen];
    // Bitmask 0xFF = Vanilla 26.3 full join actions:
    // ADD_PLAYER(0x01) | INIT_CHAT(0x02) | UPDATE_GAME_MODE(0x04) | UPDATE_LISTED(0x08) |
    // UPDATE_LATENCY(0x10) | UPDATE_DISPLAY_NAME(0x20) | UPDATE_LIST_ORDER(0x40) | UPDATE_HAT(0x80)
    assert(b[0] == 0xFF);
    let pcnt, n1, ok1 = codec::read_i32(b, 1);
    assert(ok1 && pcnt == 1);
    var cur = 1 + n1;
    for k in 16 { assert(b[cur + k] == pmgr.players[pidx].uuid[k]); }
    cur += 16;
    let uname, n2, ok2 = codec::read_string(b, cur, 16);
    assert(ok2 && uname == "Alex");
    cur += n2;
    let props, n3, ok3 = codec::read_i32(b, cur);
    assert(ok3 && props == 0);
    cur += n3;
    assert(b[cur] == 0); // 0x02 InitChat: has_signature = false
    cur++;
    let gm, n4, ok4 = codec::read_i32(b, cur);
    assert(ok4 && gm == 1);
    cur += n4;
    assert(b[cur] == 1); // 0x08 UpdateListed: listed = true
    cur++;
    let lat, n5, ok5 = codec::read_i32(b, cur);
    assert(ok5 && lat == 20); // 0x10 UpdateLatency (NOTE: hardcoded 20ms; tracked ICR)
    cur += n5;
    assert(b[cur] == 0); // 0x20 UpdateDisplayName: has_display_name = false
    cur++;
    let order, n6, ok6 = codec::read_i32(b, cur);
    assert(ok6 && order == 0); // 0x40 UpdateListOrder: list_order = 0
    cur += n6;
    assert(b[cur] == 1 && cur + 1 == blen); // 0x80 UpdateHat: show_hat = true

    // Verify partial UpdateGameMode (0x04) broadcast encoder added in 6e9c117
    var gm_pkt: u8[>..] = [];
    java_packets::encode_player_info_gamemode(gm_pkt, pmgr.players[pidx].uuid, 3);
    let gpid, goff, glen, gok = unwrap_java_frame(gm_pkt);
    assert(gok && gpid == 71);
    let gb = gm_pkt[goff..goff + glen];
    assert(gb[0] == 0x04);
    let gcnt, gn1, gok1 = codec::read_i32(gb, 1);
    assert(gok1 && gcnt == 1);
    let ngm, gn2, gok2 = codec::read_i32(gb, 1 + gn1 + 16);
    assert(gok2 && ngm == 3 && 1 + gn1 + 16 + gn2 == glen);

    var prem_pkt: u8[>..] = [];
    java_packets::encode_player_info_remove(prem_pkt, pmgr.players[pidx].uuid);
    let rpid, roff, rlen, rok = unwrap_java_frame(prem_pkt);
    assert(rok && rpid == 70 && rlen == 17);
    assert(prem_pkt[roff] == 1);

    // 2. Existing Bedrock PlayerList (0x3F / 63) Add & Remove
    assert(bedrock_packets::PK_PLAYER_LIST == B26_PK_PLAYER_LIST);
    var badd: u8[>..] = [];
    bedrock_packets::encode_player_list_add(badd, pmgr.players[pidx].uuid, pmgr.players[pidx].entity_id, "Alex");
    var badd_in: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(badd, badd_in));
    let ba_id, ba_off, ba_len, _, ba_ok = bedrock_packets::unwrap_game_batch_at(badd_in, 0);
    assert(ba_ok && ba_id == 0x3F && ba_len > 100);
    let bab = badd_in[ba_off..ba_off + ba_len];
    assert(bab[0] == 1 && bab[1] == 1 && bab[2] == 0); // entries=1, variant=1(Add), legacyAction=0(Add)

    var brem: u8[>..] = [];
    bedrock_packets::encode_player_list_remove(brem, pmgr.players[pidx].uuid);
    var brem_in: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(brem, brem_in));
    let br_id, br_off, br_len, _, br_ok = bedrock_packets::unwrap_game_batch_at(brem_in, 0);
    assert(br_ok && br_id == 0x3F && br_len == 19);
    let brb = brem_in[br_off..br_off + br_len];
    assert(brb[0] == 1 && brb[1] == 0 && brb[2] == 1); // entries=1, variant=0(Remove), legacyAction=1(Remove)

    // 3. Oracle Java 26.3 TabList (ID 125 / 0x7D): header(NBT) + footer(NBT)
    var tl_body: u8[>..] = [];
    write_nbt_tag_string(tl_body, "LivingWorld 26.3");
    write_nbt_tag_string(tl_body, "TPS: 20.0");
    var tl_pkt: u8[>..] = [];
    codec::frame_java_packet(tl_pkt, J26_CB_TAB_LIST, tl_body);
    let tpid, toff, tlen, tok = unwrap_java_frame(tl_pkt);
    assert(tok && tpid == 125);
    let tb = tl_pkt[toff..toff + tlen];
    let hdr, hn, hok = read_nbt_tag_string(tb, 0);
    let ftr, fn2, fok = read_nbt_tag_string(tb, hn);
    assert(hok && fok && hdr == "LivingWorld 26.3" && ftr == "TPS: 20.0" && hn + fn2 == tlen);

    // 4. Oracle Bedrock 26.66 SetHudPacket (ID 308 / 0x134): HudElement[] + HudVisibility(0=Hide, 1=Reset)
    var hud_body: u8[>..] = [];
    codec::write_u32(hud_body, 2); // 2 HUD elements
    codec::write_zigzag32(hud_body, 4); // Crosshair
    codec::write_zigzag32(hud_body, 6); // Health
    codec::write_zigzag32(hud_body, 0); // HudVisibility.Hide
    var hud_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(hud_batch, B26_PK_SET_HUD, hud_body);
    var hud_in: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(hud_batch, hud_in));
    let hp_id, hp_off, hp_len, _, hp_ok = bedrock_packets::unwrap_game_batch_at(hud_in, 0);
    assert(hp_ok && hp_id == 308);
    let hb = hud_in[hp_off..hp_off + hp_len];
    let hcnt, h1, hok1 = codec::read_i32(hb, 0);
    let he0, h2, hok2 = codec::read_zigzag32(hb, h1);
    let he1, h3, hok3 = codec::read_zigzag32(hb, h1 + h2);
    let hvis, h4, hok4 = codec::read_zigzag32(hb, h1 + h2 + h3);
    assert(hok1 && hok2 && hok3 && hok4 && hcnt == 2 && he0 == 4 && he1 == 6 && hvis == 0);
    assert(h1 + h2 + h3 + h4 == hp_len);
}

fn run_all() {
    test_world_border_oracle_wire_and_math();
    test_scoreboard_oracle_java_and_bedrock();
    test_bossbar_oracle_java_and_bedrock_parity();
    test_titles_existing_bedrock_and_oracle_java();
    test_tablist_player_info_and_hud_sync();
    print("[PASS] test_area12_ws7_hud_border");
}

fn main() {
    run_all();
}
