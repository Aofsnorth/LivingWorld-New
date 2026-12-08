// Vanilla Java 26.3 misc block entities: Shulker Box, Double Chest, Ender Chest,
// Jukebox, Lectern, Composter, Cauldron, Campfire, Decorated Pot, Chiseled Bookshelf, Signs & Banners.
//
// Public invariants:
// - Pure edition-agnostic block-entity rules: `shulker_can_insert` rejects `ITEM_AIR` and nested `*_shulker_box` items.
// - All comparator signal evaluators (`container_comparator_signal`, `jukebox_disc_comparator_signal`,
//   `lectern_comparator_signal`) return bounded redstone levels in `[0..15]`.
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;
import gameplay.container.furnace;

const MAX_COMPARATOR_SIGNAL: i32 = 15;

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
                total_fill += st.count / max_st;
            }
            non_empty++;
        }
    }
    if non_empty == 0 { return 0; }
    let avg = total_fill / slots.len;
    let sig = (1.0 + avg * 14.0) as i32;
    if sig < 0 { return 0; }
    if sig > MAX_COMPARATOR_SIGNAL { return MAX_COMPARATOR_SIGNAL; }
    return sig;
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
    if name == "minecraft:music_disc_stal" || name == "minecraft:music_disc_bounce" { return 8; }
    if name == "minecraft:music_disc_strad" || name == "minecraft:music_disc_lava_chicken" { return 9; }
    if name == "minecraft:music_disc_ward" || name == "minecraft:music_disc_tears" { return 10; }
    if name == "minecraft:music_disc_11" || name == "minecraft:music_disc_creator_music_box" { return 11; }
    if name == "minecraft:music_disc_wait" || name == "minecraft:music_disc_creator" { return 12; }
    if name == "minecraft:music_disc_pigstep" || name == "minecraft:music_disc_precipice" { return 13; }
    if name == "minecraft:music_disc_otherside" || name == "minecraft:music_disc_relic" { return 14; }
    if name == "minecraft:music_disc_5" || item::has_prefix(name, "minecraft:music_disc_") { return 15; }
    return 0;
}

// Vanilla Java 26.3 Lectern comparator output (0..15) for 0-based page out of total_pages.
fn lectern_comparator_signal(has_book: bool, page: i32, total_pages: i32) -> i32 {
    if !has_book || total_pages <= 0 { return 0; }
    if total_pages == 1 { return 15; }
    var p = page;
    if p < 0 { p = 0; }
    if p >= total_pages { p = total_pages - 1; }
    let ratio = (p as f64) / (total_pages - 1);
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
        || name == "minecraft:warped_wart_block" || name == "minecraft:flowering_azalea"
        || name == "minecraft:red_mushroom_block" || name == "minecraft:brown_mushroom_block"
        || name == "minecraft:torchflower" || name == "minecraft:pitcher_plant" {
        return 85;
    }
    if name == "minecraft:apple" || name == "minecraft:beetroot" || name == "minecraft:carrot"
        || name == "minecraft:potato" || name == "minecraft:wheat" || name == "minecraft:pumpkin"
        || name == "minecraft:carved_pumpkin" || name == "minecraft:melon"
        || name == "minecraft:cocoa_beans" || name == "minecraft:red_mushroom"
        || name == "minecraft:brown_mushroom" || name == "minecraft:crimson_fungus"
        || name == "minecraft:warped_fungus" || name == "minecraft:lily_pad"
        || name == "minecraft:sea_pickle" || name == "minecraft:shroomlight"
        || name == "minecraft:nether_wart" || name == "minecraft:crimson_roots"
        || name == "minecraft:warped_roots" || name == "minecraft:moss_block"
        || name == "minecraft:azalea" || name == "minecraft:big_dripleaf"
        || name == "minecraft:spore_blossom" || name == "minecraft:fern"
        || name == "minecraft:large_fern" || name == "minecraft:mushroom_stem"
        || name == "minecraft:dandelion" || name == "minecraft:poppy"
        || name == "minecraft:blue_orchid" || name == "minecraft:allium"
        || name == "minecraft:azure_bluet" || name == "minecraft:red_tulip"
        || name == "minecraft:orange_tulip" || name == "minecraft:white_tulip"
        || name == "minecraft:pink_tulip" || name == "minecraft:oxeye_daisy"
        || name == "minecraft:cornflower" || name == "minecraft:lily_of_the_valley"
        || name == "minecraft:wither_rose" || name == "minecraft:sunflower"
        || name == "minecraft:lilac" || name == "minecraft:rose_bush"
        || name == "minecraft:peony" || name == "minecraft:open_eyeblossom"
        || name == "minecraft:closed_eyeblossom" {
        return 65;
    }
    if name == "minecraft:dried_kelp_block" || name == "minecraft:melon_slice"
        || name == "minecraft:vine" || name == "minecraft:cactus" || name == "minecraft:sugar_cane"
        || name == "minecraft:flowering_azalea_leaves" || name == "minecraft:tall_grass"
        || name == "minecraft:nether_sprouts" || name == "minecraft:twisting_vines"
        || name == "minecraft:weeping_vines" || name == "minecraft:glow_lichen" {
        return 50;
    }
    if name == "minecraft:wheat_seeds" || name == "minecraft:melon_seeds" || name == "minecraft:pumpkin_seeds"
        || name == "minecraft:beetroot_seeds" || name == "minecraft:torchflower_seeds"
        || name == "minecraft:pitcher_pod" || name == "minecraft:kelp" || name == "minecraft:dried_kelp"
        || name == "minecraft:sweet_berries" || name == "minecraft:glow_berries"
        || name == "minecraft:short_grass" || name == "minecraft:seagrass"
        || name == "minecraft:hanging_roots" || name == "minecraft:moss_carpet"
        || name == "minecraft:small_dripleaf" || name == "minecraft:pink_petals"
        || name == "minecraft:mangrove_propagule" || name == "minecraft:mangrove_roots"
        || item::has_suffix(name, "_sapling") || item::has_suffix(name, "_leaves") {
        return 30;
    }
    return 0;
}

const CAMPFIRE_COOK_TICKS: i32 = 600; // 30 seconds at 20 Hz

// CampfireData and misc block entity structs live in gameplay.container.types so container::Store owns them.

fn find_campfire_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.campfires.len {
        if s.campfires[i].active && s.campfires[i].dim == dim && s.campfires[i].x == x && s.campfires[i].y == y && s.campfires[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_campfire(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_campfire_dim(s, 0, x, y, z);
}

fn ensure_campfire_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_campfire_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.campfires.len {
        if !s.campfires[i].active {
            s.campfires[i] = CampfireData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.campfires.len;
    s.campfires.push(CampfireData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_campfire(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_campfire_dim(s, 0, x, y, z);
}

fn remove_campfire_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_campfire_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.campfires[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_campfire(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_campfire_dim(s, 0, x, y, z);
}

const CAMPFIRE_COOLDOWN_STEP: i32 = 2; // Vanilla CampfireBlockEntity.cooldownTick decrement per tick

struct CampfireCookDrop {
    x:    i32             = 0,
    y:    i32             = 0,
    z:    i32             = 0,
    item: item::ItemStack = item::ItemStack {},
    dim:  i32             = 0,
}

// Vanilla Java 26.3 campfire cooking recipes (same 9 foods as smoker: beef, porkchop, chicken,
// mutton, rabbit, cod, salmon, potato, kelp).
fn campfire_cook_result(input_id: u16) -> u16 {
    return smelt_food_result(input_id);
}

// Places 1 cookable food item into the first empty slot of the campfire at (dim, x, y, z).
// Returns false if the item is not campfire-cookable or all 4 slots are occupied.
fn campfire_add_item_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, item_id: u16) -> bool {
    if campfire_cook_result(item_id) == item::ITEM_AIR { return false; }
    let idx = ensure_campfire_dim(s, dim, x, y, z);
    for slot in CAMPFIRE_SLOTS {
        if item::is_empty(s.campfires[idx].items[slot]) {
            s.campfires[idx].items[slot] = item::ItemStack { item_id: item_id, count: 1 };
            s.campfires[idx].cook_ticks[slot] = 0;
            s.dirty = true;
            return true;
        }
    }
    return false;
}

// Places 1 cookable food item into the first empty slot of the campfire at (x, y, z).
// Returns false if the item is not campfire-cookable or all 4 slots are occupied.
fn campfire_add_item(s: Store&, x: i32, y: i32, z: i32, item_id: u16) -> bool {
    return campfire_add_item_dim(s, 0, x, y, z, item_id);
}

// Updates a campfire's lit state (true = cooking, false = cooling down).
fn campfire_set_lit_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, lit: bool) -> bool {
    let idx = find_campfire_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    if s.campfires[idx].lit != lit {
        s.campfires[idx].lit = lit;
        s.dirty = true;
    }
    return true;
}

// Updates a campfire's lit state (true = cooking, false = cooling down).
fn campfire_set_lit(s: Store&, x: i32, y: i32, z: i32, lit: bool) -> bool {
    return campfire_set_lit_dim(s, 0, x, y, z, lit);
}

// Pops all items currently on the campfire at (dim, x, y, z) into `out_drops` and clears slots.
fn campfire_pop_all_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, out_drops: CampfireCookDrop[>..]&) -> i32 {
    let idx = find_campfire_dim(s, dim, x, y, z);
    if idx < 0 { return 0; }
    let cdim = s.campfires[idx].dim;
    var popped: i32 = 0;
    for slot in CAMPFIRE_SLOTS {
        let st = s.campfires[idx].items[slot];
        if !item::is_empty(st) {
            out_drops.push(CampfireCookDrop { x: x, y: y, z: z, item: st, dim: cdim });
            s.campfires[idx].items[slot] = item::ItemStack {};
            s.campfires[idx].cook_ticks[slot] = 0;
            popped++;
        }
    }
    if popped > 0 { s.dirty = true; }
    return popped;
}

// Pops all items currently on the campfire at (x, y, z) into `out_drops` and clears slots.
fn campfire_pop_all(s: Store&, x: i32, y: i32, z: i32, out_drops: CampfireCookDrop[>..]&) -> i32 {
    return campfire_pop_all_dim(s, 0, x, y, z, out_drops);
}

// Advances one 20 Hz tick for every active campfire in `s`.
// Lit campfires advance non-empty slots up to CAMPFIRE_COOK_TICKS (600 = 30s) and append finished
// items to `out_drops`. Unlit campfires cool cooking progress by 2 ticks/tick clamped to 0.
fn tick_campfires(s: Store&, out_drops: CampfireCookDrop[>..]&) -> i32 {
    var completed: i32 = 0;
    for i in s.campfires.len {
        if !s.campfires[i].active { continue; }
        let lit = s.campfires[i].lit;
        let cdim = s.campfires[i].dim;
        let cx = s.campfires[i].x;
        let cy = s.campfires[i].y;
        let cz = s.campfires[i].z;
        for slot in CAMPFIRE_SLOTS {
            if item::is_empty(s.campfires[i].items[slot]) { continue; }
            if lit {
                if s.campfires[i].cook_ticks[slot] < 0 {
                    s.campfires[i].cook_ticks[slot] = 0;
                }
                s.campfires[i].cook_ticks[slot] += 1;
                if s.campfires[i].cook_ticks[slot] >= CAMPFIRE_COOK_TICKS {
                    let raw_id = s.campfires[i].items[slot].item_id;
                    let cooked = campfire_cook_result(raw_id);
                    let drop_id = if cooked != item::ITEM_AIR { cooked } else { raw_id };
                    out_drops.push(CampfireCookDrop {
                        x:    cx,
                        y:    cy,
                        z:    cz,
                        item: item::ItemStack { item_id: drop_id, count: 1 },
                        dim:  cdim,
                    });
                    s.campfires[i].items[slot] = item::ItemStack {};
                    s.campfires[i].cook_ticks[slot] = 0;
                    s.dirty = true;
                    completed++;
                }
            } else if s.campfires[i].cook_ticks[slot] > 0 {
                let next = s.campfires[i].cook_ticks[slot] - CAMPFIRE_COOLDOWN_STEP;
                s.campfires[i].cook_ticks[slot] = if next < 0 { 0 } else { next };
            } else if s.campfires[i].cook_ticks[slot] < 0 {
                s.campfires[i].cook_ticks[slot] = 0;
            }
        }
    }
    return completed;
}

fn find_jukebox_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.jukeboxes.len {
        if s.jukeboxes[i].active && s.jukeboxes[i].dim == dim && s.jukeboxes[i].x == x && s.jukeboxes[i].y == y && s.jukeboxes[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_jukebox(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_jukebox_dim(s, 0, x, y, z);
}

fn ensure_jukebox_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_jukebox_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.jukeboxes.len {
        if !s.jukeboxes[i].active {
            s.jukeboxes[i] = JukeboxData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.jukeboxes.len;
    s.jukeboxes.push(JukeboxData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_jukebox(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_jukebox_dim(s, 0, x, y, z);
}

fn remove_jukebox_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_jukebox_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.jukeboxes[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_jukebox(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_jukebox_dim(s, 0, x, y, z);
}

fn find_lectern_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.lecterns.len {
        if s.lecterns[i].active && s.lecterns[i].dim == dim && s.lecterns[i].x == x && s.lecterns[i].y == y && s.lecterns[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_lectern(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_lectern_dim(s, 0, x, y, z);
}

fn ensure_lectern_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_lectern_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.lecterns.len {
        if !s.lecterns[i].active {
            s.lecterns[i] = LecternData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.lecterns.len;
    s.lecterns.push(LecternData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_lectern(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_lectern_dim(s, 0, x, y, z);
}

fn remove_lectern_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_lectern_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.lecterns[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_lectern(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_lectern_dim(s, 0, x, y, z);
}

fn find_bookshelf_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.bookshelves.len {
        if s.bookshelves[i].active && s.bookshelves[i].dim == dim && s.bookshelves[i].x == x && s.bookshelves[i].y == y && s.bookshelves[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_bookshelf(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_bookshelf_dim(s, 0, x, y, z);
}

fn ensure_bookshelf_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_bookshelf_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.bookshelves.len {
        if !s.bookshelves[i].active {
            s.bookshelves[i] = ChiseledBookshelfData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.bookshelves.len;
    s.bookshelves.push(ChiseledBookshelfData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_bookshelf(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_bookshelf_dim(s, 0, x, y, z);
}

fn remove_bookshelf_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_bookshelf_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.bookshelves[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_bookshelf(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_bookshelf_dim(s, 0, x, y, z);
}

fn find_decorated_pot_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.pots.len {
        if s.pots[i].active && s.pots[i].dim == dim && s.pots[i].x == x && s.pots[i].y == y && s.pots[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_decorated_pot(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_decorated_pot_dim(s, 0, x, y, z);
}

fn ensure_decorated_pot_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_decorated_pot_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.pots.len {
        if !s.pots[i].active {
            s.pots[i] = DecoratedPotData { x: x, y: y, z: z, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.pots.len;
    s.pots.push(DecoratedPotData { x: x, y: y, z: z, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_decorated_pot(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_decorated_pot_dim(s, 0, x, y, z);
}

fn remove_decorated_pot_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_decorated_pot_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.pots[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_decorated_pot(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_decorated_pot_dim(s, 0, x, y, z);
}

fn find_shulker_box_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.shulker_boxes.len {
        if s.shulker_boxes[i].active && s.shulker_boxes[i].dim == dim && s.shulker_boxes[i].x == x
            && s.shulker_boxes[i].y == y && s.shulker_boxes[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_shulker_box(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_shulker_box_dim(s, 0, x, y, z);
}

fn ensure_shulker_box_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, color: u8) -> i64 {
    let idx = find_shulker_box_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in s.shulker_boxes.len {
        if !s.shulker_boxes[i].active {
            s.shulker_boxes[i] = ShulkerBoxData { x: x, y: y, z: z, color: color, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.shulker_boxes.len;
    s.shulker_boxes.push(ShulkerBoxData { x: x, y: y, z: z, color: color, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_shulker_box(s: Store&, x: i32, y: i32, z: i32, color: u8) -> i64 {
    return ensure_shulker_box_dim(s, 0, x, y, z, color);
}

fn remove_shulker_box_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_shulker_box_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.shulker_boxes[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_shulker_box(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_shulker_box_dim(s, 0, x, y, z);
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
