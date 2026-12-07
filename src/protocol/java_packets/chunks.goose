// Java Edition Protocol 777 chunk column, 9-bit heightmap, and light encoders.
//
// Invariants:
// - Emits 24 sections covering `chunk::MIN_Y..320` with 9-bit heightmaps (37 big-endian `u64`
//   words for 256 columns, clamped to [0, 511]) for `WORLD_SURFACE` (1) and `MOTION_BLOCKING` (4).
// - Java 26.3 (Protocol 777) `PalettedContainer` omits the redundant VarInt long-array length
//   prefix; `java_block_entity_type` returns -1 for non-block-entity states.
namespace java_packets;

import std;
import binary;
import gameplay.blocks;
import world.chunk;
import protocol.codec;
import protocol.blockconv;
import protocol.java_packets.constants;

fn write_codec_bitset_u32(out: u8[>..]&, bits: u32) {
    if bits == 0 {
        codec::write_i32(out, 0);
        return;
    }
    var raw: u8[4] = [
        (bits & 0xFF) as u8,
        ((bits >> 8) & 0xFF) as u8,
        ((bits >> 16) & 0xFF) as u8,
        ((bits >> 24) & 0xFF) as u8,
    ];
    var end: i64 = 4;
    while end > 0 && raw[end - 1] == 0 { end--; }
    codec::write_i32(out, end as i32);
    for i in end { out.push(raw[i]); }
}

fn write_heightmap_9bit(out: u8[>..]&, hm_type: i32, heights: const i16[256]) {
    // 384-block world needs 9 bits/entry (0..511), 7 entries per u64 -> 37 longs for 256 columns.
    codec::write_i32(out, hm_type);
    codec::write_i32(out, 37);
    var cur: u64 = 0;
    var pos: u64 = 0;
    var cnt: i32 = 0;
    for z in 16 {
        for x in 16 {
            var v: i32 = heights[z * 16 + x] + 1 + 64;
            if v < 0 { v = 0; }
            if v > 511 { v = 511; }
            cur = cur | (((v as u64) & 0x1FF) << pos);
            pos += 9;
            cnt++;
            if cnt == 7 {
                binary::write_u64be(out, cur);
                cur = 0;
                pos = 0;
                cnt = 0;
            }
        }
    }
    if cnt > 0 { binary::write_u64be(out, cur); }
}

// Map canonical 26.3 block state ID to Java 26.3 minecraft:block_entity_type protocol_id (0..48),
// or -1 if the block does not have a block entity. Verified against mc-26.3 registries.json & blocks.json.
fn java_block_entity_type(raw: u16) -> i32 {
    if raw < 122 { return -1; }
    if (raw >= 122 && raw <= 125) || (raw >= 128 && raw <= 131) { return 40; } // minecraft:brushable_block (suspicious_sand/gravel)
    if raw >= 665 && raw <= 676 { return 5; }                                  // minecraft:dispenser
    if raw >= 3801 && raw <= 3812 { return 11; }                               // minecraft:piston (moving_piston)
    if raw >= 3836 && raw <= 4091 { return 38; }                               // minecraft:chiseled_bookshelf
    if raw >= 4092 && raw <= 4923 { return 39; }                               // minecraft:shelf (13 wood variants)
    if raw == 5444 { return 9; }                                               // minecraft:mob_spawner
    if raw >= 5445 && raw <= 5462 { return 10; }                               // minecraft:creaking_heart
    if (raw >= 5543 && raw <= 5566) || (raw >= 32925 && raw <= 33116) { return 1; } // minecraft:chest (+ 8 copper chests)
    if raw >= 6883 && raw <= 6890 { return 0; }                                // minecraft:furnace
    if (raw >= 6891 && raw <= 7242) || (raw >= 7415 && raw <= 7502) || (raw >= 24999 && raw <= 25078) { return 7; } // minecraft:sign
    if raw >= 7503 && raw <= 8438 { return 8; }                                // minecraft:hanging_sign
    if raw >= 8633 && raw <= 8634 { return 4; }                                // minecraft:jukebox
    if raw == 11185 { return 13; }                                             // minecraft:enchanting_table
    if raw >= 11186 && raw <= 11193 { return 12; }                             // minecraft:brewing_stand
    if raw == 11202 { return 14; }                                             // minecraft:end_portal
    if raw >= 11317 && raw <= 11324 { return 3; }                              // minecraft:ender_chest
    if (raw >= 11710 && raw <= 11721) || (raw >= 16798 && raw <= 16821) { return 23; } // minecraft:command_block (+ repeating/chain)
    if raw == 11722 { return 15; }                                             // minecraft:beacon
    if raw >= 12682 && raw <= 12961 { return 16; }                             // minecraft:skull
    if raw >= 12974 && raw <= 12997 { return 2; }                              // minecraft:trapped_chest
    if raw >= 13030 && raw <= 13045 { return 19; }                             // minecraft:comparator
    if raw >= 13046 && raw <= 13077 { return 17; }                             // minecraft:daylight_detector
    if raw >= 13080 && raw <= 13089 { return 18; }                             // minecraft:hopper
    if raw >= 13199 && raw <= 13210 { return 6; }                              // minecraft:dropper
    if raw >= 14774 && raw <= 15093 { return 20; }                             // minecraft:banner
    if raw == 16797 { return 22; }                                             // minecraft:end_gateway
    if raw >= 16845 && raw <= 16946 { return 24; }                             // minecraft:shulker_box
    if raw == 18633 || raw == 18634 { return 25; }                             // minecraft:conduit
    if raw >= 24099 && raw <= 24110 { return 26; }                             // minecraft:barrel
    if raw >= 24111 && raw <= 24118 { return 27; }                             // minecraft:smoker
    if raw >= 24119 && raw <= 24126 { return 28; }                             // minecraft:blast_furnace
    if raw >= 24141 && raw <= 24156 { return 29; }                             // minecraft:lectern
    if raw >= 24162 && raw <= 24193 { return 30; }                             // minecraft:bell
    if raw >= 24234 && raw <= 24297 { return 32; }                             // minecraft:campfire
    if raw >= 25079 && raw <= 25082 { return 21; }                             // minecraft:structure_block
    if raw >= 25083 && raw <= 25094 { return 31; }                             // minecraft:jigsaw
    if raw >= 25095 && raw <= 25098 { return 45; }                             // minecraft:test_block
    if raw == 25099 { return 46; }                                             // minecraft:test_instance_block
    if raw >= 25125 && raw <= 25172 { return 33; }                             // minecraft:beehive
    if raw >= 28045 && raw <= 28049 { return 48; }                             // minecraft:potent_sulfur
    if raw >= 30520 && raw <= 30615 { return 34; }                             // minecraft:sculk_sensor
    if raw >= 30616 && raw <= 30999 { return 35; }                             // minecraft:calibrated_sculk_sensor
    if raw >= 31129 && raw <= 31130 { return 36; }                             // minecraft:sculk_catalyst
    if raw >= 31131 && raw <= 31138 { return 37; }                             // minecraft:sculk_shrieker
    if raw >= 33117 && raw <= 33372 { return 47; }                             // minecraft:copper_golem_statue (8 variants)
    if raw >= 35443 && raw <= 35458 { return 41; }                             // minecraft:decorated_pot
    if raw >= 35459 && raw <= 35506 { return 42; }                             // minecraft:crafter
    if raw >= 35507 && raw <= 35518 { return 43; }                             // minecraft:trial_spawner
    if raw >= 35519 && raw <= 35550 { return 44; }                             // minecraft:vault
    return -1;
}

// Module-level reusable scratch buffers for chunk packet encoding (zero per-chunk heap churn).
var g_chk_body:     u8[>..]  = [];
var g_chk_sec_data: u8[>..]  = [];
var g_chk_be_xz:    u8[>..]  = [];
var g_chk_be_y:     i16[>..] = [];
var g_chk_be_type:  i32[>..] = [];
var g_chk_palette:  i32[>..] = [];
var g_chk_bpal:     u8[>..]  = [];

checkfree fn fill_u8_2048(buf: u8[2048]&, val: u8) {
    for i in 2048 { buf[i] = val; }
}

// Encode full 24-section Java 26.3 Chunk Data & Update Light packet:
// - Protocol 777 VarInt heightmaps array: WORLD_SURFACE (1) + MOTION_BLOCKING (4)
// - Section header: Short(non_air) + Short(fluid_count)
// - Java 26.3 (Protocol 777) PaletteContainer (no VarInt long-array length prefix)
// - Block entities array (chests, spawners, furnaces, signs, banners, etc.)
// - Protocol 777 codecBitSet sky/block light masks + nibble arrays + above-world full-sky section
fn encode_chunk_data_with_light(out: u8[>..]&, c: chunk::Chunk&) {
    g_chk_body.clear();
    binary::write_i32be(g_chk_body, c.cx);
    binary::write_i32be(g_chk_body, c.cz);

    // Protocol 777 heightmaps: WORLD_SURFACE (1) and MOTION_BLOCKING (4)
    codec::write_i32(g_chk_body, 2);
    write_heightmap_9bit(g_chk_body, 1, c.heightmap);
    write_heightmap_9bit(g_chk_body, 4, c.motion_blocking);

    // Build section byte array (24 sections) and collect block entities during the scan
    g_chk_sec_data.clear();
    g_chk_be_xz.clear();
    g_chk_be_y.clear();
    g_chk_be_type.clear();
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        let is_uni, uni_blk = chunk::is_section_uniform_block(c, s);
        var non_air:   i16 = 0;
        var fluid_cnt: i16 = 0;
        let first = if is_uni { uni_blk } else { chunk::get_section_block_at(c, s, 0) };
        var uniform = is_uni;

        if is_uni {
            if !blocks::is_air_like(uni_blk) {
                non_air = 4096;
                if blocks::is_fluid(uni_blk) { fluid_cnt = 4096; }
            }
        } else {
            uniform = true;
            for dy in 16 {
                for dz in 16 {
                    for dx in 16 {
                        let off = (dy << 8) | (dz << 4) | dx;
                        let b = chunk::get_section_block_at(c, s, off);
                        if !blocks::is_air_like(b) {
                            non_air++;
                            if blocks::is_fluid(b) { fluid_cnt++; }
                        }
                        if b != first { uniform = false; }
                        if b >= 122 {
                            let be_t = java_block_entity_type(b);
                            if be_t >= 0 {
                                g_chk_be_xz.push(((((dx as i32) & 15) << 4) | ((dz as i32) & 15)) as u8);
                                g_chk_be_y.push((base_y + (dy as i32)) as i16);
                                g_chk_be_type.push(be_t);
                            }
                        }
                    }
                }
            }
        }
        binary::write_i16be(g_chk_sec_data, non_air);
        binary::write_i16be(g_chk_sec_data, fluid_cnt);
        if uniform {
            // Single-value palette (Java 26.3 / Protocol 777: bits=0 + VarInt(value), no data length)
            g_chk_sec_data.push(0);
            codec::write_i32(g_chk_sec_data, blockconv::canonical_to_java(first));
        } else {
            // Indirect palette (bits 4..8): 4x smaller on the wire and immune to
            // Minecraft's global BlockState registry bit-width (16 bits in 26.3).
            g_chk_palette.clear();
            for off in 4096 {
                let st = blockconv::canonical_to_java(chunk::get_section_block_at(c, s, off));
                var found = false;
                for pi in g_chk_palette.len {
                    if g_chk_palette[pi] == st {
                        found = true;
                        break;
                    }
                }
                if !found { g_chk_palette.push(st); }
            }
            if g_chk_palette.len <= 256 {
                var bits: u8 = 4;
                if g_chk_palette.len > 128 {
                    bits = 8;
                } else if g_chk_palette.len > 64 {
                    bits = 7;
                } else if g_chk_palette.len > 32 {
                    bits = 6;
                } else if g_chk_palette.len > 16 {
                    bits = 5;
                }
                g_chk_sec_data.push(bits);
                codec::write_i32(g_chk_sec_data, g_chk_palette.len as i32);
                for pi in g_chk_palette.len { codec::write_i32(g_chk_sec_data, g_chk_palette[pi]); }
                let entries_per_long: i32 = 64 / (bits as i32);
                let mask:             u64 = ((1 as u64) << bits) - 1;
                var cur_long:      u64 = 0;
                var bit_pos:       u64 = 0;
                var entry_in_long: i32 = 0;
                for off in 4096 {
                    let st = blockconv::canonical_to_java(chunk::get_section_block_at(c, s, off));
                    var pidx: u64 = 0;
                    for pi in g_chk_palette.len {
                        if g_chk_palette[pi] == st {
                            pidx = pi as u64;
                            break;
                        }
                    }
                    cur_long = cur_long | ((pidx & mask) << bit_pos);
                    bit_pos += bits;
                    entry_in_long++;
                    if entry_in_long == entries_per_long {
                        binary::write_u64be(g_chk_sec_data, cur_long);
                        cur_long = 0;
                        bit_pos = 0;
                        entry_in_long = 0;
                    }
                }
                if entry_in_long > 0 { binary::write_u64be(g_chk_sec_data, cur_long); }
            } else {
                // Direct/Global palette fallback (Minecraft 26.3 uses 16 bits/entry -> 4 entries/long)
                g_chk_sec_data.push(16);
                var cur_long: u64 = 0;
                var bit_pos:  u64 = 0;
                var entry_in_long = 0;
                for off in 4096 {
                    let st = blockconv::canonical_to_java(chunk::get_section_block_at(c, s, off)) as! u64;
                    cur_long = cur_long | ((st & 0xFFFF) << bit_pos);
                    bit_pos += 16;
                    entry_in_long++;
                    if entry_in_long == 4 {
                        binary::write_u64be(g_chk_sec_data, cur_long);
                        cur_long = 0;
                        bit_pos = 0;
                        entry_in_long = 0;
                    }
                }
            }
        }
        // Real per-section 3D 4x4x4 biome palette from pooled chunk biome sections (26.3 format)
        let b_uni, b_uval = chunk::is_section_uniform_biome(c, s);
        if b_uni {
            g_chk_sec_data.push(0);
            codec::write_i32(g_chk_sec_data, b_uval);
        } else {
            g_chk_bpal.clear();
            for bi in 64 {
                let b = chunk::get_biome_sec_cell(c, s, bi);
                var seen = false;
                for pi in g_chk_bpal.len {
                    if g_chk_bpal[pi] == b {
                        seen = true;
                        break;
                    }
                }
                if !seen { g_chk_bpal.push(b); }
            }
            if g_chk_bpal.len <= 1 {
                g_chk_sec_data.push(0);
                codec::write_i32(g_chk_sec_data, if g_chk_bpal.len == 1 { g_chk_bpal[0] } else { 41 });
            } else if g_chk_bpal.len > 8 {
                // Direct palette (bbits = 7 covers all 67 biomes without truncation)
                let bbits: u8 = 7;
                g_chk_sec_data.push(bbits);
                let b_per_long: i32 = 64 / (bbits as i32);
                let bmask:      u64 = ((1 as u64) << bbits) - 1;
                var bcur: u64 = 0;
                var bpos: u64 = 0;
                var bcnt: i32 = 0;
                for bi in 64 {
                    let b = chunk::get_biome_sec_cell(c, s, bi) as u64;
                    bcur = bcur | ((b & bmask) << bpos);
                    bpos += bbits;
                    bcnt++;
                    if bcnt == b_per_long {
                        binary::write_u64be(g_chk_sec_data, bcur);
                        bcur = 0;
                        bpos = 0;
                        bcnt = 0;
                    }
                }
                if bcnt > 0 { binary::write_u64be(g_chk_sec_data, bcur); }
            } else {
                var bbits: u8 = 1;
                if g_chk_bpal.len > 4 {
                    bbits = 3;
                } else if g_chk_bpal.len > 2 {
                    bbits = 2;
                }
                g_chk_sec_data.push(bbits);
                codec::write_i32(g_chk_sec_data, g_chk_bpal.len as i32);
                for pi in g_chk_bpal.len { codec::write_i32(g_chk_sec_data, g_chk_bpal[pi]); }
                let b_per_long: i32 = 64 / (bbits as i32);
                let bmask:      u64 = ((1 as u64) << bbits) - 1;
                var bcur: u64 = 0;
                var bpos: u64 = 0;
                var bcnt: i32 = 0;
                for bi in 64 {
                    let b = chunk::get_biome_sec_cell(c, s, bi);
                    var pidx: u64 = 0;
                    for pi in g_chk_bpal.len {
                        if g_chk_bpal[pi] == b {
                            pidx = pi as u64;
                            break;
                        }
                    }
                    bcur = bcur | ((pidx & bmask) << bpos);
                    bpos += bbits;
                    bcnt++;
                    if bcnt == b_per_long {
                        binary::write_u64be(g_chk_sec_data, bcur);
                        bcur = 0;
                        bpos = 0;
                        bcnt = 0;
                    }
                }
                if bcnt > 0 { binary::write_u64be(g_chk_sec_data, bcur); }
            }
        }
    }

    codec::write_i32(g_chk_body, g_chk_sec_data.len as i32);
    g_chk_body.append(g_chk_sec_data);
    codec::write_i32(g_chk_body, g_chk_be_type.len as i32);
    assert(g_chk_be_xz.len == g_chk_be_type.len && g_chk_be_y.len == g_chk_be_type.len);
    for bi in g_chk_be_type.len {
        g_chk_body.push(g_chk_be_xz[bi]);
        binary::write_i16be(g_chk_body, g_chk_be_y[bi]);
        codec::write_i32(g_chk_body, g_chk_be_type[bi]);
        // Chunk struct carries no per-BE payload (signs/banners/skulls/spawners/campfires/etc.);
        // emit valid Java 26.3 (Protocol 777) unnamed network-format empty TAG_Compound (0x0A 0x00).
        g_chk_body.push(0x0A); // TAG_Compound (nameless network root)
        g_chk_body.push(0x00); // TAG_End
    }

    // Light data: 26 mask bits (bit 0 = below world, bits 1..24 = 24 sections, bit 25 = above world).
    // Overworld (dim == 0) emits sparse sky light: omit uniform-zero sections from sky_mask (moving
    // them into empty_sky_mask), keep bit 25 (above-world full sky) set, and bit 0 in empty_sky_mask.
    // Nether (dim == -1) and The End (dim == 1) have no sky light: emit empty sky masks and 0 sky light arrays.
    let all_bits: u32  = 0x03FFFFFF;
    let has_sky:  bool = c.dim == 0;
    var sky_mask:      u32 = 0;
    var sky_sec_count: i32 = 0;
    if has_sky {
        for s in chunk::SECTIONS {
            let sky_uni, sky_uval = chunk::is_section_uniform_sky(c, s);
            if !(sky_uni && sky_uval == 0) {
                sky_mask = sky_mask | ((1 as u32) << ((s + 1) as u32));
                sky_sec_count++;
            }
        }
        // Keep bit 25 (above-world virtual full-sky section) set.
        sky_mask = sky_mask | 0x02000000;
        sky_sec_count++;
    }
    let empty_sky_mask: u32 = if has_sky { all_bits ^ sky_mask } else { 0 };
    var blk_mask:      u32 = 0;
    var blk_sec_count: i32 = 0;
    for s in chunk::SECTIONS {
        if chunk::section_has_block_light(c, s) {
            blk_mask = blk_mask | ((1 as u32) << ((s + 1) as u32));
            blk_sec_count++;
        }
    }
    let empty_blk_mask: u32 = all_bits ^ blk_mask;
    write_codec_bitset_u32(g_chk_body, sky_mask);       // sky light mask
    write_codec_bitset_u32(g_chk_body, blk_mask);       // block light mask
    write_codec_bitset_u32(g_chk_body, empty_sky_mask); // empty sky mask
    write_codec_bitset_u32(g_chk_body, empty_blk_mask); // empty block mask

    var light_buf: u8[2048] = [0; 2048];
    if has_sky {
        // Sparse sky light arrays (only non-empty world sections + 1 above-world full sky)
        codec::write_i32(g_chk_body, sky_sec_count);
        for s in chunk::SECTIONS {
            if (sky_mask & ((1 as u32) << ((s + 1) as u32))) == 0 { continue; }
            codec::write_i32(g_chk_body, 2048);
            let sky_uni, sky_uval = chunk::is_section_uniform_sky(c, s);
            if sky_uni {
                let v = sky_uval & 0x0F;
                fill_u8_2048(light_buf, v | (v << 4));
            } else {
                let base_y = chunk::MIN_Y + s * 16;
                var out_i: i64 = 0;
                for dy in 16 {
                    for dz in 16 {
                        var dx: i32 = 0;
                        while dx < 16 {
                            let lo = chunk::get_sky_light_idx(c, chunk::block_index(dx, base_y + dy as i32, dz as i32));
                            let hi = chunk::get_sky_light_idx(c, chunk::block_index(dx + 1, base_y + dy as i32, dz as i32));
                            if out_i < 2048 {
                                light_buf[out_i] = lo | (hi << 4);
                            }
                            out_i++;
                            dx += 2;
                        }
                    }
                }
            }
            g_chk_body.append(light_buf);
        }
        // Above-world virtual section (full sky = 15)
        codec::write_i32(g_chk_body, 2048);
        fill_u8_2048(light_buf, 0xFF);
        g_chk_body.append(light_buf);
    } else {
        codec::write_i32(g_chk_body, 0);
    }

    // Block light arrays for sections with non-zero emitters
    codec::write_i32(g_chk_body, blk_sec_count);
    for s in chunk::SECTIONS {
        if (blk_mask & ((1 as u32) << ((s + 1) as u32))) == 0 { continue; }
        codec::write_i32(g_chk_body, 2048);
        let blk_uni, blk_uval = chunk::is_section_uniform_blk(c, s);
        if blk_uni {
            let v = blk_uval & 0x0F;
            fill_u8_2048(light_buf, v | (v << 4));
        } else {
            let base_y = chunk::MIN_Y + s * 16;
            var out_i: i64 = 0;
            for dy in 16 {
                for dz in 16 {
                    var dx: i32 = 0;
                    while dx < 16 {
                        let lo = chunk::get_block_light_idx(c, chunk::block_index(dx, base_y + dy as i32, dz as i32));
                        let hi = chunk::get_block_light_idx(c, chunk::block_index(dx + 1, base_y + dy as i32, dz as i32));
                        if out_i < 2048 {
                            light_buf[out_i] = lo | (hi << 4);
                        }
                        out_i++;
                        dx += 2;
                    }
                }
            }
        }
        g_chk_body.append(light_buf);
    }

    codec::frame_java_packet(out, CB_PLAY_CHUNK_DATA, g_chk_body);
}
