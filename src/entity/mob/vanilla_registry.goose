// Vanilla Java 26.3 (Protocol 777) Complete 161-Entry Entity Type Registry.
namespace mob;

import std;
import entity.mob.types;
import entity.mob.registry;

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

// Returns true iff Vanilla Java 26.3 EntityType.isAllowedInPeaceful() == false
// (exact 38 EntityTypes.<clinit> .notInPeaceful() entries; Piglin (102) & Shulker (115)
// are allowed in Peaceful).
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

fn is_vanilla_entity_allowed_in_peaceful(vanilla_id: i32) -> bool {
    return !is_vanilla_entity_hostile(vanilla_id);
}

fn is_vanilla_entity_living(vanilla_id: i32) -> bool {
    if vanilla_id < 0 || vanilla_id >= VANILLA_ENTITY_COUNT { return false; }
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

fn vanilla_entity_max_health(vanilla_id: i32) -> f32 {
    return match vanilla_id {
        2 => 20.0,    // allay
        4 => 12.0,    // armadillo
        7 => 14.0,    // axolotl
        10 => 6.0,    // bat
        11 => 10.0,   // bee
        16 => 16.0,   // bogged
        17 => 30.0,   // breeze
        19 => 32.0,   // camel
        20 => 32.0,   // camel_husk
        21 => 10.0,   // cat
        22 => 12.0,   // cave_spider
        26 => 4.0,    // chicken
        27 => 3.0,    // cod
        28 => 12.0,   // copper_golem
        30 => 10.0,   // cow
        31 => 1.0,    // creaking
        36 => 10.0,   // dolphin
        37 => 53.0,   // donkey
        39 => 20.0,   // drowned
        41 => 80.0,   // elder_guardian
        42 => 40.0,   // enderman
        43 => 8.0,    // endermite
        44 => 200.0,  // ender_dragon
        47 => 24.0,   // evoker
        55 => 10.0,   // fox
        56 => 10.0,   // frog
        58 => 10.0,   // ghast
        59 => 20.0,   // happy_ghast
        60 => 100.0,  // giant
        62 => 10.0,   // glow_squid
        63 => 10.0,   // goat
        64 => 30.0,   // guardian
        65 => 40.0,   // hoglin
        67 => 53.0,   // horse
        69 => 32.0,   // illusioner
        71 => 100.0,  // iron_golem
        79 => 30.0,   // llama
        87 => 10.0,   // mooshroom
        88 => 53.0,   // mule
        89 => 15.0,   // nautilus
        92 => 10.0,   // ocelot
        97 => 20.0,   // panda
        98 => 16.0,   // parched
        99 => 6.0,    // parrot
        100 => 20.0,  // phantom
        101 => 10.0,  // pig
        102 => 16.0,  // piglin
        103 => 50.0,  // piglin_brute
        104 => 24.0,  // pillager
        105 => 30.0,  // polar_bear
        110 => 3.0,   // pufferfish
        111 => 3.0,   // rabbit
        112 => 100.0, // ravager
        113 => 3.0,   // salmon
        114 => 8.0,   // sheep
        115 => 30.0,  // shulker
        117 => 8.0,   // silverfish
        119 => 15.0,  // skeleton_horse
        122 => 14.0,  // sniffer
        124 => 4.0,   // snow_golem
        127 => 16.0,  // spider
        130 => 10.0,  // squid
        132 => 20.0,  // strider
        133 => 4.0,   // sulfur_cube (size 1: 4 * size)
        134 => 6.0,   // tadpole
        138 => 30.0,  // trader_llama
        140 => 3.0,   // tropical_fish
        141 => 30.0,  // turtle
        142 => 14.0,  // vex
        144 => 24.0,  // vindicator
        145 => 20.0,  // wandering_trader
        146 => 500.0, // warden
        148 => 26.0,  // witch
        149 => 300.0, // wither
        152 => 8.0,   // wolf (wild)
        153 => 40.0,  // zoglin
        155 => 25.0,  // zombie_horse
        156 => 15.0,  // zombie_nautilus
        _ => 20.0,
    };
}

fn vanilla_entity_move_speed(vanilla_id: i32) -> f64 {
    return match vanilla_id {
        2 => 0.1,     // allay
        4 => 0.14,    // armadillo
        7 => 1.0,     // axolotl
        11 => 0.3,    // bee
        14 => 0.23,   // blaze
        16 => 0.25,   // bogged
        17 => 0.63,   // breeze
        19 => 0.09,   // camel
        20 => 0.09,   // camel_husk
        21 => 0.3,    // cat
        22 => 0.3,    // cave_spider
        28 => 0.2,    // copper_golem
        30 => 0.2,    // cow
        31 => 0.4,    // creaking
        36 => 1.2,    // dolphin
        37 => 0.175,  // donkey
        39 => 0.23,   // drowned
        41 => 0.3,    // elder_guardian
        42 => 0.3,    // enderman
        43 => 0.25,   // endermite
        44 => 0.7,    // ender_dragon
        47 => 0.5,    // evoker
        55 => 0.3,    // fox
        56 => 1.0,    // frog
        59 => 0.05,   // happy_ghast
        60 => 0.5,    // giant
        62 => 0.7,    // glow_squid
        63 => 0.2,    // goat
        64 => 0.5,    // guardian
        65 => 0.3,    // hoglin
        67 => 0.225,  // horse
        68 => 0.23,   // husk
        69 => 0.5,    // illusioner
        79 => 0.175,  // llama
        81 => 0.2,    // magma_cube
        87 => 0.2,    // mooshroom
        88 => 0.175,  // mule
        89 => 1.0,    // nautilus
        92 => 0.3,    // ocelot
        97 => 0.15,   // panda
        99 => 0.2,    // parrot
        100 => 0.7,   // phantom
        102 => 0.35,  // piglin
        103 => 0.35,  // piglin_brute
        104 => 0.35,  // pillager
        105 => 0.25,  // polar_bear
        111 => 0.3,   // rabbit
        112 => 0.3,   // ravager
        114 => 0.23,  // sheep
        115 => 0.0,   // shulker
        119 => 0.2,   // skeleton_horse
        122 => 0.1,   // sniffer
        124 => 0.2,   // snow_golem
        127 => 0.3,   // spider
        130 => 0.7,   // squid
        132 => 0.175, // strider
        134 => 1.0,   // tadpole
        138 => 0.175, // trader_llama
        141 => 0.25,  // turtle
        142 => 1.0,   // vex
        143 => 0.5,   // villager
        144 => 0.35,  // vindicator
        145 => 0.5,   // wandering_trader
        146 => 0.3,   // warden
        149 => 0.6,   // wither
        152 => 0.3,   // wolf
        153 => 0.3,   // zoglin
        154 => 0.23,  // zombie
        155 => 0.225, // zombie_horse
        156 => 1.1,   // zombie_nautilus
        157 => 0.23,  // zombie_villager
        158 => 0.23,  // zombified_piglin
        159 => 0.1,   // player
        _ => 0.25,
    };
}

// Vanilla Java 26.3 EntityTypes.<clinit> hitbox (width, height, eye_height) for all 93 living entities.
fn vanilla_entity_dimensions(vanilla_id: i32) -> f64, f64, f64 {
    if vanilla_id == 2 { return 0.35, 0.6, 0.36; } // allay
    if vanilla_id == 4 { return 0.7, 0.65, 0.26; } // armadillo
    if vanilla_id == 5 { return 0.5, 1.975, 1.7775; } // armor_stand
    if vanilla_id == 7 { return 0.75, 0.42, 0.2751; } // axolotl
    if vanilla_id == 10 { return 0.5, 0.9, 0.45; } // bat
    if vanilla_id == 11 { return 0.55, 0.5, 0.3; } // bee
    if vanilla_id == 14 { return 0.6, 1.8, 1.53; } // blaze
    if vanilla_id == 16 { return 0.6, 1.99, 1.74; } // bogged
    if vanilla_id == 17 { return 0.6, 1.77, 1.3452; } // breeze
    if vanilla_id == 19 { return 1.7, 2.375, 2.275; } // camel
    if vanilla_id == 20 { return 1.7, 2.375, 2.275; } // camel_husk
    if vanilla_id == 21 { return 0.6, 0.7, 0.35; } // cat
    if vanilla_id == 22 { return 0.7, 0.5, 0.45; } // cave_spider
    if vanilla_id == 26 { return 0.4, 0.7, 0.644; } // chicken
    if vanilla_id == 27 { return 0.5, 0.3, 0.195; } // cod
    if vanilla_id == 28 { return 0.49, 0.98, 0.8125; } // copper_golem
    if vanilla_id == 30 { return 0.9, 1.4, 1.3; } // cow
    if vanilla_id == 31 { return 0.9, 2.7, 2.3; } // creaking
    if vanilla_id == 32 { return 0.6, 1.7, 1.445; } // creeper
    if vanilla_id == 36 { return 0.9, 0.6, 0.3; } // dolphin
    if vanilla_id == 37 { return 1.3964844, 1.5, 1.425; } // donkey
    if vanilla_id == 39 { return 0.6, 1.95, 1.74; } // drowned
    if vanilla_id == 41 { return 1.9975, 1.9975, 0.99875; } // elder_guardian
    if vanilla_id == 42 { return 0.6, 2.9, 2.55; } // enderman
    if vanilla_id == 43 { return 0.4, 0.3, 0.13; } // endermite
    if vanilla_id == 44 { return 16.0, 8.0, 6.8; } // ender_dragon
    if vanilla_id == 47 { return 0.6, 1.95, 1.6575; } // evoker
    if vanilla_id == 55 { return 0.6, 0.7, 0.4; } // fox
    if vanilla_id == 56 { return 0.5, 0.5, 0.425; } // frog
    if vanilla_id == 58 { return 4.0, 4.0, 2.6; } // ghast
    if vanilla_id == 59 { return 4.0, 4.0, 2.6; } // happy_ghast
    if vanilla_id == 60 { return 3.6, 12.0, 10.44; } // giant
    if vanilla_id == 62 { return 0.8, 0.8, 0.4; } // glow_squid
    if vanilla_id == 63 { return 0.9, 1.3, 1.105; } // goat
    if vanilla_id == 64 { return 0.85, 0.85, 0.425; } // guardian
    if vanilla_id == 65 { return 1.3964844, 1.4, 1.19; } // hoglin
    if vanilla_id == 67 { return 1.3964844, 1.6, 1.52; } // horse
    if vanilla_id == 68 { return 0.6, 1.95, 1.74; } // husk
    if vanilla_id == 69 { return 0.6, 1.95, 1.6575; } // illusioner
    if vanilla_id == 71 { return 1.4, 2.7, 2.295; } // iron_golem
    if vanilla_id == 79 { return 0.9, 1.87, 1.7765; } // llama
    if vanilla_id == 81 { return 0.52, 0.52, 0.325; } // magma_cube (size 1)
    if vanilla_id == 84 { return 0.6, 1.8, 1.62; } // mannequin
    if vanilla_id == 87 { return 0.9, 1.4, 1.3; } // mooshroom
    if vanilla_id == 88 { return 1.3964844, 1.6, 1.52; } // mule
    if vanilla_id == 89 { return 0.875, 0.95, 0.2751; } // nautilus
    if vanilla_id == 92 { return 0.6, 0.7, 0.595; } // ocelot
    if vanilla_id == 97 { return 1.3, 1.25, 1.0625; } // panda
    if vanilla_id == 98 { return 0.6, 1.99, 1.74; } // parched
    if vanilla_id == 99 { return 0.5, 0.9, 0.54; } // parrot
    if vanilla_id == 100 { return 0.9, 0.5, 0.175; } // phantom
    if vanilla_id == 101 { return 0.9, 0.9, 0.765; } // pig
    if vanilla_id == 102 { return 0.6, 1.95, 1.79; } // piglin
    if vanilla_id == 103 { return 0.6, 1.95, 1.79; } // piglin_brute
    if vanilla_id == 104 { return 0.6, 1.95, 1.6575; } // pillager
    if vanilla_id == 105 { return 1.4, 1.4, 1.19; } // polar_bear
    if vanilla_id == 110 { return 0.7, 0.7, 0.455; } // pufferfish
    if vanilla_id == 111 { return 0.49, 0.6, 0.59; } // rabbit
    if vanilla_id == 112 { return 1.95, 2.2, 1.87; } // ravager
    if vanilla_id == 113 { return 0.7, 0.4, 0.26; } // salmon
    if vanilla_id == 114 { return 0.9, 1.3, 1.235; } // sheep
    if vanilla_id == 115 { return 1.0, 1.0, 0.5; } // shulker
    if vanilla_id == 117 { return 0.4, 0.3, 0.13; } // silverfish
    if vanilla_id == 118 { return 0.6, 1.99, 1.74; } // skeleton
    if vanilla_id == 119 { return 1.3964844, 1.6, 1.52; } // skeleton_horse
    if vanilla_id == 120 { return 0.52, 0.52, 0.325; } // slime (size 1)
    if vanilla_id == 122 { return 1.9, 1.75, 1.05; } // sniffer
    if vanilla_id == 124 { return 0.7, 1.9, 1.7; } // snow_golem
    if vanilla_id == 127 { return 1.4, 0.9, 0.65; } // spider
    if vanilla_id == 130 { return 0.8, 0.8, 0.4; } // squid
    if vanilla_id == 131 { return 0.6, 1.99, 1.74; } // stray
    if vanilla_id == 132 { return 0.9, 1.7, 1.445; } // strider
    if vanilla_id == 133 { return 0.49, 0.49, 0.175; } // sulfur_cube (size 1)
    if vanilla_id == 134 { return 0.4, 0.3, 0.195; } // tadpole
    if vanilla_id == 138 { return 0.9, 1.87, 1.7765; } // trader_llama
    if vanilla_id == 140 { return 0.5, 0.4, 0.26; } // tropical_fish
    if vanilla_id == 141 { return 1.2, 0.4, 0.34; } // turtle
    if vanilla_id == 142 { return 0.4, 0.8, 0.51875; } // vex
    if vanilla_id == 143 { return 0.6, 1.95, 1.62; } // villager
    if vanilla_id == 144 { return 0.6, 1.95, 1.6575; } // vindicator
    if vanilla_id == 145 { return 0.6, 1.95, 1.62; } // wandering_trader
    if vanilla_id == 146 { return 0.9, 2.9, 2.465; } // warden
    if vanilla_id == 148 { return 0.6, 1.95, 1.62; } // witch
    if vanilla_id == 149 { return 0.9, 3.5, 2.975; } // wither
    if vanilla_id == 150 { return 0.7, 2.4, 2.1; } // wither_skeleton
    if vanilla_id == 152 { return 0.6, 0.85, 0.68; } // wolf
    if vanilla_id == 153 { return 1.3964844, 1.4, 1.19; } // zoglin
    if vanilla_id == 154 { return 0.6, 1.95, 1.74; } // zombie
    if vanilla_id == 155 { return 1.3964844, 1.6, 1.52; } // zombie_horse
    if vanilla_id == 156 { return 0.875, 0.95, 0.2751; } // zombie_nautilus
    if vanilla_id == 157 { return 0.6, 1.95, 1.74; } // zombie_villager
    if vanilla_id == 158 { return 0.6, 1.95, 1.79; } // zombified_piglin
    if vanilla_id == 159 { return 0.6, 1.8, 1.62; } // player
    return 0.6, 1.8, 1.53;
}

// Base XP drop for generic Vanilla Java 26.3 entities not mapped to the 30-species table.
fn vanilla_entity_xp_drop(vanilla_id: i32) -> i32 {
    if !is_vanilla_entity_living(vanilla_id) { return 0; }
    return match vanilla_id {
        2 => 0,     // allay
        5 => 0,     // armor_stand
        10 => 0,    // bat
        14 => 10,   // blaze
        17 => 10,   // breeze
        28 => 0,    // copper_golem
        31 => 0,    // creaking
        41 => 10,   // elder_guardian
        43 => 3,    // endermite
        44 => 500,  // ender_dragon (re-summon base; first kill 12000)
        47 => 10,   // evoker
        64 => 10,   // guardian
        71 => 0,    // iron_golem
        84 => 0,    // mannequin
        103 => 20,  // piglin_brute
        112 => 20,  // ravager
        115 => 5,   // shulker
        124 => 0,   // snow_golem
        133 => 1,   // sulfur_cube (1 + nextInt(2))
        134 => 0,   // tadpole
        142 => 3,   // vex
        143 => 0,   // villager
        145 => 0,   // wandering_trader
        146 => 5,   // warden
        149 => 50,  // wither
        159 => 0,   // player
        _ => if is_vanilla_entity_hostile(vanilla_id) { 5 } else { 2 },
    };
}
