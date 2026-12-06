// Edition-agnostic vanilla mob sound registry, canonical sound event constants, and sound categories.
// Mirrors LivingWorld internal/mobs/sound.go with structured sound events for Java & Bedrock bridges.
namespace sound;

import std;
import math;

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
    sound_id: u8[..64]  = "",
    mob_type: u8[..32]  = "",
    volume:   f32       = 1.0,
    pitch:    f32       = 1.0,
    x:        f64       = 0.0,
    y:        f64       = 0.0,
    z:        f64       = 0.0,
    dim:      i32       = 0,
}

const SOUND_GENERIC_HURT = "minecraft:entity.generic.hurt";
const SOUND_GENERIC_DEATH = "minecraft:entity.generic.death";
const SOUND_CREEPER_FUSE = "minecraft:entity.creeper.primed";

fn copy_str64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_str32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn make_emit_dim(
    mob_id:   i32,
    kind:     SoundKind,
    sound_id: const u8[:],
    mob_type: const u8[:],
    volume:   f32,
    pitch:    f32,
    x:        f64,
    y:        f64,
    z:        f64,
    dim:      i32,
) -> SoundEmit {
    var ev = SoundEmit {
        mob_id: mob_id,
        kind:   kind,
        volume: volume,
        pitch:  pitch,
        x:      x,
        y:      y,
        z:      z,
        dim:    dim,
    };
    copy_str64(ev.sound_id, sound_id);
    copy_str32(ev.mob_type, mob_type);
    return ev;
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
    return make_emit_dim(mob_id, kind, sound_id, mob_type, volume, pitch, x, y, z, 0);
}

// Vanilla ambient sound ID per mob species (empty string for silent/creeper/iron_golem idle).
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
    // slime and magma_cube have no ambient sound in Vanilla (squish is jump/step SFX).
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.ambient"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.ambient"; }
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.ambient"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.ambient"; }
    if mob_type == "minecraft:happy_ghast" { return "minecraft:entity.happy_ghast.ambient"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.ambient"; }
    if mob_type == "minecraft:piglin_brute" { return "minecraft:entity.piglin_brute.ambient"; }
    if mob_type == "minecraft:zombified_piglin" { return "minecraft:entity.zombified_piglin.ambient"; }
    if mob_type == "minecraft:hoglin" { return "minecraft:entity.hoglin.ambient"; }
    if mob_type == "minecraft:zoglin" { return "minecraft:entity.zoglin.ambient"; }
    if mob_type == "minecraft:pillager" { return "minecraft:entity.pillager.ambient"; }
    if mob_type == "minecraft:vindicator" { return "minecraft:entity.vindicator.ambient"; }
    if mob_type == "minecraft:evoker" { return "minecraft:entity.evoker.ambient"; }
    if mob_type == "minecraft:ravager" { return "minecraft:entity.ravager.ambient"; }
    if mob_type == "minecraft:shulker" { return "minecraft:entity.shulker.ambient"; }
    if mob_type == "minecraft:guardian" { return "minecraft:entity.guardian.ambient"; }
    if mob_type == "minecraft:elder_guardian" { return "minecraft:entity.elder_guardian.ambient"; }
    if mob_type == "minecraft:warden" { return "minecraft:entity.warden.ambient"; }
    if mob_type == "minecraft:breeze" { return "minecraft:entity.breeze.idle_ground"; }
    if mob_type == "minecraft:creaking" { return "minecraft:entity.creaking.ambient"; }
    if mob_type == "minecraft:ender_dragon" { return "minecraft:entity.ender_dragon.ambient"; }
    if mob_type == "minecraft:wither" { return "minecraft:entity.wither.ambient"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.ambient"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.ambient"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.ambient"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.ambient"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.ambient"; }
    if mob_type == "minecraft:cat" { return "minecraft:entity.cat.ambient"; }
    if mob_type == "minecraft:fox" { return "minecraft:entity.fox.ambient"; }
    if mob_type == "minecraft:goat" { return "minecraft:entity.goat.ambient"; }
    if mob_type == "minecraft:frog" { return "minecraft:entity.frog.ambient"; }
    if mob_type == "minecraft:armadillo" { return "minecraft:entity.armadillo.ambient"; }
    if mob_type == "minecraft:camel" { return "minecraft:entity.camel.ambient"; }
    if mob_type == "minecraft:sniffer" { return "minecraft:entity.sniffer.idle"; }
    if mob_type == "minecraft:allay" { return "minecraft:entity.allay.ambient_without_item"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.ambient"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.ambient"; }
    // bee has no server-emitted ambient sound (entity.bee.loop is client-side BeeSoundInstance).
    return "";
}

// Vanilla hurt sound ID per mob species (1:1 with Java 26.3).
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
    if mob_type == "minecraft:happy_ghast" { return "minecraft:entity.happy_ghast.hurt"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.hurt"; }
    if mob_type == "minecraft:piglin_brute" { return "minecraft:entity.piglin_brute.hurt"; }
    if mob_type == "minecraft:zombified_piglin" { return "minecraft:entity.zombified_piglin.hurt"; }
    if mob_type == "minecraft:hoglin" { return "minecraft:entity.hoglin.hurt"; }
    if mob_type == "minecraft:zoglin" { return "minecraft:entity.zoglin.hurt"; }
    if mob_type == "minecraft:pillager" { return "minecraft:entity.pillager.hurt"; }
    if mob_type == "minecraft:vindicator" { return "minecraft:entity.vindicator.hurt"; }
    if mob_type == "minecraft:evoker" { return "minecraft:entity.evoker.hurt"; }
    if mob_type == "minecraft:ravager" { return "minecraft:entity.ravager.hurt"; }
    if mob_type == "minecraft:shulker" { return "minecraft:entity.shulker.hurt"; }
    if mob_type == "minecraft:guardian" { return "minecraft:entity.guardian.hurt"; }
    if mob_type == "minecraft:elder_guardian" { return "minecraft:entity.elder_guardian.hurt"; }
    if mob_type == "minecraft:warden" { return "minecraft:entity.warden.hurt"; }
    if mob_type == "minecraft:breeze" { return "minecraft:entity.breeze.hurt"; }
    if mob_type == "minecraft:creaking" { return "minecraft:entity.creaking.sway"; }
    if mob_type == "minecraft:ender_dragon" { return "minecraft:entity.ender_dragon.hurt"; }
    if mob_type == "minecraft:wither" { return "minecraft:entity.wither.hurt"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.hurt"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.hurt"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.hurt"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.hurt"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.hurt"; }
    if mob_type == "minecraft:snow_golem" { return "minecraft:entity.snow_golem.hurt"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.hurt"; }
    if mob_type == "minecraft:cat" { return "minecraft:entity.cat.hurt"; }
    if mob_type == "minecraft:fox" { return "minecraft:entity.fox.hurt"; }
    if mob_type == "minecraft:goat" { return "minecraft:entity.goat.hurt"; }
    if mob_type == "minecraft:frog" { return "minecraft:entity.frog.hurt"; }
    if mob_type == "minecraft:armadillo" { return "minecraft:entity.armadillo.hurt"; }
    if mob_type == "minecraft:camel" { return "minecraft:entity.camel.hurt"; }
    if mob_type == "minecraft:sniffer" { return "minecraft:entity.sniffer.hurt"; }
    if mob_type == "minecraft:allay" { return "minecraft:entity.allay.hurt"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.hurt"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.hurt"; }
    if mob_type == "minecraft:bee" { return "minecraft:entity.bee.hurt"; }
    return SOUND_GENERIC_HURT;
}

// Vanilla death sound ID per mob species (1:1 with Java 26.3).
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
    if mob_type == "minecraft:happy_ghast" { return "minecraft:entity.happy_ghast.death"; }
    if mob_type == "minecraft:piglin" { return "minecraft:entity.piglin.death"; }
    if mob_type == "minecraft:piglin_brute" { return "minecraft:entity.piglin_brute.death"; }
    if mob_type == "minecraft:zombified_piglin" { return "minecraft:entity.zombified_piglin.death"; }
    if mob_type == "minecraft:hoglin" { return "minecraft:entity.hoglin.death"; }
    if mob_type == "minecraft:zoglin" { return "minecraft:entity.zoglin.death"; }
    if mob_type == "minecraft:pillager" { return "minecraft:entity.pillager.death"; }
    if mob_type == "minecraft:vindicator" { return "minecraft:entity.vindicator.death"; }
    if mob_type == "minecraft:evoker" { return "minecraft:entity.evoker.death"; }
    if mob_type == "minecraft:ravager" { return "minecraft:entity.ravager.death"; }
    if mob_type == "minecraft:shulker" { return "minecraft:entity.shulker.death"; }
    if mob_type == "minecraft:guardian" { return "minecraft:entity.guardian.death"; }
    if mob_type == "minecraft:elder_guardian" { return "minecraft:entity.elder_guardian.death"; }
    if mob_type == "minecraft:warden" { return "minecraft:entity.warden.death"; }
    if mob_type == "minecraft:breeze" { return "minecraft:entity.breeze.death"; }
    if mob_type == "minecraft:creaking" { return "minecraft:entity.creaking.death"; }
    if mob_type == "minecraft:ender_dragon" { return "minecraft:entity.ender_dragon.death"; }
    if mob_type == "minecraft:wither" { return "minecraft:entity.wither.death"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.death"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.death"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.death"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.death"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.death"; }
    if mob_type == "minecraft:snow_golem" { return "minecraft:entity.snow_golem.death"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.death"; }
    if mob_type == "minecraft:cat" { return "minecraft:entity.cat.death"; }
    if mob_type == "minecraft:fox" { return "minecraft:entity.fox.death"; }
    if mob_type == "minecraft:goat" { return "minecraft:entity.goat.death"; }
    if mob_type == "minecraft:frog" { return "minecraft:entity.frog.death"; }
    if mob_type == "minecraft:armadillo" { return "minecraft:entity.armadillo.death"; }
    if mob_type == "minecraft:camel" { return "minecraft:entity.camel.death"; }
    if mob_type == "minecraft:sniffer" { return "minecraft:entity.sniffer.death"; }
    if mob_type == "minecraft:allay" { return "minecraft:entity.allay.death"; }
    if mob_type == "minecraft:villager" { return "minecraft:entity.villager.death"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.death"; }
    if mob_type == "minecraft:bee" { return "minecraft:entity.bee.death"; }
    return SOUND_GENERIC_DEATH;
}

// Vanilla footstep sound ID per mob species.
fn step_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:zombie" || mob_type == "minecraft:zombified_piglin" { return "minecraft:entity.zombie.step"; }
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
    if mob_type == "minecraft:piglin_brute" { return "minecraft:entity.piglin_brute.step"; }
    if mob_type == "minecraft:hoglin" { return "minecraft:entity.hoglin.step"; }
    if mob_type == "minecraft:zoglin" { return "minecraft:entity.zoglin.step"; }
    if mob_type == "minecraft:ravager" { return "minecraft:entity.ravager.step"; }
    if mob_type == "minecraft:warden" { return "minecraft:entity.warden.step"; }
    if mob_type == "minecraft:creaking" { return "minecraft:entity.creaking.step"; }
    if mob_type == "minecraft:cow" || mob_type == "minecraft:mooshroom" { return "minecraft:entity.cow.step"; }
    if mob_type == "minecraft:pig" { return "minecraft:entity.pig.step"; }
    if mob_type == "minecraft:sheep" { return "minecraft:entity.sheep.step"; }
    if mob_type == "minecraft:chicken" { return "minecraft:entity.chicken.step"; }
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.step"; }
    if mob_type == "minecraft:wolf" { return "minecraft:entity.wolf.step"; }
    if mob_type == "minecraft:goat" { return "minecraft:entity.goat.step"; }
    if mob_type == "minecraft:frog" { return "minecraft:entity.frog.step"; }
    if mob_type == "minecraft:armadillo" { return "minecraft:entity.armadillo.step"; }
    if mob_type == "minecraft:camel" { return "minecraft:entity.camel.step"; }
    if mob_type == "minecraft:sniffer" { return "minecraft:entity.sniffer.step"; }
    if mob_type == "minecraft:horse" { return "minecraft:entity.horse.step"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.flap"; }
    return "";
}

// Vanilla melee attack sound ID per mob species (empty for mobs with no distinct melee hit SFX).
fn attack_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:iron_golem" { return "minecraft:entity.iron_golem.attack"; }
    if mob_type == "minecraft:phantom" { return "minecraft:entity.phantom.bite"; }
    if mob_type == "minecraft:slime" || mob_type == "minecraft:magma_cube" { return "minecraft:entity.slime.attack"; }
    if mob_type == "minecraft:hoglin" { return "minecraft:entity.hoglin.attack"; }
    if mob_type == "minecraft:zoglin" { return "minecraft:entity.zoglin.attack"; }
    if mob_type == "minecraft:ravager" { return "minecraft:entity.ravager.attack"; }
    if mob_type == "minecraft:warden" { return "minecraft:entity.warden.attack_impact"; }
    if mob_type == "minecraft:creaking" { return "minecraft:entity.creaking.attack"; }
    return "";
}

// Vanilla ranged shoot/throw sound ID per mob species (empty for non-ranged/unknown mobs).
fn shoot_sound_for(mob_type: const u8[:]) -> const u8[:] {
    if mob_type == "minecraft:skeleton"
        || mob_type == "minecraft:stray"
        || mob_type == "minecraft:bogged" {
        return "minecraft:entity.skeleton.shoot";
    }
    if mob_type == "minecraft:blaze" { return "minecraft:entity.blaze.shoot"; }
    if mob_type == "minecraft:ghast" { return "minecraft:entity.ghast.shoot"; }
    if mob_type == "minecraft:witch" { return "minecraft:entity.witch.throw"; }
    if mob_type == "minecraft:drowned" { return "minecraft:entity.drowned.shoot"; }
    if mob_type == "minecraft:breeze" { return "minecraft:entity.breeze.shoot"; }
    if mob_type == "minecraft:shulker" { return "minecraft:entity.shulker.shoot"; }
    if mob_type == "minecraft:snow_golem" { return "minecraft:entity.snow_golem.shoot"; }
    if mob_type == "minecraft:pillager" || mob_type == "minecraft:piglin" { return "minecraft:item.crossbow.shoot"; }
    if mob_type == "minecraft:llama" || mob_type == "minecraft:trader_llama" { return "minecraft:entity.llama.spit"; }
    if mob_type == "minecraft:ender_dragon" { return "minecraft:entity.ender_dragon.shoot"; }
    if mob_type == "minecraft:wither" { return "minecraft:entity.wither.shoot"; }
    return "";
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

fn sound_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca += 32; }
        if cb >= 'A' && cb <= 'Z' { cb += 32; }
        if ca != cb { return false; }
    }
    return true;
}

// Strict Java 26.3 SoundSource parser (case-insensitive; accepts canonical names & plural aliases).
fn sound_category_try_from_name(name: const u8[:]) -> SoundCategory, bool {
    if sound_eq_ci(name, "master") { return SoundCategory.Master, true; }
    if sound_eq_ci(name, "music") { return SoundCategory.Music, true; }
    if sound_eq_ci(name, "record") || sound_eq_ci(name, "records") { return SoundCategory.Record, true; }
    if sound_eq_ci(name, "weather") { return SoundCategory.Weather, true; }
    if sound_eq_ci(name, "block") || sound_eq_ci(name, "blocks") { return SoundCategory.Block, true; }
    if sound_eq_ci(name, "hostile") { return SoundCategory.Hostile, true; }
    if sound_eq_ci(name, "neutral") { return SoundCategory.Neutral, true; }
    if sound_eq_ci(name, "player") || sound_eq_ci(name, "players") { return SoundCategory.Player, true; }
    if sound_eq_ci(name, "ambient") { return SoundCategory.Ambient, true; }
    if sound_eq_ci(name, "voice") { return SoundCategory.Voice, true; }
    if sound_eq_ci(name, "ui") { return SoundCategory.Ui, true; }
    return SoundCategory.Master, false;
}

fn sound_category_from_name(name: const u8[:]) -> SoundCategory {
    let cat, _ = sound_category_try_from_name(name);
    return cat;
}

// Vanilla Java 26.3 SoundEvent.getRange(volume): max(16.0, 16.0 * volume) when volume > 1.0.
fn sound_attenuation_range(volume: f32) -> f64 {
    if volume > 1.0 { return 16.0 * (volume as f64); }
    return 16.0;
}

// Vanilla Java 26.3 AbstractSoundInstance client pitch clamp [0.5, 2.0].
fn clamp_sound_pitch(pitch: f32) -> f32 {
    if pitch < 0.5 { return 0.5; }
    if pitch > 2.0 { return 2.0; }
    return pitch;
}

// Vanilla Java 26.3 /playsound argument validation bounds.
fn is_valid_playsound_volume(volume: f32) -> bool {
    return volume >= 0.0;
}

fn is_valid_playsound_pitch(pitch: f32) -> bool {
    return pitch >= 0.0 && pitch <= 2.0;
}

fn is_valid_playsound_min_volume(min_volume: f32) -> bool {
    return min_volume >= 0.0 && min_volume <= 1.0;
}

// Vanilla Java 26.3 LivingEntity.getVoicePitch(): (r1 - r2) * 0.2 + (baby ? 1.5 : 1.0).
fn sound_voice_pitch(r1: f32, r2: f32, is_baby: bool) -> f32 {
    let base: f32 = if is_baby { 1.5 } else { 1.0 };
    return (r1 - r2) * 0.2 + base;
}

// Check whether a listener at (vx, vy, vz) is within vanilla attenuation range of (sx, sy, sz).
fn sound_in_range(sx: f64, sy: f64, sz: f64, vx: f64, vy: f64, vz: f64, volume: f32) -> bool {
    let dx = sx - vx;
    let dy = sy - vy;
    let dz = sz - vz;
    let max_dist = sound_attenuation_range(volume);
    return dx * dx + dy * dy + dz * dz <= max_dist * max_dist;
}

struct ResolvedSoundDelivery {
    audible: bool = false,
    x:       f64  = 0.0,
    y:       f64  = 0.0,
    z:       f64  = 0.0,
    volume:  f32  = 0.0,
}

// Vanilla Java 26.3 PlaySoundCommand.playSound() range & minVolume projection.
fn resolve_playsound_delivery(
    sx:         f64,
    sy:         f64,
    sz:         f64,
    vx:         f64,
    vy:         f64,
    vz:         f64,
    volume:     f32,
    min_volume: f32,
) -> ResolvedSoundDelivery {
    let dx = sx - vx;
    let dy = sy - vy;
    let dz = sz - vz;
    let dist_sq = dx * dx + dy * dy + dz * dz;
    let max_dist = sound_attenuation_range(volume);
    if dist_sq <= max_dist * max_dist {
        return ResolvedSoundDelivery {
            audible: true,
            x:       sx,
            y:       sy,
            z:       sz,
            volume:  volume,
        };
    }
    if min_volume <= 0.0 {
        return ResolvedSoundDelivery { audible: false };
    }
    let dist = sqrt(dist_sq);
    if dist <= 0.0 {
        return ResolvedSoundDelivery { audible: true, x: vx, y: vy, z: vz, volume: min_volume };
    }
    return ResolvedSoundDelivery {
        audible: true,
        x:       vx + (dx / dist) * 2.0,
        y:       vy + (dy / dist) * 2.0,
        z:       vz + (dz / dist) * 2.0,
        volume:  min_volume,
    };
}

enum BlockSoundAction {
    Break,
    Place,
    Step,
    Hit,
    Fall,
}

// Vanilla Java 26.3 SoundType volume/pitch multipliers for standard (volume=1.0, pitch=1.0) block groups.
fn block_sound_volume(action: BlockSoundAction) -> f32 {
    return match action {
        Break => 1.0,
        Place => 1.0,
        Step => 0.15,
        Hit => 0.25,
        Fall => 0.5,
    };
}

fn block_sound_pitch(action: BlockSoundAction) -> f32 {
    return match action {
        Break => 0.8,
        Place => 0.8,
        Step => 1.0,
        Hit => 0.5,
        Fall => 0.75,
    };
}

// Vanilla Java 26.3 ClientboundSoundPacket fixed-point coordinate encoding: Mth.floor(coord * 8.0).
fn quantize_sound_coord(coord: f64) -> i32 {
    let scaled = coord * 8.0;
    let trunc = scaled as i32;
    return if scaled < trunc { trunc - 1 } else { trunc };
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

// Vanilla Java 26.3 Mob.getSoundSource(): all mob vocalizations/steps/hurt/death use Hostile or Neutral
// (SoundCategory.Ambient is reserved for world/cave/biome ambience, never mob idle sounds).
fn sound_category_for_kind(kind: SoundKind, is_hostile: bool) -> SoundCategory {
    let _ = kind;
    return if is_hostile { SoundCategory.Hostile } else { SoundCategory.Neutral };
}
