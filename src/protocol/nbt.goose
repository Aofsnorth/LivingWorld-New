// Binary NBT encoder/decoder (Java network & Anvil big-endian format).
namespace nbt;

import std;
import binary;

const TAG_END:        u8 = 0;
const TAG_BYTE:       u8 = 1;
const TAG_SHORT:      u8 = 2;
const TAG_INT:        u8 = 3;
const TAG_LONG:       u8 = 4;
const TAG_FLOAT:      u8 = 5;
const TAG_DOUBLE:     u8 = 6;
const TAG_BYTE_ARRAY: u8 = 7;
const TAG_STRING:     u8 = 8;
const TAG_LIST:       u8 = 9;
const TAG_COMPOUND:   u8 = 10;
const TAG_INT_ARRAY:  u8 = 11;
const TAG_LONG_ARRAY: u8 = 12;

fn write_tag_header(out: u8[>..]&, tag_type: u8, name: const u8[:]) {
    out.push(tag_type);
    binary::write_u16be(out, name.len as u16);
    out.append(name);
}

fn begin_network_compound(out: u8[>..]&) {
    // 1.20.2+ network NBT omits root compound name
    out.push(TAG_COMPOUND);
}

fn begin_compound(out: u8[>..]&, name: const u8[:]) {
    write_tag_header(out, TAG_COMPOUND, name);
}

fn end_compound(out: u8[>..]&) {
    out.push(TAG_END);
}

fn write_byte(out: u8[>..]&, name: const u8[:], v: i8) {
    write_tag_header(out, TAG_BYTE, name);
    out.push(v as! u8);
}

fn write_int(out: u8[>..]&, name: const u8[:], v: i32) {
    write_tag_header(out, TAG_INT, name);
    binary::write_i32be(out, v);
}

fn write_long(out: u8[>..]&, name: const u8[:], v: i64) {
    write_tag_header(out, TAG_LONG, name);
    binary::write_i64be(out, v);
}

fn write_string(out: u8[>..]&, name: const u8[:], v: const u8[:]) {
    write_tag_header(out, TAG_STRING, name);
    binary::write_u16be(out, v.len as u16);
    out.append(v);
}

// Network NBT translate text component: {"translate": key, "with": [{"text": arg_text}]}.
fn write_translate_component(out: u8[>..]&, key: const u8[:], arg_text: const u8[:]) {
    begin_network_compound(out);
    write_string(out, "translate", key);
    write_tag_header(out, TAG_LIST, "with");
    out.push(TAG_COMPOUND);
    binary::write_i32be(out, 1);
    write_string(out, "text", arg_text);
    end_compound(out);
    end_compound(out);
}

fn read_string_payload(data: const u8[:], at: i64) -> const u8[:], i64, bool {
    let slen, ok = binary::read_u16be(data, at);
    if !ok || at + 2 + slen > data.len { return data[..0], 0, false; }
    return data[at + 2..at + 2 + slen], 2 + slen, true;
}
