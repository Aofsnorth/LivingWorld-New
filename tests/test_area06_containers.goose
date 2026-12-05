// Area 06 deterministic tests: Containers, Crafting (2x2/3x3 + Crafter + Wilderness Bound 26.3),
// Furnaces/Blast Furnace/Smoker (burn times, cook times, XP, lit transitions), Enchanting Table,
// Anvil, Grindstone, Smithing Table, Brewing Stand, Beacon, and Hopper.

import std;
import math;
import lw from "../src";
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.container;
import lw.gameplay.crafting;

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

fn main() {
    test_furnaces_burn_cook_xp_and_lit();
    test_crafting_wilderness_bound_and_crafter();
    test_enchanting_table();
    test_anvil_mechanics();
    test_grindstone_and_smithing();
    test_brewing_beacon_and_hopper();
    print("[PASS] test_area06_containers\n");
}
