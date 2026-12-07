// Container binary persistence codec (LWC1 / LWC2 & file I/O dispatch).
//
// Public invariants:
// - Fixed 16-byte little-endian header (`magic[4] | chest_count | furnace_count | payload_crc32`); `3`-byte stacks (no durability).
// - Encoders serialize only `active` records; decoders bounds-check every slice read and verify payload `CRC-32`.
namespace container;

import std;
import os;
import binary;
import core.net;
import gameplay.item;
import gameplay.container.types;
import gameplay.container.codec_v3;

const LWC_V1_V2_HEADER_LEN: i64 = 16;
const LWC_STACK_V1_BYTES:   i64 = 3;

fn write_stack(out: u8[>..]&, st: item::ItemStack) {
    binary::write_u16le(out, st.item_id);
    out.push(st.count);
}

fn read_stack(data: const u8[:], at: i64) -> item::ItemStack, bool {
    if at < 0 || at + LWC_STACK_V1_BYTES > data.len { return item::empty_stack(), false; }
    let iid, ok = binary::read_u16le(data, at);
    if !ok { return item::empty_stack(), false; }
    let cnt = data[at + 2];
    if iid == item::ITEM_AIR || cnt == 0 { return item::empty_stack(), true; }
    return item::ItemStack { item_id: iid, count: cnt }, true;
}

// LWC1 binary format: "LWC1"(4) | chest_count(u32le) | furnace_count(u32le) | payload_crc32(u32le) | payload
fn encode_lwc1(s: Store&, out: u8[>..]&) {
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in CHEST_SLOTS { write_stack(payload, c.slots[i]); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        write_stack(payload, f.input);
        write_stack(payload, f.fuel);
        write_stack(payload, f.output);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
    }
    let crc = net::crc32(payload);
    out.append("LWC1");
    binary::write_u32le(out, c_cnt);
    binary::write_u32le(out, f_cnt);
    binary::write_u32le(out, crc);
    out.append(payload);
}

// LWC2 binary format extends LWC1 by storing the FurnaceKind byte for each furnace.
fn encode_lwc2(s: Store&, out: u8[>..]&) {
    var payload: u8[>..] = [];
    var c_cnt:   u32     = 0;
    for c in s.chests {
        if !c.active { continue; }
        c_cnt++;
        binary::write_i32le(payload, c.x);
        binary::write_i32le(payload, c.y);
        binary::write_i32le(payload, c.z);
        for i in CHEST_SLOTS { write_stack(payload, c.slots[i]); }
    }
    var f_cnt: u32 = 0;
    for f in s.furnaces {
        if !f.active { continue; }
        f_cnt++;
        binary::write_i32le(payload, f.x);
        binary::write_i32le(payload, f.y);
        binary::write_i32le(payload, f.z);
        payload.push(furnace_kind_to_u8(f.kind));
        write_stack(payload, f.input);
        write_stack(payload, f.fuel);
        write_stack(payload, f.output);
        binary::write_i32le(payload, f.burn_ticks);
        binary::write_i32le(payload, f.burn_max);
        binary::write_i32le(payload, f.cook_ticks);
    }
    let crc = net::crc32(payload);
    out.append("LWC2");
    binary::write_u32le(out, c_cnt);
    binary::write_u32le(out, f_cnt);
    binary::write_u32le(out, crc);
    out.append(payload);
}

fn decode_lwc(data: const u8[:], s: Store&) -> bool {
    if data.len >= 4 && data[0..4] == "LWC7" {
        return decode_lwc7(data, s);
    }
    if data.len >= 4 && data[0..4] == "LWC6" {
        return decode_lwc6(data, s);
    }
    if data.len >= 4 && data[0..4] == "LWC5" {
        return decode_lwc5(data, s);
    }
    if data.len >= 4 && data[0..4] == "LWC4" {
        return decode_lwc4(data, s);
    }
    if data.len >= 4 && data[0..4] == "LWC3" {
        return decode_lwc3(data, s);
    }
    if data.len < LWC_V1_V2_HEADER_LEN { return false; }
    let is_v1 = data[0..4] == "LWC1";
    let is_v2 = data[0..4] == "LWC2";
    if !is_v1 && !is_v2 { return false; }

    let c_cnt, ok1 = binary::read_u32le(data, 4);
    let f_cnt, ok2 = binary::read_u32le(data, 8);
    let expected_crc, ok3 = binary::read_u32le(data, 12);
    if !ok1 || !ok2 || !ok3 { return false; }
    let payload = data[LWC_V1_V2_HEADER_LEN..];
    if net::crc32(payload) != expected_crc { return false; }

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
            let st, ok = read_stack(payload, off);
            if !ok { return false; }
            ch.slots[i] = st;
            off += LWC_STACK_V1_BYTES;
        }
        parsed.chests.push(ch);
    }
    for _ in f_cnt {
        let x, ox = binary::read_i32le(payload, off);
        let y, oy = binary::read_i32le(payload, off + 4);
        let z, oz = binary::read_i32le(payload, off + 8);
        if !ox || !oy || !oz { return false; }
        off += 12;
        var kind = FurnaceKind.Regular;
        if is_v2 {
            if off >= payload.len { return false; }
            kind = furnace_kind_from_u8(payload[off]);
            off++;
        }
        let inp, o1 = read_stack(payload, off);
        let fl, o2 = read_stack(payload, off + 3);
        let outp, o3 = read_stack(payload, off + 6);
        let bt, o4 = binary::read_i32le(payload, off + 9);
        let bm, o5 = binary::read_i32le(payload, off + 13);
        let ct, o6 = binary::read_i32le(payload, off + 17);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 { return false; }
        off += 21;
        parsed.furnaces.push(FurnaceData {
            x:          x,
            y:          y,
            z:          z,
            kind:       kind,
            input:      inp,
            fuel:       fl,
            output:     outp,
            burn_ticks: if bt < 0 { 0 } else { bt },
            burn_max:   if bm < 0 { 0 } else { bm },
            cook_ticks: if ct < 0 { 0 } else { ct },
            dim:        0,
        });
    }
    if off != payload.len { return false; }
    s.chests.clear();
    for c in parsed.chests { s.chests.push(c); }
    s.furnaces.clear();
    for f in parsed.furnaces { s.furnaces.push(f); }
    s.hoppers.clear();
    s.dispensers.clear();
    s.campfires.clear();
    s.jukeboxes.clear();
    s.lecterns.clear();
    s.bookshelves.clear();
    s.pots.clear();
    s.shulker_boxes.clear();
    s.dirty = false;
    return true;
}

fn decode_lwc1(data: const u8[:], s: Store&) -> bool {
    return decode_lwc(data, s);
}

fn save_file(dir: const u8[:], s: Store&) -> bool {
    make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var buf: u8[>..] = [];
    encode_lwc7(s, buf);
    let ok = write_file_atomic(path, buf);
    if ok { s.dirty = false; }
    return ok;
}

fn load_file(dir: const u8[:], s: Store&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/containers.lwc1");
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }
    return decode_lwc(raw, s);
}
