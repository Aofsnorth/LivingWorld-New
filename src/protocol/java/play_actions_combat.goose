// Java Edition Play-state melee combat, critical hit, punch, and food/item-use handlers.
namespace java_proto;

import math;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import gameplay.anticheat;
import entity.drops;
import entity.player;
import entity.mob;
import entity.combat_sim;
import entity.boat;
import entity.vehicle.minecart;
import plugin.plugin;
import world.world;
import world.hunger;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_world_items;

var g_combat_pkt: u8[>..] = [];

fn apply_melee_weapon_wear(s: Server&, c: JavaConn&, pmgr: player::Manager&, pidx: i64, atk_slot: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    if p.gamemode == GM_CREATIVE || p.gamemode == GM_SPECTATOR { return; }
    if atk_slot < 0 || atk_slot >= player::HOTBAR_SIZE { return; }
    let held = p.inventory[atk_slot];
    if item::is_empty(held) || item::max_durability(held.item_id) <= 0 { return; }
    let tk = item::props(held.item_id).tool_kind;
    var wear: u16 = match tk {
        Sword => 1,
        Axe => 2,
        Pickaxe => 2,
        Shovel => 2,
        _ => 0,
    };
    if wear == 0 {
        if item::is_hoe(held.item_id) {
            wear = 2;
        } else if held.item_id == item::id_by_name("minecraft:mace")
            || held.item_id == item::id_by_name("minecraft:trident") {
            wear = 1;
        }
    }
    if wear == 0 { return; }
    let broke = item::damage_tool(p.inventory[atk_slot], wear);
    c.state_id++;
    var spkt: u8[>..] = [];
    java_packets::encode_set_container_slot_stack(
        spkt,
        0,
        c.state_id,
        (36 + atk_slot) as i16,
        p.inventory[atk_slot],
    );
    send_conn(c, spkt);
    if broke {
        p.attack_ticks = 0;
        var bsnd: u8[>..] = [];
        java_packets::encode_sound(bsnd, "minecraft:entity.item.break", SOUND_CAT_PLAYERS, p.x, p.y + 1.0, p.z, 0.8, 0.9, 0);
        broadcast_play_dim(s, pmgr, p.dim, bsnd);
        var beq: u8[>..] = [];
        java_packets::encode_set_equipment(beq, p.entity_id, 0, item::empty_stack());
        broadcast_play_except_dim(s, pmgr, p.dim, c.fd, beq);
    }
}

fn can_java_crit_hit(p: player::Player&, w: world::World&, cd_strength: f64) -> bool {
    if !combat::is_bedrock_mechanics() && cd_strength <= combat::ATTACK_COOLDOWN_CRIT_THRESHOLD {
        return false;
    }
    if p.riding_entity_id > 0 || p.flying || p.swimming { return false; }
    if player::has_effect(p, player::EFFECT_BLINDNESS) || player::has_effect(p, player::EFFECT_SLOW_FALLING) {
        return false;
    }
    let in_water = player::is_player_in_water_dim(w, p.dim, p.x, p.y, p.z);
    let feet_blk = world::get_block_dim(w, p.dim, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if player::is_crit_blocking_block(feet_blk) { return false; }
    let falling = player::is_falling_for_crit(p);
    return combat::is_critical_hit(falling, false, p.sprinting, in_water);
}

fn handle_java_attack(
    s:          Server&,
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    let target_id, _, ok = codec::read_i32(payload, 0);
    if !ok { return; }
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p_atk .= pmgr.players[pidx];
    if p_atk.health <= 0.0 || p_atk.gamemode == GM_SPECTATOR { return; }
    let atk_slot = if p_atk.selected_slot < player::HOTBAR_SIZE { p_atk.selected_slot as i64 } else { 0 };
    let held = p_atk.inventory[atk_slot];
    let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
    let base_dmg = combat::weapon_damage(held_id);
    let cd_strength = player::attack_cooldown_strength(p_atk);
    // Query strength first. Vanilla ignores nonexistent targets before
    // entering Player.attack; an ignored packet cannot spend cooldown.
    let cd_mult = player::attack_cooldown_multiplier(p_atk);
    let scaled_dmg = base_dmg * cd_mult;
    let is_crit = can_java_crit_hit(p_atk, w, cd_strength);
    let final_dmg = if is_crit { combat::critical(scaled_dmg) } else { scaled_dmg };
    let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
    let atk_exempt = p_atk.gamemode == GM_CREATIVE || p_atk.ac_profile.exempt;
    let atk_creative = p_atk.gamemode == GM_CREATIVE;
    let atk_eid = p_atk.entity_id;
    let atk_x = p_atk.x;
    let atk_y = p_atk.y;
    let atk_z = p_atk.z;
    let atk_yaw = p_atk.yaw;
    let atk_pitch = p_atk.pitch;
    let atk_sprinting = p_atk.sprinting;
    let atk_on_ground = p_atk.on_ground;

    let mc_hit, mc_broken = minecart::attack_minecart_dim(
        minecart::g_minecarts,
        p_atk.dim,
        target_id,
        final_dmg as f32,
        p_atk.gamemode == GM_CREATIVE,
        drop_store,
        pmgr,
    );
    if mc_hit {
        pmgr.players[c.player_idx].attack_ticks = 0;
        if !mc_broken {
            var hurt: u8[>..] = [];
            java_packets::encode_hurt_animation(hurt, target_id, 0.0);
            broadcast_play_dim(s, pmgr, p_atk.dim, hurt);
        }
        return;
    }

    let bidx = boat::find_by_entity_id(target_id);
    if bidx >= 0 {
        let bt = boat::g_boats[bidx];
        let bdim = bt.dim;
        if bdim != p_atk.dim {
            return;
        }
        let bdx = bt.x - p_atk.x;
        let bdy = bt.y - p_atk.y;
        let bdz = bt.z - p_atk.z;
        if !atk_exempt && (bdx * bdx + bdy * bdy + bdz * bdz) > 42.25 {
            return;
        }
        pmgr.players[c.player_idx].attack_ticks = 0;
        let broken, old_rider, drop_item, bx, by, bz = boat::damage_boat(
            bidx,
            final_dmg as f32,
            p_atk.gamemode == GM_CREATIVE,
            boat::ORIGIN_JAVA,
        );
        var bpkt: u8[>..] = [];
        if broken {
            if old_rider > 0 {
                for ri in pmgr.players.len {
                    if pmgr.players[ri].entity_id == old_rider && pmgr.players[ri].riding_entity_id == target_id {
                        pmgr.players[ri].riding_entity_id = -1;
                        break;
                    }
                }
                java_packets::encode_set_passengers(bpkt, target_id, 0);
            }
            java_packets::encode_remove_entity(bpkt, target_id);
            java_packets::encode_sound(bpkt, "minecraft:block.wood.break", SOUND_CAT_PLAYERS, bx, by, bz, 0.8, 1.0, 0);
            broadcast_play_dim(s, pmgr, bdim, bpkt);
            if p_atk.gamemode != GM_CREATIVE && drop_item != item::ITEM_AIR {
                let _ = drops::spawn_dim(drop_store, bdim, bx, by + 0.3, bz, item::ItemStack { item_id: drop_item, count: 1 });
            }
        } else {
            java_packets::encode_hurt_animation(bpkt, target_id, 0.0);
            java_packets::encode_sound(bpkt, "minecraft:block.wood.hit", SOUND_CAT_PLAYERS, bx, by, bz, 0.8, 1.0, 0);
            broadcast_play_dim(s, pmgr, bdim, bpkt);
        }
        return;
    }

    let midx = mob::find_by_entity_id(mobs, target_id);
    if midx >= 0 {
        let m = mobs.mobs[midx];
        if !anticheat::check_player_attack_dim(p_atk.username, p_atk.dim, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, m.dim, m.x, m.y + 0.9, m.z, atk_exempt) {
            return;
        }
        if !plugin::emit_attack(p_atk.username, "mob", final_dmg as f32) {
            return;
        }
        pmgr.players[c.player_idx].attack_ticks = 0;
        if pmgr.players[c.player_idx].gamemode != GM_CREATIVE {
            hunger::exhaust_attack(pmgr.players[c.player_idx].hunger_state);
        }
        if pmgr.players[c.player_idx].sprinting {
            pmgr.players[c.player_idx].sprinting = false;
            pmgr.players[c.player_idx].meta_dirty = true;
        }
        let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, p_atk.entity_id, final_dmg as f32, kb.x, kb.z);
        let is_knockback = atk_sprinting && cd_strength > combat::ATTACK_COOLDOWN_CRIT_THRESHOLD;
        let is_sweep = dealt && combat::is_sweep_attack(held_id, cd_strength, atk_on_ground, is_crit, atk_sprinting);
        broadcast_player_attack_sound(s, pmgr, c.player_idx, dealt, is_crit, is_knockback, is_sweep, cd_strength);
        if dealt {
            apply_melee_weapon_wear(s, c, pmgr, c.player_idx, atk_slot);
            var hurt: u8[>..] = [];
            java_packets::encode_hurt_animation(hurt, target_id, 0.0);
            if is_crit {
                java_packets::encode_animate_effect(hurt, target_id, ANIM_CRIT_EFFECT);
            }
            broadcast_play_dim(s, pmgr, mobs.mobs[midx].dim, hurt);
            if killed {
                var mdrops: item::ItemStack[>..] = [];
                let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, mdrops);
                for ds in mdrops {
                    if !item::is_empty(ds) {
                        let _ = drops::spawn_dim(drop_store, mobs.mobs[midx].dim, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                    }
                }
                if xp > 0 {
                    let _ = drops::spawn_xp_split_dim(drop_store, mobs.mobs[midx].dim, xp, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z);
                }
            }
            if is_sweep {
                let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
                if sw_dmg > 0.0 {
                    let cx = m.x;
                    let cy = m.y;
                    let cz = m.z;
                    for si in mobs.mobs.len {
                        if si == midx || !mobs.mobs[si].alive { continue; }
                        let dy = mobs.mobs[si].y - cy;
                        if dy > 1.0 || dy < -1.0 { continue; }
                        let sdx = mobs.mobs[si].x - cx;
                        let sdz = mobs.mobs[si].z - cz;
                        if sdx * sdx + sdz * sdz > 1.0 { continue; }
                        let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, p_atk.entity_id, sw_dmg as f32, 0.0, 0.0);
                        if sdealt {
                            var shurt: u8[>..] = [];
                            java_packets::encode_hurt_animation(shurt, mobs.mobs[si].entity_id, 0.0);
                            broadcast_play_dim(s, pmgr, mobs.mobs[si].dim, shurt);
                            if skilled {
                                var sdrops: item::ItemStack[>..] = [];
                                let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, sdrops);
                                for ds in sdrops {
                                    if !item::is_empty(ds) {
                                        let _ = drops::spawn_dim(drop_store, mobs.mobs[si].dim, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z, ds);
                                    }
                                }
                                if sxp > 0 {
                                    let _ = drops::spawn_xp_split_dim(drop_store, mobs.mobs[si].dim, sxp, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z);
                                }
                            }
                        }
                    }
                }
            }
        }
    } else {
        // PvP against another online player (Java or Bedrock) with vanilla knockback
        for ti in pmgr.players.len {
            if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                let vt_x = pmgr.players[ti].x;
                let vt_y = pmgr.players[ti].y;
                let vt_z = pmgr.players[ti].z;
                let vt_on_ground = pmgr.players[ti].on_ground;
                let vt_mx = pmgr.players[ti].motion_x;
                let vt_my = pmgr.players[ti].motion_y;
                let vt_mz = pmgr.players[ti].motion_z;
                if !anticheat::check_player_attack_dim(pmgr.players[pidx].username, pmgr.players[pidx].dim, atk_x, atk_y, atk_z, atk_yaw, atk_pitch, pmgr.players[ti].dim, vt_x, vt_y + 1.0, vt_z, atk_exempt) {
                    break;
                }
                if !plugin::emit_attack(pmgr.players[pidx].username, pmgr.players[ti].username, final_dmg as f32) {
                    break;
                }
                pmgr.players[pidx].attack_ticks = 0;
                if !atk_creative {
                    hunger::exhaust_attack(pmgr.players[pidx].hunger_state);
                }
                if pmgr.players[pidx].sprinting {
                    pmgr.players[pidx].sprinting = false;
                    pmgr.players[pidx].meta_dirty = true;
                }
                player::record_damage_cause(pmgr.players[ti], "player", pmgr.players[pidx].username);
                // Pass attacker world X/Z for vanilla 180-degree frontal shield blocking & axe disable.
                let dealt, _ = player::apply_melee_damage_from(pmgr.players[ti], scaled_dmg, is_crit, held_id, atk_x, atk_z);
                let is_knockback = atk_sprinting && cd_strength > combat::ATTACK_COOLDOWN_CRIT_THRESHOLD;
                if dealt > 0.0 {
                    apply_melee_weapon_wear(s, c, pmgr, pidx, atk_slot);
                    let is_sweep = combat::is_sweep_attack(held_id, cd_strength, atk_on_ground, is_crit, atk_sprinting);
                    if pmgr.players[ti].edition == version::Edition.Java {
                        // Grounded non-sprint knockback uses the direction between the
                        // players, independently of the attacker's sweep-particle yaw.
                        let dx = atk_x - vt_x;
                        let dz = atk_z - vt_z;
                        let grounded_hit = vt_on_ground && !atk_sprinting && (dx != 0.0 || dz != 0.0);
                        const HIT_KNOCKBACK: f32 = 0.4;
                        let hit_motion = if grounded_hit {
                            let motion = combat::Vec3 { x: vt_mx, y: vt_my, z: vt_mz };
                            combat::knockback(motion, HIT_KNOCKBACK, dx, dz, 0.0, true)
                        } else { kb };
                        pmgr.players[ti].kb_grace_ticks = 10;
                        sync_player_melee_hit(
                            s,
                            pmgr,
                            pidx,
                            ti,
                            dealt,
                            cd_strength,
                            is_crit,
                            is_knockback,
                            is_sweep,
                            hit_motion.x,
                            hit_motion.y,
                            hit_motion.z,
                        );
                        if is_crit {
                            var jcrit: u8[>..] = [];
                            java_packets::encode_animate_effect(jcrit, target_id, ANIM_CRIT_EFFECT);
                            broadcast_play_dim(s, pmgr, pmgr.players[ti].dim, jcrit);
                        }
                    } else {
                        broadcast_player_attack_sound(s, pmgr, pidx, true, is_crit, is_knockback, is_sweep, cd_strength);
                        pmgr.players[ti].pending_kb = true;
                        pmgr.players[ti].kb_grace_ticks = 10;
                        pmgr.players[ti].pending_kb_x = kb.x;
                        pmgr.players[ti].pending_kb_y = kb.y;
                        pmgr.players[ti].pending_kb_z = kb.z;
                        pmgr.players[ti].pending_hurt = true;
                        pmgr.players[ti].pending_hurt_yaw = atk_yaw;
                        if is_crit { pmgr.players[ti].pending_crit = true; }
                    }
                } else {
                    broadcast_player_attack_sound(s, pmgr, pidx, false, false, false, false, cd_strength);
                }
                break;
            }
        }
    }
}

fn handle_java_use_item(
    s:          Server&,
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let slot = if pmgr.players[pidx].selected_slot < player::HOTBAR_SIZE { pmgr.players[pidx].selected_slot as i64 } else { 0 };
    if try_use_java_bucket(s, c, slot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
        return;
    }
    let p .= pmgr.players[pidx];
    let held = p.inventory[slot];
    if !item::is_empty(held) {
        let pot_item = item::id_by_name("minecraft:potion");
        let splash_item = item::id_by_name("minecraft:splash_potion");
        let linger_item = item::id_by_name("minecraft:lingering_potion");
        if held.item_id == pot_item {
            let _ = player::apply_potion_effects(p, held.potion_id, false, false);
            if p.gamemode != GM_CREATIVE {
                let bottle_id = item::id_by_name("minecraft:glass_bottle");
                if p.inventory[slot].count <= 1 {
                    p.inventory[slot] = item::ItemStack { item_id: bottle_id, count: 1 };
                } else {
                    p.inventory[slot].count--;
                    let _ = player::give_item(p, item::ItemStack { item_id: bottle_id, count: 1 });
                }
                sync_hotbar(c, p);
            }
            g_combat_pkt.clear();
            java_packets::encode_set_health(g_combat_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
            send_conn(c, g_combat_pkt);
            return;
        }
        if held.item_id == splash_item || held.item_id == linger_item {
            let _ = combat_sim::spawn_thrown_potion_dim(
                combat_sim::g_projectiles,
                p.entity_id,
                p.x,
                p.y + combat_sim::PLAYER_EYE_HEIGHT,
                p.z,
                p.yaw,
                p.pitch,
                held.potion_id,
                held.item_id == linger_item,
                p.dim,
            );
            if p.gamemode != GM_CREATIVE {
                if p.inventory[slot].count <= 1 {
                    p.inventory[slot] = item::empty_stack();
                    p.attack_ticks = 0;
                } else {
                    p.inventory[slot].count--;
                }
                sync_hotbar(c, p);
            }
            return;
        }
        let pr = item::props(held.item_id);
        let always = item::always_edible(held.item_id);
        if pr.food_points > 0 && (p.hunger_state.food < 20 || always || p.gamemode == GM_CREATIVE) {
            hunger::eat(p.hunger_state, pr.food_points, pr.food_saturation);
            if held.item_id == item::id_by_name("minecraft:enchanted_golden_apple") {
                // Vanilla Java 26.3 Enchanted Golden Apple: Regen II (20s), Resistance I (5m), Fire Res I (5m), Absorption IV (2m)
                let _ = player::apply_effect(p, player::EFFECT_REGENERATION, 1, 400);
                let _ = player::apply_effect(p, player::EFFECT_RESISTANCE, 0, 6000);
                let _ = player::apply_effect(p, player::EFFECT_FIRE_RESISTANCE, 0, 6000);
                let _ = player::apply_effect(p, player::EFFECT_ABSORPTION, 3, 2400);
            } else if held.item_id == item::id_by_name("minecraft:golden_apple") {
                // Vanilla Java 26.3 Golden Apple: Regen II (5s), Absorption I (2m)
                let _ = player::apply_effect(p, player::EFFECT_REGENERATION, 1, 100);
                let _ = player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 2400);
            }
            if p.gamemode != GM_CREATIVE {
                if p.inventory[slot].count <= 1 {
                    p.inventory[slot] = item::empty_stack();
                    p.attack_ticks = 0;
                } else {
                    p.inventory[slot].count--;
                }
                sync_hotbar(c, p);
            }
            g_combat_pkt.clear();
            java_packets::encode_set_health(g_combat_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
            send_conn(c, g_combat_pkt);
        }
    }
}

fn handle_java_punch(s: Server&, c: JavaConn&, payload: const u8[:], pmgr: player::Manager&) {
    // Java 26.3 punch is the empty-payload attack reset, not merely an
    // observer animation. Oracle punch immediately before attack yields
    // the zero-tick strength (0.21 HP bare hand, 1.21 HP iron sword).
    if payload.len != 0 { return; }
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    p.attack_ticks = 0;
    p.pending_swing = true;
    g_combat_pkt.clear();
    java_packets::encode_entity_animation(g_combat_pkt, p.entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_combat_pkt);
}
