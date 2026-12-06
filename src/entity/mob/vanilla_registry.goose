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
        115 => true,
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
        11 => 10.0,   // bee
        16 => 16.0,   // bogged
        17 => 30.0,   // breeze
        19 => 32.0,   // camel
        21 => 10.0,   // cat
        31 => 1.0,    // creaking
        36 => 10.0,   // dolphin
        37 => 53.0,   // donkey
        39 => 20.0,   // drowned
        43 => 8.0,    // endermite
        44 => 200.0,  // ender_dragon
        47 => 24.0,   // evoker
        55 => 10.0,   // fox
        56 => 10.0,   // frog
        59 => 20.0,   // happy_ghast
        62 => 10.0,   // glow_squid
        63 => 10.0,   // goat
        65 => 40.0,   // hoglin
        67 => 53.0,   // horse
        79 => 30.0,   // llama
        88 => 53.0,   // mule
        92 => 10.0,   // ocelot
        97 => 20.0,   // panda
        99 => 6.0,    // parrot
        100 => 20.0,  // phantom
        102 => 16.0,  // piglin
        103 => 50.0,  // piglin_brute
        104 => 24.0,  // pillager
        105 => 30.0,  // polar_bear
        112 => 100.0, // ravager
        115 => 30.0,  // shulker
        122 => 14.0,  // sniffer
        132 => 20.0,  // strider
        141 => 30.0,  // turtle
        142 => 14.0,  // vex
        144 => 24.0,  // vindicator
        145 => 20.0,  // wandering_trader
        146 => 500.0, // warden
        149 => 300.0, // wither
        153 => 40.0,  // zoglin
        _ => 20.0,
    };
}

fn vanilla_entity_move_speed(vanilla_id: i32) -> f64 {
    return match vanilla_id {
        2 => 0.1,     // allay
        4 => 0.14,    // armadillo
        7 => 1.0,     // axolotl
        11 => 0.3,    // bee
        16 => 0.25,   // bogged
        17 => 0.6,    // breeze
        19 => 0.09,   // camel
        21 => 0.3,    // cat
        31 => 0.4,    // creaking
        36 => 1.2,    // dolphin
        37 => 0.175,  // donkey
        39 => 0.23,   // drowned
        43 => 0.25,   // endermite
        44 => 0.7,    // ender_dragon
        47 => 0.5,    // evoker
        55 => 0.3,    // fox
        56 => 0.25,   // frog
        59 => 0.05,   // happy_ghast
        62 => 0.7,    // glow_squid
        63 => 0.4,    // goat
        65 => 0.3,    // hoglin
        67 => 0.225,  // horse
        79 => 0.175,  // llama
        88 => 0.175,  // mule
        92 => 0.3,    // ocelot
        97 => 0.15,   // panda
        99 => 0.4,    // parrot
        100 => 0.7,   // phantom
        102 => 0.35,  // piglin
        103 => 0.35,  // piglin_brute
        104 => 0.35,  // pillager
        105 => 0.25,  // polar_bear
        112 => 0.3,   // ravager
        115 => 0.0,   // shulker
        122 => 0.09,  // sniffer
        132 => 0.175, // strider
        141 => 0.25,  // turtle
        142 => 1.0,   // vex
        144 => 0.35,  // vindicator
        145 => 0.5,   // wandering_trader
        146 => 0.3,   // warden
        149 => 0.6,   // wither
        153 => 0.3,   // zoglin
        _ => 0.25,
    };
}
