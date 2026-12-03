// CG1 Furnace, Blast Furnace & Smoker vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.container;

fn main() {
    var st = container::Store {};
    let fidx = container::ensure_furnace_kind(st, 2, -60, 0, container::FurnaceKind.Regular);
    st.furnaces[fidx].input = item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 2 };
    st.furnaces[fidx].fuel = item::ItemStack { item_id: item::ITEM_STICK, count: 1 };

    for _ in 100 {
        let _ = container::tick_furnaces(st);
    }
    assert(st.furnaces[fidx].cook_ticks == 100);

    // Vanilla Java 26.3: cook_ticks decays by 2/tick on fuel exhaustion
    let _ = container::tick_furnaces(st);
    assert(st.furnaces[fidx].cook_ticks == 98);

    let sig = container::furnace_comparator_signal(st.furnaces[fidx]);
    assert(sig >= 1 && sig <= 15);

    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:scaffolding")) == 50);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:oak_boat")) == 1200);
    assert(container::fuel_burn_ticks(item::id_by_name("minecraft:oak_hanging_sign")) == 800);
    assert(container::smelt_result(item::id_by_name("minecraft:resin_clump")) == item::id_by_name("minecraft:resin_brick"));
    assert(container::smelt_result_for_kind(item::ITEM_IRON_SWORD, container::FurnaceKind.BlastFurnace) == item::id_by_name("minecraft:iron_nugget"));

    // W19-S04: wet_sponge smelting fills empty bucket in fuel slot with water_bucket & hopper side/bottom bucket rules
    let f2 = container::ensure_furnace_kind(st, 4, -60, 0, container::FurnaceKind.Regular);
    let wet_sp = item::id_by_name("minecraft:wet_sponge");
    let dry_sp = item::id_by_name("minecraft:sponge");
    let bkt = item::id_by_name("minecraft:bucket");
    let wbkt = item::id_by_name("minecraft:water_bucket");
    st.furnaces[f2].input = item::ItemStack { item_id: wet_sp, count: 1 };
    st.furnaces[f2].burn_ticks = 250;
    st.furnaces[f2].burn_max = 250;
    // Side hopper inserts empty bucket into empty fuel slot
    let h_side = container::ensure_hopper(st, 5, -60, 0);
    st.hoppers[h_side].slots[0] = item::ItemStack { item_id: bkt, count: 1 };
    assert(container::hopper_push_to_furnace(st, st.hoppers[h_side], f2, true));
    assert(st.furnaces[f2].fuel.item_id == bkt && st.furnaces[f2].fuel.count == 1);
    for _ in 200 {
        let _ = container::tick_furnaces(st);
    }
    assert(st.furnaces[f2].output.item_id == dry_sp && st.furnaces[f2].output.count == 1);
    assert(st.furnaces[f2].fuel.item_id == wbkt && st.furnaces[f2].fuel.count == 1);
    // Bottom hopper extracts output first, then water_bucket from fuel slot
    let h_bot = container::ensure_hopper(st, 4, -61, 0);
    assert(container::hopper_pull_from_furnace(st, st.hoppers[h_bot], f2));
    assert(st.hoppers[h_bot].slots[0].item_id == dry_sp);
    assert(container::hopper_pull_from_furnace(st, st.hoppers[h_bot], f2));
    assert(st.hoppers[h_bot].slots[1].item_id == wbkt);
    assert(item::is_empty(st.furnaces[f2].fuel));

    print("[PASS] test_area06_cg1_furnace\n");
}
