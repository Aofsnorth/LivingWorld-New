// Java attack cooldown projection and isolated, pack-gated BossEvent (0x4A) Bedrock HUD transport.
namespace bedrock_proto;

import std;
import gameplay.anticheat;
import gameplay.blocks;
import gameplay.combat;
import gameplay.item;
import entity.player;
import entity.mob;
import world.world;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;

const COOLDOWN_HUD_STEPS:       i32 = 16;
const COOLDOWN_HUD_FULL_TARGET: i32 = COOLDOWN_HUD_STEPS + 1;
const COOLDOWN_HUD_HIDDEN:      i32 = -1;

var g_cd_title: u8[>..] = [];
var g_cd_pkt:   u8[>..] = [];
// Visual progress is sampled at zero partial tick; damage adds 0.5.
fn cooldown_hud_progress(attack_ticks: i32, held_id: u16) -> f32 {
    if combat::is_bedrock_mechanics() { return 1.0; }
    let period = combat::attack_cooldown_period(held_id) as f32;
    if !is_finite(period) || period <= 0.0 { return 0.0; }
    let ratio = attack_ticks / period;
    if !is_finite(ratio) { return if attack_ticks > 0 { 1.0 } else { 0.0 }; }
    return min(1.0, max(0.0, ratio));
}

fn cooldown_hud_progress_for_player(p: player::Player&, held_id: u16) -> f32 {
    if combat::is_bedrock_mechanics() { return 1.0; }
    let period = player::attack_cooldown_period_for_item(p, held_id) as f32;
    if !is_finite(period) || period <= 0.0 { return 0.0; }
    let ratio = p.attack_ticks / period;
    if !is_finite(ratio) { return if p.attack_ticks > 0 { 1.0 } else { 0.0 }; }
    return min(1.0, max(0.0, ratio));
}

fn cooldown_hud_width(progress: f32) -> i32 {
    if !is_finite(progress) || progress <= 0.0 { return 0; }
    if progress >= 1.0 { return COOLDOWN_HUD_STEPS; }
    let scaled = progress * (COOLDOWN_HUD_STEPS + 1);
    if !is_finite(scaled) { return COOLDOWN_HUD_STEPS; }
    return min(COOLDOWN_HUD_STEPS, max(0, scaled as i32));
}

fn brch_f64_in_i32_range(v: f64) -> bool {
    return is_finite(v) && v >= -2147483648.0 && v <= 2147483647.0;
}

fn ray_hits_aabb_dist(
    ox:       f64,
    oy:       f64,
    oz:       f64,
    dx:       f64,
    dy:       f64,
    dz:       f64,
    max_dist: f64,
    min_x:    f64,
    min_y:    f64,
    min_z:    f64,
    max_x:    f64,
    max_y:    f64,
    max_z:    f64,
) -> f64 {
    if !is_finite(ox) || !is_finite(oy) || !is_finite(oz)
        || !is_finite(dx) || !is_finite(dy) || !is_finite(dz)
        || !is_finite(max_dist) || max_dist < 0.0
        || !is_finite(min_x) || !is_finite(min_y) || !is_finite(min_z)
        || !is_finite(max_x) || !is_finite(max_y) || !is_finite(max_z)
        || min_x > max_x || min_y > max_y || min_z > max_z {
        return -1.0;
    }
    var tmin: f64 = 0.0;
    var tmax: f64 = max_dist;

    if dx > -1e-9 && dx < 1e-9 {
        if ox < min_x || ox > max_x { return -1.0; }
    } else {
        var tx1 = (min_x - ox) / dx;
        var tx2 = (max_x - ox) / dx;
        if tx1 > tx2 {
            let tmp = tx1;
            tx1 = tx2;
            tx2 = tmp;
        }
        if tx1 > tmin { tmin = tx1; }
        if tx2 < tmax { tmax = tx2; }
        if tmin > tmax { return -1.0; }
    }

    if dy > -1e-9 && dy < 1e-9 {
        if oy < min_y || oy > max_y { return -1.0; }
    } else {
        var ty1 = (min_y - oy) / dy;
        var ty2 = (max_y - oy) / dy;
        if ty1 > ty2 {
            let tmp = ty1;
            ty1 = ty2;
            ty2 = tmp;
        }
        if ty1 > tmin { tmin = ty1; }
        if ty2 < tmax { tmax = ty2; }
        if tmin > tmax { return -1.0; }
    }

    if dz > -1e-9 && dz < 1e-9 {
        if oz < min_z || oz > max_z { return -1.0; }
    } else {
        var tz1 = (min_z - oz) / dz;
        var tz2 = (max_z - oz) / dz;
        if tz1 > tz2 {
            let tmp = tz1;
            tz1 = tz2;
            tz2 = tmp;
        }
        if tz1 > tmin { tmin = tz1; }
        if tz2 < tmax { tmax = tz2; }
        if tmin > tmax { return -1.0; }
    }

    if is_finite(tmin) && is_finite(tmax) && tmax >= 0.0 && tmin <= max_dist { return tmin; }
    return -1.0;
}

fn ray_hits_aabb(
    ox:       f64,
    oy:       f64,
    oz:       f64,
    dx:       f64,
    dy:       f64,
    dz:       f64,
    max_dist: f64,
    min_x:    f64,
    min_y:    f64,
    min_z:    f64,
    max_x:    f64,
    max_y:    f64,
    max_z:    f64,
) -> bool {
    return ray_hits_aabb_dist(ox, oy, oz, dx, dy, dz, max_dist, min_x, min_y, min_z, max_x, max_y, max_z) >= 0.0;
}

fn ray_occluded_by_block(
    w: world::World&, dim: i32, ox: f64, oy: f64, oz: f64, dx: f64, dy: f64, dz: f64, dist: f64,
) -> bool {
    if !is_finite(ox) || !is_finite(oy) || !is_finite(oz)
        || !is_finite(dx) || !is_finite(dy) || !is_finite(dz)
        || !is_finite(dist) || dist <= 0.0 {
        return false;
    }
    var t: f64 = 0.05;
    while t < dist {
        let sx = ox + dx * t;
        let sy = oy + dy * t;
        let sz = oz + dz * t;
        if !brch_f64_in_i32_range(sx) || !brch_f64_in_i32_range(sy) || !brch_f64_in_i32_range(sz) {
            return false;
        }
        let bx = floor(sx) as i32;
        let by = floor(sy) as i32;
        let bz = floor(sz) as i32;
        let blk, loaded = world::get_block_if_loaded_dim(w, dim, bx, by, bz);
        if loaded && blocks::is_solid(blk) { return true; }
        t += 0.05;
    }
    return false;
}

fn crosshair_nearest_living_dist(
    p:  player::Player&, pidx: i64, pmgr: player::Manager&, mobs: mob::Store&,
    ox: f64, oy: f64, oz: f64, dx: f64, dy: f64, dz: f64, max_reach: f64,
) -> f64 {
    if !is_finite(ox) || !is_finite(oy) || !is_finite(oz)
        || !is_finite(dx) || !is_finite(dy) || !is_finite(dz)
        || !is_finite(max_reach) || max_reach < 0.0 {
        return -1.0;
    }
    let pdim = p.dim;
    let pre_r:  f64 = max_reach + 3.0;
    let pre_r2: f64 = pre_r * pre_r;
    var best: f64 = -1.0;

    for mi in mobs.mobs.len {
        let m .= mobs.mobs[mi];
        if !m.alive || !is_finite(m.health) || m.health <= 0.0 || m.dim != pdim { continue; }
        if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { continue; }
        if p.riding_entity_id > 0 && m.entity_id == p.riding_entity_id { continue; }
        let def = mob::def_by_id(m.species);
        let scale:     f64 = if m.baby { 0.5 } else { 1.0 };
        let hw:        f64 = def.width * scale * 0.5 + 0.1;
        let h:         f64 = def.height * scale;
        let mob_pre_r: f64 = max_reach + hw * 1.5 + h + 0.5;
        let mx = m.x - ox;
        let my = m.y - oy;
        let mz = m.z - oz;
        if mx * mx + my * my + mz * mz > mob_pre_r * mob_pre_r { continue; }
        let d = ray_hits_aabb_dist(ox, oy, oz, dx, dy, dz, max_reach, m.x - hw, m.y - 0.1, m.z - hw, m.x + hw, m.y + h + 0.1, m.z + hw);
        if d >= 0.0 && (best < 0.0 || d < best) { best = d; }
    }

    for ti in pmgr.players.len {
        if ti == pidx { continue; }
        let vp .= pmgr.players[ti];
        if !vp.online || !vp.alive || !is_finite(vp.health) || vp.health <= 0.0 || vp.gamemode == 3 || vp.dim != pdim { continue; }
        if !is_finite(vp.x) || !is_finite(vp.y) || !is_finite(vp.z) { continue; }
        let vx = vp.x - ox;
        let vy = vp.y - oy;
        let vz = vp.z - oz;
        if vx * vx + vy * vy + vz * vz > pre_r2 { continue; }
        let hw: f64 = 0.4; // 0.6 * 0.5 + 0.1 pick radius
        let h:  f64 = if vp.sneaking { 1.5 } else { 1.8 };
        let d = ray_hits_aabb_dist(ox, oy, oz, dx, dy, dz, max_reach, vp.x - hw, vp.y - 0.1, vp.z - hw, vp.x + hw, vp.y + h + 0.1, vp.z + hw);
        if d >= 0.0 && (best < 0.0 || d < best) { best = d; }
    }

    return best;
}

// Vanilla Java Gui.renderCrosshair target check: true if player's crosshair ray within attack reach
// (3.0 blocks Survival/Adventure, 5.0 blocks Creative) intersects an alive mob or another alive player.
fn crosshair_aiming_living_entity(p: player::Player&, pidx: i64, pmgr: player::Manager&, mobs: mob::Store&) -> bool {
    if mobs.mobs.len == 0 && pmgr.players.len <= 1 { return false; }
    if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) || !is_finite(p.yaw) || !is_finite(p.pitch) {
        return false;
    }
    let eye_h:     f64 = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let ox:        f64 = p.x;
    let oy:        f64 = p.y + eye_h;
    let oz:        f64 = p.z;
    let yaw_rad:   f64 = p.yaw * 3.141592653589793 / 180.0;
    let pitch_rad: f64 = p.pitch * 3.141592653589793 / 180.0;
    let cos_p:     f64 = cos(pitch_rad);
    let dx:        f64 = -sin(yaw_rad) * cos_p;
    let dy:        f64 = -sin(pitch_rad);
    let dz:        f64 = cos(yaw_rad) * cos_p;
    let max_reach: f64 = if p.gamemode == 1 { 5.0 } else { 3.0 };
    return crosshair_nearest_living_dist(p, pidx, pmgr, mobs, ox, oy, oz, dx, dy, dz, max_reach) >= 0.0;
}

fn crosshair_aiming_living_entity_in_world(
    p: player::Player&, pidx: i64, pmgr: player::Manager&, mobs: mob::Store&, w: world::World&,
) -> bool {
    if mobs.mobs.len == 0 && pmgr.players.len <= 1 { return false; }
    if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) || !is_finite(p.yaw) || !is_finite(p.pitch) {
        return false;
    }
    let eye_h:     f64 = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let ox:        f64 = p.x;
    let oy:        f64 = p.y + eye_h;
    let oz:        f64 = p.z;
    let yaw_rad:   f64 = p.yaw * 3.141592653589793 / 180.0;
    let pitch_rad: f64 = p.pitch * 3.141592653589793 / 180.0;
    let cos_p:     f64 = cos(pitch_rad);
    let dx:        f64 = -sin(yaw_rad) * cos_p;
    let dy:        f64 = -sin(pitch_rad);
    let dz:        f64 = cos(yaw_rad) * cos_p;
    let max_reach: f64 = if p.gamemode == 1 { 5.0 } else { 3.0 };
    let dist = crosshair_nearest_living_dist(p, pidx, pmgr, mobs, ox, oy, oz, dx, dy, dz, max_reach);
    if dist < 0.0 { return false; }
    return !ray_occluded_by_block(w, p.dim, ox, oy, oz, dx, dy, dz, dist);
}

fn desired_cooldown_hud_step(p: player::Player&, pidx: i64, pmgr: player::Manager&, mobs: mob::Store&) -> i32 {
    if combat::is_bedrock_mechanics() || !p.online || !p.alive || !is_finite(p.health) || p.health <= 0.0 || p.gamemode == 3 || p.sleeping {
        return COOLDOWN_HUD_HIDDEN;
    }
    let hs: i64 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
    let held .= p.inventory[hs];
    let held_id: u16 = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
    let progress = cooldown_hud_progress_for_player(p, held_id);
    if progress < 1.0 { return cooldown_hud_width(progress); }
    let period = player::attack_cooldown_period_for_item(p, held_id);
    if is_finite(period) && period > 5.0 && crosshair_aiming_living_entity(p, pidx, pmgr, mobs) {
        return COOLDOWN_HUD_FULL_TARGET;
    }
    return COOLDOWN_HUD_HIDDEN;
}

fn desired_cooldown_hud_step_in_world(
    p: player::Player&, pidx: i64, pmgr: player::Manager&, mobs: mob::Store&, w: world::World&,
) -> i32 {
    if combat::is_bedrock_mechanics() || !p.online || !p.alive || !is_finite(p.health) || p.health <= 0.0 || p.gamemode == 3 || p.sleeping {
        return COOLDOWN_HUD_HIDDEN;
    }
    let hs: i64 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
    let held .= p.inventory[hs];
    let held_id: u16 = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
    let progress = cooldown_hud_progress_for_player(p, held_id);
    if progress < 1.0 { return cooldown_hud_width(progress); }
    let period = player::attack_cooldown_period_for_item(p, held_id);
    if is_finite(period) && period > 5.0 && crosshair_aiming_living_entity_in_world(p, pidx, pmgr, mobs, w) {
        return COOLDOWN_HUD_FULL_TARGET;
    }
    return COOLDOWN_HUD_HIDDEN;
}

fn format_cooldown_boss_title(out: u8[>..]&, step: i32) {
    out.clear();
    if step < 0 || step > COOLDOWN_HUD_FULL_TARGET { return; }
    out.append("LWCD:");
    out.push(('0' + (step / 10)) as u8);
    out.push(('0' + (step % 10)) as u8);
}

fn brch_hide_cooldown_hud(s: Server&, pi: i64) {
    if s.peers[pi].cooldown_hud_active {
        let boss_uid: i64 = s.peers[pi].entity_id;
        g_cd_pkt.clear();
        bedrock_packets::encode_boss_event_remove(g_cd_pkt, boss_uid);
        send_reliable(s, pi, g_cd_pkt);
        s.peers[pi].cooldown_hud_active = false;
    }
    s.peers[pi].cooldown_hud_step = COOLDOWN_HUD_HIDDEN;
}

fn sync_cooldown_hud(s: Server&, pmgr: player::Manager&, mobs: mob::Store&, w: world::World&) {
    for pi in s.peers.len {
        if !s.peers[pi].active || !s.peers[pi].spawned || s.peers[pi].pending_disconnect {
            s.peers[pi].cooldown_hud_active = false;
            s.peers[pi].cooldown_hud_step = COOLDOWN_HUD_HIDDEN;
            continue;
        }
        if !s.peers[pi].cooldown_hud_enabled {
            brch_hide_cooldown_hud(s, pi);
            continue;
        }
        let pidx = s.peers[pi].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len {
            brch_hide_cooldown_hud(s, pi);
            continue;
        }
        let want = desired_cooldown_hud_step_in_world(pmgr.players[pidx], pidx, pmgr, mobs, w);
        if want < 0 || want > COOLDOWN_HUD_FULL_TARGET {
            brch_hide_cooldown_hud(s, pi);
            continue;
        }
        if s.peers[pi].cooldown_hud_active && want == s.peers[pi].cooldown_hud_step { continue; }
        format_cooldown_boss_title(g_cd_title, want);
        if g_cd_title.len == 0 { continue; }
        let boss_uid: i64 = s.peers[pi].entity_id;
        g_cd_pkt.clear();
        if !s.peers[pi].cooldown_hud_active {
            bedrock_packets::encode_boss_event_add(g_cd_pkt, boss_uid, g_cd_title, 1.0, 0, 0);
            send_reliable(s, pi, g_cd_pkt);
            s.peers[pi].cooldown_hud_active = true;
        } else {
            bedrock_packets::encode_boss_event_update_name(g_cd_pkt, boss_uid, g_cd_title);
            send_reliable(s, pi, g_cd_pkt);
        }
        s.peers[pi].cooldown_hud_step = want;
    }
}
