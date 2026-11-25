// LivingWorld CLI Tool: worldconvert — converts LWR2 regions to/from Anvil .mca.
import std;
import os;
import lw from "../src";
import lw.world.chunk;
import lw.world.persistence;
import lw.worldconvert.worldconvert;

fn main() {
    let argv = args();
    if argv.len < 4 {
        print("Usage: worldconvert <lwr2-to-mca|mca-to-lwr2> <input_dir_or_mca> <output_path>");
        return;
    }
    let mode = argv[1];
    let src_path = argv[2];
    let dst_path = argv[3];
    var c = chunk::Chunk {};
    if mode == "lwr2-to-mca" {
        if !persistence::load_region_chunk(src_path, 0, 0, c) {
            print("worldconvert: chunk (0,0) not found in ", src_path);
            return;
        }
        var mca: u8[>..] = [];
        worldconvert::encode_anvil_region_single(c, 1700000000, mca);
        if write_file_atomic(dst_path, mca) {
            print("worldconvert: exported chunk (0,0) to ", dst_path, " (", mca.len, " bytes)");
        }
    } else if mode == "mca-to-lwr2" {
        var raw: u8[>..] = [];
        if !read_file(src_path, raw) {
            print("worldconvert: failed to read ", src_path);
            return;
        }
        if !worldconvert::decode_anvil_chunk(raw, 0, 0, c) {
            print("worldconvert: failed to decode chunk (0,0) from ", src_path);
            return;
        }
        if persistence::save_region_chunk(dst_path, c) {
            print("worldconvert: imported chunk (0,0) into ", dst_path);
        }
    } else {
        print("worldconvert: unknown mode ", mode);
    }
}
