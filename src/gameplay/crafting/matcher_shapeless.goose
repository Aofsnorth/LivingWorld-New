// Edition-agnostic shapeless & shaped crafting recipe matcher (Java 26.3 Wilderness Bound).
//
// Public invariants:
// - Pure order-independent shapeless matcher over `grid[0..total]` (up to 9 slots); returns `item::empty_stack()` when unmatched.
namespace crafting;

import std;
import gameplay.item;
import gameplay.crafting.helpers;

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
        let a = items[0];
        let b = items[1];
        // Flint and steel: 1 iron ingot + 1 flint
        if (a == item::ITEM_IRON_INGOT && is_named(b, "minecraft:flint"))
            || (b == item::ITEM_IRON_INGOT && is_named(a, "minecraft:flint")) {
            return stack_named("minecraft:flint_and_steel", 1);
        }
        // Wilderness Bound 26.3 cushion recoloring: any *_cushion + <color>_dye -> <color>_cushion
        if is_any_cushion(a) {
            let recolored = replace_suffix_item(b, "_dye", "_cushion");
            if recolored != item::ITEM_AIR && recolored != a {
                return item::ItemStack { item_id: recolored, count: 1 };
            }
        }
        if is_any_cushion(b) {
            let recolored = replace_suffix_item(a, "_dye", "_cushion");
            if recolored != item::ITEM_AIR && recolored != b {
                return item::ItemStack { item_id: recolored, count: 1 };
            }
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
