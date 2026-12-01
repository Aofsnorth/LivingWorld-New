// FX1: Java 26.3 SoundSource Categories, Attenuation, Fixed-Point Quantization, Seed Ordering & Block/Mob Sounds
namespace test_area13_fx1_sounds;

import std;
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

fn run_all() {
    test_sound_categories_26_3();
    test_attenuation_quantization_and_seed_order();
    test_block_and_mob_sound_groups();
    print("[PASS] test_area13_fx1_sounds (3 suites)\n");
}
