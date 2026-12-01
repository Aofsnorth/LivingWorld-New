// All 40 vanilla Java 26.3 status effects, death messages, and death finalization.
namespace player;

import std;
import math;
import core.version;
import entity.player.types;

// --- All 40 Vanilla Java 26.3 Status Effects ---

fn effect_id_by_name(name: const u8[:]) -> u8 {
    if name == "speed" || name == "minecraft:speed" { return EFFECT_SPEED; }
    if name == "slowness" || name == "minecraft:slowness" { return EFFECT_SLOWNESS; }
    if name == "haste" || name == "minecraft:haste" { return EFFECT_HASTE; }
    if name == "mining_fatigue" || name == "minecraft:mining_fatigue" { return EFFECT_MINING_FATIGUE; }
    if name == "strength" || name == "minecraft:strength" { return EFFECT_STRENGTH; }
    if name == "instant_health" || name == "minecraft:instant_health" { return EFFECT_INSTANT_HEALTH; }
    if name == "instant_damage" || name == "minecraft:instant_damage" { return EFFECT_INSTANT_DAMAGE; }
    if name == "jump_boost" || name == "minecraft:jump_boost" { return EFFECT_JUMP_BOOST; }
    if name == "nausea" || name == "minecraft:nausea" { return EFFECT_NAUSEA; }
    if name == "regen" || name == "regeneration" || name == "minecraft:regeneration" { return EFFECT_REGEN; }
    if name == "resistance" || name == "minecraft:resistance" { return EFFECT_RESISTANCE; }
    if name == "fire_resistance" || name == "minecraft:fire_resistance" { return EFFECT_FIRE_RESISTANCE; }
    if name == "water_breathing" || name == "minecraft:water_breathing" { return EFFECT_WATER_BREATHING; }
    if name == "invisibility" || name == "minecraft:invisibility" { return EFFECT_INVISIBILITY; }
    if name == "blindness" || name == "minecraft:blindness" { return EFFECT_BLINDNESS; }
    if name == "night_vision" || name == "minecraft:night_vision" { return EFFECT_NIGHT_VISION; }
    if name == "hunger" || name == "minecraft:hunger" { return EFFECT_HUNGER; }
    if name == "weakness" || name == "minecraft:weakness" { return EFFECT_WEAKNESS; }
    if name == "poison" || name == "minecraft:poison" { return EFFECT_POISON; }
    if name == "wither" || name == "minecraft:wither" { return EFFECT_WITHER; }
    if name == "health_boost" || name == "minecraft:health_boost" { return EFFECT_HEALTH_BOOST; }
    if name == "absorption" || name == "minecraft:absorption" { return EFFECT_ABSORPTION; }
    if name == "saturation" || name == "minecraft:saturation" { return EFFECT_SATURATION; }
    if name == "glowing" || name == "minecraft:glowing" { return EFFECT_GLOWING; }
    if name == "levitation" || name == "minecraft:levitation" { return EFFECT_LEVITATION; }
    if name == "luck" || name == "minecraft:luck" { return EFFECT_LUCK; }
    if name == "unluck" || name == "minecraft:unluck" { return EFFECT_UNLUCK; }
    if name == "slow_falling" || name == "minecraft:slow_falling" { return EFFECT_SLOW_FALLING; }
    if name == "conduit_power" || name == "minecraft:conduit_power" { return EFFECT_CONDUIT_POWER; }
    if name == "dolphins_grace" || name == "minecraft:dolphins_grace" { return EFFECT_DOLPHINS_GRACE; }
    if name == "bad_omen" || name == "minecraft:bad_omen" { return EFFECT_BAD_OMEN; }
    if name == "hero_of_the_village" || name == "minecraft:hero_of_the_village" { return EFFECT_HERO_OF_THE_VILLAGE; }
    if name == "darkness" || name == "minecraft:darkness" { return EFFECT_DARKNESS; }
    if name == "trial_omen" || name == "minecraft:trial_omen" { return EFFECT_TRIAL_OMEN; }
    if name == "raid_omen" || name == "minecraft:raid_omen" { return EFFECT_RAID_OMEN; }
    if name == "wind_charged" || name == "minecraft:wind_charged" { return EFFECT_WIND_CHARGED; }
    if name == "weaving" || name == "minecraft:weaving" { return EFFECT_WEAVING; }
    if name == "oozing" || name == "minecraft:oozing" { return EFFECT_OOZING; }
    if name == "infested" || name == "minecraft:infested" { return EFFECT_INFESTED; }
    if name == "breath_of_the_nautilus" || name == "minecraft:breath_of_the_nautilus" { return EFFECT_BREATH_OF_THE_NAUTILUS; }
    return EFFECT_NONE;
}

fn effect_name_by_id(effect_id: u8) -> const u8[:] {
    return match effect_id {
        EFFECT_SPEED => "speed",
        EFFECT_SLOWNESS => "slowness",
        EFFECT_HASTE => "haste",
        EFFECT_MINING_FATIGUE => "mining_fatigue",
        EFFECT_STRENGTH => "strength",
        EFFECT_INSTANT_HEALTH => "instant_health",
        EFFECT_INSTANT_DAMAGE => "instant_damage",
        EFFECT_JUMP_BOOST => "jump_boost",
        EFFECT_NAUSEA => "nausea",
        EFFECT_REGEN => "regeneration",
        EFFECT_RESISTANCE => "resistance",
        EFFECT_FIRE_RESISTANCE => "fire_resistance",
        EFFECT_WATER_BREATHING => "water_breathing",
        EFFECT_INVISIBILITY => "invisibility",
        EFFECT_BLINDNESS => "blindness",
        EFFECT_NIGHT_VISION => "night_vision",
        EFFECT_HUNGER => "hunger",
        EFFECT_WEAKNESS => "weakness",
        EFFECT_POISON => "poison",
        EFFECT_WITHER => "wither",
        EFFECT_HEALTH_BOOST => "health_boost",
        EFFECT_ABSORPTION => "absorption",
        EFFECT_SATURATION => "saturation",
        EFFECT_GLOWING => "glowing",
        EFFECT_LEVITATION => "levitation",
        EFFECT_LUCK => "luck",
        EFFECT_UNLUCK => "unluck",
        EFFECT_SLOW_FALLING => "slow_falling",
        EFFECT_CONDUIT_POWER => "conduit_power",
        EFFECT_DOLPHINS_GRACE => "dolphins_grace",
        EFFECT_BAD_OMEN => "bad_omen",
        EFFECT_HERO_OF_THE_VILLAGE => "hero_of_the_village",
        EFFECT_DARKNESS => "darkness",
        EFFECT_TRIAL_OMEN => "trial_omen",
        EFFECT_RAID_OMEN => "raid_omen",
        EFFECT_WIND_CHARGED => "wind_charged",
        EFFECT_WEAVING => "weaving",
        EFFECT_OOZING => "oozing",
        EFFECT_INFESTED => "infested",
        EFFECT_BREATH_OF_THE_NAUTILUS => "breath_of_the_nautilus",
        _ => "",
    };
}

// Java 26.3 minecraft:mob_effect registry protocol_id (0..39) from 1-based effect_id (1..40).
fn effect_protocol_id(effect_id: u8) -> i32 {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return -1; }
    return (effect_id as i32) - 1;
}

// 1-based effect_id (1..40) from Java 26.3 minecraft:mob_effect protocol_id (0..39).
fn effect_id_from_protocol(protocol_id: i32) -> u8 {
    if protocol_id < 0 || protocol_id >= EFFECT_COUNT { return EFFECT_NONE; }
    return (protocol_id + 1) as u8;
}

fn has_effect(p: Player&, effect_id: u8) -> bool {
    for eff in p.effects {
        if eff.effect_id == effect_id && eff.duration_ticks > 0 {
            return true;
        }
    }
    return false;
}

// Returns 0-based amplifier if active, or -1 if absent.
fn effect_amplifier(p: Player&, effect_id: u8) -> i32 {
    for eff in p.effects {
        if eff.effect_id == effect_id && eff.duration_ticks > 0 {
            return eff.amplifier;
        }
    }
    return -1;
}

fn resistance_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_RESISTANCE);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn jump_boost_level(p: Player&) -> i32 {
    let amp = effect_amplifier(p, EFFECT_JUMP_BOOST);
    return if amp >= 0 { amp + 1 } else { 0 };
}

fn movement_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let spd = effect_amplifier(p, EFFECT_SPEED);
    if spd >= 0 { mult *= 1.0 + 0.2 * (spd + 1); }
    let slow = effect_amplifier(p, EFFECT_SLOWNESS);
    if slow >= 0 {
        let s = 1.0 - 0.15 * (slow + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

fn mining_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    if haste >= 0 { mult *= 1.0 + 0.2 * (haste + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        if fatigue == 0 { mult *= 0.3; }
        else if fatigue == 1 { mult *= 0.09; }
        else if fatigue == 2 { mult *= 0.0027; }
        else { mult *= 0.00081; }
    }
    return mult;
}

// Vanilla Java Attributes.ATTACK_SPEED status effect modifiers (ADD_MULTIPLIED_TOTAL):
// Haste +10%*(amp+1), Mining Fatigue -10%*(amp+1), clamped >= 0.0.
fn attack_speed_multiplier(p: Player&) -> f64 {
    var mult: f64 = 1.0;
    let haste = effect_amplifier(p, EFFECT_HASTE);
    if haste >= 0 { mult *= 1.0 + 0.1 * (haste + 1); }
    let fatigue = effect_amplifier(p, EFFECT_MINING_FATIGUE);
    if fatigue >= 0 {
        let s = 1.0 - 0.1 * (fatigue + 1);
        mult *= if s > 0.0 { s } else { 0.0 };
    }
    return mult;
}

fn melee_damage_modifier(p: Player&) -> f64 {
    var delta: f64 = 0.0;
    let str_amp = effect_amplifier(p, EFFECT_STRENGTH);
    if str_amp >= 0 { delta += 3.0 * (str_amp + 1); }
    let wk_amp = effect_amplifier(p, EFFECT_WEAKNESS);
    if wk_amp >= 0 { delta -= 4.0 * (wk_amp + 1); }
    return delta;
}

fn remove_effect(p: Player&, effect_id: u8) -> bool {
    var found = false;
    var write_idx: i64 = 0;
    for i in p.effects.len {
        if p.effects[i].effect_id == effect_id {
            found = true;
            continue;
        }
        if write_idx != i {
            p.effects[write_idx] = p.effects[i];
        }
        write_idx++;
    }
    while p.effects.len > write_idx {
        let _ = p.effects.pop();
    }
    if found && effect_id == EFFECT_ABSORPTION {
        p.absorption = 0.0;
        p.max_absorption = 0.0;
    }
    if found && effect_id == EFFECT_HEALTH_BOOST {
        p.max_health = 20.0;
        if p.health > p.max_health { p.health = p.max_health; }
    }
    return found;
}

fn compact_expired_effects(p: Player&) {
    var write_idx: i64 = 0;
    var absorption_expired = false;
    var health_boost_expired = false;
    for i in p.effects.len {
        if p.effects[i].duration_ticks > 0 && p.effects[i].effect_id != EFFECT_NONE {
            if write_idx != i {
                p.effects[write_idx] = p.effects[i];
            }
            write_idx++;
        } else if p.effects[i].effect_id == EFFECT_ABSORPTION {
            absorption_expired = true;
        } else if p.effects[i].effect_id == EFFECT_HEALTH_BOOST {
            health_boost_expired = true;
        }
    }
    while p.effects.len > write_idx {
        let _ = p.effects.pop();
    }
    if absorption_expired {
        p.absorption = 0.0;
        p.max_absorption = 0.0;
    }
    if health_boost_expired {
        p.max_health = 20.0;
        if p.health > p.max_health { p.health = p.max_health; }
    }
}

// Deducts damage from absorption shield HP before normal HP.
// Returns the amount of damage applied to normal HP (0.0 if fully absorbed).
// Automatically removes EFFECT_ABSORPTION when the shield is depleted to 0.0.

fn apply_absorbed_health_loss(p: Player&, amount: f32) -> f32 {
    if amount <= 0.0 {
        p.last_damage_absorbed_only = false;
        return 0.0;
    }
    var rem = amount;
    if p.absorption > 0.0 {
        if p.absorption >= rem {
            p.absorption -= rem;
            rem = 0.0;
        } else {
            rem -= p.absorption;
            p.absorption = 0.0;
        }
        if p.absorption <= 0.0 {
            p.absorption = 0.0;
            p.max_absorption = 0.0;
            let _ = remove_effect(p, EFFECT_ABSORPTION);
        }
    }
    if rem > 0.0 {
        p.health -= rem;
        p.last_damage_absorbed_only = false;
    } else {
        p.last_damage_absorbed_only = true;
    }
    return rem;
}

fn record_damage_cause(p: Player&, cause: const u8[:], attacker: const u8[:]) {
    if p.alive && p.health > 0.0 {
        copy_cause(p.last_damage_cause, cause);
        copy_name(p.last_attacker, attacker);
    }
}

// Formats a vanilla Minecraft death message matching internal/player/manager.go FormatDeathMessage.
fn format_death_message(username: const u8[:], cause: const u8[:], attacker: const u8[:], out: u8[>..]&) {
    let uname = if username.len > 0 { username } else { "Player" };
    if cause == "player" || cause == "mob" {
        if attacker.len > 0 { format(out, uname, " was slain by ", attacker); }
        else { format(out, uname, " was slain"); }
        return;
    }
    if cause == "projectile" {
        if attacker.len > 0 { format(out, uname, " was shot by ", attacker); }
        else { format(out, uname, " was shot"); }
        return;
    }
    if cause == "explosion" {
        if attacker.len > 0 { format(out, uname, " was blown up by ", attacker); }
        else { format(out, uname, " blew up"); }
        return;
    }
    if cause == "fall" { format(out, uname, " hit the ground too hard"); return; }
    if cause == "drown" { format(out, uname, " drowned"); return; }
    if cause == "lava" { format(out, uname, " tried to swim in lava"); return; }
    if cause == "fire" || cause == "in_fire" || cause == "on_fire" {
        format(out, uname, " burned to death"); return;
    }
    if cause == "starve" { format(out, uname, " starved to death"); return; }
    if cause == "wither" { format(out, uname, " withered away"); return; }
    if cause == "magic" {
        if attacker.len > 0 { format(out, uname, " was killed by ", attacker, " using magic"); }
        else { format(out, uname, " was killed by magic"); }
        return;
    }
    if cause == "void" { format(out, uname, " fell out of the world"); return; }
    if attacker.len > 0 {
        format(out, uname, " was slain by ", attacker);
    } else {
        format(out, uname, " died");
    }
}

fn finalize_player_death(p: Player&) {
    p.has_last_death = true;
    p.last_death_pos = [floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32];
    p.health = 0.0;
    p.max_health = 20.0;
    p.absorption = 0.0;
    p.max_absorption = 0.0;
    p.last_damage_absorbed_only = false;
    p.alive = false;
    p.death_ticks = 0;
    p.on_fire = false;
    p.fire_ticks = if p.edition == version::Edition.Java { -20 } else { 0 };
    p.input_flags = 0;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    p.motion_x = 0.0;
    p.motion_y = if p.edition == version::Edition.Java { -0.08 * drag } else { 0.0 };
    p.motion_z = 0.0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.sprinting = false;
    p.swimming = false;
    p.sneaking = false;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    cancel_command_instant_health(p);
    for &eff in p.effects {
        eff.effect_id = EFFECT_NONE;
        eff.amplifier = 0;
        eff.duration_ticks = 0;
    }
    var msg: u8[>..] = [];
    format_death_message(p.username, p.last_damage_cause, p.last_attacker, msg);
    copy_death_msg(p.pending_death_msg, msg);
    p.last_damage_cause.clear();
    p.last_attacker.clear();
}

// Separate from apply_effect: a Java /effect grant does not heal during dispatch.
fn queue_command_instant_health(p: Player&, amplifier: u8, duration_ticks: i32) -> bool {
    if !p.alive || p.health <= 0.0 || duration_ticks <= 0 { return false; }
    p.command_instant_health.duration_ticks = duration_ticks;
    p.command_instant_health.amplifier = amplifier;
    p.command_instant_health.pending_add = true;
    return true;
}

// Advance the command lifecycle without performing any protocol operations.
// Newly queued grants become active here, but cannot heal until a later tick.
fn prepare_command_instant_health_tick(p: Player&, simulate: bool) -> CommandInstantHealthPhase {
    let state .= p.command_instant_health;
    var phase = CommandInstantHealthPhase {};
    if !p.online {
        state = InstantHealState {};
        return phase;
    }
    if !p.alive || p.health <= 0.0 { cancel_command_instant_health(p); }
    phase.publish_health = state.health_dirty;
    state.health_dirty = false;
    phase.clear_particles = state.particles && state.duration_ticks == 0;
    if phase.clear_particles { state.particles = false; }
    phase.remove = state.pending_remove;
    state.pending_remove = false;
    if state.pending_add {
        phase.add = true;
        phase.amplifier = state.amplifier;
        phase.duration_ticks = state.duration_ticks;
        state.pending_add = false;
        state.active = true;
        return phase;
    }
    if simulate && state.active && state.duration_ticks > 0 {
        phase.apply = true;
        phase.start_particles = !state.particles;
        state.particles = true;
    }
    return phase;
}

fn tick_command_instant_health(p: Player&) -> CommandInstantHealthOutcome {
    let state .= p.command_instant_health;
    var outcome = CommandInstantHealthOutcome {};
    if state.pending_add || !state.active || state.duration_ticks <= 0 { return outcome; }
    if !p.alive || p.health <= 0.0 {
        cancel_command_instant_health(p);
        return outcome;
    }
    let before = p.health;
    let _ = apply_effect(p, EFFECT_INSTANT_HEALTH, state.amplifier, 1);
    state.duration_ticks--;
    if state.duration_ticks == 0 {
        state.active = false;
        outcome.expired = true;
    }
    if p.health != before {
        state.health_dirty = true;
        outcome.health_changed = true;
    }
    return outcome;
}

fn cancel_command_instant_health(p: Player&) {
    let state .= p.command_instant_health;
    if state.active { state.pending_remove = true; }
    state.active = false;
    state.duration_ticks = 0;
    state.pending_add = false;
}

fn apply_effect(p: Player&, effect_id: u8, amplifier: u8, duration_ticks: i32) -> bool {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return false; }

    // Instant Health / Instant Damage resolve immediately and do not enter the effect bag.
    if effect_id == EFFECT_INSTANT_HEALTH {
        if !p.alive || p.health <= 0.0 { return false; }
        let shift = if amplifier > 4 { 4 } else { amplifier as i32 };
        let heal = (4 << shift) as f32;
        p.health += heal;
        if p.health > p.max_health { p.health = p.max_health; }
        p.last_damage_absorbed_only = false;
        return true;
    }
    if effect_id == EFFECT_INSTANT_DAMAGE {
        if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return false; }
        let shift = if amplifier > 4 { 4 } else { amplifier as i32 };
        var dmg = (6 << shift) as f64;
        dmg = combat::after_resistance(dmg, resistance_level(p));
        if dmg > 0.0 {
            record_damage_cause(p, "magic", "");
            let _ = apply_absorbed_health_loss(p, dmg as f32);
            if p.health <= 0.0 { finalize_player_death(p); }
        }
        return true;
    }

    if duration_ticks <= 0 { return false; }
    var applied = false;
    for &eff in p.effects {
        if eff.effect_id == effect_id {
            eff.amplifier = amplifier;
            eff.duration_ticks = duration_ticks;
            applied = true;
            break;
        }
    }
    if !applied {
        for &eff in p.effects {
            if eff.duration_ticks <= 0 {
                eff.effect_id = effect_id;
                eff.amplifier = amplifier;
                eff.duration_ticks = duration_ticks;
                applied = true;
                break;
            }
        }
    }
    if !applied && p.effects.len < MAX_ACTIVE_EFFECTS {
        p.effects.push(StatusEffect {
            effect_id:      effect_id,
            amplifier:      amplifier,
            duration_ticks: duration_ticks,
        });
        applied = true;
    }
    if applied && effect_id == EFFECT_ABSORPTION {
        let bonus = (4 * ((amplifier as i32) + 1)) as f32;
        p.max_absorption = bonus;
        p.absorption = bonus;
    }
    if applied && effect_id == EFFECT_HEALTH_BOOST {
        p.max_health = 20.0 + 4 * ((amplifier as i32) + 1);
        if p.health > p.max_health { p.health = p.max_health; }
    }
    return applied;
}

fn clear_effects(p: Player&) {
    p.effects.clear();
    p.absorption = 0.0;
    p.max_absorption = 0.0;
    p.max_health = 20.0;
    if p.health > p.max_health { p.health = p.max_health; }
    cancel_command_instant_health(p);
}
