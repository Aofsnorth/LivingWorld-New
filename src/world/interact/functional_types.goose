// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - `InteractResult` uses fixed inline 64-byte strings (`copy_str64` truncates silently); jukebox and lectern tables
//   are bounded to 64 entries each and cleared via `reset_functional_state()`.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.redstone;

struct InteractResult {
    handled:                bool     = false,
    block_changed:          bool     = false,
    new_state:              u16      = 0,
    has_second_block:       bool     = false,
    second_x:               i32      = 0,
    second_y:               i32      = 0,
    second_z:               i32      = 0,
    second_state:           u16      = 0,
    has_sound:              bool     = false,
    java_sound:             u8[..64] = "",
    bedrock_sound:          u8[..64] = "",
    sound_volume:           f32      = 1.0,
    sound_pitch:            f32      = 1.0,
    consume_held:           bool     = false,
    replace_held_id:        u16      = 0,
    give_item_id:           u16      = 0,
    give_item_count:        u8       = 0,
    add_food:               i32      = 0,
    add_saturation:         f32      = 0.0,
    set_respawn:            bool     = false,
    chat_message:           u8[..64] = "",
    trigger_redstone:       bool     = false,
    anger_bees:             bool     = false,
    safely_harvested_honey: bool     = false,
    trigger_explosion:      bool     = false,
    explosion_power:        f32      = 0.0,
    start_sleep:            bool     = false,
    is_bed_occupied:        bool     = false,
}

struct JukeboxEntry {
    dim:     i32 = 0,
    x:       i32 = 0,
    y:       i32 = 0,
    z:       i32 = 0,
    disc_id: u16 = 0,
}

struct LecternEntry {
    dim:     i32 = 0,
    x:       i32 = 0,
    y:       i32 = 0,
    z:       i32 = 0,
    book_id: u16 = 0,
}

const FUNCTIONAL_STATE_CAP: i64 = 64;
const RESULT_STR_CAP:       i64 = 64;

var g_jukebox_discs:     JukeboxEntry[..64] = [];
var g_lectern_books:     LecternEntry[..64] = [];
var g_jukebox_evict_idx: i64                = 0;
var g_lectern_evict_idx: i64                = 0;

fn reset_functional_state() {
    g_jukebox_discs.clear();
    g_lectern_books.clear();
    g_jukebox_evict_idx = 0;
    g_lectern_evict_idx = 0;
}

fn copy_str64(src: const u8[:]) -> u8[..64] {
    var out: u8[..64] = "";
    let limit = if src.len < RESULT_STR_CAP { src.len } else { RESULT_STR_CAP };
    for i in limit {
        out.push(src[i]);
    }
    return out;
}

fn str_has_prefix(s: const u8[:], p: const u8[:]) -> bool {
    if s.len < p.len { return false; }
    return s[..p.len] == p;
}

fn str_has_suffix(s: const u8[:], suf: const u8[:]) -> bool {
    if s.len < suf.len { return false; }
    return s[s.len - suf.len..] == suf;
}

fn set_result_sound(res: InteractResult&, jsnd: const u8[:], bsnd: const u8[:], vol: f32, pitch: f32) {
    res.has_sound = true;
    res.java_sound = copy_str64(jsnd);
    res.bedrock_sound = copy_str64(bsnd);
    res.sound_volume = vol;
    res.sound_pitch = pitch;
}

// --- Workstation GUI menu registry (Java 26.3 Protocol 777 & Bedrock 1.26.66 Protocol 2225) ---

// Returns (java_menu_type, bedrock_container_type, title, is_workstation).
// Excludes chest/barrel/ender_chest/shulker/crafting_table/furnace/blast_furnace/smoker/enchanting_table
// which have dedicated container-content handlers.
fn workstation_menu_info(block_name: const u8[:]) -> i32, u8, const u8[:], bool {
    if block_name == "minecraft:anvil" || block_name == "minecraft:chipped_anvil" || block_name == "minecraft:damaged_anvil" {
        return 8, 5, "Repair & Name", true;
    }
    if block_name == "minecraft:grindstone" { return 15, 26, "Repair & Disenchant", true; }
    if block_name == "minecraft:smithing_table" { return 21, 33, "Upgrade Gear", true; }
    if block_name == "minecraft:stonecutter" { return 24, 29, "Stonecutter", true; }
    if block_name == "minecraft:loom" { return 18, 24, "Loom", true; }
    if block_name == "minecraft:cartography_table" { return 23, 30, "Cartography Table", true; }
    if block_name == "minecraft:brewing_stand" { return 11, 4, "Brewing Stand", true; }
    if block_name == "minecraft:beacon" { return 9, 13, "Beacon", true; }
    if block_name == "minecraft:hopper" { return 16, 8, "Item Hopper", true; }
    if block_name == "minecraft:dispenser" { return 6, 6, "Dispenser", true; }
    if block_name == "minecraft:dropper" { return 6, 7, "Dropper", true; }
    if block_name == "minecraft:crafter" { return 7, 36, "Crafter", true; }
    return -1, 0, "", false;
}

// --- Lectern book tracking & comparator signals ---------------------------------------------

fn store_lectern_book_dim(dim: i32, x: i32, y: i32, z: i32, book_id: u16) {
    for i in g_lectern_books.len {
        if g_lectern_books[i].dim == dim && g_lectern_books[i].x == x
            && g_lectern_books[i].y == y && g_lectern_books[i].z == z {
            g_lectern_books[i].book_id = book_id;
            return;
        }
    }
    let entry = LecternEntry { dim: dim, x: x, y: y, z: z, book_id: book_id };
    if g_lectern_books.len < FUNCTIONAL_STATE_CAP {
        g_lectern_books.push(entry);
    } else if g_lectern_books.len > 0 {
        let slot = g_lectern_evict_idx % g_lectern_books.len;
        g_lectern_books[slot] = entry;
        g_lectern_evict_idx = (slot + 1) % g_lectern_books.len;
    }
}

fn store_lectern_book(x: i32, y: i32, z: i32, book_id: u16) {
    store_lectern_book_dim(0, x, y, z, book_id);
}

fn take_lectern_book_dim(dim: i32, x: i32, y: i32, z: i32) -> u16 {
    for i in g_lectern_books.len {
        if g_lectern_books[i].dim == dim && g_lectern_books[i].x == x
            && g_lectern_books[i].y == y && g_lectern_books[i].z == z {
            let bid = g_lectern_books[i].book_id;
            let last = g_lectern_books.len - 1;
            if i != last { g_lectern_books[i] = g_lectern_books[last]; }
            let _ = g_lectern_books.pop();
            return bid;
        }
    }
    return item::id_by_name("minecraft:writable_book");
}

fn take_lectern_book(x: i32, y: i32, z: i32) -> u16 {
    return take_lectern_book_dim(0, x, y, z);
}

fn jukebox_comparator_signal(disc_id: u16) -> i32 {
    if disc_id == item::ITEM_AIR { return 0; }
    var iname: u8[>..] = [];
    item::append_name(disc_id, iname);
    if iname == "minecraft:music_disc_13" { return 1; }
    if iname == "minecraft:music_disc_cat" { return 2; }
    if iname == "minecraft:music_disc_blocks" { return 3; }
    if iname == "minecraft:music_disc_chirp" { return 4; }
    if iname == "minecraft:music_disc_far" { return 5; }
    if iname == "minecraft:music_disc_mall" { return 6; }
    if iname == "minecraft:music_disc_mellohi" { return 7; }
    if iname == "minecraft:music_disc_stal" { return 8; }
    if iname == "minecraft:music_disc_strad" || iname == "minecraft:music_disc_lava_chicken" { return 9; }
    if iname == "minecraft:music_disc_ward" || iname == "minecraft:music_disc_tears" { return 10; }
    if iname == "minecraft:music_disc_11" || iname == "minecraft:music_disc_creator_music_box" { return 11; }
    if iname == "minecraft:music_disc_wait" || iname == "minecraft:music_disc_creator" { return 12; }
    if iname == "minecraft:music_disc_pigstep" || iname == "minecraft:music_disc_precipice" { return 13; }
    if iname == "minecraft:music_disc_otherside" || iname == "minecraft:music_disc_relic" { return 14; }
    if iname == "minecraft:music_disc_5" { return 15; }
    if str_has_prefix(iname, "minecraft:music_disc_") { return 1; }
    return 0;
}

fn cauldron_comparator_level(id: u16) -> i32 {
    if blocks::is_air_like(id) { return 0; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    if bname == "minecraft:cauldron" { return 0; }
    if bname == "minecraft:lava_cauldron" { return 3; }
    if bname == "minecraft:water_cauldron" || bname == "minecraft:powder_snow_cauldron" {
        let lvl = redstone::get_prop_int(id, "level", 1);
        if lvl < 0 { return 0; }
        if lvl > 3 { return 3; }
        return lvl;
    }
    return 0;
}

fn cake_comparator_level(id: u16) -> i32 {
    if blocks::is_air_like(id) { return 0; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    if bname == "minecraft:cake" {
        let bites = redstone::get_prop_int(id, "bites", 0);
        let rem = 7 - bites;
        if rem <= 0 { return 0; }
        if rem > 7 { return 14; }
        return rem * 2;
    }
    if str_has_suffix(bname, "candle_cake") { return 14; }
    return 0;
}

// --- Jukebox disc tracking ------------------------------------------------------------------

fn store_jukebox_disc_dim(dim: i32, x: i32, y: i32, z: i32, disc_id: u16) {
    for i in g_jukebox_discs.len {
        if g_jukebox_discs[i].dim == dim && g_jukebox_discs[i].x == x
            && g_jukebox_discs[i].y == y && g_jukebox_discs[i].z == z {
            g_jukebox_discs[i].disc_id = disc_id;
            return;
        }
    }
    let entry = JukeboxEntry { dim: dim, x: x, y: y, z: z, disc_id: disc_id };
    if g_jukebox_discs.len < FUNCTIONAL_STATE_CAP {
        g_jukebox_discs.push(entry);
    } else if g_jukebox_discs.len > 0 {
        let slot = g_jukebox_evict_idx % g_jukebox_discs.len;
        g_jukebox_discs[slot] = entry;
        g_jukebox_evict_idx = (slot + 1) % g_jukebox_discs.len;
    }
}

fn store_jukebox_disc(x: i32, y: i32, z: i32, disc_id: u16) {
    store_jukebox_disc_dim(0, x, y, z, disc_id);
}

fn take_jukebox_disc_dim(dim: i32, x: i32, y: i32, z: i32) -> u16 {
    for i in g_jukebox_discs.len {
        if g_jukebox_discs[i].dim == dim && g_jukebox_discs[i].x == x
            && g_jukebox_discs[i].y == y && g_jukebox_discs[i].z == z {
            let disc = g_jukebox_discs[i].disc_id;
            let last = g_jukebox_discs.len - 1;
            if i != last { g_jukebox_discs[i] = g_jukebox_discs[last]; }
            let _ = g_jukebox_discs.pop();
            return disc;
        }
    }
    return item::id_by_name("minecraft:music_disc_13");
}

fn take_jukebox_disc(x: i32, y: i32, z: i32) -> u16 {
    return take_jukebox_disc_dim(0, x, y, z);
}

// --- Block-state name swap preserving properties (for log stripping / copper waxing) --------

fn swap_block_base_name(cur_id: u16, new_base_name: const u8[:]) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(cur_id, st);
    var brk: i64 = -1;
    for i in st.len {
        if st[i] == '[' {
            brk = i;
            break;
        }
    }
    var target: u8[>..] = [];
    target.append(new_base_name);
    if brk >= 0 {
        target.append(st[brk..]);
    }
    let nid = blocks::id_by_state_str(target);
    if nid >= 0 && nid <= 65535 { return nid as u16, true; }
    let def = blocks::id_by_name(new_base_name);
    if def != blocks::AIR { return def, true; }
    return cur_id, false;
}

fn is_strippable_wood(bname: const u8[:]) -> bool {
    if str_has_prefix(bname, "minecraft:stripped_") { return false; }
    return str_has_suffix(bname, "_log")
        || str_has_suffix(bname, "_wood")
        || bname == "minecraft:crimson_stem"
        || bname == "minecraft:warped_stem"
        || str_has_suffix(bname, "_hyphae")
        || bname == "minecraft:bamboo_block";
}

fn is_book_item(iname: const u8[:]) -> bool {
    return iname == "minecraft:book"
        || iname == "minecraft:enchanted_book"
        || iname == "minecraft:writable_book"
        || iname == "minecraft:written_book";
}
