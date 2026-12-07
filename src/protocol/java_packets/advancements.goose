// Java Edition 26.3 (Protocol 777) Advancement wire packet encoders & decoder:
//   - CB_PLAY_UPDATE_ADVANCEMENTS (133): PositionedAdvancement + ItemStackTemplate (exact MC 26.3 layout)
//   - CB_PLAY_SELECT_ADVANCEMENTS_TAB (87): optional tab identifier selection
//   - SB_PLAY_SEEN_ADVANCEMENTS (51): client tab-open / close notification decoder
namespace java_packets;

import std;
import binary;
import command.state.advancement;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;

// Module-level reusable scratch buffer for Java advancement packet body encoding.
var g_jadv_body: u8[>..] = [];

fn adv_mask_has(mask_lo: u64, mask_hi: u64, idx: i64) -> bool {
    if idx < 0 || idx >= 128 { return false; }
    if idx < 64 {
        return (mask_lo & ((1 as u64) << (idx as u64))) != 0;
    }
    return (mask_hi & ((1 as u64) << ((idx - 64) as u64))) != 0;
}

fn adv_write_nbt_string(body: u8[>..]&, s: const u8[:]) {
    let n = if s.len > 65535 { 65535 } else { s.len };
    body.push(nbt::TAG_STRING);
    binary::write_u16be(body, n as u16);
    body.append(s[0..n]);
}

// Java 26.3 ItemStackTemplate.STREAM_CODEC:
//   1) Item.STREAM_CODEC (VarInt item ID, must be non-air > 0)
//   2) ByteBufCodecs.VAR_INT (count, must be > 0)
//   3) DataComponentPatch.STREAM_CODEC (VarInt added=0, VarInt removed=0)
fn adv_write_icon_template(body: u8[>..]&, icon_item_id: u16) {
    var iid: i32 = icon_item_id;
    if iid <= 0 { iid = 1; }
    codec::write_i32(body, iid);
    codec::write_i32(body, 1);
    codec::write_i32(body, 0); // added components
    codec::write_i32(body, 0); // removed components
}

fn adv_write_requirements(body: u8[>..]&, adv_idx: i64) {
    let cnt = command::adv_criterion_count(adv_idx);
    if cnt <= 0 {
        codec::write_i32(body, 1);
        codec::write_i32(body, 1);
        codec::write_string(body, "completed");
        return;
    }
    if command::adv_requires_all_criteria(adv_idx) {
        // AND of all criteria: [[c0], [c1], ...]
        codec::write_i32(body, cnt);
        for ci in cnt {
            codec::write_i32(body, 1);
            codec::write_string(body, command::adv_criterion_name(adv_idx, ci));
        }
    } else {
        // OR of any criterion: [[c0, c1, ...]]
        codec::write_i32(body, 1);
        codec::write_i32(body, cnt);
        for ci in cnt {
            codec::write_string(body, command::adv_criterion_name(adv_idx, ci));
        }
    }
}

fn adv_write_progress_entries(body: u8[>..]&, mask_lo: u64, mask_hi: u64, now_ms: i64) {
    var count: i32 = 0;
    for i in command::ADV_COUNT {
        if adv_mask_has(mask_lo, mask_hi, i) { count++; }
    }
    codec::write_i32(body, count);
    for i in command::ADV_COUNT {
        if !adv_mask_has(mask_lo, mask_hi, i) { continue; }
        let sp = command::advancement_spec_at(i);
        codec::write_string(body, sp.id);
        let cnt = command::adv_criterion_count(i);
        codec::write_i32(body, cnt); // criteria map size = all canonical criteria
        for ci in cnt {
            codec::write_string(body, command::adv_criterion_name(i, ci));
            body.push(1); // criterion achieved = true
            binary::write_i64be(body, now_ms);
        }
    }
}

fn adv_write_player_progress_entries(
    body:     u8[>..]&,
    store:    command::AdvancementStore&,
    username: const u8[:],
    mask_lo:  u64,
    mask_hi:  u64,
    now_ms:   i64,
) {
    let part_lo, part_hi = command::adv_partial_progress_masks(store, username);
    let eff_lo = mask_lo | part_lo;
    let eff_hi = mask_hi | part_hi;
    var count: i32 = 0;
    for i in command::ADV_COUNT {
        if adv_mask_has(eff_lo, eff_hi, i) { count++; }
    }
    codec::write_i32(body, count);
    for i in command::ADV_COUNT {
        if !adv_mask_has(eff_lo, eff_hi, i) { continue; }
        let sp = command::advancement_spec_at(i);
        codec::write_string(body, sp.id);
        let cnt = command::adv_criterion_count(i);
        let crit_mask = command::adv_criterion_bitmask(store, username, i);
        let in_mask = adv_mask_has(mask_lo, mask_hi, i);
        var granted: i32 = 0;
        for ci in cnt {
            let has_bit = ci >= 0 && ci < 32 && (crit_mask & ((1 as u32) << (ci as u32))) != 0;
            if has_bit || (in_mask && crit_mask == 0) {
                granted++;
            }
        }
        codec::write_i32(body, granted);
        for ci in cnt {
            let has_bit = ci >= 0 && ci < 32 && (crit_mask & ((1 as u32) << (ci as u32))) != 0;
            if has_bit || (in_mask && crit_mask == 0) {
                codec::write_string(body, command::adv_criterion_name(i, ci));
                body.push(1); // criterion achieved = true
                binary::write_i64be(body, now_ms);
            }
        }
    }
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): initial full sync on join.
// Matches MC 26.3 ClientboundUpdateAdvancementsPacket.PositionedAdvancement + DisplayInfo + ItemStackTemplate.
fn encode_update_advancements_initial(out: u8[>..]&, mask_lo: u64, mask_hi: u64, now_ms: i64) {
    g_jadv_body.clear();
    g_jadv_body.push(1); // shouldReset = true
    codec::write_i32(g_jadv_body, command::ADV_COUNT as i32); // added PositionedAdvancement list
    for i in command::ADV_COUNT {
        let sp = command::advancement_spec_at(i);
        // AdvancementHolder: id + Advancement
        codec::write_string(g_jadv_body, sp.id);
        // Optional<Identifier> parent
        let is_root = sp.parent_id < 0 || sp.parent_id >= command::ADV_COUNT;
        if !is_root {
            g_jadv_body.push(1);
            codec::write_string(g_jadv_body, command::advancement_spec_at(sp.parent_id).id);
        } else {
            g_jadv_body.push(0);
        }
        // Optional<DisplayInfo> present (MC 26.3 DisplayInfo has NO x/y floats!)
        g_jadv_body.push(1);
        let title_str = if sp.title.len > 0 { sp.title } else { sp.id };
        let desc_str = if sp.description.len > 0 { sp.description } else { sp.tree };
        adv_write_nbt_string(g_jadv_body, title_str);
        adv_write_nbt_string(g_jadv_body, desc_str);
        adv_write_icon_template(g_jadv_body, sp.icon_item_id);
        codec::write_i32(g_jadv_body, sp.frame_type);
        let has_bg = is_root && sp.background.len > 0;
        var flags: i32 = 0;
        if has_bg { flags = flags | ADV_FLAG_HAS_BACKGROUND; }
        if sp.show_toast { flags = flags | ADV_FLAG_SHOW_TOAST; }
        if sp.hidden { flags = flags | ADV_FLAG_HIDDEN; }
        binary::write_i32be(g_jadv_body, flags);
        if has_bg {
            codec::write_string(g_jadv_body, sp.background);
        }
        // AdvancementRequirements: canonical Java 26.3 CNF criteria list
        adv_write_requirements(g_jadv_body, i);
        // sendsTelemetryEvent = false
        g_jadv_body.push(0);
        // PositionedAdvancement trailing x, y floats (MC 26.3)
        binary::write_f32be(g_jadv_body, sp.x);
        binary::write_f32be(g_jadv_body, sp.y);
    }
    codec::write_i32(g_jadv_body, 0); // removed count = 0
    adv_write_progress_entries(g_jadv_body, mask_lo, mask_hi, now_ms);
    g_jadv_body.push(0); // showAdvancements = false (suppress login toast spam)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): incremental delta progress update.
fn encode_update_advancements_delta(
    out:        u8[>..]&,
    delta_lo:   u64,
    delta_hi:   u64,
    now_ms:     i64,
    show_toast: bool,
) {
    g_jadv_body.clear();
    g_jadv_body.push(0); // shouldReset = false
    codec::write_i32(g_jadv_body, 0); // added count = 0
    codec::write_i32(g_jadv_body, 0); // removed count = 0
    adv_write_progress_entries(g_jadv_body, delta_lo, delta_hi, now_ms);
    g_jadv_body.push(if show_toast { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): incremental progress reset for revoked advancements.
// Sends updated (empty) criterion progress maps instead of `removed` IDs so advancement tree nodes
// remain visible in the client UI (vanilla Java 26.3 parity).
fn encode_update_advancements_revoke(out: u8[>..]&, revoke_lo: u64, revoke_hi: u64) {
    var count: i32 = 0;
    for i in command::ADV_COUNT {
        if adv_mask_has(revoke_lo, revoke_hi, i) { count++; }
    }
    if count == 0 { return; }
    g_jadv_body.clear();
    g_jadv_body.push(0); // shouldReset = false
    codec::write_i32(g_jadv_body, 0); // added count = 0
    codec::write_i32(g_jadv_body, 0); // removed count = 0 (never delete advancement tree nodes on revoke)
    codec::write_i32(g_jadv_body, count); // progress count = revoked advancements
    for i in command::ADV_COUNT {
        if !adv_mask_has(revoke_lo, revoke_hi, i) { continue; }
        let sp = command::advancement_spec_at(i);
        codec::write_string(g_jadv_body, sp.id);
        codec::write_i32(g_jadv_body, 0); // empty criteria progress map -> all criteria unachieved
    }
    g_jadv_body.push(0); // showAdvancements = false (revokes never show toasts)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): player-aware revoke packet sending remaining
// partial criterion progress (or empty progress map when fully revoked) without deleting tree nodes.
fn encode_update_advancements_revoke_for_player(
    out:       u8[>..]&,
    store:     command::AdvancementStore&,
    username:  const u8[:],
    revoke_lo: u64,
    revoke_hi: u64,
    now_ms:    i64,
) {
    var count: i32 = 0;
    for i in command::ADV_COUNT {
        if adv_mask_has(revoke_lo, revoke_hi, i) { count++; }
    }
    if count == 0 { return; }
    g_jadv_body.clear();
    g_jadv_body.push(0); // shouldReset = false
    codec::write_i32(g_jadv_body, 0); // added count = 0
    codec::write_i32(g_jadv_body, 0); // removed count = 0 (never delete advancement tree nodes on revoke)
    codec::write_i32(g_jadv_body, count); // progress count = revoked advancements
    for i in command::ADV_COUNT {
        if !adv_mask_has(revoke_lo, revoke_hi, i) { continue; }
        let sp = command::advancement_spec_at(i);
        codec::write_string(g_jadv_body, sp.id);
        let cnt = command::adv_criterion_count(i);
        let crit_mask = command::adv_criterion_bitmask(store, username, i);
        var granted: i32 = 0;
        for ci in cnt {
            if ci >= 0 && ci < 32 && (crit_mask & ((1 as u32) << (ci as u32))) != 0 {
                granted++;
            }
        }
        codec::write_i32(g_jadv_body, granted);
        for ci in cnt {
            if ci >= 0 && ci < 32 && (crit_mask & ((1 as u32) << (ci as u32))) != 0 {
                codec::write_string(g_jadv_body, command::adv_criterion_name(i, ci));
                g_jadv_body.push(1); // criterion achieved = true
                binary::write_i64be(g_jadv_body, now_ms);
            }
        }
    }
    g_jadv_body.push(0); // showAdvancements = false (revokes never show toasts)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): player-aware delta packet including partial
// multi-criterion progress (e.g. 1/4..3/4 nether/netherite_armor).
fn encode_update_advancements_delta_for_player(
    out:        u8[>..]&,
    store:      command::AdvancementStore&,
    username:   const u8[:],
    delta_lo:   u64,
    delta_hi:   u64,
    now_ms:     i64,
    show_toast: bool,
) {
    g_jadv_body.clear();
    g_jadv_body.push(0); // shouldReset = false
    codec::write_i32(g_jadv_body, 0); // added count = 0
    codec::write_i32(g_jadv_body, 0); // removed count = 0
    adv_write_player_progress_entries(g_jadv_body, store, username, delta_lo, delta_hi, now_ms);
    g_jadv_body.push(if show_toast { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): minimal entry for a recipe advancement
// (`minecraft:recipes/*`) with no DisplayInfo and showAdvancements=false (suppresses toasts).
fn encode_update_advancements_recipe(
    out:     u8[>..]&,
    adv_id:  const u8[:],
    granted: bool,
    now_ms:  i64,
) {
    if adv_id.len == 0 { return; }
    g_jadv_body.clear();
    g_jadv_body.push(0); // shouldReset = false
    if granted {
        codec::write_i32(g_jadv_body, 1); // added count = 1
        codec::write_string(g_jadv_body, adv_id);
        g_jadv_body.push(0); // has_parent = false
        g_jadv_body.push(0); // has_display = false
        // AdvancementRequirements: [[ "done" ]]
        codec::write_i32(g_jadv_body, 1);
        codec::write_i32(g_jadv_body, 1);
        codec::write_string(g_jadv_body, "done");
        g_jadv_body.push(0); // sendsTelemetryEvent = false
        // PositionedAdvancement trailing x, y floats (MC 26.3)
        binary::write_f32be(g_jadv_body, 0.0);
        binary::write_f32be(g_jadv_body, 0.0);
        codec::write_i32(g_jadv_body, 0); // removed count = 0
        codec::write_i32(g_jadv_body, 1); // progress count = 1
        codec::write_string(g_jadv_body, adv_id);
        codec::write_i32(g_jadv_body, 1); // criteria map size = 1
        codec::write_string(g_jadv_body, "done");
        g_jadv_body.push(1); // criterion achieved = true
        binary::write_i64be(g_jadv_body, now_ms);
    } else {
        codec::write_i32(g_jadv_body, 0); // added count = 0
        codec::write_i32(g_jadv_body, 1); // removed count = 1
        codec::write_string(g_jadv_body, adv_id);
        codec::write_i32(g_jadv_body, 0); // progress count = 0
    }
    g_jadv_body.push(0); // showAdvancements = false (recipe advancements never show toasts)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, g_jadv_body);
}

// Clientbound SelectAdvancementsTab (Protocol 777 ID 87): Optional<Identifier> tab_id.
fn encode_select_advancements_tab(out: u8[>..]&, tab_id: const u8[:]) {
    g_jadv_body.clear();
    if tab_id.len > 0 {
        g_jadv_body.push(1);
        codec::write_string(g_jadv_body, tab_id);
    } else {
        g_jadv_body.push(0);
    }
    codec::frame_java_packet(out, CB_PLAY_SELECT_ADVANCEMENTS_TAB, g_jadv_body);
}

// Serverbound SeenAdvancements (Protocol 777 ID 51):
// action: VarInt (0 = OPENED_TAB + tab: Identifier, 1 = CLOSED_SCREEN).
fn decode_seen_advancements(payload: const u8[:], out_tab: u8[>..]&) -> i32, bool {
    out_tab.clear();
    let action, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 || action < 0 || action > 1 { return 0, false; }
    if action == 0 {
        let tab, n2, ok2 = codec::read_string(payload, n1, 256);
        if !ok2 || n1 + n2 != payload.len { return 0, false; }
        out_tab.append(tab);
    } else if n1 != payload.len {
        return 0, false;
    }
    return action, true;
}
