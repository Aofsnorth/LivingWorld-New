// CG4 Brewing Stand vanilla Java 26.3 parity unit tests.

namespace test_area06_cg4_brewing;

import std;
import lw.gameplay.item;
import lw.gameplay.container;

fn run_all() {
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

    print("[PASS] test_area06_cg4_brewing\n");
}
