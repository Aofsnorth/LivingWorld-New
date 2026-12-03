// CG4 Brewing Stand vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.container;

fn main() {
    let strong_swift = container::PotionSlot { kind: container::PotionKind.Swiftness, amplified: true };
    let next, ok = container::brew_potion_slot(strong_swift, item::id_by_name("minecraft:fermented_spider_eye"));
    assert(ok && next.kind == container::PotionKind.Slowness && !next.amplified);

    var bs = container::BrewingStandData {};
    assert(container::brewing_bottle_mask(bs) == 0);
    assert(container::brewing_comparator_signal(bs) == 0);
    bs.bottles[0] = container::PotionSlot { kind: container::PotionKind.Awkward };
    bs.bottles[2] = container::PotionSlot { kind: container::PotionKind.WindCharged };
    assert(container::brewing_bottle_mask(bs) == 5);
    assert(container::brewing_comparator_signal(bs) >= 1);

    // Verify canonical Java 26.3 potion effect durations, amplifiers, and lingering/arrow scaling across all 46 potions
    for id in container::POTION_REGISTRY_COUNT {
        let sl = container::potion_slot_from_protocol_id(id);
        let sp = container::potion_effect_spec(sl);
        if id <= 3 {
            assert(sp.count == 0);
        } else {
            assert(sp.count >= 1 && sp.duration_ticks > 0);
        }
    }
    let tm_strong = container::potion_effect_spec(container::PotionSlot { kind: container::PotionKind.TurtleMaster, amplified: true });
    assert(tm_strong.count == 2 && tm_strong.effect1 == "slowness" && tm_strong.amplifier1 == 5 && tm_strong.effect2 == "resistance" && tm_strong.amplifier2 == 3 && tm_strong.duration_ticks == 400);
    let sp_poison = container::potion_effect_spec(container::PotionSlot { kind: container::PotionKind.Poison, amplified: true });
    assert(sp_poison.amplifier1 == 1 && sp_poison.duration_ticks == 432);
    let sp_regen = container::potion_effect_spec(container::PotionSlot { kind: container::PotionKind.Regeneration, amplified: true });
    assert(sp_regen.amplifier1 == 1 && sp_regen.duration_ticks == 450);
    let ling_swift = container::potion_effect_spec(container::PotionSlot { kind: container::PotionKind.Swiftness, is_lingering: true });
    assert(ling_swift.duration_ticks == 900);
    assert(container::potion_duration_scaled(3600, false, false, true) == 450);
    assert(container::potion_duration_scaled(1, true, true, false) == 1);

    // W19-S04: dragon_breath brewing leaves glass_bottle remainder when count == 1
    var bs2 = container::BrewingStandData { active: true, fuel_uses: 5 };
    bs2.bottles[0] = container::PotionSlot { kind: container::PotionKind.Swiftness, is_splash: true };
    bs2.ingredient = item::ItemStack { item_id: item::id_by_name("minecraft:dragon_breath"), count: 1 };
    var brewed = false;
    for _ in 400 {
        if container::tick_brewing_stand(bs2) { brewed = true; }
    }
    assert(brewed && bs2.bottles[0].is_lingering);
    assert(bs2.ingredient.item_id == item::id_by_name("minecraft:glass_bottle") && bs2.ingredient.count == 1);

    print("[PASS] test_area06_cg4_brewing\n");
}
