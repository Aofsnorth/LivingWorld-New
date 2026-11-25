// Edition-agnostic 2x2 and 3x3 vanilla survival crafting recipe engine (shaped + shapeless).
// Uses symbolic item constants and item::id_by_name lookups so recipes scale automatically
// as the full item registry expands.
namespace crafting;

import std;
import gameplay.item;

struct NormGrid {
    w:     i32    = 0,
    h:     i32    = 0,
    cells: u16[9] = [0; 9],
}

fn named(name: const u8[:]) -> u16 {
    return item::id_by_name(name);
}

fn is_named(id: u16, name: const u8[:]) -> bool {
    if id == item::ITEM_AIR { return false; }
    let target = item::id_by_name(name);
    return target != item::ITEM_AIR && id == target;
}

fn stack_named(name: const u8[:], count: u8) -> item::ItemStack {
    let id = item::id_by_name(name);
    if id == item::ITEM_AIR { return item::empty_stack(); }
    return item::ItemStack { item_id: id, count: count };
}

fn is_any_plank(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_PLANKS { return true; }
    return is_named(id, "minecraft:spruce_planks")
        || is_named(id, "minecraft:birch_planks")
        || is_named(id, "minecraft:jungle_planks")
        || is_named(id, "minecraft:acacia_planks")
        || is_named(id, "minecraft:dark_oak_planks")
        || is_named(id, "minecraft:mangrove_planks")
        || is_named(id, "minecraft:cherry_planks")
        || is_named(id, "minecraft:bamboo_planks")
        || is_named(id, "minecraft:crimson_planks")
        || is_named(id, "minecraft:warped_planks");
}

fn is_any_log(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_LOG { return true; }
    return is_named(id, "minecraft:spruce_log")
        || is_named(id, "minecraft:birch_log")
        || is_named(id, "minecraft:jungle_log")
        || is_named(id, "minecraft:acacia_log")
        || is_named(id, "minecraft:dark_oak_log")
        || is_named(id, "minecraft:mangrove_log")
        || is_named(id, "minecraft:cherry_log");
}

fn planks_for_log(id: u16) -> u16 {
    if id == item::ITEM_OAK_LOG { return item::ITEM_OAK_PLANKS; }
    if is_named(id, "minecraft:spruce_log") { return named("minecraft:spruce_planks"); }
    if is_named(id, "minecraft:birch_log") { return named("minecraft:birch_planks"); }
    if is_named(id, "minecraft:jungle_log") { return named("minecraft:jungle_planks"); }
    if is_named(id, "minecraft:acacia_log") { return named("minecraft:acacia_planks"); }
    if is_named(id, "minecraft:dark_oak_log") { return named("minecraft:dark_oak_planks"); }
    if is_named(id, "minecraft:mangrove_log") { return named("minecraft:mangrove_planks"); }
    if is_named(id, "minecraft:cherry_log") { return named("minecraft:cherry_planks"); }
    return item::ITEM_AIR;
}

fn is_coal_or_charcoal(id: u16) -> bool {
    return id == item::ITEM_COAL || is_named(id, "minecraft:charcoal");
}

fn is_stone_tool_mat(id: u16) -> bool {
    return id == item::ITEM_COBBLESTONE
        || is_named(id, "minecraft:cobbled_deepslate")
        || is_named(id, "minecraft:blackstone");
}

// Trim empty outer rows & columns so shaped recipes match anywhere in a 2x2 or 3x3 grid.
fn normalize(grid: const u16[:], width: i32, height: i32) -> NormGrid {
    var out = NormGrid {};
    if width <= 0 || height <= 0 || width > 3 || height > 3 { return out; }
    if grid.len < (width as i64) * height { return out; }

    var min_x = width;
    var max_x: i32 = -1;
    var min_y = height;
    var max_y: i32 = -1;
    for y in height {
        for x in width {
            let v = grid[(y as i64) * width + x];
            if v != item::ITEM_AIR {
                if x < min_x { min_x = x; }
                if x > max_x { max_x = x; }
                if y < min_y { min_y = y; }
                if y > max_y { max_y = y; }
            }
        }
    }
    if max_x < min_x || max_y < min_y { return out; }

    out.w = max_x - min_x + 1;
    out.h = max_y - min_y + 1;
    for dy in out.h {
        for dx in out.w {
            out.cells[(dy as i64) * out.w + dx] = grid[((min_y + dy) as i64) * width + (min_x + dx)];
        }
    }
    return out;
}

fn tool_pickaxe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_PICKAXE; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_PICKAXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_PICKAXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_pickaxe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_PICKAXE; }
    return item::ITEM_AIR;
}

fn tool_sword_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SWORD; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SWORD; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SWORD; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_sword"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SWORD; }
    return item::ITEM_AIR;
}

fn tool_shovel_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SHOVEL; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SHOVEL; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SHOVEL; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_shovel"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SHOVEL; }
    return item::ITEM_AIR;
}

fn tool_axe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_AXE; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_AXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_AXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_axe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_AXE; }
    return item::ITEM_AIR;
}

fn tool_hoe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return named("minecraft:wooden_hoe"); }
    if is_stone_tool_mat(mat) { return named("minecraft:stone_hoe"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_hoe"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_hoe"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_hoe"); }
    return item::ITEM_AIR;
}

fn armor_helmet_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_helmet"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_helmet"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_helmet"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_HELMET; }
    return item::ITEM_AIR;
}

fn armor_chestplate_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_chestplate"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_chestplate"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_chestplate"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_CHESTPLATE; }
    return item::ITEM_AIR;
}

fn armor_leggings_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_leggings"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_leggings"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_leggings"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_LEGGINGS; }
    return item::ITEM_AIR;
}

fn armor_boots_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_boots"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_boots"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_boots"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_BOOTS; }
    return item::ITEM_AIR;
}

fn storage_block_for_9(mat: u16) -> u16 {
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_block"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:gold_block"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_block"); }
    if mat == item::ITEM_COAL { return named("minecraft:coal_block"); }
    if mat == item::ITEM_REDSTONE { return named("minecraft:redstone_block"); }
    if mat == item::ITEM_WHEAT { return named("minecraft:hay_block"); }
    if is_named(mat, "minecraft:emerald") { return named("minecraft:emerald_block"); }
    if is_named(mat, "minecraft:lapis_lazuli") { return named("minecraft:lapis_block"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_block"); }
    if is_named(mat, "minecraft:netherite_ingot") { return named("minecraft:netherite_block"); }
    if is_named(mat, "minecraft:bone_meal") { return named("minecraft:bone_block"); }
    return item::ITEM_AIR;
}

fn unpack_storage_block(blk: u16) -> u16 {
    if is_named(blk, "minecraft:iron_block") { return item::ITEM_IRON_INGOT; }
    if is_named(blk, "minecraft:gold_block") { return item::ITEM_GOLD_INGOT; }
    if is_named(blk, "minecraft:diamond_block") { return item::ITEM_DIAMOND; }
    if is_named(blk, "minecraft:coal_block") { return item::ITEM_COAL; }
    if is_named(blk, "minecraft:redstone_block") { return item::ITEM_REDSTONE; }
    if is_named(blk, "minecraft:hay_block") { return item::ITEM_WHEAT; }
    if is_named(blk, "minecraft:emerald_block") { return named("minecraft:emerald"); }
    if is_named(blk, "minecraft:lapis_block") { return named("minecraft:lapis_lazuli"); }
    if is_named(blk, "minecraft:copper_block") { return named("minecraft:copper_ingot"); }
    if is_named(blk, "minecraft:netherite_block") { return named("minecraft:netherite_ingot"); }
    if is_named(blk, "minecraft:bone_block") { return named("minecraft:bone_meal"); }
    return item::ITEM_AIR;
}

// Match shapeless vanilla recipes regardless of cell placement.
fn match_shapeless(grid: const u16[:], total: i64) -> item::ItemStack {
    var non_empty: i32    = 0;
    var items:     u16[9] = [0; 9];
    for i in total {
        if grid[i] != item::ITEM_AIR {
            items[non_empty] = grid[i];
            non_empty++;
        }
    }
    if non_empty == 2 {
        // Flint and steel: 1 iron ingot + 1 flint
        let a = items[0];
        let b = items[1];
        if (a == item::ITEM_IRON_INGOT && is_named(b, "minecraft:flint"))
            || (b == item::ITEM_IRON_INGOT && is_named(a, "minecraft:flint")) {
            return stack_named("minecraft:flint_and_steel", 1);
        }
        // Vanilla shapeless tool/weapon/armor repair: 2 identical non-stackable gear items
        if a == b {
            let pr = item::props(a);
            let is_tool = match pr.tool_kind {
                None => false,
                _ => true,
            };
            let is_gear = pr.armor_points > 0.0 || is_tool;
            if pr.max_stack == 1 && is_gear {
                return item::ItemStack { item_id: a, count: 1 };
            }
        }
    }
    if non_empty == 4 {
        // Book: 3 paper + 1 leather
        var paper_cnt:   i32 = 0;
        var leather_cnt: i32 = 0;
        for i in 4 {
            if is_named(items[i], "minecraft:paper") { paper_cnt++; }
            else if is_named(items[i], "minecraft:leather") { leather_cnt++; }
        }
        if paper_cnt == 3 && leather_cnt == 1 {
            return stack_named("minecraft:book", 1);
        }
    }
    return item::empty_stack();
}

fn match_grid(grid: const u16[:], width: i32, height: i32) -> item::ItemStack {
    let n = normalize(grid, width, height);
    if n.w == 0 || n.h == 0 { return item::empty_stack(); }

    let c = n.cells;
    let s = item::ITEM_STICK;
    let air = item::ITEM_AIR;

    // --- 1x1 recipes ---------------------------------------------------------------
    if n.w == 1 && n.h == 1 {
        let pl = planks_for_log(c[0]);
        if pl != air { return item::ItemStack { item_id: pl, count: 4 }; }
        let unpacked = unpack_storage_block(c[0]);
        if unpacked != air { return item::ItemStack { item_id: unpacked, count: 9 }; }
        if is_any_plank(c[0]) { return stack_named("minecraft:oak_button", 1); }
        if c[0] == item::ITEM_STONE { return stack_named("minecraft:stone_button", 1); }
        if is_named(c[0], "minecraft:sugar_cane") { return stack_named("minecraft:sugar", 1); }
        if is_named(c[0], "minecraft:bone") { return stack_named("minecraft:bone_meal", 3); }
    }

    // --- 2x1 recipes (pressure plates) ---------------------------------------------
    if n.w == 2 && n.h == 1 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) { return stack_named("minecraft:oak_pressure_plate", 1); }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE { return stack_named("minecraft:stone_pressure_plate", 1); }
    }

    // --- 1x2 recipes (sticks, torches, redstone torch, lever) ----------------------
    if n.w == 1 && n.h == 2 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) {
            return item::ItemStack { item_id: s, count: 4 };
        }
        if is_coal_or_charcoal(c[0]) && c[1] == s {
            return item::ItemStack { item_id: item::ITEM_TORCH, count: 4 };
        }
        if c[0] == item::ITEM_REDSTONE && c[1] == s {
            return item::ItemStack { item_id: item::ITEM_REDSTONE_TORCH, count: 1 };
        }
        if c[0] == s && c[1] == item::ITEM_COBBLESTONE {
            return stack_named("minecraft:lever", 1);
        }
    }

    // --- 2x2 recipes (crafting table, shears, sandstone, bricks, stone_bricks, glowstone) ---
    if n.w == 2 && n.h == 2 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2]) && is_any_plank(c[3]) {
            return item::ItemStack { item_id: item::ITEM_CRAFTING_TABLE, count: 1 };
        }
        if c[0] == item::ITEM_SAND && c[1] == item::ITEM_SAND && c[2] == item::ITEM_SAND && c[3] == item::ITEM_SAND {
            return stack_named("minecraft:sandstone", 1);
        }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE && c[2] == item::ITEM_STONE && c[3] == item::ITEM_STONE {
            return stack_named("minecraft:stone_bricks", 4);
        }
        if is_named(c[0], "minecraft:brick") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:bricks", 1);
        }
        if is_named(c[0], "minecraft:glowstone_dust") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:glowstone", 1);
        }
        if is_named(c[0], "minecraft:snowball") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:snow_block", 1);
        }
        if is_named(c[0], "minecraft:clay_ball") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:clay", 1);
        }
        // Shears (either diagonal of 2 iron ingots)
        let fe = item::ITEM_IRON_INGOT;
        if (c[0] == air && c[1] == fe && c[2] == fe && c[3] == air)
            || (c[0] == fe && c[1] == air && c[2] == air && c[3] == fe) {
            return stack_named("minecraft:shears", 1);
        }
    }

    // --- 3x1 recipes (bread, slabs, paper, cookie) ---------------------------------
    if n.w == 3 && n.h == 1 {
        if c[0] == item::ITEM_WHEAT && c[1] == item::ITEM_WHEAT && c[2] == item::ITEM_WHEAT {
            return item::ItemStack { item_id: item::ITEM_BREAD, count: 1 };
        }
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2]) {
            return stack_named("minecraft:oak_slab", 6);
        }
        if c[0] == item::ITEM_COBBLESTONE && c[1] == item::ITEM_COBBLESTONE && c[2] == item::ITEM_COBBLESTONE {
            return stack_named("minecraft:cobblestone_slab", 6);
        }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE && c[2] == item::ITEM_STONE {
            return stack_named("minecraft:stone_slab", 6);
        }
        if is_named(c[0], "minecraft:sugar_cane") && c[1] == c[0] && c[2] == c[0] {
            return stack_named("minecraft:paper", 3);
        }
        if c[0] == item::ITEM_WHEAT && is_named(c[1], "minecraft:cocoa_beans") && c[2] == item::ITEM_WHEAT {
            return stack_named("minecraft:cookie", 8);
        }
    }

    // --- 1x3 recipes (swords, shovels, arrows) -------------------------------------
    if n.w == 1 && n.h == 3 {
        if c[0] == c[1] && c[2] == s {
            let sw = tool_sword_id(c[0]);
            if sw != air { return item::ItemStack { item_id: sw, count: 1 }; }
        }
        if c[1] == s && c[2] == s {
            let sh = tool_shovel_id(c[0]);
            if sh != air { return item::ItemStack { item_id: sh, count: 1 }; }
        }
        if is_named(c[0], "minecraft:flint") && c[1] == s && is_named(c[2], "minecraft:feather") {
            return stack_named("minecraft:arrow", 4);
        }
    }

    // --- 2x3 recipes (axes, hoes, doors) -------------------------------------------
    if n.w == 2 && n.h == 3 {
        // Oak door: 2x3 planks -> 3 oak_door
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            return stack_named("minecraft:oak_door", 3);
        }
        let m = c[0];
        // Axes (left or right mirrored)
        let left_axe = c[1] == m && c[2] == m && c[3] == s && c[4] == air && c[5] == s;
        let right_axe = c[1] == m && c[2] == s && c[3] == m && c[4] == s && c[5] == air;
        if left_axe || right_axe {
            let ax = tool_axe_id(m);
            if ax != air { return item::ItemStack { item_id: ax, count: 1 }; }
        }
        // Hoes (left or right mirrored)
        let left_hoe = c[1] == m && c[2] == air && c[3] == s && c[4] == air && c[5] == s;
        let right_hoe = c[1] == m && c[2] == s && c[3] == air && c[4] == s && c[5] == air;
        if left_hoe || right_hoe {
            let ho = tool_hoe_id(m);
            if ho != air { return item::ItemStack { item_id: ho, count: 1 }; }
        }
    }

    // --- 3x2 recipes (helmets, boots, bucket, bowl, bed, fences, fence_gate, trapdoor, boat) ---
    if n.w == 3 && n.h == 2 {
        // Helmets: [M, M, M, M, 0, M]
        if c[0] != air && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] && c[4] == air && c[5] == c[0] {
            let h = armor_helmet_id(c[0]);
            if h != air { return item::ItemStack { item_id: h, count: 1 }; }
        }
        // Boots: [M, 0, M, M, 0, M]
        if c[0] != air && c[1] == air && c[2] == c[0] && c[3] == c[0] && c[4] == air && c[5] == c[0] {
            let b = armor_boots_id(c[0]);
            if b != air { return item::ItemStack { item_id: b, count: 1 }; }
        }
        // Bucket: [Fe, 0, Fe, 0, Fe, 0]
        let fe = item::ITEM_IRON_INGOT;
        if c[0] == fe && c[1] == air && c[2] == fe && c[3] == air && c[4] == fe && c[5] == air {
            return stack_named("minecraft:bucket", 1);
        }
        // Bowl: [P, 0, P, 0, P, 0]
        if is_any_plank(c[0]) && c[1] == air && is_any_plank(c[2]) && c[3] == air && is_any_plank(c[4]) && c[5] == air {
            return stack_named("minecraft:bowl", 4);
        }
        // Oak boat: [P, 0, P, P, P, P]
        if is_any_plank(c[0]) && c[1] == air && is_any_plank(c[2]) && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            return stack_named("minecraft:oak_boat", 1);
        }
        // Oak fence: [P, S, P, P, S, P] -> 3
        if is_any_plank(c[0]) && c[1] == s && is_any_plank(c[2]) && is_any_plank(c[3]) && c[4] == s && is_any_plank(c[5]) {
            return stack_named("minecraft:oak_fence", 3);
        }
        // Oak fence gate: [S, P, S, S, P, S] -> 1
        if c[0] == s && is_any_plank(c[1]) && c[2] == s && c[3] == s && is_any_plank(c[4]) && c[5] == s {
            return stack_named("minecraft:oak_fence_gate", 1);
        }
        // Oak trapdoor: 6 planks -> 2
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            return stack_named("minecraft:oak_trapdoor", 2);
        }
        // White bed: 3 white_wool over 3 planks -> 1
        if is_named(c[0], "minecraft:white_wool") && c[1] == c[0] && c[2] == c[0]
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            return stack_named("minecraft:white_bed", 1);
        }
    }

    // --- 3x3 recipes ---------------------------------------------------------------
    if n.w == 3 && n.h == 3 {
        let m = c[0];

        // Pickaxes: [M, M, M, 0, S, 0, 0, S, 0]
        if c[1] == m && c[2] == m && c[3] == air && c[4] == s && c[5] == air && c[6] == air && c[7] == s && c[8] == air {
            let pk = tool_pickaxe_id(m);
            if pk != air { return item::ItemStack { item_id: pk, count: 1 }; }
        }

        // Chestplate: [M, 0, M, M, M, M, M, M, M]
        if m != air && c[1] == air && c[2] == m && c[3] == m && c[4] == m && c[5] == m && c[6] == m && c[7] == m && c[8] == m {
            let cp = armor_chestplate_id(m);
            if cp != air { return item::ItemStack { item_id: cp, count: 1 }; }
        }

        // Leggings: [M, M, M, M, 0, M, M, 0, M]
        if m != air && c[1] == m && c[2] == m && c[3] == m && c[4] == air && c[5] == m && c[6] == m && c[7] == air && c[8] == m {
            let lg = armor_leggings_id(m);
            if lg != air { return item::ItemStack { item_id: lg, count: 1 }; }
        }

        // Chest: ring of planks with empty center
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && c[4] == air && is_any_plank(c[5])
            && is_any_plank(c[6]) && is_any_plank(c[7]) && is_any_plank(c[8]) {
            return item::ItemStack { item_id: item::ITEM_CHEST, count: 1 };
        }

        // Furnace: ring of cobblestone with empty center
        if is_stone_tool_mat(c[0]) && is_stone_tool_mat(c[1]) && is_stone_tool_mat(c[2])
            && is_stone_tool_mat(c[3]) && c[4] == air && is_stone_tool_mat(c[5])
            && is_stone_tool_mat(c[6]) && is_stone_tool_mat(c[7]) && is_stone_tool_mat(c[8]) {
            return item::ItemStack { item_id: item::ITEM_FURNACE, count: 1 };
        }

        // Blast Furnace: 5 iron ingots top/sides, furnace center, 3 smooth_stone bottom
        let fe = item::ITEM_IRON_INGOT;
        if c[0] == fe && c[1] == fe && c[2] == fe
            && c[3] == fe && c[4] == item::ITEM_FURNACE && c[5] == fe
            && is_named(c[6], "minecraft:smooth_stone") && c[7] == c[6] && c[8] == c[6] {
            return stack_named("minecraft:blast_furnace", 1);
        }

        // Smoker: 4 logs in + around furnace
        if c[0] == air && is_any_log(c[1]) && c[2] == air
            && is_any_log(c[3]) && c[4] == item::ITEM_FURNACE && is_any_log(c[5])
            && c[6] == air && is_any_log(c[7]) && c[8] == air {
            return stack_named("minecraft:smoker", 1);
        }

        // Redstone Lamp: 4 redstone in + around glowstone
        if c[0] == air && c[1] == item::ITEM_REDSTONE && c[2] == air
            && c[3] == item::ITEM_REDSTONE && is_named(c[4], "minecraft:glowstone") && c[5] == item::ITEM_REDSTONE
            && c[6] == air && c[7] == item::ITEM_REDSTONE && c[8] == air {
            return item::ItemStack { item_id: item::ITEM_REDSTONE_LAMP, count: 1 };
        }

        // TNT: checkerboard 5 gunpowder + 4 sand
        if is_named(c[0], "minecraft:gunpowder") && c[1] == item::ITEM_SAND && c[2] == c[0]
            && c[3] == item::ITEM_SAND && c[4] == c[0] && c[5] == item::ITEM_SAND
            && c[6] == c[0] && c[7] == item::ITEM_SAND && c[8] == c[0] {
            return item::ItemStack { item_id: item::ITEM_TNT, count: 1 };
        }

        // Ladder: [S, 0, S, S, S, S, S, 0, S] -> 3
        if c[0] == s && c[1] == air && c[2] == s && c[3] == s && c[4] == s && c[5] == s && c[6] == s && c[7] == air && c[8] == s {
            return stack_named("minecraft:ladder", 3);
        }

        // Rail: [Fe, 0, Fe, Fe, S, Fe, Fe, 0, Fe] -> 16
        if c[0] == fe && c[1] == air && c[2] == fe && c[3] == fe && c[4] == s && c[5] == fe && c[6] == fe && c[7] == air && c[8] == fe {
            return stack_named("minecraft:rail", 16);
        }

        // Shield: [P, Fe, P, P, P, P, 0, P, 0] -> 1
        if is_any_plank(c[0]) && c[1] == fe && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5])
            && c[6] == air && is_any_plank(c[7]) && c[8] == air {
            return stack_named("minecraft:shield", 1);
        }

        // Bow (left or right facing): 3 sticks + 3 string
        let str_id = named("minecraft:string");
        if str_id != air {
            let bow_r = c[0] == air && c[1] == s && c[2] == str_id && c[3] == s && c[4] == air && c[5] == str_id && c[6] == air && c[7] == s && c[8] == str_id;
            let bow_l = c[0] == str_id && c[1] == s && c[2] == air && c[3] == str_id && c[4] == air && c[5] == s && c[6] == str_id && c[7] == s && c[8] == air;
            if bow_r || bow_l { return stack_named("minecraft:bow", 1); }
        }

        // Stairs (left or right): oak_stairs & cobblestone_stairs
        let left_stairs = c[0] != air && c[1] == air && c[2] == air && c[3] == c[0] && c[4] == c[0] && c[5] == air && c[6] == c[0] && c[7] == c[0] && c[8] == c[0];
        let right_stairs = c[0] == air && c[1] == air && c[2] != air && c[3] == air && c[4] == c[2] && c[5] == c[2] && c[6] == c[2] && c[7] == c[2] && c[8] == c[2];
        if left_stairs || right_stairs {
            let smat = if left_stairs { c[0] } else { c[2] };
            if is_any_plank(smat) { return stack_named("minecraft:oak_stairs", 4); }
            if smat == item::ITEM_COBBLESTONE { return stack_named("minecraft:cobblestone_stairs", 4); }
        }

        // Bookshelf: top/bottom 3 planks, middle 3 books
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_named(c[3], "minecraft:book") && c[4] == c[3] && c[5] == c[3]
            && is_any_plank(c[6]) && is_any_plank(c[7]) && is_any_plank(c[8]) {
            return stack_named("minecraft:bookshelf", 1);
        }

        // Oak Sign: top 6 planks + bottom-center stick -> 3
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5])
            && c[6] == air && c[7] == s && c[8] == air {
            return stack_named("minecraft:oak_sign", 3);
        }

        // Golden Apple: 8 gold ingots around apple
        let au = item::ITEM_GOLD_INGOT;
        if c[0] == au && c[1] == au && c[2] == au
            && c[3] == au && c[4] == item::ITEM_APPLE && c[5] == au
            && c[6] == au && c[7] == au && c[8] == au {
            return stack_named("minecraft:golden_apple", 1);
        }

        // Cake: 3 milk_bucket, sugar + egg + sugar, 3 wheat
        if is_named(c[0], "minecraft:milk_bucket") && c[1] == c[0] && c[2] == c[0]
            && is_named(c[3], "minecraft:sugar") && is_named(c[4], "minecraft:egg") && c[5] == c[3]
            && c[6] == item::ITEM_WHEAT && c[7] == item::ITEM_WHEAT && c[8] == item::ITEM_WHEAT {
            return stack_named("minecraft:cake", 1);
        }

        // 3x3 Storage blocks (9 identical items)
        if m != air && c[1] == m && c[2] == m && c[3] == m && c[4] == m && c[5] == m && c[6] == m && c[7] == m && c[8] == m {
            let blk = storage_block_for_9(m);
            if blk != air { return item::ItemStack { item_id: blk, count: 1 }; }
        }
    }

    // Shapeless fallback across original grid.
    let total = (width as i64) * height;
    return match_shapeless(grid, total);
}

// Evaluate a live ItemStack grid without mutating it.
fn preview_stacks(grid: const item::ItemStack[:], width: i32, height: i32) -> item::ItemStack {
    var ids: u16[9] = [0; 9];
    let total = (width as i64) * height;
    if total <= 0 || total > 9 || grid.len < total { return item::empty_stack(); }
    for i in total {
        ids[i] = if item::is_empty(grid[i]) { item::ITEM_AIR } else { grid[i].item_id };
    }
    return match_grid(ids[..total], width, height);
}

// Craft one output stack and consume 1 item from each non-empty ingredient slot.
fn craft_once(grid: item::ItemStack[:], width: i32, height: i32) -> item::ItemStack, bool {
    let result = preview_stacks(grid, width, height);
    if item::is_empty(result) { return item::empty_stack(), false; }
    let total = (width as i64) * height;
    for i in total {
        if !item::is_empty(grid[i]) {
            if grid[i].count <= 1 {
                grid[i] = item::empty_stack();
            } else {
                grid[i].count--;
            }
        }
    }
    return result, true;
}
