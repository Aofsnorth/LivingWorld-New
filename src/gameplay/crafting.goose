// Edition-agnostic 2x2 and 3x3 vanilla crafting recipe engine (shaped + shapeless).
namespace crafting;

import std;
import gameplay.item;

struct NormGrid {
    w:     i32    = 0,
    h:     i32    = 0,
    cells: u16[9] = [0; 9],
}

// Trim empty outer rows & columns so recipes match anywhere in a 2x2 or 3x3 grid.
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
    if mat == item::ITEM_OAK_PLANKS { return item::ITEM_WOODEN_PICKAXE; }
    if mat == item::ITEM_COBBLESTONE { return item::ITEM_STONE_PICKAXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_PICKAXE; }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_PICKAXE; }
    return item::ITEM_AIR;
}

fn tool_sword_id(mat: u16) -> u16 {
    if mat == item::ITEM_OAK_PLANKS { return item::ITEM_WOODEN_SWORD; }
    if mat == item::ITEM_COBBLESTONE { return item::ITEM_STONE_SWORD; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SWORD; }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SWORD; }
    return item::ITEM_AIR;
}

fn tool_shovel_id(mat: u16) -> u16 {
    if mat == item::ITEM_OAK_PLANKS { return item::ITEM_WOODEN_SHOVEL; }
    if mat == item::ITEM_COBBLESTONE { return item::ITEM_STONE_SHOVEL; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SHOVEL; }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SHOVEL; }
    return item::ITEM_AIR;
}

fn tool_axe_id(mat: u16) -> u16 {
    if mat == item::ITEM_OAK_PLANKS { return item::ITEM_WOODEN_AXE; }
    if mat == item::ITEM_COBBLESTONE { return item::ITEM_STONE_AXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_AXE; }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_AXE; }
    return item::ITEM_AIR;
}

fn match_grid(grid: const u16[:], width: i32, height: i32) -> item::ItemStack {
    let n = normalize(grid, width, height);
    if n.w == 0 || n.h == 0 { return item::empty_stack(); }

    let c = n.cells;
    // 1x1 recipes
    if n.w == 1 && n.h == 1 {
        if c[0] == item::ITEM_OAK_LOG {
            return item::ItemStack { item_id: item::ITEM_OAK_PLANKS, count: 4 };
        }
        return item::empty_stack();
    }

    // 1x2 recipes (sticks, torches)
    if n.w == 1 && n.h == 2 {
        if c[0] == item::ITEM_OAK_PLANKS && c[1] == item::ITEM_OAK_PLANKS {
            return item::ItemStack { item_id: item::ITEM_STICK, count: 4 };
        }
        if c[0] == item::ITEM_COAL && c[1] == item::ITEM_STICK {
            return item::ItemStack { item_id: item::ITEM_TORCH, count: 4 };
        }
        return item::empty_stack();
    }

    // 2x2 recipes (crafting table)
    if n.w == 2 && n.h == 2 {
        if c[0] == item::ITEM_OAK_PLANKS && c[1] == item::ITEM_OAK_PLANKS && c[2] == item::ITEM_OAK_PLANKS && c[3] == item::ITEM_OAK_PLANKS {
            return item::ItemStack { item_id: item::ITEM_CRAFTING_TABLE, count: 1 };
        }
        return item::empty_stack();
    }

    // 3x1 recipes (bread)
    if n.w == 3 && n.h == 1 {
        if c[0] == item::ITEM_WHEAT && c[1] == item::ITEM_WHEAT && c[2] == item::ITEM_WHEAT {
            return item::ItemStack { item_id: item::ITEM_BREAD, count: 1 };
        }
        return item::empty_stack();
    }

    // 1x3 recipes (swords & shovels)
    if n.w == 1 && n.h == 3 {
        if c[0] == c[1] && c[2] == item::ITEM_STICK {
            let sw = tool_sword_id(c[0]);
            if sw != item::ITEM_AIR { return item::ItemStack { item_id: sw, count: 1 }; }
        }
        if c[1] == item::ITEM_STICK && c[2] == item::ITEM_STICK {
            let sh = tool_shovel_id(c[0]);
            if sh != item::ITEM_AIR { return item::ItemStack { item_id: sh, count: 1 }; }
        }
        return item::empty_stack();
    }

    // 2x3 recipes (axes, left or right mirrored)
    if n.w == 2 && n.h == 3 {
        let m = c[0];
        let left_axe = c[1] == m && c[2] == m && c[3] == item::ITEM_STICK && c[4] == item::ITEM_AIR && c[5] == item::ITEM_STICK;
        let right_axe = c[1] == m && c[2] == item::ITEM_STICK && c[3] == m && c[4] == item::ITEM_STICK && c[5] == item::ITEM_AIR;
        if left_axe || right_axe {
            let ax = tool_axe_id(m);
            if ax != item::ITEM_AIR { return item::ItemStack { item_id: ax, count: 1 }; }
        }
        return item::empty_stack();
    }

    // 3x2 recipes (diamond helmet & boots)
    if n.w == 3 && n.h == 2 {
        let d = item::ITEM_DIAMOND;
        if c[0] == d && c[1] == d && c[2] == d && c[3] == d && c[4] == item::ITEM_AIR && c[5] == d {
            return item::ItemStack { item_id: item::ITEM_DIAMOND_HELMET, count: 1 };
        }
        if c[0] == d && c[1] == item::ITEM_AIR && c[2] == d && c[3] == d && c[4] == item::ITEM_AIR && c[5] == d {
            return item::ItemStack { item_id: item::ITEM_DIAMOND_BOOTS, count: 1 };
        }
        return item::empty_stack();
    }

    // 3x3 recipes (pickaxes, chest, diamond chestplate, diamond leggings)
    if n.w == 3 && n.h == 3 {
        // Pickaxes: [M, M, M, 0, S, 0, 0, S, 0]
        let m = c[0];
        if c[1] == m && c[2] == m && c[3] == item::ITEM_AIR && c[4] == item::ITEM_STICK && c[5] == item::ITEM_AIR && c[6] == item::ITEM_AIR && c[7] == item::ITEM_STICK && c[8] == item::ITEM_AIR {
            let pk = tool_pickaxe_id(m);
            if pk != item::ITEM_AIR { return item::ItemStack { item_id: pk, count: 1 }; }
        }
        // Chest: ring of oak planks with empty center
        let pl = item::ITEM_OAK_PLANKS;
        if c[0] == pl && c[1] == pl && c[2] == pl && c[3] == pl && c[4] == item::ITEM_AIR && c[5] == pl && c[6] == pl && c[7] == pl && c[8] == pl {
            return item::ItemStack { item_id: item::ITEM_CHEST, count: 1 };
        }
        // Furnace: ring of cobblestone with empty center
        let cb = item::ITEM_COBBLESTONE;
        if c[0] == cb && c[1] == cb && c[2] == cb && c[3] == cb && c[4] == item::ITEM_AIR && c[5] == cb && c[6] == cb && c[7] == cb && c[8] == cb {
            return item::ItemStack { item_id: item::ITEM_FURNACE, count: 1 };
        }
        // Diamond chestplate & leggings
        let d = item::ITEM_DIAMOND;
        if c[0] == d && c[1] == item::ITEM_AIR && c[2] == d && c[3] == d && c[4] == d && c[5] == d && c[6] == d && c[7] == d && c[8] == d {
            return item::ItemStack { item_id: item::ITEM_DIAMOND_CHESTPLATE, count: 1 };
        }
        if c[0] == d && c[1] == d && c[2] == d && c[3] == d && c[4] == item::ITEM_AIR && c[5] == d && c[6] == d && c[7] == item::ITEM_AIR && c[8] == d {
            return item::ItemStack { item_id: item::ITEM_DIAMOND_LEGGINGS, count: 1 };
        }
    }

    return item::empty_stack();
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
