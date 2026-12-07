// Villager workstation claiming, gossip/reputation, dynamic pricing, trading, and daily restocks.
namespace villager;

import std;
import math;
import gameplay.item;
import entity.villager.types;
import entity.villager.offers;

fn claim_workstation(v: Villager&, wx: i32, wy: i32, wz: i32, block_name: const u8[:]) -> bool {
    if v.profession == Profession.Nitwit {
        return false;
    }
    let target_prof = profession_for_workstation(block_name);
    if !is_job_profession(target_prof) {
        return false;
    }
    // Once a villager has earned XP, profession is locked: can only re-claim matching workstation.
    if v.xp > 0 && v.profession != target_prof {
        return false;
    }
    let changed = v.profession != target_prof;
    v.profession = target_prof;
    v.has_workstation = true;
    v.workstation_x = wx;
    v.workstation_y = wy;
    v.workstation_z = wz;
    if changed || v.offers.len == 0 {
        v.offers.clear();
        if v.xp == 0 {
            v.tier = 1;
            unlock_tier_offers(v, 1);
        } else {
            if v.tier < 1 { v.tier = 1; }
            if v.tier > MAX_TIER { v.tier = MAX_TIER; }
            var t: u8 = 1;
            while t <= v.tier {
                unlock_tier_offers(v, t);
                t++;
            }
        }
    }
    return true;
}

fn release_workstation(v: Villager&) {
    v.has_workstation = false;
    // Un-traded villagers revert to Unemployed and lose offers.
    if v.xp == 0 && v.profession != Profession.Nitwit {
        v.profession = Profession.Unemployed;
        v.tier = 1;
        v.offers.clear();
    }
}

fn find_or_add_gossip(v: Villager&, player_id: i64) -> i32 {
    for i in v.gossip.len {
        if v.gossip[i].player_id == player_id {
            return i as i32;
        }
    }
    if v.gossip.len < MAX_GOSSIP_ENTRIES {
        let idx = v.gossip.len as i32;
        v.gossip.push(GossipEntry { player_id: player_id });
        return idx;
    }
    return -1;
}

fn clamp_i32(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn add_gossip(v: Villager&, player_id: i64, kind: GossipKind, delta: i32) {
    if delta <= 0 { return; }
    let safe_delta = if delta > 255 { 255 } else { delta };
    let idx = find_or_add_gossip(v, player_id);
    if idx < 0 { return; }
    match kind {
        MajorPositive => {
            v.gossip[idx].major_positive = clamp_i32(v.gossip[idx].major_positive + safe_delta, 0, 20) as u8;
        },
        MinorPositive => {
            v.gossip[idx].minor_positive = clamp_i32(v.gossip[idx].minor_positive + safe_delta, 0, 25) as u8;
        },
        Trading => {
            v.gossip[idx].trading = clamp_i32(v.gossip[idx].trading + safe_delta, 0, 25) as u8;
        },
        MinorNegative => {
            v.gossip[idx].minor_negative = clamp_i32(v.gossip[idx].minor_negative + safe_delta, 0, 200) as u8;
        },
        MajorNegative => {
            v.gossip[idx].major_negative = clamp_i32(v.gossip[idx].major_negative + safe_delta, 0, 100) as u8;
        },
    }
}

fn reputation_for(v: Villager&, player_id: i64) -> i32 {
    for g in v.gossip {
        if g.player_id == player_id {
            return (g.major_positive as i32) * 5
                + g.minor_positive
                + g.trading
                - g.minor_negative
                - (g.major_negative as i32) * 5;
        }
    }
    return 0;
}

// Vanilla demand + gossip reputation + Hero of the Village price calculation.
fn effective_buy_a_cost(offer: TradeOffer, reputation: i32, hero_level: u8) -> u8 {
    let base: i32 = offer.buy_a_count;
    let base_f = base as f64;
    let mult_raw = offer.price_multiplier as f64;
    let mult: f64 = if is_finite(mult_raw) && mult_raw > 0.0 {
        if mult_raw > 100.0 { 100.0 } else { mult_raw }
    } else {
        0.0
    };
    var demand_adj: i64 = 0;
    if offer.demand > 0 {
        var raw_dem = floor(base_f * offer.demand * mult);
        if raw_dem > 1000000.0 { raw_dem = 1000000.0; }
        demand_adj = raw_dem as i64;
    }
    var raw_rep = floor(reputation * mult);
    if raw_rep > 1000000.0 { raw_rep = 1000000.0; }
    if raw_rep < -1000000.0 { raw_rep = -1000000.0; }
    let rep_adj: i64 = -(raw_rep as i64);
    var hero_adj: i64 = 0;
    if hero_level > 0 {
        var pct = 0.3 + 0.0625 * ((hero_level - 1) as f64);
        if pct > 1.0 { pct = 1.0; }
        var disc = floor(base_f * pct) as i64;
        if disc < 1 { disc = 1; }
        hero_adj = -disc;
    }
    let base64: i64 = base;
    var total = base64 + demand_adj + rep_adj + hero_adj;
    var max_cost: i64 = 64;
    if offer.buy_a_item != item::ITEM_AIR {
        let stack_cap: i64 = item::max_stack(offer.buy_a_item);
        if stack_cap >= 1 {
            max_cost = stack_cap;
        }
    }
    if total < 1 { total = 1; }
    if total > max_cost { total = max_cost; }
    return total as u8;
}

fn can_trade_with(v: Villager&) -> bool {
    return is_job_profession(v.profession) && v.offers.len > 0;
}

// Read-only trade validation and effective price preview for merchant UI / select-trade packets.
fn preview_trade(v: Villager&, offer_idx: i32, player_id: i64, hero_level: u8) -> TradeResult {
    var res = TradeResult {};
    if !is_job_profession(v.profession) {
        return res;
    }
    if offer_idx < 0 || offer_idx >= (v.offers.len as i32) {
        return res;
    }
    let off = v.offers[offer_idx];
    if off.max_uses == 0 || off.uses >= off.max_uses {
        return res;
    }
    if off.buy_a_item == item::ITEM_AIR || off.sell_item == item::ITEM_AIR || off.sell_count == 0 {
        return res;
    }
    if off.buy_b_count > 0 && off.buy_b_item == item::ITEM_AIR {
        return res;
    }
    let rep = reputation_for(v, player_id);
    let cost_a = effective_buy_a_cost(off, rep, hero_level);

    res.ok = true;
    res.cost_a = cost_a;
    res.buy_a_item = off.buy_a_item;
    res.buy_b_item = off.buy_b_item;
    res.buy_b_count = off.buy_b_count;
    res.sell_item = off.sell_item;
    res.sell_count = off.sell_count;
    res.leveled_up = false;
    res.new_tier = v.tier;
    res.map_target = off.map_target;
    return res;
}

fn execute_trade(v: Villager&, offer_idx: i32, player_id: i64, hero_level: u8) -> TradeResult {
    var res = preview_trade(v, offer_idx, player_id, hero_level);
    if !res.ok {
        return res;
    }
    let off = v.offers[offer_idx];

    v.offers[offer_idx].uses++;
    let cur_xp: i64 = if v.xp < 0 { 0 } else { v.xp };
    let add_xp: i64 = off.villager_xp;
    let next_xp = cur_xp + add_xp;
    v.xp = if next_xp > 2147483647 { 2147483647 } else { next_xp as i32 };
    add_gossip(v, player_id, GossipKind.Trading, 2);

    var leveled = false;
    while v.tier < MAX_TIER && v.xp >= tier_xp_threshold(v.tier + 1) {
        v.tier++;
        unlock_tier_offers(v, v.tier);
        leveled = true;
    }

    res.leveled_up = leveled;
    res.new_tier = v.tier;
    return res;
}

// Atomic input-checked trade entrypoint for protocol merchant output-slot handlers:
// validates player slot A/B items and counts before mutating villager uses, XP, gossip, or tier.
fn execute_trade_checked(
    v:             Villager&,
    offer_idx:     i32,
    player_id:     i64,
    hero_level:    u8,
    input_a_item:  u16,
    input_a_count: u8,
    input_b_item:  u16,
    input_b_count: u8,
) -> TradeResult {
    let preview = preview_trade(v, offer_idx, player_id, hero_level);
    if !preview.ok {
        return TradeResult {};
    }
    if input_a_item != preview.buy_a_item || input_a_count < preview.cost_a {
        return TradeResult {};
    }
    if preview.buy_b_count > 0 && (input_b_item != preview.buy_b_item || input_b_count < preview.buy_b_count) {
        return TradeResult {};
    }
    return execute_trade(v, offer_idx, player_id, hero_level);
}

fn needs_restock(v: Villager&) -> bool {
    for off in v.offers {
        if off.uses > 0 {
            return true;
        }
    }
    return false;
}

// Vanilla daily restock: up to 2x/day during working hours (2000..9000) at workstation.
fn try_restock(v: Villager&, world_tick: i64) -> bool {
    if !v.has_workstation || !is_job_profession(v.profession) {
        return false;
    }
    if !is_finite(v.x) || !is_finite(v.y) || !is_finite(v.z) {
        return false;
    }
    let dx = v.x - (v.workstation_x + 0.5);
    let dy = v.y - (v.workstation_y + 0.5);
    let dz = v.z - (v.workstation_z + 0.5);
    let dist_sq = dx * dx + dy * dy + dz * dz;
    if !is_finite(dist_sq) || dist_sq > WORKSTATION_RANGE_SQ {
        return false;
    }

    if world_tick < 0 {
        return false;
    }
    let day = world_tick / TICKS_PER_DAY;
    let time_of_day = world_tick % TICKS_PER_DAY;
    if time_of_day < WORK_START_TICK || time_of_day >= WORK_END_TICK {
        return false;
    }

    let is_new_day = day != v.last_restock_day;
    let current_restocks: u8 = if is_new_day { 0 } else { v.restocks_today };
    if current_restocks >= MAX_RESTOCKS_PER_DAY {
        return false;
    }
    if world_tick - v.last_restock_tick < RESTOCK_COOLDOWN {
        return false;
    }
    if !needs_restock(v) {
        return false;
    }

    for &off in v.offers {
        let u:       i32 = off.uses;
        let m:       i32 = off.max_uses;
        let cur_dem: i64 = off.demand;
        let delta64: i64 = u + u - m;
        let next_demand = cur_dem + delta64;
        if next_demand < 0 {
            off.demand = 0;
        } else if next_demand > 100000 {
            off.demand = 100000;
        } else {
            off.demand = next_demand as i32;
        }
        off.uses = 0;
    }
    v.last_restock_day = day;
    v.restocks_today = current_restocks + 1;
    v.last_restock_tick = world_tick;
    return true;
}

fn execute_wandering_trade(wt: WanderingTrader&, offer_idx: i32) -> TradeResult {
    var res = TradeResult {};
    if !wt.alive || offer_idx < 0 || offer_idx >= (wt.offers.len as i32) {
        return res;
    }
    let off = wt.offers[offer_idx];
    if off.max_uses == 0 || off.uses >= off.max_uses {
        return res;
    }
    if off.buy_a_item == item::ITEM_AIR || off.sell_item == item::ITEM_AIR || off.sell_count == 0 {
        return res;
    }
    if off.buy_b_count > 0 && off.buy_b_item == item::ITEM_AIR {
        return res;
    }
    wt.offers[offer_idx].uses++;
    res.ok = true;
    res.cost_a = off.buy_a_count;
    res.buy_a_item = off.buy_a_item;
    res.buy_b_item = off.buy_b_item;
    res.buy_b_count = off.buy_b_count;
    res.sell_item = off.sell_item;
    res.sell_count = off.sell_count;
    return res;
}

fn tick_wandering_trader(wt: WanderingTrader&) {
    if !wt.alive { return; }
    if wt.despawn_delay > 0 {
        wt.despawn_delay--;
    }
    if wt.despawn_delay <= 0 {
        wt.alive = false;
    }
}

// Vanilla WanderingTraderSpawner: checks every 24000 ticks, chance ramps 25 -> 50 -> 75 (out of 1000).
fn tick_wandering_trader_spawner(sp: WanderingTraderSpawner&, r: rng&) -> bool {
    sp.spawn_delay--;
    if sp.spawn_delay > 0 {
        return false;
    }
    sp.spawn_delay = WANDERING_TRADER_SPAWN_INTERVAL;
    let chance = sp.spawn_chance;
    sp.spawn_chance += WANDERING_TRADER_CHANCE_STEP;
    if sp.spawn_chance > WANDERING_TRADER_CHANCE_MAX {
        sp.spawn_chance = WANDERING_TRADER_CHANCE_MAX;
    }
    if (r.rand_int(1000) as i32) >= chance {
        return false;
    }
    sp.spawn_chance = WANDERING_TRADER_CHANCE_STEP;
    return true;
}
