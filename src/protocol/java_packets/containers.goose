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

// Java 26.3 (Protocol 777) minecraft:data_component_type protocol_id for minecraft:damage.
const DATA_COMP_DAMAGE_ID: i32 = 3;

fn encode_set_container_slot_stack(out: u8[>..]&, window_id: i32, state_id: i32, slot: i16, st: item::ItemStack) {
    var body: u8[>..] = [];
    codec::write_i32(body, window_id);
    codec::write_i32(body, state_id);
    binary::write_i16be(body, slot);
    write_slot_stack(body, st);
    codec::frame_java_packet(out, CB_PLAY_SET_SLOT, body);
}

fn write_slot_stack(body: u8[>..]&, st: item::ItemStack) {
    if item::is_empty(st) {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, st.count);
        codec::write_i32(body, st.item_id);
        if st.durability > 0 {
            codec::write_i32(body, 1); // components_to_add
            codec::write_i32(body, 0); // components_to_remove
            codec::write_i32(body, DATA_COMP_DAMAGE_ID);
            codec::write_i32(body, st.durability);
        } else {
            codec::write_i32(body, 0); // components_to_add
            codec::write_i32(body, 0); // components_to_remove
        }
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

// Java 26.3 (Protocol 777) Recipe Book & UpdateRecipes packet IDs
const CB_PLAY_RECIPE_BOOK_ADD:      i32 = 0x4B; // 75
const CB_PLAY_RECIPE_BOOK_SETTINGS: i32 = 0x4D; // 77
const CB_PLAY_UPDATE_RECIPES:       i32 = 0x88; // 136

// RecipeBookCategory registry IDs (minecraft:recipe_book_category)
const JAVA_RBC_BUILDING_BLOCKS: i32 = 0;
const JAVA_RBC_REDSTONE:        i32 = 1;
const JAVA_RBC_EQUIPMENT:       i32 = 2;
const JAVA_RBC_MISC:            i32 = 3;

var g_java_recipe_book_inited: bool    = false;
var g_java_recipe_book_pkt:    u8[>..] = [];

// Clientbound UpdateRecipes (Protocol 777 ID 0x88): property sets + stonecutter recipes
fn encode_update_recipes(out: u8[>..]&) {
    var body: u8[>..] = [];
    codec::write_i32(body, 0); // property sets count
    codec::write_i32(body, 0); // stonecutter recipes count
    codec::frame_java_packet(out, CB_PLAY_UPDATE_RECIPES, body);
}

// Clientbound RecipeBookSettings (Protocol 777 ID 0x4D): 4 book categories x (open, filtering)
fn encode_recipe_book_settings(out: u8[>..]&, crafting_open: bool, crafting_filter: bool) {
    var body: u8[>..] = [];
    body.push(if crafting_open { 1 } else { 0 });
    body.push(if crafting_filter { 1 } else { 0 });
    body.push(0); // smelting open
    body.push(0); // smelting filtering
    body.push(0); // blast furnace open
    body.push(0); // blast furnace filtering
    body.push(0); // smoker open
    body.push(0); // smoker filtering
    codec::frame_java_packet(out, CB_PLAY_RECIPE_BOOK_SETTINGS, body);
}

fn java_collect_plank_ids(ids: i32[>..]&) {
    let wood_types: const u8[:][8] = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"];
    for wt in wood_types {
        var nm: u8[>..] = [];
        format(nm, "minecraft:", wt, "_planks");
        let id = item::id_by_name(nm);
        if id != 0 {
            ids.push(id);
        }
    }
}

const JAVA_SLOT_DISPLAY_EMPTY:     i32 = 0;
const JAVA_SLOT_DISPLAY_ITEM:      i32 = 4;
const JAVA_SLOT_DISPLAY_COMPOSITE: i32 = 10;

fn write_java_slot_display(out: u8[>..]&, name: const u8[:]) {
    if name.len == 0 {
        codec::write_i32(out, JAVA_SLOT_DISPLAY_EMPTY); // SlotDisplay::Empty
        return;
    }
    if name == "#minecraft:planks" {
        var pids: i32[>..] = [];
        java_collect_plank_ids(pids);
        codec::write_i32(out, JAVA_SLOT_DISPLAY_COMPOSITE); // SlotDisplay::Composite (proto 777 ID 10)
        codec::write_i32(out, pids.len as i32);
        for id in pids {
            codec::write_i32(out, JAVA_SLOT_DISPLAY_ITEM); // SlotDisplay::Item (proto 777 ID 4)
            codec::write_i32(out, id);
        }
        return;
    }
    let id = item::id_by_name(name);
    if id == 0 {
        codec::write_i32(out, JAVA_SLOT_DISPLAY_EMPTY); // SlotDisplay::Empty
        return;
    }
    codec::write_i32(out, JAVA_SLOT_DISPLAY_ITEM); // SlotDisplay::Item (proto 777 ID 4)
    codec::write_i32(out, id);
}

fn write_java_ingredient(out: u8[>..]&, name: const u8[:]) {
    if name == "#minecraft:planks" {
        var pids: i32[>..] = [];
        java_collect_plank_ids(pids);
        codec::write_i32(out, (pids.len + 1) as i32); // inline HolderSet<Item>
        for id in pids {
            codec::write_i32(out, id);
        }
        return;
    }
    let id = item::id_by_name(name);
    codec::write_i32(out, 2); // inline HolderSet<Item> of length 1
    codec::write_i32(out, id);
}

fn emit_java_shaped(
    buf:      u8[>..]&,
    cnt:      i32&,
    next_id:  i32&,
    cat:      i32,
    w:        i32,
    h:        i32,
    inputs:   const u8[:][:],
    out_name: const u8[:],
) {
    let out_id = item::id_by_name(out_name);
    let ct_id = item::id_by_name("minecraft:crafting_table");
    if out_id == 0 || ct_id == 0 { return; }
    var req_cnt: i32 = 0;
    for i in (w * h) {
        if inputs[i].len > 0 {
            if inputs[i] != "#minecraft:planks" && item::id_by_name(inputs[i]) == 0 { return; }
            req_cnt++;
        }
    }
    if req_cnt == 0 { return; }
    let nid = next_id;
    next_id++;
    cnt++;

    // RecipeDisplayEntry
    codec::write_i32(buf, nid);          // RecipeDisplayId
    codec::write_i32(buf, 1);            // RecipeDisplay::CraftingShaped
    codec::write_i32(buf, w);            // width
    codec::write_i32(buf, h);            // height
    codec::write_i32(buf, w * h);        // ingredients SlotDisplay list
    for i in (w * h) {
        write_java_slot_display(buf, inputs[i]);
    }
    codec::write_i32(buf, JAVA_SLOT_DISPLAY_ITEM); // result: SlotDisplay::Item (proto 777 ID 4)
    codec::write_i32(buf, out_id);
    codec::write_i32(buf, JAVA_SLOT_DISPLAY_ITEM); // crafting_station: SlotDisplay::Item (proto 777 ID 4)
    codec::write_i32(buf, ct_id);
    codec::write_i32(buf, 0);            // group: OptionalInt absent
    codec::write_i32(buf, cat);          // RecipeBookCategory
    buf.push(1);                         // crafting_requirements present = true
    codec::write_i32(buf, req_cnt);
    for i in (w * h) {
        if inputs[i].len > 0 {
            write_java_ingredient(buf, inputs[i]);
        }
    }
    buf.push(0);                         // flags: no toast/highlight on initial join
}

fn emit_java_shapeless1(
    buf:      u8[>..]&,
    cnt:      i32&,
    next_id:  i32&,
    cat:      i32,
    in_name:  const u8[:],
    out_name: const u8[:],
) {
    let in_id = item::id_by_name(in_name);
    let out_id = item::id_by_name(out_name);
    let ct_id = item::id_by_name("minecraft:crafting_table");
    if in_id == 0 || out_id == 0 || ct_id == 0 { return; }
    let nid = next_id;
    next_id++;
    cnt++;

    // RecipeDisplayEntry
    codec::write_i32(buf, nid);          // RecipeDisplayId
    codec::write_i32(buf, 0);            // RecipeDisplay::CraftingShapeless
    codec::write_i32(buf, 1);            // ingredients count
    write_java_slot_display(buf, in_name);
    codec::write_i32(buf, JAVA_SLOT_DISPLAY_ITEM); // result: SlotDisplay::Item (proto 777 ID 4)
    codec::write_i32(buf, out_id);
    codec::write_i32(buf, JAVA_SLOT_DISPLAY_ITEM); // crafting_station: SlotDisplay::Item (proto 777 ID 4)
    codec::write_i32(buf, ct_id);
    codec::write_i32(buf, 0);            // group: OptionalInt absent
    codec::write_i32(buf, cat);          // RecipeBookCategory
    buf.push(1);                         // crafting_requirements present = true
    codec::write_i32(buf, 1);
    write_java_ingredient(buf, in_name);
    buf.push(0);                         // flags: no toast/highlight on initial join
}

fn emit_java_tool_set(buf: u8[>..]&, cnt: i32&, next_id: i32&, mat: const u8[:], prefix: const u8[:]) {
    let s: const u8[:] = "minecraft:stick";
    let e: const u8[:] = "";
    var nm: u8[>..] = [];
    format(nm, "minecraft:", prefix, "_pickaxe");
    let pick_in: const u8[:][9] = [mat, mat, mat, e, s, e, e, s, e];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, pick_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_axe");
    let axe_in: const u8[:][6] = [mat, mat, mat, s, e, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 3, axe_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_shovel");
    let shov_in: const u8[:][3] = [mat, s, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 1, 3, shov_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_sword");
    let sw_in: const u8[:][3] = [mat, mat, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 1, 3, sw_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_hoe");
    let hoe_in: const u8[:][6] = [mat, mat, e, s, e, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 3, hoe_in, nm);
}

fn emit_java_armor_set(buf: u8[>..]&, cnt: i32&, next_id: i32&, mat: const u8[:], prefix: const u8[:]) {
    let e: const u8[:] = "";
    var nm: u8[>..] = [];
    format(nm, "minecraft:", prefix, "_helmet");
    let h_in: const u8[:][6] = [mat, mat, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 2, h_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_chestplate");
    let c_in: const u8[:][9] = [mat, e, mat, mat, mat, mat, mat, mat, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, c_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_leggings");
    let l_in: const u8[:][9] = [mat, mat, mat, mat, e, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, l_in, nm);
    nm.clear(); format(nm, "minecraft:", prefix, "_boots");
    let b_in: const u8[:][6] = [mat, e, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 2, b_in, nm);
}

fn ensure_java_recipe_book() {
    if g_java_recipe_book_inited { return; }
    g_java_recipe_book_inited = true;
    g_java_recipe_book_pkt.clear();

    var entries: u8[>..] = [];
    var cnt:     i32     = 0;
    var next_id: i32     = 0;

    let pl: const u8[:] = "#minecraft:planks";
    let st: const u8[:] = "minecraft:stick";
    let co: const u8[:] = "minecraft:cobblestone";
    let cu: const u8[:] = "minecraft:copper_ingot";
    let fe: const u8[:] = "minecraft:iron_ingot";
    let au: const u8[:] = "minecraft:gold_ingot";
    let di: const u8[:] = "minecraft:diamond";
    let e:  const u8[:] = "";

    // Core survival shaped recipes
    let stick_in: const u8[:][2] = [pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, stick_in, "minecraft:stick");
    let ct_in: const u8[:][4] = [pl, pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 2, 2, ct_in, "minecraft:crafting_table");
    let torch_in: const u8[:][2] = ["minecraft:coal", st];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, torch_in, "minecraft:torch");
    let torch2_in: const u8[:][2] = ["minecraft:charcoal", st];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, torch2_in, "minecraft:torch");
    let chest_in: const u8[:][9] = [pl, pl, pl, pl, e, pl, pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, chest_in, "minecraft:chest");
    let furn_in: const u8[:][9] = [co, co, co, co, e, co, co, co, co];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, furn_in, "minecraft:furnace");
    let door_in: const u8[:][6] = [pl, pl, pl, pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_REDSTONE, 2, 3, door_in, "minecraft:oak_door");
    let slab_in: const u8[:][3] = [pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 3, 1, slab_in, "minecraft:oak_slab");
    let fence_in: const u8[:][6] = [pl, st, pl, pl, st, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, fence_in, "minecraft:oak_fence");
    let boat_in: const u8[:][6] = [pl, e, pl, pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, boat_in, "minecraft:oak_boat");
    let bucket_in: const u8[:][6] = [fe, e, fe, e, fe, e];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bucket_in, "minecraft:bucket");
    let shears_in: const u8[:][4] = [e, fe, fe, e];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 2, shears_in, "minecraft:shears");
    let bread_in: const u8[:][3] = ["minecraft:wheat", "minecraft:wheat", "minecraft:wheat"];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 1, bread_in, "minecraft:bread");
    let bed_in: const u8[:][6] = ["minecraft:white_wool", "minecraft:white_wool", "minecraft:white_wool", pl, pl, pl];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bed_in, "minecraft:white_bed");
    let ladder_in: const u8[:][9] = [st, e, st, st, st, st, st, e, st];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, ladder_in, "minecraft:ladder");
    let bowl_in: const u8[:][6] = [pl, e, pl, e, pl, e];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bowl_in, "minecraft:bowl");
    let paper_in: const u8[:][3] = ["minecraft:sugar_cane", "minecraft:sugar_cane", "minecraft:sugar_cane"];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 1, paper_in, "minecraft:paper");
    let sand_in: const u8[:][4] = ["minecraft:sand", "minecraft:sand", "minecraft:sand", "minecraft:sand"];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 2, 2, sand_in, "minecraft:sandstone");
    let sb_in: const u8[:][4] = ["minecraft:stone", "minecraft:stone", "minecraft:stone", "minecraft:stone"];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 2, 2, sb_in, "minecraft:stone_bricks");

    // Tool & armor sets
    emit_java_tool_set(entries, cnt, next_id, pl, "wooden");
    emit_java_tool_set(entries, cnt, next_id, co, "stone");
    emit_java_tool_set(entries, cnt, next_id, cu, "copper");
    emit_java_tool_set(entries, cnt, next_id, fe, "iron");
    emit_java_tool_set(entries, cnt, next_id, au, "golden");
    emit_java_tool_set(entries, cnt, next_id, di, "diamond");
    emit_java_armor_set(entries, cnt, next_id, "minecraft:leather", "leather");
    emit_java_armor_set(entries, cnt, next_id, cu, "copper");
    emit_java_armor_set(entries, cnt, next_id, fe, "iron");
    emit_java_armor_set(entries, cnt, next_id, au, "golden");
    emit_java_armor_set(entries, cnt, next_id, di, "diamond");
    let cu_nug:    const u8[:]    = "minecraft:copper_nugget";
    let cu_nug_in: const u8[:][9] = [cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug];
    emit_java_shaped(entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, cu_nug_in, cu);
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_MISC, cu, cu_nug);

    // Shapeless log -> planks & basic 1-item recipes
    let wood_types: const u8[:][8] = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"];
    for wt in wood_types {
        var log_nm: u8[>..] = [];
        var plk_nm: u8[>..] = [];
        format(log_nm, "minecraft:", wt, "_log");
        format(plk_nm, "minecraft:", wt, "_planks");
        emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, log_nm, plk_nm);
    }
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:bone", "minecraft:bone_meal");
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:sugar_cane", "minecraft:sugar");
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:blaze_rod", "minecraft:blaze_powder");
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_REDSTONE, "minecraft:oak_planks", "minecraft:oak_button");
    emit_java_shapeless1(entries, cnt, next_id, JAVA_RBC_REDSTONE, "minecraft:stone", "minecraft:stone_button");

    var body: u8[>..] = [];
    codec::write_i32(body, cnt);
    body.append(entries);
    body.push(1); // replace = true
    codec::frame_java_packet(g_java_recipe_book_pkt, CB_PLAY_RECIPE_BOOK_ADD, body);
}

// Clientbound RecipeBookAdd (Protocol 777 ID 0x4B): initial survival crafting recipes
fn encode_recipe_book_add_initial(out: u8[>..]&) {
    ensure_java_recipe_book();
    out.append(g_java_recipe_book_pkt);
}
