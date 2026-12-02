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

// Map canonical 26.3 block state ID to Java 26.3 minecraft:block_entity_type protocol_id,
// or -1 if the block does not have a block entity.
fn java_block_entity_type(raw: u16) -> i32 {
    if raw < 665 { return -1; }
    if (raw >= 5543 && raw <= 5566) || (raw >= 32925 && raw <= 33116) { return 1; } // minecraft:chest (+ copper chests)
    if raw >= 12974 && raw <= 12997 { return 2; }  // minecraft:trapped_chest
    if raw >= 11317 && raw <= 11324 { return 3; }  // minecraft:ender_chest
    if raw >= 6883 && raw <= 6890 { return 0; }    // minecraft:furnace
    if raw >= 24119 && raw <= 24126 { return 28; } // minecraft:blast_furnace
    if raw >= 24111 && raw <= 24118 { return 27; } // minecraft:smoker
    if raw >= 24099 && raw <= 24110 { return 26; } // minecraft:barrel
    if raw >= 665 && raw <= 676 { return 5; }      // minecraft:dispenser
    if raw >= 13199 && raw <= 13210 { return 6; }  // minecraft:dropper
    if raw >= 13080 && raw <= 13089 { return 18; } // minecraft:hopper
    if raw == 5444 { return 9; }                   // minecraft:mob_spawner
    if raw >= 14774 && raw <= 15093 { return 20; } // minecraft:banner
    if (raw >= 6891 && raw <= 7242) || (raw >= 7415 && raw <= 7502) || (raw >= 24999 && raw <= 25078) { return 7; } // minecraft:sign
    if raw >= 7503 && raw <= 8438 { return 8; }    // minecraft:hanging_sign
    if raw >= 24234 && raw <= 24297 { return 32; } // minecraft:campfire
    if raw >= 16845 && raw <= 16946 { return 24; } // minecraft:shulker_box
    if raw >= 12682 && raw <= 12961 { return 16; } // minecraft:skull
    if raw >= 35443 && raw <= 35458 { return 41; } // minecraft:decorated_pot
    if raw >= 11186 && raw <= 11193 { return 12; } // minecraft:brewing_stand
    if raw == 11185 { return 13; }                 // minecraft:enchanting_table
    if raw == 11722 { return 15; }                 // minecraft:beacon
    if raw >= 24141 && raw <= 24156 { return 29; } // minecraft:lectern
    if raw >= 24162 && raw <= 24193 { return 30; } // minecraft:bell
    if raw >= 25125 && raw <= 25172 { return 33; } // minecraft:beehive
    if raw == 18633 || raw == 18634 { return 25; } // minecraft:conduit
    if raw == 11202 { return 14; }                 // minecraft:end_portal
    if raw == 16797 { return 22; }                 // minecraft:end_gateway
    if raw >= 35507 && raw <= 35518 { return 43; } // minecraft:trial_spawner
    if raw >= 35519 && raw <= 35550 { return 44; } // minecraft:vault
    return -1;
}

// Encode full 24-section Java 26.3 Chunk Data & Update Light packet:
// - Protocol 777 VarInt heightmaps array: WORLD_SURFACE (1) + MOTION_BLOCKING (4)
// - Section header: Short(non_air) + Short(fluid_count)
// - Java 26.3 (Protocol 777) PaletteContainer (no VarInt long-array length prefix)
// - Block entities array (chests, spawners, furnaces, signs, banners, etc.)
// - Protocol 777 codecBitSet sky/block light masks + nibble arrays + above-world full-sky section
fn encode_chunk_data_with_light(out: u8[>..]&, c: chunk::Chunk&) {
    var body: u8[>..] = [];
    binary::write_i32be(body, c.cx);
    binary::write_i32be(body, c.cz);

    // Protocol 777 heightmaps: WORLD_SURFACE (1) and MOTION_BLOCKING (4)
    codec::write_i32(body, 2);
    write_heightmap_9bit(body, 1, c.heightmap);
    write_heightmap_9bit(body, 4, c.motion_blocking);

    // Build section byte array (24 sections) and collect block entities during the scan
    var sec_data: u8[>..]  = [];
    var be_xz:    u8[>..]  = [];
    var be_y:     i16[>..] = [];
    var be_type:  i32[>..] = [];
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        let is_uni, uni_blk = chunk::is_section_uniform_block(c, s);
        var non_air:   i16 = 0;
        var fluid_cnt: i16 = 0;
        let first = if is_uni { uni_blk } else { chunk::get_block_idx(c, chunk::block_index(0, base_y, 0)) };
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
                        let b = chunk::get_block_idx(c, chunk::block_index(dx as i32, base_y + dy as i32, dz as i32));
                        if !blocks::is_air_like(b) {
                            non_air++;
                            if blocks::is_fluid(b) { fluid_cnt++; }
                        }
                        if b != first { uniform = false; }
                        if b >= 665 {
                            let be_t = java_block_entity_type(b);
                            if be_t >= 0 {
                                be_xz.push(((((dx as i32) & 15) << 4) | ((dz as i32) & 15)) as u8);
                                be_y.push((base_y + (dy as i32)) as i16);
                                be_type.push(be_t);
                            }
                        }
                    }
                }
            }
        }
        binary::write_i16be(sec_data, non_air);
        binary::write_i16be(sec_data, fluid_cnt);
        if uniform {
            // Single-value palette (Java 26.3 / Protocol 777: bits=0 + VarInt(value), no data length)
            sec_data.push(0);
            codec::write_i32(sec_data, blockconv::canonical_to_java(first));
        } else {
            // Indirect palette (bits 4..8): 4x smaller on the wire and immune to
            // Minecraft's global BlockState registry bit-width (16 bits in 26.3).
            var palette: i32[>..] = [];
            for dy in 16 {
                for dz in 16 {
                    for dx in 16 {
                        let st = blockconv::canonical_to_java(chunk::get_block_idx(c, chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)));
                        var found = false;
                        for pi in palette.len {
                            if palette[pi] == st {
                                found = true;
                                break;
                            }
                        }
                        if !found { palette.push(st); }
                    }
                }
            }
            if palette.len <= 256 {
                var bits: u8 = 4;
                if palette.len > 128 {
                    bits = 8;
                } else if palette.len > 64 {
                    bits = 7;
                } else if palette.len > 32 {
                    bits = 6;
                } else if palette.len > 16 {
                    bits = 5;
                }
                sec_data.push(bits);
                codec::write_i32(sec_data, palette.len as i32);
                for pi in palette.len { codec::write_i32(sec_data, palette[pi]); }
                let entries_per_long: i32 = 64 / (bits as i32);
                let mask:             u64 = ((1 as u64) << bits) - 1;
                var cur_long:      u64 = 0;
                var bit_pos:       u64 = 0;
                var entry_in_long: i32 = 0;
                for dy in 16 {
                    for dz in 16 {
                        for dx in 16 {
                            let st = blockconv::canonical_to_java(chunk::get_block_idx(c, chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)));
                            var pidx: u64 = 0;
                            for pi in palette.len {
                                if palette[pi] == st {
                                    pidx = pi as u64;
                                    break;
                                }
                            }
                            cur_long = cur_long | ((pidx & mask) << bit_pos);
                            bit_pos += bits;
                            entry_in_long++;
                            if entry_in_long == entries_per_long {
                                binary::write_u64be(sec_data, cur_long);
                                cur_long = 0;
                                bit_pos = 0;
                                entry_in_long = 0;
                            }
                        }
                    }
                }
                if entry_in_long > 0 { binary::write_u64be(sec_data, cur_long); }
            } else {
                // Direct/Global palette fallback (Minecraft 26.3 uses 16 bits/entry -> 4 entries/long)
                sec_data.push(16);
                var cur_long: u64 = 0;
                var bit_pos:  u64 = 0;
                var entry_in_long = 0;
                for dy in 16 {
                    for dz in 16 {
                        for dx in 16 {
                            let st = blockconv::canonical_to_java(chunk::get_block_idx(c, chunk::block_index(dx as i32, base_y + dy as i32, dz as i32))) as! u64;
                            cur_long = cur_long | ((st & 0xFFFF) << bit_pos);
                            bit_pos += 16;
                            entry_in_long++;
                            if entry_in_long == 4 {
                                binary::write_u64be(sec_data, cur_long);
                                cur_long = 0;
                                bit_pos = 0;
                                entry_in_long = 0;
                            }
                        }
                    }
                }
            }
        }
        // Real per-section 3D 4x4x4 biome palette from pooled chunk biome sections (26.3 format)
        let b_uni, b_uval = chunk::is_section_uniform_biome(c, s);
        if b_uni {
            sec_data.push(0);
            codec::write_i32(sec_data, b_uval);
        } else {
            var bpal: u8[>..] = [];
            for bi in 64 {
                let b = chunk::get_biome_sec_cell(c, s, bi);
                var seen = false;
                for pi in bpal.len {
                    if bpal[pi] == b {
                        seen = true;
                        break;
                    }
                }
                if !seen { bpal.push(b); }
            }
            if bpal.len <= 1 {
                sec_data.push(0);
                codec::write_i32(sec_data, if bpal.len == 1 { bpal[0] } else { 41 });
            } else if bpal.len > 8 {
                // Direct palette (bbits = 7 covers all 67 biomes without truncation)
                let bbits: u8 = 7;
                sec_data.push(bbits);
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
                        binary::write_u64be(sec_data, bcur);
                        bcur = 0;
                        bpos = 0;
                        bcnt = 0;
                    }
                }
                if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
            } else {
                var bbits: u8 = 1;
                if bpal.len > 4 {
                    bbits = 3;
                } else if bpal.len > 2 {
                    bbits = 2;
                }
                sec_data.push(bbits);
                codec::write_i32(sec_data, bpal.len as i32);
                for pi in bpal.len { codec::write_i32(sec_data, bpal[pi]); }
                let b_per_long: i32 = 64 / (bbits as i32);
                let bmask:      u64 = ((1 as u64) << bbits) - 1;
                var bcur: u64 = 0;
                var bpos: u64 = 0;
                var bcnt: i32 = 0;
                for bi in 64 {
                    let b = chunk::get_biome_sec_cell(c, s, bi);
                    var pidx: u64 = 0;
                    for pi in bpal.len {
                        if bpal[pi] == b {
                            pidx = pi as u64;
                            break;
                        }
                    }
                    bcur = bcur | ((pidx & bmask) << bpos);
                    bpos += bbits;
                    bcnt++;
                    if bcnt == b_per_long {
                        binary::write_u64be(sec_data, bcur);
                        bcur = 0;
                        bpos = 0;
                        bcnt = 0;
                    }
                }
                if bcnt > 0 { binary::write_u64be(sec_data, bcur); }
            }
        }
    }

    codec::write_i32(body, sec_data.len as i32);
    body.append(sec_data);
    codec::write_i32(body, be_type.len as i32);
    for bi in be_type.len {
        body.push(be_xz[bi]);
        binary::write_i16be(body, be_y[bi]);
        codec::write_i32(body, be_type[bi]);
        body.push(0x0A); // TAG_Compound (Java 26.3 / Protocol 777 unnamed network NBT root)
        body.push(0x00); // TAG_End (empty compound)
    }

    // Light data: 26 mask bits (bit 0 = below world, bits 1..24 = 24 sections, bit 25 = above world)
    // Emit sky light for all 24 sections + above-world full-sky section (bits 1..25 = 0x03FFFFFE)
    // Emit block light for every section that has non-zero block light emitters (torches, lava, glowstone)
    let all_bits:       u32 = 0x03FFFFFF;
    let sky_mask:       u32 = 0x03FFFFFE;
    let empty_sky_mask: u32 = all_bits ^ sky_mask;
    var blk_mask:      u32 = 0;
    var blk_sec_count: i32 = 0;
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        var has_bl = false;
        for dy in 16 {
            for dz in 16 {
                for dx in 16 {
                    if chunk::get_block_light_idx(c, chunk::block_index(dx as i32, base_y + dy as i32, dz as i32)) > 0 {
                        has_bl = true;
                        break;
                    }
                }
                if has_bl { break; }
            }
            if has_bl { break; }
        }
        if has_bl {
            blk_mask = blk_mask | ((1 as u32) << ((s + 1) as u32));
            blk_sec_count++;
        }
    }
    let empty_blk_mask: u32 = all_bits ^ blk_mask;
    write_codec_bitset_u32(body, sky_mask);       // sky light mask
    write_codec_bitset_u32(body, blk_mask);       // block light mask
    write_codec_bitset_u32(body, empty_sky_mask); // empty sky mask
    write_codec_bitset_u32(body, empty_blk_mask); // empty block mask

    // 25 sky light arrays (24 sections + 1 above-world full sky)
    codec::write_i32(body, 25);
    for s in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + s * 16;
        codec::write_i32(body, 2048);
        for dy in 16 {
            for dz in 16 {
                var dx: i32 = 0;
                while dx < 16 {
                    let lo = chunk::get_sky_light_idx(c, chunk::block_index(dx, base_y + dy as i32, dz as i32));
                    let hi = chunk::get_sky_light_idx(c, chunk::block_index(dx + 1, base_y + dy as i32, dz as i32));
                    body.push(lo | (hi << 4));
                    dx += 2;
                }
            }
        }
    }
    // Above-world virtual section (full sky = 15)
    codec::write_i32(body, 2048);
    for _ in 2048 { body.push(0xFF); }

    // Block light arrays for sections with non-zero emitters
    codec::write_i32(body, blk_sec_count);
    for s in chunk::SECTIONS {
        if (blk_mask & ((1 as u32) << ((s + 1) as u32))) == 0 { continue; }
        let base_y = chunk::MIN_Y + s * 16;
        codec::write_i32(body, 2048);
        for dy in 16 {
            for dz in 16 {
                var dx: i32 = 0;
                while dx < 16 {
                    let lo = chunk::get_block_light_idx(c, chunk::block_index(dx, base_y + dy as i32, dz as i32));
                    let hi = chunk::get_block_light_idx(c, chunk::block_index(dx + 1, base_y + dy as i32, dz as i32));
                    body.push(lo | (hi << 4));
                    dx += 2;
                }
            }
        }
    }

    codec::frame_java_packet(out, CB_PLAY_CHUNK_DATA, body);
}
