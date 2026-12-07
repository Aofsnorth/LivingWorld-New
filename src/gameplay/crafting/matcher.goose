// Edition-agnostic shapeless & shaped crafting recipe matcher (Java 26.3 Wilderness Bound).
//
// Public invariants:
// - Pure deterministic matcher: normalizes arbitrary 2x2/3x3 grids to tight `NormGrid` bounding boxes before matching.
// - Empty or unrecognized grids always return `item::empty_stack()`.
namespace crafting;

import std;
import gameplay.item;
import gameplay.crafting.helpers;

import gameplay.crafting.matcher_shapeless;

fn tool_spear_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return named("minecraft:wooden_spear"); }
    if is_stone_tool_mat(mat) { return named("minecraft:stone_spear"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_spear"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_spear"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_spear"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_spear"); }
    return item::ITEM_AIR;
}

fn is_any_egg(id: u16) -> bool {
    return is_named(id, "minecraft:egg")
        || is_named(id, "minecraft:blue_egg")
        || is_named(id, "minecraft:brown_egg");
}

fn match_grid(grid: const u16[:], width: i32, height: i32) -> item::ItemStack {
    let n = normalize(grid, width, height);
    if n.w == 0 || n.h == 0 { return item::empty_stack(); }

    let c = n.cells;
    let s = item::ITEM_STICK;
    let air = item::ITEM_AIR;

    // --- 1x1 recipes ---------------------------------------------------------------
    if n.w == 1 && n.h == 1 {
        if is_named(c[0], "minecraft:bamboo_block") || is_named(c[0], "minecraft:stripped_bamboo_block") {
            return stack_named("minecraft:bamboo_planks", 2);
        }
        let pl = planks_for_log(c[0]);
        if pl != air { return item::ItemStack { item_id: pl, count: 4 }; }
        let unpacked = unpack_storage_block(c[0]);
        if unpacked != air { return item::ItemStack { item_id: unpacked, count: 9 }; }
        if is_any_plank(c[0]) { return wood_variant_stack(c[0], true, "_button", 1); }
        if c[0] == item::ITEM_STONE { return stack_named("minecraft:stone_button", 1); }
        if is_named(c[0], "minecraft:polished_blackstone") { return stack_named("minecraft:polished_blackstone_button", 1); }
        if is_named(c[0], "minecraft:sugar_cane") { return stack_named("minecraft:sugar", 1); }
        if is_named(c[0], "minecraft:honey_bottle") { return stack_named("minecraft:sugar", 3); }
        if is_named(c[0], "minecraft:bone") { return stack_named("minecraft:bone_meal", 3); }
        if is_named(c[0], "minecraft:blaze_rod") { return stack_named("minecraft:blaze_powder", 2); }
        if is_named(c[0], "minecraft:melon_slice") { return stack_named("minecraft:melon_seeds", 1); }
        if is_named(c[0], "minecraft:pumpkin") { return stack_named("minecraft:pumpkin_seeds", 4); }
    }

    // --- 2x1 recipes (pressure plates, carpets) ------------------------------------
    if n.w == 2 && n.h == 1 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) {
            return wood_variant_stack(c[0], c[0] == c[1], "_pressure_plate", 1);
        }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE {
            return stack_named("minecraft:stone_pressure_plate", 1);
        }
        if is_named(c[0], "minecraft:polished_blackstone") && c[1] == c[0] {
            return stack_named("minecraft:polished_blackstone_pressure_plate", 1);
        }
        if c[0] == item::ITEM_IRON_INGOT && c[1] == item::ITEM_IRON_INGOT {
            return stack_named("minecraft:heavy_weighted_pressure_plate", 1);
        }
        if c[0] == item::ITEM_GOLD_INGOT && c[1] == item::ITEM_GOLD_INGOT {
            return stack_named("minecraft:light_weighted_pressure_plate", 1);
        }
        if c[0] == c[1] {
            let carpet = replace_suffix_item(c[0], "_wool", "_carpet");
            if carpet != air { return item::ItemStack { item_id: carpet, count: 3 }; }
        }
    }

    // --- 1x2 recipes (sticks, torches, redstone torch, lever, sticky_piston) -------
    if n.w == 1 && n.h == 2 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) {
            return item::ItemStack { item_id: s, count: 4 };
        }
        if is_named(c[0], "minecraft:bamboo") && c[1] == c[0] {
            return item::ItemStack { item_id: s, count: 1 };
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
        if is_named(c[0], "minecraft:slime_ball") && is_named(c[1], "minecraft:piston") {
            return stack_named("minecraft:sticky_piston", 1);
        }
    }

    // --- 2x2 recipes (crafting table, wood bark blocks, shears, sandstone, bricks, stone_bricks, glowstone) ---
    if n.w == 2 && n.h == 2 {
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2]) && is_any_plank(c[3]) {
            return item::ItemStack { item_id: item::ITEM_CRAFTING_TABLE, count: 1 };
        }
        if c[0] != air && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            let wood_blk = replace_suffix_item(c[0], "_log", "_wood");
            if wood_blk != air { return item::ItemStack { item_id: wood_blk, count: 3 }; }
            if !is_named(c[0], "minecraft:mushroom_stem") {
                let hyphae_blk = replace_suffix_item(c[0], "_stem", "_hyphae");
                if hyphae_blk != air { return item::ItemStack { item_id: hyphae_blk, count: 3 }; }
            }
        }
        if c[0] == item::ITEM_SAND && c[1] == item::ITEM_SAND && c[2] == item::ITEM_SAND && c[3] == item::ITEM_SAND {
            return stack_named("minecraft:sandstone", 1);
        }
        if is_named(c[0], "minecraft:red_sand") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:red_sandstone", 1);
        }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE && c[2] == item::ITEM_STONE && c[3] == item::ITEM_STONE {
            return stack_named("minecraft:stone_bricks", 4);
        }
        if is_named(c[0], "minecraft:brick") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:bricks", 1);
        }
        if is_named(c[0], "minecraft:nether_brick") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:nether_bricks", 1);
        }
        if is_named(c[0], "minecraft:quartz") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:quartz_block", 1);
        }
        if is_named(c[0], "minecraft:amethyst_shard") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:amethyst_block", 1);
        }
        if is_named(c[0], "minecraft:pointed_dripstone") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:dripstone_block", 1);
        }
        if is_named(c[0], "minecraft:glowstone_dust") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:glowstone", 1);
        }
        if is_named(c[0], "minecraft:snowball") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:snow_block", 1);
        }
        if is_named(c[0], "minecraft:honey_bottle") && c[1] == c[0] && c[2] == c[0] && c[3] == c[0] {
            return stack_named("minecraft:honey_block", 1);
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

    // --- 3x1 recipes (bread, straw_bed, slabs, cushions, concrete_slab, wool_slab, paper, cookie) ---
    if n.w == 3 && n.h == 1 {
        if c[0] == item::ITEM_WHEAT && c[1] == item::ITEM_WHEAT && c[2] == item::ITEM_WHEAT {
            return item::ItemStack { item_id: item::ITEM_BREAD, count: 1 };
        }
        // Wilderness Bound 26.3: 3 hay_block -> 4 straw_bed
        if is_named(c[0], "minecraft:hay_block") && c[1] == c[0] && c[2] == c[0] {
            return stack_named("minecraft:straw_bed", 4);
        }
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2]) {
            let same = c[0] == c[1] && c[1] == c[2];
            return wood_variant_stack(c[0], same, "_slab", 6);
        }
        if c[0] == item::ITEM_COBBLESTONE && c[1] == item::ITEM_COBBLESTONE && c[2] == item::ITEM_COBBLESTONE {
            return stack_named("minecraft:cobblestone_slab", 6);
        }
        if c[0] == item::ITEM_STONE && c[1] == item::ITEM_STONE && c[2] == item::ITEM_STONE {
            return stack_named("minecraft:stone_slab", 6);
        }
        if c[0] != air && c[1] == c[0] && c[2] == c[0] {
            // Wilderness Bound 26.3: 3 <color>_concrete -> 6 <color>_concrete_slab
            let conc_slab = replace_suffix_item(c[0], "_concrete", "_concrete_slab");
            if conc_slab != air { return item::ItemStack { item_id: conc_slab, count: 6 }; }
            // Wilderness Bound 26.3: 3 <color>_wool_slab -> 1 <color>_cushion
            let cushion = replace_suffix_item(c[0], "_wool_slab", "_cushion");
            if cushion != air { return item::ItemStack { item_id: cushion, count: 1 }; }
            // Wilderness Bound 26.3: 3 <color>_wool -> 6 <color>_wool_slab
            let wool_slab = replace_suffix_item(c[0], "_wool", "_wool_slab");
            if wool_slab != air { return item::ItemStack { item_id: wool_slab, count: 6 }; }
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
        if same_tool_mat(c[0], c[1]) && c[2] == s {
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
        if is_named(c[0], "minecraft:copper_ingot") && c[1] == c[0] && c[2] == c[0] {
            return stack_named("minecraft:lightning_rod", 1);
        }
    }

    // --- 2x3 recipes (axes, hoes, doors, smithing_table) ---------------------------
    if n.w == 2 && n.h == 3 {
        // Wood doors: 2x3 planks -> 3 *_door (including poplar_door)
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            let same = c[0] == c[1] && c[1] == c[2] && c[2] == c[3] && c[3] == c[4] && c[4] == c[5];
            return wood_variant_stack(c[0], same, "_door", 3);
        }
        // Smithing Table: 2 iron ingots over 4 planks
        let fe = item::ITEM_IRON_INGOT;
        if c[0] == fe && c[1] == fe
            && is_any_plank(c[2]) && is_any_plank(c[3])
            && is_any_plank(c[4]) && is_any_plank(c[5]) {
            return stack_named("minecraft:smithing_table", 1);
        }
        let m = c[0];
        // Axes (left or right mirrored)
        let left_axe = same_tool_mat(m, c[1]) && same_tool_mat(m, c[2]) && c[3] == s && c[4] == air && c[5] == s;
        let right_axe = same_tool_mat(m, c[1]) && c[2] == s && same_tool_mat(m, c[3]) && c[4] == s && c[5] == air;
        if left_axe || right_axe {
            let ax = tool_axe_id(m);
            if ax != air { return item::ItemStack { item_id: ax, count: 1 }; }
        }
        // Hoes (left or right mirrored)
        let left_hoe = same_tool_mat(m, c[1]) && c[2] == air && c[3] == s && c[4] == air && c[5] == s;
        let right_hoe = same_tool_mat(m, c[1]) && c[2] == s && c[3] == air && c[4] == s && c[5] == air;
        if left_hoe || right_hoe {
            let ho = tool_hoe_id(m);
            if ho != air { return item::ItemStack { item_id: ho, count: 1 }; }
        }
    }

    // --- 3x2 recipes (helmets, boots, bucket, bowl, bed, fences, fence_gate, trapdoor, boat, brewing_stand, grindstone) ---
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
        // Glass Bottle: [Glass, 0, Glass, 0, Glass, 0] -> 3
        if c[0] == item::ITEM_GLASS && c[1] == air && c[2] == item::ITEM_GLASS && c[3] == air && c[4] == item::ITEM_GLASS && c[5] == air {
            return stack_named("minecraft:glass_bottle", 3);
        }
        // Wood boat: [P, 0, P, P, P, P]
        if is_any_plank(c[0]) && c[1] == air && is_any_plank(c[2]) && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            let same = c[0] == c[2] && c[2] == c[3] && c[3] == c[4] && c[4] == c[5];
            return wood_variant_stack(c[0], same, "_boat", 1);
        }
        // Wood fence: [P, S, P, P, S, P] -> 3
        if is_any_plank(c[0]) && c[1] == s && is_any_plank(c[2]) && is_any_plank(c[3]) && c[4] == s && is_any_plank(c[5]) {
            let same = c[0] == c[2] && c[2] == c[3] && c[3] == c[5];
            return wood_variant_stack(c[0], same, "_fence", 3);
        }
        // Wood fence gate: [S, P, S, S, P, S] -> 1
        if c[0] == s && is_any_plank(c[1]) && c[2] == s && c[3] == s && is_any_plank(c[4]) && c[5] == s {
            return wood_variant_stack(c[1], c[1] == c[4], "_fence_gate", 1);
        }
        // Wood trapdoor: 6 planks -> 2
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            let same = c[0] == c[1] && c[1] == c[2] && c[2] == c[3] && c[3] == c[4] && c[4] == c[5];
            return wood_variant_stack(c[0], same, "_trapdoor", 2);
        }
        // Colored beds (all 16 colors): 3 <color>_wool over 3 planks -> 1 <color>_bed
        if c[0] != air && c[1] == c[0] && c[2] == c[0]
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5]) {
            let bed_id = replace_suffix_item(c[0], "_wool", "_bed");
            if bed_id != air { return item::ItemStack { item_id: bed_id, count: 1 }; }
        }
        // Brewing Stand: [0, BlazeRod, 0, Cobble, Cobble, Cobble]
        if c[0] == air && is_named(c[1], "minecraft:blaze_rod") && c[2] == air
            && is_stone_tool_mat(c[3]) && is_stone_tool_mat(c[4]) && is_stone_tool_mat(c[5]) {
            return stack_named("minecraft:brewing_stand", 1);
        }
        // Grindstone: [S, StoneSlab, S, P, 0, P]
        if c[0] == s && is_named(c[1], "minecraft:stone_slab") && c[2] == s
            && is_any_plank(c[3]) && c[4] == air && is_any_plank(c[5]) {
            return stack_named("minecraft:grindstone", 1);
        }
        // Glass Pane: 6 glass -> 16 glass_pane
        if c[0] == item::ITEM_GLASS && c[1] == item::ITEM_GLASS && c[2] == item::ITEM_GLASS
            && c[3] == item::ITEM_GLASS && c[4] == item::ITEM_GLASS && c[5] == item::ITEM_GLASS {
            return stack_named("minecraft:glass_pane", 16);
        }
        // Iron Bars: 6 iron_ingot -> 16 iron_bars
        if c[0] == fe && c[1] == fe && c[2] == fe && c[3] == fe && c[4] == fe && c[5] == fe {
            return stack_named("minecraft:iron_bars", 16);
        }
    }

    // --- 3x3 recipes ---------------------------------------------------------------
    if n.w == 3 && n.h == 3 {
        let m = c[0];
        let fe = item::ITEM_IRON_INGOT;

        // Decorated Pot (Java 26.3): diamond of 4 bricks and/or *_pottery_sherd
        if c[0] == air && is_pot_ingredient(c[1]) && c[2] == air
            && is_pot_ingredient(c[3]) && c[4] == air && is_pot_ingredient(c[5])
            && c[6] == air && is_pot_ingredient(c[7]) && c[8] == air {
            return stack_named("minecraft:decorated_pot", 1);
        }

        // Crafter: [Fe, Fe, Fe, Fe, CraftingTable, Fe, Redstone, Dropper, Redstone]
        if c[0] == fe && c[1] == fe && c[2] == fe
            && c[3] == fe && c[4] == item::ITEM_CRAFTING_TABLE && c[5] == fe
            && c[6] == item::ITEM_REDSTONE && is_named(c[7], "minecraft:dropper") && c[8] == item::ITEM_REDSTONE {
            return stack_named("minecraft:crafter", 1);
        }

        // Enchanting Table: [0, Book, 0, Diamond, Obsidian, Diamond, Obsidian, Obsidian, Obsidian]
        let obs = named("minecraft:obsidian");
        if obs != air && c[0] == air && is_named(c[1], "minecraft:book") && c[2] == air
            && c[3] == item::ITEM_DIAMOND && c[4] == obs && c[5] == item::ITEM_DIAMOND
            && c[6] == obs && c[7] == obs && c[8] == obs {
            return stack_named("minecraft:enchanting_table", 1);
        }

        // Anvil: [IronBlock, IronBlock, IronBlock, 0, Fe, 0, Fe, Fe, Fe]
        let ib = named("minecraft:iron_block");
        if ib != air && c[0] == ib && c[1] == ib && c[2] == ib
            && c[3] == air && c[4] == fe && c[5] == air
            && c[6] == fe && c[7] == fe && c[8] == fe {
            return stack_named("minecraft:anvil", 1);
        }

        // Hopper: [Fe, 0, Fe, Fe, Chest, Fe, 0, Fe, 0]
        if c[0] == fe && c[1] == air && c[2] == fe
            && c[3] == fe && c[4] == item::ITEM_CHEST && c[5] == fe
            && c[6] == air && c[7] == fe && c[8] == air {
            return stack_named("minecraft:hopper", 1);
        }

        // Beacon: [Glass, Glass, Glass, Glass, NetherStar, Glass, Obsidian, Obsidian, Obsidian]
        if obs != air && c[0] == item::ITEM_GLASS && c[1] == item::ITEM_GLASS && c[2] == item::ITEM_GLASS
            && c[3] == item::ITEM_GLASS && is_named(c[4], "minecraft:nether_star") && c[5] == item::ITEM_GLASS
            && c[6] == obs && c[7] == obs && c[8] == obs {
            return stack_named("minecraft:beacon", 1);
        }

        // Pickaxes: [M, M, M, 0, S, 0, 0, S, 0]
        if same_tool_mat(m, c[1]) && same_tool_mat(m, c[2]) && c[3] == air && c[4] == s && c[5] == air && c[6] == air && c[7] == s && c[8] == air {
            let pk = tool_pickaxe_id(m);
            if pk != air { return item::ItemStack { item_id: pk, count: 1 }; }
        }

        // Spears (Java 26.3, left or right diagonal): [0, 0, M, 0, S, 0, S, 0, 0]
        let spear_r = c[0] == air && c[1] == air && c[2] != air && c[3] == air && c[4] == s && c[5] == air && c[6] == s && c[7] == air && c[8] == air;
        let spear_l = c[0] != air && c[1] == air && c[2] == air && c[3] == air && c[4] == s && c[5] == air && c[6] == air && c[7] == air && c[8] == s;
        if spear_r || spear_l {
            let sp = tool_spear_id(if spear_r { c[2] } else { c[0] });
            if sp != air { return item::ItemStack { item_id: sp, count: 1 }; }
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

        // TNT: checkerboard 5 gunpowder + 4 sand/red_sand
        let sand1 = c[1] == item::ITEM_SAND || is_named(c[1], "minecraft:red_sand");
        let sand3 = c[3] == item::ITEM_SAND || is_named(c[3], "minecraft:red_sand");
        let sand5 = c[5] == item::ITEM_SAND || is_named(c[5], "minecraft:red_sand");
        let sand7 = c[7] == item::ITEM_SAND || is_named(c[7], "minecraft:red_sand");
        if is_named(c[0], "minecraft:gunpowder") && sand1 && c[2] == c[0]
            && sand3 && c[4] == c[0] && sand5
            && c[6] == c[0] && sand7 && c[8] == c[0] {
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

        // Piston: [P, P, P, Cobble, Fe, Cobble, Cobble, Redstone, Cobble]
        let cob = item::ITEM_COBBLESTONE;
        let red = item::ITEM_REDSTONE;
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && c[3] == cob && c[4] == fe && c[5] == cob
            && c[6] == cob && c[7] == red && c[8] == cob {
            return stack_named("minecraft:piston", 1);
        }

        // Dropper / Dispenser: [Cobble, Cobble, Cobble, Cobble, 0|Bow, Cobble, Cobble, Redstone, Cobble]
        if c[0] == cob && c[1] == cob && c[2] == cob
            && c[3] == cob && c[5] == cob
            && c[6] == cob && c[7] == red && c[8] == cob {
            if c[4] == air { return stack_named("minecraft:dropper", 1); }
            if is_named(c[4], "minecraft:bow") { return stack_named("minecraft:dispenser", 1); }
        }

        // Observer (left or right facing): [Cobble x3, Redstone, Redstone, Quartz, Cobble x3]
        if c[0] == cob && c[1] == cob && c[2] == cob
            && c[6] == cob && c[7] == cob && c[8] == cob {
            let qtz = named("minecraft:quartz");
            if qtz != air && ((c[3] == red && c[4] == red && c[5] == qtz) || (c[3] == qtz && c[4] == red && c[5] == red)) {
                return stack_named("minecraft:observer", 1);
            }
        }

        // Bow / Fishing Rod (left or right facing)
        let str_id = named("minecraft:string");
        if str_id != air {
            let bow_r = c[0] == air && c[1] == s && c[2] == str_id && c[3] == s && c[4] == air && c[5] == str_id && c[6] == air && c[7] == s && c[8] == str_id;
            let bow_l = c[0] == str_id && c[1] == s && c[2] == air && c[3] == str_id && c[4] == air && c[5] == s && c[6] == str_id && c[7] == s && c[8] == air;
            if bow_r || bow_l { return stack_named("minecraft:bow", 1); }
            let rod_r = c[0] == air && c[1] == air && c[2] == s && c[3] == air && c[4] == s && c[5] == str_id && c[6] == s && c[7] == air && c[8] == str_id;
            let rod_l = c[0] == s && c[1] == air && c[2] == air && c[3] == str_id && c[4] == s && c[5] == air && c[6] == str_id && c[7] == air && c[8] == s;
            if rod_r || rod_l { return stack_named("minecraft:fishing_rod", 1); }
        }

        // Stairs (left or right): wood planks (incl. poplar_stairs), cobblestone, *_concrete_stairs, *_wool_stairs
        let left_stairs = c[0] != air && c[1] == air && c[2] == air && c[3] == c[0] && c[4] == c[0] && c[5] == air && c[6] == c[0] && c[7] == c[0] && c[8] == c[0];
        let right_stairs = c[0] == air && c[1] == air && c[2] != air && c[3] == air && c[4] == c[2] && c[5] == c[2] && c[6] == c[2] && c[7] == c[2] && c[8] == c[2];
        if left_stairs || right_stairs {
            let smat = if left_stairs { c[0] } else { c[2] };
            if is_any_plank(smat) { return wood_variant_stack(smat, true, "_stairs", 4); }
            if smat == item::ITEM_COBBLESTONE { return stack_named("minecraft:cobblestone_stairs", 4); }
            let conc_stairs = replace_suffix_item(smat, "_concrete", "_concrete_stairs");
            if conc_stairs != air { return item::ItemStack { item_id: conc_stairs, count: 4 }; }
            let wool_stairs = replace_suffix_item(smat, "_wool", "_wool_stairs");
            if wool_stairs != air { return item::ItemStack { item_id: wool_stairs, count: 4 }; }
        }

        // Bookshelf: top/bottom 3 planks, middle 3 books
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_named(c[3], "minecraft:book") && c[4] == c[3] && c[5] == c[3]
            && is_any_plank(c[6]) && is_any_plank(c[7]) && is_any_plank(c[8]) {
            return stack_named("minecraft:bookshelf", 1);
        }

        // Wood Sign: top 6 planks + bottom-center stick -> 3
        if is_any_plank(c[0]) && is_any_plank(c[1]) && is_any_plank(c[2])
            && is_any_plank(c[3]) && is_any_plank(c[4]) && is_any_plank(c[5])
            && c[6] == air && c[7] == s && c[8] == air {
            let same = c[0] == c[1] && c[1] == c[2] && c[2] == c[3] && c[3] == c[4] && c[4] == c[5];
            return wood_variant_stack(c[0], same, "_sign", 3);
        }

        // Golden Apple: 8 gold ingots around apple
        let au = item::ITEM_GOLD_INGOT;
        if c[0] == au && c[1] == au && c[2] == au
            && c[3] == au && c[4] == item::ITEM_APPLE && c[5] == au
            && c[6] == au && c[7] == au && c[8] == au {
            return stack_named("minecraft:golden_apple", 1);
        }

        // Cake: 3 milk_bucket, sugar + #minecraft:eggs + sugar, 3 wheat
        if is_named(c[0], "minecraft:milk_bucket") && c[1] == c[0] && c[2] == c[0]
            && is_named(c[3], "minecraft:sugar") && is_any_egg(c[4]) && c[5] == c[3]
            && c[6] == item::ITEM_WHEAT && c[7] == item::ITEM_WHEAT && c[8] == item::ITEM_WHEAT {
            return stack_named("minecraft:cake", 1);
        }

        // 3x3 Storage blocks (9 identical items)
        if m != air && c[1] == m && c[2] == m && c[3] == m && c[4] == m && c[5] == m && c[6] == m && c[7] == m && c[8] == m {
            let blk = storage_block_for_9(m);
            if blk != air { return item::ItemStack { item_id: blk, count: 1 }; }
            if is_named(m, "minecraft:bamboo") { return stack_named("minecraft:bamboo_block", 1); }
        }
    }

    // Shapeless fallback across original grid.
    let raw_total = (width as i64) * height;
    let total = if raw_total < 0 { 0 } else if raw_total > grid.len { grid.len } else { raw_total };
    return match_shapeless(grid, total);
}

// Evaluate a live ItemStack grid without mutating it.
fn preview_stacks(grid: const item::ItemStack[:], width: i32, height: i32) -> item::ItemStack {
    if width <= 0 || height <= 0 || width > 3 || height > 3 { return item::empty_stack(); }
    var ids: u16[9] = [0; 9];
    let total = (width as i64) * height;
    if total <= 0 || total > 9 || grid.len < total { return item::empty_stack(); }
    var non_empty: i32 = 0;
    var ne0:       i64 = -1;
    var ne1:       i64 = -1;
    for i in total {
        if item::is_empty(grid[i]) {
            ids[i] = item::ITEM_AIR;
        } else {
            ids[i] = grid[i].item_id;
            if non_empty == 0 { ne0 = i; } else if non_empty == 1 { ne1 = i; }
            non_empty++;
        }
    }
    if non_empty == 2 {
        let repaired = match_shapeless_repair_stacks(grid, total);
        if !item::is_empty(repaired) { return repaired; }
        if grid[ne0].item_id == grid[ne1].item_id && is_repairable_gear(grid[ne0].item_id) {
            return item::empty_stack();
        }
    }
    return match_grid(ids[..total], width, height);
}

// Craft one output stack and consume 1 item from each non-empty ingredient slot.
// - When an input slot has `count == 1`, any container remainder replaces the slot in-place.
// - When an input slot has `count > 1`, the stack is decremented and any container remainder
//   is written to `out_remainders` (up to `out_remainders.len`).
// Returns `(output, crafted, remainder_count_written)`.
fn craft_once_with_remainders(
    grid:           item::ItemStack[:],
    width:          i32,
    height:         i32,
    out_remainders: item::ItemStack[:],
) -> item::ItemStack, bool, i32 {
    let result = preview_stacks(grid, width, height);
    if item::is_empty(result) { return item::empty_stack(), false, 0; }
    let total = (width as i64) * height;
    var rem_count: i32 = 0;
    for i in total {
        if !item::is_empty(grid[i]) {
            let consumed_id = grid[i].item_id;
            let rem = crafting_remaining_item(consumed_id);
            if grid[i].count <= 1 {
                grid[i] = if rem != item::ITEM_AIR {
                    item::ItemStack { item_id: rem, count: 1 }
                } else {
                    item::empty_stack()
                };
            } else {
                grid[i].count--;
                if rem != item::ITEM_AIR && rem_count < out_remainders.len {
                    out_remainders[rem_count] = item::ItemStack { item_id: rem, count: 1 };
                    rem_count++;
                }
            }
        }
    }
    return result, true, rem_count;
}

// Craft one output stack and consume 1 item from each non-empty ingredient slot.
// Backward-compatible wrapper: replaces `count == 1` slots with remainders in-place;
// callers needing overflow remainders for `count > 1` stacks should call `craft_once_with_remainders`.
fn craft_once(grid: item::ItemStack[:], width: i32, height: i32) -> item::ItemStack, bool {
    var discard: item::ItemStack[1] = [item::empty_stack()];
    let result, ok, _ = craft_once_with_remainders(grid, width, height, discard[..0]);
    return result, ok;
}
