// 28-Species Mob Registry, lookup helpers, eye height, and hitbox sizing.
//
// Invariants:
// - `species_to_id` and `species_from_id` form a total bijection over all `MobSpecies` variants;
//   unknown numeric IDs fall back deterministically to `MobSpecies.Cow` (`MOB_COW`).
// - `normalize_mob_name` strips ASCII whitespace, lowercases, normalizes `-`/` ` to `_`, and
//   strips an optional `minecraft:` namespace prefix within a 64-byte inline cap.
namespace mob;

import std;
import entity.mob.types;

// --- Complete 28-Species Registry (all 24 Go LivingWorld species + 4 legacy extras) ---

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

// --- Vanilla Java 26.3 (Protocol 777) Complete 161-Entry Entity Type Registry ---
fn species_to_vanilla_entity_id(species_id: u8) -> i32 {
    return match species_id {
        MOB_COW => 30,
        MOB_PIG => 101,
        MOB_SHEEP => 114,
        MOB_CHICKEN => 26,
        MOB_ZOMBIE => 154,
        MOB_HUSK => 68,
        MOB_ZOMBIE_VILLAGER => 157,
        MOB_DROWNED => 39,
        MOB_SKELETON => 118,
        MOB_STRAY => 131,
        MOB_BOGGED => 16,
        MOB_WITHER_SKELETON => 150,
        MOB_CREEPER => 32,
        MOB_SPIDER => 127,
        MOB_CAVE_SPIDER => 22,
        MOB_ENDERMAN => 42,
        MOB_SLIME => 120,
        MOB_MAGMA_CUBE => 81,
        MOB_WITCH => 148,
        MOB_PHANTOM => 100,
        MOB_BLAZE => 14,
        MOB_GHAST => 58,
        MOB_PIGLIN => 102,
        MOB_ZOMBIFIED_PIGLIN => 158,
        MOB_IRON_GOLEM => 71,
        MOB_SNOW_GOLEM => 124,
        MOB_WOLF => 152,
        MOB_VILLAGER => 143,
        MOB_HORSE => 67,
        MOB_BEE => 11,
        _ => 30,
    };
}

fn vanilla_entity_id_to_species(vanilla_id: i32) -> u8 {
    return match vanilla_id {
        30 => MOB_COW,
        101 => MOB_PIG,
        114 => MOB_SHEEP,
        26 => MOB_CHICKEN,
        154 => MOB_ZOMBIE,
        68 => MOB_HUSK,
        157 => MOB_ZOMBIE_VILLAGER,
        39 => MOB_DROWNED,
        118 => MOB_SKELETON,
        131 => MOB_STRAY,
        16 => MOB_BOGGED,
        150 => MOB_WITHER_SKELETON,
        32 => MOB_CREEPER,
        127 => MOB_SPIDER,
        22 => MOB_CAVE_SPIDER,
        42 => MOB_ENDERMAN,
        120 => MOB_SLIME,
        81 => MOB_MAGMA_CUBE,
        148 => MOB_WITCH,
        100 => MOB_PHANTOM,
        14 => MOB_BLAZE,
        58 => MOB_GHAST,
        102 => MOB_PIGLIN,
        158 => MOB_ZOMBIFIED_PIGLIN,
        71 => MOB_IRON_GOLEM,
        124 => MOB_SNOW_GOLEM,
        152 => MOB_WOLF,
        143 => MOB_VILLAGER,
        67 => MOB_HORSE,
        11 => MOB_BEE,
        _ => MOB_VANILLA_GENERIC,
    };
}

fn vanilla_entity_short_name(vanilla_id: i32) -> const u8[:] {
    return match vanilla_id {
        0 => "acacia_boat",
        1 => "acacia_chest_boat",
        2 => "allay",
        3 => "area_effect_cloud",
        4 => "armadillo",
        5 => "armor_stand",
        6 => "arrow",
        7 => "axolotl",
        8 => "bamboo_chest_raft",
        9 => "bamboo_raft",
        10 => "bat",
        11 => "bee",
        12 => "birch_boat",
        13 => "birch_chest_boat",
        14 => "blaze",
        15 => "block_display",
        16 => "bogged",
        17 => "breeze",
        18 => "breeze_wind_charge",
        19 => "camel",
        20 => "camel_husk",
        21 => "cat",
        22 => "cave_spider",
        23 => "cherry_boat",
        24 => "cherry_chest_boat",
        25 => "chest_minecart",
        26 => "chicken",
        27 => "cod",
        28 => "copper_golem",
        29 => "command_block_minecart",
        30 => "cow",
        31 => "creaking",
        32 => "creeper",
        33 => "cushion",
        34 => "dark_oak_boat",
        35 => "dark_oak_chest_boat",
        36 => "dolphin",
        37 => "donkey",
        38 => "dragon_fireball",
        39 => "drowned",
        40 => "egg",
        41 => "elder_guardian",
        42 => "enderman",
        43 => "endermite",
        44 => "ender_dragon",
        45 => "ender_pearl",
        46 => "end_crystal",
        47 => "evoker",
        48 => "evoker_fangs",
        49 => "experience_bottle",
        50 => "experience_orb",
        51 => "eye_of_ender",
        52 => "falling_block",
        53 => "fireball",
        54 => "firework_rocket",
        55 => "fox",
        56 => "frog",
        57 => "furnace_minecart",
        58 => "ghast",
        59 => "happy_ghast",
        60 => "giant",
        61 => "glow_item_frame",
        62 => "glow_squid",
        63 => "goat",
        64 => "guardian",
        65 => "hoglin",
        66 => "hopper_minecart",
        67 => "horse",
        68 => "husk",
        69 => "illusioner",
        70 => "interaction",
        71 => "iron_golem",
        72 => "item",
        73 => "item_display",
        74 => "item_frame",
        75 => "jungle_boat",
        76 => "jungle_chest_boat",
        77 => "leash_knot",
        78 => "lightning_bolt",
        79 => "llama",
        80 => "llama_spit",
        81 => "magma_cube",
        82 => "mangrove_boat",
        83 => "mangrove_chest_boat",
        84 => "mannequin",
        85 => "marker",
        86 => "minecart",
        87 => "mooshroom",
        88 => "mule",
        89 => "nautilus",
        90 => "oak_boat",
        91 => "oak_chest_boat",
        92 => "ocelot",
        93 => "ominous_item_spawner",
        94 => "painting",
        95 => "pale_oak_boat",
        96 => "pale_oak_chest_boat",
        97 => "panda",
        98 => "parched",
        99 => "parrot",
        100 => "phantom",
        101 => "pig",
        102 => "piglin",
        103 => "piglin_brute",
        104 => "pillager",
        105 => "polar_bear",
        106 => "poplar_boat",
        107 => "poplar_chest_boat",
        108 => "splash_potion",
        109 => "lingering_potion",
        110 => "pufferfish",
        111 => "rabbit",
        112 => "ravager",
        113 => "salmon",
        114 => "sheep",
        115 => "shulker",
        116 => "shulker_bullet",
        117 => "silverfish",
        118 => "skeleton",
        119 => "skeleton_horse",
        120 => "slime",
        121 => "small_fireball",
        122 => "sniffer",
        123 => "snowball",
        124 => "snow_golem",
        125 => "spawner_minecart",
        126 => "spectral_arrow",
        127 => "spider",
        128 => "spruce_boat",
        129 => "spruce_chest_boat",
        130 => "squid",
        131 => "stray",
        132 => "strider",
        133 => "sulfur_cube",
        134 => "tadpole",
        135 => "text_display",
        136 => "tnt",
        137 => "tnt_minecart",
        138 => "trader_llama",
        139 => "trident",
        140 => "tropical_fish",
        141 => "turtle",
        142 => "vex",
        143 => "villager",
        144 => "vindicator",
        145 => "wandering_trader",
        146 => "warden",
        147 => "wind_charge",
        148 => "witch",
        149 => "wither",
        150 => "wither_skeleton",
        151 => "wither_skull",
        152 => "wolf",
        153 => "zoglin",
        154 => "zombie",
        155 => "zombie_horse",
        156 => "zombie_nautilus",
        157 => "zombie_villager",
        158 => "zombified_piglin",
        159 => "player",
        160 => "fishing_bobber",
        _ => "",
    };
}

fn resolve_vanilla_entity_id(name: const u8[:]) -> i32, bool {
    let norm = normalize_mob_name(name);
    if norm == "acacia_boat" { return 0, true; }
    if norm == "acacia_chest_boat" { return 1, true; }
    if norm == "allay" { return 2, true; }
    if norm == "area_effect_cloud" { return 3, true; }
    if norm == "armadillo" { return 4, true; }
    if norm == "armor_stand" { return 5, true; }
    if norm == "arrow" { return 6, true; }
    if norm == "axolotl" { return 7, true; }
    if norm == "bamboo_chest_raft" { return 8, true; }
    if norm == "bamboo_raft" { return 9, true; }
    if norm == "bat" { return 10, true; }
    if norm == "bee" { return 11, true; }
    if norm == "birch_boat" { return 12, true; }
    if norm == "birch_chest_boat" { return 13, true; }
    if norm == "blaze" { return 14, true; }
    if norm == "block_display" { return 15, true; }
    if norm == "bogged" { return 16, true; }
    if norm == "breeze" { return 17, true; }
    if norm == "breeze_wind_charge" { return 18, true; }
    if norm == "camel" { return 19, true; }
    if norm == "camel_husk" { return 20, true; }
    if norm == "cat" { return 21, true; }
    if norm == "cave_spider" { return 22, true; }
    if norm == "cherry_boat" { return 23, true; }
    if norm == "cherry_chest_boat" { return 24, true; }
    if norm == "chest_minecart" { return 25, true; }
    if norm == "chicken" { return 26, true; }
    if norm == "cod" { return 27, true; }
    if norm == "copper_golem" { return 28, true; }
    if norm == "command_block_minecart" { return 29, true; }
    if norm == "cow" { return 30, true; }
    if norm == "creaking" { return 31, true; }
    if norm == "creeper" { return 32, true; }
    if norm == "cushion" { return 33, true; }
    if norm == "dark_oak_boat" { return 34, true; }
    if norm == "dark_oak_chest_boat" { return 35, true; }
    if norm == "dolphin" { return 36, true; }
    if norm == "donkey" { return 37, true; }
    if norm == "dragon_fireball" { return 38, true; }
    if norm == "drowned" { return 39, true; }
    if norm == "egg" { return 40, true; }
    if norm == "elder_guardian" { return 41, true; }
    if norm == "enderman" { return 42, true; }
    if norm == "endermite" { return 43, true; }
    if norm == "ender_dragon" { return 44, true; }
    if norm == "ender_pearl" { return 45, true; }
    if norm == "end_crystal" { return 46, true; }
    if norm == "evoker" { return 47, true; }
    if norm == "evoker_fangs" { return 48, true; }
    if norm == "experience_bottle" { return 49, true; }
    if norm == "experience_orb" { return 50, true; }
    if norm == "eye_of_ender" { return 51, true; }
    if norm == "falling_block" { return 52, true; }
    if norm == "fireball" { return 53, true; }
    if norm == "firework_rocket" { return 54, true; }
    if norm == "fox" { return 55, true; }
    if norm == "frog" { return 56, true; }
    if norm == "furnace_minecart" { return 57, true; }
    if norm == "ghast" { return 58, true; }
    if norm == "happy_ghast" { return 59, true; }
    if norm == "giant" { return 60, true; }
    if norm == "glow_item_frame" { return 61, true; }
    if norm == "glow_squid" { return 62, true; }
    if norm == "goat" { return 63, true; }
    if norm == "guardian" { return 64, true; }
    if norm == "hoglin" { return 65, true; }
    if norm == "hopper_minecart" { return 66, true; }
    if norm == "horse" { return 67, true; }
    if norm == "husk" { return 68, true; }
    if norm == "illusioner" { return 69, true; }
    if norm == "interaction" { return 70, true; }
    if norm == "iron_golem" { return 71, true; }
    if norm == "item" { return 72, true; }
    if norm == "item_display" { return 73, true; }
    if norm == "item_frame" { return 74, true; }
    if norm == "jungle_boat" { return 75, true; }
    if norm == "jungle_chest_boat" { return 76, true; }
    if norm == "leash_knot" { return 77, true; }
    if norm == "lightning_bolt" { return 78, true; }
    if norm == "llama" { return 79, true; }
    if norm == "llama_spit" { return 80, true; }
    if norm == "magma_cube" { return 81, true; }
    if norm == "mangrove_boat" { return 82, true; }
    if norm == "mangrove_chest_boat" { return 83, true; }
    if norm == "mannequin" { return 84, true; }
    if norm == "marker" { return 85, true; }
    if norm == "minecart" { return 86, true; }
    if norm == "mooshroom" { return 87, true; }
    if norm == "mule" { return 88, true; }
    if norm == "nautilus" { return 89, true; }
    if norm == "oak_boat" { return 90, true; }
    if norm == "oak_chest_boat" { return 91, true; }
    if norm == "ocelot" { return 92, true; }
    if norm == "ominous_item_spawner" { return 93, true; }
    if norm == "painting" { return 94, true; }
    if norm == "pale_oak_boat" { return 95, true; }
    if norm == "pale_oak_chest_boat" { return 96, true; }
    if norm == "panda" { return 97, true; }
    if norm == "parched" { return 98, true; }
    if norm == "parrot" { return 99, true; }
    if norm == "phantom" { return 100, true; }
    if norm == "pig" { return 101, true; }
    if norm == "piglin" { return 102, true; }
    if norm == "piglin_brute" { return 103, true; }
    if norm == "pillager" { return 104, true; }
    if norm == "polar_bear" { return 105, true; }
    if norm == "poplar_boat" { return 106, true; }
    if norm == "poplar_chest_boat" { return 107, true; }
    if norm == "splash_potion" { return 108, true; }
    if norm == "lingering_potion" { return 109, true; }
    if norm == "pufferfish" { return 110, true; }
    if norm == "rabbit" { return 111, true; }
    if norm == "ravager" { return 112, true; }
    if norm == "salmon" { return 113, true; }
    if norm == "sheep" { return 114, true; }
    if norm == "shulker" { return 115, true; }
    if norm == "shulker_bullet" { return 116, true; }
    if norm == "silverfish" { return 117, true; }
    if norm == "skeleton" { return 118, true; }
    if norm == "skeleton_horse" { return 119, true; }
    if norm == "slime" { return 120, true; }
    if norm == "small_fireball" { return 121, true; }
    if norm == "sniffer" { return 122, true; }
    if norm == "snowball" { return 123, true; }
    if norm == "snow_golem" { return 124, true; }
    if norm == "spawner_minecart" { return 125, true; }
    if norm == "spectral_arrow" { return 126, true; }
    if norm == "spider" { return 127, true; }
    if norm == "spruce_boat" { return 128, true; }
    if norm == "spruce_chest_boat" { return 129, true; }
    if norm == "squid" { return 130, true; }
    if norm == "stray" { return 131, true; }
    if norm == "strider" { return 132, true; }
    if norm == "sulfur_cube" { return 133, true; }
    if norm == "tadpole" { return 134, true; }
    if norm == "text_display" { return 135, true; }
    if norm == "tnt" { return 136, true; }
    if norm == "tnt_minecart" { return 137, true; }
    if norm == "trader_llama" { return 138, true; }
    if norm == "trident" { return 139, true; }
    if norm == "tropical_fish" { return 140, true; }
    if norm == "turtle" { return 141, true; }
    if norm == "vex" { return 142, true; }
    if norm == "villager" { return 143, true; }
    if norm == "vindicator" { return 144, true; }
    if norm == "wandering_trader" { return 145, true; }
    if norm == "warden" { return 146, true; }
    if norm == "wind_charge" { return 147, true; }
    if norm == "witch" { return 148, true; }
    if norm == "wither" { return 149, true; }
    if norm == "wither_skeleton" { return 150, true; }
    if norm == "wither_skull" { return 151, true; }
    if norm == "wolf" { return 152, true; }
    if norm == "zoglin" { return 153, true; }
    if norm == "zombie" { return 154, true; }
    if norm == "zombie_horse" { return 155, true; }
    if norm == "zombie_nautilus" { return 156, true; }
    if norm == "zombie_villager" { return 157, true; }
    if norm == "zombified_piglin" { return 158, true; }
    if norm == "player" { return 159, true; }
    if norm == "fishing_bobber" { return 160, true; }
    if norm == "zombievillager" { return 157, true; }
    if norm == "witherskeleton" { return 150, true; }
    if norm == "cavespider" { return 22, true; }
    if norm == "ender_man" { return 42, true; }
    if norm == "magmacube" || norm == "lava_slime" { return 81, true; }
    if norm == "zombifiedpiglin" || norm == "zombie_pigman" || norm == "pig_zombie" || norm == "pigzombie" { return 158, true; }
    if norm == "irongolem" || norm == "villager_golem" || norm == "golem" { return 71, true; }
    if norm == "snowgolem" || norm == "snowman" { return 124, true; }
    return -1, false;
}

fn is_vanilla_entity_summonable(vanilla_id: i32) -> bool {
    return vanilla_id >= 0 && vanilla_id < VANILLA_ENTITY_COUNT && vanilla_id != VANILLA_ENTITY_PLAYER && vanilla_id != VANILLA_ENTITY_FISHING_BOBBER;
}

fn is_vanilla_entity_hostile(vanilla_id: i32) -> bool {
    return match vanilla_id {
        14 => true,
        16 => true,
        17 => true,
        22 => true,
        31 => true,
        32 => true,
        39 => true,
        41 => true,
        42 => true,
        43 => true,
        47 => true,
        58 => true,
        60 => true,
        64 => true,
        65 => true,
        68 => true,
        69 => true,
        81 => true,
        98 => true,
        100 => true,
        102 => true,
        103 => true,
        104 => true,
        112 => true,
        117 => true,
        118 => true,
        120 => true,
        127 => true,
        131 => true,
        142 => true,
        144 => true,
        146 => true,
        148 => true,
        149 => true,
        150 => true,
        153 => true,
        154 => true,
        157 => true,
        158 => true,
        _ => false,
    };
}

fn is_vanilla_entity_living(vanilla_id: i32) -> bool {
    return match vanilla_id {
        0 => false,
        1 => false,
        3 => false,
        6 => false,
        8 => false,
        9 => false,
        12 => false,
        13 => false,
        15 => false,
        18 => false,
        23 => false,
        24 => false,
        25 => false,
        29 => false,
        33 => false,
        34 => false,
        35 => false,
        38 => false,
        40 => false,
        46 => false,
        45 => false,
        48 => false,
        49 => false,
        50 => false,
        51 => false,
        52 => false,
        53 => false,
        54 => false,
        160 => false,
        57 => false,
        61 => false,
        66 => false,
        70 => false,
        72 => false,
        73 => false,
        74 => false,
        75 => false,
        76 => false,
        77 => false,
        78 => false,
        109 => false,
        80 => false,
        82 => false,
        83 => false,
        85 => false,
        86 => false,
        90 => false,
        91 => false,
        93 => false,
        94 => false,
        95 => false,
        96 => false,
        106 => false,
        107 => false,
        116 => false,
        121 => false,
        123 => false,
        125 => false,
        126 => false,
        108 => false,
        128 => false,
        129 => false,
        135 => false,
        136 => false,
        137 => false,
        139 => false,
        147 => false,
        151 => false,
        _ => true,
    };
}
