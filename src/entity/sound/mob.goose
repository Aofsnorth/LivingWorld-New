// Edition-agnostic vanilla mob sound registry, canonical sound event constants, and sound categories.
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

// Java 26.3 SoundSource category IDs (0..10, verified vs net.minecraft.sounds.SoundSource)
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
const SOUND_CAT_UI:         i32 = 10;
const SOUND_CATEGORY_COUNT: i32 = 11;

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
    Ui,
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
        Ui => SOUND_CAT_UI,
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
        Ui => "ui",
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
    if name == "ui" { return SoundCategory.Ui; }
    return SoundCategory.Master;
}

// Vanilla Java 26.3 SoundEvent.getRange(volume): max(16.0, 16.0 * volume) when volume > 1.0.
fn sound_attenuation_range(volume: f32) -> f64 {
    if volume > 1.0 { return 16.0 * (volume as f64); }
    return 16.0;
}

// Vanilla Java 26.3 ClientboundSoundPacket fixed-point coordinate encoding: Mth.floor(coord * 8.0).
fn quantize_sound_coord(coord: f64) -> i32 {
    let scaled = coord * 8.0;
    let trunc = scaled as i32;
    return if scaled < (trunc as f64) { trunc - 1 } else { trunc };
}

// Deterministic SplitMix64 step for ordered sound seed generation.
fn next_sound_seed(state: u64&) -> i64 {
    state += 0x9E3779B97F4A7C15;
    var z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z = z ^ (z >> 31);
    return z as! i64;
}

fn sound_category_for_kind(kind: SoundKind, is_hostile: bool) -> SoundCategory {
    return match kind {
        Ambient => SoundCategory.Ambient,
        _ => if is_hostile { SoundCategory.Hostile } else { SoundCategory.Neutral },
    };
}
