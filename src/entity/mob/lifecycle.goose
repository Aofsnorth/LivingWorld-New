// Mob spawning, queue management, sound emission, damage, knockback, and death splitting.
//
// Invariants:
// - `spawn_with_options` assigns strictly increasing `entity_id` starting from `Store.next_id`
//   (10000) and releases any prior `path_slot` before recycling a settled dead slot.
// - `spawn_with_difficulty` returns -1 for hostile species in Peaceful difficulty (`difficulty <= 0`);
//   `despawn_hostile_in_peaceful` immediately marks active hostile mobs dead and releases paths.
namespace mob;

import std;
import math;
import world.world;
import entity.sound;
import entity.piglin;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.vanilla_registry;
import entity.mob.passive_taming;

// --- Queue Management & Sound Emission ---

fn clear_queues(s: Store&) {
    s.pending_projectiles.clear();
    s.pending_explosions.clear();
    s.pending_sounds.clear();
    s.pending_hit_effects.clear();
    s.pending_door_breaks.clear();
    s.pending_throws.clear();
    s.pending_barters.clear();
}

fn mob_voice_pitch() -> f32 {
    let r1: f32 = (random_seed() & 0xFFFFFF) / 16777216.0;
    let r2: f32 = (random_seed() & 0xFFFFFF) / 16777216.0;
    return (r1 - r2) * 0.2 + 1.0;
}

fn mlc_coords_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn mlc_alloc_entity_id(s: Store&) -> i32 {
    if s.next_id < 10000 || s.next_id >= 2147483647 {
        s.next_id = 10000;
    }
    let id = s.next_id;
    s.next_id++;
    return id;
}

fn mlc_insert_mob(s: Store&, fresh: MobEntity) -> i32 {
    let id = fresh.entity_id;
    s.has_new_mobs = true;
    // Recycle settled dead/despawned slots (>= 2 ticks after death & net removal) to bound stack growth.
    for i in s.mobs.len {
        if i >= s.mobs.len { break; }
        let m .= s.mobs[i];
        if !m.alive && (!m.spawned_net || m.despawn_notified) && m.dead_ticks >= 2 {
            release_mob_path(s, i);
            m = fresh;
            return id;
        }
    }
    s.mobs.push(fresh);
    return id;
}

fn push_sound(s: Store&, m: MobEntity&, def: MobDef, skind: sound::SoundKind, vol: f32, pitch: f32) {
    let sid = sound::sound_for_kind(def.name, skind);
    if sid.len == 0 || !mlc_coords_finite(m.x, m.y, m.z) { return; }
    if s.pending_sounds.len >= MAX_QUEUE_LEN { s.pending_sounds.clear(); }
    let safe_vol:   f32 = if is_finite(vol) && vol >= 0.0 { vol } else { 1.0 };
    let safe_pitch: f32 = if is_finite(pitch) && pitch > 0.0 { pitch } else { 1.0 };
    let eff_pitch = if m.baby { safe_pitch + 0.5 } else { safe_pitch };
    s.pending_sounds.push(sound::make_emit_dim(m.entity_id, skind, sid, def.name, safe_vol, eff_pitch, m.x, m.y, m.z, m.dim));
}

// --- Spawning & Lookup ---

fn spawn_with_options_dim(s: Store&, species_id: u8, x: f64, y: f64, z: f64, size: u8, is_baby: bool, dim: i32) -> i32 {
    if !mlc_coords_finite(x, y, z) { return -1; }
    let def = def_by_id(species_id);
    let id = mlc_alloc_entity_id(s);
    var eff_size = if size > 0 { size } else if def.default_size > 0 { def.default_size } else { 1 };
    var hp = def.max_health;
    if (species_id == MOB_SLIME || species_id == MOB_MAGMA_CUBE) && eff_size > 0 {
        if eff_size > 127 { eff_size = 127; }
        let fsz: f32 = eff_size;
        hp = fsz * fsz;
    }
    if !is_finite(hp) || hp <= 0.0 { hp = 1.0; }
    let fresh = MobEntity {
        entity_id:         id,
        kind:              kind_from_id(species_id),
        species:           species_id,
        vanilla_entity_id: species_to_vanilla_entity_id(species_id),
        is_living:         true,
        size:              eff_size,
        x:                 x,
        y:                 y,
        z:                 z,
        health:            hp,
        max_health:        hp,
        baby:              is_baby,
        age_ticks:         if is_baby { -BABY_GROWTH_TICKS } else { 0 },
        dim:               dim,
    };
    return mlc_insert_mob(s, fresh);
}

fn spawn_with_options(s: Store&, species_id: u8, x: f64, y: f64, z: f64, size: u8, is_baby: bool) -> i32 {
    return spawn_with_options_dim(s, species_id, x, y, z, size, is_baby, 0);
}

fn spawn_vanilla_entity_dim(s: Store&, vanilla_id: i32, x: f64, y: f64, z: f64, dim: i32) -> i32 {
    if vanilla_id < 0 || vanilla_id >= VANILLA_ENTITY_COUNT {
        return -1;
    }
    if !mlc_coords_finite(x, y, z) {
        return -1;
    }
    let sp = vanilla_entity_id_to_species(vanilla_id);
    if sp != MOB_VANILLA_GENERIC {
        return spawn_by_id_dim(s, sp, x, y, z, dim);
    }
    let id = mlc_alloc_entity_id(s);
    let living = is_vanilla_entity_living(vanilla_id);
    var max_hp = vanilla_entity_max_health(vanilla_id);
    if !is_finite(max_hp) || max_hp <= 0.0 { max_hp = 1.0; }
    let fresh = MobEntity {
        entity_id:         id,
        kind:              MobKind.Cow,
        species:           MOB_VANILLA_GENERIC,
        vanilla_entity_id: vanilla_id,
        is_living:         living,
        size:              1,
        x:                 x,
        y:                 y,
        z:                 z,
        health:            max_hp,
        max_health:        max_hp,
        last_health_net:   -1.0,
        dim:               dim,
    };
    return mlc_insert_mob(s, fresh);
}

fn spawn_vanilla_entity(s: Store&, vanilla_id: i32, x: f64, y: f64, z: f64) -> i32 {
    return spawn_vanilla_entity_dim(s, vanilla_id, x, y, z, 0);
}

fn spawn_by_id_dim(s: Store&, kind_id: u8, x: f64, y: f64, z: f64, dim: i32) -> i32 {
    return spawn_with_options_dim(s, kind_id, x, y, z, 0, false, dim);
}

fn spawn_by_id(s: Store&, kind_id: u8, x: f64, y: f64, z: f64) -> i32 {
    return spawn_by_id_dim(s, kind_id, x, y, z, 0);
}

fn spawn_species_dim(s: Store&, sp: MobSpecies, x: f64, y: f64, z: f64, dim: i32) -> i32 {
    return spawn_by_id_dim(s, species_to_id(sp), x, y, z, dim);
}

fn spawn_species(s: Store&, sp: MobSpecies, x: f64, y: f64, z: f64) -> i32 {
    return spawn_species_dim(s, sp, x, y, z, 0);
}

fn spawn_by_name_dim(s: Store&, name: const u8[:], x: f64, y: f64, z: f64, dim: i32) -> i32 {
    let vid, ok = resolve_vanilla_entity_id(name);
    if ok {
        if !is_vanilla_entity_summonable(vid) { return -1; }
        return spawn_vanilla_entity_dim(s, vid, x, y, z, dim);
    }
    return spawn_by_id_dim(s, species_from_name(name), x, y, z, dim);
}

fn spawn_by_name(s: Store&, name: const u8[:], x: f64, y: f64, z: f64) -> i32 {
    return spawn_by_name_dim(s, name, x, y, z, 0);
}

fn spawn_natural_dim(s: Store&, dim: i32, species_id: u8, x: f64, y: f64, z: f64, r: rng&) -> i32 {
    let def = def_by_id(species_id);
    let is_baby = def.baby_chance > 0.0 && (r.rand_f32() < def.baby_chance);
    return spawn_with_options_dim(s, species_id, x, y, z, 0, is_baby, dim);
}

fn spawn_natural(s: Store&, species_id: u8, x: f64, y: f64, z: f64, r: rng&) -> i32 {
    return spawn_natural_dim(s, world::DIM_OVERWORLD, species_id, x, y, z, r);
}

fn spawn_dim(s: Store&, k: MobKind, x: f64, y: f64, z: f64, dim: i32) -> i32 {
    return spawn_by_id_dim(s, kind_to_id(k), x, y, z, dim);
}

fn spawn(s: Store&, k: MobKind, x: f64, y: f64, z: f64) -> i32 {
    return spawn_dim(s, k, x, y, z, 0);
}

fn spawn_with_difficulty_dim(s: Store&, w: world::World&, species_id: u8, x: f64, y: f64, z: f64, dim: i32) -> i32 {
    if w.difficulty <= 0 && is_vanilla_entity_hostile(species_to_vanilla_entity_id(species_id)) {
        return -1;
    }
    return spawn_by_id_dim(s, species_id, x, y, z, dim);
}

fn spawn_with_difficulty(s: Store&, w: world::World&, species_id: u8, x: f64, y: f64, z: f64) -> i32 {
    return spawn_with_difficulty_dim(s, w, species_id, x, y, z, 0);
}

// Immediately despawns a single non-peaceful-allowed mob when the world is in Peaceful difficulty (0).
fn despawn_mob_if_peaceful(m: MobEntity&, difficulty: i32) -> bool {
    if difficulty > 0 || !m.alive { return false; }
    let vid = if m.species == MOB_VANILLA_GENERIC {
        m.vanilla_entity_id
    } else {
        species_to_vanilla_entity_id(m.species)
    };
    if !is_vanilla_entity_hostile(vid) { return false; }
    m.alive = false;
    m.despawn = true;
    m.provoked = false;
    m.anger_target_id = -1;
    m.target_entity_id = -1;
    m.fuse_progress = 0;
    m.rider_entity_id = -1;
    m.love_ticks = 0;
    return true;
}

// Immediately despawns all active hostile mobs when world difficulty is Peaceful (0).
fn despawn_hostile_in_peaceful(s: Store&, w: world::World&) -> i32 {
    if w.difficulty > 0 { return 0; }
    var removed: i32 = 0;
    for i in s.mobs.len {
        if i >= s.mobs.len { break; }
        let m .= s.mobs[i];
        if despawn_mob_if_peaceful(m, w.difficulty) {
            release_mob_path(s, i);
            removed++;
        }
    }
    return removed;
}

fn find_by_entity_id(s: Store&, eid: i32) -> i64 {
    for i in s.mobs.len {
        if s.mobs[i].alive && s.mobs[i].entity_id == eid {
            return i;
        }
    }
    return -1;
}

// Dimension-aware sibling of `find_by_entity_id`; ignores mobs alive in other dimensions.
fn find_by_entity_id_dim(s: Store&, dim: i32, entity_id: i32) -> i64 {
    for i in s.mobs.len {
        if s.mobs[i].alive && s.mobs[i].entity_id == entity_id && s.mobs[i].dim == dim {
            return i;
        }
    }
    return -1;
}

fn alive_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for m in s.mobs {
        if m.alive { c++; }
    }
    return c;
}

fn is_mob_angry(m: MobEntity&) -> bool {
    return m.alive && (m.provoked || m.anger_target_id >= 0);
}

// --- Feeding & Breeding (love mode 600t, baby growth 24000t, cooldown 6000t) ---

fn is_breed_food(def: MobDef, item_name: const u8[:]) -> bool {
    if item_name.len == 0 { return false; }
    if def.species_id == MOB_BEE {
        return is_vanilla_breed_food("bee", item_name);
    }
    if def.species_id == MOB_WOLF {
        return is_wolf_food(item_name);
    }
    if def.food_item.len == 0 { return false; }
    let key = strip_mc_namespace(item_name);
    if key == strip_mc_namespace(def.food_item) { return true; }
    if def.species_id == MOB_PIG {
        if key == "potato" || key == "beetroot" { return true; }
    } else if def.species_id == MOB_CHICKEN {
        if key == "melon_seeds"
            || key == "pumpkin_seeds"
            || key == "beetroot_seeds"
            || key == "torchflower_seeds"
            || key == "pitcher_pod" {
            return true;
        }
    }
    return false;
}

fn feed_mob(s: Store&, mob_idx: i64, item_name: const u8[:]) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    let def = def_by_id(s.mobs[mob_idx].species);
    if !is_breed_food(def, item_name) { return false; }
    if s.mobs[mob_idx].species == MOB_WOLF {
        if !s.mobs[mob_idx].tamed { return false; }
        if is_finite(s.mobs[mob_idx].health) && is_finite(s.mobs[mob_idx].max_health) && s.mobs[mob_idx].health < s.mobs[mob_idx].max_health {
            let heal = wolf_food_heal_amount(item_name);
            if heal <= 0.0 { return false; }
            s.mobs[mob_idx].health += heal;
            if s.mobs[mob_idx].health > s.mobs[mob_idx].max_health {
                s.mobs[mob_idx].health = s.mobs[mob_idx].max_health;
            }
            return true;
        }
    }
    if s.mobs[mob_idx].baby {
        // Feeding a baby accelerates remaining growth by whole-second 10% (vanilla AgeableMob).
        let cur_age = s.mobs[mob_idx].age_ticks;
        let rem = if cur_age <= -2147483647 { 2147483647 } else if cur_age < 0 { -cur_age } else { 0 };
        let boost = baby_feed_speedup_ticks(rem);
        if cur_age < 0 {
            s.mobs[mob_idx].age_ticks += boost;
        }
        if s.mobs[mob_idx].age_ticks >= 0 {
            s.mobs[mob_idx].age_ticks = 0;
            s.mobs[mob_idx].baby = false;
        }
        return true;
    }
    if s.mobs[mob_idx].breed_cooldown > 0 || s.mobs[mob_idx].love_ticks > 0 { return false; }
    s.mobs[mob_idx].love_ticks = LOVE_DURATION_TICKS;
    return true;
}

fn is_horse_food(item_name: const u8[:]) -> bool {
    return horse_food_stats(item_name).valid;
}

fn is_horse_saddle(item_name: const u8[:]) -> bool {
    return item_name == "minecraft:saddle" || item_name == "saddle";
}

fn is_horse_armor(item_name: const u8[:]) -> bool {
    return item_name == "minecraft:leather_horse_armor"
        || item_name == "minecraft:copper_horse_armor"
        || item_name == "minecraft:iron_horse_armor"
        || item_name == "minecraft:golden_horse_armor"
        || item_name == "minecraft:diamond_horse_armor"
        || item_name == "minecraft:netherite_horse_armor"
        || item_name == "leather_horse_armor"
        || item_name == "copper_horse_armor"
        || item_name == "iron_horse_armor"
        || item_name == "golden_horse_armor"
        || item_name == "diamond_horse_armor"
        || item_name == "netherite_horse_armor";
}

fn feed_horse(s: Store&, mob_idx: i64, item_name: const u8[:]) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    if s.mobs[mob_idx].species != MOB_HORSE { return false; }
    let st = horse_food_stats(item_name);
    if !st.valid { return false; }
    var used = false;
    if is_finite(s.mobs[mob_idx].health) && is_finite(s.mobs[mob_idx].max_health) && s.mobs[mob_idx].health < s.mobs[mob_idx].max_health {
        s.mobs[mob_idx].health += st.heal;
        if s.mobs[mob_idx].health > s.mobs[mob_idx].max_health {
            s.mobs[mob_idx].health = s.mobs[mob_idx].max_health;
        }
        used = true;
    }
    if s.mobs[mob_idx].baby {
        // Vanilla AbstractHorse.handleEating: fixed per-food ageUp(seconds) * 20 ticks.
        if s.mobs[mob_idx].age_ticks < 0 {
            s.mobs[mob_idx].age_ticks += st.age_up_ticks;
        }
        if s.mobs[mob_idx].age_ticks >= 0 {
            s.mobs[mob_idx].age_ticks = 0;
            s.mobs[mob_idx].baby = false;
        }
        used = true;
    } else {
        if !s.mobs[mob_idx].tamed && st.temper_add > 0 && s.mobs[mob_idx].temper < HORSE_MAX_TEMPER {
            if s.mobs[mob_idx].temper < 0 { s.mobs[mob_idx].temper = 0; }
            s.mobs[mob_idx].temper += st.temper_add;
            if s.mobs[mob_idx].temper > HORSE_MAX_TEMPER {
                s.mobs[mob_idx].temper = HORSE_MAX_TEMPER;
            }
            used = true;
        }
        if st.can_breed && s.mobs[mob_idx].tamed && s.mobs[mob_idx].breed_cooldown <= 0 && s.mobs[mob_idx].love_ticks <= 0 {
            s.mobs[mob_idx].love_ticks = LOVE_DURATION_TICKS;
            used = true;
        }
    }
    return used;
}

// --- Damage, Knockback, Retaliation, Panic & Split-on-Death ---

struct PendingBeeAnger {
    x:           i32 = 0,
    y:           i32 = 0,
    z:           i32 = 0,
    attacker_id: i32 = -1,
    spawn_count: i32 = 0,
    dim:         i32 = 0,
}

var g_pending_bee_anger: PendingBeeAnger[..16] = [];

fn queue_bee_hive_anger_dim(dim: i32, bx: i32, by: i32, bz: i32, attacker_id: i32, spawn_count: i32) {
    if attacker_id < 0 || g_pending_bee_anger.len >= 16 { return; }
    g_pending_bee_anger.push(PendingBeeAnger {
        x:           bx,
        y:           by,
        z:           bz,
        attacker_id: attacker_id,
        spawn_count: spawn_count,
        dim:         dim,
    });
}

fn queue_bee_hive_anger(bx: i32, by: i32, bz: i32, attacker_id: i32, spawn_count: i32) {
    queue_bee_hive_anger_dim(world::DIM_OVERWORLD, bx, by, bz, attacker_id, spawn_count);
}

// Spawn angry bees emerging from a disturbed bee_nest/beehive and provoke nearby bees within 16 blocks.
fn flush_pending_bee_anger(s: Store&) {
    if g_pending_bee_anger.len == 0 { return; }
    for ev in g_pending_bee_anger {
        let cx = ev.x + 0.5;
        let cy = ev.y + 0.5;
        let cz = ev.z + 0.5;
        // Provoke existing adult non-stung bees within 16 blocks
        if ev.attacker_id >= 0 {
            for i in s.mobs.len {
                if !s.mobs[i].alive || s.mobs[i].species != MOB_BEE || s.mobs[i].dim != ev.dim || s.mobs[i].baby || s.mobs[i].has_stung { continue; }
                let dx = s.mobs[i].x - cx;
                let dy = s.mobs[i].y - cy;
                let dz = s.mobs[i].z - cz;
                if dx * dx + dy * dy + dz * dz <= 256.0 {
                    s.mobs[i].provoked = true;
                    s.mobs[i].hurt_by_entity_id = ev.attacker_id;
                    s.mobs[i].hurt_by_tick = s.mobs[i].ai_tick;
                    s.mobs[i].anger_target_id = ev.attacker_id;
                    s.mobs[i].anger_expire_tick = s.mobs[i].ai_tick + NEUTRAL_ANGER_TICKS;
                    s.mobs[i].target_entity_id = ev.attacker_id;
                }
            }
        }
        // Spawn bees emerging from inside the hive/nest (capped at 3)
        let cnt = if ev.spawn_count > 3 { 3 } else if ev.spawn_count < 0 { 0 } else { ev.spawn_count };
        for si in cnt {
            let off_x = (si - 1.0) * 0.35;
            let off_z = if (si & 1) == 0 { 0.3 } else { -0.3 };
            let eid = spawn_with_options_dim(s, MOB_BEE, cx + off_x, cy + 0.2, cz + off_z, 1, false, ev.dim);
            let midx = find_by_entity_id_dim(s, ev.dim, eid);
            if midx >= 0 && midx < s.mobs.len {
                let m .= s.mobs[midx];
                m.provoked = true;
                m.hurt_by_entity_id = ev.attacker_id;
                m.hurt_by_tick = m.ai_tick;
                m.anger_target_id = ev.attacker_id;
                m.anger_expire_tick = m.ai_tick + NEUTRAL_ANGER_TICKS;
                m.target_entity_id = ev.attacker_id;
            }
        }
    }
    g_pending_bee_anger.clear();
}

fn alert_pack_anger(s: Store&, source_idx: i64, attacker_id: i32) {
    if attacker_id < 0 || source_idx < 0 || source_idx >= s.mobs.len { return; }
    let src .= s.mobs[source_idx];
    let sp = src.species;
    if sp != MOB_WOLF && sp != MOB_ZOMBIFIED_PIGLIN && sp != MOB_BEE { return; }
    if sp == MOB_WOLF && src.tamed { return; }
    let src_dim = src.dim;
    let sx = src.x;
    let sy = src.y;
    let sz = src.z;
    for i in s.mobs.len {
        let m .= s.mobs[i];
        if i == source_idx || !m.alive || m.species != sp || m.dim != src_dim { continue; }
        if sp == MOB_WOLF && (m.tamed || m.baby) { continue; }
        if sp == MOB_BEE && (m.baby || m.has_stung) { continue; }
        if m.tamed && m.owner_entity_id == attacker_id { continue; }
        let dx = m.x - sx;
        let dy = m.y - sy;
        let dz = m.z - sz;
        if dx * dx + dy * dy + dz * dz <= PACK_ANGER_RADIUS_SQ {
            m.provoked = true;
            m.hurt_by_entity_id = attacker_id;
            m.hurt_by_tick = m.ai_tick;
            m.anger_target_id = attacker_id;
            m.anger_expire_tick = m.ai_tick + NEUTRAL_ANGER_TICKS;
            m.target_entity_id = attacker_id;
        }
    }
}

// Vanilla LivingEntity.hurtServer I-frame check: during an active hurt invulnerability window
// (invuln_ticks > 0 && hurt_ticks > 0), a strictly stronger hit deals the positive delta.
// Spawn/synthetic invulnerability (hurt_ticks <= 0) blocks all non-bypassing damage.
fn can_override_iframe(m: MobEntity&, incoming_dmg: f32) -> bool {
    if !is_finite(incoming_dmg) || incoming_dmg <= 0.0 || m.hurt_ticks <= 0 { return false; }
    let prev: f32 = if is_finite(m.last_hurt_dmg) && m.last_hurt_dmg > 0.0 { m.last_hurt_dmg } else { 0.0 };
    return incoming_dmg > prev;
}

fn damage_mob_by_attacker(s: Store&, mob_idx: i64, attacker_id: i32, dmg: f32, kb_x: f64, kb_z: f64) -> i32, bool, bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len { return 0, false, false; }
    if !is_finite(dmg) || dmg < 0.0 { return 0, false, false; }
    let m .= s.mobs[mob_idx];
    if !m.alive { return 0, false, false; }
    let in_iframe = m.invuln_ticks > 0;
    var eff_dmg = dmg;
    if in_iframe {
        if !can_override_iframe(m, dmg) { return 0, false, false; }
        let base_hurt: f32 = if is_finite(m.last_hurt_dmg) && m.last_hurt_dmg > 0.0 { m.last_hurt_dmg } else { 0.0 };
        eff_dmg = dmg - base_hurt;
    }
    let def = def_by_id(m.species);
    m.last_hurt_dmg = dmg;
    let prev_hurt_ticks = m.hurt_ticks;
    if !in_iframe {
        m.invuln_ticks = 10;
        m.hurt_ticks = 10;
    }
    let is_own_tamed_wolf = m.species == MOB_WOLF && m.tamed && m.owner_entity_id == attacker_id;
    let cannot_self_anger = is_own_tamed_wolf
        || (m.species == MOB_WOLF && m.baby)
        || (m.species == MOB_BEE && (m.baby || m.has_stung));
    if attacker_id >= 0 && attacker_id != m.entity_id && !is_own_tamed_wolf {
        if !cannot_self_anger {
            m.hurt_by_entity_id = attacker_id;
            m.hurt_by_tick = m.ai_tick;
        }
        if def.neutral {
            if !cannot_self_anger {
                m.anger_target_id = attacker_id;
                m.anger_expire_tick = m.ai_tick + NEUTRAL_ANGER_TICKS;
            }
            alert_pack_anger(s, mob_idx, attacker_id);
        }
    }
    if !in_iframe && !def.no_knockback {
        let skx = if is_finite(kb_x) { kb_x } else { 0.0 };
        let skz = if is_finite(kb_z) { kb_z } else { 0.0 };
        if !is_finite(m.kb_vx) { m.kb_vx = 0.0; }
        if !is_finite(m.kb_vz) { m.kb_vz = 0.0; }
        if !is_finite(m.vx) { m.vx = 0.0; }
        if !is_finite(m.vz) { m.vz = 0.0; }
        m.kb_vx += skx;
        m.kb_vz += skz;
        m.kb_vy = 0.36;
        m.vx += skx;
        m.vz += skz;
    }
    let xp = damage_mob(s, mob_idx, eff_dmg);
    // Re-index by mob_idx: damage_mob may push Slime/Magma split children and reallocate s.mobs.
    if mob_idx < 0 || mob_idx >= s.mobs.len { return xp, true, true; }
    let alive_after = s.mobs[mob_idx].alive;
    if alive_after {
        if in_iframe {
            s.mobs[mob_idx].hurt_ticks = prev_hurt_ticks;
        }
        if cannot_self_anger {
            s.mobs[mob_idx].provoked = false;
        }
    }
    return xp, true, !alive_after;
}

fn damage_mob_with_kb(s: Store&, mob_idx: i64, dmg: f32, kb_x: f64, kb_z: f64) -> i32, bool, bool {
    return damage_mob_by_attacker(s, mob_idx, -1, dmg, kb_x, kb_z);
}

// Vanilla Java 26.3 AbstractCubeMob.getSplitCount(): 2 + random.nextInt(3) -> [2, 4].
fn slime_split_count(r: rng&) -> i32 {
    return 2 + (r.rand_int(3) as i32);
}

// Apply damage to a mob; triggers passive panic, neutral retaliation, hurt/death sounds, and Slime/MagmaCube split.
fn damage_mob(s: Store&, mob_idx: i64, dmg: f32) -> i32 {
    if mob_idx < 0 || mob_idx >= s.mobs.len { return 0; }
    if !is_finite(dmg) || dmg < 0.0 { return 0; }
    let m .= s.mobs[mob_idx];
    if !m.alive { return 0; }
    if !is_finite(m.health) { m.health = 0.0; }
    let sp = m.species;
    let is_generic = sp == MOB_VANILLA_GENERIC;
    let def = def_by_id(sp);
    m.health -= dmg;
    m.hurt_ticks = 10;
    if !is_generic && !def.hostile && !def.neutral {
        m.panic_ticks = PANIC_DURATION_TICKS;
        m.ai_state = AIState.Flee;
        // Mirror Go PanicGoal.Start(): clear existing wander timer & path so flee_from picks a fresh heading immediately.
        m.walk_ticks = 0;
        m.stuck_ticks = 0;
        release_mob_path(s, mob_idx);
    } else if !is_generic && (def.neutral || def.aggressive_at_night || def.aggressive_unless_gold || def.aggravated_by_gaze) {
        m.provoked = true;
        if m.hurt_by_entity_id >= 0 {
            m.target_entity_id = m.hurt_by_entity_id;
        }
    }
    if !is_finite(m.health) || m.health <= 0.0 {
        m.health = 0.0;
        m.alive = false;
        m.despawn = true;
        release_mob_path(s, mob_idx);
        m.death_anim_ticks = DEATH_ANIM_TICKS;
        m.death_notified = false;
        m.provoked = false;
        m.anger_target_id = -1;
        m.target_entity_id = -1;
        m.fuse_progress = 0;
        m.rider_entity_id = -1;
        m.love_ticks = 0;
        let m_size = m.size;
        let m_baby = m.baby;
        let m_vid = m.vanilla_entity_id;
        if !is_generic {
            push_sound(s, m, def, sound::SoundKind.Death, 1.0, mob_voice_pitch());
        }
        if !is_generic && def.split_on_death && m_size > 1 {
            // Preserve deterministic 2-child split contract (tests/test_entity.goose:898,
            // tests/test_vanilla_parity.goose:3064,3073) with Vanilla AbstractCubeMob.remove() offsets.
            let child_sz = m_size / 2;
            let half_w = (0.52 * m_size) * 0.5;
            let cx = m.x;
            let cy = m.y + 0.5;
            let cz = m.z;
            let cdim = m.dim;
            for k in 2 {
                let off_x = ((k % 2) - 0.5) * half_w;
                let off_z = ((k / 2) - 0.5) * half_w;
                let _ = spawn_with_options_dim(s, sp, cx + off_x, cy, cz + off_z, child_sz, false, cdim);
            }
        }
        if is_generic {
            return vanilla_entity_xp_drop(m_vid);
        }
        if sp == MOB_SLIME || sp == MOB_MAGMA_CUBE {
            // Vanilla Slime.setSize / MagmaCube.setSize: xpReward = size (1, 2, 4).
            return if m_size > 0 { m_size } else { 1 };
        }
        if m_baby {
            // Vanilla Zombie.getBaseExperienceReward: (int)(xpReward * 2.5) = 12; baby animals drop 0.
            if sp == MOB_ZOMBIE || sp == MOB_HUSK || sp == MOB_ZOMBIE_VILLAGER
                || sp == MOB_DROWNED || sp == MOB_ZOMBIFIED_PIGLIN {
                return (def.xp_drop * 2.5) as i32;
            }
            return 0;
        }
        return def.xp_drop;
    }
    if !is_generic {
        push_sound(s, m, def, sound::SoundKind.Hurt, 1.0, mob_voice_pitch());
    }
    return 0;
}

// --- Piglin Bartering & Guard Aggro + Wolf Taming Wiring ---

fn give_piglin_gold(s: Store&, mob_idx: i64, item_id: u16) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    let m .= s.mobs[mob_idx];
    if m.species != MOB_PIGLIN || m.baby { return false; }
    var ps = piglin::PiglinState {
        id:            m.entity_id,
        x:             m.x,
        y:             m.y,
        z:             m.z,
        is_baby:       m.baby,
        admiring_gold: m.admiring_gold,
        admire_ticks:  m.admire_ticks,
        barters_done:  m.barters_done,
    };
    if !piglin::give_gold_ingot(ps, item_id) { return false; }
    m.admiring_gold = ps.admiring_gold;
    m.admire_ticks = ps.admire_ticks;
    return true;
}

fn notify_piglin_block_break_dim(s: Store&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:], dim: i32) -> i32 {
    if player_id < 0 || player_id > 2147483647 || !mlc_coords_finite(bx, by, bz) { return 0; }
    let pid = player_id as i32;
    var angered: i32 = 0;
    for i in s.mobs.len {
        let m .= s.mobs[i];
        if !m.alive || m.species != MOB_PIGLIN || m.baby || m.dim != dim { continue; }
        var ps = piglin::PiglinState { id: m.entity_id, x: m.x, y: m.y, z: m.z, is_baby: m.baby };
        if piglin::on_player_break_block(ps, player_id, bx, by, bz, block_name) {
            m.provoked = true;
            m.anger_target_id = pid;
            m.target_entity_id = pid;
            m.anger_expire_tick = m.ai_tick + NEUTRAL_ANGER_TICKS;
            angered++;
        }
    }
    return angered;
}

fn notify_piglin_block_break(s: Store&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:]) -> i32 {
    return notify_piglin_block_break_dim(s, player_id, bx, by, bz, block_name, world::DIM_OVERWORLD);
}

fn notify_piglin_container_open_dim(s: Store&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:], dim: i32) -> i32 {
    if player_id < 0 || player_id > 2147483647 || !mlc_coords_finite(bx, by, bz) { return 0; }
    let pid = player_id as i32;
    var angered: i32 = 0;
    for i in s.mobs.len {
        let m .= s.mobs[i];
        if !m.alive || m.species != MOB_PIGLIN || m.baby || m.dim != dim { continue; }
        var ps = piglin::PiglinState { id: m.entity_id, x: m.x, y: m.y, z: m.z, is_baby: m.baby };
        if piglin::on_player_open_container(ps, player_id, bx, by, bz, block_name) {
            m.provoked = true;
            m.anger_target_id = pid;
            m.target_entity_id = pid;
            m.anger_expire_tick = m.ai_tick + NEUTRAL_ANGER_TICKS;
            angered++;
        }
    }
    return angered;
}

fn notify_piglin_container_open(s: Store&, player_id: i64, bx: f64, by: f64, bz: f64, block_name: const u8[:]) -> i32 {
    return notify_piglin_container_open_dim(s, player_id, bx, by, bz, block_name, world::DIM_OVERWORLD);
}

fn try_tame_wolf_in_store(s: Store&, mob_idx: i64, player_id: i64, r: rng&) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    if player_id <= 0 || player_id > 2147483647 { return false; }
    let m .= s.mobs[mob_idx];
    if m.species != MOB_WOLF || m.tamed || m.provoked || m.anger_target_id >= 0 { return false; }
    var tw = TamedWolf { tamed: m.tamed, sitting: m.sitting, owner_id: m.owner_entity_id, health: m.health, max_health: m.max_health };
    if !try_tame_wolf(tw, player_id, r) { return false; }
    m.tamed = true;
    m.sitting = tw.sitting;
    m.owner_entity_id = player_id as i32;
    m.max_health = tw.max_health;
    m.health = tw.health;
    m.persistence_required = true;
    m.provoked = false;
    m.anger_target_id = -1;
    m.target_entity_id = -1;
    m.hurt_by_entity_id = -1;
    return true;
}
