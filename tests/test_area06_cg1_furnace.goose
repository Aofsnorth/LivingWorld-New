// CG1 Furnace, Blast Furnace & Smoker vanilla Java 26.3 parity unit tests.

namespace test_area06_cg1_furnace;

import std;
import lw.gameplay.item;
import lw.gameplay.container;

fn run_all() {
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

    print("[PASS] test_area06_cg1_furnace\n");
}
