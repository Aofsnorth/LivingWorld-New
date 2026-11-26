// Redstone signal propagation (0..15), multi-source power recompute, lamp lighting,
// TNT ignition, and interactive redstone block state toggles (levers, buttons, doors,
// trapdoors, fence gates, repeaters, comparators, daylight detectors, note blocks).
namespace redstone;

import std;
import gameplay.blocks;
import world.world;

struct SignalNode {
    x:     i32,
    y:     i32,
    z:     i32,
    power: u8,
}

struct ChangedBlock {
    x:     i32,
    y:     i32,
    z:     i32,
    state: u16,
}

fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn is_replaceable(id: u16) -> bool {
    return blocks::is_replaceable(id) || blocks::is_air_like(id);
}

fn is_power_source(id: u16) -> bool {
    if id == blocks::REDSTONE_TORCH { return true; }
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if has_sub(st, "redstone_block") { return true; }
    if (has_sub(st, "lever") || has_sub(st, "_button")) && has_sub(st, "powered=true") { return true; }
    if has_sub(st, "daylight_detector") && !has_sub(st, "power=0") { return true; }
    return false;
}

fn is_redstone_block(id: u16) -> bool {
    if id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "lever") || has_sub(name, "_button") || has_sub(name, "_door") ||
           has_sub(name, "trapdoor") || has_sub(name, "fence_gate") || has_sub(name, "repeater") ||
           has_sub(name, "comparator") || has_sub(name, "daylight_detector") || has_sub(name, "note_block") ||
           has_sub(name, "redstone_block");
}

// Replace a single `key=old_val` substring inside a canonical blockstate string and resolve its ID.
fn swap_state_prop(id: u16, old_prop: const u8[:], new_prop: const u8[:]) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    if st.len < old_prop.len { return id, false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + old_prop.len <= st.len {
        if st[i..i + old_prop.len] == old_prop {
            pos = i;
            break;
        }
        i++;
    }
    if pos < 0 { return id, false; }
    var next: u8[>..] = [];
    next.append(st[..pos]);
    next.append(new_prop);
    next.append(st[pos + old_prop.len..]);
    let nid = blocks::id_by_state_str(next);
    if nid >= 0 { return nid as u16, true; }
    return id, false;
}

fn toggle_bool_prop(id: u16, prop_key: const u8[:]) -> u16, bool {
    var t_str: u8[>..] = [];
    format(t_str, prop_key, "=true");
    var f_str: u8[>..] = [];
    format(f_str, prop_key, "=false");
    let s1, ok1 = swap_state_prop(id, f_str, t_str);
    if ok1 { return s1, true; }
    return swap_state_prop(id, t_str, f_str);
}

// Player right-click interaction on redstone/interactive blocks (levers, buttons, doors,
// trapdoors, fence gates, repeaters, comparators, daylight detectors, note blocks).
// Returns true if the block state changed.
fn interact_block(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if blocks::is_air_like(cur) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if has_sub(name, "lever") {
        let next, ok = toggle_bool_prop(cur, "powered");
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_button") {
        let next, ok = swap_state_prop(cur, "powered=false", "powered=true");
        if ok {
            let pulse_ticks: i64 = if has_sub(name, "stone_button") { 20 } else { 30 };
            world::set_block(w, x, y, z, next);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, pulse_ticks, world::TICK_KIND_REDSTONE, 0);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_door") && !has_sub(name, "iron_door") {
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            // Sync the other half of a 2-block door
            var st: u8[>..] = [];
            blocks::append_canonical_state(cur, st);
            let other_y = if has_sub(st, "half=lower") { y + 1 } else { y - 1 };
            let other = world::get_block(w, x, other_y, z);
            let onext, ook = toggle_bool_prop(other, "open");
            if ook { world::set_block(w, x, other_y, z, onext); }
            return true;
        }
        return false;
    }
    if has_sub(name, "trapdoor") || has_sub(name, "fence_gate") {
        if has_sub(name, "iron_trapdoor") { return false; }
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            return true;
        }
        return false;
    }
    if has_sub(name, "repeater") {
        let s1, ok1 = swap_state_prop(cur, "delay=1", "delay=2");
        if ok1 { world::set_block(w, x, y, z, s1); return true; }
        let s2, ok2 = swap_state_prop(cur, "delay=2", "delay=3");
        if ok2 { world::set_block(w, x, y, z, s2); return true; }
        let s3, ok3 = swap_state_prop(cur, "delay=3", "delay=4");
        if ok3 { world::set_block(w, x, y, z, s3); return true; }
        let s4, ok4 = swap_state_prop(cur, "delay=4", "delay=1");
        if ok4 { world::set_block(w, x, y, z, s4); return true; }
        return false;
    }
    if has_sub(name, "comparator") {
        let s1, ok1 = swap_state_prop(cur, "mode=compare", "mode=subtract");
        if ok1 { world::set_block(w, x, y, z, s1); return true; }
        let s2, ok2 = swap_state_prop(cur, "mode=subtract", "mode=compare");
        if ok2 { world::set_block(w, x, y, z, s2); return true; }
        return false;
    }
    if has_sub(name, "daylight_detector") {
        let next, ok = toggle_bool_prop(cur, "inverted");
        if ok { world::set_block(w, x, y, z, next); return true; }
        return false;
    }
    if has_sub(name, "note_block") {
        // Cycle note=0..24
        for n in 25 {
            var cur_p: u8[>..] = [];
            format(cur_p, "note=", n);
            var nxt_p: u8[>..] = [];
            format(nxt_p, "note=", (n + 1) % 25);
            let next, ok = swap_state_prop(cur, cur_p, nxt_p);
            if ok { world::set_block(w, x, y, z, next); return true; }
        }
        return false;
    }
    return false;
}

// Multi-source check: returns max power (0..15) received by (x, y, z) from any adjacent power source.
fn neighbor_source_power(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    for d in 6 {
        let nb = world::get_block(w, x + dx6[d], y + dy6[d], z + dz6[d]);
        if is_power_source(nb) { return 15; }
    }
    return 0;
}

fn is_redstone_wire(id: u16) -> bool {
    if id == blocks::REDSTONE_WIRE { return true; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "redstone_wire");
}

fn set_wire_power(id: u16, power: u8) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    // Find "power=" and replace its digits up to ',' or ']'
    let needle = "power=";
    if st.len < needle.len { return id, false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + needle.len <= st.len {
        if st[i..i + needle.len] == needle {
            pos = i;
            break;
        }
        i++;
    }
    if pos < 0 { return id, false; }
    var end = pos + needle.len;
    while end < st.len && st[end] >= '0' && st[end] <= '9' {
        end++;
    }
    var next: u8[>..] = [];
    next.append(st[..pos + needle.len]);
    format(next, power);
    next.append(st[end..]);
    let nid = blocks::id_by_state_str(next);
    if nid >= 0 && (nid as u16) != id {
        return nid as u16, true;
    }
    return id, false;
}

// Propagates redstone power (up to 15 blocks) from (sx, sy, sz), updating redstone wire
// power=0..15 blockstates, lamp lighting, powered doors/gates, and ignited TNT blocks.
fn propagate_collect(
    w:        world::World&,
    sx:       i32,
    sy:       i32,
    sz:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    let src = world::get_block(w, sx, sy, sz);
    var init_power: u8              = if is_power_source(src) { 15 } else { neighbor_source_power(w, sx, sy, sz) };
    var queue:      SignalNode[>..] = [];
    queue.push(SignalNode { x: sx, y: sy, z: sz, power: init_power });

    if is_redstone_wire(src) {
        let wnext, wok = set_wire_power(src, init_power);
        if wok {
            world::set_block(w, sx, sy, sz, wnext);
            changed.push(ChangedBlock { x: sx, y: sy, z: sz, state: wnext });
        }
    }

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];

    var lamps_updated: i32 = 0;
    var head:          i64 = 0;
    while head < queue.len && head < 256 {
        let cur = queue[head];
        head++;
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            let nb = world::get_block(w, nx, ny, nz);

            if nb == blocks::REDSTONE_LAMP && cur.power > 0 {
                world::set_block(w, nx, ny, nz, blocks::REDSTONE_LAMP_LIT);
                changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::REDSTONE_LAMP_LIT });
                lamps_updated++;
            } else if nb == blocks::REDSTONE_LAMP_LIT && cur.power == 0 && neighbor_source_power(w, nx, ny, nz) == 0 {
                world::set_block(w, nx, ny, nz, blocks::REDSTONE_LAMP);
                changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::REDSTONE_LAMP });
                lamps_updated++;
            } else if nb == blocks::TNT && cur.power > 0 {
                var already = false;
                for t in tnt_hits {
                    if t.x == nx && t.y == ny && t.z == nz {
                        already = true;
                        break;
                    }
                }
                if !already {
                    tnt_hits.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::TNT });
                }
            } else if is_redstone_wire(nb) {
                let next_p: u8 = if cur.power > 1 { cur.power - 1 } else { neighbor_source_power(w, nx, ny, nz) };
                var seen = false;
                for prev in queue {
                    if prev.x == nx && prev.y == ny && prev.z == nz && (prev.power >= next_p || (cur.power == 0 && prev.power == 0)) {
                        seen = true;
                        break;
                    }
                }
                if !seen {
                    let wnext, wok = set_wire_power(nb, next_p);
                    if wok {
                        world::set_block(w, nx, ny, nz, wnext);
                        changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: wnext });
                    }
                    queue.push(SignalNode { x: nx, y: ny, z: nz, power: next_p });
                }
            } else {
                var nb_name: u8[>..] = [];
                blocks::append_name(nb, nb_name);
                if has_sub(nb_name, "_door") || has_sub(nb_name, "trapdoor") || has_sub(nb_name, "fence_gate") {
                    let want_open = cur.power > 0;
                    let target_prop = if want_open { "open=true" } else { "open=false" };
                    let old_prop = if want_open { "open=false" } else { "open=true" };
                    let dnext, dok = swap_state_prop(nb, old_prop, target_prop);
                    if dok {
                        world::set_block(w, nx, ny, nz, dnext);
                        changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: dnext });
                    }
                }
            }
        }
    }
    return lamps_updated;
}

fn propagate_from(w: world::World&, sx: i32, sy: i32, sz: i32) -> i32 {
    var changed:  ChangedBlock[>..] = [];
    var tnt_hits: ChangedBlock[>..] = [];
    return propagate_collect(w, sx, sy, sz, changed, tnt_hits);
}

// Processes due TICK_KIND_REDSTONE events popped by world::tick (e.g. button auto-release).
fn tick_scheduled(w: world::World&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    var processed: i32 = 0;
    for st in due {
        let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
        if blocks::is_air_like(cur) { continue; }
        var name: u8[>..] = [];
        blocks::append_name(cur, name);
        if has_sub(name, "_button") {
            let next, ok = swap_state_prop(cur, "powered=true", "powered=false");
            if ok {
                world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                if st.dim == world::DIM_OVERWORLD {
                    let _ = propagate_from(w, st.x, st.y, st.z);
                }
                processed++;
            }
        }
    }
    return processed;
}
