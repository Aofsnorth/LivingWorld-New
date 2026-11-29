// Furnace, blast furnace, and smoker smelting recipes, fuel burn times, XP extraction,
// lit block-state transitions, and 20 Hz tick loop.
namespace container;

import std;
import gameplay.blocks;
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
    let idx = find_furnace(s, x, y, z);
    if idx >= 0 { return idx; }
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

fn is_smeltable_log_or_wood(input_id: u16) -> bool {
    if input_id == item::ITEM_AIR { return false; }
    if input_id == item::ITEM_OAK_LOG { return true; }
    var name: u8[>..] = [];
    item::append_name(input_id, name);
    if item::has_prefix(name, "minecraft:crimson_") || item::has_prefix(name, "minecraft:warped_") {
        return false;
    }
    return item::has_suffix(name, "_log") || item::has_suffix(name, "_wood");
}

// General block/misc smelting recipes (Regular furnace only).
fn smelt_misc_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_SAND || is_named(input_id, "minecraft:red_sand") { return item::ITEM_GLASS; }
    if input_id == item::ITEM_COBBLESTONE { return item::ITEM_STONE; }
    if input_id == item::ITEM_STONE { return item::id_by_name("minecraft:smooth_stone"); }
    if is_named(input_id, "minecraft:stone_bricks") { return item::id_by_name("minecraft:cracked_stone_bricks"); }
    if is_named(input_id, "minecraft:cobbled_deepslate") { return item::id_by_name("minecraft:deepslate"); }
    if is_smeltable_log_or_wood(input_id) {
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

// Vanilla Java 26.3 XP awarded per smelted input item.
fn smelt_xp(input_id: u16) -> f32 {
    if input_id == item::ITEM_AIR { return 0.0; }
    if is_named(input_id, "minecraft:ancient_debris") { return 2.0; }
    if input_id == item::ITEM_RAW_GOLD
        || is_named(input_id, "minecraft:gold_ore")
        || is_named(input_id, "minecraft:deepslate_gold_ore")
        || is_named(input_id, "minecraft:nether_gold_ore")
        || is_named(input_id, "minecraft:diamond_ore")
        || is_named(input_id, "minecraft:deepslate_diamond_ore")
        || is_named(input_id, "minecraft:emerald_ore")
        || is_named(input_id, "minecraft:deepslate_emerald_ore")
        || is_named(input_id, "minecraft:cactus") {
        return 1.0;
    }
    if input_id == item::ITEM_RAW_IRON
        || is_named(input_id, "minecraft:iron_ore")
        || is_named(input_id, "minecraft:deepslate_iron_ore")
        || is_named(input_id, "minecraft:raw_copper")
        || is_named(input_id, "minecraft:copper_ore")
        || is_named(input_id, "minecraft:deepslate_copper_ore")
        || is_named(input_id, "minecraft:redstone_ore")
        || is_named(input_id, "minecraft:deepslate_redstone_ore") {
        return 0.7;
    }
    if is_named(input_id, "minecraft:beef")
        || is_named(input_id, "minecraft:porkchop")
        || is_named(input_id, "minecraft:chicken")
        || is_named(input_id, "minecraft:mutton")
        || is_named(input_id, "minecraft:rabbit")
        || is_named(input_id, "minecraft:cod")
        || is_named(input_id, "minecraft:salmon")
        || is_named(input_id, "minecraft:potato")
        || is_named(input_id, "minecraft:clay") {
        return 0.35;
    }
    if is_named(input_id, "minecraft:clay_ball") { return 0.3; }
    if is_named(input_id, "minecraft:lapis_ore")
        || is_named(input_id, "minecraft:deepslate_lapis_ore")
        || is_named(input_id, "minecraft:nether_quartz_ore") {
        return 0.2;
    }
    if is_smeltable_log_or_wood(input_id) || is_named(input_id, "minecraft:wet_sponge") {
        return 0.15;
    }
    if smelt_result(input_id) != item::ITEM_AIR {
        return 0.1;
    }
    return 0.0;
}

// Vanilla fuel burn durations in ticks (20 ticks/sec) for a Regular Furnace.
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
    if fuel_id == item::ITEM_STICK
        || is_named(fuel_id, "minecraft:bowl")
        || is_named(fuel_id, "minecraft:bamboo") {
        return 100;
    }

    var name: u8[>..] = [];
    item::append_name(fuel_id, name);
    // Nether wood (crimson/warped) is non-flammable in vanilla.
    if item::has_prefix(name, "minecraft:crimson_") || item::has_prefix(name, "minecraft:warped_") {
        return 0;
    }
    if item::has_suffix(name, "_planks")
        || item::has_suffix(name, "_log")
        || item::has_suffix(name, "_wood")
        || item::has_suffix(name, "_fence")
        || item::has_suffix(name, "_fence_gate")
        || item::has_suffix(name, "_trapdoor") {
        return 300;
    }
    if item::has_suffix(name, "_stairs") {
        if item::has_prefix(name, "minecraft:oak_")
            || item::has_prefix(name, "minecraft:spruce_")
            || item::has_prefix(name, "minecraft:birch_")
            || item::has_prefix(name, "minecraft:jungle_")
            || item::has_prefix(name, "minecraft:acacia_")
            || item::has_prefix(name, "minecraft:dark_oak_")
            || item::has_prefix(name, "minecraft:mangrove_")
            || item::has_prefix(name, "minecraft:cherry_")
            || item::has_prefix(name, "minecraft:pale_oak_")
            || item::has_prefix(name, "minecraft:poplar_")
            || item::has_prefix(name, "minecraft:bamboo_") {
            return 300;
        }
    }
    if item::has_suffix(name, "_door") {
        if !item::has_prefix(name, "minecraft:iron_") && !item::has_prefix(name, "minecraft:copper_")
            && !item::has_prefix(name, "minecraft:exposed_") && !item::has_prefix(name, "minecraft:weathered_")
            && !item::has_prefix(name, "minecraft:oxidized_") && !item::has_prefix(name, "minecraft:waxed_") {
            return 200;
        }
    }
    if item::has_suffix(name, "_slab") {
        if item::has_prefix(name, "minecraft:oak_")
            || item::has_prefix(name, "minecraft:spruce_")
            || item::has_prefix(name, "minecraft:birch_")
            || item::has_prefix(name, "minecraft:jungle_")
            || item::has_prefix(name, "minecraft:acacia_")
            || item::has_prefix(name, "minecraft:dark_oak_")
            || item::has_prefix(name, "minecraft:mangrove_")
            || item::has_prefix(name, "minecraft:cherry_")
            || item::has_prefix(name, "minecraft:pale_oak_")
            || item::has_prefix(name, "minecraft:poplar_")
            || item::has_prefix(name, "minecraft:bamboo_") {
            return 150;
        }
    }
    if item::has_suffix(name, "_sapling") || item::has_suffix(name, "_wool") || item::has_suffix(name, "_button") {
        if !item::has_prefix(name, "minecraft:stone_") && !item::has_prefix(name, "minecraft:polished_") {
            return 100;
        }
    }
    return 0;
}

// Blast Furnaces and Smokers consume fuel 2x faster (halving burn duration while cooking 2x faster).
fn fuel_burn_ticks_for_kind(fuel_id: u16, kind: FurnaceKind) -> i32 {
    let base = fuel_burn_ticks(fuel_id);
    if base <= 0 { return 0; }
    return match kind {
        Regular => base,
        BlastFurnace => if base >= 2 { base / 2 } else { 1 },
        Smoker => if base >= 2 { base / 2 } else { 1 },
    };
}

fn can_accept_output(out_stack: item::ItemStack, result_id: u16) -> bool {
    if result_id == item::ITEM_AIR { return false; }
    if item::is_empty(out_stack) { return true; }
    let max_st = item::props(result_id).max_stack;
    return out_stack.item_id == result_id && out_stack.count < max_st;
}

fn is_furnace_lit(f: FurnaceData) -> bool {
    return f.burn_ticks > 0;
}

// Resolve canonical lit/unlit block state (e.g. blocks::FURNACE <-> blocks::FURNACE_LIT)
// preserving facing direction via blocks::with_lit.
fn furnace_lit_block_state(current_sid: u16, lit: bool) -> u16 {
    if current_sid == blocks::FURNACE || current_sid == blocks::FURNACE_LIT {
        return if lit { blocks::FURNACE_LIT } else { blocks::FURNACE };
    }
    return blocks::with_lit(current_sid, lit);
}

fn peek_furnace_xp(s: Store&, furnace_idx: i64) -> f32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len { return 0.0; }
    return s.furnaces[furnace_idx].stored_xp;
}

// Extract stored smelting XP on output removal using vanilla's fractional-roll rounding.
fn extract_furnace_xp(s: Store&, furnace_idx: i64, r: rng&) -> i32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len { return 0; }
    let raw = s.furnaces[furnace_idx].stored_xp;
    if raw <= 0.0 { return 0; }
    var whole = raw as i32;
    let frac = raw - whole;
    if frac > 0.0 && r.rand_int(10000) / 10000.0 < frac {
        whole++;
    }
    s.furnaces[furnace_idx].stored_xp = 0.0;
    s.dirty = true;
    return whole;
}

// Extract output stack and award accumulated smelting XP in one step.
fn extract_furnace_output(s: Store&, furnace_idx: i64, r: rng&) -> item::ItemStack, i32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len {
        return item::empty_stack(), 0;
    }
    let out = s.furnaces[furnace_idx].output;
    if item::is_empty(out) { return item::empty_stack(), 0; }
    s.furnaces[furnace_idx].output = item::empty_stack();
    let xp = extract_furnace_xp(s, furnace_idx, r);
    s.dirty = true;
    return out, xp;
}

// Advance all active furnaces (regular, blast furnace, smoker) by 1 tick.
// Returns total number of items smelted this tick and flags lit_changed transitions.
fn tick_furnaces(s: Store&) -> i32 {
    var smelted: i32 = 0;
    for &f in s.furnaces {
        if !f.active { continue; }
        let lit_before = f.burn_ticks > 0;
        let res_id = if !item::is_empty(f.input) { smelt_result_for_kind(f.input.item_id, f.kind) } else { item::ITEM_AIR };
        let can_smelt = can_accept_output(f.output, res_id);

        if f.burn_ticks > 0 {
            f.burn_ticks--;
        }
        if f.burn_ticks == 0 && can_smelt && !item::is_empty(f.fuel) {
            let bt = fuel_burn_ticks_for_kind(f.fuel.item_id, f.kind);
            if bt > 0 {
                let was_lava_bucket = is_named(f.fuel.item_id, "minecraft:lava_bucket");
                f.burn_ticks = bt;
                f.burn_max = bt;
                if was_lava_bucket && f.fuel.count <= 1 {
                    let bkt = item::id_by_name("minecraft:bucket");
                    f.fuel = if bkt != item::ITEM_AIR {
                        item::ItemStack { item_id: bkt, count: 1 }
                    } else {
                        item::empty_stack()
                    };
                } else if f.fuel.count <= 1 {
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
                let smelted_input = f.input.item_id;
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
                f.stored_xp += smelt_xp(smelted_input);
                smelted++;
                s.dirty = true;
            }
        } else {
            f.cook_ticks = 0;
        }

        let lit_after = f.burn_ticks > 0;
        f.lit_changed = lit_after != lit_before;
        f.was_lit = lit_after;
    }
    return smelted;
}
