// Container binary persistence codec (LWC3 durability, LWC4 potion_id, LWC5 furnace/campfire dim, LWC6 chest/hopper/dispenser dim, & LWC7 remaining container dim formats).
//
// Public invariants:
// - Fixed 48-byte little-endian header + `CRC-32`-checked payload; every `ItemStack` encodes as
//   5 bytes in LWC3 (`item_id`, `count`, `durability`) or 7 bytes in LWC4–LWC7 (adding `potion_id: i16le`).
// - LWC5 appends `dim: i32le` to each `FurnaceData` and `CampfireData` record; legacy LWC3/LWC4 default `dim` to `0`.
// - LWC6 additionally appends `dim: i32le` to each `ChestData`, `HopperData`, and `DispenserData` record; LWC3–LWC5 default `dim` to `0`.
// - LWC7 additionally appends `dim: i32le` to each `JukeboxData`, `LecternData`, `ChiseledBookshelfData`, `DecoratedPotData`, and `ShulkerBoxData` record, and appends `stored_xp: f32le` to each `FurnaceData` record; LWC3–LWC6 (and legacy LWC7 payloads without `stored_xp`) default `dim` / `stored_xp` to `0` / `0.0`.
// - Encoders skip inactive slots; decoders bounds-check all offsets before reading.
namespace container;

import std;
import binary;
import core.net;
import gameplay.item;
import gameplay.container.types;

const LWC_V3_HEADER_LEN:  i64 = 48;
const LWC_STACK_V3_BYTES: i64 = 5;
const LWC_STACK_V4_BYTES: i64 = 7;

fn sanitize_stored_xp(v: f32) -> f32 {
    if !(v > 0.0) || v > 1.0e9 { return 0.0; }
    return v;
}

fn cnc3_clamp_nonneg_i32(v: i32) -> i32 {
    return if v < 0 { 0 } else { v };
}

fn cnc3_sanitize_stack(iid: u16, cnt: u8, dur: i16, pot: i16) -> item::ItemStack {
    if iid == item::ITEM_AIR || cnt == 0 {
        return item::empty_stack();
    }
    let clean_dur: i16 = if dur < 0 { 0 } else { dur };
    let clean_pot: i16 = if pot < -1 { -1 } else { pot };
    return item::ItemStack {
        item_id:    iid,
        count:      cnt,
        durability: clean_dur,
        potion_id:  clean_pot,
    };
}

fn cnc3_expected_payload_len(
    ver:    i32,
    c_cnt:  u32,
    f_cnt:  u32,
    h_cnt:  u32,
    d_cnt:  u32,
    cf_cnt: u32,
    jb_cnt: u32,
    lc_cnt: u32,
    bs_cnt: u32,
    pt_cnt: u32,
    sb_cnt: u32,
) -> i64 {
    let sb:       i64 = if ver >= 4 { LWC_STACK_V4_BYTES } else { LWC_STACK_V3_BYTES };
    let dim_f_cf: i64 = if ver >= 5 { 4 } else { 0 };
    let dim_chd:  i64 = if ver >= 6 { 4 } else { 0 };
    let dim_v7:   i64 = if ver >= 7 { 4 } else { 0 };
    return c_cnt * (12 + CHEST_SLOTS * sb + dim_chd) +
        f_cnt * (25 + 3 * sb + dim_f_cf) +
        h_cnt * (17 + HOPPER_SLOTS * sb + dim_chd) +
        d_cnt * (13 + DISPENSER_SLOTS * sb + dim_chd) +
        cf_cnt * (13 + CAMPFIRE_SLOTS * (sb + 4) + dim_f_cf) +
        jb_cnt * (14 + dim_v7) +
        lc_cnt * (21 + dim_v7) +
        bs_cnt * (16 + BOOKSHELF_SLOTS * sb + dim_v7) +
        pt_cnt * (12 + sb + dim_v7) +
        sb_cnt * (13 + SHULKER_SLOTS * sb + dim_v7);
}

fn write_stack_v3(out: u8[>..]&, st: item::ItemStack) {
    let norm = cnc3_sanitize_stack(st.item_id, st.count, st.durability, st.potion_id);
    binary::write_u16le(out, norm.item_id);
    out.push(norm.count);
    binary::write_i16le(out, norm.durability);
}

fn write_stack_v4(out: u8[>..]&, st: item::ItemStack) {
    let norm = cnc3_sanitize_stack(st.item_id, st.count, st.durability, st.potion_id);
    binary::write_u16le(out, norm.item_id);
    out.push(norm.count);
    binary::write_i16le(out, norm.durability);
    binary::write_i16le(out, norm.potion_id);
}

fn write_stack_ver(out: u8[>..]&, st: item::ItemStack, is_v4: bool) {
    if is_v4 {
        write_stack_v4(out, st);
    } else {
        write_stack_v3(out, st);
    }
}

fn read_stack_v3(data: const u8[:], at: i64) -> item::ItemStack, bool {
    if at < 0 || at + LWC_STACK_V3_BYTES > data.len { return item::empty_stack(), false; }
    let iid, ok1 = binary::read_u16le(data, at);
    let dur, ok2 = binary::read_i16le(data, at + 3);
    if !ok1 || !ok2 { return item::empty_stack(), false; }
    return cnc3_sanitize_stack(iid, data[at + 2], dur, -1), true;
}

fn read_stack_v4(data: const u8[:], at: i64) -> item::ItemStack, bool {
    if at < 0 || at + LWC_STACK_V4_BYTES > data.len { return item::empty_stack(), false; }
    let iid, ok1 = binary::read_u16le(data, at);
    let dur, ok2 = binary::read_i16le(data, at + 3);
    let pot, ok3 = binary::read_i16le(data, at + 5);
    if !ok1 || !ok2 || !ok3 { return item::empty_stack(), false; }
    return cnc3_sanitize_stack(iid, data[at + 2], dur, pot), true;
}

fn read_stack_ver(data: const u8[:], at: i64, is_v4: bool) -> item::ItemStack, bool {
    if is_v4 { return read_stack_v4(data, at); }
    return read_stack_v3(data, at);
}

// LWC3/LWC4/LWC5/LWC6/LWC7 binary format persists chests, furnaces, hoppers, dispensers, campfires, jukeboxes,
// lecterns, chiseled bookshelves, decorated pots, and shulker boxes.
fn encode_lwc_ver(s: Store&, out: u8[>..]&, ver: i32) {
    let is_v4 = ver >= 4;
    let has_dim = ver >= 5;
    let has_chd_dim = ver >= 6;
    let has_v7_dim = ver >= 7;
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in CHEST_SLOTS { write_stack_ver(payload, c.slots[i], is_v4); }
        if has_chd_dim { binary::write_i32le(payload, c.dim); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        payload.push(furnace_kind_to_u8(f.kind));
        write_stack_ver(payload, f.input, is_v4);
        write_stack_ver(payload, f.fuel, is_v4);
        write_stack_ver(payload, f.output, is_v4);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
        if has_dim { binary::write_i32le(payload, f.dim); }
        if has_v7_dim { binary::write_f32le(payload, sanitize_stored_xp(f.stored_xp)); }
    }
    var h_cnt: u32 = 0;
    for h in s.hoppers {
        if !h.active { continue; }
        h_cnt++;
        binary::write_i32le(payload, h.x);
        binary::write_i32le(payload, h.y);
        binary::write_i32le(payload, h.z);
        payload.push(if h.locked { 1 } else { 0 });
        binary::write_i32le(payload, h.cooldown_ticks);
        for i in HOPPER_SLOTS { write_stack_ver(payload, h.slots[i], is_v4); }
        if has_chd_dim { binary::write_i32le(payload, h.dim); }
    }
    var d_cnt: u32 = 0;
    for d in s.dispensers {
        if !d.active { continue; }
        d_cnt++;
        binary::write_i32le(payload, d.x);
        binary::write_i32le(payload, d.y);
        binary::write_i32le(payload, d.z);
        payload.push(if d.is_dropper { 1 } else { 0 });
        for i in DISPENSER_SLOTS { write_stack_ver(payload, d.slots[i], is_v4); }
        if has_chd_dim { binary::write_i32le(payload, d.dim); }
    }
    var cf_cnt: u32 = 0;
    for cf in s.campfires {
        if !cf.active { continue; }
        cf_cnt++;
        binary::write_i32le(payload, cf.x);
        binary::write_i32le(payload, cf.y);
        binary::write_i32le(payload, cf.z);
        let flags: u8 = (if cf.lit { 1 } else { 0 }) | (if cf.signal { 2 } else { 0 });
        payload.push(flags);
        for i in CAMPFIRE_SLOTS {
            write_stack_ver(payload, cf.items[i], is_v4);
            binary::write_i32le(payload, cf.cook_ticks[i]);
        }
        if has_dim { binary::write_i32le(payload, cf.dim); }
    }
    var jb_cnt: u32 = 0;
    for jb in s.jukeboxes {
        if !jb.active { continue; }
        jb_cnt++;
        binary::write_i32le(payload, jb.x);
        binary::write_i32le(payload, jb.y);
        binary::write_i32le(payload, jb.z);
        binary::write_u16le(payload, jb.disc_item_id);
        if has_v7_dim { binary::write_i32le(payload, jb.dim); }
    }
    var lc_cnt: u32 = 0;
    for lc in s.lecterns {
        if !lc.active { continue; }
        lc_cnt++;
        binary::write_i32le(payload, lc.x);
        binary::write_i32le(payload, lc.y);
        binary::write_i32le(payload, lc.z);
        payload.push(if lc.has_book { 1 } else { 0 });
        binary::write_i32le(payload, lc.page);
        binary::write_i32le(payload, lc.total_pages);
        if has_v7_dim { binary::write_i32le(payload, lc.dim); }
    }
    var bs_cnt: u32 = 0;
    for bs in s.bookshelves {
        if !bs.active { continue; }
        bs_cnt++;
        binary::write_i32le(payload, bs.x);
        binary::write_i32le(payload, bs.y);
        binary::write_i32le(payload, bs.z);
        binary::write_i32le(payload, bs.last_interacted_slot);
        for i in BOOKSHELF_SLOTS { write_stack_ver(payload, bs.slots[i], is_v4); }
        if has_v7_dim { binary::write_i32le(payload, bs.dim); }
    }
    var pt_cnt: u32 = 0;
    for pt in s.pots {
        if !pt.active { continue; }
        pt_cnt++;
        binary::write_i32le(payload, pt.x);
        binary::write_i32le(payload, pt.y);
        binary::write_i32le(payload, pt.z);
        write_stack_ver(payload, pt.item, is_v4);
        if has_v7_dim { binary::write_i32le(payload, pt.dim); }
    }
    var sb_cnt: u32 = 0;
    for sb in s.shulker_boxes {
        if !sb.active { continue; }
        sb_cnt++;
        binary::write_i32le(payload, sb.x);
        binary::write_i32le(payload, sb.y);
        binary::write_i32le(payload, sb.z);
        payload.push(sb.color);
        for i in SHULKER_SLOTS { write_stack_ver(payload, sb.slots[i], is_v4); }
        if has_v7_dim { binary::write_i32le(payload, sb.dim); }
    }
    let crc = net::crc32(payload);
    let magic: const u8[:] = if ver >= 7 {
        "LWC7"
    } else if ver == 6 {
        "LWC6"
    } else if ver == 5 {
        "LWC5"
    } else if ver == 4 {
        "LWC4"
    } else {
        "LWC3"
    };
    out.append(magic);
    binary::write_u32le(out, c_cnt);
    binary::write_u32le(out, f_cnt);
    binary::write_u32le(out, h_cnt);
    binary::write_u32le(out, d_cnt);
    binary::write_u32le(out, cf_cnt);
    binary::write_u32le(out, jb_cnt);
    binary::write_u32le(out, lc_cnt);
    binary::write_u32le(out, bs_cnt);
    binary::write_u32le(out, pt_cnt);
    binary::write_u32le(out, sb_cnt);
    binary::write_u32le(out, crc);
    out.append(payload);
}

fn encode_lwc3(s: Store&, out: u8[>..]&) {
    encode_lwc_ver(s, out, 3);
}

fn encode_lwc4(s: Store&, out: u8[>..]&) {
    encode_lwc_ver(s, out, 4);
}

fn encode_lwc5(s: Store&, out: u8[>..]&) {
    encode_lwc_ver(s, out, 5);
}

fn encode_lwc6(s: Store&, out: u8[>..]&) {
    encode_lwc_ver(s, out, 6);
}

fn encode_lwc7(s: Store&, out: u8[>..]&) {
    encode_lwc_ver(s, out, 7);
}

fn decode_lwc_ver(data: const u8[:], s: Store&, ver: i32) -> bool {
    if ver < 3 || ver > 7 { return false; }
    let is_v4 = ver >= 4;
    let has_dim = ver >= 5;
    let has_chd_dim = ver >= 6;
    let has_v7_dim = ver >= 7;
    let magic: const u8[:] = if ver >= 7 {
        "LWC7"
    } else if ver == 6 {
        "LWC6"
    } else if ver == 5 {
        "LWC5"
    } else if ver == 4 {
        "LWC4"
    } else {
        "LWC3"
    };
    if data.len < LWC_V3_HEADER_LEN || data[0..4] != magic { return false; }
    let sb = if is_v4 { LWC_STACK_V4_BYTES } else { LWC_STACK_V3_BYTES };
    let c_cnt, o1 = binary::read_u32le(data, 4);
    let f_cnt, o2 = binary::read_u32le(data, 8);
    let h_cnt, o3 = binary::read_u32le(data, 12);
    let d_cnt, o4 = binary::read_u32le(data, 16);
    let cf_cnt, o5 = binary::read_u32le(data, 20);
    let jb_cnt, o6 = binary::read_u32le(data, 24);
    let lc_cnt, o7 = binary::read_u32le(data, 28);
    let bs_cnt, o8 = binary::read_u32le(data, 32);
    let pt_cnt, o9 = binary::read_u32le(data, 36);
    let sb_cnt, o10 = binary::read_u32le(data, 40);
    let expected_crc, o11 = binary::read_u32le(data, 44);
    if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 || !o7 || !o8 || !o9 || !o10 || !o11 { return false; }
    let payload = data[LWC_V3_HEADER_LEN..];
    if net::crc32(payload) != expected_crc { return false; }
    let base_len = cnc3_expected_payload_len(
        ver, c_cnt, f_cnt, h_cnt, d_cnt, cf_cnt, jb_cnt, lc_cnt, bs_cnt, pt_cnt, sb_cnt,
    );
    let has_furnace_xp = has_v7_dim && f_cnt > 0 && payload.len == base_len + (f_cnt as i64) * 4;
    if !has_furnace_xp && payload.len != base_len { return false; }

    var parsed = Store {};
    var off: i64 = 0;
    for _ in c_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        var ch = ChestData { x: x, y: y, z: z, dim: 0 };
        for i in CHEST_SLOTS {
            let st, ok = read_stack_ver(payload, off, is_v4);
            if !ok { return false; }
            ch.slots[i] = st;
            off += sb;
        }
        if has_chd_dim {
            if off + 4 > payload.len { return false; }
            let d_val, od = binary::read_i32le(payload, off);
            if !od { return false; }
            ch.dim = d_val;
            off += 4;
        }
        parsed.chests.push(ch);
    }
    for _ in f_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 13 > payload.len { return false; }
        let kind = furnace_kind_from_u8(payload[off + 12]);
        off += 13;
        let inp, k1 = read_stack_ver(payload, off, is_v4);
        let fl, k2 = read_stack_ver(payload, off + sb, is_v4);
        let outp, k3 = read_stack_ver(payload, off + sb * 2, is_v4);
        let bt, k4 = binary::read_i32le(payload, off + sb * 3);
        let bm, k5 = binary::read_i32le(payload, off + sb * 3 + 4);
        let ct, k6 = binary::read_i32le(payload, off + sb * 3 + 8);
        if !k1 || !k2 || !k3 || !k4 || !k5 || !k6 { return false; }
        off += sb * 3 + 12;
        var fdim: i32 = 0;
        if has_dim {
            if off + 4 > payload.len { return false; }
            let d_val, od = binary::read_i32le(payload, off);
            if !od { return false; }
            fdim = d_val;
            off += 4;
        }
        var fxp: f32 = 0.0;
        if has_furnace_xp {
            if off + 4 > payload.len { return false; }
            let xp_val, oxp = binary::read_f32le(payload, off);
            if !oxp { return false; }
            fxp = sanitize_stored_xp(xp_val);
            off += 4;
        }
        let clean_bt = cnc3_clamp_nonneg_i32(bt);
        parsed.furnaces.push(FurnaceData {
            x:          x,
            y:          y,
            z:          z,
            kind:       kind,
            input:      inp,
            fuel:       fl,
            output:     outp,
            burn_ticks: clean_bt,
            burn_max:   cnc3_clamp_nonneg_i32(bm),
            cook_ticks: cnc3_clamp_nonneg_i32(ct),
            stored_xp:  fxp,
            was_lit:    clean_bt > 0,
            dim:        fdim,
        });
    }
    for _ in h_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 17 > payload.len { return false; }
        let locked = payload[off + 12] != 0;
        let cd, ocd = binary::read_i32le(payload, off + 13);
        if !ocd { return false; }
        off += 17;
        var h = HopperData { x: x, y: y, z: z, locked: locked, cooldown_ticks: cnc3_clamp_nonneg_i32(cd), dim: 0 };
        for i in HOPPER_SLOTS {
            let st, ok = read_stack_ver(payload, off, is_v4);
            if !ok { return false; }
            h.slots[i] = st;
            off += sb;
        }
        if has_chd_dim {
            if off + 4 > payload.len { return false; }
            let d_val, od = binary::read_i32le(payload, off);
            if !od { return false; }
            h.dim = d_val;
            off += 4;
        }
        parsed.hoppers.push(h);
    }
    for _ in d_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 13 > payload.len { return false; }
        let is_drop = payload[off + 12] != 0;
        off += 13;
        var d = DispenserData { x: x, y: y, z: z, is_dropper: is_drop, dim: 0 };
        for i in DISPENSER_SLOTS {
            let st, ok = read_stack_ver(payload, off, is_v4);
            if !ok { return false; }
            d.slots[i] = st;
            off += sb;
        }
        if has_chd_dim {
            if off + 4 > payload.len { return false; }
            let d_val, od = binary::read_i32le(payload, off);
            if !od { return false; }
            d.dim = d_val;
            off += 4;
        }
        parsed.dispensers.push(d);
    }
    for _ in cf_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 13 > payload.len { return false; }
        let flags = payload[off + 12];
        off += 13;
        var cf = CampfireData { x: x, y: y, z: z, lit: (flags & 1) != 0, signal: (flags & 2) != 0, dim: 0 };
        for i in CAMPFIRE_SLOTS {
            let st, ok1 = read_stack_ver(payload, off, is_v4);
            let ct, ok2 = binary::read_i32le(payload, off + sb);
            if !ok1 || !ok2 { return false; }
            cf.items[i] = st;
            cf.cook_ticks[i] = cnc3_clamp_nonneg_i32(ct);
            off += sb + 4;
        }
        if has_dim {
            if off + 4 > payload.len { return false; }
            let d_val, od = binary::read_i32le(payload, off);
            if !od { return false; }
            cf.dim = d_val;
            off += 4;
        }
        parsed.campfires.push(cf);
    }
    for _ in jb_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        let disc, od = binary::read_u16le(payload, off + 12);
        if !ox || !oy || !oz || !od { return false; }
        off += 14;
        var jb_dim: i32 = 0;
        if has_v7_dim {
            if off + 4 > payload.len { return false; }
            let d_val, odim = binary::read_i32le(payload, off);
            if !odim { return false; }
            jb_dim = d_val;
            off += 4;
        }
        parsed.jukeboxes.push(JukeboxData { x: x, y: y, z: z, disc_item_id: disc, dim: jb_dim });
    }
    for _ in lc_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 21 > payload.len { return false; }
        let has_bk = payload[off + 12] != 0;
        let pg, opg = binary::read_i32le(payload, off + 13);
        let tp, otp = binary::read_i32le(payload, off + 17);
        if !opg || !otp { return false; }
        off += 21;
        var lc_dim: i32 = 0;
        if has_v7_dim {
            if off + 4 > payload.len { return false; }
            let d_val, odim = binary::read_i32le(payload, off);
            if !odim { return false; }
            lc_dim = d_val;
            off += 4;
        }
        parsed.lecterns.push(LecternData {
            x:           x,
            y:           y,
            z:           z,
            has_book:    has_bk,
            page:        cnc3_clamp_nonneg_i32(pg),
            total_pages: cnc3_clamp_nonneg_i32(tp),
            dim:         lc_dim,
        });
    }
    for _ in bs_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        let last_slot, ol = binary::read_i32le(payload, off + 12);
        if !ox || !oy || !oz || !ol { return false; }
        off += 16;
        let clean_last_slot: i32 = if last_slot < -1 || last_slot >= BOOKSHELF_SLOTS { -1 } else { last_slot };
        var bs = ChiseledBookshelfData { x: x, y: y, z: z, last_interacted_slot: clean_last_slot, dim: 0 };
        for i in BOOKSHELF_SLOTS {
            let st, ok = read_stack_ver(payload, off, is_v4);
            if !ok { return false; }
            bs.slots[i] = st;
            off += sb;
        }
        if has_v7_dim {
            if off + 4 > payload.len { return false; }
            let d_val, odim = binary::read_i32le(payload, off);
            if !odim { return false; }
            bs.dim = d_val;
            off += 4;
        }
        parsed.bookshelves.push(bs);
    }
    for _ in pt_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        let st, ost = read_stack_ver(payload, off + 12, is_v4);
        if !ox || !oy || !oz || !ost { return false; }
        off += 12 + sb;
        var pt_dim: i32 = 0;
        if has_v7_dim {
            if off + 4 > payload.len { return false; }
            let d_val, odim = binary::read_i32le(payload, off);
            if !odim { return false; }
            pt_dim = d_val;
            off += 4;
        }
        parsed.pots.push(DecoratedPotData { x: x, y: y, z: z, item: st, dim: pt_dim });
    }
    for _ in sb_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 13 > payload.len { return false; }
        let color = payload[off + 12];
        off += 13;
        var shb = ShulkerBoxData { x: x, y: y, z: z, color: color, dim: 0 };
        for i in SHULKER_SLOTS {
            let st, ok = read_stack_ver(payload, off, is_v4);
            if !ok { return false; }
            shb.slots[i] = st;
            off += sb;
        }
        if has_v7_dim {
            if off + 4 > payload.len { return false; }
            let d_val, odim = binary::read_i32le(payload, off);
            if !odim { return false; }
            shb.dim = d_val;
            off += 4;
        }
        parsed.shulker_boxes.push(shb);
    }
    if off != payload.len { return false; }
    s.chests.clear();
    for c in parsed.chests { s.chests.push(c); }
    s.furnaces.clear();
    for f in parsed.furnaces { s.furnaces.push(f); }
    s.hoppers.clear();
    for h in parsed.hoppers { s.hoppers.push(h); }
    s.dispensers.clear();
    for d in parsed.dispensers { s.dispensers.push(d); }
    s.campfires.clear();
    for cf in parsed.campfires { s.campfires.push(cf); }
    s.jukeboxes.clear();
    for jb in parsed.jukeboxes { s.jukeboxes.push(jb); }
    s.lecterns.clear();
    for lc in parsed.lecterns { s.lecterns.push(lc); }
    s.bookshelves.clear();
    for bs in parsed.bookshelves { s.bookshelves.push(bs); }
    s.pots.clear();
    for pt in parsed.pots { s.pots.push(pt); }
    s.shulker_boxes.clear();
    for sb in parsed.shulker_boxes { s.shulker_boxes.push(sb); }
    s.dirty = false;
    return true;
}

fn decode_lwc3(data: const u8[:], s: Store&) -> bool {
    return decode_lwc_ver(data, s, 3);
}

fn decode_lwc4(data: const u8[:], s: Store&) -> bool {
    return decode_lwc_ver(data, s, 4);
}

fn decode_lwc5(data: const u8[:], s: Store&) -> bool {
    return decode_lwc_ver(data, s, 5);
}

fn decode_lwc6(data: const u8[:], s: Store&) -> bool {
    return decode_lwc_ver(data, s, 6);
}

fn decode_lwc7(data: const u8[:], s: Store&) -> bool {
    return decode_lwc_ver(data, s, 7);
}
