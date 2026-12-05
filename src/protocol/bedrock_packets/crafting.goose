// Bedrock Edition Protocol 2225 CraftingData (0x34) encoder and recipe network ID table.
namespace bedrock_packets;

import std;
import binary;
import gameplay.blocks;
import gameplay.item;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

struct BedrockRecipeOut {
    net_id:       u32 = 0,
    java_item_id: u16 = 0,
    count:        u8  = 0,
}

const PK_UNLOCKED_RECIPES: i32 = 0xC7; // 199

var g_recipe_inited:  bool                    = false;
var g_recipe_table:   BedrockRecipeOut[..256] = [];
var g_crafting_pkt:   u8[>..]                 = [];
var g_unlocked_pkt:   u8[>..]                 = [];
var g_unlock_ids_buf: u8[>..]                 = [];
var g_unlock_ids_cnt: u32                     = 0;
// Hoisted non-aliasing scratch buffers for recipe table and packet construction.
var g_craft_rid:           u8[>..] = [];
var g_craft_name:          u8[>..] = [];
var g_craft_log_name:      u8[>..] = [];
var g_craft_plk_name:      u8[>..] = [];
var g_craft_shaped_buf:    u8[>..] = [];
var g_craft_shapeless_buf: u8[>..] = [];
var g_craft_body:          u8[>..] = [];

fn write_recipe_item(out: u8[>..]&, java_item_id: u16, count: u8) {
    let net_id: i32 = if java_item_id == 0 || count == 0 { 0 } else { blockconv::java_item_to_bedrock(java_item_id) };
    if net_id == 0 || count == 0 {
        codec::write_zigzag32(out, 0);
        binary::write_u16le(out, 0);
        codec::write_u32(out, 0);
        codec::write_zigzag32(out, 0);
        codec::write_u32(out, 0);
        return;
    }
    codec::write_zigzag32(out, net_id);
    binary::write_u16le(out, count);
    codec::write_u32(out, 0);
    let placed_state = item::places_block(java_item_id);
    let block_rid: i32 = if placed_state != blocks::AIR {
        blockconv::canonical_to_bedrock(placed_state) as! i32
    } else {
        0
    };
    codec::write_zigzag32(out, block_rid);
    codec::write_u32(out, 10);
    binary::write_i16le(out, 0);
    binary::write_u32le(out, 0);
    binary::write_u32le(out, 0);
}

fn write_desc_empty(out: u8[>..]&) {
    codec::write_u32(out, 0);      // variant = Invalid
    codec::write_zigzag32(out, 32767);
    codec::write_zigzag32(out, 0); // count = 0
}

fn write_desc_item(out: u8[>..]&, name: const u8[:]) {
    if name.len == 0 {
        write_desc_empty(out);
        return;
    }
    if name.len > 4 && name[0] == '#' {
        // ItemTag descriptor: variant=1, "item_tag", tag, aux=32767, count=1
        codec::write_u32(out, 1);
        codec::write_string(out, "item_tag");
        codec::write_string(out, name[1..]);
        codec::write_zigzag32(out, 32767);
        codec::write_zigzag32(out, 1);
        return;
    }
    // DefaultItemDescriptor: variant=1, "name", identifier, metadata=32767, count=1
    codec::write_u32(out, 1);
    codec::write_string(out, "name");
    codec::write_string(out, name);
    codec::write_zigzag32(out, 32767);
    codec::write_zigzag32(out, 1);
}

fn write_recipe_tail(out: u8[>..]&, net_id: u32, is_shaped: bool) {
    // Deterministic unique non-zero 16-byte UUID derived from net_id
    out.push(0x4C); // 'L'
    out.push(0x57); // 'W'
    out.push(0x52); // 'R'
    out.push(0x43); // 'C'
    out.push(0x00);
    out.push(0x01);
    out.push(0x40); // UUID v4 version nibble
    out.push(0x00);
    out.push(0x80); // RFC 4122 variant
    out.push(0x00);
    out.push(0x00);
    out.push(0x00);
    binary::write_u32be(out, net_id);
    codec::write_string(out, "crafting_table");
    codec::write_zigzag32(out, 0);       // Priority
    if is_shaped {
        out.push(0);                     // AssumeSymmetry = false
    }
    out.push(1);                         // UnlockRequirement Optional = present
    codec::write_zigzag32(out, 1);       // Context = AlwaysUnlocked (Varint32 / ZigZag32: 1 -> 0x02)
    out.push(0);                         // Ingredients present = false
    codec::write_u32(out, net_id);       // RecipeNetworkID
}

fn emit_shaped(
    buf:      u8[>..]&,
    cnt:      u32&,
    next_id:  u32&,
    w:        i32,
    h:        i32,
    inputs:   const u8[:][:],
    out_name: const u8[:],
    out_cnt:  u8,
) {
    let jid = item::id_by_name(out_name);
    if jid == 0 || blockconv::java_item_to_bedrock(jid) == 0 { return; }
    let nid = next_id;
    next_id++;
    cnt++;
    g_craft_rid.clear();
    format(g_craft_rid, "lw:s_", nid);
    codec::write_string(buf, g_craft_rid);
    codec::write_string(g_unlock_ids_buf, g_craft_rid);
    g_unlock_ids_cnt++;
    codec::write_zigzag32(buf, w);
    codec::write_zigzag32(buf, h);
    codec::write_u32(buf, (w * h) as u32);
    for i in (w * h) {
        write_desc_item(buf, inputs[i]);
    }
    codec::write_u32(buf, 1);
    write_recipe_item(buf, jid, out_cnt);
    write_recipe_tail(buf, nid, true);
    if g_recipe_table.len < 256 {
        g_recipe_table.push(BedrockRecipeOut { net_id: nid, java_item_id: jid, count: out_cnt });
    }
}

fn emit_shapeless1(
    buf:      u8[>..]&,
    cnt:      u32&,
    next_id:  u32&,
    in_name:  const u8[:],
    out_name: const u8[:],
    out_cnt:  u8,
) {
    let jid = item::id_by_name(out_name);
    if jid == 0 || blockconv::java_item_to_bedrock(jid) == 0 { return; }
    let nid = next_id;
    next_id++;
    cnt++;
    g_craft_rid.clear();
    format(g_craft_rid, "lw:u_", nid);
    codec::write_string(buf, g_craft_rid);
    codec::write_string(g_unlock_ids_buf, g_craft_rid);
    g_unlock_ids_cnt++;
    codec::write_u32(buf, 1);
    write_desc_item(buf, in_name);
    codec::write_u32(buf, 1);
    write_recipe_item(buf, jid, out_cnt);
    write_recipe_tail(buf, nid, false);
    if g_recipe_table.len < 256 {
        g_recipe_table.push(BedrockRecipeOut { net_id: nid, java_item_id: jid, count: out_cnt });
    }
}

fn emit_tool_set(buf: u8[>..]&, cnt: u32&, next_id: u32&, mat: const u8[:], prefix: const u8[:]) {
    let s: const u8[:] = "minecraft:stick";
    let e: const u8[:] = "";
    // Pickaxe
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_pickaxe");
    let pick_in: const u8[:][9] = [mat, mat, mat, e, s, e, e, s, e];
    emit_shaped(buf, cnt, next_id, 3, 3, pick_in, g_craft_name, 1);
    // Axe (left & right)
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_axe");
    let axe_l: const u8[:][6] = [mat, mat, mat, s, e, s];
    emit_shaped(buf, cnt, next_id, 2, 3, axe_l, g_craft_name, 1);
    let axe_r: const u8[:][6] = [mat, mat, s, mat, s, e];
    emit_shaped(buf, cnt, next_id, 2, 3, axe_r, g_craft_name, 1);
    // Shovel
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_shovel");
    let shov_in: const u8[:][3] = [mat, s, s];
    emit_shaped(buf, cnt, next_id, 1, 3, shov_in, g_craft_name, 1);
    // Sword
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_sword");
    let sw_in: const u8[:][3] = [mat, mat, s];
    emit_shaped(buf, cnt, next_id, 1, 3, sw_in, g_craft_name, 1);
    // Hoe (left & right)
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_hoe");
    let hoe_l: const u8[:][6] = [mat, mat, e, s, e, s];
    emit_shaped(buf, cnt, next_id, 2, 3, hoe_l, g_craft_name, 1);
    let hoe_r: const u8[:][6] = [mat, mat, s, e, s, e];
    emit_shaped(buf, cnt, next_id, 2, 3, hoe_r, g_craft_name, 1);
}

fn emit_armor_set(buf: u8[>..]&, cnt: u32&, next_id: u32&, mat: const u8[:], prefix: const u8[:]) {
    let e: const u8[:] = "";
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_helmet");
    let h_in: const u8[:][6] = [mat, mat, mat, mat, e, mat];
    emit_shaped(buf, cnt, next_id, 3, 2, h_in, g_craft_name, 1);
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_chestplate");
    let c_in: const u8[:][9] = [mat, e, mat, mat, mat, mat, mat, mat, mat];
    emit_shaped(buf, cnt, next_id, 3, 3, c_in, g_craft_name, 1);
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_leggings");
    let l_in: const u8[:][9] = [mat, mat, mat, mat, e, mat, mat, e, mat];
    emit_shaped(buf, cnt, next_id, 3, 3, l_in, g_craft_name, 1);
    g_craft_name.clear();
    format(g_craft_name, "minecraft:", prefix, "_boots");
    let b_in: const u8[:][6] = [mat, e, mat, mat, e, mat];
    emit_shaped(buf, cnt, next_id, 3, 2, b_in, g_craft_name, 1);
}

fn ensure_bedrock_recipes() {
    if g_recipe_inited { return; }
    g_recipe_inited = true;
    g_recipe_table.clear();
    g_crafting_pkt.clear();
    g_unlocked_pkt.clear();
    g_unlock_ids_buf.clear();
    g_unlock_ids_cnt = 0;
    g_craft_shaped_buf.clear();
    g_craft_shapeless_buf.clear();

    var shaped_cnt:    u32 = 0;
    var shapeless_cnt: u32 = 0;
    var next_id:       u32 = 1;

    let pl:  const u8[:] = "#minecraft:planks";
    let st:  const u8[:] = "minecraft:stick";
    let co:  const u8[:] = "minecraft:cobblestone";
    let cu:  const u8[:] = "minecraft:copper_ingot";
    let cun: const u8[:] = "minecraft:copper_nugget";
    let fe:  const u8[:] = "minecraft:iron_ingot";
    let au:  const u8[:] = "minecraft:gold_ingot";
    let di:  const u8[:] = "minecraft:diamond";
    let e:   const u8[:] = "";

    // Core 2x2 / 3x3 survival shaped recipes
    let stick_in: const u8[:][2] = [pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 1, 2, stick_in, "minecraft:stick", 4);
    let ct_in: const u8[:][4] = [pl, pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 2, 2, ct_in, "minecraft:crafting_table", 1);
    let torch_in: const u8[:][2] = ["minecraft:coal", st];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 1, 2, torch_in, "minecraft:torch", 4);
    let torch2_in: const u8[:][2] = ["minecraft:charcoal", st];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 1, 2, torch2_in, "minecraft:torch", 4);
    let chest_in: const u8[:][9] = [pl, pl, pl, pl, e, pl, pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 3, chest_in, "minecraft:chest", 1);
    let furn_in: const u8[:][9] = [co, co, co, co, e, co, co, co, co];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 3, furn_in, "minecraft:furnace", 1);
    let door_in: const u8[:][6] = [pl, pl, pl, pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 2, 3, door_in, "minecraft:oak_door", 3);
    let slab_in: const u8[:][3] = [pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 1, slab_in, "minecraft:oak_slab", 6);
    let fence_in: const u8[:][6] = [pl, st, pl, pl, st, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 2, fence_in, "minecraft:oak_fence", 3);
    let boat_in: const u8[:][6] = [pl, e, pl, pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 2, boat_in, "minecraft:oak_boat", 1);
    let bucket_in: const u8[:][6] = [fe, e, fe, e, fe, e];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 2, bucket_in, "minecraft:bucket", 1);
    let shears_in: const u8[:][4] = [e, fe, fe, e];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 2, 2, shears_in, "minecraft:shears", 1);
    let bread_in: const u8[:][3] = ["minecraft:wheat", "minecraft:wheat", "minecraft:wheat"];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 1, bread_in, "minecraft:bread", 1);
    let bed_in: const u8[:][6] = ["minecraft:white_wool", "minecraft:white_wool", "minecraft:white_wool", pl, pl, pl];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 2, bed_in, "minecraft:white_bed", 1);
    let ladder_in: const u8[:][9] = [st, e, st, st, st, st, st, e, st];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 3, ladder_in, "minecraft:ladder", 3);
    let bowl_in: const u8[:][6] = [pl, e, pl, e, pl, e];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 2, bowl_in, "minecraft:bowl", 4);
    let paper_in: const u8[:][3] = ["minecraft:sugar_cane", "minecraft:sugar_cane", "minecraft:sugar_cane"];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 1, paper_in, "minecraft:paper", 3);
    let sand_in: const u8[:][4] = ["minecraft:sand", "minecraft:sand", "minecraft:sand", "minecraft:sand"];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 2, 2, sand_in, "minecraft:sandstone", 1);
    let sb_in: const u8[:][4] = ["minecraft:stone", "minecraft:stone", "minecraft:stone", "minecraft:stone"];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 2, 2, sb_in, "minecraft:stone_bricks", 4);

    // Tool & armor sets
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, pl, "wooden");
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, co, "stone");
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, cu, "copper");
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, fe, "iron");
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, au, "golden");
    emit_tool_set(g_craft_shaped_buf, shaped_cnt, next_id, di, "diamond");
    emit_armor_set(g_craft_shaped_buf, shaped_cnt, next_id, "minecraft:leather", "leather");
    emit_armor_set(g_craft_shaped_buf, shaped_cnt, next_id, cu, "copper");
    emit_armor_set(g_craft_shaped_buf, shaped_cnt, next_id, fe, "iron");
    emit_armor_set(g_craft_shaped_buf, shaped_cnt, next_id, au, "golden");
    emit_armor_set(g_craft_shaped_buf, shaped_cnt, next_id, di, "diamond");

    // Copper Age: 9 copper_nugget -> 1 copper_ingot
    let cun_in: const u8[:][9] = [cun, cun, cun, cun, cun, cun, cun, cun, cun];
    emit_shaped(g_craft_shaped_buf, shaped_cnt, next_id, 3, 3, cun_in, cu, 1);

    // Shapeless log -> 4 planks & basic 1-item recipes
    let wood_types: const u8[:][8] = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"];
    for wt in wood_types {
        g_craft_log_name.clear();
        g_craft_plk_name.clear();
        format(g_craft_log_name, "minecraft:", wt, "_log");
        format(g_craft_plk_name, "minecraft:", wt, "_planks");
        emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, g_craft_log_name, g_craft_plk_name, 4);
    }
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, "minecraft:bone", "minecraft:bone_meal", 3);
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, "minecraft:sugar_cane", "minecraft:sugar", 1);
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, "minecraft:blaze_rod", "minecraft:blaze_powder", 2);
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, "minecraft:oak_planks", "minecraft:oak_button", 1);
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, "minecraft:stone", "minecraft:stone_button", 1);
    emit_shapeless1(g_craft_shapeless_buf, shapeless_cnt, next_id, cu, cun, 9);

    g_craft_body.clear();
    codec::write_u32(g_craft_body, shaped_cnt);
    g_craft_body.append(g_craft_shaped_buf);
    codec::write_u32(g_craft_body, shapeless_cnt);
    g_craft_body.append(g_craft_shapeless_buf);
    codec::write_u32(g_craft_body, 0); // MultiRecipes
    codec::write_u32(g_craft_body, 0); // UserDataShapelessRecipes
    codec::write_u32(g_craft_body, 0); // ShapelessChemistryRecipes
    codec::write_u32(g_craft_body, 0); // ShapedChemistryRecipes
    codec::write_u32(g_craft_body, 0); // SmithingTransformRecipes
    codec::write_u32(g_craft_body, 0); // SmithingTrimRecipes
    codec::write_u32(g_craft_body, 0); // PotionRecipes
    codec::write_u32(g_craft_body, 0); // PotionContainerChangeRecipes
    codec::write_u32(g_craft_body, 0); // MaterialReducers
    g_craft_body.push(1);              // ClearRecipes = true
    wrap_game_batch(g_crafting_pkt, PK_CRAFTING_DATA, g_craft_body);

    // Build UnlockedRecipes (0xC7 / ID 199): u32le UnlockType=1 (InitiallyUnlocked) + varuint32 count + string[] recipe_ids
    g_craft_body.clear();
    binary::write_u32le(g_craft_body, 1);
    codec::write_u32(g_craft_body, g_unlock_ids_cnt);
    g_craft_body.append(g_unlock_ids_buf);
    wrap_game_batch(g_unlocked_pkt, PK_UNLOCKED_RECIPES, g_craft_body);
}

fn encode_crafting_data(out: u8[>..]&) {
    ensure_bedrock_recipes();
    out.append(g_crafting_pkt);
}

fn encode_unlocked_recipes(out: u8[>..]&) {
    ensure_bedrock_recipes();
    out.append(g_unlocked_pkt);
}

fn lookup_bedrock_recipe(net_id: u32) -> u16, u8, bool {
    ensure_bedrock_recipes();
    for r in g_recipe_table {
        if r.net_id == net_id {
            return r.java_item_id, r.count, true;
        }
    }
    return 0, 0, false;
}
