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

fn adv_mask_has(mask_lo: u64, mask_hi: u64, idx: i64) -> bool {
    if idx < 0 || idx >= 128 { return false; }
    if idx < 64 {
        return (mask_lo & ((1 as u64) << (idx as u64))) != 0;
    }
    return (mask_hi & ((1 as u64) << ((idx - 64) as u64))) != 0;
}

fn adv_write_nbt_string(body: u8[>..]&, s: const u8[:]) {
    body.push(nbt::TAG_STRING);
    binary::write_u16be(body, s.len as u16);
    body.append(s);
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
        codec::write_i32(body, 1); // criteria map size = 1
        codec::write_string(body, "done");
        body.push(1); // criterion achieved = true
        binary::write_i64be(body, now_ms);
    }
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): initial full sync on join.
// Matches MC 26.3 ClientboundUpdateAdvancementsPacket.PositionedAdvancement + DisplayInfo + ItemStackTemplate.
fn encode_update_advancements_initial(out: u8[>..]&, mask_lo: u64, mask_hi: u64, now_ms: i64) {
    var body: u8[>..] = [];
    body.push(1); // shouldReset = true
    codec::write_i32(body, command::ADV_COUNT as i32); // added PositionedAdvancement list
    for i in command::ADV_COUNT {
        let sp = command::advancement_spec_at(i);
        // AdvancementHolder: id + Advancement
        codec::write_string(body, sp.id);
        // Optional<Identifier> parent
        let is_root = sp.parent_id < 0 || sp.parent_id >= command::ADV_COUNT;
        if !is_root {
            body.push(1);
            codec::write_string(body, command::advancement_spec_at(sp.parent_id).id);
        } else {
            body.push(0);
        }
        // Optional<DisplayInfo> present (MC 26.3 DisplayInfo has NO x/y floats!)
        body.push(1);
        let title_str = if sp.title.len > 0 { sp.title } else { sp.id };
        let desc_str = if sp.description.len > 0 { sp.description } else { sp.tree };
        adv_write_nbt_string(body, title_str);
        adv_write_nbt_string(body, desc_str);
        adv_write_icon_template(body, sp.icon_item_id);
        codec::write_i32(body, sp.frame_type);
        let has_bg = is_root && sp.background.len > 0;
        var flags: i32 = 0;
        if has_bg { flags = flags | ADV_FLAG_HAS_BACKGROUND; }
        if sp.show_toast { flags = flags | ADV_FLAG_SHOW_TOAST; }
        if sp.hidden { flags = flags | ADV_FLAG_HIDDEN; }
        binary::write_i32be(body, flags);
        if has_bg {
            codec::write_string(body, sp.background);
        }
        // AdvancementRequirements: [[ "done" ]]
        codec::write_i32(body, 1);
        codec::write_i32(body, 1);
        codec::write_string(body, "done");
        // sendsTelemetryEvent = false
        body.push(0);
        // PositionedAdvancement trailing x, y floats (MC 26.3)
        binary::write_f32be(body, sp.x);
        binary::write_f32be(body, sp.y);
    }
    codec::write_i32(body, 0); // removed count = 0
    adv_write_progress_entries(body, mask_lo, mask_hi, now_ms);
    body.push(0); // showAdvancements = false (suppress login toast spam)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): incremental delta progress update.
fn encode_update_advancements_delta(
    out:        u8[>..]&,
    delta_lo:   u64,
    delta_hi:   u64,
    now_ms:     i64,
    show_toast: bool,
) {
    var body: u8[>..] = [];
    body.push(0); // shouldReset = false
    codec::write_i32(body, 0); // added count = 0
    codec::write_i32(body, 0); // removed count = 0
    adv_write_progress_entries(body, delta_lo, delta_hi, now_ms);
    body.push(if show_toast { 1 } else { 0 });
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, body);
}

// Clientbound UpdateAdvancements (Protocol 777 ID 133): incremental removal of revoked advancements.
fn encode_update_advancements_revoke(out: u8[>..]&, revoke_lo: u64, revoke_hi: u64) {
    var count: i32 = 0;
    for i in command::ADV_COUNT {
        if adv_mask_has(revoke_lo, revoke_hi, i) { count++; }
    }
    if count == 0 { return; }
    var body: u8[>..] = [];
    body.push(0); // shouldReset = false
    codec::write_i32(body, 0); // added count = 0
    codec::write_i32(body, count); // removed count
    for i in command::ADV_COUNT {
        if !adv_mask_has(revoke_lo, revoke_hi, i) { continue; }
        let sp = command::advancement_spec_at(i);
        codec::write_string(body, sp.id);
    }
    codec::write_i32(body, 0); // progress count = 0
    body.push(0); // showAdvancements = false (revokes never show toasts)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, body);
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
    var body: u8[>..] = [];
    body.push(0); // shouldReset = false
    if granted {
        codec::write_i32(body, 1); // added count = 1
        codec::write_string(body, adv_id);
        body.push(0); // has_parent = false
        body.push(0); // has_display = false
        // AdvancementRequirements: [[ "done" ]]
        codec::write_i32(body, 1);
        codec::write_i32(body, 1);
        codec::write_string(body, "done");
        body.push(0); // sendsTelemetryEvent = false
        // PositionedAdvancement trailing x, y floats (MC 26.3)
        binary::write_f32be(body, 0.0);
        binary::write_f32be(body, 0.0);
        codec::write_i32(body, 0); // removed count = 0
        codec::write_i32(body, 1); // progress count = 1
        codec::write_string(body, adv_id);
        codec::write_i32(body, 1); // criteria map size = 1
        codec::write_string(body, "done");
        body.push(1); // criterion achieved = true
        binary::write_i64be(body, now_ms);
    } else {
        codec::write_i32(body, 0); // added count = 0
        codec::write_i32(body, 1); // removed count = 1
        codec::write_string(body, adv_id);
        codec::write_i32(body, 0); // progress count = 0
    }
    body.push(0); // showAdvancements = false (recipe advancements never show toasts)
    codec::frame_java_packet(out, CB_PLAY_UPDATE_ADVANCEMENTS, body);
}

// Clientbound SelectAdvancementsTab (Protocol 777 ID 87): Optional<Identifier> tab_id.
fn encode_select_advancements_tab(out: u8[>..]&, tab_id: const u8[:]) {
    var body: u8[>..] = [];
    if tab_id.len > 0 {
        body.push(1);
        codec::write_string(body, tab_id);
    } else {
        body.push(0);
    }
    codec::frame_java_packet(out, CB_PLAY_SELECT_ADVANCEMENTS_TAB, body);
}

// Serverbound SeenAdvancements (Protocol 777 ID 51):
// action: VarInt (0 = OPENED_TAB + tab: Identifier, 1 = CLOSED_SCREEN).
fn decode_seen_advancements(payload: const u8[:], out_tab: u8[>..]&) -> i32, bool {
    out_tab.clear();
    let action, n1, ok1 = codec::read_i32(payload, 0);
    if !ok1 || action < 0 || action > 1 { return 0, false; }
    if action == 0 {
        let tab, _, ok2 = codec::read_string(payload, n1, 256);
        if !ok2 { return 0, false; }
        out_tab.append(tab);
    }
    return action, true;
}
