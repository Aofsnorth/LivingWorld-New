// Block sound groups and break/place/step/hit/fall sound resolution (Java 26.3 + Wilderness Bound).
namespace sound;

import std;
import entity.sound.mob;

enum BlockSoundGroup {
    Stone,
    Wood,
    Grass,
    Gravel,
    Sand,
    Wool,
    Glass,
    Metal,
    Snow,
    DecoratedPot,
    Straw,
    Deepslate,
    Copper,
    Netherrack,
    Mud,
}

fn str_has_prefix(s: const u8[:], p: const u8[:]) -> bool {
    if s.len < p.len { return false; }
    for i in p.len {
        if s[i] != p[i] { return false; }
    }
    return true;
}

fn str_has_suffix(s: const u8[:], p: const u8[:]) -> bool {
    if s.len < p.len { return false; }
    let off = s.len - p.len;
    for i in p.len {
        if s[off + i] != p[i] { return false; }
    }
    return true;
}

fn str_contains(s: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if s.len < needle.len { return false; }
    let limit = s.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if s[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn block_name_is(raw: const u8[:], short_name: const u8[:]) -> bool {
    if raw == short_name { return true; }
    if str_has_prefix(raw, "minecraft:") && raw.len == 10 + short_name.len {
        for i in short_name.len {
            if raw[10 + i] != short_name[i] { return false; }
        }
        return true;
    }
    return false;
}

fn block_sound_group(block_name: const u8[:]) -> BlockSoundGroup {
    // Wilderness Bound 26.3 specific blocks (order matters before generic rules)
    if block_name_is(block_name, "decorated_pot") { return BlockSoundGroup.DecoratedPot; }
    if block_name_is(block_name, "straw_bed") || block_name_is(block_name, "hay_block") {
        return BlockSoundGroup.Straw;
    }
    if str_has_suffix(block_name, "_cushion")
        || str_has_suffix(block_name, "_wool")
        || str_has_suffix(block_name, "_wool_stairs")
        || str_has_suffix(block_name, "_wool_slab")
        || str_has_suffix(block_name, "_carpet") {
        return BlockSoundGroup.Wool;
    }
    if str_has_suffix(block_name, "_concrete_powder") { return BlockSoundGroup.Sand; }
    if str_has_suffix(block_name, "_concrete_stairs")
        || str_has_suffix(block_name, "_concrete_slab")
        || str_has_suffix(block_name, "_concrete") {
        return BlockSoundGroup.Stone;
    }
    if str_has_suffix(block_name, "_leaves")
        || str_has_suffix(block_name, "_sapling")
        || block_name_is(block_name, "red_shrub")
        || block_name_is(block_name, "shelf_mushroom")
        || block_name_is(block_name, "grass_block")
        || block_name_is(block_name, "short_grass")
        || block_name_is(block_name, "tall_grass")
        || block_name_is(block_name, "moss_block")
        || block_name_is(block_name, "fern") {
        return BlockSoundGroup.Grass;
    }
    if str_contains(block_name, "poplar_")
        || str_has_suffix(block_name, "_planks")
        || str_has_suffix(block_name, "_log")
        || str_has_suffix(block_name, "_wood")
        || str_has_suffix(block_name, "_bed")
        || str_has_suffix(block_name, "_fence")
        || str_has_suffix(block_name, "_fence_gate")
        || str_has_suffix(block_name, "_door")
        || str_has_suffix(block_name, "_trapdoor")
        || str_has_suffix(block_name, "_sign")
        || str_has_suffix(block_name, "_shelf")
        || block_name_is(block_name, "chest")
        || block_name_is(block_name, "crafting_table")
        || block_name_is(block_name, "barrel")
        || block_name_is(block_name, "bookshelf")
        || block_name_is(block_name, "campfire")
        || block_name_is(block_name, "soul_campfire") {
        return BlockSoundGroup.Wood;
    }
    if str_contains(block_name, "glass")
        || block_name_is(block_name, "ice")
        || block_name_is(block_name, "packed_ice")
        || block_name_is(block_name, "blue_ice")
        || block_name_is(block_name, "glowstone")
        || block_name_is(block_name, "sea_lantern") {
        return BlockSoundGroup.Glass;
    }
    if str_contains(block_name, "sand") { return BlockSoundGroup.Sand; }
    if block_name_is(block_name, "dirt")
        || block_name_is(block_name, "coarse_dirt")
        || block_name_is(block_name, "gravel")
        || block_name_is(block_name, "farmland")
        || block_name_is(block_name, "dirt_path") {
        return BlockSoundGroup.Gravel;
    }
    if str_contains(block_name, "snow") { return BlockSoundGroup.Snow; }
    if str_contains(block_name, "deepslate") { return BlockSoundGroup.Deepslate; }
    if str_contains(block_name, "copper") { return BlockSoundGroup.Copper; }
    if str_contains(block_name, "netherrack") { return BlockSoundGroup.Netherrack; }
    if block_name_is(block_name, "mud") || block_name_is(block_name, "muddy_mangrove_roots") {
        return BlockSoundGroup.Mud;
    }
    if block_name_is(block_name, "iron_block")
        || block_name_is(block_name, "gold_block")
        || block_name_is(block_name, "diamond_block")
        || block_name_is(block_name, "emerald_block")
        || block_name_is(block_name, "netherite_block")
        || block_name_is(block_name, "anvil")
        || block_name_is(block_name, "iron_bars") {
        return BlockSoundGroup.Metal;
    }
    return BlockSoundGroup.Stone;
}

fn block_break_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "minecraft:block.stone.break",
        Wood => "minecraft:block.wood.break",
        Grass => "minecraft:block.grass.break",
        Gravel => "minecraft:block.gravel.break",
        Sand => "minecraft:block.sand.break",
        Wool => "minecraft:block.wool.break",
        Glass => "minecraft:block.glass.break",
        Metal => "minecraft:block.metal.break",
        Snow => "minecraft:block.snow.break",
        DecoratedPot => SOUND_DECORATED_POT_BREAK,
        Straw => "minecraft:block.grass.break",
        Deepslate => "minecraft:block.deepslate.break",
        Copper => "minecraft:block.copper.break",
        Netherrack => "minecraft:block.netherrack.break",
        Mud => "minecraft:block.mud.break",
    };
}

fn block_place_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "minecraft:block.stone.place",
        Wood => "minecraft:block.wood.place",
        Grass => "minecraft:block.grass.place",
        Gravel => "minecraft:block.gravel.place",
        Sand => "minecraft:block.sand.place",
        Wool => "minecraft:block.wool.place",
        Glass => "minecraft:block.glass.place",
        Metal => "minecraft:block.metal.place",
        Snow => "minecraft:block.snow.place",
        DecoratedPot => SOUND_DECORATED_POT_PLACE,
        Straw => "minecraft:block.grass.place",
        Deepslate => "minecraft:block.deepslate.place",
        Copper => "minecraft:block.copper.place",
        Netherrack => "minecraft:block.netherrack.place",
        Mud => "minecraft:block.mud.place",
    };
}

fn block_step_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "minecraft:block.stone.step",
        Wood => "minecraft:block.wood.step",
        Grass => "minecraft:block.grass.step",
        Gravel => "minecraft:block.gravel.step",
        Sand => "minecraft:block.sand.step",
        Wool => "minecraft:block.wool.step",
        Glass => "minecraft:block.glass.step",
        Metal => "minecraft:block.metal.step",
        Snow => "minecraft:block.snow.step",
        DecoratedPot => SOUND_DECORATED_POT_STEP,
        Straw => "minecraft:block.grass.step",
        Deepslate => "minecraft:block.deepslate.step",
        Copper => "minecraft:block.copper.step",
        Netherrack => "minecraft:block.netherrack.step",
        Mud => "minecraft:block.mud.step",
    };
}

fn block_hit_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "minecraft:block.stone.hit",
        Wood => "minecraft:block.wood.hit",
        Grass => "minecraft:block.grass.hit",
        Gravel => "minecraft:block.gravel.hit",
        Sand => "minecraft:block.sand.hit",
        Wool => "minecraft:block.wool.hit",
        Glass => "minecraft:block.glass.hit",
        Metal => "minecraft:block.metal.hit",
        Snow => "minecraft:block.snow.hit",
        DecoratedPot => "minecraft:block.decorated_pot.hit",
        Straw => "minecraft:block.grass.hit",
        Deepslate => "minecraft:block.deepslate.hit",
        Copper => "minecraft:block.copper.hit",
        Netherrack => "minecraft:block.netherrack.hit",
        Mud => "minecraft:block.mud.hit",
    };
}

fn block_fall_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "minecraft:block.stone.fall",
        Wood => "minecraft:block.wood.fall",
        Grass => "minecraft:block.grass.fall",
        Gravel => "minecraft:block.gravel.fall",
        Sand => "minecraft:block.sand.fall",
        Wool => "minecraft:block.wool.fall",
        Glass => "minecraft:block.glass.fall",
        Metal => "minecraft:block.metal.fall",
        Snow => "minecraft:block.snow.fall",
        DecoratedPot => "minecraft:block.decorated_pot.fall",
        Straw => "minecraft:block.grass.fall",
        Deepslate => "minecraft:block.deepslate.fall",
        Copper => "minecraft:block.copper.fall",
        Netherrack => "minecraft:block.netherrack.fall",
        Mud => "minecraft:block.mud.fall",
    };
}
