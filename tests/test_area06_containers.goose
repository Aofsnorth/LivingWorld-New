// Area 06 deterministic tests: Containers, Crafting (2x2/3x3 + Crafter + Wilderness Bound 26.3),
// Furnaces/Blast Furnace/Smoker (burn times, cook times, XP, lit transitions), Enchanting Table,
// Anvil, Grindstone, Smithing Table, Brewing Stand, Beacon, and Hopper.

import std;
import math;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.container;
import lw.gameplay.crafting;
import lw.world.world;
import lw.world.interact;
import lw.entity.player;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.protocol.java;

fn test_furnaces_burn_cook_xp_and_lit() {
    // Exact vanilla fuel burn durations (Regular furnace)
    assert(container::fuel_burn_ticks(item::ITEM_COAL) == 1600);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:charcoal")) == 1600);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:lava_bucket")) == 20000);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:coal_block")) == 16000);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:dried_kelp_block")) == 4000);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:blaze_rod")) == 2400);
    assert(container::fuel_burn_ticks(item::ITEM_OAK_PLANKS) == 300);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:poplar_planks")) == 300);
    assert(container::fuel_burn_ticks(item::ITEM_STICK) == 100);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:oak_slab")) == 150);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:poplar_slab")) == 150);
    assert(container::fuel_burn_ticks(item::ITEM_WOODEN_SWORD) == 200);
    // Nether wood is non-flammable
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:crimson_planks")) == 0);

    // Blast furnace and smoker halve burn duration (still 8 items per coal)
    assert(container::fuel_burn_ticks_for_kind(item::ITEM_COAL, container::FurnaceKind.Regular) == 1600);
    assert(container::fuel_burn_ticks_for_kind(item::ITEM_COAL, container::FurnaceKind.BlastFurnace) == 800);
    assert(container::fuel_burn_ticks_for_kind(item::ITEM_COAL, container::FurnaceKind.Smoker) == 800);

    // Regular furnace: 200-tick cook, lava_bucket leaves empty bucket, lit state transitions, XP award
    var store = container::Store {};
    let fidx = container::ensure_furnace(store, 0, 64, 0);
    store.furnaces[fidx].input = item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 1 };
    store.furnaces[fidx].fuel = item::ItemStack { item_id: item::id_by_name("minecraft:lava_bucket"), count: 1 };

    assert(!container::is_furnace_lit(store.furnaces[fidx]));
    assert(container::furnace_lit_block_state(blocks::FURNACE, true) == blocks::FURNACE_LIT);
    assert(container::furnace_lit_block_state(blocks::FURNACE_LIT, false) == blocks::FURNACE);

    // Tick 1: ignites, consumes lava_bucket -> leaves empty bucket, flags lit_changed
    let s1 = container::tick_furnaces(store);
    assert(s1 == 0);
    assert(container::is_furnace_lit(store.furnaces[fidx]));
    assert(store.furnaces[fidx].lit_changed);
    assert(store.furnaces[fidx].burn_ticks == 20000);
    assert(store.furnaces[fidx].fuel.item_id == item::id_by_name("minecraft:bucket") && store.furnaces[fidx].fuel.count == 1);

    // Advance 198 more ticks (total 199): still not smelted
    for _ in 198 { assert(container::tick_furnaces(store) == 0); }
    assert(item::is_empty(store.furnaces[fidx].output));

    // Tick 200: completes smelt and stores 0.7 XP for raw_iron
    assert(container::tick_furnaces(store) == 1);
    assert(store.furnaces[fidx].output.item_id == item::ITEM_IRON_INGOT && store.furnaces[fidx].output.count == 1);
    assert(abs(container::peek_furnace_xp(store, fidx) - 0.7) < 0.001);

    // Extract output & XP
    var r = rng { 1337 };
    let out_stack, gained_xp = container::extract_furnace_output(store, fidx, r);
    assert(out_stack.item_id == item::ITEM_IRON_INGOT && out_stack.count == 1);
    assert(gained_xp >= 0 && gained_xp <= 1);
    assert(container::peek_furnace_xp(store, fidx) == 0.0);

    // Blast Furnace (100t ores) and Smoker (100t foods) + extinguish lit_changed
    let bidx = container::ensure_furnace_kind(store, 2, 64, 0, container::FurnaceKind.BlastFurnace);
    store.furnaces[bidx].input = item::ItemStack { item_id: item::ITEM_RAW_GOLD, count: 1 };
    store.furnaces[bidx].fuel = item::ItemStack { item_id: item::ITEM_WOODEN_SWORD, count: 1 }; // 200 / 2 = 100t

    let smidx = container::ensure_furnace_kind(store, 4, 64, 0, container::FurnaceKind.Smoker);
    store.furnaces[smidx].input = item::ItemStack { item_id: item::id_by_name("minecraft:beef"), count: 1 };
    store.furnaces[smidx].fuel = item::ItemStack { item_id: item::ITEM_WOODEN_SWORD, count: 1 }; // 100t

    // Smoker rejects ores; Blast furnace rejects food & sand
    assert(container::smelt_result_for_kind(item::ITEM_RAW_IRON, container::FurnaceKind.Smoker) == item::ITEM_AIR);
    assert(container::smelt_result_for_kind(item::id_by_name("minecraft:beef"), container::FurnaceKind.BlastFurnace) == item::ITEM_AIR);

    for _ in 99 { assert(container::tick_furnaces(store) == 0); }
    assert(container::tick_furnaces(store) == 2); // Both finish on tick 100
    assert(store.furnaces[bidx].output.item_id == item::ITEM_GOLD_INGOT);
    assert(store.furnaces[smidx].output.item_id == item::ITEM_COOKED_BEEF);
    assert(abs(container::peek_furnace_xp(store, bidx) - 1.0) < 0.001);
    assert(abs(container::peek_furnace_xp(store, smidx) - 0.35) < 0.001);

    // Tick 101: both extinguish (burn_ticks reaches 0) and flag lit_changed
    let _ = container::tick_furnaces(store);
    assert(!container::is_furnace_lit(store.furnaces[bidx]) && store.furnaces[bidx].lit_changed);
    assert(!container::is_furnace_lit(store.furnaces[smidx]) && store.furnaces[smidx].lit_changed);

    // Poplar log smelts to charcoal in regular furnace
    assert(container::smelt_result(item::id_by_name("minecraft:poplar_log")) == item::id_by_name("minecraft:charcoal"));
}

fn test_crafting_wilderness_bound_and_crafter() {
    let air = item::ITEM_AIR;
    let s = item::ITEM_STICK;

    // 1. Straw Bed: 3 hay_block -> 4 straw_bed
    let hay = item::id_by_name("minecraft:hay_block");
    let straw_bed_grid: u16[9] = [hay, hay, hay, air, air, air, air, air, air];
    let sb = crafting::match_grid(straw_bed_grid, 3, 3);
    assert(sb.item_id == item::id_by_name("minecraft:straw_bed") && sb.count == 4);

    // 2. Cushions (all 16 colors): wool -> wool_slab -> cushion + shapeless dye recolor
    let rw = item::id_by_name("minecraft:red_wool");
    let rw_slab_grid: u16[9] = [rw, rw, rw, air, air, air, air, air, air];
    let rws = crafting::match_grid(rw_slab_grid, 3, 3);
    assert(rws.item_id == item::id_by_name("minecraft:red_wool_slab") && rws.count == 6);

    let rcush_grid: u16[9] = [rws.item_id, rws.item_id, rws.item_id, air, air, air, air, air, air];
    let rcush = crafting::match_grid(rcush_grid, 3, 3);
    assert(rcush.item_id == item::id_by_name("minecraft:red_cushion") && rcush.count == 1);

    // Recolor red_cushion + blue_dye -> blue_cushion (2x2 shapeless)
    let recolor_grid: u16[4] = [rcush.item_id, item::id_by_name("minecraft:blue_dye"), air, air];
    let bcush = crafting::match_grid(recolor_grid, 2, 2);
    assert(bcush.item_id == item::id_by_name("minecraft:blue_cushion") && bcush.count == 1);

    // 3. Concrete slabs & stairs (Wilderness Bound 26.3)
    let wc = item::id_by_name("minecraft:white_concrete");
    let wc_slab_grid: u16[9] = [air, air, air, wc, wc, wc, air, air, air];
    let wcs = crafting::match_grid(wc_slab_grid, 3, 3);
    assert(wcs.item_id == item::id_by_name("minecraft:white_concrete_slab") && wcs.count == 6);

    let wc_stairs_l: u16[9] = [wc, air, air, wc, wc, air, wc, wc, wc];
    let wcst = crafting::match_grid(wc_stairs_l, 3, 3);
    assert(wcst.item_id == item::id_by_name("minecraft:white_concrete_stairs") && wcst.count == 4);

    let bc = item::id_by_name("minecraft:black_concrete");
    let bc_stairs_r: u16[9] = [air, air, bc, air, bc, bc, bc, bc, bc];
    let bcst = crafting::match_grid(bc_stairs_r, 3, 3);
    assert(bcst.item_id == item::id_by_name("minecraft:black_concrete_stairs") && bcst.count == 4);

    // 4. Poplar wood set (Wilderness Bound 26.3)
    let plog = item::id_by_name("minecraft:poplar_log");
    let plog_grid: u16[4] = [plog, air, air, air];
    let pplanks = crafting::match_grid(plog_grid, 2, 2);
    assert(pplanks.item_id == item::id_by_name("minecraft:poplar_planks") && pplanks.count == 4);
    let pp = pplanks.item_id;

    let pslab = crafting::match_grid([pp, pp, pp, air, air, air, air, air, air], 3, 3);
    assert(pslab.item_id == item::id_by_name("minecraft:poplar_slab") && pslab.count == 6);

    let pstairs = crafting::match_grid([pp, air, air, pp, pp, air, pp, pp, pp], 3, 3);
    assert(pstairs.item_id == item::id_by_name("minecraft:poplar_stairs") && pstairs.count == 4);

    let pdoor = crafting::match_grid([pp, pp, air, pp, pp, air, pp, pp, air], 3, 3);
    assert(pdoor.item_id == item::id_by_name("minecraft:poplar_door") && pdoor.count == 3);

    let pfence = crafting::match_grid([pp, s, pp, pp, s, pp, air, air, air], 3, 3);
    assert(pfence.item_id == item::id_by_name("minecraft:poplar_fence") && pfence.count == 3);

    let pgate = crafting::match_grid([s, pp, s, s, pp, s, air, air, air], 3, 3);
    assert(pgate.item_id == item::id_by_name("minecraft:poplar_fence_gate") && pgate.count == 1);

    let ptrap = crafting::match_grid([pp, pp, pp, pp, pp, pp, air, air, air], 3, 3);
    assert(ptrap.item_id == item::id_by_name("minecraft:poplar_trapdoor") && ptrap.count == 2);

    let pbtn = crafting::match_grid([pp, air, air, air], 2, 2);
    assert(pbtn.item_id == item::id_by_name("minecraft:poplar_button") && pbtn.count == 1);

    // 5. Decorated Pot (4 bricks OR mixed pottery sherds)
    let brk = item::id_by_name("minecraft:brick");
    let sherd = item::id_by_name("minecraft:angler_pottery_sherd");
    let pot1 = crafting::match_grid([air, brk, air, brk, air, brk, air, brk, air], 3, 3);
    assert(pot1.item_id == item::id_by_name("minecraft:decorated_pot") && pot1.count == 1);
    let pot2 = crafting::match_grid([air, sherd, air, brk, air, sherd, air, brk, air], 3, 3);
    assert(pot2.item_id == item::id_by_name("minecraft:decorated_pot") && pot2.count == 1);

    // 6. Crafter recipe & Crafter automated workstation
    let fe = item::ITEM_IRON_INGOT;
    let cr_res = crafting::match_grid(
        [fe, fe, fe, fe, item::ITEM_CRAFTING_TABLE, fe, item::ITEM_REDSTONE, item::id_by_name("minecraft:dropper"), item::ITEM_REDSTONE],
        3,
        3,
    );
    assert(cr_res.item_id == item::id_by_name("minecraft:crafter") && cr_res.count == 1);

    var cr = crafting::CrafterData {};
    // Disable slots 3..8 so inserting 3 wheat fills slots 0, 1, 2 (bread recipe!)
    for sl in 3..9 { assert(crafting::crafter_toggle_slot(cr, sl as i32)); }
    assert(crafting::crafter_comparator_signal(cr) == 6);
    for _ in 3 { assert(crafting::crafter_insert_one(cr, item::ITEM_WHEAT)); }
    assert(crafting::crafter_comparator_signal(cr) == 9);
    // Cannot toggle an occupied slot
    assert(!crafting::crafter_toggle_slot(cr, 0));

    // Rising-edge pulse crafts bread; holding power high does not double-craft
    let crafted, ok_p = crafting::crafter_pulse(cr, true);
    assert(ok_p && crafted.item_id == item::ITEM_BREAD && crafted.count == 1);
    let _, ok_hold = crafting::crafter_pulse(cr, true);
    assert(!ok_hold);
    assert(crafting::crafter_comparator_signal(cr) == 6);

    // 7. Crafter container ejection (facing chest, partial overflow drop, world drop) & recipe remainders
    var dst_slots: item::ItemStack[2] = [item::ItemStack {}, item::ItemStack {}];
    var cr_ej = crafting::CrafterData {};
    for sl in 3..9 { assert(crafting::crafter_toggle_slot(cr_ej, sl as i32)); }
    for _ in 3 { assert(crafting::crafter_insert_one(cr_ej, item::ITEM_WHEAT)); }
    // Eject east (+X) into facing container
    let ej1 = crafting::crafter_pulse_eject(cr_ej, true, 10, 64, 20, 5, true, dst_slots);
    assert(ej1.crafted && ej1.output.item_id == item::ITEM_BREAD && ej1.inserted_count == 1);
    assert(item::is_empty(ej1.drop) && ej1.ejected_x == 11 && ej1.ejected_y == 64 && ej1.ejected_z == 20);
    assert(dst_slots[0].item_id == item::ITEM_BREAD && dst_slots[0].count == 1);

    // No facing container -> returns world drop info
    let _ = crafting::crafter_pulse_eject(cr_ej, false, 10, 64, 20, 2, false, dst_slots);
    for _ in 3 { assert(crafting::crafter_insert_one(cr_ej, item::ITEM_WHEAT)); }
    let ej_drop = crafting::crafter_pulse_eject(cr_ej, true, 10, 64, 20, 2, false, dst_slots);
    assert(ej_drop.crafted && ej_drop.inserted_count == 0 && ej_drop.drop.item_id == item::ITEM_BREAD && ej_drop.drop.count == 1);
    assert(ej_drop.ejected_x == 10 && ej_drop.ejected_y == 64 && ej_drop.ejected_z == 19);

    // Recipe remainder: Cake (3 milk_bucket -> 3 empty buckets left in grid slots 0..2)
    let milk = item::id_by_name("minecraft:milk_bucket");
    let bucket = item::id_by_name("minecraft:bucket");
    let sugar = item::id_by_name("minecraft:sugar");
    let egg = item::id_by_name("minecraft:egg");
    let cake = item::id_by_name("minecraft:cake");
    assert(crafting::crafter_remaining_item(milk) == bucket);
    var cr_cake = crafting::CrafterData {};
    cr_cake.slots[0] = item::ItemStack { item_id: milk, count: 1 };
    cr_cake.slots[1] = item::ItemStack { item_id: milk, count: 1 };
    cr_cake.slots[2] = item::ItemStack { item_id: milk, count: 1 };
    cr_cake.slots[3] = item::ItemStack { item_id: sugar, count: 1 };
    cr_cake.slots[4] = item::ItemStack { item_id: egg, count: 1 };
    cr_cake.slots[5] = item::ItemStack { item_id: sugar, count: 1 };
    cr_cake.slots[6] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 1 };
    cr_cake.slots[7] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 1 };
    cr_cake.slots[8] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 1 };
    var cake_dst: item::ItemStack[2] = [item::ItemStack {}, item::ItemStack {}];
    let ej_cake = crafting::crafter_pulse_eject(cr_cake, true, 0, 64, 0, 1, true, cake_dst);
    assert(ej_cake.crafted && ej_cake.output.item_id == cake && ej_cake.inserted_count == 1 && item::is_empty(ej_cake.drop));
    assert(cake_dst[0].item_id == cake && cake_dst[0].count == 1);
    assert(cr_cake.slots[0].item_id == bucket && cr_cake.slots[1].item_id == bucket && cr_cake.slots[2].item_id == bucket);
    assert(item::is_empty(cr_cake.slots[4]) && ej_cake.remainder_drop_n == 0);

    // Recipe remainder: Stacked honey_bottle (count=2 -> sugar + ejected glass_bottle remainder)
    let honey = item::id_by_name("minecraft:honey_bottle");
    let bottle = item::id_by_name("minecraft:glass_bottle");
    assert(crafting::crafter_remaining_item(honey) == bottle);
    var cr_honey = crafting::CrafterData {};
    cr_honey.slots[0] = item::ItemStack { item_id: honey, count: 2 };
    var honey_dst: item::ItemStack[1] = [item::ItemStack {}];
    let ej_honey = crafting::crafter_pulse_eject(cr_honey, true, 0, 64, 0, 0, true, honey_dst);
    assert(ej_honey.crafted && ej_honey.output.item_id == sugar && ej_honey.inserted_count == 3);
    assert(honey_dst[0].item_id == sugar && honey_dst[0].count == 3);
    // Container is full of sugar (1 slot), so the glass_bottle remainder drops cleanly
    assert(cr_honey.slots[0].item_id == honey && cr_honey.slots[0].count == 1);
    assert(ej_honey.remainder_drop_n == 1 && ej_honey.remainder_drops[0].item_id == bottle && ej_honey.remainder_drops[0].count == 1);
}

fn test_enchanting_table() {
    // 0 bookshelves vs 15 bookshelves scaling up to level 30
    var max_bot_0:  i32 = 0;
    var max_bot_15: i32 = 0;
    for seed in 1..40 {
        let o0 = container::enchant_table_prepare(seed as u64, 0, item::ITEM_DIAMOND_PICKAXE);
        assert(o0.bookshelves == 0);
        assert(o0.slot_lapis[0] == 1 && o0.slot_lapis[1] == 2 && o0.slot_lapis[2] == 3);
        assert(o0.slot_levels[0] >= 1 && o0.slot_levels[2] <= 8);
        if o0.slot_levels[2] > max_bot_0 { max_bot_0 = o0.slot_levels[2]; }

        let o15 = container::enchant_table_prepare(seed as u64, 15, item::ITEM_DIAMOND_PICKAXE);
        assert(o15.bookshelves == 15);
        assert(o15.slot_levels[2] == 30);
        if o15.slot_levels[2] > max_bot_15 { max_bot_15 = o15.slot_levels[2]; }
    }
    assert(max_bot_0 <= 8 && max_bot_15 == 30);

    // Determinism: identical seed -> identical offers; clamped bookshelves (>15 -> 15)
    let a = container::enchant_table_prepare(99991, 20, item::ITEM_DIAMOND_SWORD);
    let b = container::enchant_table_prepare(99991, 15, item::ITEM_DIAMOND_SWORD);
    assert(a.bookshelves == 15 && b.bookshelves == 15);
    assert(a.slot_levels[0] == b.slot_levels[0] && a.slot_levels[2] == b.slot_levels[2]);
    assert(a.slot_ench_id[2] == b.slot_ench_id[2] && a.slot_ench_lvl[2] == b.slot_ench_lvl[2]);

    // Apply slot 2 requires level >= 30 and lapis >= 3; deducts 3 levels & 3 lapis, advances seed
    let fail_lvl = container::enchant_table_apply(a, 2, 29, 3, false);
    assert(!fail_lvl.ok);
    let fail_lap = container::enchant_table_apply(a, 2, 30, 2, false);
    assert(!fail_lap.ok);

    let ok_res = container::enchant_table_apply(a, 2, 30, 5, false);
    assert(ok_res.ok && ok_res.levels_spent == 3 && ok_res.lapis_spent == 3);
    assert(ok_res.next_seed != a.seed);
    var applied_es = ok_res.enchants;
    assert(enchant::enchant_count(applied_es) == 1);
}

fn test_anvil_mechanics() {
    // Prior work penalty: 2^n - 1
    assert(container::anvil_prior_work_penalty(0) == 0);
    assert(container::anvil_prior_work_penalty(1) == 1);
    assert(container::anvil_prior_work_penalty(2) == 3);
    assert(container::anvil_prior_work_penalty(3) == 7);
    assert(container::anvil_prior_work_penalty(4) == 15);
    assert(container::anvil_prior_work_penalty(5) == 31);
    assert(container::anvil_prior_work_penalty(6) == 63);

    // 1. Material repair: damaged diamond pickaxe (durability=800) + 2 diamonds -> repairs 2 * 390 = 780, cost 2
    let pick = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 800 };
    let dias = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 2 };
    let empty_es = enchant::EnchantSet {};
    let rep = container::anvil_process(pick, empty_es, 0, dias, empty_es, 0, false, false);
    assert(rep.ok && !rep.too_expensive);
    assert(rep.material_consumed == 2);
    assert(rep.output.durability == 20);
    assert(rep.level_cost == 2 && rep.result_prior_work == 1);

    // 2. Enchantment combine + level promotion + conflict check + rename (+1)
    let sword = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1, durability: 0 };
    let book = item::ItemStack { item_id: item::id_by_name("minecraft:enchanted_book"), count: 1 };
    var left_e = enchant::EnchantSet {};
    assert(enchant::set_enchant(left_e, enchant::ENCH_SHARPNESS, 3));
    var right_e = enchant::EnchantSet {};
    assert(enchant::set_enchant(right_e, enchant::ENCH_SHARPNESS, 3));
    assert(enchant::set_enchant(right_e, enchant::ENCH_LOOTING, 2));

    let comb = container::anvil_process(sword, left_e, 1, book, right_e, 0, true, false);
    assert(comb.ok && comb.renamed && comb.result_prior_work == 2);
    var comb_es = comb.enchants;
    assert(enchant::get_level(comb_es, enchant::ENCH_SHARPNESS) == 4); // 3 + 3 -> 4
    assert(enchant::get_level(comb_es, enchant::ENCH_LOOTING) == 2);
    // Prior work(1)=1 + Sharpness IV(4*1) + Looting II(2*2) + Rename(1) = 10
    assert(comb.level_cost == 10);

    // Conflict check: Sharpness sword + Smite book -> Smite skipped, +1 conflict cost
    var smite_book = enchant::EnchantSet {};
    assert(enchant::set_enchant(smite_book, enchant::ENCH_SMITE, 5));
    let conflict = container::anvil_process(sword, left_e, 0, book, smite_book, 0, true, false);
    assert(conflict.ok);
    var conf_es = conflict.enchants;
    assert(enchant::get_level(conf_es, enchant::ENCH_SMITE) == 0);
    assert(enchant::get_level(conf_es, enchant::ENCH_SHARPNESS) == 3);
    assert(conflict.level_cost == 2); // 1 conflict + 1 rename

    // Pure rename does not bump prior work penalty
    let ren = container::anvil_process(sword, left_e, 2, item::empty_stack(), empty_es, 0, true, false);
    assert(ren.ok && ren.level_cost == 4 && ren.result_prior_work == 2);

    // Pure rename caps at 39 (MAX_COST - 1) in vanilla Java 26.3 even when prior work penalty >= 40
    let ren_cap = container::anvil_process(sword, left_e, 6, item::empty_stack(), empty_es, 0, true, false);
    assert(ren_cap.ok && !ren_cap.too_expensive && ren_cap.level_cost == 39 && ren_cap.result_prior_work == 6);

    // Too Expensive cap at 40 for non-pure-rename operations (prior work 6 -> penalty 63 + Sharpness IV 4 + Looting II 4 = 71)
    let too_exp = container::anvil_process(sword, left_e, 6, book, right_e, 0, false, false);
    assert(!too_exp.ok && too_exp.too_expensive && too_exp.level_cost == 71);
    let creative_ok = container::anvil_process(sword, left_e, 6, book, right_e, 0, false, true);
    assert(creative_ok.ok && !creative_ok.too_expensive && creative_ok.level_cost == 71);
}

fn test_grindstone_and_smithing() {
    var r = rng { 42 };

    // Grindstone: single item disenchant preserves curses, strips normal enchants, refunds XP, resets prior work
    let sword = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1, durability: 100 };
    var es = enchant::EnchantSet {};
    assert(enchant::set_enchant(es, enchant::ENCH_SHARPNESS, 4));
    assert(enchant::set_enchant(es, enchant::ENCH_VANISHING_CURSE, 1));
    let g1 = container::grindstone_process(sword, es, item::empty_stack(), enchant::EnchantSet {}, r);
    assert(g1.ok && g1.xp_refund > 0 && g1.result_prior_work == 0);
    var g1_es = g1.enchants;
    assert(enchant::get_level(g1_es, enchant::ENCH_SHARPNESS) == 0);
    assert(enchant::get_level(g1_es, enchant::ENCH_VANISHING_CURSE) == 1);

    // Grindstone: repair two damaged iron pickaxes (max_dur=250, dmg=150 each -> rem 100+100+12=212 -> dmg=38)
    let ip1 = item::ItemStack { item_id: item::ITEM_IRON_PICKAXE, count: 1, durability: 150 };
    let ip2 = item::ItemStack { item_id: item::ITEM_IRON_PICKAXE, count: 1, durability: 150 };
    let g2 = container::grindstone_process(ip1, enchant::EnchantSet {}, ip2, enchant::EnchantSet {}, r);
    assert(g2.ok && g2.output.item_id == item::ITEM_IRON_PICKAXE && g2.output.durability == 38);

    // Smithing Table: Netherite upgrade preserves durability
    let up_tpl = item::id_by_name("minecraft:netherite_upgrade_smithing_template");
    let n_ingot = item::id_by_name("minecraft:netherite_ingot");
    let dp = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 45 };
    let up = container::smithing_process(up_tpl, dp, n_ingot);
    assert(up.ok && up.is_upgrade && !up.is_trim);
    assert(up.output.item_id == item::id_by_name("minecraft:netherite_pickaxe") && up.output.durability == 45);

    // Smithing Table: Armor trim
    let trim_tpl = item::id_by_name("minecraft:wild_armor_trim_smithing_template");
    let dc = item::ItemStack { item_id: item::ITEM_DIAMOND_CHESTPLATE, count: 1, durability: 10 };
    let trim = container::smithing_process(trim_tpl, dc, item::ITEM_GOLD_INGOT);
    assert(trim.ok && trim.is_trim && !trim.is_upgrade);
    assert(trim.output.item_id == item::ITEM_DIAMOND_CHESTPLATE && trim.trim_pattern == trim_tpl && trim.trim_material == item::ITEM_GOLD_INGOT);
    // Non-armor rejected for trim
    let bad_trim = container::smithing_process(trim_tpl, dp, item::ITEM_GOLD_INGOT);
    assert(!bad_trim.ok);
}

fn test_brewing_beacon_and_hopper() {
    // 1. Brewing Stand: 400-tick brew, blaze powder fuel (20 uses), core potions
    var brew = container::BrewingStandData {};
    brew.bottles[0] = container::PotionSlot { kind: container::PotionKind.Water };
    brew.bottles[1] = container::PotionSlot { kind: container::PotionKind.Water };
    brew.ingredient = item::ItemStack { item_id: item::id_by_name("minecraft:nether_wart"), count: 1 };
    brew.fuel = item::ItemStack { item_id: item::id_by_name("minecraft:blaze_powder"), count: 1 };

    for _ in 399 { assert(!container::tick_brewing_stand(brew)); }
    assert(brew.fuel_uses == 20); // Refueled from blaze powder
    assert(container::tick_brewing_stand(brew)); // Completes on tick 400
    assert(brew.fuel_uses == 19);
    assert(brew.bottles[0].kind == container::PotionKind.Awkward);
    assert(brew.bottles[1].kind == container::PotionKind.Awkward);
    assert(item::is_empty(brew.ingredient));

    // Awkward + Sugar -> Swiftness, then + Redstone -> Extended, then + Gunpowder -> Splash
    brew.ingredient = item::ItemStack { item_id: item::id_by_name("minecraft:sugar"), count: 1 };
    for _ in 399 { assert(!container::tick_brewing_stand(brew)); }
    assert(container::tick_brewing_stand(brew));
    assert(brew.bottles[0].kind == container::PotionKind.Swiftness);

    brew.ingredient = item::ItemStack { item_id: item::ITEM_REDSTONE, count: 1 };
    for _ in 399 { assert(!container::tick_brewing_stand(brew)); }
    assert(container::tick_brewing_stand(brew));
    assert(brew.bottles[0].extended && !brew.bottles[0].amplified);

    brew.ingredient = item::ItemStack { item_id: item::id_by_name("minecraft:gunpowder"), count: 1 };
    for _ in 399 { assert(!container::tick_brewing_stand(brew)); }
    assert(container::tick_brewing_stand(brew));
    assert(brew.bottles[0].is_splash);

    // 1b. All 46 official 26.3 potions: new 26.3 brewing recipes, Luck, Mundane/Thick, & full ID mapping
    let water = container::PotionSlot { kind: container::PotionKind.Water };
    let awkward = container::PotionSlot { kind: container::PotionKind.Awkward };

    // Base water -> Thick (glowstone_dust) & Mundane (redstone, sugar, blaze_powder, etc.)
    let thick_out, ok_thick = container::brew_potion_slot(water, item::id_by_name("minecraft:glowstone_dust"));
    assert(ok_thick && thick_out.kind == container::PotionKind.Thick && container::potion_protocol_id(thick_out) == 2);

    let mund_rs, ok_mrs = container::brew_potion_slot(water, item::ITEM_REDSTONE);
    assert(ok_mrs && mund_rs.kind == container::PotionKind.Mundane && container::potion_protocol_id(mund_rs) == 1);
    let mund_sug, ok_msug = container::brew_potion_slot(water, item::id_by_name("minecraft:sugar"));
    assert(ok_msug && mund_sug.kind == container::PotionKind.Mundane);
    let mund_bp, ok_mbp = container::brew_potion_slot(water, item::id_by_name("minecraft:blaze_powder"));
    assert(ok_mbp && mund_bp.kind == container::PotionKind.Mundane);
    let mund_gm, ok_mgm = container::brew_potion_slot(water, item::id_by_name("minecraft:glistering_melon_slice"));
    assert(ok_mgm && mund_gm.kind == container::PotionKind.Mundane);
    let mund_gt, ok_mgt = container::brew_potion_slot(water, item::id_by_name("minecraft:ghast_tear"));
    assert(ok_mgt && mund_gt.kind == container::PotionKind.Mundane);
    let mund_mc, ok_mmc = container::brew_potion_slot(water, item::id_by_name("minecraft:magma_cream"));
    assert(ok_mmc && mund_mc.kind == container::PotionKind.Mundane);
    let mund_se, ok_mse = container::brew_potion_slot(water, item::id_by_name("minecraft:spider_eye"));
    assert(ok_mse && mund_se.kind == container::PotionKind.Mundane);
    let mund_rf, ok_mrf = container::brew_potion_slot(water, item::id_by_name("minecraft:rabbit_foot"));
    assert(ok_mrf && mund_rf.kind == container::PotionKind.Mundane);

    // 4 brewable 26.3 potions from Awkward: infested, oozing, weaving, wind_charged
    let inf, ok_inf = container::brew_potion_slot(awkward, item::id_by_name("minecraft:stone"));
    assert(ok_inf && inf.kind == container::PotionKind.Infested);
    assert(container::potion_protocol_id(inf) == 45 && container::potion_name(inf) == "minecraft:infested");

    let ooz, ok_ooz = container::brew_potion_slot(awkward, item::id_by_name("minecraft:slime_block"));
    assert(ok_ooz && ooz.kind == container::PotionKind.Oozing);
    assert(container::potion_protocol_id(ooz) == 44 && container::potion_name(ooz) == "minecraft:oozing");

    let weav, ok_weav = container::brew_potion_slot(awkward, item::id_by_name("minecraft:cobweb"));
    assert(ok_weav && weav.kind == container::PotionKind.Weaving);
    assert(container::potion_protocol_id(weav) == 43 && container::potion_name(weav) == "minecraft:weaving");

    let wind, ok_wind = container::brew_potion_slot(awkward, item::id_by_name("minecraft:breeze_rod"));
    assert(ok_wind && wind.kind == container::PotionKind.WindCharged);
    assert(container::potion_protocol_id(wind) == 42 && container::potion_name(wind) == "minecraft:wind_charged");

    // None of the 4 new potions brew directly from Water, nor accept redstone/glowstone modifiers
    let _, bad_w_inf = container::brew_potion_slot(water, item::id_by_name("minecraft:stone"));
    assert(!bad_w_inf);
    let _, bad_ext_inf = container::brew_potion_slot(inf, item::ITEM_REDSTONE);
    let _, bad_amp_ooz = container::brew_potion_slot(ooz, item::id_by_name("minecraft:glowstone_dust"));
    let _, bad_ext_weav = container::brew_potion_slot(weav, item::ITEM_REDSTONE);
    let _, bad_amp_wind = container::brew_potion_slot(wind, item::id_by_name("minecraft:glowstone_dust"));
    assert(!bad_ext_inf && !bad_amp_ooz && !bad_ext_weav && !bad_amp_wind);

    // Splash & lingering container upgrades still work on new potions and Luck
    let wind_spl, ok_wspl = container::brew_potion_slot(wind, item::id_by_name("minecraft:gunpowder"));
    assert(ok_wspl && wind_spl.is_splash && !wind_spl.is_lingering);
    let wind_lng, ok_wlng = container::brew_potion_slot(wind_spl, item::id_by_name("minecraft:dragon_breath"));
    assert(ok_wlng && !wind_lng.is_splash && wind_lng.is_lingering);

    // Luck potion (unbrewable in vanilla, exists in PotionKind & protocol ID mapping)
    let luck = container::PotionSlot { kind: container::PotionKind.Luck };
    assert(container::potion_protocol_id(luck) == 39 && container::potion_name(luck) == "minecraft:luck");
    assert(container::potion_id_by_name("minecraft:luck") == 39);
    let _, bad_ext_luck = container::brew_potion_slot(luck, item::ITEM_REDSTONE);
    let _, bad_amp_luck = container::brew_potion_slot(luck, item::id_by_name("minecraft:glowstone_dust"));
    assert(!bad_ext_luck && !bad_amp_luck);

    // Full 46 official 26.3 minecraft:potion registry coverage (protocol_id 0..45)
    assert(container::POTION_REGISTRY_COUNT == 46);
    for pid in container::POTION_REGISTRY_COUNT {
        let slot = container::potion_slot_from_protocol_id(pid);
        assert(slot.kind != container::PotionKind.Empty);
        assert(container::potion_protocol_id(slot) == pid);
        let pname = container::potion_name(slot);
        assert(pname.len > 0);
        assert(container::potion_id_by_name(pname) == pid);
    }
    assert(container::potion_protocol_id(container::PotionSlot {}) == -1);
    assert(container::potion_slot_from_protocol_id(46).kind == container::PotionKind.Empty);
    assert(container::potion_id_by_name("minecraft:nonexistent") == -1);

    // 2. Beacon: pyramid levels 1..4 effects, ranges, durations, payment validation
    assert(container::is_beacon_base_block(blocks::id_by_name("minecraft:diamond_block")));
    assert(!container::is_beacon_base_block(blocks::STONE));
    assert(container::beacon_pyramid_required_blocks(1) == 9);
    assert(container::beacon_pyramid_required_blocks(4) == 164);
    assert(container::beacon_effect_range(1) == 20 && container::beacon_effect_range(4) == 50);
    assert(container::beacon_effect_duration_ticks(1) == 220 && container::beacon_effect_duration_ticks(4) == 340);

    var bcn = container::BeaconData { pyramid_level: 1 };
    // Strength requires pyramid level 3
    assert(!container::beacon_configure(bcn, container::BeaconEffect.Strength, container::BeaconEffect.None, item::ITEM_IRON_INGOT));
    // Speed works at level 1 with valid payment
    assert(container::beacon_configure(bcn, container::BeaconEffect.Speed, container::BeaconEffect.None, item::ITEM_IRON_INGOT));
    assert(bcn.primary == container::BeaconEffect.Speed && bcn.primary_amp == 0);

    // Level 4 allows Regeneration secondary or Primary II upgrade
    bcn.pyramid_level = 4;
    assert(container::beacon_configure(bcn, container::BeaconEffect.Strength, container::BeaconEffect.Regeneration, item::ITEM_DIAMOND));
    assert(bcn.primary == container::BeaconEffect.Strength && bcn.secondary == container::BeaconEffect.Regeneration);
    assert(container::beacon_configure(bcn, container::BeaconEffect.Haste, container::BeaconEffect.Haste, item::ITEM_DIAMOND));
    assert(bcn.primary == container::BeaconEffect.Haste && bcn.primary_amp == 1);

    // 3. Hopper: 8-tick transfer cooldown, redstone lock, chest & furnace routing
    var store = container::Store {};
    let src_c = container::ensure_chest(store, 0, 65, 0);
    let dst_c = container::ensure_chest(store, 0, 63, 0);
    store.chests[src_c].slots[0] = item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 4 };

    var hop = container::HopperData { x: 0, y: 64, z: 0 };
    // Tick 1: pulls 1 iron_ingot, sets cooldown = 8
    assert(container::tick_hopper_chests(store, hop, src_c, dst_c) == 1);
    assert(hop.cooldown_ticks == 8);
    assert(store.chests[src_c].slots[0].count == 3);
    assert(hop.slots[0].count == 1);

    // Ticks 2..8 (7 ticks): on cooldown, no transfers
    for _ in 7 { assert(container::tick_hopper_chests(store, hop, src_c, dst_c) == 0); }
    assert(hop.cooldown_ticks == 1);

    // Tick 9: cooldown hits 0 -> pushes 1 to dst_c and pulls 1 from src_c (2 transfers)
    assert(container::tick_hopper_chests(store, hop, src_c, dst_c) == 2);
    assert(store.chests[dst_c].slots[0].item_id == item::ITEM_IRON_INGOT && store.chests[dst_c].slots[0].count == 1);
    assert(store.chests[src_c].slots[0].count == 2);
    assert(hop.cooldown_ticks == 8);

    // Redstone lock blocks transfers even when cooldown expires
    hop.locked = true;
    for _ in 10 { assert(container::tick_hopper_chests(store, hop, src_c, dst_c) == 0); }
    assert(store.chests[dst_c].slots[0].count == 1);

    // Hopper -> Furnace side (fuel only) & top (input) & bottom pull (output + empty bucket)
    let fidx = container::ensure_furnace(store, 5, 64, 5);
    var side_hop = container::HopperData {};
    assert(container::hopper_insert_one(side_hop, item::ITEM_STONE, 0));
    assert(!container::hopper_push_to_furnace(store, side_hop, fidx, true)); // stone is not fuel
    assert(container::hopper_insert_one(side_hop, item::ITEM_COAL, 0));
    assert(container::hopper_push_to_furnace(store, side_hop, fidx, true));
    assert(store.furnaces[fidx].fuel.item_id == item::ITEM_COAL && store.furnaces[fidx].fuel.count == 1);

    var bot_hop = container::HopperData {};
    store.furnaces[fidx].output = item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 1 };
    assert(container::hopper_pull_from_furnace(store, bot_hop, fidx));
    assert(bot_hop.slots[0].item_id == item::ITEM_IRON_INGOT && item::is_empty(store.furnaces[fidx].output));
}

struct DecodedSetContent {
    win_id:       i32      = 0,
    state_id:     i32      = 0,
    slot_count:   i32      = 0,
    slot_items:   i32[128] = [0; 128],
    slot_counts:  i32[128] = [0; 128],
    carried_item: i32      = 0,
    carried_cnt:  i32      = 0,
}

fn decode_plain_set_content(buf: const u8[:]) -> DecodedSetContent {
    var out = DecodedSetContent {};
    let plen, vn, ok_len = codec::read_i32(buf, 0);
    assert(ok_len && plen > 0 && vn + plen == buf.len);
    var pos = vn;
    let body_end = vn + plen;
    let pid, pvn, ok_pid = codec::read_i32(buf, pos);
    assert(ok_pid && pid == java_packets::CB_PLAY_SET_CONTENT);
    pos += pvn;
    let wid, wvn, ok_wid = codec::read_i32(buf, pos);
    assert(ok_wid);
    out.win_id = wid;
    pos += wvn;
    let sid, svn, ok_sid = codec::read_i32(buf, pos);
    assert(ok_sid);
    out.state_id = sid;
    pos += svn;
    let scnt, cvn, ok_scnt = codec::read_i32(buf, pos);
    assert(ok_scnt && scnt >= 0 && scnt <= 128);
    out.slot_count = scnt;
    pos += cvn;
    var si: i64 = 0;
    while si < scnt {
        let cnt, n1, ok1 = codec::read_i32(buf, pos);
        assert(ok1 && cnt >= 0);
        pos += n1;
        if cnt > 0 {
            let iid, n2, ok2 = codec::read_i32(buf, pos);
            assert(ok2);
            pos += n2;
            let add_c, n3, ok3 = codec::read_i32(buf, pos);
            let rem_c, n4, ok4 = codec::read_i32(buf, pos + n3);
            assert(ok3 && ok4 && add_c == 0 && rem_c == 0);
            pos += n3 + n4;
            out.slot_items[si] = iid;
            out.slot_counts[si] = cnt;
        }
        si++;
    }
    let ccnt, cn1, cok1 = codec::read_i32(buf, pos);
    assert(cok1 && ccnt >= 0);
    pos += cn1;
    if ccnt > 0 {
        let ciid, cn2, cok2 = codec::read_i32(buf, pos);
        assert(cok2);
        pos += cn2;
        let cadd, cn3, cok3 = codec::read_i32(buf, pos);
        let crem, cn4, cok4 = codec::read_i32(buf, pos + cn3);
        assert(cok3 && cok4 && cadd == 0 && crem == 0);
        pos += cn3 + cn4;
        out.carried_item = ciid;
        out.carried_cnt = ccnt;
    }
    assert(pos == body_end);
    return out;
}

fn assert_workstation_set_content(
    bname:            const u8[:],
    expected_total:   i32,
    expected_main0:   i64,
    expected_hotbar0: i64,
    p:                player::Player&,
    carried:          item::ItemStack,
) {
    let jtype, _, _, is_ws = interact::workstation_menu_info(bname);
    assert(is_ws);
    var pkt: u8[>..] = [];
    java_proto::encode_workstation_container_content(pkt, 1, 7, jtype, p, carried);
    let dec = decode_plain_set_content(pkt);
    assert(dec.win_id == 1 && dec.state_id == 7);
    assert(dec.slot_count == expected_total);
    assert(dec.slot_items[expected_main0] == item::ITEM_IRON_INGOT && dec.slot_counts[expected_main0] == 3);
    assert(dec.slot_items[expected_hotbar0] == item::ITEM_OAK_PLANKS && dec.slot_counts[expected_hotbar0] == 8);
    assert(dec.carried_item == item::ITEM_COAL && dec.carried_cnt == 2);
}

fn test_container_set_content_slot_counts() {
    var p = player::Player {};
    p.inventory[9] = item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 3 };
    p.inventory[0] = item::ItemStack { item_id: item::ITEM_OAK_PLANKS, count: 8 };
    let carried = item::ItemStack { item_id: item::ITEM_COAL, count: 2 };
    let lapis = item::id_by_name("minecraft:lapis_lazuli");

    // 1. Enchanting Table (menu 13): 2 enchant slots + 27 main + 9 hotbar = 38 slots
    var conn = java_proto::JavaConn {};
    var pkt: u8[>..] = [];
    java_proto::encode_enchant_content(pkt, 1, 2, conn, p, carried);
    let enc_empty = decode_plain_set_content(pkt);
    assert(enc_empty.win_id == 1 && enc_empty.state_id == 2 && enc_empty.slot_count == 38);
    assert(enc_empty.slot_counts[0] == 0 && enc_empty.slot_counts[1] == 0);
    assert(enc_empty.slot_items[2] == item::ITEM_IRON_INGOT && enc_empty.slot_counts[2] == 3);
    assert(enc_empty.slot_items[29] == item::ITEM_OAK_PLANKS && enc_empty.slot_counts[29] == 8);
    assert(enc_empty.carried_item == item::ITEM_COAL && enc_empty.carried_cnt == 2);

    conn.enchant_slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 };
    conn.enchant_slots[1] = item::ItemStack { item_id: lapis, count: 3 };
    pkt.clear();
    java_proto::encode_enchant_content(pkt, 1, 3, conn, p, carried);
    let enc_filled = decode_plain_set_content(pkt);
    assert(enc_filled.slot_count == 38);
    assert(enc_filled.slot_items[0] == item::ITEM_DIAMOND_SWORD && enc_filled.slot_counts[0] == 1);
    assert(enc_filled.slot_items[1] == lapis && enc_filled.slot_counts[1] == 3);
    assert(enc_filled.slot_items[2] == item::ITEM_IRON_INGOT && enc_filled.slot_items[29] == item::ITEM_OAK_PLANKS);

    // 2. Crafting Table (menu 12): 10 top (1 result + 9 grid) + 27 main + 9 hotbar = 46 slots
    pkt.clear();
    java_proto::encode_empty_top_container_content(pkt, 1, 4, java_proto::CRAFTING_TOP_SLOT_COUNT, p, carried);
    let craft_dec = decode_plain_set_content(pkt);
    assert(craft_dec.slot_count == 46);
    assert(craft_dec.slot_items[10] == item::ITEM_IRON_INGOT && craft_dec.slot_items[37] == item::ITEM_OAK_PLANKS);
    assert(craft_dec.carried_item == item::ITEM_COAL && craft_dec.carried_cnt == 2);

    // 3. Every workstation_menu_info block matches Java 26.3 exact slot counts & player inv offsets
    assert_workstation_set_content("minecraft:anvil", 39, 3, 30, p, carried);
    assert_workstation_set_content("minecraft:chipped_anvil", 39, 3, 30, p, carried);
    assert_workstation_set_content("minecraft:damaged_anvil", 39, 3, 30, p, carried);
    assert_workstation_set_content("minecraft:grindstone", 39, 3, 30, p, carried);
    assert_workstation_set_content("minecraft:smithing_table", 40, 4, 31, p, carried);
    assert_workstation_set_content("minecraft:stonecutter", 38, 2, 29, p, carried);
    assert_workstation_set_content("minecraft:loom", 40, 4, 31, p, carried);
    assert_workstation_set_content("minecraft:cartography_table", 39, 3, 30, p, carried);
    assert_workstation_set_content("minecraft:brewing_stand", 41, 5, 32, p, carried);
    assert_workstation_set_content("minecraft:beacon", 37, 1, 28, p, carried);
    assert_workstation_set_content("minecraft:hopper", 41, 5, 32, p, carried);
    assert_workstation_set_content("minecraft:dispenser", 45, 9, 36, p, carried);
    assert_workstation_set_content("minecraft:dropper", 45, 9, 36, p, carried);

    // Crafter (menu 7): 9 grid (0..8) + 27 main (9..35) + 9 hotbar (36..44) + 1 trailing result (45) = 46
    assert_workstation_set_content("minecraft:crafter", 46, 9, 36, p, carried);
    pkt.clear();
    java_proto::encode_workstation_container_content(pkt, 2, 8, java_proto::MENU_TYPE_CRAFTER_3X3, p, carried);
    let crafter_dec = decode_plain_set_content(pkt);
    assert(crafter_dec.slot_count == 46 && crafter_dec.slot_counts[45] == 0);

    // Lectern (menu 17): 1 book slot + 0 player inventory slots = 1
    pkt.clear();
    java_proto::encode_workstation_container_content(pkt, 3, 9, java_proto::MENU_TYPE_LECTERN, p, carried);
    let lectern_dec = decode_plain_set_content(pkt);
    assert(lectern_dec.slot_count == 1 && lectern_dec.slot_counts[0] == 0);
    assert(lectern_dec.carried_item == item::ITEM_COAL && lectern_dec.carried_cnt == 2);

    // Unknown menu ID emits zero bytes
    pkt.clear();
    java_proto::encode_workstation_container_content(pkt, 4, 10, 999, p, carried);
    assert(pkt.len == 0);
}

fn test_enchanting_bookshelf_transmitters() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    let dim = world::DIM_OVERWORLD;
    let bx: i32 = 15;
    let by: i32 = 64;
    let bz: i32 = 14;
    let shelf = blocks::id_by_name("minecraft:bookshelf");
    let etable = blocks::id_by_name("minecraft:enchanting_table");
    let torch = blocks::id_by_name("minecraft:torch");
    let carpet = blocks::id_by_name("minecraft:white_carpet");
    let grass = blocks::id_by_name("minecraft:short_grass");
    let water = blocks::id_by_name("minecraft:water");
    let crimson_roots = blocks::id_by_name("minecraft:crimson_roots");
    let pink_petals = blocks::id_by_name("minecraft:pink_petals");
    let snow4_raw = blocks::id_by_state_str("minecraft:snow[layers=4]");
    assert(snow4_raw >= 0);
    let snow4 = snow4_raw as u16;

    // Direct #minecraft:enchantment_power_transmitter predicate checks
    assert(java_proto::is_enchantment_power_transmitter(blocks::AIR));
    assert(java_proto::is_enchantment_power_transmitter(grass));
    assert(java_proto::is_enchantment_power_transmitter(water));
    assert(java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:red_shrub")));
    assert(java_proto::is_enchantment_power_transmitter(crimson_roots));
    assert(java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:warped_roots")));
    assert(java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:resin_clump")));
    assert(java_proto::is_enchantment_power_transmitter(snow4));
    assert(!java_proto::is_enchantment_power_transmitter(torch));
    assert(!java_proto::is_enchantment_power_transmitter(carpet));
    assert(!java_proto::is_enchantment_power_transmitter(blocks::STONE));
    assert(!java_proto::is_enchantment_power_transmitter(pink_petals));
    assert(!java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:firefly_bush")));
    assert(!java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:sculk_vein")));
    assert(!java_proto::is_enchantment_power_transmitter(blocks::id_by_name("minecraft:wildflowers")));

    // Clear 5x5x2 test volume and place enchanting table at center (matching core_scenarios.json)
    var cy: i32 = by;
    while cy <= by + 1 {
        var cz: i32 = bz - 2;
        while cz <= bz + 2 {
            var cx: i32 = bx - 2;
            while cx <= bx + 2 {
                world::set_block_dim(w, dim, cx, cy, cz, blocks::AIR);
                cx++;
            }
            cz++;
        }
        cy++;
    }
    world::set_block_dim(w, dim, bx, by, bz, etable);

    // Place 15 unblocked bookshelves at y = by (5 north + 5 south + 3 west + 2 east)
    var sx: i32 = 13;
    while sx <= 17 {
        world::set_block_dim(w, dim, sx, by, 12, shelf);
        world::set_block_dim(w, dim, sx, by, 16, shelf);
        sx++;
    }
    world::set_block_dim(w, dim, 13, by, 13, shelf);
    world::set_block_dim(w, dim, 13, by, 14, shelf);
    world::set_block_dim(w, dim, 13, by, 15, shelf);
    world::set_block_dim(w, dim, 17, by, 13, shelf);
    world::set_block_dim(w, dim, 17, by, 14, shelf);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);

    // 16th unblocked bookshelf remains capped at 15
    world::set_block_dim(w, dim, 17, by, 15, shelf);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 17, by, 15, blocks::AIR);

    // Non-transmitter at (15, by, 13) [dx=0, dz=-1] blocks 3 north bookshelves (dx in {-1, 0, 1}, dz=-2)
    world::set_block_dim(w, dim, 15, by, 13, torch);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 12);
    world::set_block_dim(w, dim, 15, by, 13, carpet);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 12);
    world::set_block_dim(w, dim, 15, by, 13, blocks::STONE);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 12);
    world::set_block_dim(w, dim, 15, by, 13, pink_petals);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 12);

    // Transmitters in #minecraft:enchantment_power_transmitter restore all 15 bookshelves
    world::set_block_dim(w, dim, 15, by, 13, grass);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 15, by, 13, water);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 15, by, 13, crimson_roots);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 15, by, 13, snow4);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 15, by, 13, blocks::AIR);

    // Corner intermediate (14, by, 13) blocks only corner (13, by, 12), independent of dy=1 layer
    world::set_block_dim(w, dim, 14, by, 13, torch);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 14);
    world::set_block_dim(w, dim, 13, by + 1, 12, shelf);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 15);
    world::set_block_dim(w, dim, 14, by + 1, 13, torch);
    assert(java_proto::count_enchanting_bookshelves_dim(w, dim, bx, by, bz) == 14);
}

fn main() {
    test_furnaces_burn_cook_xp_and_lit();
    test_crafting_wilderness_bound_and_crafter();
    test_enchanting_table();
    test_anvil_mechanics();
    test_grindstone_and_smithing();
    test_brewing_beacon_and_hopper();
    test_container_set_content_slot_counts();
    test_enchanting_bookshelf_transmitters();
    print("[PASS] test_area06_containers\n");
}
