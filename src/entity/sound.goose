// Edition-agnostic vanilla mob sound registry and per-tick sound emission queue.
// Mirrors LivingWorld internal/mobs/sound.go with structured sound events for Java & Bedrock bridges.
namespace sound;

import std;

enum SoundKind {
    Ambient,
    Hurt,
    Death,
    Step,
    Attack,
    Fuse,
    Shoot,
}

struct SoundEmit {
    mob_id:   i32,
    kind:     SoundKind = SoundKind.Ambient,
    sound_id: u8[..48]  = "",
    mob_type: u8[..32]  = "",
    volume:   f32       = 1.0,
    pitch:    f32       = 1.0,
    x:        f64       = 0.0,
    y:        f64       = 0.0,
    z:        f64       = 0.0,
}

const SOUND_GENERIC_HURT = "minecraft:entity.generic.hurt";
const SOUND_GENERIC_DEATH = "minecraft:entity.generic.death";
const SOUND_CREEPER_FUSE = "minecraft:entity.creeper.primed";

fn copy_str48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 48 { src.len } else { 48 };
    for i in n { dst.push(src[i]); }
}

fn copy_str32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn make_emit(
    mob_id:   i32,
    kind:     SoundKind,
    sound_id: const u8[:],
    mob_type: const u8[:],
    volume:   f32,
    pitch:    f32,
    x:        f64,
    y:        f64,
    z:        f64,
) -> SoundEmit {
    var ev = SoundEmit {
        mob_id: mob_id,
        kind:   kind,
        volume: volume,
        pitch:  pitch,
        x:      x,
        y:      y,
        z:      z,
    };
    copy_str48(ev.sound_id, sound_id);
    copy_str32(ev.mob_type, mob_type);
    return ev;
}

// Vanilla ambient sound ID per mob species (empty string for silent/creeper idle).
fn ambient_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:zombie" { return "minecraft:entity.zombie.ambient"; }
    if mob_type == "minecraft:husk" { return "minecraft:entity.husk.ambient"; }
    if mob_type == "minecraft:zombie_villager" { return "minecraft:entity.zombie_villager.ambient"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.ambient"; }
    if mob_type == "minecraft:skeleton" { return "minecraft:entity.skeleton.ambient"; }
    if mob_type == "minecraft:stray" { return "minecraft:entity.stray.ambient"; }
    if mob_type == "minecraft:bogged" { return "minecraft:entity.bogged.ambient"; }
    if mob_type == "minecraft:wither_skeleton" { return "minecraft:entity.wither_skeleton.ambient"; }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" { return "minecraft:entity.spider.ambient"; }
    if mob_type == "minecraft:enderman" { return "minecraft:entity.enderman.ambient"; }
    if mob_type == "minecraft:slime" { return "minecraft:entity.slime.squish"; }
    if mob_type == "minecraft:magma_cube" { return "minecraft:entity.magma_cube.squish"; }
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.ambient"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.ambient"; }
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.ambient"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.ambient"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.ambient"; }
    if mob_type == "minecraft:cow" { return "minecraft:entity.cow.ambient"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.ambient"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.ambient"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.ambient"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.step"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.ambient"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.ambient"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.ambient"; }
    if mob_type == "minecraft:bee" { return "minecraft:entity.bee.loop"; }
    return "";
}

// Vanilla hurt sound ID per mob species (1:1 with Go HurtSoundForMob).
fn hurt_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:zombie" { return "minecraft:entity.zombie.hurt"; }
    if mob_type == "minecraft:husk" { return "minecraft:entity.husk.hurt"; }
    if mob_type == "minecraft:zombie_villager" { return "minecraft:entity.zombie_villager.hurt"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.hurt"; }
    if mob_type == "minecraft:skeleton" { return "minecraft:entity.skeleton.hurt"; }
    if mob_type == "minecraft:stray" { return "minecraft:entity.stray.hurt"; }
    if mob_type == "minecraft:bogged" { return "minecraft:entity.bogged.hurt"; }
    if mob_type == "minecraft:wither_skeleton" { return "minecraft:entity.wither_skeleton.hurt"; }
    if mob_type == "minecraft:creeper" { return "minecraft:entity.creeper.hurt"; }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" { return "minecraft:entity.spider.hurt"; }
    if mob_type == "minecraft:enderman" { return "minecraft:entity.enderman.hurt"; }
    if mob_type == "minecraft:slime" { return "minecraft:entity.slime.hurt"; }
    if mob_type == "minecraft:magma_cube" { return "minecraft:entity.magma_cube.hurt"; }
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.hurt"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.hurt"; }
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.hurt"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.hurt"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.hurt"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.hurt"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.hurt"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.hurt"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.hurt"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.hurt"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.hurt"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.hurt"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.hurt"; }
    if mob_type == "minecraft:bee" { return "minecraft:entity.bee.hurt"; }
    return SOUND_GENERIC_HURT;
}

// Vanilla death sound ID per mob species (1:1 with Go DeathSoundForMob).
fn death_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:zombie" { return "minecraft:entity.zombie.death"; }
    if mob_type == "minecraft:husk" { return "minecraft:entity.husk.death"; }
    if mob_type == "minecraft:zombie_villager" { return "minecraft:entity.zombie_villager.death"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.death"; }
    if mob_type == "minecraft:skeleton" { return "minecraft:entity.skeleton.death"; }
    if mob_type == "minecraft:stray" { return "minecraft:entity.stray.death"; }
    if mob_type == "minecraft:bogged" { return "minecraft:entity.bogged.death"; }
    if mob_type == "minecraft:wither_skeleton" { return "minecraft:entity.wither_skeleton.death"; }
    if mob_type == "minecraft:creeper" { return "minecraft:entity.creeper.death"; }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" { return "minecraft:entity.spider.death"; }
    if mob_type == "minecraft:enderman" { return "minecraft:entity.enderman.death"; }
    if mob_type == "minecraft:slime" { return "minecraft:entity.slime.death"; }
    if mob_type == "minecraft:magma_cube" { return "minecraft:entity.magma_cube.death"; }
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.death"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.death"; }
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.death"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.death"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.death"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.death"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.death"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.death"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.death"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.death"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.death"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.death"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.death"; }
    if mob_type == "minecraft:bee" { return "minecraft:entity.bee.death"; }
    return SOUND_GENERIC_DEATH;
}

// Vanilla footstep sound ID per mob species.
fn step_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:zombie" { return "minecraft:entity.zombie.step"; }
    if mob_type == "minecraft:husk" { return "minecraft:entity.husk.step"; }
    if mob_type == "minecraft:zombie_villager" { return "minecraft:entity.zombie_villager.step"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.step"; }
    if mob_type == "minecraft:skeleton" { return "minecraft:entity.skeleton.step"; }
    if mob_type == "minecraft:stray" { return "minecraft:entity.stray.step"; }
    if mob_type == "minecraft:bogged" { return "minecraft:entity.bogged.step"; }
    if mob_type == "minecraft:wither_skeleton" { return "minecraft:entity.wither_skeleton.step"; }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" { return "minecraft:entity.spider.step"; }
    if mob_type == "minecraft:slime" { return "minecraft:entity.slime.jump"; }
    if mob_type == "minecraft:magma_cube" { return "minecraft:entity.magma_cube.jump"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.step"; }
    if mob_type == "minecraft:cow" { return "minecraft:entity.cow.step"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.step"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.step"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.step"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.step"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.step"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.step"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.flap"; }
    return "";
}

// Vanilla melee attack sound ID per mob species.
fn attack_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.attack"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.bite"; }
    if mob_type == "minecraft:slime" { return "minecraft:entity.slime.attack"; }
    if mob_type == "minecraft:magma_cube" { return "minecraft:entity.magma_cube.squish"; }
    if mob_type == "minecraft:enderman" { return "minecraft:entity.enderman.scream"; }
    if mob_type == "minecraft:zombie" || mob_type == "minecraft:husk" || mob_type == "minecraft:zombie_villager" || mob_type == "minecraft:drowned" {
        return "minecraft:entity.zombie.attack_wooden_door";
    }
    return "minecraft:entity.player.attack.strong";
}

// Vanilla ranged shoot/throw sound ID per mob species.
fn shoot_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.shoot"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.shoot"; }
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.throw"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.shoot"; }
    return "minecraft:entity.skeleton.shoot";
}

fn fuse_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:creeper" { return SOUND_CREEPER_FUSE; }
    return "";
}

fn sound_for_kind(mob_type: const u8[:], kind: SoundKind) -> const u8[:] {
    return match kind {
        Ambient => ambient_sound_for(mob_type),
        Hurt => hurt_sound_for(mob_type),
        Death => death_sound_for(mob_type),
        Step => step_sound_for(mob_type),
        Attack => attack_sound_for(mob_type),
        Fuse => fuse_sound_for(mob_type),
        Shoot => shoot_sound_for(mob_type),
    };
}

// ============================================================================
// Canonical Java 26.3 / Bedrock 26.66 Sound Event Constants & Categories
// ============================================================================

const SOUND_GENERIC_EXPLODE = "minecraft:entity.generic.explode";
const SOUND_PLAYER_ATTACK_STRONG = "minecraft:entity.player.attack.strong";
const SOUND_PLAYER_ATTACK_CRIT = "minecraft:entity.player.attack.crit";
const SOUND_PLAYER_ATTACK_SWEEP = "minecraft:entity.player.attack.sweep";
const SOUND_PLAYER_ATTACK_KNOCKBACK = "minecraft:entity.player.attack.knockback";
const SOUND_PLAYER_ATTACK_NODAMAGE = "minecraft:entity.player.attack.nodamage";
const SOUND_PLAYER_LEVELUP = "minecraft:entity.player.levelup";
const SOUND_PLAYER_HURT = "minecraft:entity.player.hurt";
const SOUND_PLAYER_DEATH = "minecraft:entity.player.death";
const SOUND_EXPERIENCE_ORB_PICKUP = "minecraft:entity.experience_orb.pickup";
const SOUND_ITEM_PICKUP = "minecraft:entity.item.pickup";
const SOUND_UI_BUTTON_CLICK = "minecraft:ui.button.click";
const SOUND_CAMPFIRE_CRACKLE = "minecraft:block.campfire.crackle";
const SOUND_CHEST_OPEN = "minecraft:block.chest.open";
const SOUND_CHEST_CLOSE = "minecraft:block.chest.close";
const SOUND_DECORATED_POT_BREAK = "minecraft:block.decorated_pot.break";
const SOUND_DECORATED_POT_PLACE = "minecraft:block.decorated_pot.place";
const SOUND_DECORATED_POT_STEP = "minecraft:block.decorated_pot.step";
const SOUND_DECORATED_POT_SHATTER = "minecraft:block.decorated_pot.shatter";
const SOUND_DECORATED_POT_INSERT = "minecraft:block.decorated_pot.insert";
const SOUND_CARTOGRAPHY_TAKE_RESULT = "minecraft:ui.cartography_table.take_result";

// Java 26.3 SoundSource category IDs (0..9)
const SOUND_CAT_MASTER:     i32 = 0;
const SOUND_CAT_MUSIC:      i32 = 1;
const SOUND_CAT_RECORD:     i32 = 2;
const SOUND_CAT_WEATHER:    i32 = 3;
const SOUND_CAT_BLOCK:      i32 = 4;
const SOUND_CAT_HOSTILE:    i32 = 5;
const SOUND_CAT_NEUTRAL:    i32 = 6;
const SOUND_CAT_PLAYER:     i32 = 7;
const SOUND_CAT_AMBIENT:    i32 = 8;
const SOUND_CAT_VOICE:      i32 = 9;
const SOUND_CATEGORY_COUNT: i32 = 10;

enum SoundCategory {
    Master,
    Music,
    Record,
    Weather,
    Block,
    Hostile,
    Neutral,
    Player,
    Ambient,
    Voice,
}

fn sound_category_id(cat: SoundCategory) -> i32 {
    return match cat {
        Master => SOUND_CAT_MASTER,
        Music => SOUND_CAT_MUSIC,
        Record => SOUND_CAT_RECORD,
        Weather => SOUND_CAT_WEATHER,
        Block => SOUND_CAT_BLOCK,
        Hostile => SOUND_CAT_HOSTILE,
        Neutral => SOUND_CAT_NEUTRAL,
        Player => SOUND_CAT_PLAYER,
        Ambient => SOUND_CAT_AMBIENT,
        Voice => SOUND_CAT_VOICE,
    };
}

fn sound_category_name(cat: SoundCategory) -> const u8[:] {
    return match cat {
        Master => "master",
        Music => "music",
        Record => "record",
        Weather => "weather",
        Block => "block",
        Hostile => "hostile",
        Neutral => "neutral",
        Player => "player",
        Ambient => "ambient",
        Voice => "voice",
    };
}

fn sound_category_from_name(name: const u8[:]) -> SoundCategory {
    if name == "master" { return SoundCategory.Master; }
    if name == "music" { return SoundCategory.Music; }
    if name == "record" { return SoundCategory.Record; }
    if name == "weather" { return SoundCategory.Weather; }
    if name == "block" { return SoundCategory.Block; }
    if name == "hostile" { return SoundCategory.Hostile; }
    if name == "neutral" { return SoundCategory.Neutral; }
    if name == "player" { return SoundCategory.Player; }
    if name == "ambient" { return SoundCategory.Ambient; }
    if name == "voice" { return SoundCategory.Voice; }
    return SoundCategory.Master;
}

fn sound_category_for_kind(kind: SoundKind, is_hostile: bool) -> SoundCategory {
    return match kind {
        Ambient => SoundCategory.Ambient,
        _ => if is_hostile { SoundCategory.Hostile } else { SoundCategory.Neutral },
    };
}

// ============================================================================
// Block Sound Groups (Java 26.3 + Wilderness Bound 26.3 Blocks)
// ============================================================================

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

// ============================================================================
// Java 26.3 Particle Type ID Constants
// ============================================================================

const PARTICLE_CRIT:                  i32 = 9;
const PARTICLE_ENCHANTED_HIT:         i32 = 24;
const PARTICLE_EXPLOSION:             i32 = 28;
const PARTICLE_EXPLOSION_EMITTER:     i32 = 29; // Java 26.3 explosion_emitter (not legacy 22)
const PARTICLE_FLAME:                 i32 = 34;
const PARTICLE_VILLAGER_HAPPY:        i32 = 42;
const PARTICLE_HEART:                 i32 = 43;
const PARTICLE_PORTAL:                i32 = 59;
const PARTICLE_SMOKE:                 i32 = 63;
const PARTICLE_CAMPFIRE_COSY_SMOKE:   i32 = 74;
const PARTICLE_CAMPFIRE_SIGNAL_SMOKE: i32 = 75;

struct ParticleEmit {
    particle_id:   i32  = 0,
    x:             f64  = 0.0,
    y:             f64  = 0.0,
    z:             f64  = 0.0,
    dx:            f32  = 0.0,
    dy:            f32  = 0.0,
    dz:            f32  = 0.0,
    speed:         f32  = 0.0,
    count:         i32  = 1,
    long_distance: bool = false,
}

fn particle_name(id: i32) -> const u8[:] {
    if id == PARTICLE_CRIT { return "minecraft:crit"; }
    if id == PARTICLE_ENCHANTED_HIT { return "minecraft:enchanted_hit"; }
    if id == PARTICLE_EXPLOSION { return "minecraft:explosion"; }
    if id == PARTICLE_EXPLOSION_EMITTER { return "minecraft:explosion_emitter"; }
    if id == PARTICLE_FLAME { return "minecraft:flame"; }
    if id == PARTICLE_VILLAGER_HAPPY { return "minecraft:happy_villager"; }
    if id == PARTICLE_HEART { return "minecraft:heart"; }
    if id == PARTICLE_PORTAL { return "minecraft:portal"; }
    if id == PARTICLE_SMOKE { return "minecraft:smoke"; }
    if id == PARTICLE_CAMPFIRE_COSY_SMOKE { return "minecraft:campfire_cosy_smoke"; }
    if id == PARTICLE_CAMPFIRE_SIGNAL_SMOKE { return "minecraft:campfire_signal_smoke"; }
    return "";
}

fn particle_id_by_name(name: const u8[:]) -> i32 {
    if block_name_is(name, "crit") { return PARTICLE_CRIT; }
    if block_name_is(name, "enchanted_hit") { return PARTICLE_ENCHANTED_HIT; }
    if block_name_is(name, "explosion") { return PARTICLE_EXPLOSION; }
    if block_name_is(name, "explosion_emitter") { return PARTICLE_EXPLOSION_EMITTER; }
    if block_name_is(name, "flame") { return PARTICLE_FLAME; }
    if block_name_is(name, "happy_villager") || block_name_is(name, "villager_happy") {
        return PARTICLE_VILLAGER_HAPPY;
    }
    if block_name_is(name, "heart") { return PARTICLE_HEART; }
    if block_name_is(name, "portal") { return PARTICLE_PORTAL; }
    if block_name_is(name, "smoke") { return PARTICLE_SMOKE; }
    if block_name_is(name, "campfire_cosy_smoke") { return PARTICLE_CAMPFIRE_COSY_SMOKE; }
    if block_name_is(name, "campfire_signal_smoke") { return PARTICLE_CAMPFIRE_SIGNAL_SMOKE; }
    return -1;
}

// ============================================================================
// Entity Animation IDs (Java 26.3 CB_PLAY_ANIMATE & Bedrock 26.66 Animate)
// ============================================================================

const ANIM_SWING_MAIN_HAND:    u8 = 0;
const ANIM_WAKE_UP:            u8 = 2;
const ANIM_SWING_OFF_HAND:     u8 = 3;
const ANIM_CRITICAL_HIT:       u8 = 4;
const ANIM_MAGIC_CRITICAL_HIT: u8 = 5;

const BEDROCK_ANIM_SWING_ARM:          u8 = 1;
const BEDROCK_ANIM_WAKE_UP:            u8 = 3;
const BEDROCK_ANIM_CRITICAL_HIT:       u8 = 4;
const BEDROCK_ANIM_MAGIC_CRITICAL_HIT: u8 = 5;

fn java_to_bedrock_anim(java_anim: u8) -> u8 {
    if java_anim == ANIM_SWING_MAIN_HAND || java_anim == ANIM_SWING_OFF_HAND {
        return BEDROCK_ANIM_SWING_ARM;
    }
    if java_anim == ANIM_WAKE_UP { return BEDROCK_ANIM_WAKE_UP; }
    if java_anim == ANIM_CRITICAL_HIT { return BEDROCK_ANIM_CRITICAL_HIT; }
    if java_anim == ANIM_MAGIC_CRITICAL_HIT { return BEDROCK_ANIM_MAGIC_CRITICAL_HIT; }
    return 0;
}

fn anim_name(java_anim: u8) -> const u8[:] {
    if java_anim == ANIM_SWING_MAIN_HAND { return "swing_main_hand"; }
    if java_anim == ANIM_WAKE_UP { return "wake_up"; }
    if java_anim == ANIM_SWING_OFF_HAND { return "swing_off_hand"; }
    if java_anim == ANIM_CRITICAL_HIT { return "critical_hit"; }
    if java_anim == ANIM_MAGIC_CRITICAL_HIT { return "magic_critical_hit"; }
    return "unknown";
}

// ============================================================================
// 128x128 Map Data, Color Palette & Explorer Map Markers (incl. abandoned_camp)
// ============================================================================

const MAP_WIDTH:       i32 = 128;
const MAP_HEIGHT:      i32 = 128;
const MAP_PIXEL_COUNT: i32 = 16384;
const MAP_MAX_MARKERS: i32 = 16;

// Vanilla MapColor base IDs (final byte = base * 4 + shade)
const MAP_COLOR_NONE:         u8 = 0;
const MAP_COLOR_GRASS:        u8 = 1;
const MAP_COLOR_SAND:         u8 = 2;
const MAP_COLOR_WOOL:         u8 = 3;
const MAP_COLOR_FIRE:         u8 = 4;
const MAP_COLOR_ICE:          u8 = 5;
const MAP_COLOR_METAL:        u8 = 6;
const MAP_COLOR_PLANT:        u8 = 7;
const MAP_COLOR_SNOW:         u8 = 8;
const MAP_COLOR_CLAY:         u8 = 9;
const MAP_COLOR_DIRT:         u8 = 10;
const MAP_COLOR_STONE:        u8 = 11;
const MAP_COLOR_WATER:        u8 = 12;
const MAP_COLOR_WOOD:         u8 = 13;
const MAP_COLOR_COLOR_ORANGE: u8 = 15;
const MAP_COLOR_COLOR_YELLOW: u8 = 18;
const MAP_COLOR_COLOR_RED:    u8 = 28;

const MAP_SHADE_DARK:    u8 = 0;
const MAP_SHADE_NORMAL:  u8 = 1;
const MAP_SHADE_BRIGHT:  u8 = 2;
const MAP_SHADE_DARKEST: u8 = 3;

fn map_color_byte(base_color: u8, shade: u8) -> u8 {
    if base_color == 0 { return 0; }
    return (base_color * 4) + (shade & 3);
}

fn block_map_base_color(block_name: const u8[:]) -> u8 {
    if block_name_is(block_name, "air") || block_name_is(block_name, "cave_air") {
        return MAP_COLOR_NONE;
    }
    if block_name_is(block_name, "water") { return MAP_COLOR_WATER; }
    if block_name_is(block_name, "lava") { return MAP_COLOR_FIRE; }
    if block_name_is(block_name, "grass_block") || block_name_is(block_name, "moss_block") {
        return MAP_COLOR_GRASS;
    }
    if block_name_is(block_name, "orange_poplar_leaves") { return MAP_COLOR_COLOR_ORANGE; }
    if block_name_is(block_name, "yellow_poplar_leaves") || block_name_is(block_name, "straw_bed") || block_name_is(block_name, "hay_block") {
        return MAP_COLOR_COLOR_YELLOW;
    }
    if block_name_is(block_name, "red_poplar_leaves") || block_name_is(block_name, "red_shrub") {
        return MAP_COLOR_COLOR_RED;
    }
    if str_has_suffix(block_name, "_leaves") || str_has_suffix(block_name, "_sapling") {
        return MAP_COLOR_PLANT;
    }
    if str_contains(block_name, "sand") { return MAP_COLOR_SAND; }
    if str_contains(block_name, "snow") { return MAP_COLOR_SNOW; }
    if block_name_is(block_name, "ice") || block_name_is(block_name, "packed_ice") || block_name_is(block_name, "blue_ice") {
        return MAP_COLOR_ICE;
    }
    if str_has_suffix(block_name, "_cushion") || str_has_suffix(block_name, "_wool") {
        return MAP_COLOR_WOOL;
    }
    if block_name_is(block_name, "decorated_pot") { return MAP_COLOR_COLOR_ORANGE; }
    if block_name_is(block_name, "dirt") || block_name_is(block_name, "coarse_dirt") || block_name_is(block_name, "farmland") {
        return MAP_COLOR_DIRT;
    }
    if str_contains(block_name, "poplar_") || str_has_suffix(block_name, "_planks") || str_has_suffix(block_name, "_log") {
        return MAP_COLOR_WOOD;
    }
    if block_name_is(block_name, "iron_block") || block_name_is(block_name, "anvil") {
        return MAP_COLOR_METAL;
    }
    return MAP_COLOR_STONE;
}

enum MapMarkerKind {
    Player,
    Frame,
    RedMarker,
    BlueMarker,
    TargetX,
    TargetPoint,
    PlayerOffMap,
    PlayerOffLimits,
    Mansion,
    Monument,
    RedX,
    TrialChambers,
    AbandonedCamp,
}

fn map_marker_type_id(kind: MapMarkerKind) -> u8 {
    return match kind {
        Player => 0,
        Frame => 1,
        RedMarker => 2,
        BlueMarker => 3,
        TargetX => 4,
        TargetPoint => 5,
        PlayerOffMap => 6,
        PlayerOffLimits => 7,
        Mansion => 8,
        Monument => 9,
        RedX => 26,
        TrialChambers => 33,
        AbandonedCamp => 34,
    };
}

fn map_marker_structure_id(kind: MapMarkerKind) -> const u8[:] {
    return match kind {
        Mansion => "minecraft:mansion",
        Monument => "minecraft:monument",
        TrialChambers => "minecraft:trial_chambers",
        AbandonedCamp => "minecraft:abandoned_camp",
        _ => "",
    };
}

struct MapMarker {
    kind:  MapMarkerKind = MapMarkerKind.Player,
    x:     i8            = 0,
    z:     i8            = 0,
    rot:   u8            = 0,
    label: u8[..32]      = "",
}

struct MapCanvas {
    map_id:   i32             = 0,
    scale:    u8              = 0,
    center_x: i32             = 0,
    center_z: i32             = 0,
    locked:   bool            = false,
    pixels:   u8[16384]       = [0; 16384],
    markers:  MapMarker[..16] = [],
}

fn map_init(m: MapCanvas&, map_id: i32, scale: u8, center_x: i32, center_z: i32) {
    m.map_id = map_id;
    m.scale = if scale > 4 { 4 } else { scale };
    m.center_x = center_x;
    m.center_z = center_z;
    m.locked = false;
    for i in MAP_PIXEL_COUNT {
        m.pixels[i] = 0;
    }
    m.markers.clear();
}

fn map_set_pixel(m: MapCanvas&, px: i32, pz: i32, color_byte: u8) -> bool {
    if px < 0 || px >= MAP_WIDTH || pz < 0 || pz >= MAP_HEIGHT {
        return false;
    }
    m.pixels[pz * MAP_WIDTH + px] = color_byte;
    return true;
}

fn map_get_pixel(m: MapCanvas, px: i32, pz: i32) -> u8 {
    if px < 0 || px >= MAP_WIDTH || pz < 0 || pz >= MAP_HEIGHT {
        return 0;
    }
    return m.pixels[pz * MAP_WIDTH + px];
}

fn map_world_to_marker_coord(world_coord: i32, center_coord: i32, scale: u8) -> i8 {
    let clamped_scale: i32 = if scale > 4 { 4 } else { scale };
    let blocks_per_px: i32 = 1 << clamped_scale;
    var v: i32 = ((world_coord - center_coord) * 2) / blocks_per_px;
    if v < -128 { v = -128; }
    if v > 127 { v = 127; }
    return v as i8;
}

fn map_add_marker(
    m:       MapCanvas&,
    kind:    MapMarkerKind,
    world_x: i32,
    world_z: i32,
    rot:     u8,
    label:   const u8[:],
) -> bool {
    if m.markers.len >= MAP_MAX_MARKERS {
        return false;
    }
    var mk = MapMarker {
        kind: kind,
        x:    map_world_to_marker_coord(world_x, m.center_x, m.scale),
        z:    map_world_to_marker_coord(world_z, m.center_z, m.scale),
        rot:  rot & 15,
    };
    copy_str32(mk.label, label);
    m.markers.push(mk);
    return true;
}

fn map_add_abandoned_camp_marker(m: MapCanvas&, camp_x: i32, camp_z: i32) -> bool {
    return map_add_marker(m, MapMarkerKind.AbandonedCamp, camp_x, camp_z, 0, "Abandoned Camp");
}
