// Java Edition Play-state block placement, door/bed helpers, and container content encoders.
namespace java_proto;

import core.access;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import gameplay.anticheat;
import gameplay.permission;
import plugin.plugin;
import world.chunk;
import world.world;
import world.terrain;
import world.redstone;
import entity.player;
import entity.boss;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;

const CHEST_CONTENT_SLOT_COUNT:   i32 = 63; // 27 chest + 27 main + 9 hotbar
const FURNACE_CONTENT_SLOT_COUNT: i32 = 39; // 3 furnace + 27 main + 9 hotbar
const END_PODIUM_RIM_OFFSET:      i32 = 3;  // cardinal bedrock rim at (±3, podium_y, 0) and (0, podium_y, ±3)

struct EndPodiumCrystalState {
    seed:             i64  = 0,
    seed_init:        bool = false,
    podium_y:         i32  = boss::EXIT_PORTAL_Y,
    rim_mask:         u8   = 0, // bit 0: (0,-3), bit 1: (0,+3), bit 2: (-3,0), bit 3: (+3,0)
    respawn_pending:  bool = false,
    pending_crystals: i32  = 0,
}

// Hoisted non-aliasing module-level scratch buffers for zero-allocation Play placement & container packets.
var g_jp_chest_body:   u8[>..] = [];
var g_jp_furnace_body: u8[>..] = [];
var g_jp_resync_pkt:   u8[>..] = [];
var g_jp_prop_next:    u8[>..] = [];
var g_jp_door_st:      u8[>..] = [];
var g_jp_bed_st:       u8[>..] = [];
var g_jp_reject_pkt:   u8[>..] = [];
var g_jp_place_bname:  u8[>..] = [];
var g_jp_sw_pkt:       u8[>..] = [];
var g_jp_eq_pkt:       u8[>..] = [];
var g_jp_spawn_perms = permission::Engine {};
var g_jp_end_podium = EndPodiumCrystalState {};
var g_jp_end_crystal_init: bool = false;
var g_jp_end_crystal_item: u16  = item::ITEM_AIR;

fn within_block_interact_reach(p: player::Player&, bx: i32, by: i32, bz: i32) -> bool {
    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let ex = p.x;
    let ey = p.y + eye_off;
    let ez = p.z;
    let min_x = bx as f64;
    let max_x = (bx + 1) as f64;
    let min_y = by as f64;
    let max_y = (by + 1) as f64;
    let min_z = bz as f64;
    let max_z = (bz + 1) as f64;
    let cx = if ex < min_x { min_x } else if ex > max_x { max_x } else { ex };
    let cy = if ey < min_y { min_y } else if ey > max_y { max_y } else { ey };
    let cz = if ez < min_z { min_z } else if ez > max_z { max_z } else { ez };
    let dx = cx - ex;
    let dy = cy - ey;
    let dz = cz - ez;
    // Vanilla Java 26.3 ServerPlayer.canInteractWithBlock(pos, 1.0):
    // Creative BLOCK_INTERACTION_RANGE (5.0) + 1.0 = 6.0; Survival (4.5) + 1.0 = 5.5.
    let max_range = if p.gamemode == GM_CREATIVE { 6.0 } else { 5.5 };
    return dx * dx + dy * dy + dz * dz < max_range * max_range;
}

fn next_container_window_id(c: JavaConn&) -> i32 {
    var wid = c.next_window_id;
    if wid < 1 || wid > 100 {
        wid = 1;
    }
    c.next_window_id = if wid >= 100 { 1 } else { wid + 1 };
    return wid;
}

fn encode_chest_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    ch:       container::ChestData&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    g_jp_chest_body.clear();
    codec::write_i32(g_jp_chest_body, win_id);
    codec::write_i32(g_jp_chest_body, state_id);
    codec::write_i32(g_jp_chest_body, CHEST_CONTENT_SLOT_COUNT);
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jp_chest_body, ch.slots[i]); }
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jp_chest_body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jp_chest_body, p.inventory[i]); }
    java_packets::write_slot_stack(g_jp_chest_body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jp_chest_body);
}

fn encode_ender_chest_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    g_jp_chest_body.clear();
    codec::write_i32(g_jp_chest_body, win_id);
    codec::write_i32(g_jp_chest_body, state_id);
    codec::write_i32(g_jp_chest_body, CHEST_CONTENT_SLOT_COUNT);
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jp_chest_body, p.ender_chest[i]); }
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jp_chest_body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jp_chest_body, p.inventory[i]); }
    java_packets::write_slot_stack(g_jp_chest_body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jp_chest_body);
}

fn encode_furnace_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    f:        container::FurnaceData&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    g_jp_furnace_body.clear();
    codec::write_i32(g_jp_furnace_body, win_id);
    codec::write_i32(g_jp_furnace_body, state_id);
    codec::write_i32(g_jp_furnace_body, FURNACE_CONTENT_SLOT_COUNT);
    java_packets::write_slot_stack(g_jp_furnace_body, f.input);
    java_packets::write_slot_stack(g_jp_furnace_body, f.fuel);
    java_packets::write_slot_stack(g_jp_furnace_body, f.output);
    for i in CHEST_SLOT_COUNT { java_packets::write_slot_stack(g_jp_furnace_body, p.inventory[player::HOTBAR_SIZE + i]); }
    for i in player::HOTBAR_SIZE { java_packets::write_slot_stack(g_jp_furnace_body, p.inventory[i]); }
    java_packets::write_slot_stack(g_jp_furnace_body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, g_jp_furnace_body);
}

fn send_use_item_on_resync(c: JavaConn&, w: world::World&, bx: i32, by: i32, bz: i32, face: i32) {
    let ax, ay, az = java_offset_by_face(bx, by, bz, face);
    g_jp_resync_pkt.clear();
    java_packets::encode_block_update(g_jp_resync_pkt, bx, by, bz, world::get_block_dim(w, world::DIM_OVERWORLD, bx, by, bz));
    if ax != bx || ay != by || az != bz {
        java_packets::encode_block_update(g_jp_resync_pkt, ax, ay, az, world::get_block_dim(w, world::DIM_OVERWORLD, ax, ay, az));
    }
    send_conn(c, g_jp_resync_pkt);
}

fn java_offset_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn java_ends_with(s: const u8[:], suf: const u8[:]) -> bool {
    if s.len < suf.len { return false; }
    return s[s.len - suf.len..] == suf;
}

fn java_has_sub(s: const u8[:], sub: const u8[:]) -> bool {
    if sub.len == 0 { return true; }
    if s.len < sub.len { return false; }
    var i: i64 = 0;
    while i + sub.len <= s.len {
        if s[i..i + sub.len] == sub { return true; }
        i++;
    }
    return false;
}

fn is_java_door_name(name: const u8[:]) -> bool {
    return java_ends_with(name, "_door") && !java_ends_with(name, "_trapdoor");
}

fn is_java_bed_name(name: const u8[:]) -> bool {
    return java_ends_with(name, "_bed");
}

fn replace_canonical_prop(st: const u8[:], old_prop: const u8[:], new_prop: const u8[:]) -> u16, bool {
    if st.len < old_prop.len { return blocks::AIR, false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + old_prop.len <= st.len {
        if st[i..i + old_prop.len] == old_prop {
            if i == 0 || st[i - 1] == '[' || st[i - 1] == ',' {
                let end = i + old_prop.len;
                if end == st.len || st[end] == ',' || st[end] == ']' {
                    pos = i;
                    break;
                }
            }
        }
        i++;
    }
    if pos < 0 { return blocks::AIR, false; }
    g_jp_prop_next.clear();
    g_jp_prop_next.append(st[..pos]);
    g_jp_prop_next.append(new_prop);
    g_jp_prop_next.append(st[pos + old_prop.len..]);
    let nid = blocks::id_by_state_str(g_jp_prop_next);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
}

fn resolve_door_upper_half(lower_id: u16) -> u16, bool {
    g_jp_door_st.clear();
    blocks::append_canonical_state(lower_id, g_jp_door_st);
    return replace_canonical_prop(g_jp_door_st, "half=lower", "half=upper");
}

fn resolve_bed_head_half(foot_id: u16) -> u16, i32, i32, bool {
    g_jp_bed_st.clear();
    blocks::append_canonical_state(foot_id, g_jp_bed_st);
    let fdx, fdz, ok_f = world::state_facing_xz(g_jp_bed_st);
    if !ok_f { return blocks::AIR, 0, 0, false; }
    let nid, ok = replace_canonical_prop(g_jp_bed_st, "part=foot", "part=head");
    if ok { return nid, fdx, fdz, true; }
    return blocks::AIR, 0, 0, false;
}

fn java_dim_y_in_bounds(dim: i32, y: i32) -> bool {
    let min_y: i32 = if dim == world::DIM_OVERWORLD { -64 } else { 0 };
    let max_y: i32 = if dim == world::DIM_NETHER { 127 } else if dim == world::DIM_END { 255 } else { 319 };
    return y >= min_y && y <= max_y;
}

// Vanilla Java 26.3 DedicatedServer.isUnderSpawnProtection via permission::Engine SSoT
// (Overworld only; disabled when radius <= 0, no ops exist, or player has op_level >= 1).
fn is_java_spawn_protected_with_perms(
    s:        Server&,
    w:        world::World&,
    perms:    permission::Engine&,
    dim:      i32,
    username: const u8[:],
    bx:       i32,
    bz:       i32,
) -> bool {
    return permission::is_protected_spawn_block_in_dim(
        perms,
        username,
        dim,
        bx,
        bz,
        w.spawn_x,
        w.spawn_z,
        s.spawn_protection,
    );
}

// Preserved 6-arg wrapper for play_world_interact.goose and play_world_place.goose callers
// until handlers.goose / play_world.goose thread perms: permission::Engine&.
// Projects access::g_ops into a hoisted scratch Engine and delegates rule evaluation to
// permission::is_protected_spawn_block_in_dim (ICR-PL08-03).
fn is_java_spawn_protected(
    s:        Server&,
    w:        world::World&,
    dim:      i32,
    username: const u8[:],
    bx:       i32,
    bz:       i32,
) -> bool {
    if s.spawn_protection <= 0 || dim != world::DIM_OVERWORLD { return false; }
    if access::g_ops.entries.len == 0 { return false; }
    g_jp_spawn_perms.users.clear();
    for entry in access::g_ops.entries {
        if entry.len > 0 {
            permission::set_op(g_jp_spawn_perms, entry, true);
        }
    }
    return is_java_spawn_protected_with_perms(s, w, g_jp_spawn_perms, dim, username, bx, bz);
}

fn reject_java_placement(
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    px:         i32,
    py:         i32,
    pz:         i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    has_second: bool,
    sx:         i32,
    sy:         i32,
    sz:         i32,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    g_jp_reject_pkt.clear();
    let rdim = pmgr.players[c.player_idx].dim;
    if py >= chunk::MIN_Y && py <= chunk::MAX_Y {
        java_packets::encode_block_update(g_jp_reject_pkt, px, py, pz, world::get_block_dim(w, rdim, px, py, pz));
    }
    if (bx != px || by != py || bz != pz) && by >= chunk::MIN_Y && by <= chunk::MAX_Y {
        java_packets::encode_block_update(g_jp_reject_pkt, bx, by, bz, world::get_block_dim(w, rdim, bx, by, bz));
    }
    if has_second && sy >= chunk::MIN_Y && sy <= chunk::MAX_Y {
        java_packets::encode_block_update(g_jp_reject_pkt, sx, sy, sz, world::get_block_dim(w, rdim, sx, sy, sz));
    }
    if g_jp_reject_pkt.len > 0 {
        send_conn(c, g_jp_reject_pkt);
    }
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn end_crystal_item_id() -> u16 {
    if !g_jp_end_crystal_init {
        g_jp_end_crystal_item = item::id_by_name("minecraft:end_crystal");
        g_jp_end_crystal_init = true;
    }
    return g_jp_end_crystal_item;
}

fn end_podium_rim_bit(bx: i32, by: i32, bz: i32, podium_y: i32) -> u8 {
    if by != podium_y { return 0; }
    let dx = bx - boss::EXIT_PORTAL_X;
    let dz = bz - boss::EXIT_PORTAL_Z;
    if dx == 0 && dz == -END_PODIUM_RIM_OFFSET { return 0x01; }
    if dx == 0 && dz == END_PODIUM_RIM_OFFSET { return 0x02; }
    if dx == -END_PODIUM_RIM_OFFSET && dz == 0 { return 0x04; }
    if dx == END_PODIUM_RIM_OFFSET && dz == 0 { return 0x08; }
    return 0;
}

fn end_podium_crystal_count_mask(mask: u8) -> i32 {
    var cnt: i32 = 0;
    if (mask & 0x01) != 0 { cnt++; }
    if (mask & 0x02) != 0 { cnt++; }
    if (mask & 0x04) != 0 { cnt++; }
    if (mask & 0x08) != 0 { cnt++; }
    return cnt;
}

fn sync_end_podium_seed(seed: i64) -> i32 {
    if !g_jp_end_podium.seed_init || g_jp_end_podium.seed != seed {
        g_jp_end_podium = EndPodiumCrystalState {
            seed:             seed,
            seed_init:        true,
            podium_y:         terrain::end_exit_podium_y(seed),
            rim_mask:         0,
            respawn_pending:  false,
            pending_crystals: 0,
        };
    }
    return g_jp_end_podium.podium_y;
}

fn reset_end_podium_crystals() {
    g_jp_end_podium = EndPodiumCrystalState {};
}

fn end_podium_placed_crystal_count(seed: i64) -> i32 {
    if !g_jp_end_podium.seed_init || g_jp_end_podium.seed != seed { return 0; }
    return end_podium_crystal_count_mask(g_jp_end_podium.rim_mask);
}

fn has_pending_end_dragon_respawn() -> bool {
    return g_jp_end_podium.respawn_pending && boss::can_respawn_dragon(g_jp_end_podium.pending_crystals);
}

// Consumes a queued 4-crystal exit podium respawn request for `seed` (drained by server::tick_boss_raid_and_spawners).
fn consume_pending_end_dragon_respawn(seed: i64) -> i32 {
    if !g_jp_end_podium.respawn_pending || !g_jp_end_podium.seed_init || g_jp_end_podium.seed != seed {
        return 0;
    }
    let cnt = g_jp_end_podium.pending_crystals;
    g_jp_end_podium.rim_mask = 0;
    g_jp_end_podium.respawn_pending = false;
    g_jp_end_podium.pending_crystals = 0;
    return cnt;
}

// Vanilla Java 26.3 EndCrystalItem.useOn for The End: requires clicked BEDROCK or OBSIDIAN with air directly above,
// no intersecting player in the 1x2x1 volume above, and records the 4 cardinal exit podium rim slots
// ((±3, podium_y, 0), (0, podium_y, ±3)) to queue Ender Dragon respawn via has/consume_pending_end_dragon_respawn.
fn try_place_java_end_crystal(
    s:          Server&,
    c:          JavaConn&,
    slot:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
) -> bool {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return false; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return false; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    if item::is_empty(held) { return false; }
    let crystal_id = end_crystal_item_id();
    if crystal_id == item::ITEM_AIR || held.item_id != crystal_id { return false; }

    let gm = pmgr.players[c.player_idx].gamemode;
    let pdim = pmgr.players[c.player_idx].dim;
    if gm == GM_SPECTATOR
        || gm == GM_ADVENTURE
        || pdim != world::DIM_END
        || !java_dim_y_in_bounds(pdim, by)
        || !java_dim_y_in_bounds(pdim, by + 1)
        || (target_blk != blocks::BEDROCK && target_blk != blocks::OBSIDIAN) {
        reject_java_placement(c, w, pmgr, bx, by, bz, bx, by, bz, false, 0, 0, 0);
        return true;
    }
    let above_y = by + 1;
    let place_eye = anticheat::player_eye_height(
        pmgr.players[c.player_idx].sneaking,
        pmgr.players[c.player_idx].swimming,
        pmgr.players[c.player_idx].elytra_flying,
        pmgr.players[c.player_idx].sleeping,
    );
    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        pdim,
        pmgr.players[c.player_idx].x,
        pmgr.players[c.player_idx].y,
        pmgr.players[c.player_idx].z,
        place_eye,
        pdim,
        bx,
        by,
        bz,
        gm == GM_CREATIVE,
        pmgr.players[c.player_idx].ac_profile,
    );
    if !reach_ok
        || !blocks::is_air(world::get_block_dim(w, pdim, bx, above_y, bz))
        || player::block_intersects_any_player_dim(pmgr, pdim, bx, above_y, bz, 0.0, 2.0) {
        reject_java_placement(c, w, pmgr, bx, above_y, bz, bx, by, bz, false, 0, 0, 0);
        return true;
    }

    let podium_y = sync_end_podium_seed(w.seed);
    let rim_bit = end_podium_rim_bit(bx, by, bz, podium_y);
    if rim_bit != 0 {
        if (g_jp_end_podium.rim_mask & rim_bit) != 0 {
            reject_java_placement(c, w, pmgr, bx, above_y, bz, bx, by, bz, false, 0, 0, 0);
            return true;
        }
        g_jp_end_podium.rim_mask = g_jp_end_podium.rim_mask | rim_bit;
        let placed_count = end_podium_crystal_count_mask(g_jp_end_podium.rim_mask);
        if boss::can_respawn_dragon(placed_count) {
            g_jp_end_podium.respawn_pending = true;
            g_jp_end_podium.pending_crystals = placed_count;
        }
    }

    g_jp_sw_pkt.clear();
    java_packets::encode_entity_animation(g_jp_sw_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jp_sw_pkt);
    pmgr.players[c.player_idx].pending_swing = true;

    if gm != GM_CREATIVE && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        c.state_id++;
        sync_hotbar(c, pmgr.players[c.player_idx]);
        g_jp_eq_pkt.clear();
        java_packets::encode_set_equipment(g_jp_eq_pkt, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
        broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jp_eq_pkt);
    }
    return true;
}

fn place_java_block_with_perms(
    s:          Server&,
    c:          JavaConn&,
    slot:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    cy:         f32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
    containers: container::Store&,
    perms:      permission::Engine&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return; }
    if !pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].health <= 0.0 { return; }
    let gm = pmgr.players[c.player_idx].gamemode;
    if gm == GM_SPECTATOR || gm == GM_ADVENTURE {
        reject_java_placement(c, w, pmgr, bx, by, bz, bx, by, bz, false, 0, 0, 0);
        return;
    }
    if face < 0 || face > 5 {
        reject_java_placement(c, w, pmgr, bx, by, bz, bx, by, bz, false, 0, 0, 0);
        return;
    }
    if try_place_java_end_crystal(s, c, slot, bx, by, bz, target_blk, w, pmgr) {
        return;
    }
    let held = pmgr.players[c.player_idx].inventory[slot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place == blocks::AIR { return; }

    g_jp_place_bname.clear();
    blocks::append_name(base_place, g_jp_place_bname);
    // 1. Try double-slab merge on clicked block first
    let merged = blocks::try_merge_double_slab(target_blk, g_jp_place_bname, face, cy);
    let pdim = pmgr.players[c.player_idx].dim;
    if merged >= 0 {
        let merged_id = merged as u16;
        let merge_eye = anticheat::player_eye_height(
            pmgr.players[c.player_idx].sneaking,
            pmgr.players[c.player_idx].swimming,
            pmgr.players[c.player_idx].elytra_flying,
            pmgr.players[c.player_idx].sleeping,
        );
        let merge_reach_ok = anticheat::check_player_block_reach_dim_eye(
            pdim,
            pmgr.players[c.player_idx].x,
            pmgr.players[c.player_idx].y,
            pmgr.players[c.player_idx].z,
            merge_eye,
            pdim,
            bx,
            by,
            bz,
            pmgr.players[c.player_idx].gamemode == GM_CREATIVE,
            pmgr.players[c.player_idx].ac_profile,
        );
        if !java_dim_y_in_bounds(pdim, by)
            || !merge_reach_ok
            || is_java_spawn_protected_with_perms(s, w, perms, pdim, pmgr.players[c.player_idx].username, bx, bz)
            || !player::can_place_block_at_dim(pmgr, pdim, bx, by, bz, merged_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, bx, by, bz, merged_id) {
            reject_java_placement(c, w, pmgr, bx, by, bz, bx, by, bz, false, 0, 0, 0);
            return;
        }
        world::set_block_dim(w, pdim, bx, by, bz, merged_id);
        broadcast_block_update_dim(s, pmgr, pdim, bx, by, bz, merged_id);
        if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && pmgr.players[c.player_idx].inventory[slot].count > 0 {
            pmgr.players[c.player_idx].inventory[slot].count--;
            if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
            }
            c.state_id++;
            sync_hotbar(c, pmgr.players[c.player_idx]);
        }
        return;
    }

    // 2. Resolve target cell (lily pad on water places above water; otherwise replace if replaceable, else offset by face)
    var px = bx;
    var py = by;
    var pz = bz;
    if g_jp_place_bname == "minecraft:lily_pad" && blocks::is_water(target_blk) && !blocks::is_waterlogged(target_blk) {
        py = by + 1;
    } else if !blocks::is_replaceable(target_blk) {
        let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
        px = ox;
        py = oy;
        pz = oz;
    }
    if !java_dim_y_in_bounds(pdim, py)
        || is_java_spawn_protected_with_perms(s, w, perms, pdim, pmgr.players[c.player_idx].username, px, pz)
    {
        reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, false, 0, 0, 0);
        return;
    }
    let existing = world::get_block_dim(w, pdim, px, py, pz);
    let is_door = is_java_door_name(g_jp_place_bname);
    let is_bed = is_java_bed_name(g_jp_place_bname);
    if !blocks::is_replaceable(existing) {
        reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, is_door, px, py + 1, pz);
        return;
    }

    let resolved = blocks::resolve_placement_state(
        g_jp_place_bname,
        pmgr.players[c.player_idx].yaw,
        pmgr.players[c.player_idx].pitch,
        face,
        0.5,
        cy,
        0.5,
    );
    let final_id = if resolved != blocks::AIR { resolved } else { base_place };
    let place_eye = anticheat::player_eye_height(
        pmgr.players[c.player_idx].sneaking,
        pmgr.players[c.player_idx].swimming,
        pmgr.players[c.player_idx].elytra_flying,
        pmgr.players[c.player_idx].sleeping,
    );
    let place_reach_ok = anticheat::check_player_block_reach_dim_eye(
        pdim,
        pmgr.players[c.player_idx].x,
        pmgr.players[c.player_idx].y,
        pmgr.players[c.player_idx].z,
        place_eye,
        pdim,
        px,
        py,
        pz,
        pmgr.players[c.player_idx].gamemode == GM_CREATIVE,
        pmgr.players[c.player_idx].ac_profile,
    );
    let support_ok = world::can_place_block_support_dim(w, pdim, px, py, pz, final_id, face);
    let is_double = blocks::is_double_plant(final_id);

    if is_door {
        let upper_id, upper_ok = resolve_door_upper_half(final_id);
        let upper_existing = world::get_block_dim(w, pdim, px, py + 1, pz);
        let can_both = player::can_place_block_at_dim(pmgr, pdim, px, py, pz, final_id)
            && player::can_place_block_at_dim(pmgr, pdim, px, py + 1, pz, upper_id);
        if !place_reach_ok
            || !support_ok
            || !java_dim_y_in_bounds(pdim, py + 1)
            || !blocks::is_replaceable(upper_existing)
            || !upper_ok
            || !can_both
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, true, px, py + 1, pz);
            return;
        }
        world::set_block_dim(w, pdim, px, py, pz, final_id);
        world::set_block_dim(w, pdim, px, py + 1, pz, upper_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py, pz, final_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py + 1, pz, upper_id);
    } else if is_bed {
        let head_id, hdx, hdz, head_ok = resolve_bed_head_half(final_id);
        let hx = px + hdx;
        let hz = pz + hdz;
        let head_existing = world::get_block_dim(w, pdim, hx, py, hz);
        let can_both = player::can_place_block_at_dim(pmgr, pdim, px, py, pz, final_id)
            && player::can_place_block_at_dim(pmgr, pdim, hx, py, hz, head_id);
        if !place_reach_ok
            || !support_ok
            || !head_ok
            || is_java_spawn_protected_with_perms(s, w, perms, pdim, pmgr.players[c.player_idx].username, hx, hz)
            || !blocks::is_replaceable(head_existing)
            || !can_both
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, head_ok, hx, py, hz);
            return;
        }
        world::set_block_dim(w, pdim, px, py, pz, final_id);
        world::set_block_dim(w, pdim, hx, py, hz, head_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py, pz, final_id);
        broadcast_block_update_dim(s, pmgr, pdim, hx, py, hz, head_id);
    } else if is_double {
        let upper_id, upper_ok = resolve_door_upper_half(final_id);
        let upper_existing = world::get_block_dim(w, pdim, px, py + 1, pz);
        if !place_reach_ok
            || !support_ok
            || !java_dim_y_in_bounds(pdim, py + 1)
            || !blocks::is_replaceable(upper_existing)
            || !upper_ok
            || !player::can_place_block_at_dim(pmgr, pdim, px, py, pz, final_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, true, px, py + 1, pz);
            return;
        }
        world::set_block_dim(w, pdim, px, py, pz, final_id);
        world::set_block_dim(w, pdim, px, py + 1, pz, upper_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py, pz, final_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py + 1, pz, upper_id);
    } else {
        if !place_reach_ok
            || !support_ok
            || !player::can_place_block_at_dim(pmgr, pdim, px, py, pz, final_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, false, 0, 0, 0);
            return;
        }
        world::set_block_dim(w, pdim, px, py, pz, final_id);
        broadcast_block_update_dim(s, pmgr, pdim, px, py, pz, final_id);
        if g_jp_place_bname == "minecraft:furnace" {
            let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.Regular);
        } else if g_jp_place_bname == "minecraft:blast_furnace" {
            let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.BlastFurnace);
        } else if g_jp_place_bname == "minecraft:smoker" {
            let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.Smoker);
        } else if g_jp_place_bname == "minecraft:chest" || g_jp_place_bname == "minecraft:trapped_chest" || g_jp_place_bname == "minecraft:barrel" {
            let _ = container::ensure_chest_dim(containers, pdim, px, py, pz);
        }
    }

    g_jp_sw_pkt.clear();
    java_packets::encode_entity_animation(g_jp_sw_pkt, pmgr.players[c.player_idx].entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jp_sw_pkt);
    pmgr.players[c.player_idx].pending_swing = true;

    if redstone::is_redstone_block(final_id) {
        trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, px, py, pz);
    }
    if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        c.state_id++;
        sync_hotbar(c, pmgr.players[c.player_idx]);
        g_jp_eq_pkt.clear();
        java_packets::encode_set_equipment(g_jp_eq_pkt, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
        broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jp_eq_pkt);
    }
}

// Preserved 12-arg wrapper until play_world.goose threads perms: permission::Engine&.
fn place_java_block(
    s:          Server&,
    c:          JavaConn&,
    slot:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    cy:         f32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
    containers: container::Store&,
) {
    g_jp_spawn_perms.users.clear();
    for entry in access::g_ops.entries {
        if entry.len > 0 {
            permission::set_op(g_jp_spawn_perms, entry, true);
        }
    }
    place_java_block_with_perms(s, c, slot, bx, by, bz, face, cy, target_blk, w, pmgr, containers, g_jp_spawn_perms);
}
