// Java Edition Protocol 777 container, screen, and player inventory encoders.
namespace java_packets;

import std;
import binary;
import gameplay.item;
import entity.player;
import protocol.codec;
import protocol.java_packets.constants;

fn encode_set_container_slot(out: u8[>..]&, window_id: i32, state_id: i32, slot: i16, item_id: i32, count: i32) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    codec::write_i32(body, state_id);
    binary::write_i16be(body, slot);
    if item_id <= 0 || count <= 0 {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, count);
        codec::write_i32(body, item_id);
        codec::write_i32(body, 0); // added components
        codec::write_i32(body, 0); // removed components
    }
    codec::frame_java_packet(out, CB_PLAY_SET_SLOT, body);
}

// Clientbound ContainerSetData (Protocol 777 ID 19): window_id (VarInt), property (i16be), value (i16be)
fn encode_set_container_data(out: u8[>..]&, window_id: i32, property: i16, value: i16) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    binary::write_i16be(body, property);
    binary::write_i16be(body, value);
    codec::frame_java_packet(out, CB_PLAY_SET_DATA, body);
}

// Clientbound OpenScreen (Protocol 777 ID 60): window_id (VarInt), window_type (VarInt), title (Network NBT TAG_STRING)
fn encode_open_screen(out: u8[>..]&, window_id: i32, window_type: i32, title: const u8[:]) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    codec::write_i32(body, window_type);
    body.push(nbt::TAG_STRING);
    binary::write_u16be(body, title.len as u16);
    body.append(title);
    codec::frame_java_packet(out, CB_PLAY_OPEN_SCREEN, body);
}

// Decode Serverbound ContainerClick header: window_id (VarInt), state_id (VarInt), slot (i16be), button (i8), mode (VarInt)

fn write_slot_stack(body: u8[>..]&, st: item::ItemStack) {
    if item::is_empty(st) {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, st.count);
        codec::write_i32(body, st.item_id);
        codec::write_i32(body, 0); // components_to_add
        codec::write_i32(body, 0); // components_to_remove
    }
}

// Clientbound SetCursorItem (Protocol 777 ID 98): ItemStack (Slot format).
// Replaces legacy ContainerSetSlot(window_id=-1, slot=-1) removed in Java 1.21.2+.
fn encode_set_cursor_item(out: u8[>..]&, st: item::ItemStack) {
    var body: u8[>..] = [];
    write_slot_stack(body, st);
    codec::frame_java_packet(out, CB_PLAY_SET_CURSOR_ITEM, body);
}

// Full 46-slot player inventory ContainerSetContent (ID 18)
fn encode_set_container_content_player(out: u8[>..]&, state_id: i32, p: player::Player&, carried: item::ItemStack) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // window 0 = player inventory
    codec::write_i32(body, state_id);
    codec::write_i32(body, 46);
    // 0..4: crafting output + 2x2 grid (empty)
    for _ in 5 { write_slot_stack(body, item::empty_stack()); }
    // 5..8: armor (Java 5=helmet[39], 6=chestplate[38], 7=leggings[37], 8=boots[36])
    for i in 4 { write_slot_stack(body, p.inventory[39 - i]); }
    // 9..35: main inventory (inventory[9..35])
    for i in 27 { write_slot_stack(body, p.inventory[9 + i]); }
    // 36..44: hotbar (inventory[0..8])
    for i in 9 { write_slot_stack(body, p.inventory[i]); }
    // 45: offhand (inventory[40])
    write_slot_stack(body, p.inventory[40]);
    // carried item
    write_slot_stack(body, carried);
    codec::frame_java_packet(out, CB_PLAY_SET_CONTENT, body);
}

// Basic Brigadier Commands tree (ID 16) with root + core server commands
