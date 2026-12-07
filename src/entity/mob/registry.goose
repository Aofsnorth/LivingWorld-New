// 30-Species Mob Registry, lookup helpers, eye height, and hitbox sizing.
//
// Invariants:
// - `species_to_id` and `species_from_id` form a total bijection over all `MobSpecies` variants;
//   unknown numeric IDs fall back deterministically to `MobSpecies.Cow` (`MOB_COW`).
// - `normalize_mob_name` strips ASCII whitespace, lowercases, normalizes `-`/` ` to `_`, and
//   strips an optional `minecraft:` namespace prefix within a 64-byte inline cap.
namespace mob;

import std;
import entity.mob.types;

// --- Complete 30-Species Registry (all 24 Go LivingWorld species + 4 legacy extras) ---

import entity.mob.registry_defs;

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
        SnowGolem => MOB_SNOW_GOLEM,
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
        MOB_SNOW_GOLEM => MobSpecies.SnowGolem,
        _ => MobSpecies.Cow,
    };
}

fn normalize_mob_name(raw: const u8[:]) -> u8[..64] {
    var start: i64 = 0;
    var end:   i64 = raw.len;
    while start < end && (raw[start] == ' ' || raw[start] == '\t' || raw[start] == '\r' || raw[start] == '\n') {
        start++;
    }
    while end > start && end <= raw.len && (raw[end - 1] == ' ' || raw[end - 1] == '\t' || raw[end - 1] == '\r' || raw[end - 1] == '\n') {
        end--;
    }
    var lowered: u8[..64] = "";
    var i = start;
    while i < end && i < raw.len && lowered.len < 64 {
        var c = raw[i];
        if c >= 'A' && c <= 'Z' {
            c = c + 32;
        } else if c == '-' || c == ' ' {
            c = '_';
        }
        lowered.push(c);
        i++;
    }
    if lowered.len >= 10 && lowered[0..10] == "minecraft:" {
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
    if norm == "snow_golem" || norm == "snowgolem" || norm == "snowman" { return MOB_SNOW_GOLEM, true; }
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
        MOB_SNOW_GOLEM => "snow_golem",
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
        MOB_SNOW_GOLEM => MobKind.IronGolem,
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
        _ => MobKind.Cow,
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

fn mreg_slime_size(size: u8) -> f64 {
    if size == 0 { return 1.0; }
    if size > 127 { return 127.0; }
    return size;
}

// Effective eye height accounting for Slime/MagmaCube size and Baby scaling.
fn mob_eye_height(m: MobEntity&, def: MobDef) -> f64 {
    var h = def.eye_height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = mreg_slime_size(m.size);
        // Vanilla: eyeHeight = 0.625 * (0.52 * size) = 0.325 * size.
        h = 0.325 * sz;
    }
    if m.baby { h *= 0.5; }
    return h;
}

fn mob_hitbox_size(m: MobEntity&, def: MobDef) -> f64, f64 {
    var w = def.width;
    var h = def.height;
    if m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE {
        let sz = mreg_slime_size(m.size);
        w = 0.52 * sz;
        h = 0.52 * sz;
    }
    if m.baby {
        w *= 0.5;
        h *= 0.5;
    }
    return w, h;
}
