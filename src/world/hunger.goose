// Vanilla hunger, saturation, exhaustion, all 40 foods (from item.goose), sprint gating,
// natural health regen, and 80-tick starvation engine.
//
// Public invariants:
// - `food` is bounded to `[0..20]`, `saturation` to `[0.0..food]`, and `exhaustion` to `[0.0..40.0]`
//   (drains 1 per `4.0`: strictly `> 4.0` in Java 26.3, `>= 4.0` in Bedrock 26.66).
// - `can_sprint` requires `food > 6`; `eat_item` rejects non-foods and full food (`>= 20`) unless `always_edible`.
namespace hunger;

import std;
import gameplay.item;

struct HungerState {
    food:       i32 = 20,    // 0..20
    saturation: f32 = 5.0,   // 0.0..food
    exhaustion: f32 = 0.0,   // drains 1 saturation/food at >= 4.0
    tick_timer: i32 = 0,
}

struct HungerTickResult {
    health_delta: f32  = 0.0,
    changed:      bool = false,
}

fn can_sprint(h: HungerState&) -> bool {
    return h.food > 6;
}

fn add_exhaustion(h: HungerState&, amount: f32) {
    if !is_finite(amount) || amount <= 0.0 { return; }
    if !is_finite(h.exhaustion) || h.exhaustion < 0.0 { h.exhaustion = 0.0; }
    h.exhaustion += amount;
    if !is_finite(h.exhaustion) || h.exhaustion > 40.0 { h.exhaustion = 40.0; }
}

// Vanilla exhaustion helpers
fn exhaust_move(h: HungerState&, dist: f32, sprinting: bool, swimming: bool) {
    if !is_finite(dist) || dist <= 0.0 { return; }
    if swimming {
        add_exhaustion(h, dist * 0.01);
    } else if sprinting {
        add_exhaustion(h, dist * 0.1);
    }
}

fn exhaust_jump(h: HungerState&, sprinting: bool) {
    add_exhaustion(h, if sprinting { 0.2 } else { 0.05 });
}

fn exhaust_attack(h: HungerState&) {
    add_exhaustion(h, 0.1);
}

fn exhaust_break_block(h: HungerState&) {
    add_exhaustion(h, 0.005);
}

fn eat(h: HungerState&, food_points: i32, saturation_add: f32) {
    if h.food < 0 { h.food = 0; }
    if h.food > 20 { h.food = 20; }
    if food_points > 0 {
        if food_points >= 20 - h.food {
            h.food = 20;
        } else {
            h.food += food_points;
        }
    }
    if !is_finite(h.saturation) || h.saturation < 0.0 { h.saturation = 0.0; }
    if is_finite(saturation_add) && saturation_add > 0.0 {
        h.saturation += saturation_add;
    }
    let max_sat = h.food as f32;
    if !is_finite(h.saturation) || h.saturation > max_sat { h.saturation = max_sat; }
}

// Consumes any of the 40 vanilla foods from `item.goose`, honoring `always_edible`.
fn eat_item(h: HungerState&, item_id: u16) -> bool {
    if !item::is_food(item_id) { return false; }
    if h.food >= 20 && !item::always_edible(item_id) { return false; }
    eat(h, item::food_points(item_id), item::food_saturation(item_id));
    return true;
}

// Difficulty: 0=peaceful, 1=easy, 2=normal, 3=hard
fn tick_with_mode(h: HungerState&, health: f32, max_health: f32, difficulty: i32, bedrock_mode: bool) -> HungerTickResult {
    return tick_with_rules(h, health, max_health, difficulty, bedrock_mode, true);
}

fn tick_with_rules(h: HungerState&, health: f32, max_health: f32, difficulty: i32, bedrock_mode: bool, natural_regeneration: bool) -> HungerTickResult {
    var res = HungerTickResult {};
    let diff = if difficulty < 0 { 0 } else if difficulty > 3 { 3 } else { difficulty };
    if h.food < 0 { h.food = 0; } else if h.food > 20 { h.food = 20; }
    let max_sat = h.food as f32;
    if !is_finite(h.saturation) || h.saturation < 0.0 {
        h.saturation = 0.0;
    } else if h.saturation > max_sat {
        h.saturation = max_sat;
    }
    if !is_finite(h.exhaustion) || h.exhaustion < 0.0 {
        h.exhaustion = 0.0;
    } else if h.exhaustion > 40.0 {
        h.exhaustion = 40.0;
    }
    let health_ok = is_finite(health) && is_finite(max_health) && max_health > 0.0;

    // Peaceful: restore +1 food every 10 ticks and +1.0 HP every 20 ticks (when natural_regeneration is enabled).
    if diff == 0 {
        let need_food = h.food < 20;
        let need_heal = natural_regeneration && health_ok && health < max_health && health > 0.0;
        if !need_food && !need_heal {
            h.tick_timer = 0;
            return res;
        }
        h.tick_timer++;
        if need_food && (h.tick_timer % 10) == 0 {
            h.food++;
            res.changed = true;
        }
        if need_heal && h.tick_timer >= 20 {
            res.health_delta = 1.0;
            res.changed = true;
        }
        if h.tick_timer >= 20 {
            h.tick_timer = 0;
        }
        return res;
    }

    // Drain exhaustion: Java 26.3 drains strictly > 4.0; Bedrock 26.66 drains >= 4.0.
    let should_drain = if bedrock_mode { h.exhaustion >= 4.0 } else { h.exhaustion > 4.0 };
    if should_drain {
        h.exhaustion -= 4.0;
        if h.saturation > 0.0 {
            h.saturation -= 1.0;
            if h.saturation < 0.0 { h.saturation = 0.0; }
        } else if h.food > 0 {
            h.food--;
        }
        res.changed = true;
    }

    // Natural regeneration when food >= 18
    // Vanilla Java 26.3 FoodData.tick:
    // - Fast regen (food >= 20 && saturation > 0, !bedrock_mode): every 10 ticks,
    //   f = min(saturation, 6.0), heal(f / 6.0), addExhaustion(f).
    // - Normal regen (food >= 18, or Bedrock mode): every 80 ticks, heal(1.0),
    //   addExhaustion(6.0 in Java / 3.0 in Bedrock).
    if natural_regeneration && !bedrock_mode && health_ok && h.food >= 20 && h.saturation > 0.0 && health < max_health && health > 0.0 {
        h.tick_timer++;
        if h.tick_timer >= 10 {
            h.tick_timer = 0;
            let f: f32 = if h.saturation > 6.0 { 6.0 } else { h.saturation };
            res.health_delta = f / 6.0;
            add_exhaustion(h, f);
            res.changed = true;
        }
    } else if natural_regeneration && health_ok && h.food >= 18 && health < max_health && health > 0.0 {
        h.tick_timer++;
        if h.tick_timer >= 80 {
            h.tick_timer = 0;
            res.health_delta = 1.0;
            add_exhaustion(h, if bedrock_mode { 3.0 } else { 6.0 });
            res.changed = true;
        }
    } else if h.food <= 0 {
        // Starvation: 80 ticks across all difficulties (Easy floor 10 HP, Normal floor 1 HP, Hard lethal 0 HP).
        h.tick_timer++;
        if h.tick_timer >= 80 {
            h.tick_timer = 0;
            let min_hp: f32 = if diff == 1 { 10.0 } else if diff == 2 { 1.0 } else { 0.0 };
            if health_ok && health > min_hp {
                res.health_delta = -1.0;
                res.changed = true;
            }
        }
    } else {
        h.tick_timer = 0;
    }

    return res;
}

fn tick(h: HungerState&, health: f32, max_health: f32, difficulty: i32) -> HungerTickResult {
    return tick_with_mode(h, health, max_health, difficulty, false);
}
