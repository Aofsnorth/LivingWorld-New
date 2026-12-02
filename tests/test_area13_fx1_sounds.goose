// FX1: Java 26.3 SoundSource Categories, Attenuation, Fixed-Point Quantization, Seed Ordering & Block/Mob Sounds
import std;
import lw from "../src";
import lw.entity.sound;

fn test_sound_categories_26_3() {
    assert(sound::SOUND_CATEGORY_COUNT == 11);
    assert(sound::sound_category_id(sound::SoundCategory.Master) == 0);
    assert(sound::sound_category_id(sound::SoundCategory.Voice) == 9);
    assert(sound::sound_category_id(sound::SoundCategory.Ui) == 10);
    assert(sound::sound_category_name(sound::SoundCategory.Ui) == "ui");
    assert(sound::sound_category_from_name("ui") == sound::SoundCategory.Ui);
}

fn test_attenuation_quantization_and_seed_order() {
    assert(sound::sound_attenuation_range(0.5) == 16.0);
    assert(sound::sound_attenuation_range(1.0) == 16.0);
    assert(sound::sound_attenuation_range(4.0) == 64.0);

    // Mth.floor(coord * 8.0): negative fractions floor downward, not toward zero
    assert(sound::quantize_sound_coord(1.5) == 12);
    assert(sound::quantize_sound_coord(-0.1) == -1);
    assert(sound::quantize_sound_coord(-1.25) == -10);
    assert(sound::quantize_sound_coord(-1.3) == -11);

    var st1: u64 = 12345;
    var st2: u64 = 12345;
    let a1 = sound::next_sound_seed(st1);
    let b1 = sound::next_sound_seed(st1);
    let a2 = sound::next_sound_seed(st2);
    let b2 = sound::next_sound_seed(st2);
    assert(a1 == a2 && b1 == b2 && a1 != b1);
}

fn test_block_and_mob_sound_groups() {
    assert(sound::block_break_sound("minecraft:stone") == "minecraft:block.stone.break");
    assert(sound::block_place_sound("minecraft:oak_planks") == "minecraft:block.wood.place");
    assert(sound::block_step_sound("minecraft:decorated_pot") == sound::SOUND_DECORATED_POT_STEP);
    assert(sound::block_break_sound("minecraft:straw_bed") == "minecraft:block.grass.break");
    assert(sound::hurt_sound_for("minecraft:zombie") == "minecraft:entity.zombie.hurt");
    assert(sound::death_sound_for("minecraft:creeper") == "minecraft:entity.creeper.death");
}

fn test_w13_p09_sound_categories_and_mobs() {
    // Vanilla Java 26.3 Mob.getSoundSource(): mob ambient sounds use Hostile/Neutral, never Ambient.
    assert(sound::sound_category_for_kind(sound::SoundKind.Ambient, true) == sound::SoundCategory.Hostile);
    assert(sound::sound_category_for_kind(sound::SoundKind.Ambient, false) == sound::SoundCategory.Neutral);
    assert(sound::sound_category_for_kind(sound::SoundKind.Hurt, true) == sound::SoundCategory.Hostile);
    assert(sound::sound_category_for_kind(sound::SoundKind.Step, false) == sound::SoundCategory.Neutral);

    // Case-insensitive + plural alias category parsing & invalid rejection.
    let c1, ok1 = sound::sound_category_try_from_name("UI");
    assert(ok1 && c1 == sound::SoundCategory.Ui);
    let c2, ok2 = sound::sound_category_try_from_name("records");
    assert(ok2 && c2 == sound::SoundCategory.Record);
    let c3, ok3 = sound::sound_category_try_from_name("blocks");
    assert(ok3 && c3 == sound::SoundCategory.Block);
    let c4, ok4 = sound::sound_category_try_from_name("players");
    assert(ok4 && c4 == sound::SoundCategory.Player);
    let _, ok_bad = sound::sound_category_try_from_name("not_a_source");
    assert(!ok_bad);

    // Mob sound ID parity fixes.
    assert(sound::ambient_sound_for("minecraft:iron_golem") == "");
    assert(sound::ambient_sound_for("minecraft:mooshroom") == "minecraft:entity.cow.ambient");
    assert(sound::step_sound_for("minecraft:mooshroom") == "minecraft:entity.cow.step");
    assert(sound::ambient_sound_for("minecraft:breeze") == "minecraft:entity.breeze.idle_ground");
    assert(sound::shoot_sound_for("minecraft:breeze") == "minecraft:entity.breeze.shoot");
    assert(sound::hurt_sound_for("minecraft:creaking") == "minecraft:entity.creaking.sway");
    assert(sound::attack_sound_for("minecraft:warden") == "minecraft:entity.warden.attack_impact");
    assert(sound::shoot_sound_for("minecraft:pillager") == "minecraft:item.crossbow.shoot");
    assert(sound::ambient_sound_for("minecraft:sniffer") == "minecraft:entity.sniffer.idle");
    assert(sound::ambient_sound_for("minecraft:happy_ghast") == "minecraft:entity.happy_ghast.ambient");
    assert(sound::shoot_sound_for("minecraft:snow_golem") == "minecraft:entity.snow_golem.shoot");
}

fn test_w13_p09_block_groups_and_delivery() {
    // Metal / Copper / NetherBricks / Grass overrides before generic wood/carpet suffixes.
    assert(sound::block_sound_group("minecraft:iron_door") == sound::BlockSoundGroup.Metal);
    assert(sound::block_sound_group("minecraft:iron_trapdoor") == sound::BlockSoundGroup.Metal);
    assert(sound::block_sound_group("minecraft:chipped_anvil") == sound::BlockSoundGroup.Metal);
    assert(sound::block_sound_group("minecraft:damaged_anvil") == sound::BlockSoundGroup.Metal);
    assert(sound::block_sound_group("minecraft:copper_door") == sound::BlockSoundGroup.Copper);
    assert(sound::block_sound_group("minecraft:waxed_exposed_copper_trapdoor") == sound::BlockSoundGroup.Copper);
    assert(sound::block_sound_group("minecraft:nether_brick_fence") == sound::BlockSoundGroup.NetherBricks);
    assert(sound::block_sound_group("minecraft:moss_carpet") == sound::BlockSoundGroup.Grass);

    // Distinct Java 26.3 wood/stem/soil/mud_bricks sound groups.
    assert(sound::block_break_sound("minecraft:cherry_planks") == "minecraft:block.cherry_wood.break");
    assert(sound::bedrock_block_step_sound("minecraft:cherry_planks") == "step.cherry_wood");
    assert(sound::block_place_sound("minecraft:bamboo_planks") == "minecraft:block.bamboo_wood.place");
    assert(sound::block_step_sound("minecraft:crimson_planks") == "minecraft:block.nether_wood.step");
    assert(sound::block_break_sound("minecraft:crimson_stem") == "minecraft:block.stem.break");
    assert(sound::block_fall_sound("minecraft:soul_soil") == "minecraft:block.soul_soil.fall");
    assert(sound::block_hit_sound("minecraft:mud_bricks") == "minecraft:block.mud_bricks.hit");

    // Pitch / volume / range / minVolume delivery parity.
    assert(sound::clamp_sound_pitch(0.1) == 0.5);
    assert(sound::clamp_sound_pitch(1.25) == 1.25);
    assert(sound::clamp_sound_pitch(3.5) == 2.0);
    assert(sound::is_valid_playsound_volume(0.0) && !sound::is_valid_playsound_volume(-0.1));
    assert(sound::is_valid_playsound_pitch(0.0) && sound::is_valid_playsound_pitch(2.0) && !sound::is_valid_playsound_pitch(2.1));
    assert(sound::is_valid_playsound_min_volume(0.0) && sound::is_valid_playsound_min_volume(1.0) && !sound::is_valid_playsound_min_volume(1.1));
    assert(sound::sound_voice_pitch(0.5, 0.5, false) == 1.0);
    assert(sound::sound_voice_pitch(0.5, 0.5, true) == 1.5);
    assert(sound::block_sound_volume(sound::BlockSoundAction.Step) == 0.15);
    assert(sound::block_sound_pitch(sound::BlockSoundAction.Break) == 0.8);
    assert(sound::block_sound_pitch(sound::BlockSoundAction.Fall) == 0.75);

    assert(sound::sound_in_range(0.0, 0.0, 0.0, 16.0, 0.0, 0.0, 1.0));
    assert(!sound::sound_in_range(0.0, 0.0, 0.0, 16.1, 0.0, 0.0, 1.0));
    assert(sound::sound_in_range(0.0, 0.0, 0.0, 32.0, 0.0, 0.0, 2.0));

    let d_in = sound::resolve_playsound_delivery(10.0, 64.0, 0.0, 0.0, 64.0, 0.0, 1.0, 0.0);
    assert(d_in.audible && d_in.x == 10.0 && d_in.volume == 1.0);
    let d_out_silent = sound::resolve_playsound_delivery(50.0, 64.0, 0.0, 0.0, 64.0, 0.0, 1.0, 0.0);
    assert(!d_out_silent.audible);
    let d_out_min = sound::resolve_playsound_delivery(50.0, 64.0, 0.0, 0.0, 64.0, 0.0, 1.0, 0.25);
    assert(d_out_min.audible && d_out_min.x == 2.0 && d_out_min.y == 64.0 && d_out_min.z == 0.0 && d_out_min.volume == 0.25);
}

fn main() {
    test_sound_categories_26_3();
    test_attenuation_quantization_and_seed_order();
    test_block_and_mob_sound_groups();
    test_w13_p09_sound_categories_and_mobs();
    test_w13_p09_block_groups_and_delivery();
    print("[PASS] test_area13_fx1_sounds (5 suites)\n");
}
