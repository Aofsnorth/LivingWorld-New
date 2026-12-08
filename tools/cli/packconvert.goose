// LivingWorld CLI Tool: packconvert — converts Java <-> Bedrock resource pack directories,
// or generates standalone `pack.mcmeta` / `manifest.json` manifests.
import std;
import os;
import lw from "../../src";
import lw.protocol.resourcepack;

fn main() {
    let argv = args();
    if argv.len >= 3 && argv[1] != "java" && argv[1] != "bedrock" {
        if argv[1].len == 0 || argv[2].len == 0 {
            write_stderr("packconvert: source and destination directories must be non-empty\n");
            return;
        }
        let rep = resourcepack::convert_dir(argv[1], argv[2]);
        if !rep.ok {
            write_stderr("packconvert: failed (source directory must contain pack.mcmeta or manifest.json)\n");
            return;
        }
        let dir_label: const u8[:] = if rep.source == resourcepack::PackEdition.Java {
            "Java -> Bedrock"
        } else {
            "Bedrock -> Java"
        };
        var msg: u8[>..] = [];
        format(msg, "Converted ", dir_label, ": ", rep.copied, " copied, ", rep.skipped, " skipped -> ", argv[2], "\n");
        print(msg);
        return;
    }

    if argv.len == 2 && argv[1] != "java" && argv[1] != "bedrock" {
        write_stderr("Usage: packconvert <src_dir> <dst_dir> | packconvert <java|bedrock> [pack_name]\n");
        return;
    }

    let mode: const u8[:] = if argv.len > 1 { argv[1] } else { "bedrock" };
    let name: const u8[:] = if argv.len > 2 { argv[2] } else { "LivingWorld Pack" };
    var out: u8[>..] = [];
    if mode == "java" {
        resourcepack::build_java_pack_mcmeta(name, 0, out);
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
