// LivingWorld CLI Tool: worldview — 1:1 port of Go cmd/worldview.
// Generates overworld chunk (5, 7), inspects non-air counts per subchunk, measures
// Bedrock Protocol 2225 subchunk wire payload sizes, and audits RID resolution for
// every vanilla generator block.
import std;
import lw from "../../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.protocol.blockconv;
import lw.protocol.bedrock_packets;

fn check_rid(name: const u8[:]) {
    let lw_id = blocks::id_by_name(name);
    let rid = blockconv::canonical_to_bedrock(lw_id);
    var missing_lw = lw_id == 0 && name != "minecraft:air";
    var missing_rid = rid == 0 || (rid == blockconv::BR_AIR && name != "minecraft:air");
    if missing_lw || missing_rid {
        var line: u8[>..] = [];
        format(line, "  ", name, " lw=", lw_id, " rid=", rid);
        if missing_lw { line.append("  <-- LW STATE MISSING (resolves to air!)"); }
        if missing_rid { line.append("  <-- BEDROCK RID FAILED"); }
        print(line);
    }
}

fn main() {
    print("overworld range: min=", chunk::MIN_Y, " max=", chunk::MAX_Y, " height=", chunk::HEIGHT, " -> subChunkCount=", chunk::SECTIONS);
    let air_rid = blockconv::canonical_to_bedrock(blocks::AIR);
    print("airRID=", air_rid);

    var c = chunk::Chunk {};
    terrain::generate_overworld(c, 12345, 5, 7);

    print("chunk (5,7) per-subchunk non-air:");
    var highest_filled: i32 = -1;
    var total_payload:  i64 = 0;
    for sec in chunk::SECTIONS {
        let base_y = chunk::MIN_Y + sec * 16;
        var n: i32 = 0;
        for dy in 16 {
            for lz in 16 {
                for lx in 16 {
                    let st = chunk::get_block(c, lx as i32, base_y + (dy as i32), lz as i32);
                    if blockconv::canonical_to_bedrock(st) != air_rid {
                        n++;
                    }
                }
            }
        }
        if n > 0 {
            highest_filled = sec;
            print("  sub ", sec, " (y ", base_y, "..", base_y + 15, "): ", n);
        }
        var sub_buf: u8[>..] = [];
        bedrock_packets::encode_subchunk_v9(sub_buf, c, sec);
        total_payload += sub_buf.len;
        if sec < 10 || sub_buf.len > 2000 {
            print("  sub ", sec, " wire: ", sub_buf.len, " bytes");
        }
    }
    print("highestFilledSubChunk=", highest_filled, " total subchunk payload=", total_payload, " bytes");

    print("RID resolution check (lwID -> Bedrock RID):");
    check_rid("minecraft:bedrock");
    check_rid("minecraft:stone");
    check_rid("minecraft:deepslate");
    check_rid("minecraft:dirt");
    check_rid("minecraft:grass_block");
    check_rid("minecraft:podzol");
    check_rid("minecraft:mycelium");
    check_rid("minecraft:sand");
    check_rid("minecraft:sandstone");
    check_rid("minecraft:red_sand");
    check_rid("minecraft:gravel");
    check_rid("minecraft:water");
    check_rid("minecraft:lava");
    check_rid("minecraft:ice");
    check_rid("minecraft:snow_block");
    check_rid("minecraft:snow");
    check_rid("minecraft:mud");
    check_rid("minecraft:terracotta");
    check_rid("minecraft:orange_terracotta");
    check_rid("minecraft:yellow_terracotta");
    check_rid("minecraft:white_terracotta");
    check_rid("minecraft:brown_terracotta");
    check_rid("minecraft:granite");
    check_rid("minecraft:diorite");
    check_rid("minecraft:andesite");
    check_rid("minecraft:tuff");
    check_rid("minecraft:oak_log");
    check_rid("minecraft:oak_leaves");
    check_rid("minecraft:birch_log");
    check_rid("minecraft:birch_leaves");
    check_rid("minecraft:spruce_log");
    check_rid("minecraft:spruce_leaves");
    check_rid("minecraft:jungle_log");
    check_rid("minecraft:jungle_leaves");
    check_rid("minecraft:acacia_log");
    check_rid("minecraft:acacia_leaves");
    check_rid("minecraft:cherry_log");
    check_rid("minecraft:cherry_leaves");
    check_rid("minecraft:short_grass");
    check_rid("minecraft:fern");
    check_rid("minecraft:dandelion");
    check_rid("minecraft:poppy");
    check_rid("minecraft:cactus");
    check_rid("minecraft:dead_bush");
    check_rid("minecraft:coal_ore");
    check_rid("minecraft:iron_ore");
    check_rid("minecraft:copper_ore");
    check_rid("minecraft:gold_ore");
    check_rid("minecraft:redstone_ore");
    check_rid("minecraft:lapis_ore");
    check_rid("minecraft:diamond_ore");
    check_rid("minecraft:emerald_ore");
    check_rid("minecraft:deepslate_coal_ore");
    check_rid("minecraft:deepslate_iron_ore");
    check_rid("minecraft:deepslate_copper_ore");
    check_rid("minecraft:deepslate_gold_ore");
    check_rid("minecraft:deepslate_redstone_ore");
    check_rid("minecraft:deepslate_lapis_ore");
    check_rid("minecraft:deepslate_diamond_ore");
    check_rid("minecraft:deepslate_emerald_ore");
    print("(only problems listed above)");
}
