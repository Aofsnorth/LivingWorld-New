// Vanilla hunger, saturation, exhaustion, natural health regen, and starvation engine.
namespace hunger;

import std;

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

fn add_exhaustion(h: HungerState&, amount: f32) {
    h.exhaustion += amount;
    if h.exhaustion > 40.0 { h.exhaustion = 40.0; }
}

fn eat(h: HungerState&, food_points: i32, saturation_add: f32) {
    h.food += food_points;
    if h.food > 20 { h.food = 20; }
    h.saturation += saturation_add;
    let max_sat = h.food as f32;
    if h.saturation > max_sat { h.saturation = max_sat; }
}

// Difficulty: 0=peaceful, 1=easy, 2=normal, 3=hard
fn tick(h: HungerState&, health: f32, max_health: f32, difficulty: i32) -> HungerTickResult {
    var res = HungerTickResult {};

    // Peaceful: rapid regen and full hunger
    if difficulty == 0 {
        if h.food < 20 {
            h.food = 20;
            res.changed = true;
        }
        if health < max_health {
            h.tick_timer++;
            if h.tick_timer >= 20 {
                h.tick_timer = 0;
                res.health_delta = 1.0;
            }
        }
        return res;
    }

    // Drain exhaustion
    if h.exhaustion >= 4.0 {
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
    if h.food >= 18 && health < max_health && health > 0.0 {
        h.tick_timer++;
        let fast = h.food == 20 && h.saturation > 0.0;
        let interval = if fast { 10 } else { 80 };
        if h.tick_timer >= interval {
            h.tick_timer = 0;
            res.health_delta = 1.0;
            add_exhaustion(h, if fast { 1.5 } else { 6.0 });
            res.changed = true;
        }
    } else if h.food <= 0 {
        // Starvation
        h.tick_timer++;
        if h.tick_timer >= 80 {
            h.tick_timer = 0;
            let min_hp: f32 = if difficulty == 1 { 10.0 } else if difficulty == 2 { 1.0 } else { 0.0 };
            if health > min_hp {
                res.health_delta = -1.0;
            }
        }
    } else {
        h.tick_timer = 0;
    }

    return res;
}
