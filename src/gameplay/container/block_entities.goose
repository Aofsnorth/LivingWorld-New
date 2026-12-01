// Vanilla Java 26.3 misc block entities: Shulker Box, Double Chest, Ender Chest,
// Jukebox, Lectern, Composter, Cauldron, Campfire, Decorated Pot, Chiseled Bookshelf, Signs & Banners.
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;

// --- CG6: Shulker Box, Double Chest & Generic Comparator Output ---

fn is_shulker_box_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    return name == "minecraft:shulker_box" || item::has_suffix(name, "_shulker_box");
}

// Vanilla rule: shulker boxes cannot be placed inside another shulker box.
fn shulker_can_insert(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    return !is_shulker_box_item(item_id);
}

// Exact vanilla AbstractContainerMenu.getRedstoneSignalFromContainer (0..15).
fn container_comparator_signal(slots: const item::ItemStack[:]) -> i32 {
    if slots.len == 0 { return 0; }
    var total_fill: f64 = 0.0;
    var non_empty:  i32 = 0;
    for st in slots {
        if !item::is_empty(st) {
            let max_st = item::props(st.item_id).max_stack as f64;
            if max_st > 0.0 {
                total_fill += (st.count as f64) / max_st;
            }
            non_empty++;
        }
    }
    if non_empty == 0 { return 0; }
    let avg = total_fill / (slots.len as f64);
    let sig = (1.0 + avg * 14.0) as i32;
    return if sig > 15 { 15 } else { sig };
}

// --- CG7: Jukebox & Lectern ---

// Vanilla Java 26.3 Jukebox comparator output (1..15) per music disc item.
fn jukebox_disc_comparator_signal(item_id: u16) -> i32 {
    if item_id == item::ITEM_AIR { return 0; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:music_disc_13" { return 1; }
    if name == "minecraft:music_disc_cat" { return 2; }
    if name == "minecraft:music_disc_blocks" { return 3; }
    if name == "minecraft:music_disc_chirp" { return 4; }
    if name == "minecraft:music_disc_far" { return 5; }
    if name == "minecraft:music_disc_mall" { return 6; }
    if name == "minecraft:music_disc_mellohi" { return 7; }
    if name == "minecraft:music_disc_stal" { return 8; }
    if name == "minecraft:music_disc_strad" { return 9; }
    if name == "minecraft:music_disc_ward" { return 10; }
    if name == "minecraft:music_disc_11" { return 11; }
    if name == "minecraft:music_disc_wait" { return 12; }
    if name == "minecraft:music_disc_pigstep" { return 13; }
    if name == "minecraft:music_disc_otherside" || name == "minecraft:music_disc_creator_music_box"
        || name == "minecraft:music_disc_precipice" {
        return 14;
    }
    if name == "minecraft:music_disc_5" || name == "minecraft:music_disc_relic"
        || name == "minecraft:music_disc_creator" || item::has_prefix(name, "minecraft:music_disc_") {
        return 15;
    }
    return 0;
}

// Vanilla Java 26.3 Lectern comparator output (0..15) for 0-based page out of total_pages.
fn lectern_comparator_signal(has_book: bool, page: i32, total_pages: i32) -> i32 {
    if !has_book || total_pages <= 0 { return 0; }
    if total_pages == 1 { return 15; }
    var p = page;
    if p < 0 { p = 0; }
    if p >= total_pages { p = total_pages - 1; }
    let ratio = (p as f64) / ((total_pages - 1) as f64);
    let sig = (1.0 + ratio * 14.0) as i32;
    return if sig > 15 { 15 } else { sig };
}

// --- CG8: Composter, Cauldron, Campfire, Decorated Pot, Chiseled Bookshelf ---

// Vanilla Java 26.3 Composter chance (percent 0..100) for compostable items.
fn composter_chance_percent(item_id: u16) -> i32 {
    if item_id == item::ITEM_AIR { return 0; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:cake" || name == "minecraft:pumpkin_pie" { return 100; }
    if name == "minecraft:baked_potato" || name == "minecraft:bread" || name == "minecraft:cookie"
        || name == "minecraft:hay_block" || name == "minecraft:nether_wart_block"
        || name == "minecraft:warped_wart_block" || name == "minecraft:flower_pot" {
        return 85;
    }
    if name == "minecraft:apple" || name == "minecraft:carrot" || name == "minecraft:potato"
        || name == "minecraft:wheat" || name == "minecraft:pumpkin" || name == "minecraft:melon"
        || name == "minecraft:cocoa_beans" || name == "minecraft:red_mushroom"
        || name == "minecraft:brown_mushroom" || name == "minecraft:sugar_cane" {
        return 65;
    }
    if name == "minecraft:dried_kelp_block" || name == "minecraft:melon_slice"
        || name == "minecraft:vine" || name == "minecraft:cactus" || name == "minecraft:sugar_cane" {
        return 50;
    }
    if name == "minecraft:wheat_seeds" || name == "minecraft:melon_seeds" || name == "minecraft:pumpkin_seeds"
        || name == "minecraft:beetroot_seeds" || name == "minecraft:kelp" || name == "minecraft:dried_kelp"
        || name == "minecraft:sweet_berries" || name == "minecraft:glow_berries"
        || item::has_suffix(name, "_sapling") || item::has_suffix(name, "_leaves") {
        return 30;
    }
    return 0;
}

const CAMPFIRE_COOK_TICKS: i32 = 600; // 30 seconds at 20 Hz

struct CampfireData {
    items:      item::ItemStack[4] = [item::ItemStack {}; 4],
    cook_ticks: i32[4]             = [0; 4],
    lit:        bool               = true,
    signal:     bool               = false, // true when hay_block underneath
}

// Chiseled Bookshelf comparator output: 1..6 for last interacted slot (0..5), or 0 if none.
fn chiseled_bookshelf_comparator(last_interacted_slot: i32) -> i32 {
    if last_interacted_slot < 0 || last_interacted_slot > 5 { return 0; }
    return last_interacted_slot + 1;
}

// Cauldron comparator output: 0 empty, 1..3 for water/powder_snow level, 3 for lava.
fn cauldron_comparator_signal(is_lava: bool, level: i32) -> i32 {
    if is_lava { return 3; }
    if level <= 0 { return 0; }
    return if level > 3 { 3 } else { level };
}

// Decorated Pot comparator output: 0..15 for its single-stack storage.
fn decorated_pot_comparator_signal(st: item::ItemStack) -> i32 {
    let arr: item::ItemStack[1] = [st];
    return container_comparator_signal(arr);
}
