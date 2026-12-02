// Unit tests for Bedrock 26.66 (Protocol 2225) optimized SubChunk serializer helpers.
// Verifies byte-for-byte parity with `chunks.goose`, adaptive 0/1/2/3/4/5/6/8/16-bpb
// roundtrip fidelity, single-pass waterlogging + BlockActor NBT parity, heightmap
// classification, and deterministic proxy metrics.

import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.protocol.blockconv;
import lw.protocol.bedrock_packets;
import lw.protocol.bedrock_packets.subchunk_enc;

fn assert_bytes_eq(a: const u8[:], b: const u8[:]) {
    assert(a.len == b.len);
    for i in a.len {
        assert(a[i] == b[i]);
    }
}

fn fill_section_with_n_states(c: chunk::Chunk&, section_idx: i32, n_states: i32) {
    var picked_raw: u16[512] = [0; 512];
    var picked_rid: u32[512] = [0; 512];
    var count:      i32      = 0;
    var cand:       u16      = 1;
    while count < n_states && cand < 25000 {
        if !blockconv::bedrock_is_waterlogged(cand) && bedrock_packets::bedrock_block_actor_id(cand).len == 0 {
            let rid = blockconv::canonical_to_bedrock(cand);
            var dup = false;
            for j in count {
                if picked_rid[j] == rid {
                    dup = true;
                    break;
                }
            }
            if !dup {
                picked_raw[count] = cand;
                picked_rid[count] = rid;
                count++;
            }
        }
        cand++;
    }
    assert(count == n_states);
    let base_y = chunk::MIN_Y + section_idx * 16;
    var idx: i32 = 0;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let state = picked_raw[idx % n_states];
                chunk::set_block_idx(c, chunk::block_index(lx as i32, base_y + (dy as i32), lz as i32), state);
                idx++;
            }
        }
    }
}

fn test_bpb_and_word_count_table() {
    assert(bedrock_packets::subchunk_enc_select_bpb(0) == 0);
    assert(bedrock_packets::subchunk_enc_select_bpb(1) == 0);
    assert(bedrock_packets::subchunk_enc_select_bpb(2) == 1);
    assert(bedrock_packets::subchunk_enc_select_bpb(3) == 2);
    assert(bedrock_packets::subchunk_enc_select_bpb(4) == 2);
    assert(bedrock_packets::subchunk_enc_select_bpb(5) == 3);
    assert(bedrock_packets::subchunk_enc_select_bpb(8) == 3);
    assert(bedrock_packets::subchunk_enc_select_bpb(9) == 4);
    assert(bedrock_packets::subchunk_enc_select_bpb(16) == 4);
    assert(bedrock_packets::subchunk_enc_select_bpb(17) == 5);
    assert(bedrock_packets::subchunk_enc_select_bpb(32) == 5);
    assert(bedrock_packets::subchunk_enc_select_bpb(33) == 6);
    assert(bedrock_packets::subchunk_enc_select_bpb(64) == 6);
    assert(bedrock_packets::subchunk_enc_select_bpb(65) == 8);
    assert(bedrock_packets::subchunk_enc_select_bpb(256) == 8);
    assert(bedrock_packets::subchunk_enc_select_bpb(257) == 16);

    assert(bedrock_packets::subchunk_enc_word_count(0) == 0);
    assert(bedrock_packets::subchunk_enc_word_count(1) == 128);
    assert(bedrock_packets::subchunk_enc_word_count(2) == 256);
    assert(bedrock_packets::subchunk_enc_word_count(3) == 410);
    assert(bedrock_packets::subchunk_enc_word_count(4) == 512);
    assert(bedrock_packets::subchunk_enc_word_count(5) == 683);
    assert(bedrock_packets::subchunk_enc_word_count(6) == 820);
    assert(bedrock_packets::subchunk_enc_word_count(8) == 1024);
    assert(bedrock_packets::subchunk_enc_word_count(16) == 2048);
}

fn test_v8_and_v9_exact_byte_parity() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 2, -3);

    var ref_buf: u8[>..] = [];
    var opt_buf: u8[>..] = [];

    for sec in 24 {
        ref_buf.clear();
        opt_buf.clear();
        bedrock_packets::encode_subchunk_v8(ref_buf, c, sec as i32);
        bedrock_packets::subchunk_enc_v8_exact(opt_buf, c, sec as i32);
        assert_bytes_eq(ref_buf, opt_buf);

        ref_buf.clear();
        opt_buf.clear();
        bedrock_packets::encode_subchunk_v9(ref_buf, c, sec as i32);
        bedrock_packets::subchunk_enc_v9_exact(opt_buf, c, sec as i32);
        assert_bytes_eq(ref_buf, opt_buf);
    }
}

fn test_v9_waterlogged_and_block_actor_exact_parity() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, -1, 4);
    let base_y = chunk::MIN_Y + 4 * 16;
    chunk::set_block_idx(c, chunk::block_index(1, base_y + 1, 2), 5543);
    chunk::set_block_idx(c, chunk::block_index(3, base_y + 2, 4), 2030);
    chunk::set_block_idx(c, chunk::block_index(5, base_y + 3, 6), 6883);

    var wl_state: u16 = 0;
    var s:        u16 = 1;
    while s < 20000 {
        if blockconv::bedrock_is_waterlogged(s) {
            wl_state = s;
            break;
        }
        s++;
    }
    assert(wl_state > 0);
    chunk::set_block_idx(c, chunk::block_index(7, base_y + 4, 8), wl_state);
    chunk::set_block_idx(c, chunk::block_index(15, base_y + 15, 15), wl_state);

    var ref_buf: u8[>..] = [];
    var opt_buf: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(ref_buf, c, 4);
    bedrock_packets::subchunk_enc_v9_exact(opt_buf, c, 4);
    assert_bytes_eq(ref_buf, opt_buf);
    assert(opt_buf[0] == bedrock_packets::SUBCHUNK_STORAGE_V9);
    assert(opt_buf[1] == 2);
    assert(opt_buf.len > 4096 + 512);
}

fn test_adaptive_bpb_roundtrip_all_tiers() {
    let counts: i32[8] = [2, 4, 7, 15, 25, 50, 120, 300];
    var ref_rids: u32[4096] = [0; 4096];
    var dec_rids: u32[4096] = [0; 4096];
    var ref_buf:  u8[>..]   = [];
    var adp_buf:  u8[>..]   = [];

    for ci in 8 {
        let n_states = counts[ci];
        var c = chunk::Chunk {};
        fill_section_with_n_states(c, 5, n_states);

        adp_buf.clear();
        bedrock_packets::subchunk_enc_v9_adaptive(adp_buf, c, 5);
        let expected_bpb = bedrock_packets::subchunk_enc_select_bpb(n_states);
        assert(adp_buf[3] == ((expected_bpb << 1) | 1));
        let consumed, ok_adp = bedrock_packets::subchunk_enc_decode_v9_layer0(adp_buf, dec_rids);
        assert(ok_adp && consumed == adp_buf.len);

        let base_y = chunk::MIN_Y + 5 * 16;
        var wi: i64 = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + (dy as i32), lz as i32));
                    let expected_rid = blockconv::canonical_to_bedrock(raw);
                    assert(dec_rids[wi] == expected_rid);
                    wi++;
                }
            }
        }

        if n_states <= 256 {
            ref_buf.clear();
            bedrock_packets::subchunk_enc_v9_exact(ref_buf, c, 5);
            let _, ok_ref = bedrock_packets::subchunk_enc_decode_v9_layer0(ref_buf, ref_rids);
            assert(ok_ref);
            for i in 4096 {
                assert(ref_rids[i] == dec_rids[i]);
            }
            assert(adp_buf.len <= ref_buf.len);
        }
    }
}

fn test_heightmap_classification() {
    var hm_high: i16[256] = [100; 256];
    var hm_low:  i16[256] = [-64; 256];
    var hm_mid:  i16[256] = [5; 256];
    var sub_map: i8[256]  = [0; 256];

    assert(bedrock_packets::subchunk_enc_classify_heightmap(hm_high, 4, sub_map) == bedrock_packets::HEIGHTMAP_TOO_HIGH);
    assert(sub_map[0] == 16);

    assert(bedrock_packets::subchunk_enc_classify_heightmap(hm_low, 4, sub_map) == bedrock_packets::HEIGHTMAP_TOO_LOW);
    assert(sub_map[0] == -1);

    assert(bedrock_packets::subchunk_enc_classify_heightmap(hm_mid, 4, sub_map) == bedrock_packets::HEIGHTMAP_HAS_DATA);
    assert(sub_map[0] == 5);
}

fn test_proxy_metrics_report() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    var exact_buf: u8[>..] = [];
    var adp_buf:   u8[>..] = [];

    bedrock_packets::subchunk_enc_reset_stats();
    for sec in 24 {
        exact_buf.clear();
        bedrock_packets::subchunk_enc_v9_exact(exact_buf, c, sec as i32);
    }
    let st_exact = bedrock_packets::subchunk_enc_get_stats();
    assert(st_exact.subchunks_encoded == 24);
    assert(st_exact.uniform_fast_paths >= 22);

    bedrock_packets::subchunk_enc_reset_stats();
    for sec in 24 {
        adp_buf.clear();
        bedrock_packets::subchunk_enc_v9_adaptive(adp_buf, c, sec as i32);
    }
    let st_adp = bedrock_packets::subchunk_enc_get_stats();
    assert(st_adp.subchunks_encoded == 24);
    assert(st_adp.bytes_emitted < st_exact.bytes_emitted);

    print("W13-BL03 proxy (24 superflat sections): exact_bytes=", st_exact.bytes_emitted, " adaptive_bytes=", st_adp.bytes_emitted, " scanned=", st_adp.blocks_scanned, " rle_hits=", st_adp.rle_hits, " hash_probes=", st_adp.hash_probes);
}

fn main() {
    test_bpb_and_word_count_table();
    test_v8_and_v9_exact_byte_parity();
    test_v9_waterlogged_and_block_actor_exact_parity();
    test_adaptive_bpb_roundtrip_all_tiers();
    test_heightmap_classification();
    test_proxy_metrics_report();
    print("[PASS] test_bedrock_subchunk_enc");
}
