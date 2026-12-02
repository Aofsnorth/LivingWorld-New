// Container binary persistence codec (LWC3 durability-preserving format).
//
// Public invariants:
// - Fixed 48-byte little-endian header + `CRC-32`-checked payload; every `ItemStack` encodes as 5 bytes (`item_id`, `count`, `durability`).
// - Encoders skip inactive slots; decoders bounds-check all offsets (`LWC_STACK_V3_BYTES = 5`) before reading.
namespace container;

import std;
import binary;
import core.net;
import gameplay.item;
import gameplay.container.types;

const LWC_V3_HEADER_LEN:  i64 = 48;
const LWC_STACK_V3_BYTES: i64 = 5;

fn write_stack_v3(out: u8[>..]&, st: item::ItemStack) {
    binary::write_u16le(out, st.item_id);
    out.push(st.count);
    binary::write_i16le(out, st.durability);
}

fn read_stack_v3(data: const u8[:], at: i64) -> item::ItemStack, bool {
    if at + LWC_STACK_V3_BYTES > data.len { return item::empty_stack(), false; }
    let iid, ok1 = binary::read_u16le(data, at);
    let dur, ok2 = binary::read_i16le(data, at + 3);
    if !ok1 || !ok2 { return item::empty_stack(), false; }
    return item::ItemStack { item_id: iid, count: data[at + 2], durability: dur }, true;
}

// LWC3 binary format persists chests, furnaces, hoppers, dispensers, campfires, jukeboxes,
// lecterns, chiseled bookshelves, decorated pots, and shulker boxes with durability-preserving stacks.
fn encode_lwc3(s: Store&, out: u8[>..]&) {
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in CHEST_SLOTS { write_stack_v3(payload, c.slots[i]); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        payload.push(furnace_kind_to_u8(f.kind));
        write_stack_v3(payload, f.input);
        write_stack_v3(payload, f.fuel);
        write_stack_v3(payload, f.output);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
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
        for i in HOPPER_SLOTS { write_stack_v3(payload, h.slots[i]); }
    }
    var d_cnt: u32 = 0;
    for d in s.dispensers {
        if !d.active { continue; }
        d_cnt++;
        binary::write_i32le(payload, d.x);
        binary::write_i32le(payload, d.y);
        binary::write_i32le(payload, d.z);
        payload.push(if d.is_dropper { 1 } else { 0 });
        for i in DISPENSER_SLOTS { write_stack_v3(payload, d.slots[i]); }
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
            write_stack_v3(payload, cf.items[i]);
            binary::write_i32le(payload, cf.cook_ticks[i]);
        }
    }
    var jb_cnt: u32 = 0;
    for jb in s.jukeboxes {
        if !jb.active { continue; }
        jb_cnt++;
        binary::write_i32le(payload, jb.x);
        binary::write_i32le(payload, jb.y);
        binary::write_i32le(payload, jb.z);
        binary::write_u16le(payload, jb.disc_item_id);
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
    }
    var bs_cnt: u32 = 0;
    for bs in s.bookshelves {
        if !bs.active { continue; }
        bs_cnt++;
        binary::write_i32le(payload, bs.x);
        binary::write_i32le(payload, bs.y);
        binary::write_i32le(payload, bs.z);
        binary::write_i32le(payload, bs.last_interacted_slot);
        for i in BOOKSHELF_SLOTS { write_stack_v3(payload, bs.slots[i]); }
    }
    var pt_cnt: u32 = 0;
    for pt in s.pots {
        if !pt.active { continue; }
        pt_cnt++;
        binary::write_i32le(payload, pt.x);
        binary::write_i32le(payload, pt.y);
        binary::write_i32le(payload, pt.z);
        write_stack_v3(payload, pt.item);
    }
    var sb_cnt: u32 = 0;
    for sb in s.shulker_boxes {
        if !sb.active { continue; }
        sb_cnt++;
        binary::write_i32le(payload, sb.x);
        binary::write_i32le(payload, sb.y);
        binary::write_i32le(payload, sb.z);
        payload.push(sb.color);
        for i in SHULKER_SLOTS { write_stack_v3(payload, sb.slots[i]); }
    }
    let crc = net::crc32(payload);
    out.append("LWC3");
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

fn decode_lwc3(data: const u8[:], s: Store&) -> bool {
    if data.len < LWC_V3_HEADER_LEN || data[0..4] != "LWC3" { return false; }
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

    var parsed = Store {};
    var off: i64 = 0;
    for _ in c_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        var ch = ChestData { x: x, y: y, z: z };
        for i in CHEST_SLOTS {
            let st, ok = read_stack_v3(payload, off);
            if !ok { return false; }
            ch.slots[i] = st;
            off += LWC_STACK_V3_BYTES;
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
        let inp, k1 = read_stack_v3(payload, off);
        let fl, k2 = read_stack_v3(payload, off + 5);
        let outp, k3 = read_stack_v3(payload, off + 10);
        let bt, k4 = binary::read_i32le(payload, off + 15);
        let bm, k5 = binary::read_i32le(payload, off + 19);
        let ct, k6 = binary::read_i32le(payload, off + 23);
        if !k1 || !k2 || !k3 || !k4 || !k5 || !k6 { return false; }
        off += 27;
        parsed.furnaces.push(FurnaceData {
            x:          x, y: y, z: z, kind: kind, input: inp, fuel: fl, output: outp,
            burn_ticks: bt, burn_max: bm, cook_ticks: ct,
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
        var h = HopperData { x: x, y: y, z: z, locked: locked, cooldown_ticks: cd };
        for i in HOPPER_SLOTS {
            let st, ok = read_stack_v3(payload, off);
            if !ok { return false; }
            h.slots[i] = st;
            off += LWC_STACK_V3_BYTES;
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
        var d = DispenserData { x: x, y: y, z: z, is_dropper: is_drop };
        for i in DISPENSER_SLOTS {
            let st, ok = read_stack_v3(payload, off);
            if !ok { return false; }
            d.slots[i] = st;
            off += LWC_STACK_V3_BYTES;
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
        var cf = CampfireData { x: x, y: y, z: z, lit: (flags & 1) != 0, signal: (flags & 2) != 0 };
        for i in CAMPFIRE_SLOTS {
            let st, ok1 = read_stack_v3(payload, off);
            let ct, ok2 = binary::read_i32le(payload, off + 5);
            if !ok1 || !ok2 { return false; }
            cf.items[i] = st;
            cf.cook_ticks[i] = ct;
            off += 9;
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
        parsed.jukeboxes.push(JukeboxData { x: x, y: y, z: z, disc_item_id: disc });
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
        parsed.lecterns.push(LecternData { x: x, y: y, z: z, has_book: has_bk, page: pg, total_pages: tp });
    }
    for _ in bs_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        let last_slot, ol = binary::read_i32le(payload, off + 12);
        if !ox || !oy || !oz || !ol { return false; }
        off += 16;
        var bs = ChiseledBookshelfData { x: x, y: y, z: z, last_interacted_slot: last_slot };
        for i in BOOKSHELF_SLOTS {
            let st, ok = read_stack_v3(payload, off);
            if !ok { return false; }
            bs.slots[i] = st;
            off += LWC_STACK_V3_BYTES;
        }
        parsed.bookshelves.push(bs);
    }
    for _ in pt_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        let st, ost = read_stack_v3(payload, off + 12);
        if !ox || !oy || !oz || !ost { return false; }
        off += 17;
        parsed.pots.push(DecoratedPotData { x: x, y: y, z: z, item: st });
    }
    for _ in sb_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz || off + 13 > payload.len { return false; }
        let color = payload[off + 12];
        off += 13;
        var sb = ShulkerBoxData { x: x, y: y, z: z, color: color };
        for i in SHULKER_SLOTS {
            let st, ok = read_stack_v3(payload, off);
            if !ok { return false; }
            sb.slots[i] = st;
            off += LWC_STACK_V3_BYTES;
        }
        parsed.shulker_boxes.push(sb);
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
