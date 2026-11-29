// 28-Species Mob Registry, lookup helpers, eye height, and hitbox sizing.
namespace mob;

import std;
import entity.mob.types;

// --- Complete 28-Species Registry (all 24 Go LivingWorld species + 4 legacy extras) ---

fn def_by_id(species_id: u8) -> MobDef {
    return match species_id {
        MOB_COW => MobDef {
            species_id: MOB_COW, name: "minecraft:cow", max_health: 10.0,
            width:      0.9, height: 1.4, eye_height: 1.05,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
        MOB_PIG => MobDef {
            species_id: MOB_PIG, name: "minecraft:pig", max_health: 10.0,
            width:      0.9, height: 0.9, eye_height: 0.77,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:carrot", xp_drop: 2,
        },
        MOB_SHEEP => MobDef {
            species_id: MOB_SHEEP, name: "minecraft:sheep", max_health: 8.0,
            width:      0.9, height: 1.3, eye_height: 0.77,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
        MOB_CHICKEN => MobDef {
            species_id: MOB_CHICKEN, name: "minecraft:chicken", max_health: 4.0,
            width:      0.4, height: 0.7, eye_height: 0.64,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat_seeds", xp_drop: 2,
        },
        MOB_ZOMBIE => MobDef {
            species_id:        MOB_ZOMBIE, name: "minecraft:zombie", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: true, breaks_doors: true, baby_chance: 0.05, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_HUSK => MobDef {
            species_id:        MOB_HUSK, name: "minecraft:husk", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: false, breaks_doors: true, baby_chance: 0.05,
            on_hit_effect:     player::EFFECT_HUNGER, on_hit_effect_amp: 0, on_hit_effect_ticks: 280,
            xp_drop:           5, is_undead: true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_ZOMBIE_VILLAGER => MobDef {
            species_id:        MOB_ZOMBIE_VILLAGER, name: "minecraft:zombie_villager", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            burns_in_daylight: true, breaks_doors: true, baby_chance: 0.05, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_DROWNED => MobDef {
            species_id:        MOB_DROWNED, name: "minecraft:drowned", max_health: 20.0,
            width:             0.6, height: 1.95, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 35.0,
            has_ranged:        true, ranged_proj_kind: RANGED_TRIDENT, ranged_warmup_ticks: 20,
            burns_in_daylight: true, breaks_doors: true, baby_chance: 0.05,
            movement_mode:     MOVE_SWIM, xp_drop: 5,
            is_undead:         true, is_aquatic: true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_SKELETON => MobDef {
            species_id:        MOB_SKELETON, name: "minecraft:skeleton", max_health: 20.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_STRAY => MobDef {
            species_id:        MOB_STRAY, name: "minecraft:stray", max_health: 20.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW_SLOWNESS, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_BOGGED => MobDef {
            species_id:        MOB_BOGGED, name: "minecraft:bogged", max_health: 16.0,
            width:             0.6, height: 1.99, eye_height: 1.74,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.25, chase_speed: 0.35,
            attack_dmg:        2.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged:        true, ranged_proj_kind: RANGED_ARROW_POISON, ranged_warmup_ticks: 20,
            burns_in_daylight: true, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_WITHER_SKELETON => MobDef {
            species_id:    MOB_WITHER_SKELETON, name: "minecraft:wither_skeleton", max_health: 20.0,
            width:         0.7, height: 2.4, eye_height: 2.1,
            hostile:       true, neutral: false, move_speed: 0.40, wander_speed: 0.25, chase_speed: 0.40,
            attack_dmg:    4.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            fire_immune:   true, burns_in_daylight: false,
            on_hit_effect: player::EFFECT_WITHER, on_hit_effect_amp: 0, on_hit_effect_ticks: 200,
            xp_drop:       5, is_undead: true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_CREEPER => MobDef {
            species_id:    MOB_CREEPER, name: "minecraft:creeper", max_health: 20.0,
            width:         0.6, height: 1.7, eye_height: 1.445,
            hostile:       true, neutral: false, move_speed: 0.35, wander_speed: 0.20, chase_speed: 0.35,
            attack_dmg:    12.0, attack_range_sq: 4.0, attack_cooldown: 30, follow_range: 16.0,
            has_explosion: true, fuse_ticks: 30, explosion_power: 3.0, explosion_radius: 3.0,
            xp_drop:       5, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_SPIDER => MobDef {
            species_id:          MOB_SPIDER, name: "minecraft:spider", max_health: 16.0,
            width:               1.4, height: 0.9, eye_height: 0.65,
            hostile:             true, neutral: false, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:          2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            aggressive_at_night: true, movement_mode: MOVE_CLIMB, xp_drop: 5,
            is_arthropod:        true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_CAVE_SPIDER => MobDef {
            species_id:    MOB_CAVE_SPIDER, name: "minecraft:cave_spider", max_health: 12.0,
            width:         0.7, height: 0.5, eye_height: 0.45,
            hostile:       true, neutral: false, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:    2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            movement_mode: MOVE_CLIMB,
            on_hit_effect: player::EFFECT_POISON, on_hit_effect_amp: 0, on_hit_effect_ticks: 140,
            xp_drop:       5, is_arthropod: true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_ENDERMAN => MobDef {
            species_id:      MOB_ENDERMAN, name: "minecraft:enderman", max_health: 40.0,
            width:           0.6, height: 2.9, eye_height: 2.55,
            hostile:         false, neutral: true, move_speed: 0.45, wander_speed: 0.30, chase_speed: 0.45,
            attack_dmg:      7.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 64.0,
            water_sensitive: true, aggravated_by_gaze: true, xp_drop: 5,
            spawn_cat:       SPAWN_CAT_HOSTILE,
        },
        MOB_SLIME => MobDef {
            species_id:     MOB_SLIME, name: "minecraft:slime", max_health: 16.0,
            width:          1.04, height: 1.04, eye_height: 0.7,
            hostile:        true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:     2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            split_on_death: true, no_knockback: true, movement_mode: MOVE_HOP, default_size: 2, xp_drop: 4,
            spawn_cat:      SPAWN_CAT_HOSTILE,
        },
        MOB_MAGMA_CUBE => MobDef {
            species_id:     MOB_MAGMA_CUBE, name: "minecraft:magma_cube", max_health: 16.0,
            width:          1.04, height: 1.04, eye_height: 0.7,
            hostile:        true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:     3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            split_on_death: true, fire_immune: true, no_knockback: true, movement_mode: MOVE_HOP, default_size: 2, xp_drop: 4,
            spawn_cat:      SPAWN_CAT_HOSTILE,
        },
        MOB_WITCH => MobDef {
            species_id: MOB_WITCH, name: "minecraft:witch", max_health: 26.0,
            width:      0.6, height: 1.95, eye_height: 1.62,
            hostile:    true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg: 0.0, attack_range_sq: 225.0, attack_cooldown: 40, follow_range: 16.0,
            has_ranged: true, ranged_proj_kind: RANGED_SPLASH_POTION, ranged_warmup_ticks: 20,
            xp_drop:    5, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_PHANTOM => MobDef {
            species_id:        MOB_PHANTOM, name: "minecraft:phantom", max_health: 20.0,
            width:             0.9, height: 0.5, eye_height: 0.175,
            hostile:           true, neutral: false, move_speed: 0.35, wander_speed: 0.18, chase_speed: 0.35,
            attack_dmg:        3.0, attack_range_sq: 9.0, attack_cooldown: 20, follow_range: 20.0,
            burns_in_daylight: true, movement_mode: MOVE_FLY, xp_drop: 5,
            is_undead:         true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_BLAZE => MobDef {
            species_id:      MOB_BLAZE, name: "minecraft:blaze", max_health: 20.0,
            width:           0.6, height: 1.8, eye_height: 1.53,
            hostile:         true, neutral: false, move_speed: 0.30, wander_speed: 0.20, chase_speed: 0.30,
            attack_dmg:      3.0, attack_range_sq: 225.0, attack_cooldown: 20, follow_range: 16.0,
            has_ranged:      true, ranged_proj_kind: RANGED_SMALL_FIREBALL, ranged_warmup_ticks: 10,
            fireball_radius: 1.0, fireball_damage: 2.5, fire_immune: true, water_sensitive: true,
            movement_mode:   MOVE_FLY, xp_drop: 10, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_GHAST => MobDef {
            species_id:      MOB_GHAST, name: "minecraft:ghast", max_health: 10.0,
            width:           4.0, height: 4.0, eye_height: 2.6,
            hostile:         true, neutral: false, move_speed: 0.15, wander_speed: 0.10, chase_speed: 0.15,
            attack_dmg:      3.0, attack_range_sq: 1600.0, attack_cooldown: 40, follow_range: 64.0,
            has_ranged:      true, ranged_proj_kind: RANGED_LARGE_FIREBALL, ranged_warmup_ticks: 40,
            fireball_radius: 3.0, fireball_damage: 6.0, fire_immune: true, movement_mode: MOVE_HOVER, xp_drop: 10,
            spawn_cat:       SPAWN_CAT_HOSTILE,
        },
        MOB_PIGLIN => MobDef {
            species_id:             MOB_PIGLIN, name: "minecraft:piglin", max_health: 16.0,
            width:                  0.6, height: 1.95, eye_height: 1.74,
            hostile:                true, neutral: false, move_speed: 0.35, wander_speed: 0.20, chase_speed: 0.35,
            attack_dmg:             3.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            aggressive_unless_gold: true, xp_drop: 5, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_ZOMBIFIED_PIGLIN => MobDef {
            species_id:  MOB_ZOMBIFIED_PIGLIN, name: "minecraft:zombified_piglin", max_health: 20.0,
            width:       0.6, height: 1.95, eye_height: 1.74,
            hostile:     false, neutral: true, move_speed: 0.35, wander_speed: 0.23, chase_speed: 0.35,
            attack_dmg:  8.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 35.0,
            fire_immune: true, burns_in_daylight: false, baby_chance: 0.05, xp_drop: 5,
            is_undead:   true, spawn_cat: SPAWN_CAT_HOSTILE,
        },
        MOB_IRON_GOLEM => MobDef {
            species_id:   MOB_IRON_GOLEM, name: "minecraft:iron_golem", max_health: 100.0,
            width:        1.4, height: 2.7, eye_height: 2.3,
            hostile:      false, neutral: true, move_speed: 0.40, wander_speed: 0.20, chase_speed: 0.40,
            attack_dmg:   6.0, attack_range_sq: 9.0, attack_cooldown: 20, follow_range: 16.0,
            throw_damage: 4.0, can_float: false, xp_drop: 0,
        },
        // Legacy extras preserved for backwards compatibility
        MOB_WOLF => MobDef {
            species_id: MOB_WOLF, name: "minecraft:wolf", max_health: 8.0,
            width:      0.6, height: 0.85, eye_height: 0.68,
            hostile:    false, neutral: true, move_speed: 0.30, wander_speed: 0.22, chase_speed: 0.30,
            attack_dmg: 4.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0, xp_drop: 2,
        },
        MOB_VILLAGER => MobDef {
            species_id: MOB_VILLAGER, name: "minecraft:villager", max_health: 20.0,
            width:      0.6, height: 1.95, eye_height: 1.62,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.16, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 12.0, xp_drop: 0,
        },
        MOB_HORSE => MobDef {
            species_id: MOB_HORSE, name: "minecraft:horse", max_health: 22.0,
            width:      1.3965, height: 1.6, eye_height: 1.52,
            hostile:    false, neutral: false, move_speed: 0.24, wander_speed: 0.24, chase_speed: 0.24,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 12.0, xp_drop: 2,
        },
        MOB_BEE => MobDef {
            species_id:    MOB_BEE, name: "minecraft:bee", max_health: 10.0,
            width:         0.7, height: 0.6, eye_height: 0.3,
            hostile:       false, neutral: true, move_speed: 0.22, wander_speed: 0.22, chase_speed: 0.28,
            attack_dmg:    2.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            movement_mode: MOVE_FLY, xp_drop: 1, is_arthropod: true, spawn_cat: SPAWN_CAT_CREATURE,
        },
        _ => MobDef {
            species_id: MOB_COW, name: "minecraft:cow", max_health: 10.0,
            width:      0.9, height: 1.4, eye_height: 1.05,
            hostile:    false, neutral: false, move_speed: 0.20, wander_speed: 0.20, chase_speed: 0.20,
            attack_dmg: 0.0, attack_range_sq: 4.0, attack_cooldown: 20, follow_range: 16.0,
            food_item:  "minecraft:wheat", xp_drop: 2,
        },
    };
}

fn species_to_id(sp: MobSpecies) -> u8 {
    return match sp {
        Cow => MOB_COW,
        Pig => MOB_PIG,
        Sheep => MOB_SHEEP,
        Zombie => MOB_ZOMBIE,
        Skeleton => MOB_SKELETON,
        Creeper => MOB_CREEPER,
        Chicken => MOB_CHICKEN,
        Wolf => MOB_WOLF,
        Villager => MOB_VILLAGER,
        IronGolem => MOB_IRON_GOLEM,
        Horse => MOB_HORSE,
        Bee => MOB_BEE,
        Spider => MOB_SPIDER,
        Enderman => MOB_ENDERMAN,
        Slime => MOB_SLIME,
        Blaze => MOB_BLAZE,
        Ghast => MOB_GHAST,
        Piglin => MOB_PIGLIN,
        Husk => MOB_HUSK,
        ZombieVillager => MOB_ZOMBIE_VILLAGER,
        Drowned => MOB_DROWNED,
        Stray => MOB_STRAY,
        Bogged => MOB_BOGGED,
        WitherSkeleton => MOB_WITHER_SKELETON,
        CaveSpider => MOB_CAVE_SPIDER,
        MagmaCube => MOB_MAGMA_CUBE,
        Witch => MOB_WITCH,
        Phantom => MOB_PHANTOM,
        ZombifiedPiglin => MOB_ZOMBIFIED_PIGLIN,
    };
}

fn species_from_id(id: u8) -> MobSpecies {
    return match id {
        MOB_COW => MobSpecies.Cow,
        MOB_PIG => MobSpecies.Pig,
        MOB_SHEEP => MobSpecies.Sheep,
        MOB_ZOMBIE => MobSpecies.Zombie,
        MOB_SKELETON => MobSpecies.Skeleton,
        MOB_CREEPER => MobSpecies.Creeper,
        MOB_CHICKEN => MobSpecies.Chicken,
        MOB_WOLF => MobSpecies.Wolf,
        MOB_VILLAGER => MobSpecies.Villager,
        MOB_IRON_GOLEM => MobSpecies.IronGolem,
        MOB_HORSE => MobSpecies.Horse,
        MOB_BEE => MobSpecies.Bee,
        MOB_SPIDER => MobSpecies.Spider,
        MOB_ENDERMAN => MobSpecies.Enderman,
        MOB_SLIME => MobSpecies.Slime,
        MOB_BLAZE => MobSpecies.Blaze,
        MOB_GHAST => MobSpecies.Ghast,
        MOB_PIGLIN => MobSpecies.Piglin,
        MOB_HUSK => MobSpecies.Husk,
        MOB_ZOMBIE_VILLAGER => MobSpecies.ZombieVillager,
        MOB_DROWNED => MobSpecies.Drowned,
        MOB_STRAY => MobSpecies.Stray,
        MOB_BOGGED => MobSpecies.Bogged,
        MOB_WITHER_SKELETON => MobSpecies.WitherSkeleton,
        MOB_CAVE_SPIDER => MobSpecies.CaveSpider,
        MOB_MAGMA_CUBE => MobSpecies.MagmaCube,
        MOB_WITCH => MobSpecies.Witch,
        MOB_PHANTOM => MobSpecies.Phantom,
        MOB_ZOMBIFIED_PIGLIN => MobSpecies.ZombifiedPiglin,
        _ => MobSpecies.Cow,
    };
}

fn normalize_mob_name(raw: const u8[:]) -> u8[..64] {
    var start: i64 = 0;
    var end:   i64 = raw.len;
    while start < end && (raw[start] == ' ' || raw[start] == '\t' || raw[start] == '\r' || raw[start] == '\n') {
        start++;
    }
    while end > start && (raw[end - 1] == ' ' || raw[end - 1] == '\t' || raw[end - 1] == '\r' || raw[end - 1] == '\n') {
        end--;
    }
    var lowered: u8[..64] = "";
    var i = start;
    while i < end && lowered.len < 64 {
        var c = raw[i];
        if c >= 'A' && c <= 'Z' {
            c = c + 32;
        } else if c == '-' || c == ' ' {
            c = '_';
        }
        lowered.push(c);
        i++;
    }
    if lowered.len > 10 && lowered[0..10] == "minecraft:" {
        var stripped: u8[..64] = "";
        var j:        i64      = 10;
        while j < lowered.len {
            stripped.push(lowered[j]);
            j++;
        }
        return stripped;
    }
    return lowered;
}

fn resolve_species_from_name(name: const u8[:]) -> u8, bool {
    let norm = normalize_mob_name(name);
    if norm == "cow" { return MOB_COW, true; }
    if norm == "pig" { return MOB_PIG, true; }
    if norm == "sheep" { return MOB_SHEEP, true; }
    if norm == "chicken" { return MOB_CHICKEN, true; }
    if norm == "zombie" { return MOB_ZOMBIE, true; }
    if norm == "husk" { return MOB_HUSK, true; }
    if norm == "zombie_villager" || norm == "zombievillager" { return MOB_ZOMBIE_VILLAGER, true; }
    if norm == "drowned" { return MOB_DROWNED, true; }
    if norm == "skeleton" { return MOB_SKELETON, true; }
    if norm == "stray" { return MOB_STRAY, true; }
    if norm == "bogged" { return MOB_BOGGED, true; }
    if norm == "wither_skeleton" || norm == "witherskeleton" { return MOB_WITHER_SKELETON, true; }
    if norm == "creeper" { return MOB_CREEPER, true; }
    if norm == "spider" { return MOB_SPIDER, true; }
    if norm == "cave_spider" || norm == "cavespider" { return MOB_CAVE_SPIDER, true; }
    if norm == "enderman" || norm == "ender_man" { return MOB_ENDERMAN, true; }
    if norm == "slime" { return MOB_SLIME, true; }
    if norm == "magma_cube" || norm == "magmacube" || norm == "lava_slime" { return MOB_MAGMA_CUBE, true; }
    if norm == "witch" { return MOB_WITCH, true; }
    if norm == "phantom" { return MOB_PHANTOM, true; }
    if norm == "blaze" { return MOB_BLAZE, true; }
    if norm == "ghast" { return MOB_GHAST, true; }
    if norm == "piglin" { return MOB_PIGLIN, true; }
    if norm == "zombified_piglin" || norm == "zombifiedpiglin" || norm == "zombie_pigman" || norm == "pig_zombie" || norm == "pigzombie" {
        return MOB_ZOMBIFIED_PIGLIN, true;
    }
    if norm == "iron_golem" || norm == "irongolem" || norm == "villager_golem" || norm == "golem" { return MOB_IRON_GOLEM, true; }
    if norm == "wolf" { return MOB_WOLF, true; }
    if norm == "villager" { return MOB_VILLAGER, true; }
    if norm == "horse" { return MOB_HORSE, true; }
    if norm == "bee" { return MOB_BEE, true; }
    return MOB_COW, false;
}

fn canonical_short_name(species_id: u8) -> const u8[:] {
    return match species_id {
        MOB_COW => "cow",
        MOB_PIG => "pig",
        MOB_SHEEP => "sheep",
        MOB_CHICKEN => "chicken",
        MOB_ZOMBIE => "zombie",
        MOB_HUSK => "husk",
        MOB_ZOMBIE_VILLAGER => "zombie_villager",
        MOB_DROWNED => "drowned",
        MOB_SKELETON => "skeleton",
        MOB_STRAY => "stray",
        MOB_BOGGED => "bogged",
        MOB_WITHER_SKELETON => "wither_skeleton",
        MOB_CREEPER => "creeper",
        MOB_SPIDER => "spider",
        MOB_CAVE_SPIDER => "cave_spider",
        MOB_ENDERMAN => "enderman",
        MOB_SLIME => "slime",
        MOB_MAGMA_CUBE => "magma_cube",
        MOB_WITCH => "witch",
        MOB_PHANTOM => "phantom",
        MOB_BLAZE => "blaze",
        MOB_GHAST => "ghast",
        MOB_PIGLIN => "piglin",
        MOB_ZOMBIFIED_PIGLIN => "zombified_piglin",
        MOB_IRON_GOLEM => "iron_golem",
        MOB_WOLF => "wolf",
        MOB_VILLAGER => "villager",
        MOB_HORSE => "horse",
        MOB_BEE => "bee",
        _ => "cow",
    };
}

fn is_hostile_mob(species_id: u8) -> bool {
    let def = def_by_id(species_id);
    return def.hostile || def.spawn_cat == SPAWN_CAT_HOSTILE;
}

fn species_from_name(name: const u8[:]) -> u8 {
    let sp, ok = resolve_species_from_name(name);
    return if ok { sp } else { MOB_COW };
}

fn kind_from_id(kind_id: u8) -> MobKind {
    return match kind_id {
        MOB_COW => MobKind.Cow,
        MOB_PIG => MobKind.Pig,
        MOB_SHEEP => MobKind.Sheep,
        MOB_ZOMBIE => MobKind.Zombie,
        MOB_SKELETON => MobKind.Skeleton,
        MOB_CREEPER => MobKind.Creeper,
        MOB_CHICKEN => MobKind.Chicken,
        MOB_WOLF => MobKind.Wolf,
        MOB_VILLAGER => MobKind.Villager,
        MOB_IRON_GOLEM => MobKind.IronGolem,
        MOB_HORSE => MobKind.Horse,
        MOB_BEE => MobKind.Bee,
        MOB_SPIDER => MobKind.Spider,
        MOB_ENDERMAN => MobKind.Enderman,
        MOB_SLIME => MobKind.Slime,
        MOB_BLAZE => MobKind.Blaze,
        MOB_GHAST => MobKind.Ghast,
        MOB_PIGLIN => MobKind.Piglin,
        MOB_HUSK => MobKind.Zombie,
        MOB_ZOMBIE_VILLAGER => MobKind.Zombie,
        MOB_DROWNED => MobKind.Zombie,
        MOB_STRAY => MobKind.Skeleton,
        MOB_BOGGED => MobKind.Skeleton,
        MOB_WITHER_SKELETON => MobKind.Skeleton,
        MOB_CAVE_SPIDER => MobKind.Spider,
        MOB_MAGMA_CUBE => MobKind.Slime,
        MOB_WITCH => MobKind.Villager,
        MOB_PHANTOM => MobKind.Blaze,
        MOB_ZOMBIFIED_PIGLIN => MobKind.Piglin,
        _ => MobKind.Piglin,
    };
}

fn kind_to_id(k: MobKind) -> u8 {
    return match k {
        Cow => MOB_COW,
        Pig => MOB_PIG,
        Sheep => MOB_SHEEP,
        Zombie => MOB_ZOMBIE,
        Skeleton => MOB_SKELETON,
        Creeper => MOB_CREEPER,
        Chicken => MOB_CHICKEN,
        Wolf => MOB_WOLF,
        Villager => MOB_VILLAGER,
        IronGolem => MOB_IRON_GOLEM,
        Horse => MOB_HORSE,
        Bee => MOB_BEE,
        Spider => MOB_SPIDER,
        Enderman => MOB_ENDERMAN,
        Slime => MOB_SLIME,
        Blaze => MOB_BLAZE,
        Ghast => MOB_GHAST,
        Piglin => MOB_PIGLIN,
    };
}

fn mob_def(k: MobKind) -> MobDef {
    return def_by_id(kind_to_id(k));
}

fn def_for_species(sp: MobSpecies) -> MobDef {
    return def_by_id(species_to_id(sp));
}

fn def_by_name(name: const u8[:]) -> MobDef {
    return def_by_id(species_from_name(name));
}

fn mob_entity_def(m: MobEntity&) -> MobDef {
    return def_by_id(m.species);
}

fn is_undead(species_id: u8) -> bool {
    return def_by_id(species_id).is_undead;
}

fn is_arthropod(species_id: u8) -> bool {
    return def_by_id(species_id).is_arthropod;
}

fn is_aquatic(species_id: u8) -> bool {
    return def_by_id(species_id).is_aquatic;
}

fn spawn_category(species_id: u8) -> u8 {
    return def_by_id(species_id).spawn_cat;
}

// Effective eye height accounting for Slime/MagmaCube size and Baby scaling.
fn mob_eye_height(m: MobEntity&, def: MobDef) -> f64 {
    var h = def.eye_height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = if m.size > 0 { m.size as f64 } else { 1.0 };
        h = 0.7 * sz;
    }
    if m.baby { h *= 0.5; }
    return h;
}

fn mob_hitbox_size(m: MobEntity&, def: MobDef) -> f64, f64 {
    var w = def.width;
    var h = def.height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = if m.size > 0 { m.size as f64 } else { 1.0 };
        w = 0.52 * sz;
        h = 0.52 * sz;
    }
    if m.baby {
        w *= 0.5;
        h *= 0.5;
    }
    return w, h;
}
