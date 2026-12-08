// Java Edition Play-state UseItemOn block interaction, container opening, and placement dispatch.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import command.state.advancement;
import world.chunk;
import world.world;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.mob;
import entity.sound;
import entity.combat_sim;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_slots;
import protocol.java.play_actions_containers;
import protocol.java.play_world_place;
import protocol.java.play_world_items;
import protocol.java.play_world_move;

// EFFECT_RELAY_BELL_RING is defined in protocol.java.transport_vitals.
const EFFECT_RELAY_DOOR_TOGGLE: u8 = 5;

// Reusable scratch buffers for handle_play_use_item_on_inner (non-reentrant packet handler).
var g_pwi_tname: u8[>..] = [];
var g_pwi_name:  u8[>..] = [];
var g_pwi_canon: u8[>..] = [];
var g_pwi_pkt:   u8[>..] = [];

// Lazily cached item IDs and advancement index for hotpath interaction checks.
var g_pwi_ids_init:          bool = false;
var g_pwi_flint_and_steel:   u16  = 0;
var g_pwi_fire_charge:       u16  = 0;
var g_pwi_wheat_seeds:       u16  = 0;
var g_pwi_pumpkin_seeds:     u16  = 0;
var g_pwi_melon_seeds:       u16  = 0;
var g_pwi_beetroot_seeds:    u16  = 0;
var g_pwi_torchflower_seeds: u16  = 0;
var g_pwi_pitcher_pod:       u16  = 0;
var g_pwi_nether_wart:       u16  = 0;
var g_pwi_adv_honey_idx:     i64  = -2;

fn pwi_ensure_item_ids() {
    if g_pwi_ids_init { return; }
    g_pwi_flint_and_steel = item::id_by_name("minecraft:flint_and_steel");
    g_pwi_fire_charge = item::id_by_name("minecraft:fire_charge");
    g_pwi_wheat_seeds = item::id_by_name("minecraft:wheat_seeds");
    g_pwi_pumpkin_seeds = item::id_by_name("minecraft:pumpkin_seeds");
    g_pwi_melon_seeds = item::id_by_name("minecraft:melon_seeds");
    g_pwi_beetroot_seeds = item::id_by_name("minecraft:beetroot_seeds");
    g_pwi_torchflower_seeds = item::id_by_name("minecraft:torchflower_seeds");
    g_pwi_pitcher_pod = item::id_by_name("minecraft:pitcher_pod");
    g_pwi_nether_wart = item::id_by_name("minecraft:nether_wart");
    g_pwi_ids_init = true;
}

fn pwi_is_seed_item(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    pwi_ensure_item_ids();
    return id == g_pwi_wheat_seeds
        || id == g_pwi_pumpkin_seeds
        || id == g_pwi_melon_seeds
        || id == g_pwi_beetroot_seeds
        || id == g_pwi_torchflower_seeds
        || id == g_pwi_pitcher_pod
        || id == g_pwi_nether_wart;
}

// Vanilla Java 26.3 #minecraft:enchantment_power_transmitter (= #minecraft:replaceable block tag).
// Block tags match by block type across all states (including snow[layers=2..8]), excluding the
// 4 LUT-flagged blocks outside #minecraft:replaceable and including the 5 tag members lacking FLAG_REPLACEABLE.
fn is_enchantment_power_transmitter(blk: u16) -> bool {
    if blocks::is_air_like(blk) { return true; }
    g_pwi_name.clear();
    blocks::append_name(blk, g_pwi_name);
    if blocks::is_replaceable(blk) {
        return g_pwi_name != "minecraft:firefly_bush"
            && g_pwi_name != "minecraft:pink_petals"
            && g_pwi_name != "minecraft:sculk_vein"
            && g_pwi_name != "minecraft:wildflowers";
    }
    return g_pwi_name == "minecraft:snow"
        || g_pwi_name == "minecraft:crimson_roots"
        || g_pwi_name == "minecraft:hanging_roots"
        || g_pwi_name == "minecraft:nether_sprouts"
        || g_pwi_name == "minecraft:resin_clump"
        || g_pwi_name == "minecraft:warped_roots";
}

// Count valid minecraft:bookshelf blocks in the vanilla 5x5x2 ring (|dx|==2 || |dz|==2, dy 0..1)
// around (bx, by, bz), requiring the intermediate block at (bx + dx/2, by + dy, bz + dz/2) to
// satisfy #minecraft:enchantment_power_transmitter, capped at 15.
fn count_enchanting_bookshelves_dim(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var shelves: i32 = 0;
    var dz:      i32 = -2;
    while dz <= 2 {
        var dx: i32 = -2;
        while dx <= 2 {
            if dx == -2 || dx == 2 || dz == -2 || dz == 2 {
                let mid_x = bx + dx / 2;
                let mid_z = bz + dz / 2;
                var dy: i32 = 0;
                while dy < 2 {
                    let sy = by + dy;
                    g_pwi_name.clear();
                    blocks::append_name(world::get_block_dim(w, dim, bx + dx, sy, bz + dz), g_pwi_name);
                    if g_pwi_name == "minecraft:bookshelf"
                        && is_enchantment_power_transmitter(world::get_block_dim(w, dim, mid_x, sy, mid_z))
                    {
                        shelves++;
                        if shelves >= 15 { return 15; }
                    }
                    dy++;
                }
            }
            dx++;
        }
        dz++;
    }
    return shelves;
}

// Close any previously open container (and refund transient cursor/craft/enchant items to inventory
// or world drops) before opening a new screen so reopening never silently deletes held items.
fn pwi_close_prior_container(
    s:                Server&,
    c:                JavaConn&,
    w:                world::World&,
    pmgr:             player::Manager&,
    drop_store:       drops::Store&,
    keep_same_barrel: bool,
) {
    if !keep_same_barrel {
        close_open_barrel_for_conn(s, c, w, pmgr);
    }
    let prev_wid = c.open_window_id;
    var has_transient = prev_wid > 0 || c.drag_active || !item::is_empty(c.cursor);
    if !has_transient {
        for i in 9 {
            if !item::is_empty(c.craft_grid[i]) {
                has_transient = true;
                break;
            }
        }
    }
    if !has_transient {
        for ei in 2 {
            if !item::is_empty(c.enchant_slots[ei]) {
                has_transient = true;
                break;
            }
        }
    }
    if has_transient {
        handle_container_close(c, pmgr, drop_store);
    }
    if prev_wid > 0 {
        g_pwi_pkt.clear();
        java_packets::encode_container_close(g_pwi_pkt, prev_wid);
        send_conn(c, g_pwi_pkt);
    }
}

// Matching chest-type helper for Vanilla double-chest lid-blocking checks (BH-R1-194):
// only same-type chests (minecraft:chest <-> minecraft:chest, minecraft:trapped_chest <->
// minecraft:trapped_chest) pair; adjacent barrels, shulker boxes, or mismatched chests do not.
fn pwi_is_matching_chest_block(blk: u16, is_trapped: bool) -> bool {
    if !is_trapped && blk == blocks::CHEST { return true; }
    g_pwi_name.clear();
    blocks::append_name(blk, g_pwi_name);
    if is_trapped {
        return g_pwi_name == "minecraft:trapped_chest";
    }
    return g_pwi_name == "minecraft:chest";
}

fn pwi_is_blocked_partner_chest_at(w: world::World&, dim: i32, nx: i32, by: i32, nz: i32, is_trapped: bool) -> bool {
    return pwi_is_matching_chest_block(world::get_block_dim(w, dim, nx, by, nz), is_trapped)
        && blocks::is_redstone_solid(world::get_block_dim(w, dim, nx, by + 1, nz));
}

fn pwi_has_blocked_partner_chest(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32, is_trapped: bool) -> bool {
    return pwi_is_blocked_partner_chest_at(w, dim, bx + 1, by, bz, is_trapped)
        || pwi_is_blocked_partner_chest_at(w, dim, bx - 1, by, bz, is_trapped)
        || pwi_is_blocked_partner_chest_at(w, dim, bx, by, bz + 1, is_trapped)
        || pwi_is_blocked_partner_chest_at(w, dim, bx, by, bz - 1, is_trapped);
}

fn jvwi_is_tnt_block(blk: u16) -> bool {
    if blk == blocks::TNT { return true; }
    if blocks::is_air_like(blk) { return false; }
    g_pwi_name.clear();
    blocks::append_name(blk, g_pwi_name);
    return g_pwi_name == "minecraft:tnt";
}

// Dimension-aware UseItemOn resync helper reusing g_pwi_pkt so Nether/End functional
// interactions do not overwrite client blocks with Overworld state at the same coordinates.
fn send_use_item_on_resync_dim(c: JavaConn&, w: world::World&, dim: i32, bx: i32, by: i32, bz: i32, face: i32) {
    let ax, ay, az = java_offset_by_face(bx, by, bz, face);
    g_pwi_pkt.clear();
    java_packets::encode_block_update(g_pwi_pkt, bx, by, bz, world::get_block_dim(w, dim, bx, by, bz));
    if (ax != bx || ay != by || az != bz) && ay >= chunk::dim_min_y(dim) && ay <= chunk::dim_max_y(dim) {
        java_packets::encode_block_update(g_pwi_pkt, ax, ay, az, world::get_block_dim(w, dim, ax, ay, az));
    }
    send_conn(c, g_pwi_pkt);
}

fn handle_play_use_item_on_inner(
    s:          Server&,
    c:          JavaConn&,
    hand:       i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    cy:         f32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if !pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].health <= 0.0 {
        return;
    }
    let pdim = pmgr.players[c.player_idx].dim;
    let dim_min_y = chunk::dim_min_y(pdim);
    let dim_max_y = chunk::dim_max_y(pdim);
    if by < dim_min_y || by > dim_max_y {
        return;
    }
    if !within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz) {
        // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleUseItemOn returns immediately
        // when out of interact reach without emitting BlockUpdate resync packets (ICR-S9-01).
        return;
    }
    if hand != 0 {
        // Offhand UseItemOn often fires right after main-hand placement/interact;
        // do not re-open containers or place from main hand on offhand packets.
        send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
        return;
    }
    let target_blk = world::get_block_dim(w, pdim, bx, by, bz);
    let sneaking = pmgr.players[c.player_idx].sneaking;
    let slot_pre = pmgr.players[c.player_idx].selected_slot as i64;
    let has_held_item = slot_pre >= 0 && slot_pre < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot_pre]);
    if !sneaking || !has_held_item {
        g_pwi_tname.clear();
        blocks::append_name(target_blk, g_pwi_tname);
        if target_blk == blocks::CRAFTING_TABLE || g_pwi_tname == "minecraft:crafting_table" {
            if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR {
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            pwi_close_prior_container(s, c, w, pmgr, drop_store, false);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_CRAFTING;
            c.open_is_ender_chest = false;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            for i in 9 { c.craft_grid[i] = item::empty_stack(); }
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, MENU_TYPE_CRAFTING, "Crafting");
            encode_empty_top_container_content(g_pwi_pkt, wid, c.state_id, CRAFTING_TOP_SLOT_COUNT, pmgr.players[c.player_idx], c.cursor);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        let is_shulker = g_pwi_tname.len >= 11 && g_pwi_tname[g_pwi_tname.len - 11..] == "shulker_box";
        if target_blk == blocks::CHEST || g_pwi_tname == "minecraft:chest" || g_pwi_tname == "minecraft:trapped_chest" || g_pwi_tname == "minecraft:barrel" || g_pwi_tname == "minecraft:ender_chest" || is_shulker {
            let is_barrel = g_pwi_tname == "minecraft:barrel";
            let is_ender = g_pwi_tname == "minecraft:ender_chest";
            let is_trapped = g_pwi_tname == "minecraft:trapped_chest";
            let is_spectator = pmgr.players[c.player_idx].gamemode == GM_SPECTATOR;
            if is_ender && is_spectator {
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            let is_lid_chest = !is_barrel && !is_shulker;
            var chest_blocked = is_lid_chest && by < dim_max_y && blocks::is_redstone_solid(world::get_block_dim(w, pdim, bx, by + 1, bz));
            if !chest_blocked && is_lid_chest && !is_ender && by < dim_max_y {
                if pwi_has_blocked_partner_chest(w, pdim, bx, by, bz, is_trapped) {
                    chest_blocked = true;
                }
            }
            if chest_blocked {
                // Vanilla Java 26.3 ChestBlock.isChestBlockedAt / EnderChestBlock.useWithoutItem:
                // A redstone-conducting solid block directly above either half blocks opening,
                // while still consuming the interaction (no OpenScreen, no held-block placement).
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            let same_open_barrel = is_barrel && c.open_window_id > 0 && c.open_dim == pdim && c.open_bx == bx && c.open_by == by && c.open_bz == bz;
            pwi_close_prior_container(s, c, w, pmgr, drop_store, same_open_barrel);
            let wtype: i32 = if is_shulker { MENU_TYPE_SHULKER_BOX } else { MENU_TYPE_GENERIC_9X3 };
            let title: const u8[:] = if is_barrel {
                "Barrel"
            } else if is_ender {
                "Ender Chest"
            } else if is_shulker {
                "Shulker Box"
            } else {
                "Chest"
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_is_ender_chest = is_ender;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            if is_ender {
                g_pwi_pkt.clear();
                java_packets::encode_open_screen(g_pwi_pkt, wid, wtype, title);
                encode_ender_chest_content(g_pwi_pkt, wid, c.state_id, pmgr.players[c.player_idx], c.cursor);
                send_conn(c, g_pwi_pkt);
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            // Do not synthesize structure loot from nearby blocks on open (BH-R1-207):
            // unopened chests keep only persisted contents / immutable generation-time loot.
            let cidx = container::ensure_chest_dim(containers, pdim, bx, by, bz);
            if is_barrel && !is_spectator {
                let _ = set_barrel_open_state_dim(s, w, pmgr, pdim, bx, by, bz, true);
            }
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, wtype, title);
            encode_chest_content(g_pwi_pkt, wid, c.state_id, containers.chests[cidx], pmgr.players[c.player_idx], c.cursor);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT || g_pwi_tname == "minecraft:furnace" || g_pwi_tname == "minecraft:blast_furnace" || g_pwi_tname == "minecraft:smoker" {
            pwi_close_prior_container(s, c, w, pmgr, drop_store, false);
            let wtype: i32 = if g_pwi_tname == "minecraft:blast_furnace" {
                MENU_TYPE_BLAST_FURNACE
            } else if g_pwi_tname == "minecraft:smoker" {
                MENU_TYPE_SMOKER
            } else {
                MENU_TYPE_FURNACE
            };
            let title: const u8[:] = if wtype == MENU_TYPE_BLAST_FURNACE {
                "Blast Furnace"
            } else if wtype == MENU_TYPE_SMOKER {
                "Smoker"
            } else {
                "Furnace"
            };
            let fkind = if wtype == MENU_TYPE_BLAST_FURNACE {
                container::FurnaceKind.BlastFurnace
            } else if wtype == MENU_TYPE_SMOKER {
                container::FurnaceKind.Smoker
            } else {
                container::FurnaceKind.Regular
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_is_ender_chest = false;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            let fidx = container::ensure_furnace_kind_dim(containers, pdim, bx, by, bz, fkind);
            let f = containers.furnaces[fidx];
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, wtype, title);
            encode_furnace_content(g_pwi_pkt, wid, c.state_id, containers.furnaces[fidx], pmgr.players[c.player_idx], c.cursor);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 0, f.burn_ticks as i16);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 1, f.burn_max as i16);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 2, f.cook_ticks as i16);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 3, container::cook_time_for(f.kind) as i16);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if g_pwi_tname == "minecraft:enchanting_table" {
            if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR {
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            pwi_close_prior_container(s, c, w, pmgr, drop_store, false);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_ENCHANTMENT;
            c.open_is_ender_chest = false;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            c.enchant_slots[0] = item::empty_stack();
            c.enchant_slots[1] = item::empty_stack();
            c.enchant_bookshelves = count_enchanting_bookshelves_dim(w, pdim, bx, by, bz);
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, MENU_TYPE_ENCHANTMENT, "Enchant");
            encode_enchant_content(g_pwi_pkt, wid, c.state_id, c, pmgr.players[c.player_idx], c.cursor);
            encode_refresh_enchant_offers(c, w, g_pwi_pkt);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR {
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if player::is_bed_block(target_blk) && pdim == world::DIM_OVERWORLD {
            let bed_res = interact::interact_bed(w, pdim, bx, by, bz);
            if bed_res.is_bed_occupied {
                g_pwi_pkt.clear();
                java_packets::encode_system_chat(g_pwi_pkt, "This bed is occupied", true);
                send_conn(c, g_pwi_pkt);
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
            if !pmgr.players[c.player_idx].sleeping {
                let is_night = world::can_sleep(w);
                let slept = player::start_sleep(pmgr.players[c.player_idx], bx, by, bz, target_blk, is_night);
                if g_pwi_tname != "minecraft:straw_bed" {
                    g_pwi_pkt.clear();
                    java_packets::encode_system_chat(g_pwi_pkt, "Respawn point set", false);
                    send_conn(c, g_pwi_pkt);
                }
                if slept {
                    let _ = command::trigger_sleep_in_bed(command::g_advancements, pmgr.players[c.player_idx].username);
                } else {
                    g_pwi_pkt.clear();
                    java_packets::encode_system_chat(g_pwi_pkt, "You can sleep only at night or during thunderstorms", true);
                    send_conn(c, g_pwi_pkt);
                }
            }
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if redstone::is_bell(target_blk) {
            var bell_dir: i32 = if face >= 2 && face <= 5 { face } else { 2 };
            if face < 2 || face > 5 {
                g_pwi_canon.clear();
                blocks::append_canonical_state(target_blk, g_pwi_canon);
                if java_has_sub(g_pwi_canon, "facing=south") { bell_dir = 3; }
                else if java_has_sub(g_pwi_canon, "facing=west") { bell_dir = 4; }
                else if java_has_sub(g_pwi_canon, "facing=east") { bell_dir = 5; }
            }
            g_pwi_pkt.clear();
            java_packets::encode_block_event(g_pwi_pkt, bx, by, bz, 1, bell_dir as u8, java_packets::JAVA_BLOCK_ID_BELL);
            broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
            g_pwi_pkt.clear();
            java_packets::encode_sound(g_pwi_pkt, "minecraft:block.bell.use", SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0, 0);
            broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
            g_pwi_pkt.clear();
            java_packets::encode_entity_animation(g_pwi_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_pwi_pkt);
            pmgr.players[c.player_idx].pending_swing = true;
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay { kind: EFFECT_RELAY_BELL_RING, entity_id: c.entity_id, x: bx, y: by, z: bz, data: bell_dir, dim: pdim });
            }
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if g_pwi_tname == "minecraft:brewing_stand" {
            pwi_close_prior_container(s, c, w, pmgr, drop_store, false);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = MENU_TYPE_BREWING_STAND;
            c.open_is_ender_chest = false;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            let bidx = ensure_java_brewing_stand_dim(pdim, bx, by, bz);
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, MENU_TYPE_BREWING_STAND, "Brewing Stand");
            encode_brewing_stand_content(g_pwi_pkt, wid, c.state_id, g_java_brewing_stands[bidx], pmgr.players[c.player_idx], c.cursor);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 0, g_java_brewing_stands[bidx].data.brew_ticks as i16);
            java_packets::encode_set_container_data(g_pwi_pkt, wid, 1, g_java_brewing_stands[bidx].data.fuel_uses as i16);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        let ws_jtype, _, ws_title, is_ws = interact::workstation_menu_info(g_pwi_tname);
        if is_ws {
            pwi_close_prior_container(s, c, w, pmgr, drop_store, false);
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = ws_jtype;
            c.open_is_ender_chest = false;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.open_dim = pdim;
            c.state_id++;
            g_pwi_pkt.clear();
            java_packets::encode_open_screen(g_pwi_pkt, wid, ws_jtype, ws_title);
            encode_workstation_container_content(g_pwi_pkt, wid, c.state_id, ws_jtype, pmgr.players[c.player_idx], c.cursor);
            send_conn(c, g_pwi_pkt);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if is_java_spawn_protected(s, w, pdim, pmgr.players[c.player_idx].username, bx, bz) {
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        let fslot = pmgr.players[c.player_idx].selected_slot as i64;
        let held_id: u16 = if fslot >= 0 && fslot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[fslot]) {
            pmgr.players[c.player_idx].inventory[fslot].item_id
        } else {
            item::ITEM_AIR
        };
        let bc_before = w.block_changes.len;
        let fres = if player::is_bed_block(target_blk) && pdim != world::DIM_OVERWORLD {
            interact::interact_bed(w, pdim, bx, by, bz)
        } else {
            interact::interact_functional_block_dim(
                w,
                pdim,
                bx,
                by,
                bz,
                held_id,
                pmgr.players[c.player_idx].hunger_state.food,
                pmgr.players[c.player_idx].gamemode == GM_CREATIVE,
                false,
            )
        };
        if fres.handled {
            var all_relayed = true;
            if fres.block_changed {
                if s.pending_blocks.len >= MAX_PENDING_RELAYS {
                    all_relayed = false;
                }
                broadcast_block_update_dim(s, pmgr, pdim, bx, by, bz, fres.new_state);
                if g_pwi_tname == "minecraft:campfire" || g_pwi_tname == "minecraft:soul_campfire" {
                    let _ = container::campfire_set_lit_dim(containers, pdim, bx, by, bz, redstone::get_prop_bool(fres.new_state, "lit"));
                }
            }
            if fres.has_second_block {
                if s.pending_blocks.len >= MAX_PENDING_RELAYS {
                    all_relayed = false;
                }
                broadcast_block_update_dim(s, pmgr, pdim, fres.second_x, fres.second_y, fres.second_z, fres.second_state);
            }
            // Broadcast additional block changes emitted by functional interactions (e.g., the 9
            // minecraft:end_portal interior blocks on End Portal Frame ignition) immediately before
            // BlockChangedAck and across all dimensions (Phase-0 sync_world only drains Overworld).
            let bc_after = w.block_changes.len;
            for bi in bc_before..bc_after {
                let bc = w.block_changes[bi];
                if bc.dim != pdim {
                    all_relayed = false;
                    continue;
                }
                if fres.block_changed && bc.x == bx && bc.y == by && bc.z == bz { continue; }
                if fres.has_second_block && bc.x == fres.second_x && bc.y == fres.second_y && bc.z == fres.second_z { continue; }
                if s.pending_blocks.len >= MAX_PENDING_RELAYS {
                    all_relayed = false;
                }
                broadcast_block_update_dim(s, pmgr, pdim, bc.x, bc.y, bc.z, bc.new_state);
            }
            if all_relayed && bc_after > bc_before {
                while w.block_changes.len > bc_before {
                    let _ = w.block_changes.pop();
                }
            }
            // Skip standalone sound packet when trigger_explosion fires because encode_explode
            // already embeds minecraft:entity.generic.explode with playSound = true.
            if fres.has_sound && fres.java_sound.len > 0 && !fres.trigger_explosion {
                g_pwi_pkt.clear();
                java_packets::encode_sound(g_pwi_pkt, fres.java_sound, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch, 0);
                broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
            }
            if fres.add_food > 0 {
                hunger::eat(pmgr.players[c.player_idx].hunger_state, fres.add_food, fres.add_saturation);
                let _ = command::trigger_consume_food(command::g_advancements, pmgr.players[c.player_idx].username);
                g_pwi_pkt.clear();
                let p_f .= pmgr.players[c.player_idx];
                java_packets::encode_set_health(g_pwi_pkt, p_f.health, p_f.hunger_state.food, p_f.hunger_state.saturation);
                send_conn(c, g_pwi_pkt);
            }
            if fres.set_respawn {
                pmgr.players[c.player_idx].has_respawn_point = true;
                pmgr.players[c.player_idx].respawn_dim = pdim;
                pmgr.players[c.player_idx].respawn_x = bx + 0.5;
                pmgr.players[c.player_idx].respawn_y = by + 1.0;
                pmgr.players[c.player_idx].respawn_z = bz + 0.5;
            }
            if fres.chat_message.len > 0 {
                g_pwi_pkt.clear();
                java_packets::encode_system_chat(g_pwi_pkt, fres.chat_message, false);
                send_conn(c, g_pwi_pkt);
            }
            if fres.anger_bees {
                mob::queue_bee_hive_anger_dim(pdim, bx, by, bz, pmgr.players[c.player_idx].entity_id, 2);
            }
            if fres.safely_harvested_honey {
                if g_pwi_adv_honey_idx == -2 {
                    g_pwi_adv_honey_idx = command::find_advancement_index("minecraft:husbandry/safely_harvest_honey");
                }
                if g_pwi_adv_honey_idx >= 0 {
                    let hlo, hhi = command::adv_bit_at(g_pwi_adv_honey_idx);
                    let _ = command::adv_apply_masks(command::g_advancements, pmgr.players[c.player_idx].username, hlo, hhi, true);
                }
            }
            var inv_dirty = false;
            if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && fslot >= 0 && fslot < player::HOTBAR_SIZE {
                if fres.replace_held_id != item::ITEM_AIR {
                    if pmgr.players[c.player_idx].inventory[fslot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    } else {
                        pmgr.players[c.player_idx].inventory[fslot].count--;
                        let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                        if !player::give_item(pmgr.players[c.player_idx], rep_st) {
                            let p_r .= pmgr.players[c.player_idx];
                            let _ = drops::spawn_dim(drop_store, pdim, p_r.x, p_r.y + 0.5, p_r.z, rep_st);
                        }
                    }
                    inv_dirty = true;
                } else if fres.consume_held && pmgr.players[c.player_idx].inventory[fslot].count > 0 {
                    pmgr.players[c.player_idx].inventory[fslot].count--;
                    if pmgr.players[c.player_idx].inventory[fslot].count == 0 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::empty_stack();
                    }
                    inv_dirty = true;
                }
            }
            if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
                let gst = item::ItemStack { item_id: fres.give_item_id, count: fres.give_item_count };
                if !player::give_item(pmgr.players[c.player_idx], gst) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.8, bz + 0.5, gst);
                }
                inv_dirty = true;
            }
            if inv_dirty {
                c.state_id++;
                sync_hotbar(c, pmgr.players[c.player_idx]);
                if fres.replace_held_id != item::ITEM_AIR {
                    g_pwi_name.clear();
                    item::append_name(fres.replace_held_id, g_pwi_name);
                    let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, g_pwi_name);
                }
                if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
                    g_pwi_name.clear();
                    item::append_name(fres.give_item_id, g_pwi_name);
                    let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, g_pwi_name);
                }
            }
            if fres.trigger_explosion {
                let exp_x = bx + 0.5;
                let exp_y = by + 0.5;
                let exp_z = bz + 0.5;
                let exp_power: f32 = if fres.explosion_power > 0.0 { fres.explosion_power } else { 5.0 };
                let exp_bc_before = w.block_changes.len;
                let eres = combat_sim::explode_detailed_dim(w, pdim, pmgr, mobs, exp_x, exp_y, exp_z, exp_power, true);
                for tnt_hit in eres.tnt_ignitions {
                    let _ = combat_sim::spawn_primed_tnt_chain_dim(combat_sim::g_primed_tnt, w, pdim, tnt_hit.x, tnt_hit.y, tnt_hit.z);
                }
                if s.conns.len > 0 && eres.blocks.len > 0 {
                    g_pwi_pkt.clear();
                    for eb in eres.blocks {
                        java_packets::encode_block_update(g_pwi_pkt, eb.x, eb.y, eb.z, blocks::AIR);
                    }
                    broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
                }
                var exp_all_relayed = eres.blocks.len == eres.destroyed;
                for eb in eres.blocks {
                    if s.pending_blocks.len < MAX_PENDING_RELAYS {
                        s.pending_blocks.push(JavaBlockRelay { x: eb.x, y: eb.y, z: eb.z, state: blocks::AIR, dim: pdim });
                    } else {
                        exp_all_relayed = false;
                        break;
                    }
                }
                if exp_all_relayed && w.block_changes.len > exp_bc_before {
                    while w.block_changes.len > exp_bc_before {
                        let _ = w.block_changes.pop();
                    }
                }
                for ph in eres.players {
                    if ph.damage > 0.0 && ph.player_idx >= 0 && ph.player_idx < pmgr.players.len {
                        sync_player_health_by_idx_dim(s, pmgr, ph.player_idx);
                    }
                }
                if s.conns.len > 0 {
                    g_pwi_pkt.clear();
                    java_packets::encode_explode(g_pwi_pkt, exp_x, exp_y, exp_z, exp_power);
                    broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
                }
            }
            if fres.trigger_redstone {
                trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, bx, by, bz);
            }
            g_pwi_pkt.clear();
            java_packets::encode_entity_animation(g_pwi_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_pwi_pkt);
            pmgr.players[c.player_idx].pending_swing = true;
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
        if (g_pwi_tname == "minecraft:campfire" || g_pwi_tname == "minecraft:soul_campfire") && held_id != item::ITEM_AIR {
            if container::campfire_add_item_dim(containers, pdim, bx, by, bz, held_id) {
                let _ = container::campfire_set_lit_dim(containers, pdim, bx, by, bz, redstone::get_prop_bool(target_blk, "lit"));
                if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && fslot >= 0 && fslot < player::HOTBAR_SIZE && pmgr.players[c.player_idx].inventory[fslot].count > 0 {
                    pmgr.players[c.player_idx].inventory[fslot].count--;
                    if pmgr.players[c.player_idx].inventory[fslot].count == 0 {
                        pmgr.players[c.player_idx].inventory[fslot] = item::empty_stack();
                    }
                    c.state_id++;
                    sync_hotbar(c, pmgr.players[c.player_idx]);
                }
                g_pwi_pkt.clear();
                java_packets::encode_entity_animation(g_pwi_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
                broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_pwi_pkt);
                pmgr.players[c.player_idx].pending_swing = true;
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
        }
        if redstone::interact_block_dim(w, pdim, bx, by, bz) {
            let new_st = world::get_block_dim(w, pdim, bx, by, bz);
            broadcast_block_update_dim(s, pmgr, pdim, bx, by, bz, new_st);
            g_pwi_name.clear();
            blocks::append_name(new_st, g_pwi_name);
            g_pwi_canon.clear();
            blocks::append_canonical_state(new_st, g_pwi_canon);
            if is_java_door_name(g_pwi_name) {
                let other_y = if java_has_sub(g_pwi_canon, "half=lower") { by + 1 } else { by - 1 };
                if other_y >= dim_min_y && other_y <= dim_max_y {
                    broadcast_block_update_dim(s, pmgr, pdim, bx, other_y, bz, world::get_block_dim(w, pdim, bx, other_y, bz));
                }
            }
            let is_open_now = java_has_sub(g_pwi_canon, "open=true");
            let dsnd_name = sound::door_toggle_sound(g_pwi_name, is_open_now);
            if dsnd_name.len > 0 {
                g_pwi_pkt.clear();
                java_packets::encode_sound(g_pwi_pkt, dsnd_name, SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0, 0);
                broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(JavaEffectRelay { kind: EFFECT_RELAY_DOOR_TOGGLE, entity_id: c.entity_id, x: bx, y: by, z: bz, data: new_st, dim: pdim });
                }
            }
            g_pwi_pkt.clear();
            java_packets::encode_entity_animation(g_pwi_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
            broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_pwi_pkt);
            pmgr.players[c.player_idx].pending_swing = true;
            trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, bx, by, bz);
            send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
            return;
        }
    }
    if pmgr.players[c.player_idx].gamemode == GM_SPECTATOR
        || is_java_spawn_protected(s, w, pdim, pmgr.players[c.player_idx].username, bx, bz)
    {
        send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
        return;
    }
    let slot = pmgr.players[c.player_idx].selected_slot as i64;
    if jvwi_is_tnt_block(target_blk) && slot >= 0 && slot < player::HOTBAR_SIZE {
        let held_ign = pmgr.players[c.player_idx].inventory[slot];
        if !item::is_empty(held_ign) {
            pwi_ensure_item_ids();
            let is_flint = g_pwi_flint_and_steel != item::ITEM_AIR && held_ign.item_id == g_pwi_flint_and_steel;
            let is_fire_charge = g_pwi_fire_charge != item::ITEM_AIR && held_ign.item_id == g_pwi_fire_charge;
            if is_flint || is_fire_charge {
                let tnt_id = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, pdim, bx, by, bz);
                if tnt_id >= 0 {
                    if world::get_block_dim(w, pdim, bx, by, bz) != blocks::AIR {
                        world::set_block_dim(w, pdim, bx, by, bz, blocks::AIR);
                    }
                    broadcast_block_update_dim(s, pmgr, pdim, bx, by, bz, blocks::AIR);
                    g_pwi_pkt.clear();
                    java_packets::encode_sound(g_pwi_pkt, "minecraft:entity.tnt.primed", SOUND_CAT_BLOCKS, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0, 0);
                    broadcast_play_dim(s, pmgr, pdim, g_pwi_pkt);
                    if is_fire_charge && pmgr.players[c.player_idx].gamemode != GM_CREATIVE && pmgr.players[c.player_idx].inventory[slot].count > 0 {
                        pmgr.players[c.player_idx].inventory[slot].count--;
                        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                        }
                        c.state_id++;
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                    }
                    g_pwi_pkt.clear();
                    java_packets::encode_entity_animation(g_pwi_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
                    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_pwi_pkt);
                    pmgr.players[c.player_idx].pending_swing = true;
                }
                send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
                return;
            }
        }
    }
    if try_place_java_minecart(s, c, slot, bx, by, bz, w, pmgr) {
        send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
        return;
    }
    if try_use_java_spawn_egg(s, c, slot, bx, by, bz, face, w, pmgr, mobs) {
        send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
        return;
    }
    if try_use_java_bucket(s, c, slot, true, bx, by, bz, face, w, pmgr, drop_store) {
        if slot >= 0 && slot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
            g_pwi_name.clear();
            item::append_name(pmgr.players[c.player_idx].inventory[slot].item_id, g_pwi_name);
            let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, g_pwi_name);
        }
        send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
        return;
    }
    var held_before_place: u16 = item::ITEM_AIR;
    if slot >= 0 && slot < player::HOTBAR_SIZE && !item::is_empty(pmgr.players[c.player_idx].inventory[slot]) {
        held_before_place = pmgr.players[c.player_idx].inventory[slot].item_id;
    }
    if held_before_place != item::ITEM_AIR {
        let prev_swing = pmgr.players[c.player_idx].pending_swing;
        pmgr.players[c.player_idx].pending_swing = false;
        place_java_block(s, c, slot, bx, by, bz, face, cy, target_blk, w, pmgr, containers);
        let placed = pmgr.players[c.player_idx].pending_swing;
        if prev_swing {
            pmgr.players[c.player_idx].pending_swing = true;
        }
        if placed && pwi_is_seed_item(held_before_place) {
            let _ = command::trigger_plant_seed(command::g_advancements, pmgr.players[c.player_idx].username);
        }
    }
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleUseItemOn always sends
    // BlockUpdate resync packets for both target and face-adjacent blocks on any
    // in-reach UseItemOn, including empty-hand non-interactive hits (ICR-W7-05-A).
    send_use_item_on_resync_dim(c, w, pdim, bx, by, bz, face);
}
