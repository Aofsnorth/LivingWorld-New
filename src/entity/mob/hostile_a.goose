// MB3: Hostile Overworld A vanilla 26.3 mechanics (Zombie/Husk/Drowned conversion,
// Skeleton/Stray/Bogged bow cadence, Creeper swell/charged explosion, Spider/Cave Spider,
// Slime size scaling).
namespace mob;

import std;
import entity.mob.types;

const ZOMBIE_DROWN_SUBMERGE_TICKS: i32 = 600; // 30s underwater before shaking
const ZOMBIE_DROWN_CONVERT_TICKS:  i32 = 300; // 15s shaking -> Drowned / Zombie
const CREEPER_FUSE_TICKS:          i32 = 30;
const CREEPER_IGNITE_RANGE_SQ:     f64 = 9.0;  // 3.0 blocks
const CREEPER_CANCEL_RANGE_SQ:     f64 = 49.0; // 7.0 blocks
const CREEPER_POWER_NORMAL:        f32 = 3.0;
const CREEPER_POWER_CHARGED:       f32 = 6.0;

struct DrownConvertState {
    species:          u8   = MOB_ZOMBIE,
    submerged_ticks:  i32  = 0,
    converting_ticks: i32  = 0,
    is_converting:    bool = false,
}

// Vanilla 26.3 Zombie->Drowned and Husk->Zombie underwater conversion.
// Returns (converted, new_species).
fn tick_underwater_conversion(st: DrownConvertState&, in_water: bool) -> bool, u8 {
    if st.species != MOB_ZOMBIE && st.species != MOB_HUSK {
        return false, st.species;
    }
    if !in_water {
        // Java 26.3 Zombie delegates to ConversionTracker.tick() (isAfflicted = isEyeInFluid(WATER)):
        // leaving water resets afflictionTime and cancels active conversion.
        st.submerged_ticks = 0;
        st.converting_ticks = 0;
        st.is_converting = false;
        return false, st.species;
    }
    if !st.is_converting {
        if st.submerged_ticks < 0 { st.submerged_ticks = 0; }
        if st.submerged_ticks < ZOMBIE_DROWN_SUBMERGE_TICKS {
            st.submerged_ticks++;
        }
        if st.submerged_ticks >= ZOMBIE_DROWN_SUBMERGE_TICKS {
            st.is_converting = true;
            st.converting_ticks = 0;
        }
        return false, st.species;
    }
    if st.converting_ticks < 0 { st.converting_ticks = 0; }
    if st.converting_ticks < ZOMBIE_DROWN_CONVERT_TICKS {
        st.converting_ticks++;
    }
    if st.converting_ticks >= ZOMBIE_DROWN_CONVERT_TICKS {
        let next_sp = if st.species == MOB_HUSK { MOB_ZOMBIE } else { MOB_DROWNED };
        st.species = next_sp;
        st.submerged_ticks = 0;
        st.converting_ticks = 0;
        st.is_converting = false;
        return true, next_sp;
    }
    return false, st.species;
}

// Vanilla 26.3 Skeleton / Stray / Bogged bow attack interval (ticks).
// Bogged fires every 70 ticks (3.5s) on Easy/Normal and 50 ticks on Hard;
// Skeleton/Stray fire every 40 ticks (2.0s) on Easy/Normal and 20 ticks on Hard.
fn skeleton_attack_interval(species_id: u8, difficulty: i32) -> i32 {
    if species_id == MOB_BOGGED {
        return if difficulty >= 3 { 50 } else { 70 };
    }
    return if difficulty >= 3 { 20 } else { 40 };
}

struct CreeperState {
    fuse:    i32  = 0,
    charged: bool = false,
    ignited: bool = false,
}

// Vanilla 26.3 Creeper explosion radius: 3.0 normal, 6.0 when lightning-charged (2x).
fn creeper_explosion_power(charged: bool) -> f32 {
    return if charged { CREEPER_POWER_CHARGED } else { CREEPER_POWER_NORMAL };
}

// Vanilla 26.3 ItemTags.CREEPER_IGNITERS (Creeper.mobInteract): flint_and_steel and fire_charge.
fn is_creeper_igniter_item(item_name: const u8[:]) -> bool {
    return item_name == "minecraft:flint_and_steel"
        || item_name == "flint_and_steel"
        || item_name == "minecraft:fire_charge"
        || item_name == "fire_charge";
}

// Vanilla 26.3 Creeper.thunderHit(): marks Creeper as charged (power 6.0).
// Returns true on transition from uncharged -> charged.
fn creeper_strike_by_lightning(st: CreeperState&) -> bool {
    if st.charged { return false; }
    st.charged = true;
    return true;
}

// Vanilla 26.3 Creeper.ignite(): permanently ignites the Creeper (flint_and_steel / fire_charge).
// Returns true on transition from unignited -> ignited.
fn creeper_ignite(st: CreeperState&) -> bool {
    if st.ignited { return false; }
    st.ignited = true;
    return true;
}

// Vanilla 26.3 DATA_SWELL_DIR metadata: +1 while swelling or permanently ignited, -1 otherwise.
fn creeper_swell_dir(fuse: i32, ignited: bool) -> i32 {
    return if ignited || fuse > 0 { 1 } else { -1 };
}

// Vanilla 26.3 Creeper swell/cancel tick with permanent flint_and_steel/fire_charge ignition.
// Once ignited == true, the fuse advances unconditionally regardless of target distance or LOS.
// Returns (exploded, explosion_power).
fn tick_creeper_fuse_ignited(fuse: i32&, dist_sq: f64, has_los: bool, charged: bool, ignited: bool) -> bool, f32 {
    if fuse < 0 { fuse = 0; }
    // Java 26.3 SwellGoal: canUse() requires dist_sq < 9.0; tick() cancels when dist_sq > 49.0 or no LOS.
    // Guard dist_sq >= 0.0 to reject NaN, -Inf, and negative invalid distances.
    let valid_dist = dist_sq >= 0.0;
    let should_swell = ignited
        || (has_los && valid_dist && (dist_sq < CREEPER_IGNITE_RANGE_SQ || (fuse > 0 && dist_sq <= CREEPER_CANCEL_RANGE_SQ)));
    if should_swell {
        if fuse < CREEPER_FUSE_TICKS {
            fuse++;
        }
        if fuse >= CREEPER_FUSE_TICKS {
            fuse = 0;
            return true, creeper_explosion_power(charged);
        }
    } else if fuse > 0 {
        fuse--;
    }
    return false, 0.0;
}

// Vanilla 26.3 Creeper swell/cancel tick (unignited convenience wrapper).
// Returns (exploded, explosion_power).
fn tick_creeper_fuse(fuse: i32&, dist_sq: f64, has_los: bool, charged: bool) -> bool, f32 {
    return tick_creeper_fuse_ignited(fuse, dist_sq, has_los, charged, false);
}

// Stateful Creeper tick helper combining fuse, lightning charge, and permanent ignition.
// Returns (exploded, explosion_power).
fn tick_creeper_state(st: CreeperState&, dist_sq: f64, has_los: bool) -> bool, f32 {
    let exploded, pwr = tick_creeper_fuse_ignited(st.fuse, dist_sq, has_los, st.charged, st.ignited);
    if exploded {
        st.ignited = false;
    }
    return exploded, pwr;
}

// Vanilla 26.3 Spider daytime neutrality: neutral when light >= 12 unless provoked.
fn is_spider_hostile(light_level: i32, provoked: bool) -> bool {
    if provoked { return true; }
    return light_level < 12;
}

// Vanilla 26.3 Cave Spider poison duration by difficulty (Easy=0, Normal=140t/7s, Hard=300t/15s).
fn cave_spider_poison_ticks(difficulty: i32) -> i32 {
    if difficulty <= 1 { return 0; }
    if difficulty == 2 { return 140; }
    return 300;
}

// Vanilla 26.3 Slime & Magma Cube size-scaled HP (size * size) and melee attack damage.
// Tiny slime (size 1) deals 0 damage; medium (2) deals 2; large (4) deals 4.
// Magma Cube deals size + 2 (tiny=3, medium=4, large=6).
fn slime_max_health(size: u8) -> f32 {
    var s: i32 = size;
    if s == 0 { s = 1; } else if s > 127 { s = 127; }
    return s * s;
}

fn slime_attack_damage(species_id: u8, size: u8) -> f32 {
    var s: i32 = size;
    if s == 0 { s = 1; } else if s > 127 { s = 127; }
    if species_id == MOB_MAGMA_CUBE {
        return s + 2;
    }
    if s <= 1 { return 0.0; }
    return s;
}
