// LivingWorld CLI Tool: packconvert — generates Java pack.mcmeta or Bedrock manifest.json.
import std;
import os;
import lw from "../src";
import lw.protocol.resourcepack;

fn main() {
    let argv = args();
    let mode: const u8[:] = if argv.len > 1 { argv[1] } else { "bedrock" };
    let name: const u8[:] = if argv.len > 2 { argv[2] } else { "LivingWorld Pack" };
    var out: u8[>..] = [];
    if mode == "java" {
        resourcepack::build_java_pack_mcmeta(name, 55, out);
    } else {
        resourcepack::build_bedrock_manifest_json(
            name,
            "Converted by LivingWorld packconvert",
            "11111111-2222-3333-4444-555555555555",
            "66666666-7777-8888-9999-aaaaaaaaaaaa",
            out,
        );
    }
    print(out);
}
