// World, random-tick, falling-block, and entity simulation phases for the 20 Hz server tick.
namespace server;

import std;
import core.config;
import core.version;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import gameplay.container;
import command.command;
import world.chunk;
import world.terrain;
import world.world;
import world.redstone;
import world.interact;
import world.fluid;
import world.fire;
import world.randomticks;
import entity.drops;
import entity.falling;
import entity.mob;
import entity.mob.golem;
import entity.mobspawn;
import entity.combat_sim;
import entity.vehicle.minecart;
import entity.player;
import protocol.java;
import protocol.crossplay;
import server.tick_state;
import server.tick_boss_raid;

// Reusable module-level scratch buffers for scheduled redstone drain queues (zero per-tick heap allocs).
var g_rs_tnt_ignitions:   redstone::TntIgnition[>..]        = [];
var g_rs_dispenses:       redstone::PendingDispense[>..]    = [];
var g_rs_released_plates: redstone::ReleasedPlate[>..]      = [];
var g_rs_popped_drops:    redstone::PoppedRedstoneDrop[>..] = [];
var g_rs_plate_name_buf:  u8[>..]                           = [];
var g_campfire_drops:     container::CampfireCookDrop[>..]  = [];

// Generation-stamped O(1) dedup table for unique random-tick player chunks (VP-PF02 PF-03).
const RT_SEEN_SLOTS: i64 = 256;

struct RtSeenEntry {
    gen: u32 = 0,
    cx:  i32 = 0,
    cz:  i32 = 0,
    dim: i32 = 0,
}

var g_rt_seen_table:   RtSeenEntry[256] = [RtSeenEntry {}; 256];
var g_rt_seen_gen:     u32              = 0;
var g_rt_sim_distance: i32              = randomticks::DEFAULT_SIM_DISTANCE;

fn svtw_coord_in_i32_range(v: f64) -> bool {
    return is_finite(v) && v >= -2147483000.0 && v <= 2147483000.0;
}

fn has_online_player_in_dim(players: player::Manager&, dim: i32) -> bool {
    for &p in players.players {
        if p.online && p.dim == dim { return true; }
    }
    return false;
}

fn plate_release_java_sound(block_id: u16) -> const u8[:] {
    g_rs_plate_name_buf.clear();
    blocks::append_name(block_id, g_rs_plate_name_buf);
    if g_rs_plate_name_buf == "minecraft:light_weighted_pressure_plate"
        || g_rs_plate_name_buf == "minecraft:heavy_weighted_pressure_plate"
    {
        return "minecraft:block.metal_pressure_plate.click_off";
    }
    if g_rs_plate_name_buf == "minecraft:stone_pressure_plate"
        || g_rs_plate_name_buf == "minecraft:polished_blackstone_pressure_plate"
    {
        return "minecraft:block.stone_pressure_plate.click_off";
    }
    return "minecraft:block.wooden_pressure_plate.click_off";
}

fn drain_redstone_queues(
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    java_srv: java_proto::Server&,
) {
    // 1. Redstone-ignited TNT (80-tick default fuse; restore block if tntExplodes is false).
    g_rs_tnt_ignitions.clear();
    redstone::drain_pending_tnt_ignitions(w, g_rs_tnt_ignitions);
    for i in g_rs_tnt_ignitions.len {
        let ign = g_rs_tnt_ignitions[i];
        if command::g_gamerules.tnt_explodes {
            let _ = combat_sim::spawn_primed_tnt_dim(combat_sim::g_primed_tnt, w, ign.dim, ign.x, ign.y, ign.z, ign.fuse_ticks);
        } else {
            world::set_block_dim(w, ign.dim, ign.x, ign.y, ign.z, blocks::TNT);
        }
    }

    // 2. Fired dispenser/dropper results: emit click sound immediately and hold for drop spawning
    //    in the next phase that owns `drop_store` (keeps `tick_world_phase` signature unchanged).
    g_rs_dispenses.clear();
    redstone::drain_pending_dispenses(g_rs_dispenses);
    for i in g_rs_dispenses.len {
        let pd = g_rs_dispenses[i];
        if pd.result.fired && has_online_player_in_dim(players, pd.dim) {
            crossplay::broadcast_named_sound_dim(
                java_srv,
                rt.bedrock_srv,
                players,
                pd.dim,
                "minecraft:block.dispenser.dispense",
                "random.click",
                pd.src_x + 0.5,
                pd.src_y + 0.5,
                pd.src_z + 0.5,
                1.0,
                1.0,
            );
        }
    }

    // 3. Multi-dimension released pressure plates (Overworld, Nether, End).
    g_rs_released_plates.clear();
    redstone::drain_released_plates_dim(g_rs_released_plates);
    for i in g_rs_released_plates.len {
        let rp = g_rs_released_plates[i];
        if !has_online_player_in_dim(players, rp.dim) { continue; }
        let pblk = world::get_block_dim(w, rp.dim, rp.x, rp.y, rp.z);
        let jsound = plate_release_java_sound(pblk);
        crossplay::broadcast_named_sound_dim(
            java_srv,
            rt.bedrock_srv,
            players,
            rp.dim,
            jsound,
            "random.click",
            rp.x + 0.5,
            rp.y + 0.5,
            rp.z + 0.5,
            0.3,
            0.5,
        );
    }
}

fn flush_pending_redstone_dispenses(drop_store: drops::Store&) {
    if g_rs_dispenses.len == 0 { return; }
    for i in g_rs_dispenses.len {
        let pd = g_rs_dispenses[i];
        let dr = pd.result;
        if !dr.fired || dr.transferred_to_container || dr.item_id == item::ITEM_AIR { continue; }
        let dx = (dr.target_x + 0.0) - pd.src_x;
        let dy = (dr.target_y + 0.0) - pd.src_y;
        let dz = (dr.target_z + 0.0) - pd.src_z;
        let sx = pd.src_x + 0.5 + dx * 0.7;
        let sy_off: f64 = if dy != 0.0 { -0.125 } else { -0.15625 };
        let sy = pd.src_y + 0.5 + dy * 0.7 + sy_off;
        let sz = pd.src_z + 0.5 + dz * 0.7;
        let vy: f64 = if dy != 0.0 { dy * 0.25 } else { 0.2 };
        let _ = drops::spawn_with_vel_dim(
            drop_store,
            pd.dim,
            sx,
            sy,
            sz,
            dx * 0.25,
            vy,
            dz * 0.25,
            item::ItemStack { item_id: dr.item_id, count: 1, durability: dr.durability },
            10,
        );
    }
    g_rs_dispenses.clear();
}

fn flush_pending_redstone_popped_drops(w: world::World&, drop_store: drops::Store&) {
    if !redstone::has_pending_popped_drops() { return; }
    g_rs_popped_drops.clear();
    let _ = redstone::drain_pending_popped_drops(g_rs_popped_drops);
    if !command::g_gamerules.do_tile_drops {
        g_rs_popped_drops.clear();
        return;
    }
    for i in g_rs_popped_drops.len {
        let pd = g_rs_popped_drops[i];
        let pld = loot::eval_block_loot(pd.old_state, false, 0, w.rng_state);
        if !item::is_empty(pld.stack) {
            let _ = drops::spawn_dim(drop_store, pd.dim, pd.x + 0.5, pd.y + 0.5, pd.z + 0.5, pld.stack);
        }
    }
    g_rs_popped_drops.clear();
}

fn flush_pending_campfire_drops(drop_store: drops::Store&) {
    if g_campfire_drops.len == 0 { return; }
    for &cd in g_campfire_drops {
        let _ = drops::spawn_with_vel_dim(
            drop_store,
            cd.dim,
            cd.x + 0.5,
            cd.y + 0.5,
            cd.z + 0.5,
            0.0,
            0.2,
            0.0,
            cd.item,
            10,
        );
    }
    g_campfire_drops.clear();
}

fn tick_due_fire(w: world::World&, players: player::Manager&) {
    g_due_fire.clear();
    world::drain_due_fire(w, g_due_fire);
    if g_due_fire.len == 0 { return; }
    g_fire_players.clear();
    for &fp in players.players {
        if fp.online && svtw_coord_in_i32_range(fp.x) && svtw_coord_in_i32_range(fp.y) && svtw_coord_in_i32_range(fp.z) {
            g_fire_players.push(fire::PlayerPos {
                dim: fp.dim,
                x:   floor(fp.x) as i32,
                y:   floor(fp.y) as i32,
                z:   floor(fp.z) as i32,
            });
        }
    }
    g_ignited_tnt.clear();
    let frules = fire::FireRules {
        do_fire_tick:                     command::g_gamerules.do_fire_tick,
        fire_spread_radius_around_player: command::g_gamerules.fire_spread_radius_around_player,
    };
    var fire_jrng = w.java_rng;
    for &ft in g_due_fire {
        let fres = fire::tick_fire_block(w, ft.dim, ft.x, ft.y, ft.z, fire_jrng, frules, g_fire_players, g_ignited_tnt);
        if !fres.extinguished && fres.next_delay_ticks > 0 {
            world::schedule_tick(w, ft.dim, ft.x, ft.y, ft.z, fres.next_delay_ticks, world::TICK_KIND_FIRE, world::TICK_PRIORITY_NORMAL);
        }
    }
    w.java_rng = fire_jrng;
    if command::g_gamerules.tnt_explodes {
        for &tnt in g_ignited_tnt {
            let _ = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, tnt.dim, tnt.x, tnt.y, tnt.z);
        }
    }
}

fn tick_hoppers_single_pass(w: world::World&, containers: container::Store&) {
    for i in containers.hoppers.len {
        if !containers.hoppers[i].active { continue; }
        let dim = containers.hoppers[i].dim;
        if dim != world::DIM_OVERWORLD && dim != world::DIM_NETHER && dim != world::DIM_END {
            continue;
        }
        let hx = containers.hoppers[i].x;
        let hy = containers.hoppers[i].y;
        let hz = containers.hoppers[i].z;
        if !redstone::is_hopper(world::get_block_dim(w, dim, hx, hy, hz)) { continue; }
        var h = containers.hoppers[i];
        let prev_locked = h.locked;
        let prev_cd = h.cooldown_ticks;
        let moved = redstone::tick_hopper_with_redstone_dim(w, dim, containers, hx, hy, hz, h);
        containers.hoppers[i] = h;
        if moved > 0 || h.locked != prev_locked || h.cooldown_ticks != prev_cd {
            containers.dirty = true;
        }
    }
}

fn tick_world_phase(
    rt:            Runtime&,
    w:             world::World&,
    players:       player::Manager&,
    containers:    container::Store&,
    java_srv:      java_proto::Server&,
    tick_start_ns: i64,
) {
    g_rt_sim_distance = if rt.cfg.java.simulation_distance > 0 {
        rt.cfg.java.simulation_distance
    } else {
        randomticks::DEFAULT_SIM_DISTANCE
    };
    w.block_changes.clear();
    var light_budget: i32 = DEFAULT_LIGHT_BUDGET;
    var sched_budget: i32 = DEFAULT_SCHED_BUDGET;
    if w.scheduled.len > 0 || w.pending_light_edits.len > 0 || w.dirty_light.len > 0 {
        let pre_world_ns = clock_ns() - tick_start_ns;
        if pre_world_ns >= MAINTENANCE_BUDGET_NS {
            light_budget = OVERLOAD_LIGHT_BUDGET;
            sched_budget = OVERLOAD_SCHED_BUDGET;
        } else if pre_world_ns >= WORLD_LIGHT_PRESSURE_NS {
            light_budget = PRESSURE_LIGHT_BUDGET;
        }
    }
    world::tick_budgeted(w, sched_budget, light_budget);
    if w.due_gravity.len > 0 {
        let _ = falling::spawn_due_from_world(g_falling, w);
    }
    if w.due_redstone.len > 0 {
        let _ = redstone::tick_scheduled_with_containers(w, containers);
        drain_redstone_queues(rt, w, players, java_srv);
    }
    if w.due_fluids.len > 0 {
        let _ = fluid::tick_scheduled(w);
    }
    tick_due_fire(w, players);
    if interact::dripleaf_active_count() > 0 {
        g_dripleaf_events.clear();
        let _ = interact::tick_big_dripleaf(w, g_dripleaf_events);
        for &ev in g_dripleaf_events {
            crossplay::broadcast_block_change_dim(java_srv, rt.bedrock_srv, players, ev.dim, ev.x, ev.y, ev.z, ev.new_state);
            if ev.has_sound {
                crossplay::broadcast_named_sound_dim(java_srv, rt.bedrock_srv, players, ev.dim, ev.java_sound, ev.bedrock_sound, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch);
            }
        }
    }
    if w.relit_chunks.len > 0 {
        let _ = crossplay::sync_relit_chunks_dim(java_srv, players, w);
    }
    if containers.furnaces.len > 0 {
        let _ = container::tick_furnaces(containers);
    }
    if containers.hoppers.len > 0 {
        tick_hoppers_single_pass(w, containers);
    }
    if containers.campfires.len > 0 {
        let _ = container::tick_campfires(containers, g_campfire_drops);
    }
}

fn tick_random_ticks_phase(
    w:             world::World&,
    players:       player::Manager&,
    drop_store:    drops::Store&,
    has_online:    bool,
    tick_start_ns: i64,
) {
    flush_pending_redstone_dispenses(drop_store);
    flush_pending_redstone_popped_drops(w, drop_store);
    flush_pending_campfire_drops(drop_store);
    if !(has_online && w.random_tick_speed > 0 && w.chunks.len > 0 && (clock_ns() - tick_start_ns) < RANDOM_TICK_BUDGET_NS) {
        return;
    }
    g_rt_drops.clear();
    g_rt_centers.clear();
    if players.players.len <= 1 {
        for &p in players.players {
            if p.online && svtw_coord_in_i32_range(p.x) && svtw_coord_in_i32_range(p.z) {
                g_rt_centers.push(randomticks::PlayerChunk {
                    cx:  world::floor_div16(floor(p.x) as i32),
                    cz:  world::floor_div16(floor(p.z) as i32),
                    dim: p.dim,
                });
            }
        }
    } else {
        g_rt_seen_gen++;
        if g_rt_seen_gen == 0 {
            for i in RT_SEEN_SLOTS {
                g_rt_seen_table[i].gen = 0;
            }
            g_rt_seen_gen = 1;
        }
        for &p in players.players {
            if !p.online || !svtw_coord_in_i32_range(p.x) || !svtw_coord_in_i32_range(p.z) { continue; }
            let pcx = world::floor_div16(floor(p.x) as i32);
            let pcz = world::floor_div16(floor(p.z) as i32);
            let hx:  u64 = pcx as! u32;
            let hz:  u64 = pcz as! u32;
            let hd:  u64 = p.dim as! u32;
            let h_u: u64 = (hx * 73856093) ^ (hz * 19349663) ^ (hd * 83492791);
            var slot = (h_u & 255) as i64;
            var dup = false;
            var inserted = false;
            for _ in RT_SEEN_SLOTS {
                let e .= g_rt_seen_table[slot];
                if e.gen != g_rt_seen_gen {
                    e.gen = g_rt_seen_gen;
                    e.cx = pcx;
                    e.cz = pcz;
                    e.dim = p.dim;
                    inserted = true;
                    break;
                }
                if e.cx == pcx && e.cz == pcz && e.dim == p.dim {
                    dup = true;
                    break;
                }
                slot = (slot + 1) & 255;
            }
            if !dup && !inserted {
                for &c in g_rt_centers {
                    if c.cx == pcx && c.cz == pcz && c.dim == p.dim {
                        dup = true;
                        break;
                    }
                }
            }
            if !dup {
                g_rt_centers.push(randomticks::PlayerChunk {
                    cx:  pcx,
                    cz:  pcz,
                    dim: p.dim,
                });
            }
        }
    }
    if g_rt_centers.len > 0 {
        let sim_dist = if g_rt_sim_distance > 0 {
            g_rt_sim_distance
        } else {
            randomticks::DEFAULT_SIM_DISTANCE
        };
        randomticks::tick_world_near_players_collect_drops(w, w.rng_state, w.random_tick_speed, g_rt_centers, sim_dist, g_rt_drops);
    }
    for &rd in g_rt_drops {
        let _ = drops::spawn_dim(drop_store, rd.dim, rd.x + 0.5, rd.y + 0.25, rd.z + 0.5, item::ItemStack { item_id: rd.item_id, count: rd.count });
    }
}

fn dispatch_anvil_impacts(
    rt:       Runtime&,
    players:  player::Manager&,
    mobs:     mob::Store&,
    java_srv: java_proto::Server&,
    impacts:  const falling::AnvilImpact[:],
) {
    for imp in impacts {
        crossplay::broadcast_anvil_impact_sound_dim(java_srv, rt.bedrock_srv, players, imp.dim, imp.x, imp.y, imp.z, imp.destroyed);
        if !is_finite(imp.damage) || !(imp.damage > 0.0) { continue; }
        for pi in players.players.len {
            let p .= players.players[pi];
            if !p.online || !p.alive || p.gamemode == 1 || p.gamemode == 3 { continue; }
            if p.dim != imp.dim { continue; }
            if p.x >= imp.x - 0.3 && p.x <= imp.x + 1.3 && p.z >= imp.z - 0.3 && p.z <= imp.z + 1.3 && p.y >= imp.y - 1.8 && p.y <= imp.y + 1.1 {
                let has_helmet = !item::is_empty(p.inventory[player::SLOT_HELMET]);
                let dmg, helm_loss = falling::anvil_helmet_mitigation(imp.damage, has_helmet);
                let dmg_f32 = dmg as f32;
                if !is_finite(dmg_f32) || !(dmg_f32 > 0.0) { continue; }
                if helm_loss > 0 {
                    let clamped_loss: i32 = if helm_loss > 65535 { 65535 } else { helm_loss };
                    let _ = item::damage_tool(p.inventory[player::SLOT_HELMET], clamped_loss as u16);
                }
                let died = player::apply_env_damage(p, dmg_f32, "falling_anvil", false);
                if p.edition == version::Edition.Java {
                    if died {
                        java_proto::sync_player_env_fatal_damage(java_srv, players, pi, "falling_anvil");
                    } else {
                        java_proto::sync_player_contact_damage(java_srv, players, pi, "falling_anvil");
                    }
                    crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, died, "falling_anvil");
                } else if died {
                    crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, rt.ticks_executed as! u64, "falling_anvil");
                } else {
                    p.pending_hurt = true;
                }
            }
        }
        for mi in mobs.mobs.len {
            if !mobs.mobs[mi].alive || mobs.mobs[mi].invuln_ticks > 0 { continue; }
            if mobs.mobs[mi].dim != imp.dim { continue; }
            let def = mob::def_by_id(mobs.mobs[mi].species);
            let mw, mh = mob::mob_hitbox_size(mobs.mobs[mi], def);
            let hw = mw * 0.5;
            let mx = mobs.mobs[mi].x;
            let my = mobs.mobs[mi].y;
            let mz = mobs.mobs[mi].z;
            if mx + hw >= imp.x && mx - hw <= imp.x + 1.0
                && mz + hw >= imp.z && mz - hw <= imp.z + 1.0
                && my + mh >= imp.y && my <= imp.y + 1.1 {
                let mob_dmg = imp.damage as f32;
                if is_finite(mob_dmg) && mob_dmg > 0.0 {
                    mobs.mobs[mi].invuln_ticks = 10;
                    let _ = mob::damage_mob(mobs, mi, mob_dmg);
                }
            }
        }
    }
}

fn tick_falling_blocks_phase(
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    java_srv:   java_proto::Server&,
) {
    if falling::active_count(g_falling) == 0 { return; }
    crossplay::sync_new_falling_blocks_dim(java_srv, rt.bedrock_srv, players, g_falling);
    falling::tick_world(g_falling, w, drop_store);
    g_anvil_impacts.clear();
    falling::drain_anvil_impacts(g_falling, g_anvil_impacts);
    if g_anvil_impacts.len > 0 {
        dispatch_anvil_impacts(rt, players, mobs, java_srv, g_anvil_impacts);
    }
    if w.block_changes.len > 0 {
        crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
        w.block_changes.clear();
    }
    crossplay::sync_falling_blocks_dim(java_srv, rt.bedrock_srv, players, g_falling);
}

fn snow_golem_biome_temp(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> f32 {
    if dim == world::DIM_NETHER { return 2.0; }
    let cx = world::floor_div16(bx);
    let cz = world::floor_div16(bz);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return 0.5; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], bx & 15, by, bz & 15);
    // Vanilla Java 26.3 hot biomes (> 1.0 melt, > 0.8 no snow trail).
    if biome == terrain::BIOME_NETHER_WASTES
        || biome == terrain::BIOME_SOUL_SAND_VALLEY
        || biome == terrain::BIOME_CRIMSON_FOREST
        || biome == terrain::BIOME_WARPED_FOREST
        || biome == terrain::BIOME_BASALT_DELTAS
        || biome == terrain::BIOME_DESERT
        || biome == terrain::BIOME_BADLANDS
        || biome == terrain::BIOME_ERODED_BADLANDS
        || biome == terrain::BIOME_WOODED_BADLANDS
        || biome == terrain::BIOME_SAVANNA
        || biome == terrain::BIOME_SAVANNA_PLATEAU
        || biome == terrain::BIOME_WINDSWEPT_SAVANNA
    {
        return 2.0;
    }
    if biome == terrain::BIOME_JUNGLE
        || biome == terrain::BIOME_BAMBOO_JUNGLE
        || biome == terrain::BIOME_SPARSE_JUNGLE
    {
        return 0.95;
    }
    return 0.5;
}

// Drains per-tick `combat_sim::g_projectiles.hits`, resolving server-side effects for
// `PROJ_ENDER_PEARL` (teleport, fall reset, 5.0 HP self-damage, 5% Endermite roll) and
// `PROJ_WIND_CHARGE` (attacker upward-boost fall reset & burst sound; direct 1.0 HP hit
// damage and radial 1.2m / 1.22x knockback are already applied by `tick_projectiles_full`).
fn drain_projectile_hits(
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    mobs:     mob::Store&,
    java_srv: java_proto::Server&,
) {
    if combat_sim::g_projectiles.hits.len == 0 { return; }
    for hi in combat_sim::g_projectiles.hits.len {
        let hit = combat_sim::g_projectiles.hits[hi];
        if hit.proj_kind == combat_sim::PROJ_ENDER_PEARL && hit.teleport_shooter {
            let pidx = player::find_by_entity_id(players, hit.shooter_id);
            if pidx < 0 || pidx >= players.players.len { continue; }
            if !players.players[pidx].online || !players.players[pidx].alive { continue; }
            if players.players[pidx].dim != hit.dim { continue; }
            let tx = if is_finite(hit.teleport_x) { hit.teleport_x } else { hit.x };
            let ty = if is_finite(hit.teleport_y) { hit.teleport_y } else { hit.y };
            let tz = if is_finite(hit.teleport_z) { hit.teleport_z } else { hit.z };
            if !is_finite(tx) || !is_finite(ty) || !is_finite(tz) { continue; }

            // Vanilla Java 26.3 ThrownEnderpearl.onHit(): 5% Endermite spawn at owner origin
            // when monster spawning is enabled (doMobSpawning && non-Peaceful).
            // No dedicated `mob::MOB_ENDERMITE` species exists yet; spawns via vanilla entity
            // ID 43 ("endermite", MOB_VANILLA_GENERIC) matching tick_boss_raid.goose.
            let origin_x = players.players[pidx].x;
            let origin_y = players.players[pidx].y;
            let origin_z = players.players[pidx].z;
            if command::g_gamerules.do_mob_spawning && w.difficulty > 0
                && is_finite(origin_x) && is_finite(origin_y) && is_finite(origin_z)
                && combat_sim::ender_pearl_spawns_endermite(w.rng_state) {
                let _ = mob::spawn_by_name_dim(mobs, "endermite", origin_x, origin_y, origin_z, hit.dim);
            }

            let old_dim = players.players[pidx].dim;
            players.players[pidx].x = tx;
            players.players[pidx].y = ty;
            players.players[pidx].z = tz;
            players.players[pidx].motion_x = 0.0;
            players.players[pidx].motion_y = 0.0;
            players.players[pidx].motion_z = 0.0;
            players.players[pidx].fall_distance = 0.0;
            players.players[pidx].last_fall_distance = 0.0;
            var tp_name: u8[..32] = "";
            player::copy_name(tp_name, players.players[pidx].username);
            crossplay::sync_player_teleport_dim(java_srv, rt.bedrock_srv, w, players, tp_name, old_dim);
            crossplay::broadcast_named_sound_dim(
                java_srv,
                rt.bedrock_srv,
                players,
                hit.dim,
                "minecraft:entity.player.teleport",
                "mob.endermen.portal",
                tx,
                ty,
                tz,
                1.0,
                1.0,
            );

            if players.players[pidx].gamemode != 1 && players.players[pidx].gamemode != 3 {
                let raw_self = if is_finite(hit.shooter_self_damage) && hit.shooter_self_damage > 0.0 {
                    hit.shooter_self_damage
                } else {
                    combat_sim::ENDER_PEARL_TELEPORT_DAMAGE
                };
                let self_dmg_raw = raw_self as f32;
                let self_dmg = if is_finite(self_dmg_raw) && self_dmg_raw > 0.0 {
                    self_dmg_raw
                } else {
                    combat_sim::ENDER_PEARL_TELEPORT_DAMAGE as f32
                };
                let died = player::apply_env_damage(players.players[pidx], self_dmg, "ender_pearl", false);
                if players.players[pidx].edition == version::Edition.Java {
                    if died {
                        java_proto::sync_player_env_fatal_damage(java_srv, players, pidx, "ender_pearl");
                    } else {
                        java_proto::sync_player_contact_damage(java_srv, players, pidx, "ender_pearl");
                    }
                    crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, players.players[pidx], died, "ender_pearl");
                } else if died {
                    crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pidx, rt.ticks_executed as! u64, "ender_pearl");
                } else {
                    players.players[pidx].pending_hurt = true;
                }
            }
        } else if hit.proj_kind == combat_sim::PROJ_WIND_CHARGE && hit.wind_burst {
            // Direct 1.0 HP hit damage and radial burst knockback (radius 1.2, mult 1.22) are
            // already applied in `combat_sim::tick_projectiles_full`. Reset attacker's fall
            // distance when propelled upward (Java 26.3 AbstractWindCharge parity).
            let pidx = player::find_by_entity_id(players, hit.shooter_id);
            if pidx >= 0 && pidx < players.players.len {
                let sp .= players.players[pidx];
                if sp.online && sp.alive && sp.dim == hit.dim
                    && (sp.push_vy > 0.0 || (sp.pending_kb && sp.pending_kb_y > 0.0)) {
                    sp.fall_distance = 0.0;
                    sp.last_fall_distance = 0.0;
                }
            }
            if is_finite(hit.x) && is_finite(hit.y) && is_finite(hit.z) {
                crossplay::broadcast_named_sound_dim(
                    java_srv,
                    rt.bedrock_srv,
                    players,
                    hit.dim,
                    "minecraft:entity.wind_charge.wind_burst",
                    "wind_charge.burst",
                    hit.x,
                    hit.y,
                    hit.z,
                    1.0,
                    1.0,
                );
            }
        }
    }
    combat_sim::g_projectiles.hits.clear();
}

fn tick_entities_phase(
    rt:            Runtime&,
    w:             world::World&,
    players:       player::Manager&,
    mobs:          mob::Store&,
    drop_store:    drops::Store&,
    java_srv:      java_proto::Server&,
    has_online:    bool,
    tick_start_ns: i64,
) {
    flush_pending_redstone_dispenses(drop_store);
    flush_pending_redstone_popped_drops(w, drop_store);
    flush_pending_campfire_drops(drop_store);
    if mobs.mobs.len > 0 {
        if has_online && mobs.has_new_mobs {
            crossplay::sync_new_mobs_dim(java_srv, rt.bedrock_srv, players, mobs);
        }
        mob::tick_all(mobs, w, players, w.rng_state);
        let sg_grief = command::g_gamerules.mob_griefing;
        let sg_melt_due = (w.age % mob::SNOW_GOLEM_MELT_INTERVAL) == 0;
        if sg_grief || sg_melt_due {
            for mi in mobs.mobs.len {
                if !mobs.mobs[mi].alive || mobs.mobs[mi].species != mob::MOB_SNOW_GOLEM { continue; }
                let mx = mobs.mobs[mi].x;
                let my = mobs.mobs[mi].y;
                let mz = mobs.mobs[mi].z;
                if !svtw_coord_in_i32_range(mx) || !svtw_coord_in_i32_range(my) || !svtw_coord_in_i32_range(mz) { continue; }
                let mdim = mobs.mobs[mi].dim;
                let prev_hp = mobs.mobs[mi].health;
                let bx = floor(mx) as i32;
                let by = floor(my) as i32;
                let bz = floor(mz) as i32;
                let btemp = snow_golem_biome_temp(w, mdim, bx, by, bz);
                var sg = mob::make_snow_golem_dim(mobs.mobs[mi].entity_id, mdim, mx, my, mz);
                sg.health = prev_hp;
                sg.alive = true;
                if sg_grief {
                    let _ = mob::tick_snow_golem_trail(sg, w, btemp, true);
                }
                if sg_melt_due {
                    sg.melt_ticks = mob::SNOW_GOLEM_MELT_INTERVAL - 1;
                    let in_rain = mdim == world::DIM_OVERWORLD && fire::is_raining_at(w, mdim, bx, by + 1, bz);
                    let in_water = blocks::is_water(world::get_block_or_air_dim(w, mdim, bx, by, bz));
                    mob::tick_snow_golem_environment(sg, btemp, in_rain, in_water);
                    if !sg.alive || (is_finite(prev_hp) && sg.health < prev_hp) {
                        let melt_dmg: f32 = if is_finite(prev_hp) && sg.health < prev_hp {
                            prev_hp - sg.health
                        } else {
                            1.0
                        };
                        let _ = mob::damage_mob(mobs, mi, melt_dmg);
                    }
                }
            }
        }
        if mobs.pending_sounds.len > 0 {
            let _ = crossplay::publish_mob_sounds(java_srv, rt.bedrock_srv, mobs, players);
        }
        if mobs.pending_projectiles.len > 0 {
            let _ = combat_sim::drain_mob_projectiles(mobs, combat_sim::g_projectiles);
        }
    }
    if combat_sim::g_projectiles.items.len > 0 {
        let _ = combat_sim::tick_projectiles_full(combat_sim::g_projectiles, w, players, mobs);
    }
    if combat_sim::g_projectiles.hits.len > 0 {
        drain_projectile_hits(rt, w, players, mobs, java_srv);
    }
    if mobs.pending_explosions.len > 0 {
        g_detonated.clear();
        let _ = combat_sim::process_mob_explosions_collect(
            mobs, w, players, command::g_gamerules.mob_griefing, g_detonated);
        for &q in g_detonated {
            crossplay::broadcast_explosion_dim(java_srv, rt.bedrock_srv, players, q.dim, q.x, q.y, q.z, q.power);
        }
    }
    if combat_sim::g_primed_tnt.items.len > 0 {
        crossplay::sync_new_primed_tnt_dim(java_srv, rt.bedrock_srv, players, combat_sim::g_primed_tnt);
        g_tnt_expls.clear();
        let _ = combat_sim::tick_primed_tnt(combat_sim::g_primed_tnt, w, players, mobs, g_tnt_expls);
        for &ex in g_tnt_expls {
            crossplay::broadcast_tnt_explosion_dim(java_srv, rt.bedrock_srv, players, ex.dim, ex.x, ex.y, ex.z, ex.power);
        }
        crossplay::sync_primed_tnt_dim(java_srv, rt.bedrock_srv, players, combat_sim::g_primed_tnt, w.age as! u64);
        combat_sim::compact_primed_tnt(combat_sim::g_primed_tnt);
    }
    if minecart::g_minecarts.items.len > 0 {
        crossplay::sync_new_minecarts_dim(java_srv, rt.bedrock_srv, players, minecart::g_minecarts);
        minecart::tick_all(minecart::g_minecarts, w, players);
        crossplay::sync_minecarts_dim(java_srv, rt.bedrock_srv, players, minecart::g_minecarts);
    }
    if w.block_changes.len > 0 {
        crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
        w.block_changes.clear();
    }
    if has_online {
        var need_combat_sync = false;
        for &p in players.players {
            if p.online && (p.pending_kb || p.pending_hurt || p.pending_crit || p.pending_shield_block) {
                need_combat_sync = true;
            }
            if p.pending_death_msg.len > 0 {
                crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, p.pending_death_msg);
                p.pending_death_msg.clear();
            }
        }
        if need_combat_sync {
            crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);
        }
    }
    if has_online && rt.cfg.world.spawn_mobs && command::g_gamerules.do_mob_spawning && (rt.ticks_executed % MOB_SPAWN_PERIOD_TICKS) == MOB_SPAWN_PHASE && (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
        let bedrock_spawn = config::eq_ignore_case(rt.cfg.world.spawn_mode, "bedrock");
        let _ = mobspawn::spawn_tick(w, players, mobs, w.rng_state, bedrock_spawn);
    }
    tick_boss_raid_and_spawners(g_boss_raid, rt, w, players, mobs, java_srv, has_online);
    if has_online && mobs.has_new_mobs {
        crossplay::sync_new_mobs_dim(java_srv, rt.bedrock_srv, players, mobs);
    }
    if drop_store.items.len > 0 || drop_store.orbs.len > 0 {
        if has_online {
            crossplay::sync_new_drops_dim(java_srv, rt.bedrock_srv, players, drop_store);
        }
        drops::tick_world(drop_store, w);
    }
}
