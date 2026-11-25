// LivingWorld CLI Tool: worldstat — inspects level.json metadata & LWR2 region files.
import std;
import os;
import lw from "../src";
import lw.world.persistence;

fn main() {
    let argv = args();
    let dir: const u8[:] = if argv.len > 1 { argv[1] } else { "worlds" };
    var level_path: u8[>..] = [];
    format(level_path, dir, "/level.json");
    let meta, ok = persistence::load_level_meta(level_path);
    if !ok {
        print("worldstat: no level.json found in ", dir);
        return;
    }
    print("World Directory: ", dir);
    print("  Seed:    ", meta.seed);
    print("  Daytime: ", meta.daytime);
    print("  Age:     ", meta.age);
    print("  Weather: ", meta.weather);
}
