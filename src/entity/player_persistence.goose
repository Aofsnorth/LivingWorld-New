// Atomic per-player JSON persistence (position, gamemode, health, food, XP).
namespace player_persistence;

import std;
import os;
import world.persistence;
import gameplay.experience;
import entity.player;

fn save_player(dir: const u8[:], p: player::Player&) -> bool {
    make_dir(dir);
    var path: u8[>..] = [];
    format(path, dir, "/", p.username, ".json");
    var out: u8[>..] = [];
    format(out, "{\n  \"x\": ", p.x as i64, ",\n  \"y\": ", p.y as i64, ",\n  \"z\": ", p.z as i64,
           ",\n  \"gamemode\": ", p.gamemode, ",\n  \"health\": ", p.health as i32,
           ",\n  \"food\": ", p.hunger_state.food, ",\n  \"total_xp\": ", p.xp_state.total_xp, "\n}\n");
    return write_file_atomic(path, out);
}

fn load_player(dir: const u8[:], p: player::Player&) -> bool {
    var path: u8[>..] = [];
    format(path, dir, "/", p.username, ".json");
    var raw: u8[>..] = [];
    if !read_file(path, raw) { return false; }

    p.x = persistence::extract_json_i64(raw, "x", p.x as i64);
    p.y = persistence::extract_json_i64(raw, "y", p.y as i64);
    p.z = persistence::extract_json_i64(raw, "z", p.z as i64);
    p.gamemode = persistence::extract_json_i64(raw, "gamemode", p.gamemode) as i32;
    p.health = persistence::extract_json_i64(raw, "health", p.health as i64) as f32;
    p.hunger_state.food = persistence::extract_json_i64(raw, "food", p.hunger_state.food) as i32;
    let total_xp = persistence::extract_json_i64(raw, "total_xp", p.xp_state.total_xp) as i32;
    p.xp_state = experience::state_from_total_xp(total_xp);
    return true;
}
