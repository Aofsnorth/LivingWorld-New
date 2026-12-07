// All 40 vanilla Java 26.3 status effects, death messages, and death finalization.
namespace player;

import std;
import math;
import gameplay.item;
import gameplay.combat;
import gameplay.container;
import entity.player.types;

// --- I-Frame Last-Hurt Tracking & Totem of Undying Helpers ---

const LAST_HURT_CAP:          i64 = 128;
const TOTEM_REGEN_AMP:        u8  = 1;   // Regeneration II (0-indexed amplifier)
const TOTEM_REGEN_TICKS:      i32 = 900; // 45s
const TOTEM_ABSORPTION_AMP:   u8  = 1;   // Absorption II (+8.0 HP / 4 hearts)
const TOTEM_ABSORPTION_TICKS: i32 = 100; // 5s
const TOTEM_FIRE_RES_AMP:     u8  = 0;   // Fire Resistance I
const TOTEM_FIRE_RES_TICKS:   i32 = 800; // 40s

// Fixed-capacity table tracking pre-mitigation damage of the active hurt I-frame window per entity_id,
// avoiding schema changes to Player and zeroing heap allocations on the combat hotpath.
var g_last_hurt_eids:   i32[128] = [-1; 128];
var g_last_hurt_dmg:    f64[128] = [0.0; 128];
var g_last_hurt_cursor: i64      = 0;

// Lazily cached item ID for minecraft:totem_of_undying.
var g_totem_id_ready: bool = false;
var g_totem_item_id:  u16  = 0;

fn last_hurt_get(entity_id: i32) -> f64, bool {
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            return g_last_hurt_dmg[i], true;
        }
    }
    return 0.0, false;
}

fn last_hurt_set(entity_id: i32, amount: f64) {
    var free_idx: i64 = -1;
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            g_last_hurt_dmg[i] = amount;
            return;
        }
        if free_idx < 0 && g_last_hurt_eids[i] < 0 {
            free_idx = i;
        }
    }
    let slot = if free_idx >= 0 { free_idx } else { g_last_hurt_cursor };
    if free_idx < 0 {
        g_last_hurt_cursor = (g_last_hurt_cursor + 1) & (LAST_HURT_CAP - 1);
    }
    g_last_hurt_eids[slot] = entity_id;
    g_last_hurt_dmg[slot] = amount;
}

fn last_hurt_clear(entity_id: i32) {
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            g_last_hurt_eids[i] = -1;
            g_last_hurt_dmg[i] = 0.0;
            return;
        }
    }
}

// Vanilla LivingEntity.hurtServer I-frame check: during an active hurt invulnerability window
// (invuln_ticks > 0 && hurt_time > 0), a strictly stronger hit deals the positive delta.
// Spawn/synthetic invulnerability (hurt_time <= 0) blocks all non-bypassing damage.
fn can_override_iframe(p: Player&, incoming_raw: f64) -> bool {
    if p.hurt_time <= 0 || !is_finite(incoming_raw) || incoming_raw <= 0.0 { return false; }
    let prev_raw, has_prev = last_hurt_get(p.entity_id);
    return has_prev && incoming_raw > prev_raw;
}

fn totem_item_id() -> u16 {
    if !g_totem_id_ready {
        g_totem_item_id = item::id_by_name("minecraft:totem_of_undying");
        g_totem_id_ready = true;
    }
    return g_totem_item_id;
}

fn damage_cause_bypasses_invuln(cause: const u8[:]) -> bool {
    var c = cause;
    if starts_with(c, "minecraft:") {
        c = c[10..];
    }
    if c.len == 0 { return false; }
    return combat::damage_type_flags(c).bypasses_invulnerability;
}

fn find_held_totem_slot(p: Player&) -> i64 {
    let tid = totem_item_id();
    if tid == item::ITEM_AIR { return -1; }
    let main_slot: i64 = if p.selected_slot < HOTBAR_SIZE { p.selected_slot } else { 0 };
    if !item::is_empty(p.inventory[main_slot]) && p.inventory[main_slot].item_id == tid {
        return main_slot;
    }
    if !item::is_empty(p.inventory[SLOT_OFFHAND]) {
        if p.inventory[SLOT_OFFHAND].item_id == tid { return SLOT_OFFHAND; }
        return -1;
    }
    if !item::is_empty(p.inventory[SLOT_OFFHAND_LEGACY]) && p.inventory[SLOT_OFFHAND_LEGACY].item_id == tid {
        return SLOT_OFFHAND_LEGACY;
    }
    return -1;
}

// Vanilla LivingEntity.checkTotemDeathProtection: saves from fatal non-void/non-/kill damage
// when holding minecraft:totem_of_undying in mainhand or offhand.
fn try_consume_totem_of_undying(p: Player&, cause: const u8[:]) -> bool {
    if damage_cause_bypasses_invuln(cause) { return false; }
    let slot = find_held_totem_slot(p);
    if slot < 0 { return false; }
    if p.inventory[slot].count > 1 {
        p.inventory[slot].count -= 1;
    } else {
        p.inventory[slot] = item::ItemStack {};
    }
    p.health = 1.0;
    clear_effects(p);
    p.effects.push(StatusEffect {
        effect_id:      EFFECT_REGENERATION,
        amplifier:      TOTEM_REGEN_AMP,
        duration_ticks: TOTEM_REGEN_TICKS,
        show_particles: true,
        infinite:       false,
    });
    p.effects.push(StatusEffect {
        effect_id:      EFFECT_ABSORPTION,
        amplifier:      TOTEM_ABSORPTION_AMP,
        duration_ticks: TOTEM_ABSORPTION_TICKS,
        show_particles: true,
        infinite:       false,
    });
    p.effects.push(StatusEffect {
        effect_id:      EFFECT_FIRE_RESISTANCE,
        amplifier:      TOTEM_FIRE_RES_AMP,
        duration_ticks: TOTEM_FIRE_RES_TICKS,
        show_particles: true,
        infinite:       false,
    });
    let abs_amt: f32 = 4.0 * ((TOTEM_ABSORPTION_AMP as i32) + 1);
    if abs_amt > p.absorption { p.absorption = abs_amt; }
    p.meta_dirty = true;
    return true;
}

// --- All 40 Vanilla Java 26.3 Status Effects ---

import entity.player.effects_registry;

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
        if (p.effects[i].infinite || p.effects[i].duration_ticks > 0) && p.effects[i].effect_id != EFFECT_NONE {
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
    if absorption_expired && !has_effect(p, EFFECT_ABSORPTION) {
        p.absorption = 0.0;
        p.max_absorption = 0.0;
    }
    if health_boost_expired && !has_effect(p, EFFECT_HEALTH_BOOST) {
        p.max_health = 20.0;
        if p.health > p.max_health { p.health = p.max_health; }
    }
}

// Deducts damage from absorption shield HP before normal HP.
// Returns the amount of damage applied to normal HP (0.0 if fully absorbed).
// Automatically removes EFFECT_ABSORPTION when the shield is depleted to 0.0.

fn apply_absorbed_health_loss(p: Player&, amount: f32) -> f32 {
    if !is_finite(amount) || amount <= 0.0 {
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
    if cause == "in_fire" {
        format(out, uname, " went up in flames"); return;
    }
    if cause == "fire" || cause == "on_fire" {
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
    p.last_death_dim = p.dim;
    p.health = 0.0;
    p.max_health = 20.0;
    p.absorption = 0.0;
    p.max_absorption = 0.0;
    p.last_damage_absorbed_only = false;
    p.alive = false;
    p.death_ticks = 0;
    p.on_fire = false;
    p.fire_ticks = if combat::is_bedrock_mechanics() { CLEARED_FIRE_TICKS_BEDROCK } else { CLEARED_FIRE_TICKS_JAVA };
    p.input_flags = 0;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    p.motion_x = 0.0;
    p.motion_y = if !combat::is_bedrock_mechanics() { -0.08 * drag } else { 0.0 };
    p.motion_z = 0.0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.sprinting = false;
    p.swimming = false;
    p.sneaking = false;
    p.elytra_flying = false;
    p.climbing = false;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
    p.riding_entity_id = -1;
    p.frozen_ticks = 0;
    p.in_powder_snow = false;
    p.suffocation_ticks = 0;
    p.time_since_rest = 0;
    cancel_command_instant_health(p);
    p.effects.clear();
    var msg: u8[>..] = [];
    format_death_message(p.username, p.last_damage_cause, p.last_attacker, msg);
    copy_death_msg(p.pending_death_msg, msg);
    p.last_damage_cause.clear();
    p.last_attacker.clear();
}

// Separate from apply_effect: a Java /effect grant does not heal during dispatch.
fn queue_command_instant_health(p: Player&, amplifier: u8, duration_ticks: i32) -> bool {
    if !p.alive || p.health <= 0.0 || duration_ticks <= 0 { return false; }
    let state .= p.command_instant_health;
    if state.pending_add || (state.active && state.duration_ticks > 0) {
        if amplifier < state.amplifier { return false; }
        if amplifier == state.amplifier && duration_ticks <= state.duration_ticks { return false; }
    }
    state.duration_ticks = duration_ticks;
    state.amplifier = amplifier;
    state.pending_add = true;
    state.pending_remove = false;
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
    return apply_effect_opts(p, effect_id, amplifier, duration_ticks, true, false);
}

const MAX_ATTRIBUTE_HEALTH:     f32 = 1024.0;
const MAX_ATTRIBUTE_ABSORPTION: f32 = 2048.0;

// Vanilla Java 32-bit signed shift semantics: `Math.max(base << (amplifier & 31), 0)`.
fn instant_effect_base(base: u32, amplifier: u8) -> f64 {
    let shift = (amplifier as u32) & 31;
    let raw: u32 = base << shift;
    if raw == 0 || (raw & 0x80000000) != 0 { return 0.0; }
    return raw;
}

fn apply_instant_effect_scaled(p: Player&, effect_id: u8, amplifier: u8, scale: f64) -> bool {
    if !is_finite(scale) || !(scale > 0.0) { return false; }
    if effect_id == EFFECT_INSTANT_HEALTH {
        if !p.alive || p.health <= 0.0 { return false; }
        let base = instant_effect_base(4, amplifier);
        let scaled = if scale < 1.0 { floor(scale * base + 0.5) } else { base };
        let heal = if scaled > 0.0 { scaled as f32 } else { 0.0 };
        if heal > 0.0 {
            let room = p.max_health - p.health;
            if room <= 0.0 || heal >= room {
                p.health = p.max_health;
            } else {
                p.health += heal;
            }
        }
        p.last_damage_absorbed_only = false;
        return true;
    }
    if effect_id == EFFECT_INSTANT_DAMAGE {
        if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return false; }
        let base = instant_effect_base(6, amplifier);
        let incoming_raw = if scale < 1.0 { floor(scale * base + 0.5) } else { base };
        if !is_finite(incoming_raw) || !(incoming_raw > 0.0) { return true; }

        var effective_raw = incoming_raw;
        let in_iframe = p.invuln_ticks > 0;
        if in_iframe {
            if p.hurt_time <= 0 { return true; }
            let prev_raw, has_prev = last_hurt_get(p.entity_id);
            if !has_prev || !is_finite(prev_raw) || !(incoming_raw > prev_raw) { return true; }
            effective_raw = incoming_raw - prev_raw;
        }

        var dmg = combat::after_resistance(effective_raw, resistance_level(p));
        if p.protection_epf > 0 {
            dmg = combat::after_protection(dmg, p.protection_epf);
        }
        if !is_finite(dmg) || !(dmg > 0.0) { return true; }

        last_hurt_set(p.entity_id, incoming_raw);
        record_damage_cause(p, "magic", "");
        let _ = apply_absorbed_health_loss(p, dmg as f32);
        p.meta_dirty = true;
        if !in_iframe {
            p.invuln_ticks = combat::INVULN_TICKS;
            p.hurt_time = combat::HURT_TIME_TICKS;
        }
        if p.health <= 0.0 {
            if !try_consume_totem_of_undying(p, "magic") {
                last_hurt_clear(p.entity_id);
                finalize_player_death(p);
            }
        }
        return true;
    }
    return false;
}

fn apply_effect_opts(
    p:              Player&,
    effect_id:      u8,
    amplifier:      u8,
    duration_ticks: i32,
    show_particles: bool,
    infinite:       bool,
) -> bool {
    if effect_id == EFFECT_NONE || effect_id > EFFECT_MAX { return false; }

    // Instant Health / Instant Damage resolve immediately and do not enter the effect bag.
    if effect_id == EFFECT_INSTANT_HEALTH || effect_id == EFFECT_INSTANT_DAMAGE {
        return apply_instant_effect_scaled(p, effect_id, amplifier, 1.0);
    }

    if !infinite && duration_ticks <= 0 { return false; }
    // Clear expired slots first so ghost absorption / health_boost cannot linger past overwrite.
    compact_expired_effects(p);
    let stored_dur = if infinite { EFFECT_DURATION_INFINITE } else { duration_ticks };
    var applied = false;
    var found_existing = false;
    var active_amp: u8 = amplifier;
    for &eff in p.effects {
        if eff.effect_id == effect_id && (eff.infinite || eff.duration_ticks > 0) {
            found_existing = true;
            let upgrades_dur = (infinite && !eff.infinite)
                || (!eff.infinite && !infinite && stored_dur > eff.duration_ticks);
            if amplifier > eff.amplifier {
                eff.amplifier = amplifier;
                eff.duration_ticks = stored_dur;
                eff.show_particles = show_particles;
                eff.infinite = infinite;
                applied = true;
            } else if amplifier == eff.amplifier && upgrades_dur {
                eff.duration_ticks = stored_dur;
                eff.show_particles = show_particles;
                eff.infinite = infinite;
                applied = true;
            } else if eff.show_particles != show_particles {
                // Vanilla 26.3 MobEffectInstance.update: propagate visibility toggle without
                // downgrading active amplifier or remaining duration.
                eff.show_particles = show_particles;
                applied = true;
            }
            active_amp = eff.amplifier;
            break;
        }
    }
    if !found_existing && p.effects.len < MAX_ACTIVE_EFFECTS {
        p.effects.push(StatusEffect {
            effect_id:      effect_id,
            amplifier:      amplifier,
            duration_ticks: stored_dur,
            show_particles: show_particles,
            infinite:       infinite,
        });
        applied = true;
        active_amp = amplifier;
    }
    if effect_id == EFFECT_ABSORPTION && (applied || found_existing) {
        if applied {
            var active_bonus = (4 * ((active_amp as i32) + 1)) as f32;
            if active_bonus > MAX_ATTRIBUTE_ABSORPTION { active_bonus = MAX_ATTRIBUTE_ABSORPTION; }
            if active_bonus > p.max_absorption { p.max_absorption = active_bonus; }
        }
        // Vanilla 26.3 LivingEntity.addEffect invokes incoming.onEffectStarted() unconditionally:
        // Absorption refills damaged shield up to min(4 * (incoming_amp + 1), max_absorption)
        // without lowering an existing higher absorption amount.
        var start_bonus = (4 * ((amplifier as i32) + 1)) as f32;
        if start_bonus > MAX_ATTRIBUTE_ABSORPTION { start_bonus = MAX_ATTRIBUTE_ABSORPTION; }
        let cap = if p.max_absorption > 0.0 && start_bonus > p.max_absorption { p.max_absorption } else { start_bonus };
        if cap > p.absorption { p.absorption = cap; }
    }
    if applied && effect_id == EFFECT_HEALTH_BOOST {
        var mh = (20 + 4 * ((active_amp as i32) + 1)) as f32;
        if mh > MAX_ATTRIBUTE_HEALTH { mh = MAX_ATTRIBUTE_HEALTH; }
        p.max_health = mh;
        if p.health > p.max_health { p.health = p.max_health; }
    }
    return applied;
}

// Apply canonical Java 26.3 potion effects from a structured minecraft:potion protocol_id (0..45)
// for drinkable, lingering (1/4 duration, 1/2 instant potency), or tipped-arrow (1/8 duration) delivery.
fn apply_potion_effects(p: Player&, potion_id: i16, is_lingering: bool, is_tipped_arrow: bool) -> bool {
    if potion_id < 0 || potion_id >= container::POTION_REGISTRY_COUNT { return false; }
    let slot = container::potion_slot_from_protocol_id(potion_id);
    let spec = container::potion_effect_spec(slot);
    if spec.count <= 0 { return false; }
    let dur = container::potion_duration_scaled(spec.duration_ticks, spec.is_instant, is_lingering, is_tipped_arrow);
    let instant_scale = if is_lingering { 0.5 } else { 1.0 };
    var any = false;
    let eid1 = effect_id_by_name(spec.effect1);
    if eid1 != EFFECT_NONE {
        let ok1 = if eid1 == EFFECT_INSTANT_HEALTH || eid1 == EFFECT_INSTANT_DAMAGE {
            apply_instant_effect_scaled(p, eid1, spec.amplifier1, instant_scale)
        } else {
            apply_effect(p, eid1, spec.amplifier1, dur)
        };
        if ok1 { any = true; }
    }
    if spec.count >= 2 {
        let eid2 = effect_id_by_name(spec.effect2);
        if eid2 != EFFECT_NONE {
            let ok2 = if eid2 == EFFECT_INSTANT_HEALTH || eid2 == EFFECT_INSTANT_DAMAGE {
                apply_instant_effect_scaled(p, eid2, spec.amplifier2, instant_scale)
            } else {
                apply_effect(p, eid2, spec.amplifier2, dur)
            };
            if ok2 { any = true; }
        }
    }
    return any;
}

fn clear_effects(p: Player&) {
    p.effects.clear();
    p.absorption = 0.0;
    p.max_absorption = 0.0;
    p.max_health = 20.0;
    if p.health > p.max_health { p.health = p.max_health; }
    cancel_command_instant_health(p);
}
