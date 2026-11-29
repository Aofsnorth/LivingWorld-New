// Bedrock Edition Protocol 2225 block placement, bucket usage, boat placement, spawn eggs, door toggling, and block interaction handlers.
namespace bedrock_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import entity.combat_sim;
import gameplay.container;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.hunger;
import world.redstone;
import world.interact;
import world.fluid;
import entity.player;
import entity.sound;
import protocol.codec;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

fn is_door_name(name: const u8[:]) -> bool {
    return name_ends_with(name, "_door") && !name_ends_with(name, "_trapdoor");
}

fn resolve_door_upper_state(lower_id: u16) -> u16 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(lower_id, st);
    let needle: const u8[:] = "half=lower";
    let repl:   const u8[:] = "half=upper";
    if st.len < needle.len { return blocks::AIR; }
    var pos: i64 = -1;
    let limit = st.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if st[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched {
            pos = i;
            break;
        }
    }
    if pos < 0 { return blocks::AIR; }
    var upper_st: u8[>..] = [];
    for i in pos { upper_st.push(st[i]); }
    for b in repl { upper_st.push(b); }
    var k = pos + needle.len;
    while k < st.len {
        upper_st.push(st[k]);
        k++;
    }
    let uid = blocks::id_by_state_str(upper_st);
    if uid <= 0 { return blocks::AIR; }
    return uid as u16;
}

fn offset_block_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn is_valid_soil_name(name: const u8[:]) -> bool {
    return name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots"
        || name == "minecraft:farmland";
}

fn is_sapling_name(name: const u8[:]) -> bool {
    return name_ends_with(name, "_sapling")
        || name == "minecraft:mangrove_propagule"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea";
}

fn is_flower_or_grass_name(name: const u8[:]) -> bool {
    return name == "minecraft:short_grass"
        || name == "minecraft:tall_grass"
        || name == "minecraft:fern"
        || name == "minecraft:large_fern"
        || name == "minecraft:red_shrub"
        || name == "minecraft:bush"
        || name == "minecraft:firefly_bush"
        || name == "minecraft:short_dry_grass"
        || name == "minecraft:tall_dry_grass"
        || name == "minecraft:wildflowers"
        || name == "minecraft:pink_petals"
        || name == "minecraft:leaf_litter"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:dandelion"
        || name == "minecraft:poppy"
        || name == "minecraft:blue_orchid"
        || name == "minecraft:allium"
        || name == "minecraft:azure_bluet"
        || name == "minecraft:red_tulip"
        || name == "minecraft:orange_tulip"
        || name == "minecraft:white_tulip"
        || name == "minecraft:pink_tulip"
        || name == "minecraft:oxeye_daisy"
        || name == "minecraft:cornflower"
        || name == "minecraft:lily_of_the_valley"
        || name == "minecraft:torchflower"
        || name == "minecraft:closed_eyeblossom"
        || name == "minecraft:open_eyeblossom"
        || name == "minecraft:wither_rose"
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:pitcher_plant";
}

fn is_crop_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat"
        || name == "minecraft:carrots"
        || name == "minecraft:potatoes"
        || name == "minecraft:beetroots"
        || name == "minecraft:melon_stem"
        || name == "minecraft:pumpkin_stem"
        || name == "minecraft:torchflower_crop"
        || name == "minecraft:pitcher_crop";
}

fn is_sugar_cane_ground_name(name: const u8[:]) -> bool {
    return name == "minecraft:sand"
        || name == "minecraft:red_sand"
        || name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots";
}

fn is_solid_top_support(blk: u16) -> bool {
    if blocks::is_air_like(blk) || blocks::is_fluid(blk) || blocks::is_replaceable(blk) {
        return false;
    }
    if blocks::is_solid(blk) { return true; }
    var name: u8[>..] = [];
    blocks::append_name(blk, name);
    if name == "minecraft:farmland"
        || name == "minecraft:dirt_path"
        || name == "minecraft:mud"
        || name == "minecraft:soul_sand"
        || name == "minecraft:hopper"
        || name == "minecraft:scaffolding" {
        return true;
    }
    if name_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        return name_contains(st, "type=top") || name_contains(st, "type=double");
    }
    if name_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        return name_contains(st, "half=top");
    }
    return false;
}

fn is_solid_face_support(blk: u16) -> bool {
    if blocks::is_air_like(blk) || blocks::is_fluid(blk) || blocks::is_replaceable(blk) {
        return false;
    }
    return blocks::is_solid(blk);
}

fn has_adjacent_water(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let dx: i32[4] = [1, -1, 0, 0];
    let dz: i32[4] = [0, 0, 1, -1];
    for i in 4 {
        let nb = world::get_block(w, x + dx[i], y, z + dz[i]);
        if blocks::is_water(nb) || blocks::is_waterlogged(nb) {
            return true;
        }
        var nb_name: u8[>..] = [];
        blocks::append_name(nb, nb_name);
        if nb_name == "minecraft:frosted_ice" {
            return true;
        }
    }
    return false;
}

fn has_cactus_blocking_neighbor(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let dx: i32[4] = [1, -1, 0, 0];
    let dz: i32[4] = [0, 0, 1, -1];
    for i in 4 {
        let nb = world::get_block(w, x + dx[i], y, z + dz[i]);
        if blocks::is_solid(nb) || blocks::is_lava(nb) {
            return true;
        }
        var nb_name: u8[>..] = [];
        blocks::append_name(nb, nb_name);
        if nb_name == "minecraft:cactus" {
            return true;
        }
    }
    return false;
}

fn support_block_for_face(w: world::World&, px: i32, py: i32, pz: i32, face: i32) -> u16, bool {
    if face == 0 {
        if py + 1 > 319 { return blocks::AIR, false; }
        return world::get_block(w, px, py + 1, pz), true;
    }
    if face == 1 {
        if py - 1 < -64 { return blocks::AIR, false; }
        return world::get_block(w, px, py - 1, pz), true;
    }
    if face == 2 { return world::get_block(w, px, py, pz + 1), true; }
    if face == 3 { return world::get_block(w, px, py, pz - 1), true; }
    if face == 4 { return world::get_block(w, px + 1, py, pz), true; }
    if face == 5 { return world::get_block(w, px - 1, py, pz), true; }
    return blocks::AIR, false;
}

fn can_place_vanilla_block(
    w:        world::World&,
    px:       i32,
    py:       i32,
    pz:       i32,
    face:     i32,
    bname:    const u8[:],
    place_id: u16,
    existing: u16,
) -> bool {
    if py < -64 || py > 319 { return false; }

    let has_below = py > -64;
    let below = if has_below { world::get_block(w, px, py - 1, pz) } else { blocks::AIR };
    var below_name: u8[>..] = [];
    if has_below { blocks::append_name(below, below_name); }

    // Saplings & mangrove propagule: ONLY on valid soil (never on logs, planks, wood, stone, etc.)
    if is_sapling_name(bname) {
        return has_below && is_valid_soil_name(below_name);
    }

    // Flowers, tall grass, ferns, shrubs: ONLY on valid soil (wither_rose also allows nether soil)
    if is_flower_or_grass_name(bname) {
        if !has_below { return false; }
        let soil_ok = is_valid_soil_name(below_name)
            || (bname == "minecraft:wither_rose"
                && (below_name == "minecraft:netherrack"
                    || below_name == "minecraft:soul_sand"
                    || below_name == "minecraft:soul_soil"));
        if !soil_ok { return false; }
        if blocks::is_double_plant(place_id) {
            return py + 1 <= 319 && blocks::is_replaceable(world::get_block(w, px, py + 1, pz));
        }
        return true;
    }

    // Crops: ONLY on farmland
    if is_crop_name(bname) {
        return has_below && below_name == "minecraft:farmland";
    }

    // Sugar cane: on existing sugar cane, or on sand/dirt/grass/mud adjacent to water
    if bname == "minecraft:sugar_cane" {
        if !has_below { return false; }
        if below_name == "minecraft:sugar_cane" { return true; }
        return is_sugar_cane_ground_name(below_name) && has_adjacent_water(w, px, py - 1, pz);
    }

    // Cactus: on sand/red_sand/cactus with no horizontally adjacent solid blocks or lava
    if bname == "minecraft:cactus" {
        if !has_below { return false; }
        let ground_ok = below_name == "minecraft:sand"
            || below_name == "minecraft:red_sand"
            || below_name == "minecraft:cactus";
        return ground_ok && !has_cactus_blocking_neighbor(w, px, py, pz);
    }

    // Lily pad: on water (or ice/frosted_ice), never submerged inside water
    if bname == "minecraft:lily_pad" {
        if !has_below || blocks::is_water(existing) { return false; }
        return (blocks::is_water(below) && !blocks::is_waterlogged(below))
            || below_name == "minecraft:ice"
            || below_name == "minecraft:frosted_ice";
    }

    // Nether wart: ONLY on soul_sand
    if bname == "minecraft:nether_wart" {
        return has_below && below_name == "minecraft:soul_sand";
    }

    // Torches (regular, soul, redstone, copper; standing and wall)
    var place_name: u8[>..] = [];
    blocks::append_name(place_id, place_name);
    if bname == "minecraft:torch"
        || bname == "minecraft:soul_torch"
        || bname == "minecraft:redstone_torch"
        || bname == "minecraft:copper_torch"
        || name_ends_with(place_name, "_wall_torch")
        || place_name == "minecraft:wall_torch" {
        if name_contains(place_name, "wall_torch") {
            if face < 2 || face > 5 { return false; }
            let sup, ok = support_block_for_face(w, px, py, pz, face);
            return ok && is_solid_face_support(sup);
        }
        return has_below
            && (is_solid_top_support(below)
                || name_ends_with(below_name, "_fence")
                || name_ends_with(below_name, "_wall"));
    }

    // Carpets: on valid solid top support
    if name_ends_with(bname, "_carpet") {
        return has_below && is_solid_top_support(below);
    }

    // Rails: on valid solid top support
    if bname == "minecraft:rail"
        || bname == "minecraft:powered_rail"
        || bname == "minecraft:detector_rail"
        || bname == "minecraft:activator_rail" {
        return has_below && is_solid_top_support(below);
    }

    // Redstone dust, repeaters, comparators: on valid solid top support
    if bname == "minecraft:redstone_wire"
        || bname == "minecraft:repeater"
        || bname == "minecraft:comparator" {
        return has_below && is_solid_top_support(below);
    }

    // Doors: on valid solid top support (upper half checked separately)
    if is_door_name(bname) {
        return has_below && is_solid_top_support(below);
    }

    // Beds: on valid solid top support
    if name_ends_with(bname, "_bed") {
        return has_below && is_solid_top_support(below);
    }

    // Pressure plates: on valid solid top support (or fence/wall)
    if name_ends_with(bname, "_pressure_plate") {
        return has_below
            && (is_solid_top_support(below)
                || name_ends_with(below_name, "_fence")
                || name_ends_with(below_name, "_wall"));
    }

    // Buttons & levers: on valid solid supporting face
    if name_ends_with(bname, "_button") || bname == "minecraft:lever" {
        if face == 1 {
            return has_below && is_solid_top_support(below);
        }
        let sup, ok = support_block_for_face(w, px, py, pz, face);
        return ok && is_solid_face_support(sup);
    }

    // Ladders: ONLY on horizontal solid wall faces (never floor or ceiling)
    if bname == "minecraft:ladder" {
        if face < 2 || face > 5 { return false; }
        let sup, ok = support_block_for_face(w, px, py, pz, face);
        return ok && is_solid_face_support(sup);
    }

    return true;
}

fn try_place_bedrock_boat(
    s:         Server&,
    peer_idx:  i64,
    pidx:      i64,
    hslot:     i64,
    has_block: bool,
    bx:        i32,
    by:        i32,
    bz:        i32,
    face:      i32,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) || !item::is_boat_item(held.item_id) { return false; }

    let p = pmgr.players[pidx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var sx:  f64 = 0.0;
    var sy:  f64 = 0.0;
    var sz:  f64 = 0.0;
    var rbx: i32 = bx;
    var rby: i32 = by;
    var rbz: i32 = bz;
    var placed = false;

    let fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if found && fblk == blocks::WATER {
        sx = fx + 0.5;
        sy = fy + 0.9;
        sz = fz + 0.5;
        rbx = fx;
        rby = fy;
        rbz = fz;
        placed = true;
    } else if has_block {
        let target_blk = world::get_block(w, bx, by, bz);
        if target_blk == blocks::WATER {
            sx = bx + 0.5;
            sy = by + 0.9;
            sz = bz + 0.5;
            placed = true;
        } else {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            let adj = world::get_block(w, ox, oy, oz);
            if adj == blocks::WATER {
                sx = ox + 0.5;
                sy = oy + 0.9;
                sz = oz + 0.5;
                rbx = ox;
                rby = oy;
                rbz = oz;
                placed = true;
            } else if blocks::is_replaceable(adj) || blocks::is_air_like(adj) {
                sx = ox + 0.5;
                sy = oy;
                sz = oz + 0.5;
                rbx = ox;
                rby = oy;
                rbz = oz;
                placed = true;
            }
        }
    }
    if !placed { return false; }

    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, rbx, rby, rbz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let is_chest = item::is_chest_boat_item(held.item_id);
    let variant = item::boat_wood_variant(held.item_id);
    let eid = boat::spawn(held.item_id, is_chest, variant, sx, sy, sz, p.yaw, boat::ORIGIN_BEDROCK);

    var pkt: u8[>..] = [];
    bedrock_packets::encode_add_actor_boat(pkt, eid, is_chest, variant, sx as f32, sy as f32, sz as f32, p.yaw);
    broadcast_game_packet(s, pkt);

    var sw: u8[>..] = [];
    bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw);
    pmgr.players[pidx].pending_swing = true;

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
    }
    return true;
}

fn try_place_bedrock_minecart(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    bx:       i32,
    by:       i32,
    bz:       i32,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);
    if !minecart::is_minecart_item(iname) { return false; }

    let target_blk = world::get_block(w, bx, by, bz);
    if !minecart::is_rail_state(target_blk) {
        return true;
    }

    let p = pmgr.players[pidx];
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, bx, by, bz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let eid = minecart::place_on_rail(minecart::g_minecarts, w, bx, by, bz, iname);
    if eid < 0 { return true; }

    var sw: u8[>..] = [];
    bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw);
    pmgr.players[pidx].pending_swing = true;

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
    }
    return true;
}

fn try_use_bedrock_spawn_egg(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    bx:       i32,
    by:       i32,
    bz:       i32,
    face:     i32,
    w:        world::World&,
    pmgr:     player::Manager&,
    mobs:     mob::Store&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }

    var mob_name: u8[>..] = [];
    if !item::spawn_egg_mob_name(held.item_id, mob_name) { return false; }

    let sp = mob::species_from_name(mob_name);
    let def = mob::def_by_id(sp);
    if def.name != mob_name {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    // Peaceful difficulty (0): do not spawn hostile mobs and do not consume the egg.
    if w.difficulty == 0 && def.hostile {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let target_blk = world::get_block(w, bx, by, bz);
    var px = bx;
    var py = by;
    var pz = bz;
    if !blocks::is_replaceable(target_blk) {
        let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
        px = ox;
        py = oy;
        pz = oz;
    }

    let p = pmgr.players[pidx];
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, px, py, pz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let _ = mob::spawn_by_id(mobs, sp, px + 0.5, py, pz + 0.5);

    var sw: u8[>..] = [];
    bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw);
    pmgr.players[pidx].pending_swing = true;

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
    }
    return true;
}

fn try_use_bedrock_bucket(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    hslot:      i64,
    has_block:  bool,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) -> bool {
    if try_place_bedrock_boat(s, peer_idx, pidx, hslot, has_block, bx, by, bz, face, w, pmgr) {
        return true;
    }
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);

    let is_water_b = iname == "minecraft:water_bucket";
    let is_lava_b = iname == "minecraft:lava_bucket";
    let is_empty_b = iname == "minecraft:bucket";
    if !is_water_b && !is_lava_b && !is_empty_b { return false; }

    if is_water_b || is_lava_b {
        if !has_block { return false; }
        let target_blk = world::get_block(w, bx, by, bz);
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
        }
        let existing = world::get_block(w, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let reach_ok = anticheat::check_player_block_reach(
            pmgr.players[pidx].x,
            pmgr.players[pidx].y,
            pmgr.players[pidx].z,
            px,
            py,
            pz,
            pmgr.players[pidx].gamemode == 1,
            pmgr.players[pidx].ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_blk) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        world::set_block(w, px, py, pz, place_blk);
        emit_block_change(s, px, py, pz, place_blk);
        var psnd: u8[>..] = [];
        let sname: const u8[:] = if is_lava_b { "bucket.empty_lava" } else { "bucket.empty_water" };
        bedrock_packets::encode_play_sound(psnd, sname, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0);
        send_reliable(s, peer_idx, psnd);
        var sw: u8[>..] = [];
        bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
        broadcast_game_packet(s, sw);
        if pmgr.players[pidx].gamemode != 1 {
            let empty_id = item::id_by_name("minecraft:bucket");
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: empty_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, empty_id, 1);
            send_reliable(s, peer_idx, spkt);
        }
        return true;
    }

    // Empty bucket: scoop water or lava source via eye raycast or clicked cell.
    let p = pmgr.players[pidx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block {
        let cb = world::get_block(w, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            let ab = world::get_block(w, ox, oy, oz);
            if ab == blocks::WATER || ab == blocks::LAVA {
                fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
            }
        }
    }
    if !found { return false; }
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, fx, fy, fz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        emit_block_change(s, fx, fy, fz, fblk);
        return true;
    }
    world::set_block(w, fx, fy, fz, blocks::AIR);
    emit_block_change(s, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "bucket.fill_lava" } else { "bucket.fill_water" };
    bedrock_packets::encode_play_sound(fsnd, fsname, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0);
    send_reliable(s, peer_idx, fsnd);
    var sw2: u8[>..] = [];
    bedrock_packets::encode_animate(sw2, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw2);
    if pmgr.players[pidx].gamemode != 1 {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if pmgr.players[pidx].inventory[hslot].count <= 1 {
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: filled_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, filled_id, 1);
            send_reliable(s, peer_idx, spkt);
        } else {
            pmgr.players[pidx].inventory[hslot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(pmgr.players[pidx], filled_st) {
                let _ = drops::spawn(drop_store, p.x, p.y + 0.5, p.z, filled_st);
            }
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    }
    return true;
}

fn handle_bedrock_click_block(
    s:           Server&,
    peer_idx:    i64,
    pidx:        i64,
    bx:          i32,
    by:          i32,
    bz:          i32,
    face:        i32,
    hotbar_slot: i32,
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
    containers:  container::Store&,
) {
    var dummy_mobs = mob::Store {};
    handle_bedrock_click_block(s, peer_idx, pidx, bx, by, bz, face, hotbar_slot, w, pmgr, drop_store, dummy_mobs, containers);
}

struct BedrockClickDedup {
    tick:  i64 = -1,
    bx:    i32 = 0,
    by:    i32 = 0,
    bz:    i32 = 0,
    face:  i32 = -1,
    py_cm: i32 = 0,
}

var g_bedrock_last_click: BedrockClickDedup[32] = [BedrockClickDedup {}; 32];

fn handle_bedrock_click_block(
    s:           Server&,
    peer_idx:    i64,
    pidx:        i64,
    bx:          i32,
    by:          i32,
    bz:          i32,
    face:        i32,
    hotbar_slot: i32,
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
    mobs:        mob::Store&,
    containers:  container::Store&,
) {
    // Deduplicate same-tick identical ClickBlock triggers (e.g. PlayerAuthInput + legacy InventoryTransaction)
    // so rapid placement does not double-trigger a failed placement rollback.
    if peer_idx >= 0 && peer_idx < 32 {
        let cur_py_cm = (pmgr.players[pidx].y * 100.0) as! i32;
        let prev = g_bedrock_last_click[peer_idx];
        if prev.tick == w.age && prev.bx == bx && prev.by == by && prev.bz == bz && prev.face == face && prev.py_cm == cur_py_cm {
            return;
        }
        g_bedrock_last_click[peer_idx] = BedrockClickDedup {
            tick:  w.age,
            bx:    bx,
            by:    by,
            bz:    bz,
            face:  face,
            py_cm: cur_py_cm,
        };
    }
    // Open containers (chest / furnace / crafting table) when not sneaking
    let target_blk = world::get_block(w, bx, by, bz);
    if !pmgr.players[pidx].sneaking {
        var tname: u8[>..] = [];
        blocks::append_name(target_blk, tname);
        let is_shulker = tname.len >= 11 && tname[tname.len - 11..] == "shulker_box";
        if target_blk == blocks::CHEST
            || tname == "minecraft:chest"
            || tname == "minecraft:trapped_chest"
            || tname == "minecraft:barrel"
            || tname == "minecraft:ender_chest"
            || is_shulker {
            let existed = container::find_chest(containers, bx, by, bz) >= 0;
            let cidx = container::ensure_chest(containers, bx, by, bz);
            if !existed && tname != "minecraft:ender_chest" && !is_shulker {
                var near_blks: u16[>..] = [];
                var dy:        i32      = -2;
                while dy <= 1 {
                    var dz: i32 = -2;
                    while dz <= 2 {
                        var dx: i32 = -2;
                        while dx <= 2 {
                            if dx != 0 || dy != 0 || dz != 0 {
                                near_blks.push(world::get_block(w, bx + dx, by + dy, bz + dz));
                            }
                            dx++;
                        }
                        dz++;
                    }
                    dy++;
                }
                let skind = container::classify_structure_chest_kind(near_blks, by);
                container::populate_structure_chest_loot(containers.chests[cidx], skind, w.seed as! u64);
                containers.dirty = true;
            }
            s.peers[peer_idx].open_window_id = 1;
            s.peers[peer_idx].open_container_type = 0;
            s.peers[peer_idx].open_bx = bx;
            s.peers[peer_idx].open_by = by;
            s.peers[peer_idx].open_bz = bz;
            resync_block_to_peer(s, peer_idx, w, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 1, 0, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            var c_ids: u16[27] = [0; 27];
            var c_cnt: u8[27]  = [0; 27];
            var c_dmg: i16[27] = [0; 27];
            for si in 27 {
                let st = containers.chests[cidx].slots[si];
                c_ids[si] = st.item_id;
                c_cnt[si] = st.count;
                c_dmg[si] = st.durability;
            }
            var ccont: u8[>..] = [];
            bedrock_packets::encode_inventory_content_damaged(ccont, 1, c_ids, c_cnt, c_dmg, 100);
            send_reliable(s, peer_idx, ccont);
            return;
        }
        if target_blk == blocks::CRAFTING_TABLE || tname == "minecraft:crafting_table" {
            s.peers[peer_idx].inv_opened = true;
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 3, 1, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        if target_blk == blocks::FURNACE
            || target_blk == blocks::FURNACE_LIT
            || tname == "minecraft:furnace"
            || tname == "minecraft:blast_furnace"
            || tname == "minecraft:smoker" {
            let fkind = if tname == "minecraft:blast_furnace" {
                container::FurnaceKind.BlastFurnace
            } else if tname == "minecraft:smoker" {
                container::FurnaceKind.Smoker
            } else {
                container::FurnaceKind.Regular
            };
            let ctype: u8 = if tname == "minecraft:blast_furnace" {
                27
            } else if tname == "minecraft:smoker" {
                28
            } else {
                2
            };
            let fidx = container::ensure_furnace_kind(containers, bx, by, bz, fkind);
            s.peers[peer_idx].open_window_id = 2;
            s.peers[peer_idx].open_container_type = ctype;
            s.peers[peer_idx].open_bx = bx;
            s.peers[peer_idx].open_by = by;
            s.peers[peer_idx].open_bz = bz;
            resync_block_to_peer(s, peer_idx, w, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 2, ctype, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            let f = containers.furnaces[fidx];
            var f_ids: u16[3]  = [f.input.item_id, f.fuel.item_id, f.output.item_id];
            var f_cnt: u8[3]   = [f.input.count, f.fuel.count, f.output.count];
            var fcont: u8[>..] = [];
            bedrock_packets::encode_inventory_content(fcont, 2, f_ids, f_cnt, 80);
            send_reliable(s, peer_idx, fcont);
            var fd0: u8[>..] = [];
            bedrock_packets::encode_container_set_data(fd0, 2, 0, f.cook_ticks);
            send_reliable(s, peer_idx, fd0);
            var fd1: u8[>..] = [];
            bedrock_packets::encode_container_set_data(fd1, 2, 1, f.burn_ticks);
            send_reliable(s, peer_idx, fd1);
            var fd2: u8[>..] = [];
            bedrock_packets::encode_container_set_data(fd2, 2, 2, f.burn_max);
            send_reliable(s, peer_idx, fd2);
            return;
        }
        if player::is_bed_block(target_blk) {
            let tod = w.daytime % world::DAY_LENGTH_TICKS;
            let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
            let _ = player::start_sleep(pmgr.players[pidx], bx, by, bz, target_blk, is_night);
            var sp_msg: u8[>..] = [];
            bedrock_packets::encode_text(sp_msg, 0, "", "Respawn point set");
            send_reliable(s, peer_idx, sp_msg);
            return;
        }
    }
    let hslot: i64 = if hotbar_slot >= 0 && hotbar_slot < 9 { hotbar_slot } else { pmgr.players[pidx].selected_slot };
    let has_held_item = hslot >= 0 && hslot < 9 && !item::is_empty(pmgr.players[pidx].inventory[hslot]);
    let allow_block_interact = !pmgr.players[pidx].sneaking || !has_held_item;
    // Ring Bell (BlockEvent + Bell BlockActorData + sound + crossplay relay)
    if allow_block_interact && redstone::is_bell(target_blk) {
        var bell_dir: i32 = if face >= 2 && face <= 5 { face } else { 2 };
        if face < 2 || face > 5 {
            var bcanon: u8[>..] = [];
            blocks::append_canonical_state(target_blk, bcanon);
            if name_contains(bcanon, "facing=south") { bell_dir = 3; }
            else if name_contains(bcanon, "facing=west") { bell_dir = 4; }
            else if name_contains(bcanon, "facing=east") { bell_dir = 5; }
        }
        var be_pkt: u8[>..] = [];
        bedrock_packets::encode_block_event(be_pkt, bx, by, bz, bedrock_packets::BLOCK_EVENT_BELL_RING, bell_dir);
        broadcast_game_packet(s, be_pkt);
        var ba_pkt: u8[>..] = [];
        bedrock_packets::encode_bell_block_actor_data(ba_pkt, bx, by, bz, bell_dir);
        broadcast_game_packet(s, ba_pkt);
        var bsnd: u8[>..] = [];
        bedrock_packets::encode_play_sound(bsnd, "block.bell.hit", bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0);
        broadcast_game_packet(s, bsnd);
        var sw_bell: u8[>..] = [];
        bedrock_packets::encode_animate(sw_bell, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
        broadcast_game_packet(s, sw_bell);
        pmgr.players[pidx].pending_swing = true;
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: bell_dir });
        }
        return;
    }
    if allow_block_interact {
        var ws_name: u8[>..] = [];
        blocks::append_name(target_blk, ws_name);
        if ws_name == "minecraft:enchanting_table" {
            s.peers[peer_idx].inv_opened = true;
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 4, 3, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        let _, ws_btype, _, is_ws = interact::workstation_menu_info(ws_name);
        if is_ws {
            s.peers[peer_idx].inv_opened = true;
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 4, ws_btype, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        let held_id: u16 = if has_held_item { pmgr.players[pidx].inventory[hslot].item_id } else { item::ITEM_AIR };
        let fres = interact::interact_functional_block(
            w,
            bx,
            by,
            bz,
            held_id,
            pmgr.players[pidx].hunger_state.food,
            pmgr.players[pidx].gamemode == 1,
            false,
        );
        if fres.handled {
            if fres.block_changed {
                emit_block_change(s, bx, by, bz, fres.new_state);
            }
            if fres.has_second_block {
                emit_block_change(s, fres.second_x, fres.second_y, fres.second_z, fres.second_state);
            }
            if fres.has_sound && fres.bedrock_sound.len > 0 {
                var fsnd: u8[>..] = [];
                bedrock_packets::encode_play_sound(fsnd, fres.bedrock_sound, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch);
                broadcast_game_packet(s, fsnd);
            }
            if fres.add_food > 0 {
                hunger::eat(pmgr.players[pidx].hunger_state, fres.add_food, fres.add_saturation);
                sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
            }
            if fres.set_respawn {
                pmgr.players[pidx].has_respawn_point = true;
                pmgr.players[pidx].respawn_x = bx + 0.5;
                pmgr.players[pidx].respawn_y = by + 1.0;
                pmgr.players[pidx].respawn_z = bz + 0.5;
            }
            if fres.chat_message.len > 0 {
                var cmsg: u8[>..] = [];
                bedrock_packets::encode_text(cmsg, 0, "", fres.chat_message);
                send_reliable(s, peer_idx, cmsg);
            }
            var inv_dirty = false;
            if pmgr.players[pidx].gamemode != 1 && hslot >= 0 && hslot < 9 {
                if fres.replace_held_id != item::ITEM_AIR {
                    if pmgr.players[pidx].inventory[hslot].count <= 1 {
                        pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    } else {
                        pmgr.players[pidx].inventory[hslot].count--;
                        let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                        if !player::give_item(pmgr.players[pidx], rep_st) {
                            let p_r = pmgr.players[pidx];
                            let _ = drops::spawn(drop_store, p_r.x, p_r.y + 0.5, p_r.z, rep_st);
                        }
                    }
                    inv_dirty = true;
                } else if fres.consume_held && pmgr.players[pidx].inventory[hslot].count > 0 {
                    pmgr.players[pidx].inventory[hslot].count--;
                    if pmgr.players[pidx].inventory[hslot].count == 0 {
                        pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                    }
                    inv_dirty = true;
                }
            }
            if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
                let gst = item::ItemStack { item_id: fres.give_item_id, count: fres.give_item_count };
                if !player::give_item(pmgr.players[pidx], gst) {
                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.8, bz + 0.5, gst);
                }
                inv_dirty = true;
            }
            if inv_dirty {
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
            if fres.trigger_redstone {
                trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
            }
            var fsw: u8[>..] = [];
            bedrock_packets::encode_animate(fsw, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, fsw);
            pmgr.players[pidx].pending_swing = true;
            return;
        }
    }
    // Interact with redstone/doors/trapdoors/fence gates/levers when not sneaking with an item
    if allow_block_interact && redstone::interact_block(w, bx, by, bz) {
        let new_st = world::get_block(w, bx, by, bz);
        emit_block_change(s, bx, by, bz, new_st);
        var dname: u8[>..] = [];
        blocks::append_name(new_st, dname);
        var cst: u8[>..] = [];
        blocks::append_canonical_state(new_st, cst);
        if is_door_name(dname) {
            let other_y = if name_contains(cst, "half=lower") { by + 1 } else { by - 1 };
            if other_y >= -64 && other_y <= 319 {
                emit_block_change(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
            }
        }
        let is_open_now = name_contains(cst, "open=true");
        let sname = sound::bedrock_door_toggle_sound(dname, is_open_now);
        if sname.len > 0 {
            var dsnd: u8[>..] = [];
            bedrock_packets::encode_play_sound(dsnd, sname, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0);
            broadcast_game_packet(s, dsnd);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 5, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: new_st });
            }
        }
        var sw_int: u8[>..] = [];
        bedrock_packets::encode_animate(sw_int, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
        broadcast_game_packet(s, sw_int);
        pmgr.players[pidx].pending_swing = true;
        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
        return;
    }
    if target_blk == blocks::TNT && hslot >= 0 && hslot < 9 {
        let held_ign = pmgr.players[pidx].inventory[hslot];
        if !item::is_empty(held_ign) {
            if held_ign.item_id == item::id_by_name("minecraft:flint_and_steel") || held_ign.item_id == item::id_by_name("minecraft:fire_charge") {
                let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, bx, by, bz);
                emit_block_change(s, bx, by, bz, blocks::AIR);
                var sw_tnt: u8[>..] = [];
                bedrock_packets::encode_animate(sw_tnt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
                broadcast_game_packet(s, sw_tnt);
                pmgr.players[pidx].pending_swing = true;
                return;
            }
        }
    }
    if try_place_bedrock_minecart(s, peer_idx, pidx, hslot, bx, by, bz, w, pmgr) {
        return;
    }
    if try_use_bedrock_spawn_egg(s, peer_idx, pidx, hslot, bx, by, bz, face, w, pmgr, mobs) {
        return;
    }
    if try_use_bedrock_bucket(s, peer_idx, pidx, hslot, true, bx, by, bz, face, w, pmgr, drop_store) {
        return;
    }
    let held = pmgr.players[pidx].inventory[hslot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place != blocks::AIR {
        var bname: u8[>..] = [];
        blocks::append_name(base_place, bname);
        // 1. Try double-slab merge on clicked block first
        let merged = blocks::try_merge_double_slab(target_blk, bname, face, 0.5);
        if merged >= 0 {
            if !player::can_place_block_at(pmgr, bx, by, bz, merged as u16) {
                resync_block_to_peer(s, peer_idx, w, bx, by, bz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, bx, by, bz, merged as u16);
            emit_block_change(s, bx, by, bz, merged as u16);
            var psnd_m: u8[>..] = [];
            bedrock_packets::encode_play_sound(psnd_m, bedrock_packets::place_sound_for_block(bname), bx + 0.5, by + 0.5, bz + 0.5, 1.0, 0.79);
            send_reliable(s, peer_idx, psnd_m);
            var sw_m: u8[>..] = [];
            bedrock_packets::encode_animate(sw_m, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_m);
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            }
            return;
        }
        // 2. Resolve target cell (replace clicked block if replaceable, else offset by face)
        var px = bx;
        var py = by;
        var pz = bz;
        if bname == "minecraft:lily_pad" && blocks::is_water(target_blk) && !blocks::is_waterlogged(target_blk) {
            py = by + 1;
        } else if !blocks::is_replaceable(target_blk) {
            if face == 0 { py--; }
            else if face == 1 { py++; }
            else if face == 2 { pz--; }
            else if face == 3 { pz++; }
            else if face == 4 { px--; }
            else if face == 5 { px++; }
        }
        if py < -64 || py > 319 {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return;
        }
        let is_door = is_door_name(bname);
        let existing = world::get_block(w, px, py, pz);
        if blocks::is_replaceable(existing) {
            let resolved = blocks::resolve_placement_state(
                bname,
                pmgr.players[pidx].yaw,
                pmgr.players[pidx].pitch,
                face,
                0.5,
                0.5,
                0.5,
            );
            let place_id = if resolved != blocks::AIR { resolved } else { base_place };
            if !can_place_vanilla_block(w, px, py, pz, face, bname, place_id, existing) {
                resync_block_to_peer(s, peer_idx, w, px, py, pz);
                if (is_door || blocks::is_double_plant(place_id)) && py + 1 <= 319 {
                    resync_block_to_peer(s, peer_idx, w, px, py + 1, pz);
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            var door_upper_id: u16 = blocks::AIR;
            if is_door {
                let below = if py > -64 { world::get_block(w, px, py - 1, pz) } else { blocks::AIR };
                let support_ok = py > -64 && is_solid_top_support(below);
                let above_ok = py + 1 <= 319 && blocks::is_replaceable(world::get_block(w, px, py + 1, pz));
                door_upper_id = resolve_door_upper_state(place_id);
                if !support_ok || !above_ok || door_upper_id == blocks::AIR {
                    resync_block_to_peer(s, peer_idx, w, px, py, pz);
                    if py + 1 <= 319 { resync_block_to_peer(s, peer_idx, w, px, py + 1, pz); }
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
            }
            let place_reach_ok = anticheat::check_player_block_reach(
                pmgr.players[pidx].x,
                pmgr.players[pidx].y,
                pmgr.players[pidx].z,
                px,
                py,
                pz,
                pmgr.players[pidx].gamemode == 1,
                pmgr.players[pidx].ac_profile,
            );
            let upper_place_ok = !is_door || player::can_place_block_at(pmgr, px, py + 1, pz, door_upper_id);
            if !place_reach_ok
                || !player::can_place_block_at(pmgr, px, py, pz, place_id)
                || !upper_place_ok
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_id) {
                resync_block_to_peer(s, peer_idx, w, px, py, pz);
                if is_door && py + 1 <= 319 { resync_block_to_peer(s, peer_idx, w, px, py + 1, pz); }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, px, py, pz, place_id);
            emit_block_change(s, px, py, pz, place_id);
            if s.udp_fd < 0 {
                resync_block_to_peer(s, peer_idx, w, px, py, pz);
            }
            if bname == "minecraft:furnace" {
                let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.Regular);
            } else if bname == "minecraft:blast_furnace" {
                let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.BlastFurnace);
            } else if bname == "minecraft:smoker" {
                let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.Smoker);
            } else if bname == "minecraft:chest" || bname == "minecraft:trapped_chest" || bname == "minecraft:barrel" || bname == "minecraft:ender_chest" {
                let _ = container::ensure_chest(containers, px, py, pz);
            }
            if is_door {
                world::set_block(w, px, py + 1, pz, door_upper_id);
                emit_block_change(s, px, py + 1, pz, door_upper_id);
            }
            // Guaranteed place-sound + local/foreign arm swing (mirrors Go handler_packets.go)
            var psnd: u8[>..] = [];
            bedrock_packets::encode_play_sound(
                psnd,
                bedrock_packets::place_sound_for_block(bname),
                px + 0.5,
                py + 0.5,
                pz + 0.5,
                1.0,
                0.79,
            );
            send_reliable(s, peer_idx, psnd);
            var sw_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(sw_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_pkt);
            pmgr.players[pidx].pending_swing = true;
            if redstone::is_redstone_block(place_id) {
                trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
            }
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                var spkt: u8[>..] = [];
                let rem = pmgr.players[pidx].inventory[hslot];
                bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, rem.item_id, rem.count);
                send_reliable(s, peer_idx, spkt);
                broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            }
        } else {
            emit_block_change(s, px, py, pz, existing);
            if is_door && py + 1 <= 319 {
                resync_block_to_peer(s, peer_idx, w, px, py + 1, pz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
    } else {
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
    }
}
