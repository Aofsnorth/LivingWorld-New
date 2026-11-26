// Furnace, blast furnace, and smoker smelting recipes, fuel burn times, and tick loop.
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;

fn find_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    for i in s.furnaces.len {
        if s.furnaces[i].active && s.furnaces[i].x == x && s.furnaces[i].y == y && s.furnaces[i].z == z {
            return i;
        }
    }
    return -1;
}

fn ensure_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_furnace_kind(s, x, y, z, FurnaceKind.Regular);
}

fn ensure_furnace_kind(s: Store&, x: i32, y: i32, z: i32, kind: FurnaceKind) -> i64 {
    let idx = find_furnace(s, x, y, z);
    if idx >= 0 {
        s.furnaces[idx].kind = kind;
        return idx;
    }
    for i in s.furnaces.len {
        if !s.furnaces[i].active {
            s.furnaces[i] = FurnaceData { x: x, y: y, z: z, kind: kind };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.furnaces.len;
    s.furnaces.push(FurnaceData { x: x, y: y, z: z, kind: kind });
    s.dirty = true;
    return nidx;
}

fn remove_furnace(s: Store&, x: i32, y: i32, z: i32) -> bool {
    let idx = find_furnace(s, x, y, z);
    if idx < 0 { return false; }
    s.furnaces[idx].active = false;
    s.dirty = true;
    return true;
}

// Blast-furnace-eligible ore/metal smelting recipes.
fn smelt_ore_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_RAW_IRON || is_named(input_id, "minecraft:iron_ore") || is_named(input_id, "minecraft:deepslate_iron_ore") {
        return item::ITEM_IRON_INGOT;
    }
    if input_id == item::ITEM_RAW_GOLD || is_named(input_id, "minecraft:gold_ore") || is_named(input_id, "minecraft:deepslate_gold_ore") || is_named(input_id, "minecraft:nether_gold_ore") {
        return item::ITEM_GOLD_INGOT;
    }
    if is_named(input_id, "minecraft:raw_copper") || is_named(input_id, "minecraft:copper_ore") || is_named(input_id, "minecraft:deepslate_copper_ore") {
        return item::id_by_name("minecraft:copper_ingot");
    }
    if is_named(input_id, "minecraft:diamond_ore") || is_named(input_id, "minecraft:deepslate_diamond_ore") {
        return item::ITEM_DIAMOND;
    }
    if is_named(input_id, "minecraft:emerald_ore") || is_named(input_id, "minecraft:deepslate_emerald_ore") {
        return item::id_by_name("minecraft:emerald");
    }
    if is_named(input_id, "minecraft:coal_ore") || is_named(input_id, "minecraft:deepslate_coal_ore") {
        return item::ITEM_COAL;
    }
    if is_named(input_id, "minecraft:lapis_ore") || is_named(input_id, "minecraft:deepslate_lapis_ore") {
        return item::id_by_name("minecraft:lapis_lazuli");
    }
    if is_named(input_id, "minecraft:redstone_ore") || is_named(input_id, "minecraft:deepslate_redstone_ore") {
        return item::id_by_name("minecraft:redstone");
    }
    if is_named(input_id, "minecraft:nether_quartz_ore") {
        return item::id_by_name("minecraft:quartz");
    }
    if is_named(input_id, "minecraft:ancient_debris") {
        return item::id_by_name("minecraft:netherite_scrap");
    }
    return item::ITEM_AIR;
}

// Smoker-eligible food cooking recipes.
fn smelt_food_result(input_id: u16) -> u16 {
    if is_named(input_id, "minecraft:beef") { return item::ITEM_COOKED_BEEF; }
    if is_named(input_id, "minecraft:porkchop") { return item::id_by_name("minecraft:cooked_porkchop"); }
    if is_named(input_id, "minecraft:chicken") { return item::id_by_name("minecraft:cooked_chicken"); }
    if is_named(input_id, "minecraft:mutton") { return item::id_by_name("minecraft:cooked_mutton"); }
    if is_named(input_id, "minecraft:rabbit") { return item::id_by_name("minecraft:cooked_rabbit"); }
    if is_named(input_id, "minecraft:cod") { return item::id_by_name("minecraft:cooked_cod"); }
    if is_named(input_id, "minecraft:salmon") { return item::id_by_name("minecraft:cooked_salmon"); }
    if is_named(input_id, "minecraft:potato") { return item::id_by_name("minecraft:baked_potato"); }
    if is_named(input_id, "minecraft:kelp") { return item::id_by_name("minecraft:dried_kelp"); }
    return item::ITEM_AIR;
}

// General block/misc smelting recipes (Regular furnace only).
fn smelt_misc_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_SAND || is_named(input_id, "minecraft:red_sand") { return item::ITEM_GLASS; }
    if input_id == item::ITEM_COBBLESTONE { return item::ITEM_STONE; }
    if input_id == item::ITEM_STONE { return item::id_by_name("minecraft:smooth_stone"); }
    if is_named(input_id, "minecraft:stone_bricks") { return item::id_by_name("minecraft:cracked_stone_bricks"); }
    if is_named(input_id, "minecraft:cobbled_deepslate") { return item::id_by_name("minecraft:deepslate"); }
    if input_id == item::ITEM_OAK_LOG
        || is_named(input_id, "minecraft:spruce_log")
        || is_named(input_id, "minecraft:birch_log")
        || is_named(input_id, "minecraft:jungle_log")
        || is_named(input_id, "minecraft:acacia_log")
        || is_named(input_id, "minecraft:dark_oak_log")
        || is_named(input_id, "minecraft:mangrove_log")
        || is_named(input_id, "minecraft:cherry_log")
        || is_named(input_id, "minecraft:pale_oak_log") {
        return named_or("minecraft:charcoal", item::ITEM_COAL);
    }
    if is_named(input_id, "minecraft:clay_ball") { return item::id_by_name("minecraft:brick"); }
    if is_named(input_id, "minecraft:clay") { return item::id_by_name("minecraft:terracotta"); }
    if is_named(input_id, "minecraft:netherrack") { return item::id_by_name("minecraft:nether_brick"); }
    if is_named(input_id, "minecraft:sandstone") { return item::id_by_name("minecraft:smooth_sandstone"); }
    if is_named(input_id, "minecraft:red_sandstone") { return item::id_by_name("minecraft:smooth_red_sandstone"); }
    if is_named(input_id, "minecraft:quartz_block") { return item::id_by_name("minecraft:smooth_quartz"); }
    if is_named(input_id, "minecraft:cactus") { return item::id_by_name("minecraft:green_dye"); }
    if is_named(input_id, "minecraft:wet_sponge") { return item::id_by_name("minecraft:sponge"); }
    return item::ITEM_AIR;
}

fn smelt_result(input_id: u16) -> u16 {
    let ore = smelt_ore_result(input_id);
    if ore != item::ITEM_AIR { return ore; }
    let food = smelt_food_result(input_id);
    if food != item::ITEM_AIR { return food; }
    return smelt_misc_result(input_id);
}

fn smelt_result_for_kind(input_id: u16, kind: FurnaceKind) -> u16 {
    return match kind {
        Regular => smelt_result(input_id),
        BlastFurnace => smelt_ore_result(input_id),
        Smoker => smelt_food_result(input_id),
    };
}

// Vanilla fuel burn durations in ticks (20 ticks/sec).
fn fuel_burn_ticks(fuel_id: u16) -> i32 {
    if fuel_id == item::ITEM_AIR { return 0; }
    if is_named(fuel_id, "minecraft:lava_bucket") { return 20000; }
    if is_named(fuel_id, "minecraft:coal_block") { return 16000; }
    if is_named(fuel_id, "minecraft:dried_kelp_block") { return 4000; }
    if is_named(fuel_id, "minecraft:blaze_rod") { return 2400; }
    if fuel_id == item::ITEM_COAL || is_named(fuel_id, "minecraft:charcoal") { return 1600; }
    if fuel_id == item::ITEM_OAK_LOG
        || fuel_id == item::ITEM_OAK_PLANKS
        || fuel_id == item::ITEM_CRAFTING_TABLE
        || fuel_id == item::ITEM_CHEST
        || is_named(fuel_id, "minecraft:spruce_log")
        || is_named(fuel_id, "minecraft:birch_log")
        || is_named(fuel_id, "minecraft:spruce_planks")
        || is_named(fuel_id, "minecraft:birch_planks")
        || is_named(fuel_id, "minecraft:oak_fence")
        || is_named(fuel_id, "minecraft:oak_stairs")
        || is_named(fuel_id, "minecraft:bookshelf") {
        return 300;
    }
    if fuel_id == item::ITEM_WOODEN_SWORD
        || fuel_id == item::ITEM_WOODEN_PICKAXE
        || fuel_id == item::ITEM_WOODEN_AXE
        || fuel_id == item::ITEM_WOODEN_SHOVEL
        || is_named(fuel_id, "minecraft:wooden_hoe")
        || is_named(fuel_id, "minecraft:bow") {
        return 200;
    }
    if is_named(fuel_id, "minecraft:oak_slab") { return 150; }
    if fuel_id == item::ITEM_STICK
        || is_named(fuel_id, "minecraft:oak_sapling")
        || is_named(fuel_id, "minecraft:white_wool")
        || is_named(fuel_id, "minecraft:bowl")
        || is_named(fuel_id, "minecraft:bamboo") {
        return 100;
    }
    return 0;
}

fn can_accept_output(out_stack: item::ItemStack, result_id: u16) -> bool {
    if result_id == item::ITEM_AIR { return false; }
    if item::is_empty(out_stack) { return true; }
    let max_st = item::props(result_id).max_stack;
    return out_stack.item_id == result_id && out_stack.count < max_st;
}

// Advance all active furnaces (regular, blast furnace, smoker) by 1 tick.
// Returns total number of items smelted this tick.
fn tick_furnaces(s: Store&) -> i32 {
    var smelted: i32 = 0;
    for &f in s.furnaces {
        if !f.active { continue; }
        let res_id = if !item::is_empty(f.input) { smelt_result_for_kind(f.input.item_id, f.kind) } else { item::ITEM_AIR };
        let can_smelt = can_accept_output(f.output, res_id);

        if f.burn_ticks > 0 {
            f.burn_ticks--;
        }
        if f.burn_ticks == 0 && can_smelt && !item::is_empty(f.fuel) {
            let bt = fuel_burn_ticks(f.fuel.item_id);
            if bt > 0 {
                f.burn_ticks = bt;
                f.burn_max = bt;
                if f.fuel.count <= 1 {
                    f.fuel = item::empty_stack();
                } else {
                    f.fuel.count--;
                }
                s.dirty = true;
            }
        }

        let target_ticks = cook_time_for(f.kind);
        if f.burn_ticks > 0 && can_smelt {
            f.cook_ticks++;
            if f.cook_ticks >= target_ticks {
                f.cook_ticks = 0;
                if f.input.count <= 1 {
                    f.input = item::empty_stack();
                } else {
                    f.input.count--;
                }
                if item::is_empty(f.output) {
                    f.output = item::ItemStack { item_id: res_id, count: 1 };
                } else {
                    f.output.count++;
                }
                smelted++;
                s.dirty = true;
            }
        } else {
            f.cook_ticks = 0;
        }
    }
    return smelted;
}

// --- LWC1 / LWC2 Binary Persistence ------------------------------------------------
