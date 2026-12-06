// MB5+MB6: Passive mobs, shearing, milking, taming & specialty mob mechanics
// (Wolf 26.3 40HP/armor, Cat, Parrot, Horse/Donkey/Mule, Llama, Fox, Axolotl,
// Allay, Frog, Armadillo, Sniffer, Camel).
namespace mob;

import std;
import math;

// --- Shearing & Milking ---
fn shear_sheep(sheared: bool&, r: rng&) -> i32 {
    if sheared { return 0; }
    sheared = true;
    return 1 + (r.rand_int(3) as i32); // 1..3 wool blocks
}

fn regrow_sheep_wool(sheared: bool&) -> bool {
    if !sheared { return false; }
    sheared = false;
    return true;
}

fn can_milk_species(species_id: u8, is_baby: bool) -> bool {
    if is_baby { return false; }
    return species_id == MOB_COW; // Goat milk supported via species extension
}

// --- Wolf (Java 1.20.5+ / 26.3: 40 HP when tamed, 64-durability wolf armor) ---
const WOLF_WILD_HP:          f32 = 8.0;
const WOLF_TAMED_HP:         f32 = 40.0;
const WOLF_ARMOR_MAX_DUR:    i32 = 64;
const WOLF_ARMOR_REPAIR_AMT: i32 = 8; // Armadillo scute restores 8 durability (12.5%)

struct TamedWolf {
    tamed:            bool = false,
    owner_id:         i64  = 0,
    sitting:          bool = false,
    health:           f32  = WOLF_WILD_HP,
    max_health:       f32  = WOLF_WILD_HP,
    armor_durability: i32  = 0,
    variant:          u8   = 0, // 0..8 (9 biome variants)
}

// Vanilla 1/3 chance per bone to tame a wolf; upgrades max HP to 40.0 on tame.
fn try_tame_wolf(w: TamedWolf&, player_id: i64, r: rng&) -> bool {
    if w.tamed || player_id <= 0 { return false; }
    if r.rand_int(3) == 0 {
        w.tamed = true;
        w.owner_id = player_id;
        w.max_health = WOLF_TAMED_HP;
        w.health = WOLF_TAMED_HP;
        w.sitting = true;
        return true;
    }
    return false;
}

// Vanilla 26.3 Wolf Armor absorbs 100% of non-bypassing damage until broken.
// Returns HP damage passed through to the wolf.
fn damage_tamed_wolf(w: TamedWolf&, amount: f32, bypasses_armor: bool) -> f32 {
    if !is_finite(amount) || amount <= 0.0 { return 0.0; }
    if !bypasses_armor && w.armor_durability > 0 {
        if amount >= 2147483520.0 || amount >= w.armor_durability {
            w.armor_durability = 0;
            return 0.0;
        }
        let dur_loss = amount as i32;
        let loss = if dur_loss < 1 { 1 } else { dur_loss };
        w.armor_durability -= loss;
        if w.armor_durability < 0 { w.armor_durability = 0; }
        return 0.0;
    }
    if !is_finite(w.health) || w.health <= 0.0 {
        w.health = 0.0;
        return 0.0;
    }
    let applied = if amount > w.health { w.health } else { amount };
    w.health -= applied;
    return applied;
}

// Vanilla 26.3 Wolf Armor repair with Armadillo Scute (+8 durability up to 64).
fn repair_wolf_armor(w: TamedWolf&, item_name: const u8[:]) -> bool {
    if !w.tamed || w.armor_durability <= 0 || w.armor_durability >= WOLF_ARMOR_MAX_DUR {
        return false;
    }
    if item_name != "minecraft:armadillo_scute" && item_name != "armadillo_scute" {
        return false;
    }
    w.armor_durability += WOLF_ARMOR_REPAIR_AMT;
    if w.armor_durability > WOLF_ARMOR_MAX_DUR {
        w.armor_durability = WOLF_ARMOR_MAX_DUR;
    }
    return true;
}

// --- Horse / Donkey / Mule Temper & Taming ---
struct HorseTameState {
    tamed:     bool = false,
    owner_id:  i64  = 0,
    temper:    i32  = 0, // 0..100
    saddled:   bool = false,
    has_chest: bool = false,
}

fn try_tame_horse_mount(h: HorseTameState&, player_id: i64, r: rng&) -> bool {
    if h.tamed || player_id <= 0 { return false; }
    if (r.rand_int(100) as i32) < h.temper {
        h.tamed = true;
        h.owner_id = player_id;
        return true;
    }
    h.temper += 5;
    if h.temper > 100 { h.temper = 100; }
    return false;
}

// --- Specialty Passive Mobs (Axolotl, Allay, Frog, Armadillo, Sniffer, Camel) ---
const AXOLOTL_PLAY_DEAD_TICKS:  i32 = 200; // 10s Regeneration I
const ALLAY_DELIVERY_COOLDOWN:  i32 = 48;
const ALLAY_DUPLICATE_COOLDOWN: i32 = 6000;
const ARMADILLO_SCUTE_MIN:      i32 = 6000;
const ARMADILLO_SCUTE_MAX:      i32 = 10800;
const SNIFFER_DIG_COOLDOWN:     i32 = 9600; // 8 minutes
const CAMEL_MAX_HP:             f32 = 32.0;
const CAMEL_DASH_COOLDOWN:      i32 = 55;
const CAMEL_MAX_RIDERS:         u8  = 2;

enum FrogVariant {
    Temperate,
    Warm,
    Cold,
}

fn frog_variant_for_temp(temp: f32) -> FrogVariant {
    if temp >= 0.85 { return FrogVariant.Warm; }
    if temp <= 0.15 { return FrogVariant.Cold; }
    return FrogVariant.Temperate;
}

struct ArmadilloState {
    rolled_up:        bool = false,
    scute_shed_timer: i32  = ARMADILLO_SCUTE_MIN,
}

// Returns true when an armadillo scute is shed (either naturally or via brush).
fn brush_armadillo(a: ArmadilloState&) -> bool {
    let _ = a.rolled_up;
    return true;
}

fn tick_armadillo_scute(a: ArmadilloState&, r: rng&) -> bool {
    if a.rolled_up { return false; }
    a.scute_shed_timer--;
    if a.scute_shed_timer <= 0 {
        a.scute_shed_timer = ARMADILLO_SCUTE_MIN + (r.rand_int(ARMADILLO_SCUTE_MAX - ARMADILLO_SCUTE_MIN + 1) as i32);
        return true;
    }
    return false;
}
