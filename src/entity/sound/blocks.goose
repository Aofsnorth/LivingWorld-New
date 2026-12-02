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
    NetherBricks,
    Mud,
    Tuff,
    Calcite,
    Amethyst,
    Scaffolding,
    Ladder,
    SoulSand,
    Basalt,
    Bone,
    Slime,
    Honey,
    Sculk,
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
            let pos = i + j;
            if pos < 0 || pos >= s.len || s[pos] != needle[j] {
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
            let pos = 10 + i;
            if pos >= raw.len || raw[pos] != short_name[i] { return false; }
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
        || block_name_is(block_name, "trapped_chest")
        || block_name_is(block_name, "crafting_table")
        || block_name_is(block_name, "barrel")
        || block_name_is(block_name, "bookshelf")
        || block_name_is(block_name, "chiseled_bookshelf")
        || block_name_is(block_name, "campfire")
        || block_name_is(block_name, "soul_campfire")
        || ((str_has_suffix(block_name, "_stairs") || str_has_suffix(block_name, "_slab"))
            && (str_contains(block_name, "oak_")
                || str_contains(block_name, "spruce_")
                || str_contains(block_name, "birch_")
                || str_contains(block_name, "jungle_")
                || str_contains(block_name, "acacia_")
                || str_contains(block_name, "mangrove_")
                || str_contains(block_name, "cherry_")
                || str_contains(block_name, "bamboo_")
                || str_contains(block_name, "crimson_")
                || str_contains(block_name, "warped_"))) {
            return BlockSoundGroup.Wood;
        }
    if block_name_is(block_name, "scaffolding") { return BlockSoundGroup.Scaffolding; }
    if block_name_is(block_name, "ladder") { return BlockSoundGroup.Ladder; }
    if block_name_is(block_name, "slime_block") { return BlockSoundGroup.Slime; }
    if block_name_is(block_name, "honey_block") { return BlockSoundGroup.Honey; }
    if block_name_is(block_name, "bone_block") { return BlockSoundGroup.Bone; }
    if block_name_is(block_name, "calcite") { return BlockSoundGroup.Calcite; }
    if str_contains(block_name, "amethyst") { return BlockSoundGroup.Amethyst; }
    if str_contains(block_name, "sculk") { return BlockSoundGroup.Sculk; }
    if str_contains(block_name, "tuff") { return BlockSoundGroup.Tuff; }
    if str_contains(block_name, "basalt") { return BlockSoundGroup.Basalt; }
    if block_name_is(block_name, "soul_sand") || block_name_is(block_name, "soul_soil") {
        return BlockSoundGroup.SoulSand;
    }
    if str_contains(block_name, "glass")
        || block_name_is(block_name, "ice")
        || block_name_is(block_name, "packed_ice")
        || block_name_is(block_name, "blue_ice")
        || block_name_is(block_name, "glowstone")
        || block_name_is(block_name, "sea_lantern") {
        return BlockSoundGroup.Glass;
    }
    if str_contains(block_name, "sandstone") { return BlockSoundGroup.Stone; }
    if str_contains(block_name, "sand") { return BlockSoundGroup.Sand; }
    if block_name_is(block_name, "dirt")
        || block_name_is(block_name, "coarse_dirt")
        || block_name_is(block_name, "rooted_dirt")
        || block_name_is(block_name, "podzol")
        || block_name_is(block_name, "mycelium")
        || block_name_is(block_name, "clay")
        || block_name_is(block_name, "gravel")
        || block_name_is(block_name, "farmland")
        || block_name_is(block_name, "dirt_path") {
        return BlockSoundGroup.Gravel;
    }
    if str_contains(block_name, "snow") { return BlockSoundGroup.Snow; }
    if str_contains(block_name, "deepslate") { return BlockSoundGroup.Deepslate; }
    if str_contains(block_name, "copper") { return BlockSoundGroup.Copper; }
    if str_contains(block_name, "nether_brick") { return BlockSoundGroup.NetherBricks; }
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
        NetherBricks => "minecraft:block.nether_bricks.break",
        Mud => "minecraft:block.mud.break",
        Tuff => "minecraft:block.tuff.break",
        Calcite => "minecraft:block.calcite.break",
        Amethyst => "minecraft:block.amethyst_block.break",
        Scaffolding => "minecraft:block.scaffolding.break",
        Ladder => "minecraft:block.ladder.break",
        SoulSand => "minecraft:block.soul_sand.break",
        Basalt => "minecraft:block.basalt.break",
        Bone => "minecraft:block.bone_block.break",
        Slime => "minecraft:block.slime_block.break",
        Honey => "minecraft:block.honey_block.break",
        Sculk => "minecraft:block.sculk.break",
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
        NetherBricks => "minecraft:block.nether_bricks.place",
        Mud => "minecraft:block.mud.place",
        Tuff => "minecraft:block.tuff.place",
        Calcite => "minecraft:block.calcite.place",
        Amethyst => "minecraft:block.amethyst_block.place",
        Scaffolding => "minecraft:block.scaffolding.place",
        Ladder => "minecraft:block.ladder.place",
        SoulSand => "minecraft:block.soul_sand.place",
        Basalt => "minecraft:block.basalt.place",
        Bone => "minecraft:block.bone_block.place",
        Slime => "minecraft:block.slime_block.place",
        Honey => "minecraft:block.honey_block.place",
        Sculk => "minecraft:block.sculk.place",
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
        NetherBricks => "minecraft:block.nether_bricks.step",
        Mud => "minecraft:block.mud.step",
        Tuff => "minecraft:block.tuff.step",
        Calcite => "minecraft:block.calcite.step",
        Amethyst => "minecraft:block.amethyst_block.step",
        Scaffolding => "minecraft:block.scaffolding.step",
        Ladder => "minecraft:block.ladder.step",
        SoulSand => "minecraft:block.soul_sand.step",
        Basalt => "minecraft:block.basalt.step",
        Bone => "minecraft:block.bone_block.step",
        Slime => "minecraft:block.slime_block.step",
        Honey => "minecraft:block.honey_block.step",
        Sculk => "minecraft:block.sculk.step",
    };
}

fn bedrock_block_step_sound(block_name: const u8[:]) -> const u8[:] {
    return match block_sound_group(block_name) {
        Stone => "step.stone",
        Wood => "step.wood",
        Grass => "step.grass",
        Gravel => "step.gravel",
        Sand => "step.sand",
        Wool => "step.cloth",
        Glass => "step.stone",
        Metal => "step.stone",
        Snow => "step.snow",
        DecoratedPot => "step.decorated_pot",
        Straw => "step.grass",
        Deepslate => "step.deepslate",
        Copper => "step.copper",
        Netherrack => "step.netherrack",
        NetherBricks => "step.nether_brick",
        Mud => "step.mud",
        Tuff => "step.tuff",
        Calcite => "step.calcite",
        Amethyst => "step.amethyst_block",
        Scaffolding => "step.scaffolding",
        Ladder => "step.ladder",
        SoulSand => "step.soul_sand",
        Basalt => "step.basalt",
        Bone => "step.bone_block",
        Slime => "step.slime",
        Honey => "step.honey_block",
        Sculk => "step.sculk",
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
        NetherBricks => "minecraft:block.nether_bricks.hit",
        Mud => "minecraft:block.mud.hit",
        Tuff => "minecraft:block.tuff.hit",
        Calcite => "minecraft:block.calcite.hit",
        Amethyst => "minecraft:block.amethyst_block.hit",
        Scaffolding => "minecraft:block.scaffolding.hit",
        Ladder => "minecraft:block.ladder.hit",
        SoulSand => "minecraft:block.soul_sand.hit",
        Basalt => "minecraft:block.basalt.hit",
        Bone => "minecraft:block.bone_block.hit",
        Slime => "minecraft:block.slime_block.hit",
        Honey => "minecraft:block.honey_block.hit",
        Sculk => "minecraft:block.sculk.hit",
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
        NetherBricks => "minecraft:block.nether_bricks.fall",
        Mud => "minecraft:block.mud.fall",
        Tuff => "minecraft:block.tuff.fall",
        Calcite => "minecraft:block.calcite.fall",
        Amethyst => "minecraft:block.amethyst_block.fall",
        Scaffolding => "minecraft:block.scaffolding.fall",
        Ladder => "minecraft:block.ladder.fall",
        SoulSand => "minecraft:block.soul_sand.fall",
        Basalt => "minecraft:block.basalt.fall",
        Bone => "minecraft:block.bone_block.fall",
        Slime => "minecraft:block.slime_block.fall",
        Honey => "minecraft:block.honey_block.fall",
        Sculk => "minecraft:block.sculk.fall",
    };
}

// Java 26.3 open/close sound for doors, trapdoors, and fence gates (empty string if not applicable).
fn door_toggle_sound(block_name: const u8[:], open: bool) -> const u8[:] {
    if str_has_suffix(block_name, "_trapdoor") {
        if str_contains(block_name, "copper") {
            return if open { "minecraft:block.copper_trapdoor.open" } else { "minecraft:block.copper_trapdoor.close" };
        }
        if str_contains(block_name, "iron") {
            return if open { "minecraft:block.iron_trapdoor.open" } else { "minecraft:block.iron_trapdoor.close" };
        }
        if str_contains(block_name, "bamboo") {
            return if open { "minecraft:block.bamboo_wood_trapdoor.open" } else { "minecraft:block.bamboo_wood_trapdoor.close" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "minecraft:block.cherry_wood_trapdoor.open" } else { "minecraft:block.cherry_wood_trapdoor.close" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "minecraft:block.nether_wood_trapdoor.open" } else { "minecraft:block.nether_wood_trapdoor.close" };
        }
        return if open { "minecraft:block.wooden_trapdoor.open" } else { "minecraft:block.wooden_trapdoor.close" };
    }
    if str_has_suffix(block_name, "_door") {
        if str_contains(block_name, "copper") {
            return if open { "minecraft:block.copper_door.open" } else { "minecraft:block.copper_door.close" };
        }
        if str_contains(block_name, "iron") {
            return if open { "minecraft:block.iron_door.open" } else { "minecraft:block.iron_door.close" };
        }
        if str_contains(block_name, "bamboo") {
            return if open { "minecraft:block.bamboo_wood_door.open" } else { "minecraft:block.bamboo_wood_door.close" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "minecraft:block.cherry_wood_door.open" } else { "minecraft:block.cherry_wood_door.close" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "minecraft:block.nether_wood_door.open" } else { "minecraft:block.nether_wood_door.close" };
        }
        return if open { "minecraft:block.wooden_door.open" } else { "minecraft:block.wooden_door.close" };
    }
    if str_has_suffix(block_name, "_fence_gate") {
        if str_contains(block_name, "bamboo") {
            return if open { "minecraft:block.bamboo_wood_fence_gate.open" } else { "minecraft:block.bamboo_wood_fence_gate.close" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "minecraft:block.cherry_wood_fence_gate.open" } else { "minecraft:block.cherry_wood_fence_gate.close" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "minecraft:block.nether_wood_fence_gate.open" } else { "minecraft:block.nether_wood_fence_gate.close" };
        }
        return if open { "minecraft:block.fence_gate.open" } else { "minecraft:block.fence_gate.close" };
    }
    return "";
}

// Bedrock 1.26.66 open/close sound for doors, trapdoors, and fence gates (empty string if not applicable).
fn bedrock_door_toggle_sound(block_name: const u8[:], open: bool) -> const u8[:] {
    if str_has_suffix(block_name, "_trapdoor") {
        if str_contains(block_name, "copper") {
            return if open { "open.copper_trapdoor" } else { "close.copper_trapdoor" };
        }
        if str_contains(block_name, "iron") {
            return if open { "open.iron_trapdoor" } else { "close.iron_trapdoor" };
        }
        if str_contains(block_name, "bamboo") {
            return if open { "open.bamboo_wood_trapdoor" } else { "close.bamboo_wood_trapdoor" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "open.cherry_wood_trapdoor" } else { "close.cherry_wood_trapdoor" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "open.nether_wood_trapdoor" } else { "close.nether_wood_trapdoor" };
        }
        return if open { "open.wooden_trapdoor" } else { "close.wooden_trapdoor" };
    }
    if str_has_suffix(block_name, "_door") {
        if str_contains(block_name, "copper") {
            return if open { "open.copper_door" } else { "close.copper_door" };
        }
        if str_contains(block_name, "iron") {
            return if open { "open.iron_door" } else { "close.iron_door" };
        }
        if str_contains(block_name, "bamboo") {
            return if open { "open.bamboo_wood_door" } else { "close.bamboo_wood_door" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "open.cherry_wood_door" } else { "close.cherry_wood_door" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "open.nether_wood_door" } else { "close.nether_wood_door" };
        }
        return if open { "random.door_open" } else { "random.door_close" };
    }
    if str_has_suffix(block_name, "_fence_gate") {
        if str_contains(block_name, "bamboo") {
            return if open { "open.bamboo_wood_fence_gate" } else { "close.bamboo_wood_fence_gate" };
        }
        if str_contains(block_name, "cherry") {
            return if open { "open.cherry_wood_fence_gate" } else { "close.cherry_wood_fence_gate" };
        }
        if str_contains(block_name, "crimson") || str_contains(block_name, "warped") {
            return if open { "open.nether_wood_fence_gate" } else { "close.nether_wood_fence_gate" };
        }
        return if open { "open.fence_gate" } else { "close.fence_gate" };
    }
    return "";
}
