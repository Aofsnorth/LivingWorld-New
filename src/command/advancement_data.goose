// Vanilla Java 26.3 full 5-tab Advancement Registry (story, nether, end, adventure, husbandry).
// 126 advancements (<= 128) synced 1:1 with official Java 26.3 server-26.3.jar (excluding recipes/),
// with exact parent DAG, display metadata, canonical item icons, and XP rewards.
namespace command;

import gameplay.item;

import command.advancement_data_story_nether;
import command.advancement_data_end_adv_a;
import command.advancement_data_adv_b;
import command.advancement_data_husbandry;

fn advancement_spec_at(idx: i64) -> AdvancementSpec {
    if idx >= 0 && idx < 16 { return adv_spec_story(idx); }
    if idx >= 16 && idx < 39 { return adv_spec_nether(idx); }
    if idx >= 39 && idx < 48 { return adv_spec_end(idx); }
    if idx >= 48 && idx < 72 { return adv_spec_adventure_a(idx); }
    if idx >= 72 && idx < 95 { return adv_spec_adventure_b(idx); }
    if idx >= 95 && idx < ADV_COUNT { return adv_spec_husbandry(idx); }
    return AdvancementSpec {};
}
