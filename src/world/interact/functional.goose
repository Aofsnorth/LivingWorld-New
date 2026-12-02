// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Sneaking (`sneaking == true`) or air-like target blocks short-circuit immediately with `handled = false`.
// - Dispatches deterministically in fixed order (`part1 -> part2 -> part3`), returning on the first `handled` match.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.weather;
import world.redstone;

import world.interact.functional_types;
import world.interact.functional_doors;
import world.interact.functional_blocks;
import world.interact.functional_world;
import world.interact.functional_tools;

// --- Main Functional Block Right-Click Dispatcher -------------------------------------------

fn interact_functional_block(
    w:           world::World&,
    x:           i32,
    y:           i32,
    z:           i32,
    held_item:   u16,
    player_food: i32,
    creative:    bool,
    sneaking:    bool,
) -> InteractResult {
    var res = InteractResult {};
    if sneaking { return res; }

    let cur = world::get_block(w, x, y, z);
    if blocks::is_air_like(cur) { return res; }

    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    var iname: u8[>..] = [];
    if held_item != item::ITEM_AIR {
        item::append_name(held_item, iname);
    }

    let is_igniter = iname == "minecraft:flint_and_steel" || iname == "minecraft:fire_charge";
    let is_shovel = str_has_suffix(iname, "_shovel");
    let is_axe = str_has_suffix(iname, "_axe");

    let r1 = interact_functional_blocks_part1(w, x, y, z, cur, bname, held_item, iname, player_food, creative, is_igniter);
    if r1.handled { return r1; }

    let r2 = interact_functional_blocks_part2(w, x, y, z, cur, bname, held_item, iname, is_igniter, is_shovel);
    if r2.handled { return r2; }

    return interact_functional_blocks_part3(w, x, y, z, cur, bname, held_item, iname, creative, is_shovel, is_axe);
}
