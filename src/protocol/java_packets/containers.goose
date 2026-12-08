// Java Edition Protocol 777 container, screen, and player inventory encoders.
namespace java_packets;

import std;
import binary;
import gameplay.item;
import entity.player;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets.constants;

var g_cont_body:     u8[>..]  = [];
var g_cont_entries:  u8[>..]  = [];
var g_cont_nm:       u8[>..]  = [];
var g_cont_nm2:      u8[>..]  = [];
var g_cont_plank_nm: u8[>..]  = [];
var g_cont_pids:     i32[>..] = [];

fn encode_set_container_slot(out: u8[>..]&, window_id: i32, state_id: i32, slot: i16, item_id: i32, count: i32) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, window_id);
    codec::write_i32(g_cont_body, state_id);
    binary::write_i16be(g_cont_body, slot);
    if item_id <= 0 || count <= 0 {
        codec::write_i32(g_cont_body, 0);
    } else {
        codec::write_i32(g_cont_body, count);
        codec::write_i32(g_cont_body, item_id);
        codec::write_i32(g_cont_body, 0); // added components
        codec::write_i32(g_cont_body, 0); // removed components
    }
    codec::frame_java_packet(out, CB_PLAY_SET_SLOT, g_cont_body);
}

// Clientbound ContainerSetData (Protocol 777 ID 19): window_id (VarInt), property (i16be), value (i16be)
fn encode_set_container_data(out: u8[>..]&, window_id: i32, property: i16, value: i16) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, window_id);
    binary::write_i16be(g_cont_body, property);
    binary::write_i16be(g_cont_body, value);
    codec::frame_java_packet(out, CB_PLAY_SET_DATA, g_cont_body);
}

// Clientbound ContainerClose (Protocol 777 ID 17 / 0x11): window_id (VarInt)
fn encode_container_close(out: u8[>..]&, window_id: i32) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, window_id);
    codec::frame_java_packet(out, CB_PLAY_CONTAINER_CLOSE, g_cont_body);
}

// Clientbound OpenScreen (Protocol 777 ID 60): window_id (VarInt), window_type (VarInt), title (Network NBT TAG_STRING)
fn encode_open_screen(out: u8[>..]&, window_id: i32, window_type: i32, title: const u8[:]) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, window_id);
    codec::write_i32(g_cont_body, window_type);
    let tlen = if title.len > 65535 { 65535 } else { title.len };
    g_cont_body.push(nbt::TAG_STRING);
    binary::write_u16be(g_cont_body, tlen as u16);
    g_cont_body.append(title[0..tlen]);
    codec::frame_java_packet(out, CB_PLAY_OPEN_SCREEN, g_cont_body);
}

fn encode_set_container_slot_stack(out: u8[>..]&, window_id: i32, state_id: i32, slot: i16, st: item::ItemStack) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, window_id);
    codec::write_i32(g_cont_body, state_id);
    binary::write_i16be(g_cont_body, slot);
    write_slot_stack(g_cont_body, st);
    codec::frame_java_packet(out, CB_PLAY_SET_SLOT, g_cont_body);
}

fn write_slot_stack(body: u8[>..]&, st: item::ItemStack) {
    if item::is_empty(st) {
        codec::write_i32(body, 0);
    } else {
        codec::write_i32(body, st.count);
        codec::write_i32(body, st.item_id);
        let has_dmg = st.durability > 0;
        let has_pot = st.potion_id >= 0;
        let added: i32 = (if has_dmg { 1 } else { 0 }) + (if has_pot { 1 } else { 0 });
        codec::write_i32(body, added); // components_to_add
        codec::write_i32(body, 0);     // components_to_remove
        if has_dmg {
            codec::write_i32(body, DATA_COMP_DAMAGE_ID);
            codec::write_i32(body, st.durability);
        }
        if has_pot {
            codec::write_i32(body, DATA_COMP_POTION_CONTENTS_ID);
            body.push(1); // has_potion = true
            codec::write_i32(body, st.potion_id);
            body.push(0); // has_custom_color = false
            codec::write_i32(body, 0); // custom_effects count = 0
            body.push(0); // has_custom_name = false
        }
    }
}

// Clientbound SetCursorItem (Protocol 777 ID 98): ItemStack (Slot format).
// Dedicated Java 26.3 (Protocol 777) carried-cursor item sync packet.
fn encode_set_cursor_item(out: u8[>..]&, st: item::ItemStack) {
    g_cont_body.clear();
    write_slot_stack(g_cont_body, st);
    codec::frame_java_packet(out, CB_PLAY_SET_CURSOR_ITEM, g_cont_body);
}

// Full 46-slot player inventory ContainerSetContent (ID 18)
fn encode_set_container_content_player(out: u8[>..]&, state_id: i32, p: player::Player&, carried: item::ItemStack) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, 0); // window 0 = player inventory
    codec::write_i32(g_cont_body, state_id);
    codec::write_i32(g_cont_body, 46);
    // 0..4: crafting output + 2x2 grid (empty)
    for _ in 5 { write_slot_stack(g_cont_body, item::empty_stack()); }
    // 5..8: armor (Java 5=helmet[39], 6=chestplate[38], 7=leggings[37], 8=boots[36])
    for i in 4 { write_slot_stack(g_cont_body, p.inventory[39 - i]); }
    // 9..35: main inventory (inventory[9..35])
    for i in 27 { write_slot_stack(g_cont_body, p.inventory[9 + i]); }
    // 36..44: hotbar (inventory[0..8])
    for i in 9 { write_slot_stack(g_cont_body, p.inventory[i]); }
    // 45: offhand (inventory[40])
    write_slot_stack(g_cont_body, p.inventory[40]);
    // carried item
    write_slot_stack(g_cont_body, carried);
    codec::frame_java_packet(out, CB_PLAY_SET_CONTENT, g_cont_body);
}

var g_java_recipe_book_inited: bool    = false;
var g_java_recipe_book_pkt:    u8[>..] = [];

// Clientbound UpdateRecipes (Protocol 777 ID 0x88): property sets + stonecutter recipes
fn encode_update_recipes(out: u8[>..]&) {
    g_cont_body.clear();
    codec::write_i32(g_cont_body, 0); // property sets count
    codec::write_i32(g_cont_body, 0); // stonecutter recipes count
    codec::frame_java_packet(out, CB_PLAY_UPDATE_RECIPES, g_cont_body);
}

// Clientbound RecipeBookSettings (Protocol 777 ID 0x4D): 4 book categories x (open, filtering)
fn encode_recipe_book_settings(out: u8[>..]&, crafting_open: bool, crafting_filter: bool) {
    g_cont_body.clear();
    g_cont_body.push(if crafting_open { 1 } else { 0 });
    g_cont_body.push(if crafting_filter { 1 } else { 0 });
    g_cont_body.push(0); // smelting open
    g_cont_body.push(0); // smelting filtering
    g_cont_body.push(0); // blast furnace open
    g_cont_body.push(0); // blast furnace filtering
    g_cont_body.push(0); // smoker open
    g_cont_body.push(0); // smoker filtering
    codec::frame_java_packet(out, CB_PLAY_RECIPE_BOOK_SETTINGS, g_cont_body);
}

fn java_collect_plank_ids(ids: i32[>..]&) {
    let wood_types: const u8[:][8] = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"];
    for wt in wood_types {
        g_cont_plank_nm.clear();
        format(g_cont_plank_nm, "minecraft:", wt, "_planks");
        let id = item::id_by_name(g_cont_plank_nm);
        if id != 0 {
            ids.push(id);
        }
    }
}

fn write_java_slot_display(out: u8[>..]&, name: const u8[:]) {
    if name.len == 0 {
        codec::write_i32(out, JAVA_SLOT_DISPLAY_EMPTY); // SlotDisplay::Empty
        return;
    }
    if name == "#minecraft:planks" {
        g_cont_pids.clear();
        java_collect_plank_ids(g_cont_pids);
        codec::write_i32(out, JAVA_SLOT_DISPLAY_COMPOSITE); // SlotDisplay::Composite (proto 777 ID 10)
        codec::write_i32(out, g_cont_pids.len as i32);
        for id in g_cont_pids {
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
        g_cont_pids.clear();
        java_collect_plank_ids(g_cont_pids);
        codec::write_i32(out, (g_cont_pids.len + 1) as i32); // inline HolderSet<Item>
        for id in g_cont_pids {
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
    if w <= 0 || h <= 0 { return; }
    let wi: i64 = w;
    let hi: i64 = h;
    let cell_count = wi * hi;
    if cell_count > inputs.len || cell_count > 2147483647 { return; }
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
    g_cont_nm.clear();
    format(g_cont_nm, "minecraft:", prefix, "_pickaxe");
    let pick_in: const u8[:][9] = [mat, mat, mat, e, s, e, e, s, e];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, pick_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_axe");
    let axe_in: const u8[:][6] = [mat, mat, mat, s, e, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 3, axe_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_shovel");
    let shov_in: const u8[:][3] = [mat, s, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 1, 3, shov_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_sword");
    let sw_in: const u8[:][3] = [mat, mat, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 1, 3, sw_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_hoe");
    let hoe_in: const u8[:][6] = [mat, mat, e, s, e, s];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 3, hoe_in, g_cont_nm);
}

fn emit_java_armor_set(buf: u8[>..]&, cnt: i32&, next_id: i32&, mat: const u8[:], prefix: const u8[:]) {
    let e: const u8[:] = "";
    g_cont_nm.clear();
    format(g_cont_nm, "minecraft:", prefix, "_helmet");
    let h_in: const u8[:][6] = [mat, mat, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 2, h_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_chestplate");
    let c_in: const u8[:][9] = [mat, e, mat, mat, mat, mat, mat, mat, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, c_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_leggings");
    let l_in: const u8[:][9] = [mat, mat, mat, mat, e, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 3, l_in, g_cont_nm);
    g_cont_nm.clear(); format(g_cont_nm, "minecraft:", prefix, "_boots");
    let b_in: const u8[:][6] = [mat, e, mat, mat, e, mat];
    emit_java_shaped(buf, cnt, next_id, JAVA_RBC_EQUIPMENT, 3, 2, b_in, g_cont_nm);
}

fn ensure_java_recipe_book() {
    if g_java_recipe_book_inited { return; }
    g_java_recipe_book_inited = true;
    g_java_recipe_book_pkt.clear();

    g_cont_entries.clear();
    var cnt:     i32 = 0;
    var next_id: i32 = 0;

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
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, stick_in, "minecraft:stick");
    let ct_in: const u8[:][4] = [pl, pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 2, 2, ct_in, "minecraft:crafting_table");
    let torch_in: const u8[:][2] = ["minecraft:coal", st];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, torch_in, "minecraft:torch");
    let torch2_in: const u8[:][2] = ["minecraft:charcoal", st];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 1, 2, torch2_in, "minecraft:torch");
    let chest_in: const u8[:][9] = [pl, pl, pl, pl, e, pl, pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, chest_in, "minecraft:chest");
    let furn_in: const u8[:][9] = [co, co, co, co, e, co, co, co, co];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, furn_in, "minecraft:furnace");
    let door_in: const u8[:][6] = [pl, pl, pl, pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_REDSTONE, 2, 3, door_in, "minecraft:oak_door");
    let slab_in: const u8[:][3] = [pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 3, 1, slab_in, "minecraft:oak_slab");
    let fence_in: const u8[:][6] = [pl, st, pl, pl, st, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, fence_in, "minecraft:oak_fence");
    let boat_in: const u8[:][6] = [pl, e, pl, pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, boat_in, "minecraft:oak_boat");
    let bucket_in: const u8[:][6] = [fe, e, fe, e, fe, e];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bucket_in, "minecraft:bucket");
    let shears_in: const u8[:][4] = [e, fe, fe, e];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_EQUIPMENT, 2, 2, shears_in, "minecraft:shears");
    let bread_in: const u8[:][3] = ["minecraft:wheat", "minecraft:wheat", "minecraft:wheat"];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 1, bread_in, "minecraft:bread");
    let bed_in: const u8[:][6] = ["minecraft:white_wool", "minecraft:white_wool", "minecraft:white_wool", pl, pl, pl];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bed_in, "minecraft:white_bed");
    let ladder_in: const u8[:][9] = [st, e, st, st, st, st, st, e, st];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, ladder_in, "minecraft:ladder");
    let bowl_in: const u8[:][6] = [pl, e, pl, e, pl, e];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 2, bowl_in, "minecraft:bowl");
    let paper_in: const u8[:][3] = ["minecraft:sugar_cane", "minecraft:sugar_cane", "minecraft:sugar_cane"];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 1, paper_in, "minecraft:paper");
    let sand_in: const u8[:][4] = ["minecraft:sand", "minecraft:sand", "minecraft:sand", "minecraft:sand"];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 2, 2, sand_in, "minecraft:sandstone");
    let sb_in: const u8[:][4] = ["minecraft:stone", "minecraft:stone", "minecraft:stone", "minecraft:stone"];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, 2, 2, sb_in, "minecraft:stone_bricks");

    // Tool & armor sets
    emit_java_tool_set(g_cont_entries, cnt, next_id, pl, "wooden");
    emit_java_tool_set(g_cont_entries, cnt, next_id, co, "stone");
    emit_java_tool_set(g_cont_entries, cnt, next_id, cu, "copper");
    emit_java_tool_set(g_cont_entries, cnt, next_id, fe, "iron");
    emit_java_tool_set(g_cont_entries, cnt, next_id, au, "golden");
    emit_java_tool_set(g_cont_entries, cnt, next_id, di, "diamond");
    emit_java_armor_set(g_cont_entries, cnt, next_id, "minecraft:leather", "leather");
    emit_java_armor_set(g_cont_entries, cnt, next_id, cu, "copper");
    emit_java_armor_set(g_cont_entries, cnt, next_id, fe, "iron");
    emit_java_armor_set(g_cont_entries, cnt, next_id, au, "golden");
    emit_java_armor_set(g_cont_entries, cnt, next_id, di, "diamond");
    let cu_nug:    const u8[:]    = "minecraft:copper_nugget";
    let cu_nug_in: const u8[:][9] = [cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug, cu_nug];
    emit_java_shaped(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, 3, 3, cu_nug_in, cu);
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, cu, cu_nug);

    // Shapeless log -> planks & basic 1-item recipes
    let wood_types: const u8[:][8] = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"];
    for wt in wood_types {
        g_cont_nm.clear();
        g_cont_nm2.clear();
        format(g_cont_nm, "minecraft:", wt, "_log");
        format(g_cont_nm2, "minecraft:", wt, "_planks");
        emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_BUILDING_BLOCKS, g_cont_nm, g_cont_nm2);
    }
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:bone", "minecraft:bone_meal");
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:sugar_cane", "minecraft:sugar");
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_MISC, "minecraft:blaze_rod", "minecraft:blaze_powder");
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_REDSTONE, "minecraft:oak_planks", "minecraft:oak_button");
    emit_java_shapeless1(g_cont_entries, cnt, next_id, JAVA_RBC_REDSTONE, "minecraft:stone", "minecraft:stone_button");

    g_cont_body.clear();
    codec::write_i32(g_cont_body, cnt);
    g_cont_body.append(g_cont_entries);
    g_cont_body.push(1); // replace = true
    codec::frame_java_packet(g_java_recipe_book_pkt, CB_PLAY_RECIPE_BOOK_ADD, g_cont_body);
}

// Clientbound RecipeBookAdd (Protocol 777 ID 0x4B): initial survival crafting recipes
fn encode_recipe_book_add_initial(out: u8[>..]&) {
    ensure_java_recipe_book();
    out.append(g_java_recipe_book_pkt);
}
