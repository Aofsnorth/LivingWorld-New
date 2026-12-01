// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.weather;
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
    x:       i32 = 0,
    y:       i32 = 0,
    z:       i32 = 0,
    disc_id: u16 = 0,
}

struct LecternEntry {
    x:       i32 = 0,
    y:       i32 = 0,
    z:       i32 = 0,
    book_id: u16 = 0,
}

var g_jukebox_discs: JukeboxEntry[..64] = [];
var g_lectern_books: LecternEntry[..64] = [];

fn reset_functional_state() {
    g_jukebox_discs.clear();
    g_lectern_books.clear();
}

fn copy_str64(src: const u8[:]) -> u8[..64] {
    var out: u8[..64] = "";
    for i in src.len {
        if i < 64 { out.push(src[i]); }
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

// --- Note Block instrument & pitch ----------------------------------------------------------

fn note_block_instrument_for_below(below_id: u16) -> const u8[:], const u8[:] {
    if blocks::is_air_like(below_id) { return "harp", "note.harp"; }
    var bn: u8[>..] = [];
    blocks::append_name(below_id, bn);
    if bn == "minecraft:gold_block" { return "bell", "note.bell"; }
    if bn == "minecraft:clay" || bn == "minecraft:honeycomb_block" || str_has_prefix(bn, "minecraft:infested_") {
        return "flute", "note.flute";
    }
    if bn == "minecraft:packed_ice" { return "chime", "note.chime"; }
    if str_has_suffix(bn, "_wool") { return "guitar", "note.guitar"; }
    if bn == "minecraft:bone_block" { return "xylophone", "note.xylophone"; }
    if bn == "minecraft:iron_block" { return "iron_xylophone", "note.iron_xylophone"; }
    if bn == "minecraft:soul_sand" { return "cow_bell", "note.cow_bell"; }
    if bn == "minecraft:pumpkin" { return "didgeridoo", "note.didgeridoo"; }
    if bn == "minecraft:emerald_block" { return "bit", "note.bit"; }
    if bn == "minecraft:hay_block" { return "banjo", "note.banjo"; }
    if bn == "minecraft:glowstone" { return "pling", "note.pling"; }
    if bn == "minecraft:sand" || bn == "minecraft:red_sand" || bn == "minecraft:gravel" || str_has_suffix(bn, "_concrete_powder") {
        return "snare", "note.snare";
    }
    if bn == "minecraft:glass"
        || str_has_suffix(bn, "_glass")
        || str_has_suffix(bn, "_glass_pane")
        || bn == "minecraft:glass_pane"
        || bn == "minecraft:sea_lantern"
        || bn == "minecraft:beacon" {
        return "hat", "note.hat";
    }
    if str_has_suffix(bn, "_planks")
        || str_has_suffix(bn, "_log")
        || str_has_suffix(bn, "_wood")
        || str_has_suffix(bn, "_fence")
        || str_has_suffix(bn, "_fence_gate")
        || bn == "minecraft:crafting_table"
        || bn == "minecraft:bookshelf"
        || bn == "minecraft:chiseled_bookshelf"
        || bn == "minecraft:chest"
        || bn == "minecraft:trapped_chest"
        || bn == "minecraft:barrel"
        || bn == "minecraft:jukebox"
        || bn == "minecraft:note_block"
        || bn == "minecraft:campfire"
        || bn == "minecraft:soul_campfire"
        || bn == "minecraft:lectern"
        || bn == "minecraft:composter"
        || bn == "minecraft:beehive"
        || bn == "minecraft:bee_nest" {
        return "bass", "note.bass";
    }
    if bn == "minecraft:stone"
        || bn == "minecraft:cobblestone"
        || bn == "minecraft:deepslate"
        || bn == "minecraft:cobbled_deepslate"
        || bn == "minecraft:granite"
        || bn == "minecraft:diorite"
        || bn == "minecraft:andesite"
        || bn == "minecraft:obsidian"
        || bn == "minecraft:bedrock"
        || bn == "minecraft:netherrack"
        || bn == "minecraft:blackstone"
        || bn == "minecraft:basalt"
        || bn == "minecraft:tuff"
        || bn == "minecraft:calcite"
        || bn == "minecraft:end_stone"
        || bn == "minecraft:furnace"
        || bn == "minecraft:blast_furnace"
        || bn == "minecraft:smoker"
        || bn == "minecraft:dispenser"
        || bn == "minecraft:dropper"
        || bn == "minecraft:observer"
        || str_has_suffix(bn, "_bricks")
        || str_has_suffix(bn, "_ore")
        || str_has_suffix(bn, "_terracotta")
        || str_has_suffix(bn, "_concrete")
        || str_has_suffix(bn, "_sandstone") {
        return "basedrum", "note.bd";
    }
    return "harp", "note.harp";
}

fn note_block_pitch(note: i32) -> f32 {
    return pow(2.0, (note - 12) / 12.0) as f32;
}

// --- Composter item classifier & vanilla Java 26.3 probabilities ----------------------------

fn composter_chance(iname: const u8[:]) -> f32 {
    if iname.len == 0 { return 0.0; }
    // 100% tier
    if iname == "minecraft:cake" || iname == "minecraft:pumpkin_pie" { return 1.0; }
    // 85% tier
    if iname == "minecraft:baked_potato"
        || iname == "minecraft:bread"
        || iname == "minecraft:cookie"
        || iname == "minecraft:hay_block"
        || iname == "minecraft:flowering_azalea"
        || iname == "minecraft:nether_wart_block"
        || iname == "minecraft:warped_wart_block" {
        return 0.85;
    }
    // 65% tier
    if iname == "minecraft:apple"
        || iname == "minecraft:beetroot"
        || iname == "minecraft:carrot"
        || iname == "minecraft:cocoa_beans"
        || iname == "minecraft:fern"
        || iname == "minecraft:large_fern"
        || iname == "minecraft:lily_pad"
        || iname == "minecraft:melon"
        || iname == "minecraft:moss_block"
        || iname == "minecraft:brown_mushroom"
        || iname == "minecraft:red_mushroom"
        || iname == "minecraft:potato"
        || iname == "minecraft:pumpkin"
        || iname == "minecraft:carved_pumpkin"
        || iname == "minecraft:wheat"
        || iname == "minecraft:big_dripleaf"
        || iname == "minecraft:dandelion"
        || iname == "minecraft:poppy"
        || iname == "minecraft:blue_orchid"
        || iname == "minecraft:allium"
        || iname == "minecraft:azure_bluet"
        || iname == "minecraft:oxeye_daisy"
        || iname == "minecraft:cornflower"
        || iname == "minecraft:lily_of_the_valley"
        || iname == "minecraft:sunflower"
        || iname == "minecraft:lilac"
        || iname == "minecraft:rose_bush"
        || iname == "minecraft:peony"
        || str_has_suffix(iname, "_tulip")
        || str_has_suffix(iname, "_flower")
        || str_has_suffix(iname, "_roots") {
        return 0.65;
    }
    // 50% tier
    if iname == "minecraft:cactus"
        || iname == "minecraft:dried_kelp_block"
        || iname == "minecraft:melon_slice"
        || iname == "minecraft:sugar_cane"
        || iname == "minecraft:tall_grass"
        || iname == "minecraft:vine" {
        return 0.5;
    }
    // 30% tier
    if str_has_suffix(iname, "_seeds")
        || str_has_suffix(iname, "_leaves")
        || str_has_suffix(iname, "_sapling")
        || str_has_suffix(iname, "_petals")
        || iname == "minecraft:dried_kelp"
        || iname == "minecraft:kelp"
        || iname == "minecraft:seagrass"
        || iname == "minecraft:short_grass"
        || iname == "minecraft:moss_carpet"
        || iname == "minecraft:sweet_berries"
        || iname == "minecraft:glow_berries"
        || iname == "minecraft:small_dripleaf" {
        return 0.3;
    }
    return 0.0;
}

fn is_compostable_item(iname: const u8[:]) -> bool {
    return composter_chance(iname) > 0.0;
}

// Advances a composter at level=7 to ready level=8 (called after vanilla 20-tick delay).
fn composter_ready_tick(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:composter" { return false; }
    if redstone::get_prop_int(cur, "level", 0) != 7 { return false; }
    let next, ok = redstone::set_prop_int(cur, "level", 8);
    if !ok { return false; }
    world::set_block(w, x, y, z, next);
    return true;
}

// Probabilistic vanilla Java 26.3 composter fill using `composter_chance(iname)`.
fn composter_try_fill_rng(w: world::World&, x: i32, y: i32, z: i32, held_item: u16, r: rng&) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block(w, x, y, z);
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    if bname != "minecraft:composter" { return res; }
    let lvl = redstone::get_prop_int(cur, "level", 0);
    if lvl >= 7 { return res; }
    var iname: u8[>..] = [];
    if held_item != item::ITEM_AIR { item::append_name(held_item, iname); }
    let chance = composter_chance(iname);
    if chance <= 0.0 { return res; }
    res.handled = true;
    res.consume_held = true;
    let roll = (r.rand_int(10000) as f32) / 10000.0;
    if lvl == 0 || roll < chance {
        let next_lvl = lvl + 1;
        let next, ok = redstone::set_prop_int(cur, "level", next_lvl);
        if ok {
            world::set_block(w, x, y, z, next);
            res.block_changed = true;
            res.new_state = next;
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:block.composter.fill_success", "block.composter.fill_success", 1.0, 1.0);
        }
    } else {
        set_result_sound(res, "minecraft:block.composter.fill", "block.composter.fill", 1.0, 1.0);
    }
    return res;
}

// --- Jukebox & Lectern tracking + Comparator signal helpers ---------------------------------

fn store_lectern_book(x: i32, y: i32, z: i32, book_id: u16) {
    for i in g_lectern_books.len {
        if g_lectern_books[i].x == x && g_lectern_books[i].y == y && g_lectern_books[i].z == z {
            g_lectern_books[i].book_id = book_id;
            return;
        }
    }
    let entry = LecternEntry { x: x, y: y, z: z, book_id: book_id };
    if g_lectern_books.len < 64 {
        g_lectern_books.push(entry);
    } else {
        g_lectern_books[0] = entry;
    }
}

fn take_lectern_book(x: i32, y: i32, z: i32) -> u16 {
    for i in g_lectern_books.len {
        if g_lectern_books[i].x == x && g_lectern_books[i].y == y && g_lectern_books[i].z == z {
            let bid = g_lectern_books[i].book_id;
            let last = g_lectern_books.len - 1;
            if i != last { g_lectern_books[i] = g_lectern_books[last]; }
            let _ = g_lectern_books.pop();
            return bid;
        }
    }
    return item::id_by_name("minecraft:writable_book");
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
        return redstone::get_prop_int(id, "level", 1);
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
        return if rem > 0 { rem * 2 } else { 0 };
    }
    if str_has_suffix(bname, "candle_cake") { return 14; }
    return 0;
}

// --- Doors, Trapdoors, Fence Gates & Beds (Java 26.3 parity) --------------------------------

fn is_door_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return str_has_suffix(bname, "_door") && !str_has_suffix(bname, "_trapdoor");
}

fn is_iron_door(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return bname == "minecraft:iron_door";
}

fn is_trapdoor_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return str_has_suffix(bname, "_trapdoor");
}

fn is_iron_trapdoor(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return bname == "minecraft:iron_trapdoor";
}

fn is_fence_gate_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return str_has_suffix(bname, "_fence_gate");
}

// Vanilla DoorBlock.getHinge() placement hinge resolver ("left" or "right").
fn compute_door_hinge(
    w:       world::World&,
    x:       i32,
    y:       i32,
    z:       i32,
    facing:  const u8[:],
    click_x: f32,
    click_z: f32,
) -> const u8[:] {
    var step_x: i32 = 0;
    var step_z: i32 = 0;
    var lx:     i32 = 0;
    var lz:     i32 = 0;
    var rx:     i32 = 0;
    var rz:     i32 = 0;
    if facing == "north" {
        step_z = -1;
        lx = -1;
        rx = 1;
    } else if facing == "south" {
        step_z = 1;
        lx = 1;
        rx = -1;
    } else if facing == "east" {
        step_x = 1;
        lz = -1;
        rz = 1;
    } else {
        step_x = -1;
        lz = 1;
        rz = -1;
    }

    let lb_lo = world::get_block(w, x + lx, y, z + lz);
    let lb_hi = world::get_block(w, x + lx, y + 1, z + lz);
    let rb_lo = world::get_block(w, x + rx, y, z + rz);
    let rb_hi = world::get_block(w, x + rx, y + 1, z + rz);

    var score: i32 = 0;
    if blocks::is_solid(lb_lo) && !is_door_block(lb_lo) { score--; }
    if blocks::is_solid(lb_hi) && !is_door_block(lb_hi) { score--; }
    if blocks::is_solid(rb_lo) && !is_door_block(rb_lo) { score++; }
    if blocks::is_solid(rb_hi) && !is_door_block(rb_hi) { score++; }

    var has_left_door = false;
    if is_door_block(lb_lo) {
        var lst: u8[>..] = [];
        blocks::append_canonical_state(lb_lo, lst);
        if redstone::has_sub(lst, "half=lower") { has_left_door = true; }
    }
    var has_right_door = false;
    if is_door_block(rb_lo) {
        var rst: u8[>..] = [];
        blocks::append_canonical_state(rb_lo, rst);
        if redstone::has_sub(rst, "half=lower") { has_right_door = true; }
    }

    if (!has_left_door || has_right_door) && score <= 0 {
        if (!has_right_door || has_left_door) && score >= 0 {
            let right_side = (step_x < 0 && click_z < 0.5)
                || (step_x > 0 && click_z > 0.5)
                || (step_z < 0 && click_x > 0.5)
                || (step_z > 0 && click_x < 0.5);
            return if right_side { "right" } else { "left" };
        }
        return "left";
    }
    return "right";
}

fn door_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "copper") {
        return if is_open { "minecraft:block.copper_door.open" } else { "minecraft:block.copper_door.close" },
               if is_open { "open.copper_door" } else { "close.copper_door" };
    }
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_door.open" } else { "minecraft:block.bamboo_wood_door.close" },
               if is_open { "open.bamboo_wood_door" } else { "close.bamboo_wood_door" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_door.open" } else { "minecraft:block.cherry_wood_door.close" },
               if is_open { "open.cherry_wood_door" } else { "close.cherry_wood_door" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_door.open" } else { "minecraft:block.nether_wood_door.close" },
               if is_open { "open.nether_wood_door" } else { "close.nether_wood_door" };
    }
    return if is_open { "minecraft:block.wooden_door.open" } else { "minecraft:block.wooden_door.close" },
           if is_open { "random.door_open" } else { "random.door_close" };
}

fn trapdoor_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "copper") {
        return if is_open { "minecraft:block.copper_trapdoor.open" } else { "minecraft:block.copper_trapdoor.close" },
               if is_open { "open.copper_trapdoor" } else { "close.copper_trapdoor" };
    }
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_trapdoor.open" } else { "minecraft:block.bamboo_wood_trapdoor.close" },
               if is_open { "open.bamboo_wood_trapdoor" } else { "close.bamboo_wood_trapdoor" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_trapdoor.open" } else { "minecraft:block.cherry_wood_trapdoor.close" },
               if is_open { "open.cherry_wood_trapdoor" } else { "close.cherry_wood_trapdoor" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_trapdoor.open" } else { "minecraft:block.nether_wood_trapdoor.close" },
               if is_open { "open.nether_wood_trapdoor" } else { "close.nether_wood_trapdoor" };
    }
    return if is_open { "minecraft:block.wooden_trapdoor.open" } else { "minecraft:block.wooden_trapdoor.close" },
           if is_open { "open.wooden_trapdoor" } else { "close.wooden_trapdoor" };
}

fn fence_gate_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_fence_gate.open" } else { "minecraft:block.bamboo_wood_fence_gate.close" },
               if is_open { "open.bamboo_wood_fence_gate" } else { "close.bamboo_wood_fence_gate" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_fence_gate.open" } else { "minecraft:block.cherry_wood_fence_gate.close" },
               if is_open { "open.cherry_wood_fence_gate" } else { "close.cherry_wood_fence_gate" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_fence_gate.open" } else { "minecraft:block.nether_wood_fence_gate.close" },
               if is_open { "open.nether_wood_fence_gate" } else { "close.nether_wood_fence_gate" };
    }
    return if is_open { "minecraft:block.fence_gate.open" } else { "minecraft:block.fence_gate.close" },
           if is_open { "open.fence_gate" } else { "close.fence_gate" };
}

// Hand-toggle a door (rejects iron_door; syncs lower & upper halves preserving facing/hinge/powered).
fn interact_door(w: world::World&, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block(w, x, y, z);
    if !is_door_block(cur) || is_iron_door(cur) { return res; }
    let next, ok = redstone::toggle_bool_prop(cur, "open");
    if !ok { return res; }
    world::set_block(w, x, y, z, next);
    let now_open = redstone::get_prop_bool(next, "open");
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;

    var st: u8[>..] = [];
    blocks::append_canonical_state(cur, st);
    let other_y = if redstone::has_sub(st, "half=lower") { y + 1 } else { y - 1 };
    if other_y >= -64 && other_y <= 319 {
        let other = world::get_block(w, x, other_y, z);
        if is_door_block(other) {
            let onext, ook = redstone::set_bool_prop(other, "open", now_open);
            if ook {
                world::set_block(w, x, other_y, z, onext);
                res.has_second_block = true;
                res.second_x = x;
                res.second_y = other_y;
                res.second_z = z;
                res.second_state = onext;
            }
        }
    }
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    let jsnd, bsnd = door_toggle_sounds(bname, now_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

// Hand-toggle a trapdoor (rejects iron_trapdoor).
fn interact_trapdoor(w: world::World&, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block(w, x, y, z);
    if !is_trapdoor_block(cur) || is_iron_trapdoor(cur) { return res; }
    let next, ok = redstone::toggle_bool_prop(cur, "open");
    if !ok { return res; }
    world::set_block(w, x, y, z, next);
    let now_open = redstone::get_prop_bool(next, "open");
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    let jsnd, bsnd = trapdoor_toggle_sounds(bname, now_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

fn opposite_cardinal(dir: const u8[:]) -> const u8[:] {
    if dir == "north" { return "south"; }
    if dir == "south" { return "north"; }
    if dir == "east" { return "west"; }
    if dir == "west" { return "east"; }
    return "";
}

// Hand-toggle a fence gate (vanilla: opening flips facing to open away from player if opposite).
fn interact_fence_gate(w: world::World&, x: i32, y: i32, z: i32, player_facing: const u8[:]) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block(w, x, y, z);
    if !is_fence_gate_block(cur) { return res; }
    let was_open = redstone::get_prop_bool(cur, "open");
    var updated = cur;
    if !was_open && player_facing.len > 0 {
        var st: u8[>..] = [];
        blocks::append_canonical_state(cur, st);
        var cur_facing: u8[>..] = [];
        if redstone::get_prop_value(st, "facing", cur_facing) {
            if cur_facing == opposite_cardinal(player_facing) {
                let fnext, fok = redstone::set_prop_str(updated, "facing", player_facing);
                if fok { updated = fnext; }
            }
        }
    }
    let next, ok = redstone::set_bool_prop(updated, "open", !was_open);
    if !ok { return res; }
    world::set_block(w, x, y, z, next);
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;
    var bname: u8[>..] = [];
    blocks::append_name(cur, bname);
    let jsnd, bsnd = fence_gate_toggle_sounds(bname, !was_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

fn is_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var bname: u8[>..] = [];
    blocks::append_name(id, bname);
    return str_has_suffix(bname, "_bed");
}

// Exact vanilla Java 26.3 Overworld sleep eligibility window:
//   - Thunder: anytime
//   - Rain:    12010..23991
//   - Clear:   12542..23459
fn can_sleep_in_overworld(daytime: i64, phase: weather::Phase) -> bool {
    if phase == weather::Phase.Thunder { return true; }
    let tod = daytime % world::DAY_LENGTH_TICKS;
    if phase == weather::Phase.Rain {
        return tod >= 12010 && tod <= 23991;
    }
    return tod >= 12542 && tod <= 23459;
}

fn find_bed_other_half(cur: u16, x: i32, y: i32, z: i32) -> i32, i32, i32, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(cur, st);
    var dx: i32 = 0;
    var dz: i32 = 0;
    if redstone::has_sub(st, "facing=north") { dz = -1; }
    else if redstone::has_sub(st, "facing=south") { dz = 1; }
    else if redstone::has_sub(st, "facing=west") { dx = -1; }
    else if redstone::has_sub(st, "facing=east") { dx = 1; }
    else { return x, y, z, false; }

    if redstone::has_sub(st, "part=foot") {
        return x + dx, y, z + dz, true;
    }
    if redstone::has_sub(st, "part=head") {
        return x - dx, y, z - dz, true;
    }
    return x, y, z, false;
}

// Vanilla Java 26.3 Bed interaction:
//   - Nether / End: destroys both halves and triggers power-5.0 fiery explosion
//   - Overworld: sets respawn point; starts sleep only at night or during thunderstorm; rejects if occupied
fn interact_bed(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_bed_block(cur) { return res; }

    // Nether & End: intentional game design explosion (power 5.0)
    if dim != world::DIM_OVERWORLD {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        res.handled = true;
        res.block_changed = true;
        res.new_state = blocks::AIR;
        res.trigger_explosion = true;
        res.explosion_power = 5.0;
        let ox, oy, oz, has_other = find_bed_other_half(cur, x, y, z);
        if has_other && is_bed_block(world::get_block_dim(w, dim, ox, oy, oz)) {
            world::set_block_dim(w, dim, ox, oy, oz, blocks::AIR);
            res.has_second_block = true;
            res.second_x = ox;
            res.second_y = oy;
            res.second_z = oz;
            res.second_state = blocks::AIR;
        }
        set_result_sound(res, "minecraft:entity.generic.explode", "random.explode", 4.0, 1.0);
        return res;
    }

    var is_occ = redstone::get_prop_bool(cur, "occupied");
    if !is_occ {
        let ox, oy, oz, has_other = find_bed_other_half(cur, x, y, z);
        if has_other {
            let other = world::get_block_dim(w, dim, ox, oy, oz);
            if is_bed_block(other) && redstone::get_prop_bool(other, "occupied") {
                is_occ = true;
            }
        }
    }
    if is_occ {
        res.handled = true;
        res.is_bed_occupied = true;
        res.chat_message = copy_str64("This bed is occupied");
        return res;
    }

    res.handled = true;
    res.set_respawn = true;
    if can_sleep_in_overworld(w.daytime, w.weather_state.phase) {
        res.start_sleep = true;
        res.chat_message = copy_str64("Respawn point set");
    } else {
        res.start_sleep = false;
        res.chat_message = copy_str64("You can sleep only at night or during thunderstorms");
    }
    return res;
}

// --- Jukebox disc tracking ------------------------------------------------------------------

fn store_jukebox_disc(x: i32, y: i32, z: i32, disc_id: u16) {
    for i in g_jukebox_discs.len {
        if g_jukebox_discs[i].x == x && g_jukebox_discs[i].y == y && g_jukebox_discs[i].z == z {
            g_jukebox_discs[i].disc_id = disc_id;
            return;
        }
    }
    let entry = JukeboxEntry { x: x, y: y, z: z, disc_id: disc_id };
    if g_jukebox_discs.len < 64 {
        g_jukebox_discs.push(entry);
    } else {
        g_jukebox_discs[0] = entry;
    }
}

fn take_jukebox_disc(x: i32, y: i32, z: i32) -> u16 {
    for i in g_jukebox_discs.len {
        if g_jukebox_discs[i].x == x && g_jukebox_discs[i].y == y && g_jukebox_discs[i].z == z {
            let disc = g_jukebox_discs[i].disc_id;
            let last = g_jukebox_discs.len - 1;
            if i != last { g_jukebox_discs[i] = g_jukebox_discs[last]; }
            let _ = g_jukebox_discs.pop();
            return disc;
        }
    }
    return item::id_by_name("minecraft:music_disc_13");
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
    if nid >= 0 { return nid as u16, true; }
    let def = blocks::id_by_name(new_base_name);
    if def != blocks::AIR { return def, true; }
    return cur_id, false;
}

fn is_strippable_wood(bname: const u8[:]) -> bool {
    if str_has_prefix(bname, "minecraft:stripped_") { return false; }
    return str_has_suffix(bname, "_log")
        || str_has_suffix(bname, "_wood")
        || str_has_suffix(bname, "_stem")
        || str_has_suffix(bname, "_hyphae")
        || bname == "minecraft:bamboo_block";
}

fn is_book_item(iname: const u8[:]) -> bool {
    return iname == "minecraft:book"
        || iname == "minecraft:enchanted_book"
        || iname == "minecraft:writable_book"
        || iname == "minecraft:written_book";
}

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

    // 1. Note Block: increment note 0..24, update instrument from block below, play pitched note
    if bname == "minecraft:note_block" {
        let cur_note = redstone::get_prop_int(cur, "note", 0);
        let next_note = (cur_note + 1) % 25;
        let below = world::get_block(w, x, y - 1, z);
        let inst, b_inst = note_block_instrument_for_below(below);
        var updated = cur;
        let s1, ok1 = redstone::set_prop_int(updated, "note", next_note);
        if ok1 { updated = s1; }
        let s2, ok2 = redstone::set_prop_str(updated, "instrument", inst);
        if ok2 { updated = s2; }
        if updated != cur {
            world::set_block(w, x, y, z, updated);
            res.block_changed = true;
            res.new_state = updated;
        }
        var jsnd: u8[>..] = [];
        format(jsnd, "minecraft:block.note_block.", inst);
        set_result_sound(res, jsnd, b_inst, 3.0, note_block_pitch(next_note));
        res.handled = true;
        res.trigger_redstone = true;
        return res;
    }

    // 2. Cake & Candle Cakes
    if bname == "minecraft:cake" {
        let bites = redstone::get_prop_int(cur, "bites", 0);
        // Place candle on uneaten cake
        if bites == 0 && (iname == "minecraft:candle" || str_has_suffix(iname, "_candle")) {
            var cc_name: u8[>..] = [];
            format(cc_name, iname, "_cake[lit=false]");
            let cc_id = blocks::id_by_state_str(cc_name);
            if cc_id >= 0 {
                world::set_block(w, x, y, z, cc_id as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = cc_id as u16;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.cake.add_candle", "use.candle", 1.0, 1.0);
                return res;
            }
        }
        if player_food < 20 || creative {
            var next_st: u16 = blocks::AIR;
            if bites < 6 {
                let nb, ok = redstone::set_prop_int(cur, "bites", bites + 1);
                if ok { next_st = nb; }
            }
            world::set_block(w, x, y, z, next_st);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.add_food = 2;
            res.add_saturation = 0.4;
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:entity.generic.eat", "random.eat", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if str_has_suffix(bname, "candle_cake") {
        let lit = redstone::get_prop_bool(cur, "lit");
        if !lit && is_igniter {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.flintandsteel.use", "fire.ignite", 1.0, 1.0);
                return res;
            }
        }
        if lit && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.candle.extinguish", "extinguish.candle", 1.0, 1.0);
                return res;
            }
        }
        if player_food < 20 || creative {
            let cake1 = blocks::id_by_state_str("minecraft:cake[bites=1]");
            let next_st = if cake1 >= 0 { cake1 as u16 } else { blocks::AIR };
            world::set_block(w, x, y, z, next_st);
            // Return the candle item (strip trailing "_cake")
            var cname: u8[>..] = [];
            if bname.len > 5 { cname.append(bname[..bname.len - 5]); }
            let cid = item::id_by_name(cname);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.add_food = 2;
            res.add_saturation = 0.4;
            if cid != item::ITEM_AIR {
                res.give_item_id = cid;
                res.give_item_count = 1;
            }
            set_result_sound(res, "minecraft:entity.generic.eat", "random.eat", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 3. Composter (levels 0..8, bonemeal pop at 8)
    if bname == "minecraft:composter" {
        let lvl = redstone::get_prop_int(cur, "level", 0);
        if lvl == 8 {
            let next, ok = redstone::set_prop_int(cur, "level", 0);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:bone_meal");
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.composter.empty", "block.composter.empty", 1.0, 1.0);
                return res;
            }
        } else if lvl == 7 {
            let next, ok = redstone::set_prop_int(cur, "level", 8);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.composter.ready", "block.composter.ready", 1.0, 1.0);
                return res;
            }
        } else if lvl < 7 && is_compostable_item(iname) {
            let next_lvl = if lvl + 1 >= 7 { 8 } else { lvl + 1 };
            let next, ok = redstone::set_prop_int(cur, "level", next_lvl);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                if next_lvl == 8 {
                    set_result_sound(res, "minecraft:block.composter.ready", "block.composter.ready", 1.0, 1.0);
                } else {
                    set_result_sound(res, "minecraft:block.composter.fill_success", "block.composter.fill_success", 1.0, 1.0);
                }
                return res;
            }
        }
        return res;
    }

    // 4. Cauldrons (empty, water, lava, powder snow; levels 0..3)
    if bname == "minecraft:cauldron"
        || bname == "minecraft:water_cauldron"
        || bname == "minecraft:lava_cauldron"
        || bname == "minecraft:powder_snow_cauldron" {
        // Bucket fill/replace works on any cauldron variant in vanilla Java 26.3
        if iname == "minecraft:water_bucket" {
            let ns = blocks::id_by_state_str("minecraft:water_cauldron[level=3]");
            if ns >= 0 {
                world::set_block(w, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        } else if iname == "minecraft:lava_bucket" {
            let ns = blocks::id_by_name("minecraft:lava_cauldron");
            if ns != blocks::AIR {
                world::set_block(w, x, y, z, ns);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty_lava", "bucket.empty_lava", 1.0, 1.0);
                return res;
            }
        } else if iname == "minecraft:powder_snow_bucket" {
            let ns = blocks::id_by_state_str("minecraft:powder_snow_cauldron[level=3]");
            if ns >= 0 {
                world::set_block(w, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:bucket");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bucket.empty_powder_snow", "bucket.empty_powder_snow", 1.0, 1.0);
                return res;
            }
        }
    }
    if bname == "minecraft:cauldron" {
        if iname == "minecraft:potion" {
            let ns = blocks::id_by_state_str("minecraft:water_cauldron[level=1]");
            if ns >= 0 {
                world::set_block(w, x, y, z, ns as u16);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns as u16;
                res.replace_held_id = item::id_by_name("minecraft:glass_bottle");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bottle.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }
    if bname == "minecraft:water_cauldron" {
        let lvl = redstone::get_prop_int(cur, "level", 1);
        if iname == "minecraft:bucket" && lvl == 3 {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block(w, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:water_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill", "bucket.fill_water", 1.0, 1.0);
            return res;
        } else if iname == "minecraft:glass_bottle" && lvl >= 1 {
            var next_st: u16 = blocks::id_by_name("minecraft:cauldron");
            if lvl > 1 {
                let ns, ok = redstone::set_prop_int(cur, "level", lvl - 1);
                if ok { next_st = ns; }
            }
            world::set_block(w, x, y, z, next_st);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next_st;
            res.replace_held_id = item::id_by_name("minecraft:potion");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bottle.fill", "bucket.fill_water", 1.0, 1.0);
            return res;
        } else if iname == "minecraft:potion" && lvl < 3 {
            let ns, ok = redstone::set_prop_int(cur, "level", lvl + 1);
            if ok {
                world::set_block(w, x, y, z, ns);
                res.handled = true;
                res.block_changed = true;
                res.new_state = ns;
                res.replace_held_id = item::id_by_name("minecraft:glass_bottle");
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.bottle.empty", "bucket.empty_water", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }
    if bname == "minecraft:lava_cauldron" {
        if iname == "minecraft:bucket" {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block(w, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:lava_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill_lava", "bucket.fill_lava", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if bname == "minecraft:powder_snow_cauldron" {
        let lvl = redstone::get_prop_int(cur, "level", 1);
        if iname == "minecraft:bucket" && lvl == 3 {
            let empty_c = blocks::id_by_name("minecraft:cauldron");
            world::set_block(w, x, y, z, empty_c);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_c;
            res.replace_held_id = item::id_by_name("minecraft:powder_snow_bucket");
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:item.bucket.fill_powder_snow", "bucket.fill_powder_snow", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 5. Campfire & Soul Campfire
    if bname == "minecraft:campfire" || bname == "minecraft:soul_campfire" {
        let lit = redstone::get_prop_bool(cur, "lit");
        let wl = redstone::get_prop_bool(cur, "waterlogged");
        if lit && (is_shovel || iname == "minecraft:water_bucket") {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.fire.extinguish", "random.fizz", 0.5, 2.0);
                return res;
            }
        } else if !lit && !wl && is_igniter {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.flintandsteel.use", "fire.ignite", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 6. Candles (light, extinguish, stack 1..4)
    if bname == "minecraft:candle" || str_has_suffix(bname, "_candle") {
        let lit = redstone::get_prop_bool(cur, "lit");
        let wl = redstone::get_prop_bool(cur, "waterlogged");
        if !lit && !wl && is_igniter {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.flintandsteel.use", "fire.ignite", 1.0, 1.0);
                return res;
            }
        } else if lit && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "lit", false);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:block.candle.extinguish", "extinguish.candle", 1.0, 1.0);
                return res;
            }
        } else if iname == bname {
            let cnt = redstone::get_prop_int(cur, "candles", 1);
            if cnt < 4 {
                let next, ok = redstone::set_prop_int(cur, "candles", cnt + 1);
                if ok {
                    world::set_block(w, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.consume_held = true;
                    set_result_sound(res, "minecraft:block.candle.place", "use.candle", 1.0, 1.0);
                    return res;
                }
            }
        }
        return res;
    }

    // 7. Respawn Anchor
    if bname == "minecraft:respawn_anchor" {
        let ch = redstone::get_prop_int(cur, "charges", 0);
        if iname == "minecraft:glowstone" && ch < 4 {
            let next, ok = redstone::set_prop_int(cur, "charges", ch + 1);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.respawn_anchor.charge", "respawn_anchor.charge", 1.0, 1.0);
                return res;
            }
        } else if ch > 0 {
            res.handled = true;
            res.set_respawn = true;
            res.chat_message = copy_str64("Respawn point set");
            set_result_sound(res, "minecraft:block.respawn_anchor.set_spawn", "respawn_anchor.set_spawn", 1.0, 1.0);
            return res;
        }
        return res;
    }

    // 8. Bell
    if bname == "minecraft:bell" {
        res.handled = true;
        set_result_sound(res, "minecraft:block.bell.use", "block.bell.hit", 2.0, 1.0);
        return res;
    }

    // 9. Jukebox
    if bname == "minecraft:jukebox" {
        let has_rec = redstone::get_prop_bool(cur, "has_record");
        if !has_rec && str_has_prefix(iname, "minecraft:music_disc_") {
            let next, ok = redstone::set_bool_prop(cur, "has_record", true);
            if ok {
                world::set_block(w, x, y, z, next);
                store_jukebox_disc(x, y, z, held_item);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.note_block.harp", "note.harp", 1.0, 1.0);
                return res;
            }
        } else if has_rec {
            let next, ok = redstone::set_bool_prop(cur, "has_record", false);
            if ok {
                world::set_block(w, x, y, z, next);
                let disc = take_jukebox_disc(x, y, z);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = disc;
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.lever.click", "random.click", 0.5, 0.8);
                return res;
            }
        }
        return res;
    }

    // 10. Dragon Egg teleport
    if cur == blocks::DRAGON_EGG || bname == "minecraft:dragon_egg" {
        for attempt in 64 {
            let h1 = ((w.age as! u64) * 6364136223846793005 + (attempt as u64) * 1442695040888963407 + ((x ^ z) as! u64)) ^ (y as! u64);
            let dx = ((h1 % 31) as i32) - 15;
            let dy = (((h1 >> 8) % 15) as i32) - 7;
            let dz = (((h1 >> 16) % 31) as i32) - 15;
            if dx == 0 && dy == 0 && dz == 0 { continue; }
            let tx = x + dx;
            let ty = y + dy;
            let tz = z + dz;
            if ty < -64 || ty > 319 { continue; }
            if blocks::is_air_like(world::get_block(w, tx, ty, tz)) {
                world::set_block(w, x, y, z, blocks::AIR);
                world::set_block(w, tx, ty, tz, blocks::DRAGON_EGG);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::AIR;
                res.has_second_block = true;
                res.second_x = tx;
                res.second_y = ty;
                res.second_z = tz;
                res.second_state = blocks::DRAGON_EGG;
                set_result_sound(res, "minecraft:entity.enderman.teleport", "mob.endermen.portal", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 11. Sweet Berry Bush harvest
    if bname == "minecraft:sweet_berry_bush" {
        let age = redstone::get_prop_int(cur, "age", 0);
        if age >= 2 {
            let next, ok = redstone::set_prop_int(cur, "age", 1);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:sweet_berries");
                res.give_item_count = if age == 3 { 3 } else { 2 };
                set_result_sound(res, "minecraft:block.sweet_berry_bush.pick_berries", "block.sweet_berry_bush.pick", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 12. Cave Vines (glow berries) harvest
    if bname == "minecraft:cave_vines" || bname == "minecraft:cave_vines_plant" {
        if redstone::get_prop_bool(cur, "berries") {
            let next, ok = redstone::set_bool_prop(cur, "berries", false);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = item::id_by_name("minecraft:glow_berries");
                res.give_item_count = 1;
                set_result_sound(res, "minecraft:block.cave_vines.pick_berries", "pick_berries.cave_vines", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 13. Beehive & Bee Nest honey harvest (with vanilla 5-block lit campfire smoke check)
    if bname == "minecraft:beehive" || bname == "minecraft:bee_nest" {
        let hlvl = redstone::get_prop_int(cur, "honey_level", 0);
        if hlvl == 5 {
            var has_campfire = false;
            var dy: i32 = 1;
            while dy <= 5 {
                let cy = y - dy;
                if cy < -64 { break; }
                let cb = world::get_block(w, x, cy, z);
                var cname: u8[>..] = [];
                blocks::append_name(cb, cname);
                if (cname == "minecraft:campfire" || cname == "minecraft:soul_campfire") && redstone::get_prop_bool(cb, "lit") {
                    has_campfire = true;
                    break;
                }
                if blocks::is_solid(cb) && cname != "minecraft:hay_block" && !str_has_suffix(cname, "_carpet") {
                    break;
                }
                dy++;
            }
            if iname == "minecraft:shears" {
                let next, ok = redstone::set_prop_int(cur, "honey_level", 0);
                if ok {
                    world::set_block(w, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.give_item_id = item::id_by_name("minecraft:honeycomb");
                    res.give_item_count = 3;
                    res.anger_bees = !has_campfire && !creative;
                    res.safely_harvested_honey = has_campfire;
                    set_result_sound(res, "minecraft:block.beehive.shear", "block.beehive.shear", 1.0, 1.0);
                    return res;
                }
            } else if iname == "minecraft:glass_bottle" {
                let next, ok = redstone::set_prop_int(cur, "honey_level", 0);
                if ok {
                    world::set_block(w, x, y, z, next);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = next;
                    res.replace_held_id = item::id_by_name("minecraft:honey_bottle");
                    res.anger_bees = !has_campfire && !creative;
                    res.safely_harvested_honey = has_campfire;
                    set_result_sound(res, "minecraft:item.bottle.fill", "bucket.fill_water", 1.0, 1.0);
                    return res;
                }
            }
        }
        return res;
    }

    // 14. End Portal Frame eye insertion
    if bname == "minecraft:end_portal_frame" {
        if !redstone::get_prop_bool(cur, "eye") && iname == "minecraft:ender_eye" {
            let next, ok = redstone::set_bool_prop(cur, "eye", true);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                set_result_sound(res, "minecraft:block.end_portal_frame.fill", "block.end_portal_frame.fill", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 15. Flower Pot & Potted Plants
    if bname == "minecraft:flower_pot" && iname.len > 10 && str_has_prefix(iname, "minecraft:") {
        var potted_name: u8[>..] = [];
        format(potted_name, "minecraft:potted_", iname[10..]);
        let pid = blocks::id_by_name(potted_name);
        if pid != blocks::AIR {
            world::set_block(w, x, y, z, pid);
            res.handled = true;
            res.block_changed = true;
            res.new_state = pid;
            res.consume_held = true;
            set_result_sound(res, "minecraft:block.grass.place", "dig.grass", 1.0, 1.0);
            return res;
        }
        return res;
    }
    if str_has_prefix(bname, "minecraft:potted_") && bname.len > 17 {
        let empty_pot = blocks::id_by_name("minecraft:flower_pot");
        if empty_pot != blocks::AIR {
            var plant_item: u8[>..] = [];
            format(plant_item, "minecraft:", bname[17..]);
            let iid = item::id_by_name(plant_item);
            world::set_block(w, x, y, z, empty_pot);
            res.handled = true;
            res.block_changed = true;
            res.new_state = empty_pot;
            if iid != item::ITEM_AIR {
                res.give_item_id = iid;
                res.give_item_count = 1;
            }
            set_result_sound(res, "minecraft:block.grass.break", "dig.grass", 1.0, 1.0);
            return res;
        }
    }

    // 16. Lectern (place / take exact book item)
    if bname == "minecraft:lectern" {
        let has_book = redstone::get_prop_bool(cur, "has_book");
        if !has_book && (iname == "minecraft:writable_book" || iname == "minecraft:written_book") {
            let next, ok = redstone::set_bool_prop(cur, "has_book", true);
            if ok {
                world::set_block(w, x, y, z, next);
                store_lectern_book(x, y, z, held_item);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.book.put", "item.book.put", 1.0, 1.0);
                return res;
            }
        } else if has_book && held_item == item::ITEM_AIR {
            let next, ok = redstone::set_bool_prop(cur, "has_book", false);
            if ok {
                world::set_block(w, x, y, z, next);
                let book_id = take_lectern_book(x, y, z);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.give_item_id = book_id;
                res.give_item_count = 1;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:item.book.page_turn", "item.book.page_turn", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }

    // 16b. Beds (Overworld default; callers in Nether/End should call interact_bed with dim)
    if str_has_suffix(bname, "_bed") {
        return interact_bed(w, world::DIM_OVERWORLD, x, y, z);
    }

    // 17. Chiseled Bookshelf (insert / pickup books in slots 0..5)
    if bname == "minecraft:chiseled_bookshelf" {
        if is_book_item(iname) {
            for si in 6 {
                var key: u8[>..] = [];
                format(key, "slot_", si, "_occupied");
                if !redstone::get_prop_bool(cur, key) {
                    let next, ok = redstone::set_bool_prop(cur, key, true);
                    if ok {
                        world::set_block(w, x, y, z, next);
                        res.handled = true;
                        res.block_changed = true;
                        res.new_state = next;
                        res.consume_held = true;
                        res.trigger_redstone = true;
                        set_result_sound(res, "minecraft:block.chiseled_bookshelf.insert", "insert.chiseled_bookshelf", 1.0, 1.0);
                        return res;
                    }
                }
            }
        } else if held_item == item::ITEM_AIR {
            var si: i32 = 5;
            while si >= 0 {
                var key: u8[>..] = [];
                format(key, "slot_", si, "_occupied");
                if redstone::get_prop_bool(cur, key) {
                    let next, ok = redstone::set_bool_prop(cur, key, false);
                    if ok {
                        world::set_block(w, x, y, z, next);
                        res.handled = true;
                        res.block_changed = true;
                        res.new_state = next;
                        res.give_item_id = item::id_by_name("minecraft:book");
                        res.give_item_count = 1;
                        res.trigger_redstone = true;
                        set_result_sound(res, "minecraft:block.chiseled_bookshelf.pickup", "pickup.chiseled_bookshelf", 1.0, 1.0);
                        return res;
                    }
                }
                si--;
            }
        }
        return res;
    }

    // 18. Redstone Ore glow activation
    if bname == "minecraft:redstone_ore" || bname == "minecraft:deepslate_redstone_ore" {
        if !redstone::get_prop_bool(cur, "lit") {
            let next, ok = redstone::set_bool_prop(cur, "lit", true);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                return res;
            }
        }
        return res;
    }

    // 19. Tool-on-Block Functional Interactions (Hoe till, Shovel path, Axe strip/de-wax, Honeycomb wax)
    if held_item != item::ITEM_AIR && item::is_hoe(held_item) {
        let above = world::get_block(w, x, y + 1, z);
        if blocks::is_air_like(above) || blocks::is_replaceable(above) {
            if bname == "minecraft:dirt" || bname == "minecraft:grass_block" || bname == "minecraft:dirt_path" {
                world::set_block(w, x, y, z, blocks::FARMLAND);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::FARMLAND;
                set_result_sound(res, "minecraft:item.hoe.till", "use.gravel", 1.0, 1.0);
                return res;
            } else if bname == "minecraft:coarse_dirt" {
                world::set_block(w, x, y, z, blocks::DIRT);
                res.handled = true;
                res.block_changed = true;
                res.new_state = blocks::DIRT;
                set_result_sound(res, "minecraft:item.hoe.till", "use.gravel", 1.0, 1.0);
                return res;
            }
        }
    }
    if is_shovel {
        let above = world::get_block(w, x, y + 1, z);
        if (blocks::is_air_like(above) || blocks::is_replaceable(above))
            && (bname == "minecraft:grass_block"
                || bname == "minecraft:dirt"
                || bname == "minecraft:coarse_dirt"
                || bname == "minecraft:podzol"
                || bname == "minecraft:mycelium"
                || bname == "minecraft:rooted_dirt") {
                let path_id = blocks::id_by_name("minecraft:dirt_path");
                if path_id != blocks::AIR {
                    world::set_block(w, x, y, z, path_id);
                    res.handled = true;
                    res.block_changed = true;
                    res.new_state = path_id;
                    set_result_sound(res, "minecraft:item.shovel.flatten", "use.grass", 1.0, 1.0);
                    return res;
                }
            }
    }
    if is_axe {
        if is_strippable_wood(bname) && bname.len > 10 {
            var stripped: u8[>..] = [];
            format(stripped, "minecraft:stripped_", bname[10..]);
            let next, ok = swap_block_base_name(cur, stripped);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.axe.strip", "use.wood", 1.0, 1.0);
                return res;
            }
        } else if str_has_prefix(bname, "minecraft:waxed_") && bname.len > 16 {
            var unwaxed: u8[>..] = [];
            format(unwaxed, "minecraft:", bname[16..]);
            let next, ok = swap_block_base_name(cur, unwaxed);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                set_result_sound(res, "minecraft:item.axe.wax_off", "copper.wax.off", 1.0, 1.0);
                return res;
            }
        }
    }
    if iname == "minecraft:honeycomb" && !str_has_prefix(bname, "minecraft:waxed_") && bname.len > 10 {
        if redstone::has_sub(bname, "copper") {
            var waxed: u8[>..] = [];
            format(waxed, "minecraft:waxed_", bname[10..]);
            let next, ok = swap_block_base_name(cur, waxed);
            if ok {
                world::set_block(w, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                set_result_sound(res, "minecraft:item.honeycomb.wax_on", "copper.wax.on", 1.0, 1.0);
                return res;
            }
        }
    }

    return res;
}
