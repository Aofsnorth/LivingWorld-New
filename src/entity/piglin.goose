// Vanilla 26.3 Piglin mechanics: weighted gold-ingot bartering loot table (total weight 469, 19 entries incl. dried_ghast),
// gold armor neutrality checks, and aggro on breaking gold blocks or opening containers.
namespace piglin;

import std;
import gameplay.item;

const BARTER_TOTAL_WEIGHT: i32 = 469;
const BARTER_ENTRY_COUNT:  i32 = 19;
const ADMIRE_TICKS:        i32 = 120; // 6 seconds
const AGGRO_TICKS:         i32 = 600; // 30 seconds
const GUARD_RADIUS_SQ:     f64 = 256.0; // 16 blocks

struct BarterResult {
    item_id:                 u16      = 0,
    count:                   u8       = 0,
    item_name:               u8[..40] = "",
    is_fire_resistance:      bool     = false,
    is_soul_speed_enchanted: bool     = false,
}

struct PiglinState {
    id:            i64  = 0,
    x:             f64  = 0.0,
    y:             f64  = 64.0,
    z:             f64  = 0.0,
    is_baby:       bool = false,
    admiring_gold: bool = false,
    admire_ticks:  i32  = 0,
    anger_ticks:   i32  = 0,
    anger_target:  i64  = 0,
    barters_done:  i32  = 0,
}

fn resolve_item(bare_name: const u8[:]) -> u16 {
    let id = item::id_by_name(bare_name);
    if id != item::ITEM_AIR {
        return id;
    }
    var full: u8[..64] = "minecraft:";
    for c in bare_name {
        if full.len < 64 {
            full.push(c);
        }
    }
    return item::id_by_name(full);
}

fn copy_name40(dst: u8[..40]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 40 { src.len } else { 40 };
    for i in n {
        dst.push(src[i]);
    }
}

fn ends_with(s: const u8[:], suf: const u8[:]) -> bool {
    if suf.len > s.len { return false; }
    let off = s.len - suf.len;
    for i in suf.len {
        if s[off + i] != suf[i] { return false; }
    }
    return true;
}

fn make_piglin(id: i64, x: f64, y: f64, z: f64, is_baby: bool) -> PiglinState {
    return PiglinState {
        id:      id,
        x:       x,
        y:       y,
        z:       z,
        is_baby: is_baby,
    };
}

fn is_gold_armor_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    if item_id == resolve_item("golden_helmet") { return true; }
    if item_id == resolve_item("golden_chestplate") { return true; }
    if item_id == resolve_item("golden_leggings") { return true; }
    if item_id == resolve_item("golden_boots") { return true; }
    return false;
}

fn is_wearing_gold_armor(helmet: u16, chest: u16, legs: u16, boots: u16) -> bool {
    return is_gold_armor_item(helmet)
        || is_gold_armor_item(chest)
        || is_gold_armor_item(legs)
        || is_gold_armor_item(boots);
}

fn is_guarded_gold_block(block_name: const u8[:]) -> bool {
    if block_name == "gold_block" || block_name == "minecraft:gold_block" { return true; }
    if block_name == "raw_gold_block" || block_name == "minecraft:raw_gold_block" { return true; }
    if block_name == "gold_ore" || block_name == "minecraft:gold_ore" { return true; }
    if block_name == "deepslate_gold_ore" || block_name == "minecraft:deepslate_gold_ore" { return true; }
    if block_name == "nether_gold_ore" || block_name == "minecraft:nether_gold_ore" { return true; }
    if block_name == "gilded_blackstone" || block_name == "minecraft:gilded_blackstone" { return true; }
    return false;
}

fn is_guarded_container(block_name: const u8[:]) -> bool {
    if block_name == "chest" || block_name == "minecraft:chest" { return true; }
    if block_name == "trapped_chest" || block_name == "minecraft:trapped_chest" { return true; }
    if block_name == "ender_chest" || block_name == "minecraft:ender_chest" { return true; }
    if block_name == "barrel" || block_name == "minecraft:barrel" { return true; }
    if block_name == "shulker_box" || block_name == "minecraft:shulker_box" { return true; }
    if ends_with(block_name, "_shulker_box") { return true; }
    // Java 26.3 #minecraft:guarded_by_piglins includes #minecraft:copper_chests (8 variants).
    if block_name == "copper_chest" || block_name == "minecraft:copper_chest" { return true; }
    if ends_with(block_name, "_copper_chest") { return true; }
    return false;
}

fn is_hostile_to_player(p: PiglinState&, player_id: i64, wearing_gold: bool) -> bool {
    if p.is_baby { return false; }
    if p.anger_ticks > 0 && p.anger_target > 0 && p.anger_target == player_id {
        return true;
    }
    return !wearing_gold;
}

fn anger_at(p: PiglinState&, player_id: i64) {
    if p.is_baby || player_id <= 0 { return; }
    p.anger_target = player_id;
    p.anger_ticks = AGGRO_TICKS;
}

fn within_guard_range(p: PiglinState&, bx: f64, by: f64, bz: f64) -> bool {
    let dx = p.x - bx;
    let dy = p.y - by;
    let dz = p.z - bz;
    return dx * dx + dy * dy + dz * dz <= GUARD_RADIUS_SQ;
}

fn on_player_break_block(p: PiglinState&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:]) -> bool {
    if p.is_baby || player_id <= 0 || (!is_guarded_gold_block(block_name) && !is_guarded_container(block_name)) {
        return false;
    }
    if !within_guard_range(p, bx, by, bz) {
        return false;
    }
    anger_at(p, player_id);
    return true;
}

fn on_player_open_container(p: PiglinState&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:]) -> bool {
    if p.is_baby || player_id <= 0 || !is_guarded_container(block_name) {
        return false;
    }
    if !within_guard_range(p, bx, by, bz) {
        return false;
    }
    anger_at(p, player_id);
    return true;
}

fn on_player_attack(p: PiglinState&, player_id: i64) {
    p.admiring_gold = false;
    p.admire_ticks = 0;
    anger_at(p, player_id);
}

fn roll_range(r: rng&, lo: i32, hi: i32) -> u8 {
    let min_v = if lo < 0 { 0 } else if lo > 255 { 255 } else { lo };
    let max_v = if hi < min_v { min_v } else if hi > 255 { 255 } else { hi };
    if max_v <= min_v { return min_v as u8; }
    return (min_v + (r.rand_int(max_v - min_v + 1) as i32)) as u8;
}

fn make_barter(name: const u8[:], count: u8, fire_res: bool, soul_speed: bool) -> BarterResult {
    var res = BarterResult {
        item_id:                 resolve_item(name),
        count:                   count,
        is_fire_resistance:      fire_res,
        is_soul_speed_enchanted: soul_speed,
    };
    copy_name40(res.item_name, name);
    return res;
}

// Deterministic vanilla 26.3 Piglin bartering table (total weight = 469, 19 entries).
// Verified against official Java 26.3 server-26.3.jar data/minecraft/loot_table/gameplay/piglin_bartering.json.
fn roll_barter_loot(r: rng&) -> BarterResult {
    let w = r.rand_int(BARTER_TOTAL_WEIGHT) as i32;
    if w < 5 { return make_barter("enchanted_book", 1, false, true); }
    if w < 13 { return make_barter("iron_boots", 1, false, true); }
    if w < 21 { return make_barter("potion", 1, true, false); }
    if w < 29 { return make_barter("splash_potion", 1, true, false); }
    if w < 39 { return make_barter("potion", 1, false, false); }
    if w < 49 { return make_barter("iron_nugget", roll_range(r, 10, 36), false, false); }
    if w < 59 { return make_barter("ender_pearl", roll_range(r, 2, 4), false, false); }
    if w < 69 { return make_barter("dried_ghast", 1, false, false); }
    if w < 89 { return make_barter("string", roll_range(r, 3, 9), false, false); }
    if w < 109 { return make_barter("quartz", roll_range(r, 5, 12), false, false); }
    if w < 149 { return make_barter("obsidian", 1, false, false); }
    if w < 189 { return make_barter("crying_obsidian", roll_range(r, 1, 3), false, false); }
    if w < 229 { return make_barter("fire_charge", 1, false, false); }
    if w < 269 { return make_barter("leather", roll_range(r, 2, 4), false, false); }
    if w < 309 { return make_barter("soul_sand", roll_range(r, 2, 8), false, false); }
    if w < 349 { return make_barter("nether_brick", roll_range(r, 2, 8), false, false); }
    if w < 389 { return make_barter("spectral_arrow", roll_range(r, 6, 12), false, false); }
    if w < 429 { return make_barter("gravel", roll_range(r, 8, 16), false, false); }
    return make_barter("blackstone", roll_range(r, 8, 16), false, false);
}

fn give_gold_ingot(p: PiglinState&, item_id: u16) -> bool {
    if p.is_baby || p.admiring_gold || item_id == item::ITEM_AIR {
        return false;
    }
    if item_id != item::ITEM_GOLD_INGOT && item_id != resolve_item("gold_ingot") {
        return false;
    }
    p.admiring_gold = true;
    p.admire_ticks = ADMIRE_TICKS;
    return true;
}

fn tick_piglin(p: PiglinState&, r: rng&) -> BarterResult, bool {
    if p.anger_ticks > 0 {
        p.anger_ticks--;
        if p.anger_ticks == 0 {
            p.anger_target = 0;
        }
    } else if p.anger_ticks < 0 {
        p.anger_ticks = 0;
        p.anger_target = 0;
    }
    if p.admiring_gold {
        if p.is_baby {
            p.admiring_gold = false;
            p.admire_ticks = 0;
            return BarterResult {}, false;
        }
        if p.admire_ticks > 0 {
            p.admire_ticks--;
        }
        if p.admire_ticks <= 0 {
            p.admiring_gold = false;
            p.admire_ticks = 0;
            if p.barters_done < 2147483647 {
                p.barters_done++;
            }
            return roll_barter_loot(r), true;
        }
    }
    return BarterResult {}, false;
}

// --- MB7: Piglin Brute, Zombification, Soul Fire Fear, Hoglin/Zoglin, Ghast, Blaze ---

const ZOMBIFY_TICKS:         i32 = 300; // 15 seconds in Overworld/End
const PIGLIN_BRUTE_MAX_HP:   f32 = 50.0;
const GHAST_SIGHT_RANGE:     f64 = 100.0;
const GHAST_CHARGE_TICKS:    i32 = 20;
const BLAZE_VOLLEY_SHOTS:    i32 = 3;
const BLAZE_VOLLEY_INTERVAL: i32 = 6;
const BLAZE_CHARGE_TICKS:    i32 = 60;
const BLAZE_COOLDOWN_TICKS:  i32 = 100;
const BLAZE_SNOWBALL_DAMAGE: f32 = 3.0;

struct PiglinBruteState {
    id:             i64  = 0,
    health:         f32  = PIGLIN_BRUTE_MAX_HP,
    zombify_ticks:  i32  = 0,
    immune_zombify: bool = false,
}

// Piglin Brute ALWAYS ignores gold armor and is hostile to players.
fn is_brute_hostile_to_player(wearing_gold: bool) -> bool {
    let _ = wearing_gold;
    return true;
}

fn is_soul_fire_repellent(block_name: const u8[:]) -> bool {
    return block_name == "soul_fire" || block_name == "minecraft:soul_fire"
        || block_name == "soul_torch" || block_name == "minecraft:soul_torch"
        || block_name == "soul_wall_torch" || block_name == "minecraft:soul_wall_torch"
        || block_name == "soul_lantern" || block_name == "minecraft:soul_lantern"
        || block_name == "soul_campfire" || block_name == "minecraft:soul_campfire";
}

fn is_hoglin_repellent(block_name: const u8[:]) -> bool {
    return block_name == "warped_fungus" || block_name == "minecraft:warped_fungus"
        || block_name == "potted_warped_fungus" || block_name == "minecraft:potted_warped_fungus"
        || block_name == "nether_portal" || block_name == "minecraft:nether_portal"
        || block_name == "respawn_anchor" || block_name == "minecraft:respawn_anchor";
}

// Vanilla 300-tick Overworld/End zombification for Piglin, Piglin Brute, and Hoglin.
// Returns true on the tick it converts to Zombified Piglin / Zoglin.
fn tick_nether_zombification(zombify_ticks: i32&, in_nether: bool, immune: bool) -> bool {
    if in_nether || immune {
        zombify_ticks = 0;
        return false;
    }
    if zombify_ticks < 0 { zombify_ticks = 0; }
    if zombify_ticks >= ZOMBIFY_TICKS - 1 {
        zombify_ticks = 0;
        return true;
    }
    zombify_ticks++;
    return false;
}
